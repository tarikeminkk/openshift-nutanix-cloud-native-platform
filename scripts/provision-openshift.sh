#!/usr/bin/env bash

set -euo pipefail
umask 077

OC="${OC:-$HOME/openshift-lab/oc}"
export KUBECONFIG="${KUBECONFIG:-$HOME/openshift-lab/cluster/auth/kubeconfig}"

source "$HOME/.nutanix/provision.env"

CHECK_PRISM=false
APPLY=false
PLAN=false
NAME=""
IP=""
CPU=8
RAM=16
DISK=120
VERSION=4.20.8

while [[ $# -gt 0 ]]; do
    case "$1" in
        --name) NAME="$2"; shift 2 ;;
        --ip) IP="$2"; shift 2 ;;
        --cpu) CPU="$2"; shift 2 ;;
        --ram) RAM="$2"; shift 2 ;;
        --disk) DISK="$2"; shift 2 ;;
        --version) VERSION="$2"; shift 2 ;;
        --plan) PLAN=true; shift ;;
        --apply) APPLY=true; shift ;;
        --check-prism) CHECK_PRISM=true; shift ;;
        *) echo "Unknown parameter: $1"; exit 1 ;;
    esac
done

[[ -n "$NAME" && -n "$IP" ]] || {
    echo "ERROR: --name and --ip are required"
    exit 1
}

[[ "$NAME" =~ ^[a-z]([a-z0-9-]*[a-z0-9])?$ ]] || exit 1
[[ ${#NAME} -le 50 ]] || exit 1
[[ "$CPU" =~ ^[1-9][0-9]*$ ]] || exit 1
[[ "$RAM" =~ ^[1-9][0-9]*$ ]] || exit 1
[[ "$DISK" =~ ^[1-9][0-9]*$ ]] || exit 1
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1

python3 - "$IP" "$MACHINE_CIDR" "$DNS_SERVER" "$GATEWAY" <<'PY'
import ipaddress
import sys

ip = ipaddress.IPv4Address(sys.argv[1])
network = ipaddress.IPv4Network(sys.argv[2])

if ip not in network or ip in [
    network.network_address,
    network.broadcast_address,
    ipaddress.IPv4Address(sys.argv[3]),
    ipaddress.IPv4Address(sys.argv[4])
]:
    sys.exit("ERROR: Invalid or reserved IP address")
PY

IMAGESET="img${VERSION}-x86-64-appsub"
VM_NAME="${NAME}-cp01"

echo "===== PREFLIGHT CHECK ====="

CURRENT_API=$("$OC" whoami --show-server)

[[ "$CURRENT_API" == "$HUB_API" ]] || {
    echo "ERROR: Incorrect hub cluster"
    exit 1
}

"$OC" get clusterimageset "$IMAGESET" >/dev/null

EXISTING=$("$OC" get namespace "$NAME" --ignore-not-found -o name)
[[ -z "$EXISTING" ]] || {
    echo "ERROR: Namespace already exists"
    exit 1
}

EXISTING=$("$OC" get managedcluster "$NAME" --ignore-not-found -o name)
[[ -z "$EXISTING" ]] || {
    echo "ERROR: ManagedCluster already exists"
    exit 1
}

WORKDIR=$(mktemp -d "$HOME/.nutanix/${NAME}-plan.XXXXXX")

jq -n \
  --arg name "$VM_NAME" \
  --arg cluster "$CLUSTER_UUID" \
  --arg subnet "$SUBNET_UUID" \
  --arg storage "$STORAGE_UUID" \
  --argjson cpu "$CPU" \
  --argjson ram "$RAM" \
  --argjson disk "$DISK" \
'{
  api_version: "3.1.0",
  metadata: {kind: "vm"},
  spec: {
    name: $name,
    description: "OpenShift SNO - Automated Provisioning",
    cluster_reference: {
      kind: "cluster",
      uuid: $cluster
    },
    resources: {
      power_state: "OFF",
      num_sockets: 1,
      num_vcpus_per_socket: $cpu,
      memory_size_mib: ($ram * 1024),
      disk_list: [
        {
          disk_size_mib: ($disk * 1024),
          device_properties: {device_type: "DISK"},
          storage_config: {
            storage_container_reference: {
              kind: "storage_container",
              uuid: $storage
            }
          }
        },
        {
          device_properties: {device_type: "CDROM"}
        }
      ],
      nic_list: [
        {
          nic_type: "NORMAL_NIC",
          is_connected: true,
          subnet_reference: {
            kind: "subnet",
            uuid: $subnet
          }
        }
      ]
    }
  }
}' > "$WORKDIR/vm.json"

echo "===== PROVISIONING PLAN ====="
echo "Cluster Name : $NAME"
echo "VM Name      : $VM_NAME"
echo "OpenShift    : $VERSION"
echo "Architecture : x86_64"
echo "Topology     : Single Node OpenShift"
echo "CPU          : $CPU vCPU"
echo "Memory       : $RAM GiB"
echo "Disk         : $DISK GiB"
echo "IP Address   : $IP/$NETWORK_PREFIX"
echo "Gateway      : $GATEWAY"
echo "DNS          : $DNS_SERVER"
echo "API          : api.$NAME.$BASE_DOMAIN"
echo "Ingress      : *.apps.$NAME.$BASE_DOMAIN"
echo "ImageSet     : $IMAGESET"
echo "Workdir      : $WORKDIR"

echo "===== VM SPECIFICATION ====="
jq . "$WORKDIR/vm.json"

echo "===== PLAN COMPLETED ====="
echo "No VM or cluster resources were created."
echo "IP availability and infrastructure capacity are not yet verified."

if [[ "$CHECK_PRISM" == "true" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

    source "$SCRIPT_DIR/lib/nutanix.sh"

    trap 'unset PC_PASSWORD PC_USER' EXIT

    pc_login
    pc_preflight "$VM_NAME"

    unset PC_PASSWORD PC_USER
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/lib/acm.sh"

acm_render

if [[ "$APPLY" == "true" ]]; then

    if [[ "$PLAN" == "true" ]]; then
        echo "ERROR: --plan and --apply cannot be combined"
        exit 1
    fi

    source "$SCRIPT_DIR/lib/nutanix.sh"
    source "$SCRIPT_DIR/lib/install.sh"

    echo "===== REAL PROVISIONING REQUEST ====="
    echo "This will create a VM, ACM resources and DNS records."
    echo "DNS service will be restarted."
    echo "Verify that IP $IP is reserved and capacity is sufficient."

    read -rp "Type ${NAME} to confirm: " CONFIRM
    [[ "$CONFIRM" == "$NAME" ]] || exit 1

    sudo -v

    trap 'unset PC_USER PC_PASSWORD; echo "Workdir: $WORKDIR"' EXIT

    pc_login
    pc_preflight "$VM_NAME"

    configure_dns

    pc_create_vm

    acm_create_resources
    acm_download_iso

    pc_upload_iso
    pc_boot_vm

    unset PC_USER PC_PASSWORD

    acm_install
fi
