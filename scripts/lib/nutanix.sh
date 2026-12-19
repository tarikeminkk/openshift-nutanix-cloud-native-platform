#!/usr/bin/env bash

pc_login() {
    read -rp "Prism Central Username: " PC_USER
    read -rsp "Prism Central Password: " PC_PASSWORD
    echo

    [[ -n "$PC_USER" && -n "$PC_PASSWORD" ]] || return 1
}

pc_api() {
    local method="$1"
    local endpoint="$2"
    shift 2

    local auth="${PC_USER}:${PC_PASSWORD}"
    auth="${auth//\\/\\\\}"
    auth="${auth//\"/\\\"}"

    printf 'user = "%s"\n' "$auth" |
        curl --config - \
        --silent \
        --show-error \
        --fail-with-body \
        --http1.1 \
        --connect-timeout 15 \
        --max-time 120 \
        --insecure \
        --pinnedpubkey "$HOME/.nutanix/pc-public-key.pem" \
        -X "$method" \
        "https://${PC_HOST}:9440/api/nutanix/v3/${endpoint}" \
        -H "Content-Type: ${PC_CONTENT_TYPE:-application/json}" \
        "$@"
}

pc_preflight() {
    local vm_name="$1"
    local cluster subnet page offset=0 count total

    echo "===== NUTANIX CLUSTER ====="

    cluster=$(pc_api GET "clusters/${CLUSTER_UUID}")
    jq '{
        name: .spec.name,
        uuid: .metadata.uuid,
        state: .status.state
    }' <<< "$cluster"

    echo "===== NUTANIX SUBNET ====="

    subnet=$(pc_api GET "subnets/${SUBNET_UUID}")
    jq '{
        name: .spec.name,
        uuid: .metadata.uuid,
        vlan: .spec.resources.vlan_id
    }' <<< "$subnet"

    echo "===== VM NAME CHECK ====="

    while true; do
        page=$(pc_api POST "vms/list" \
            -d "$(jq -nc --argjson offset "$offset" \
            '{kind:"vm",length:100,offset:$offset}')")

        if jq -e --arg name "$vm_name" \
            'any(.entities[]; .spec.name == $name)' \
            <<< "$page" >/dev/null; then
            echo "ERROR: VM already exists: $vm_name"
            return 1
        fi

        count=$(jq -er '.entities | length' <<< "$page")
        total=$(jq -er '.metadata.total_matches' <<< "$page")

        offset=$((offset + count))

        if (( offset >= total )); then
            break
        fi

        if (( count == 0 )); then
            echo "ERROR: Incomplete VM inventory"
            return 1
        fi
    done

    echo "VM name available: $vm_name"
    echo "Nutanix API preflight passed."
}

pc_wait_task() {
    local task_uuid="$1"
    local result status

    for ((i=0; i<120; i++)); do
        result=$(pc_api GET "tasks/${task_uuid}")
        status=$(jq -r '.status' <<< "$result")

        echo "Task: $status" >&2

        case "$status" in
            SUCCEEDED) return 0 ;;
            FAILED|ABORTED|CANCELED|CANCELLED)
                jq . <<< "$result" >&2
                return 1
                ;;
        esac

        sleep 5
    done

    echo "ERROR: Task timeout" >&2
    return 1
}

pc_create_vm() {
    local result vm_uuid task_uuid mac

    echo "===== CREATING VM ====="

    result=$(pc_api POST "vms" \
        -d @"$WORKDIR/vm.json")

    printf '%s\n' "$result" \
        > "$WORKDIR/vm-create-response.json"

    vm_uuid=$(jq -er '.metadata.uuid' <<< "$result")

    task_uuid=$(jq -er \
        '.status.execution_context.task_uuid' <<< "$result")

    pc_wait_task "$task_uuid"

    pc_api GET "vms/${vm_uuid}" \
        > "$WORKDIR/vm-details.json"

    mac=$(jq -er \
        '.status.resources.nic_list[0].mac_address' \
        "$WORKDIR/vm-details.json")

    printf '%s\n' "$vm_uuid" > "$WORKDIR/vm.uuid"
    printf '%s\n' "$mac" > "$WORKDIR/vm.mac"

    echo "VM UUID: $vm_uuid"
    echo "VM MAC: $mac"
    echo "VM successfully created."
}

pc_upload_iso() {
    local result image_uuid task_uuid

    echo "===== CREATING NUTANIX IMAGE ====="

    jq -n \
        --arg name "${NAME}-discovery" \
        --arg cluster "$CLUSTER_UUID" \
        '{
          api_version: "3.1.0",
          metadata: {kind:"image"},
          spec: {
            name: $name,
            resources: {
              image_type: "ISO_IMAGE",
              initial_placement_ref_list: [
                {kind:"cluster",uuid:$cluster}
              ]
            }
          }
        }' > "$WORKDIR/image.json"

    result=$(pc_api POST "images" \
        -d @"$WORKDIR/image.json")

    printf '%s\n' "$result" \
        > "$WORKDIR/image-response.json"

    image_uuid=$(jq -er '.metadata.uuid' <<< "$result")

    task_uuid=$(jq -er \
        '.status.execution_context.task_uuid' <<< "$result")

    pc_wait_task "$task_uuid"

    printf '%s\n' "$image_uuid" > "$WORKDIR/image.uuid"

    echo "===== UPLOADING DISCOVERY ISO ====="

    PC_CONTENT_TYPE=application/octet-stream \
        pc_api PUT "images/${image_uuid}/file" \
        --max-time 1800 \
        -H "Expect:" \
        --upload-file "$WORKDIR/discovery.iso"

    pc_api GET "images/${image_uuid}/file" \
        --max-time 1800 \
        -o "$WORKDIR/verify.iso"

    cmp "$WORKDIR/discovery.iso" "$WORKDIR/verify.iso"

    echo "ISO integrity verified."
}

pc_update_vm() {
    local vm_uuid="$1"
    local spec_file="$2"
    local result task_uuid

    result=$(pc_api PUT "vms/${vm_uuid}" \
        -d @"$spec_file")

    task_uuid=$(jq -er \
        '.status.execution_context.task_uuid' <<< "$result")

    pc_wait_task "$task_uuid"
}

pc_boot_vm() {
    local vm_uuid image_uuid

    vm_uuid=$(cat "$WORKDIR/vm.uuid")
    image_uuid=$(cat "$WORKDIR/image.uuid")

    pc_api GET "vms/${vm_uuid}" > "$WORKDIR/vm-current.json"

    jq -e --arg name "$VM_NAME" '
        .spec.name == $name and
        .status.resources.power_state == "OFF" and
        ([.spec.resources.disk_list[] |
          select(.device_properties.device_type == "CDROM")]
          | length) == 1
    ' "$WORKDIR/vm-current.json" >/dev/null

    jq --arg image "$image_uuid" '
        {api_version,metadata,spec} |
        .spec.resources.disk_list |= map(
            if .device_properties.device_type == "CDROM"
            then .data_source_reference = {
                kind:"image",uuid:$image
            }
            else .
            end
        ) |
        .spec.resources.boot_config = {
            boot_type:"LEGACY",
            boot_device_order_list:["DISK","CDROM","NETWORK"]
        }
    ' "$WORKDIR/vm-current.json" \
        > "$WORKDIR/attach-iso.json"

    pc_update_vm "$vm_uuid" "$WORKDIR/attach-iso.json"

    pc_api GET "vms/${vm_uuid}" > "$WORKDIR/vm-current.json"

    jq -e --arg image "$image_uuid" '
        any(.status.resources.disk_list[];
            .device_properties.device_type == "CDROM" and
            .data_source_reference.uuid == $image)
    ' "$WORKDIR/vm-current.json" >/dev/null

    jq '
        {api_version,metadata,spec} |
        .spec.resources.power_state = "ON"
    ' "$WORKDIR/vm-current.json" > "$WORKDIR/poweron.json"

    pc_update_vm "$vm_uuid" "$WORKDIR/poweron.json"

    echo "VM powered on."
}
