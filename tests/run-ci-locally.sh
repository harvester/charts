#!/usr/bin/env bash
# =============================================================================
# run-ci-locally.sh
#
# A developer-friendly local test runner that reproduces GitHub Actions CI
# locally in a clean, isolated environment without relying on slow remote CI runs.
#
# Prerequisites & Dependencies:
#   1. docker     - Container runtime with active Docker daemon
#   2. kind       - Kubernetes in Docker CLI (>= v0.20.0, tested with v0.22+)
#   3. helm       - Helm CLI (>= v3.14.0)
#   4. kubectl    - Kubernetes CLI (>= v1.28.0)
#   5. ct         - chart-testing CLI (>= v3.10.0, github.com/helm/chart-testing)
#   6. yamale     - Python YAML schema validator (>= 6.0.0, 'pip install yamale')
#   7. yamllint   - Python YAML linter ('pip install yamllint')
#   8. Kind Image - 'kindest/node:v1.31.2' (K8s >= 1.31 required by harvester-rbac)
#
# Usage:
#   ./tests/run-ci-locally.sh [OPTIONS]
#
# Examples:
#   # Run full test suite (lint + all 9 isolated install groups)
#   ./tests/run-ci-locally.sh
#
#   # Test only a specific group (e.g. guest-cluster)
#   ./tests/run-ci-locally.sh -g guest-cluster
#
#   # Test only a specific chart
#   ./tests/run-ci-locally.sh -c harvester-csi-driver
#
#   # Run only static linting (takes ~8s, no Kind cluster needed)
#   ./tests/run-ci-locally.sh --lint-only
#
#   # Keep the Kind cluster alive on completion/failure for live debugging
#   ./tests/run-ci-locally.sh -g guest-cluster --keep-cluster
# =============================================================================

set -euo pipefail

# Ensure script works regardless of where it is invoked from
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT"

# Automatically include ~/.local/bin in PATH (common for pip-installed yamale/yamllint)
export PATH="$PATH:$HOME/.local/bin"

# Terminal color formatting
BOLD="\033[1m"
GREEN="\033[32m"
RED="\033[31m"
YELLOW="\033[33m"
CYAN="\033[36m"
RESET="\033[0m"

# Default configuration
TARGET_GROUP="all"
TARGET_CHART=""
TARGET_BRANCH=""
LINT_ONLY=false
INSTALL_ONLY=false
KEEP_CLUSTER=false
KIND_IMAGE="kindest/node:v1.31.2"

# Available chart groups mapped to: name|charts|namespace|helm_extra_set_args
CHART_GROUPS=(
  "guest-cluster|charts/harvester-cloud-provider,charts/harvester-csi-driver||"
  "guest-cluster-lvm|charts/harvester-csi-driver-lvm||--set hookImage.repository=rancher/kubectl --set hookImage.tag=v1.31.0"
  "rancher-manager|charts/harvester-rbac||"
  "harvester-storage|charts/harvester-node-disk-manager,charts/harvester-networkfs-manager||"
  "harvester-networking|charts/harvester-load-balancer,charts/harvester-network-controller,charts/harvester-vm-dhcp-controller||"
  "harvester-kubeovn-crd|charts/kubeovn-operator-crd||"
  "harvester-kubeovn-operator|charts/kubeovn-operator||"
  "harvester-node|charts/harvester-node-manager,charts/harvester-pcidevices-controller,charts/nvidia-driver-runtime|harvester-system|"
  "harvester-management|charts/harvester-upgrade-manager,charts/harvester-seeder,charts/harvester-resource-health-controller,charts/harvester-vm-import-controller||"
)

usage() {
  echo -e "${BOLD}Harvester Charts - Local CI Runner${RESET}"
  echo ""
  echo -e "${BOLD}PREREQUISITES & DEPENDENCIES:${RESET}"
  echo -e "  • ${CYAN}docker${RESET}        Container runtime (daemon must be running)"
  echo -e "  • ${CYAN}kind${RESET}          Kubernetes in Docker (>= v0.20+, tested with v0.22+)"
  echo -e "  • ${CYAN}helm${RESET}          Helm CLI (>= v3.14+)"
  echo -e "  • ${CYAN}kubectl${RESET}       Kubernetes CLI (>= v1.28+)"
  echo -e "  • ${CYAN}ct${RESET}            chart-testing CLI (>= v3.10+, github.com/helm/chart-testing)"
  echo -e "  • ${CYAN}yamale${RESET}        Python YAML schema validator (>= 6.0.0, 'pip install yamale')"
  echo -e "  • ${CYAN}yamllint${RESET}      Python YAML linter ('pip install yamllint')"
  echo -e "  • ${CYAN}Kind Node${RESET}     '${KIND_IMAGE}' (K8s >= 1.31 required by harvester-rbac)"
  echo ""
  echo -e "${BOLD}USAGE:${RESET}"
  echo -e "  $0 [OPTIONS]"
  echo ""
  echo -e "${BOLD}OPTIONS:${RESET}"
  echo -e "  -g, --group <name>       Run only a specific chart group (default: all)"
  echo -e "  -c, --chart <name>       Test only the group containing the specified chart"
  echo -e "  -l, --lint-only          Run static chart linting only (no Kind cluster)"
  echo -e "  -i, --install-only       Skip linting and run installation tests"
  echo -e "  -k, --keep-cluster       Keep Kind cluster alive after testing (for debugging)"
  echo -e "      --target-branch <b>  Validate version increments against target branch (e.g. release)"
  echo -e "      --image <image>      Override Kind node image (default: ${KIND_IMAGE})"
  echo -e "  -h, --help               Display this help message"
  echo ""
  echo -e "${BOLD}AVAILABLE GROUPS & CHARTS:${RESET}"
  echo -e "  ${CYAN}guest-cluster${RESET}               harvester-cloud-provider, harvester-csi-driver"
  echo -e "  ${CYAN}guest-cluster-lvm${RESET}           harvester-csi-driver-lvm"
  echo -e "  ${CYAN}rancher-manager${RESET}             harvester-rbac"
  echo -e "  ${CYAN}harvester-storage${RESET}           harvester-node-disk-manager, harvester-networkfs-manager"
  echo -e "  ${CYAN}harvester-networking${RESET}        harvester-load-balancer, harvester-network-controller, harvester-vm-dhcp-controller"
  echo -e "  ${CYAN}harvester-kubeovn-crd${RESET}       kubeovn-operator-crd"
  echo -e "  ${CYAN}harvester-kubeovn-operator${RESET}  kubeovn-operator"
  echo -e "  ${CYAN}harvester-node${RESET}              harvester-node-manager, harvester-pcidevices-controller, nvidia-driver-runtime"
  echo -e "  ${CYAN}harvester-management${RESET}        harvester-upgrade-manager, harvester-seeder, harvester-resource-health-controller, harvester-vm-import-controller"
  echo ""
  echo -e "${BOLD}EXAMPLES:${RESET}"
  echo -e "  $0 -g guest-cluster"
  echo -e "  $0 -c harvester-csi-driver-lvm -k"
  echo -e "  $0 --lint-only"
}

# Parse command line flags
while [[ $# -gt 0 ]]; do
  case "$1" in
    -g|--group)
      TARGET_GROUP="$2"
      shift 2
      ;;
    -c|--chart)
      TARGET_CHART="$2"
      shift 2
      ;;
    -l|--lint-only)
      LINT_ONLY=true
      shift
      ;;
    -i|--install-only)
      INSTALL_ONLY=true
      shift
      ;;
    -k|--keep-cluster)
      KEEP_CLUSTER=true
      shift
      ;;
    --target-branch)
      TARGET_BRANCH="$2"
      shift 2
      ;;
    --image)
      KIND_IMAGE="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo -e "${RED}Error: Unknown argument '$1'${RESET}"
      usage
      exit 1
      ;;
  esac
done

# If a specific chart was passed, resolve its corresponding group
if [[ -n "$TARGET_CHART" ]]; then
  RESOLVED_GROUP=""
  CLEAN_CHART="${TARGET_CHART#charts/}"
  for entry in "${CHART_GROUPS[@]}"; do
    IFS='|' read -r GNAME GCHARTS GNAMESPACE GSETARGS <<< "$entry"
    if [[ ",$GCHARTS," == *",charts/$CLEAN_CHART,"* ]]; then
      RESOLVED_GROUP="$GNAME"
      break
    fi
  done
  if [[ -z "$RESOLVED_GROUP" ]]; then
    echo -e "${RED}Error: Chart '$TARGET_CHART' not found in any test group.${RESET}"
    exit 1
  fi
  TARGET_GROUP="$RESOLVED_GROUP"
  echo -e "${CYAN}Chart '$TARGET_CHART' mapped to group '$TARGET_GROUP'.${RESET}"
fi

# Validate TARGET_GROUP against available groups to reject typos early
if [[ "$TARGET_GROUP" != "all" ]]; then
  VALID_GROUP=false
  for entry in "${CHART_GROUPS[@]}"; do
    IFS='|' read -r GNAME GCHARTS GNAMESPACE GSETARGS <<< "$entry"
    if [[ "$TARGET_GROUP" == "$GNAME" ]]; then
      VALID_GROUP=true
      break
    fi
  done
  if [[ "$VALID_GROUP" == false ]]; then
    echo -e "${RED}Error: Unknown chart group '$TARGET_GROUP'.${RESET}"
    echo -e "Available groups are:"
    for entry in "${CHART_GROUPS[@]}"; do
      IFS='|' read -r GNAME GCHARTS GNAMESPACE GSETARGS <<< "$entry"
      echo -e "  • ${CYAN}${GNAME}${RESET}"
    done
    exit 1
  fi
fi

# Pre-flight check: ensure required CLI tools are installed
REQUIRED_TOOLS=(helm ct)
if [[ "$LINT_ONLY" == false ]]; then
  REQUIRED_TOOLS+=(docker kind kubectl)
fi

for tool in "${REQUIRED_TOOLS[@]}"; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo -e "${RED}Error: Required tool '$tool' is not installed or not in PATH.${RESET}"
    exit 1
  fi
done

# Ensure Docker daemon is accessible when running cluster installations
if [[ "$LINT_ONLY" == false ]]; then
  if ! docker info >/dev/null 2>&1; then
    echo -e "${RED}Error: Docker daemon is not running or not accessible by current user.${RESET}"
    exit 1
  fi
fi

# Ensure Python linting tools are installed if running lint phase
if [[ "$INSTALL_ONLY" == false ]]; then
  for pytool in yamale yamllint; do
    if ! command -v "$pytool" >/dev/null 2>&1; then
      echo -e "${RED}Error: '$pytool' is required for chart linting but was not found in PATH.${RESET}"
      echo -e "${YELLOW}Install via: pip install yamale yamllint (or python3 -m pip install --user yamale yamllint)${RESET}"
      exit 1
    fi
  done
fi

echo -e "${BOLD}=================================================================${RESET}"
echo -e "${BOLD}   HARVESTER CHARTS LOCAL CI RUNNER                              ${RESET}"
echo -e "${BOLD}   Started at: $(date -u '+%Y-%m-%d %H:%M:%S UTC')              ${RESET}"
echo -e "${BOLD}   Target Group: ${CYAN}${TARGET_GROUP}${RESET} | ${BOLD}Keep Cluster: ${YELLOW}${KEEP_CLUSTER}${RESET}"
echo -e "${BOLD}=================================================================${RESET}"

OVERALL_START=$(date +%s)
declare -A RESULTS
declare -A DURATIONS

# --- STEP 1: CT LINT ---
if [[ "$INSTALL_ONLY" == false ]]; then
  echo ""
  LINT_START=$(date +%s)
  if [[ -n "$TARGET_BRANCH" ]]; then
    echo -e "${CYAN}[STEP 1] Running ct lint with version bump check against '$TARGET_BRANCH'...${RESET}"
    LINT_CMD=(ct lint --target-branch "$TARGET_BRANCH" --check-version-increment=true --config tests/ct.yaml)
  else
    echo -e "${CYAN}[STEP 1] Running ct lint across all charts ('ct lint --all')...${RESET}"
    LINT_CMD=(ct lint --all --config tests/ct.yaml)
  fi

  if "${LINT_CMD[@]}"; then
    RESULTS["lint"]="PASS"
    echo -e "${GREEN}✔︎ ct lint succeeded${RESET}"
  else
    RESULTS["lint"]="FAIL"
    echo -e "${RED}✘ ct lint failed${RESET}"
    exit 1
  fi
  LINT_END=$(date +%s)
  DURATIONS["lint"]=$((LINT_END - LINT_START))
fi

if [[ "$LINT_ONLY" == true ]]; then
  echo ""
  echo -e "${GREEN}${BOLD}Linting complete in ${DURATIONS["lint"]}s.${RESET}"
  exit 0
fi

# --- STEP 2: INSTALL MATRIX ---
STEP=2
for entry in "${CHART_GROUPS[@]}"; do
  IFS='|' read -r GNAME GCHARTS GNAMESPACE GSETARGS <<< "$entry"

  # Filter by target group if requested
  if [[ "$TARGET_GROUP" != "all" && "$TARGET_GROUP" != "$GNAME" ]]; then
    continue
  fi

  CLUSTER_NAME="test-${GNAME}"
  echo ""
  echo -e "${BOLD}-----------------------------------------------------------------${RESET}"
  echo -e "${CYAN}[STEP $STEP] Testing Group: ${BOLD}$GNAME${RESET}"
  echo -e "${CYAN}Charts: $GCHARTS${RESET}"
  if [[ -n "$GNAMESPACE" ]]; then
    echo -e "${CYAN}Namespace: $GNAMESPACE${RESET}"
  fi
  echo -e "${BOLD}-----------------------------------------------------------------${RESET}"
  G_START=$(date +%s)

  # 1. Clean up any stale cluster with the same name before starting
  kind delete cluster --name "$CLUSTER_NAME" >/dev/null 2>&1 || true

  # 2. Create fresh Kind cluster
  echo -e "==> Creating clean Kind cluster: ${BOLD}$CLUSTER_NAME${RESET} (k8s: $KIND_IMAGE)..."
  kind create cluster --name "$CLUSTER_NAME" --image "$KIND_IMAGE"

  # 3. Apply group prerequisites
  echo -e "==> Executing setup script: ./tests/setup-group.sh $GNAME..."
  if ! ./tests/setup-group.sh "$GNAME"; then
    echo -e "${RED}✘ Group $GNAME failed during prerequisite setup${RESET}"
    if [[ "$KEEP_CLUSTER" == false ]]; then
      echo -e "==> Deleting Kind cluster: $CLUSTER_NAME..."
      kind delete cluster --name "$CLUSTER_NAME" >/dev/null 2>&1 || true
    else
      echo -e "${YELLOW}Notice: Kind cluster '$CLUSTER_NAME' retained for inspection.${RESET}"
      echo -e "${YELLOW}Inspect via: kubectl cluster-info --context kind-$CLUSTER_NAME${RESET}"
    fi
    exit 1
  fi

  # 4. Run ct install
  echo -e "==> Running ct install for $GNAME..."
  EXTRA_ARGS=()
  if [[ -n "$GNAMESPACE" ]]; then
    EXTRA_ARGS+=(--namespace "$GNAMESPACE")
  fi
  if [[ -n "${GSETARGS:-}" ]]; then
    EXTRA_ARGS+=(--helm-extra-set-args "$GSETARGS")
  fi

  if ct install --config tests/ct-install.yaml --charts "$GCHARTS" "${EXTRA_ARGS[@]}"; then
    RESULTS["$GNAME"]="PASS"
    echo -e "${GREEN}✔︎ Group $GNAME passed installation tests${RESET}"
  else
    RESULTS["$GNAME"]="FAIL"
    echo -e "${RED}✘ Group $GNAME failed installation tests${RESET}"
    if [[ "$KEEP_CLUSTER" == true ]]; then
      echo -e "${YELLOW}Notice: Kind cluster '$CLUSTER_NAME' retained for inspection.${RESET}"
      echo -e "${YELLOW}Inspect via: kubectl cluster-info --context kind-$CLUSTER_NAME${RESET}"
    else
      kind delete cluster --name "$CLUSTER_NAME" >/dev/null 2>&1 || true
    fi
    exit 1
  fi

  # 5. Clean up Kind cluster if not instructed to keep it
  if [[ "$KEEP_CLUSTER" == false ]]; then
    echo -e "==> Deleting Kind cluster: $CLUSTER_NAME..."
    kind delete cluster --name "$CLUSTER_NAME" >/dev/null 2>&1 || true
  else
    echo -e "${YELLOW}Notice: Kind cluster '$CLUSTER_NAME' retained for inspection.${RESET}"
    echo -e "${YELLOW}Inspect via: kubectl cluster-info --context kind-$CLUSTER_NAME${RESET}"
  fi

  G_END=$(date +%s)
  DURATIONS["$GNAME"]=$((G_END - G_START))
  STEP=$((STEP + 1))
done

OVERALL_END=$(date +%s)
TOTAL_DURATION=$((OVERALL_END - OVERALL_START))

# --- SUMMARY REPORT ---
echo ""
echo -e "${BOLD}=================================================================${RESET}"
echo -e "${BOLD}                 LOCAL CI TEST RUN SUMMARY                       ${RESET}"
echo -e "${BOLD}=================================================================${RESET}"
printf "%-28s | %-8s | %-12s\n" "Component / Group" "Status" "Duration"
echo "-----------------------------------------------------------------"
if [[ "$INSTALL_ONLY" == false ]]; then
  printf "%-28s | ${GREEN}%-8s${RESET} | %-12s\n" "ct lint (all charts)" "${RESULTS["lint"]}" "${DURATIONS["lint"]}s"
fi

for entry in "${CHART_GROUPS[@]}"; do
  IFS='|' read -r GNAME GCHARTS GNAMESPACE GSETARGS <<< "$entry"
  if [[ -n "${RESULTS["$GNAME"]:-}" ]]; then
    STATUS_COLOR="${GREEN}"
    [[ "${RESULTS["$GNAME"]}" == "FAIL" ]] && STATUS_COLOR="${RED}"
    printf "%-28s | ${STATUS_COLOR}%-8s${RESET} | %-12s\n" "$GNAME" "${RESULTS["$GNAME"]}" "${DURATIONS["$GNAME"]}s"
  fi
done
echo "-----------------------------------------------------------------"
printf "Total Execution Time: %ds (approx %dm %ds)\n" "$TOTAL_DURATION" $((TOTAL_DURATION / 60)) $((TOTAL_DURATION % 60))
echo -e "${BOLD}=================================================================${RESET}"
