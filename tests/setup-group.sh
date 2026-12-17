#!/usr/bin/env bash
set -euo pipefail

GROUP="${1:-}"

if [ -z "$GROUP" ]; then
  echo "Usage: $0 <group-name>"
  exit 1
fi

echo "===> Setting up prerequisites for group: $GROUP"

# Helper to identify the Kind control-plane container for node-level prerequisites
get_kind_node() {
  local node=""
  for i in {1..10}; do
    node=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
    if [ -n "$node" ]; then
      echo "$node"
      return 0
    fi
    node=$(docker ps --filter "label=io.x-k8s.kind.role=control-plane" --format "{{.Names}}" 2>/dev/null | head -n 1 || true)
    if [ -n "$node" ]; then
      echo "$node"
      return 0
    fi
    sleep 1
  done
  echo "$node"
}

KIND_NODE=$(get_kind_node)

# Apply common stub CRDs (VM, VMI, NetworkAttachmentDefinition) so controller informers sync cleanly
if [ -f "tests/common-stub-crds.yaml" ]; then
  echo "Applying common external stub CRDs (VM, VMI, NAD)..."
  kubectl apply -f tests/common-stub-crds.yaml
fi

case "$GROUP" in
  guest-cluster)
    echo "Applying VolumeSnapshotClass CRD for guest-cluster..."
    kubectl apply -f tests/snapshotter_volumesnapshotclass.yaml

    echo "Applying guest-cluster stub CRDs (settings, virtualmachineinstances)..."
    kubectl apply -f tests/guest-cluster-stub-crds.yaml
    kubectl wait --for condition=established --timeout=15s crd/settings.harvesterhci.io crd/virtualmachineinstances.kubevirt.io || true

    echo "Creating server-version setting for Harvester CSI driver..."
    cat <<EOF | kubectl apply -f -
apiVersion: harvesterhci.io/v1beta1
kind: Setting
metadata:
  name: server-version
value: "v1.4.0"
EOF

    if [ -n "$KIND_NODE" ]; then
      echo "Configuring mock cloud-config on Kind node $KIND_NODE..."
      docker exec "$KIND_NODE" cp -f /etc/kubernetes/admin.conf /etc/kubernetes/cloud-config 2>/dev/null || true
      docker exec "$KIND_NODE" mkdir -p /var/lib/rancher/rke2/etc/config-files 2>/dev/null || true
      docker exec "$KIND_NODE" cp -f /etc/kubernetes/admin.conf /var/lib/rancher/rke2/etc/config-files/cloud-provider-config 2>/dev/null || true
    fi
    ;;

  guest-cluster-lvm)
    echo "Applying VolumeSnapshotClass CRD for guest-cluster-lvm..."
    kubectl apply -f tests/snapshotter_volumesnapshotclass.yaml
    ;;

  rancher-manager)
    echo "Applying RoleTemplate CRD for external Rancher Manager..."
    kubectl apply -f tests/roletemplate_crd.yaml
    ;;

  harvester-storage)
    echo "Creating harvester-system and longhorn-system namespaces for harvester-storage..."
    kubectl create namespace harvester-system --dry-run=client -o yaml | kubectl apply -f -
    kubectl create namespace longhorn-system --dry-run=client -o yaml | kubectl apply -f -
    if [ -n "$KIND_NODE" ]; then
      echo "Ensuring /run/udev and /dev/termination-log exist on Kind node $KIND_NODE..."
      docker exec "$KIND_NODE" mkdir -p /run/udev 2>/dev/null || true

      # Workaround for Kind: harvester-node-disk-manager mounts hostPath /dev as readOnly: true.
      # By default, kubelet sets terminationMessagePath: /dev/termination-log for containers.
      # In real Harvester environments, prior storage pods (e.g. Longhorn) mount /dev read-write
      # and create /dev/termination-log on the host devtmpfs. In a fresh, isolated Kind cluster,
      # /dev/termination-log does not exist yet, causing containerd/runc to fail with:
      #   "open .../dev/termination-log: read-only file system".
      # Pre-creating this file on the Kind node provides an existing mount target so containerd
      # can bind Kubelet's termination log without needing write permissions on /dev.
      docker exec "$KIND_NODE" touch /dev/termination-log 2>/dev/null || true
    fi
    ;;

  harvester-networking)
    echo "Configuring networking prerequisites for harvester-networking..."
    sudo modprobe br_netfilter 2>/dev/null || true
    echo "Creating harvester-system namespace for harvester-networking..."
    kubectl create namespace harvester-system --dry-run=client -o yaml | kubectl apply -f -

    KIND_NODE=$(get_kind_node)
    if [ -n "$KIND_NODE" ]; then
      echo "Ensuring br_netfilter and bridge sysctls are active on Kind node $KIND_NODE..."
      docker exec "$KIND_NODE" modprobe br_netfilter 2>/dev/null || true
      docker exec "$KIND_NODE" sysctl -w net.bridge.bridge-nf-call-iptables=0 2>/dev/null || true
    fi

    # Note on Kind Limitations for harvester-network-controller:
    # harvester-network-controller has deep bare-metal host-OS networking dependencies
    # (such as physical mgmt-bo bonding, mgmt-br bridge, and the host NetworkManager stack).
    # In a containerized Kind environment, these bare-metal interfaces do not exist, so the
    # agent daemonset container will log a panic on startup when looking for mgmt-bo/mgmt-br:
    #   "panic: failed to get management interface ... no management interface found"
    # This is an expected environmental limitation in Kind. The chart's deployment manifests,
    # CRD schemas, RBAC, and admission webhook controllers are verified successfully by Helm.
    ;;

  harvester-kubeovn-crd)
    echo "No external prerequisites needed for harvester-kubeovn-crd."
    ;;

  harvester-kubeovn-operator)
    echo "Pre-installing Kube-OVN CRDs so they stay available throughout the operator test..."
    helm template charts/kubeovn-operator-crd | kubectl apply -f -
    ;;

  harvester-node)
    echo "Creating harvester-system namespace for harvester-node..."
    kubectl create namespace harvester-system --dry-run=client -o yaml | kubectl apply -f -
    if [ -n "$KIND_NODE" ]; then
      echo "Ensuring /usr/bin/file exists on Kind node $KIND_NODE for pcidevices-controller..."
      docker exec "$KIND_NODE" touch /usr/bin/file 2>/dev/null || true
    fi
    ;;

  harvester-management)
    echo "Creating harvester-system namespace and applying stub CRDs for harvester-management..."
    kubectl create namespace harvester-system --dry-run=client -o yaml | kubectl apply -f -
    kubectl apply -f tests/roletemplate_crd.yaml
    kubectl apply -f tests/harvester-upgrade-external-stub-crds.yaml
    ;;

  *)
    echo "Error: Unknown group '$GROUP'"
    exit 1
    ;;
esac

echo "===> Prerequisite setup complete for group: $GROUP"
