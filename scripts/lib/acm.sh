#!/usr/bin/env bash

acm_render() {

    mkdir -p "$WORKDIR/acm"

    cat > "$WORKDIR/acm/01-namespace.yaml" <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: ${NAME}
YAML

    cat > "$WORKDIR/acm/02-managedcluster.yaml" <<YAML
apiVersion: cluster.open-cluster-management.io/v1
kind: ManagedCluster
metadata:
  name: ${NAME}
  labels:
    environment: lab
    cloud: auto-detect
    vendor: auto-detect
spec:
  hubAcceptsClient: true
YAML

    cat > "$WORKDIR/acm/03-clusterdeployment.yaml" <<YAML
apiVersion: hive.openshift.io/v1
kind: ClusterDeployment
metadata:
  name: ${NAME}
  namespace: ${NAME}
spec:
  baseDomain: ${BASE_DOMAIN}
  clusterName: ${NAME}
  clusterInstallRef:
    group: extensions.hive.openshift.io
    kind: AgentClusterInstall
    name: ${NAME}
    version: v1beta1
  platform:
    agentBareMetal:
      agentSelector:
        matchLabels:
          infraenv: ${NAME}
  pullSecretRef:
    name: pullsecret-cluster-${NAME}
YAML

    cat > "$WORKDIR/acm/04-agentclusterinstall.yaml" <<YAML
apiVersion: extensions.hive.openshift.io/v1beta1
kind: AgentClusterInstall
metadata:
  name: ${NAME}
  namespace: ${NAME}
spec:
  clusterDeploymentRef:
    name: ${NAME}
  imageSetRef:
    name: ${IMAGESET}
  platformType: None
  holdInstallation: true
  networking:
    clusterNetwork:
      - cidr: 10.128.0.0/14
        hostPrefix: 23
    machineNetwork:
      - cidr: ${MACHINE_CIDR}
    networkType: OVNKubernetes
    serviceNetwork:
      - 172.30.0.0/16
    userManagedNetworking: true
  provisionRequirements:
    controlPlaneAgents: 1
    workerAgents: 0
YAML

    cat > "$WORKDIR/acm/05-infraenv.yaml" <<YAML
apiVersion: agent-install.openshift.io/v1beta1
kind: InfraEnv
metadata:
  name: ${NAME}
  namespace: ${NAME}
spec:
  clusterRef:
    name: ${NAME}
    namespace: ${NAME}
  cpuArchitecture: x86_64
  pullSecretRef:
    name: pullsecret-cluster-${NAME}
  agentLabels:
    infraenv: ${NAME}
  nmStateConfigLabelSelector:
    matchLabels:
      infraenv: ${NAME}
YAML

    echo "===== GENERATED ACM MANIFESTS ====="
    ls -1 "$WORKDIR/acm/"
}

acm_render_nmstate() {
    local mac="$1"

    [[ "$mac" =~ ^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$ ]] \
        || return 1

    cat > "$WORKDIR/acm/06-nmstate.yaml" <<YAML
apiVersion: agent-install.openshift.io/v1beta1
kind: NMStateConfig
metadata:
  name: ${VM_NAME}
  namespace: ${NAME}
  labels:
    infraenv: ${NAME}
spec:
  config:
    interfaces:
      - name: eth0
        type: ethernet
        state: up
        mac-address: "${mac}"
        ipv4:
          enabled: true
          dhcp: false
          address:
            - ip: ${IP}
              prefix-length: ${NETWORK_PREFIX}
        ipv6:
          enabled: false
    dns-resolver:
      config:
        server:
          - ${DNS_SERVER}
    routes:
      config:
        - destination: 0.0.0.0/0
          next-hop-address: ${GATEWAY}
          next-hop-interface: eth0
          table-id: 254
  interfaces:
    - name: eth0
      macAddress: "${mac}"
YAML

    echo "NMState manifest generated."
}
