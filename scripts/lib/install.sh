#!/usr/bin/env bash

configure_dns() {
    local target="/etc/dnsmasq.d/openshift-${NAME}.conf"

    echo "===== CONFIGURING DNS ====="

    cat > "$WORKDIR/dns.conf" <<DNS
host-record=api.${NAME}.${BASE_DOMAIN},${IP}
host-record=api-int.${NAME}.${BASE_DOMAIN},${IP}
host-record=${VM_NAME}.${NAME}.${BASE_DOMAIN},${IP}
address=/.apps.${NAME}.${BASE_DOMAIN}/${IP}
DNS

    sudo bash -c \
        'set -o noclobber; cat > "$1"' \
        _ "$target" < "$WORKDIR/dns.conf"

    if ! sudo dnsmasq --test; then
        sudo rm -- "$target"
        return 1
    fi

    if ! sudo systemctl restart dnsmasq; then
        sudo rm -- "$target"
        sudo systemctl restart dnsmasq
        return 1
    fi

    [[ "$(dig @"$DNS_SERVER" \
        "api.${NAME}.${BASE_DOMAIN}" +short)" == "$IP" ]]

    [[ "$(dig @"$DNS_SERVER" \
        "test.apps.${NAME}.${BASE_DOMAIN}" +short)" == "$IP" ]]
}

acm_create_resources() {
    local mac ssh_key

    mac=$(cat "$WORKDIR/vm.mac")

    acm_render_nmstate "$mac"

    if [[ -f "$HOME/.ssh/openshift_lab.pub" ]]; then
        ssh_key=$(jq -Rs 'rtrimstr("\n")' \
            "$HOME/.ssh/openshift_lab.pub")

        printf '  sshPublicKey: %s\n' "$ssh_key" \
            >> "$WORKDIR/acm/04-agentclusterinstall.yaml"

        printf '  sshAuthorizedKey: %s\n' "$ssh_key" \
            >> "$WORKDIR/acm/05-infraenv.yaml"
    fi

    "$OC" create -f "$WORKDIR/acm/01-namespace.yaml"

    "$OC" get secret pull-secret \
        -n openshift-config -o json |
        jq --arg ns "$NAME" \
           --arg name "pullsecret-cluster-${NAME}" '
            {
              apiVersion:"v1",
              kind:"Secret",
              metadata:{name:$name,namespace:$ns},
              type:.type,
              data:.data
            }
        ' | "$OC" create -f -

    "$OC" create -f "$WORKDIR/acm/02-managedcluster.yaml"
    "$OC" create -f "$WORKDIR/acm/03-clusterdeployment.yaml"
    "$OC" create -f "$WORKDIR/acm/04-agentclusterinstall.yaml"
    "$OC" create -f "$WORKDIR/acm/06-nmstate.yaml"
    "$OC" create -f "$WORKDIR/acm/05-infraenv.yaml"
}

acm_download_iso() {
    local url

    echo "===== WAITING FOR DISCOVERY ISO ====="

    "$OC" wait --for=condition=ImageCreated \
        "infraenv/${NAME}" \
        -n "$NAME" --timeout=30m

    "$OC" get configmap default-ingress-cert \
        -n openshift-config-managed \
        -o jsonpath='{.data.ca-bundle\.crt}' \
        > "$WORKDIR/ingress-ca.crt"

    url=$("$OC" get infraenv "$NAME" \
        -n "$NAME" \
        -o jsonpath='{.status.isoDownloadURL}')

    [[ "$url" == https://* ]] || return 1

    printf 'url = "%s"\n' "$url" |
        curl --config - \
        -fsSL \
        --cacert "$WORKDIR/ingress-ca.crt" \
        -o "$WORKDIR/discovery.iso"

    test -s "$WORKDIR/discovery.iso"

    echo "Discovery ISO downloaded."
}

acm_install() {
    local mac agent="" data disk patch expected

    mac=$(cat "$WORKDIR/vm.mac")
    expected=$((DISK * 1024 * 1024 * 1024))

    echo "===== WAITING FOR MATCHING AGENT ====="

    for ((i=0; i<180; i++)); do
        data=$("$OC" get agents -n "$NAME" -o json)

        agent=$(jq -r --arg mac "$mac" '
          [.items[] |
           select(any(.status.inventory.interfaces[]?;
             ((.macAddress // "") | ascii_downcase)
             == ($mac | ascii_downcase))) |
           .metadata.name] |
          if length == 1 then .[0] else empty end
        ' <<< "$data")

        if [[ -n "$agent" ]]; then
            data=$("$OC" get agent "$agent" \
                -n "$NAME" -o json)

            disk=$(jq -r --argjson size "$expected" '
              [.status.inventory.disks[]? |
               select(.sizeBytes == $size) |
               .id | select(. != null and . != "")] |
              if length == 1 then .[0] else empty end
            ' <<< "$data")

            [[ -n "$disk" ]] && break
        fi

        sleep 10
    done

    [[ -n "$agent" && -n "${disk:-}" ]] || {
        echo "ERROR: Matching agent or unique disk not found"
        return 1
    }

    echo "Agent: $agent"
    echo "Installation disk: $disk"

    patch=$(jq -nc \
        --arg name "$VM_NAME" \
        --arg disk "$disk" '
        {spec:{
          hostname:$name,
          role:"master",
          installation_disk_id:$disk
        }}')

    "$OC" patch agent "$agent" -n "$NAME" \
        --type=merge -p "$patch"

    "$OC" wait --for=condition=Validated \
        "agent/${agent}" -n "$NAME" --timeout=30m

    "$OC" patch agent "$agent" -n "$NAME" \
        --type=merge -p '{"spec":{"approved":true}}'

    "$OC" wait --for=condition=RequirementsMet \
        "agentclusterinstall/${NAME}" \
        -n "$NAME" --timeout=30m

    "$OC" wait --for=condition=Validated \
        "agentclusterinstall/${NAME}" \
        -n "$NAME" --timeout=30m

    "$OC" patch agentclusterinstall "$NAME" \
        -n "$NAME" --type=merge \
        -p '{"spec":{"holdInstallation":false}}'

    echo "===== OPENSHIFT INSTALLATION STARTED ====="

    "$OC" wait --for=condition=Completed \
        "agentclusterinstall/${NAME}" \
        -n "$NAME" --timeout=180m

    "$OC" wait --for=condition=ManagedClusterJoined \
        "managedcluster/${NAME}" --timeout=30m

    "$OC" wait --for=condition=ManagedClusterConditionAvailable \
        "managedcluster/${NAME}" --timeout=30m

    "$OC" get managedcluster "$NAME"

    echo "===== PROVISIONING COMPLETED ====="
    echo "Console: https://console-openshift-console.apps.${NAME}.${BASE_DOMAIN}"
}
