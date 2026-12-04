#!/usr/bin/env bash
set -euo pipefail

GROUP="${1:-}"

if [ -z "$GROUP" ]; then
  echo "Usage: $0 <group-name>"
  exit 1
fi

echo "===> Setting up prerequisites for group: $GROUP"

# Helper to identify the Kind control-plane container for node-level prerequisites
KIND_NODE=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)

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
      echo "Ensuring /run/udev directory exists on Kind node $KIND_NODE..."
      docker exec "$KIND_NODE" mkdir -p /run/udev 2>/dev/null || true
    fi
    ;;

  harvester-networking)
    echo "Configuring networking prerequisites for harvester-networking..."
    sudo modprobe br_netfilter 2>/dev/null || true
    echo "Creating harvester-system namespace for harvester-networking..."
    kubectl create namespace harvester-system --dry-run=client -o yaml | kubectl apply -f -
    if [ -n "$KIND_NODE" ]; then
      echo "Ensuring br_netfilter and bridge sysctls are active on Kind node $KIND_NODE..."
      docker exec "$KIND_NODE" modprobe br_netfilter 2>/dev/null || true
      docker exec "$KIND_NODE" sysctl -w net.bridge.bridge-nf-call-iptables=0 2>/dev/null || true
    fi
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
