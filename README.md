# Harvester Charts

[![Harvester Charts CI](https://github.com/harvester/charts/actions/workflows/ci.yaml/badge.svg)](https://github.com/harvester/charts/actions/workflows/ci.yaml)

This repository hosts official Helm charts for [Harvester](https://github.com/harvester/harvester), the open-source hyperconverged infrastructure (HCI) software built on Kubernetes.

Published charts are automatically packaged and served through the official Helm repository at [charts.harvesterhci.io](https://charts.harvesterhci.io).

---

## Adding the Helm Repository

To consume published charts with Helm 3:

```bash
helm repo add harvester https://charts.harvesterhci.io
helm repo update
```

Search available charts:
```bash
helm search repo harvester
```

---

## Chart Categories & Deployment Targets

Charts in this repository target three distinct runtime environments:

| Deployment Target | Description | Charts Included |
| :--- | :--- | :--- |
| **Harvester Host Cluster** | Core controllers and operators deployed into the bare-metal Harvester management / hypervisor cluster (typically in `harvester-system`). | • **Storage:** `harvester-node-disk-manager`, `harvester-networkfs-manager`<br>• **Networking:** `harvester-load-balancer`, `harvester-network-controller`, `harvester-vm-dhcp-controller`<br>• **CNI:** `kubeovn-operator-crd`, `kubeovn-operator`<br>• **Node & Hardware:** `harvester-node-manager`, `harvester-pcidevices-controller`, `nvidia-driver-runtime`<br>• **Management:** `harvester-upgrade-manager`, `harvester-seeder`, `harvester-resource-health-controller`, `harvester-vm-import-controller` |
| **Guest Cluster** | Deployed into Kubernetes tenant clusters (RKE2/K3s) running on Harvester VMs to provide cloud provider integration and volume provisioning. | • `harvester-cloud-provider`<br>• `harvester-csi-driver`<br>• `harvester-csi-driver-lvm` |
| **External Rancher Manager** | Deployed onto the central Rancher management cluster to provide RBAC integration and RoleTemplates for managing Harvester via Rancher UI. | • `harvester-rbac` |

*Note: `vcluster` is deprecated. `forklift-operator` and `rancher-k3k` are excluded from generic installation tests.*

---

## Branch Strategy & Release Lifecycle

This repository utilizes branches aligned with Harvester release cadences:

* **`master` branch**: Hosts the latest development manifests.
  * Charts on `master` use development versions (e.g. `0.0.0-dev` or `x.y.z-dev.x`).
  * **CI Behavior on `master`:** Only the **given / changed chart** is tested in CI (rather than testing all charts). Version increment checks are skipped (`--check-version-increment=false`), and releases are not published from `master`.
* **`release` branch**: Tracks the latest release line and is used to release charts for current Harvester versions. Out-of-band (OOB) charts (`harvester-cloud-provider`, `harvester-csi-driver`, `harvester-csi-driver-lvm`, and `harvester-rbac`) are released directly from this branch.
  * **CI Behavior on `release`:** Chart version increments are strictly validated on releases, and merging automatically packages and releases newly bumped charts to GitHub Releases and GitHub Pages.
* **`release-<version>` branches**: Maintained for active on-going release stabilization lines and previous versions (e.g. `release-v1.10`, `release-v1.4`, `release-1.3`).
  * **CI Behavior on `release-<version>`:** Version increment checks are skipped (`--check-version-increment=false`). This allows developers to backport bug fixes and sync CRDs/manifests without modifying the chart version, while Release Captains cut orchestrated batch RC releases (e.g. `1.10.0-rc4`).

---

## Development Workflow: Syncing CRDs & Dev Charts from Sub-Repositories (Host Charts Only)

> **Important Scope:** This workflow applies specifically to **Harvester Host Charts** (such as `harvester-network-controller`, `harvester-node-manager`, `harvester-node-disk-manager`, `harvester-load-balancer`, `harvester-upgrade-manager`, etc.) that are bundled as subchart dependencies inside the main Harvester umbrella chart ([`deploy/charts/harvester/Chart.yaml`](https://github.com/harvester/harvester/blob/master/deploy/charts/harvester/Chart.yaml)).  
> Out-of-band (OOB) charts (`harvester-cloud-provider`, `harvester-csi-driver`, `harvester-csi-driver-lvm`, and `harvester-rbac`) are not part of the Harvester umbrella chart and follow their own independent release lifecycles directly on the `release` branch.

Updating host charts is a multi-step, multi-repository process spanning sub-repositories, `harvester/charts` (`master`, `release`, `release-v1.x`), and the main `harvester/harvester` repository.

When developing features or fixing bugs in sub-repositories (such as `harvester/network-controller`, `harvester/node-manager`, `harvester/node-disk-manager`, etc.), changes to CRDs, API definitions, or chart templates follow this lifecycle:

```text
  Sub-Repo               harvester/charts          harvester/charts         harvester/charts       charts.harvesterhci.io       harvester/harvester
(e.g. network-ctrl)          (master)                  (release)             (release-v1.x)           (Helm Registry)               (Main Repo)
        │                        │                         │                        │                        │                           │
  [1] Merge CRDs/API             │                         │                        │                        │                           │
      in sub-repo                │                         │                        │                        │                           │
      (image: master-head)       │                         │                        │                        │                           │
        │                        │                         │                        │                        │                           │
        │── 2. Sync CRDs ───────>│                         │                        │                        │                           │
        │      & templates (PR)  │                         │                        │                        │                           │
        │                        │                         │                        │                        │                           │
        │                        │── 3. Sync & bump ──────>│                        │                        │                           │
        │                        │      floating dev ver   │                        │                        │                           │
        │                        │      (e.g. 1.11.0-dev.1)│                        │                        │                           │
        │                        │      (tag: master-head) │                        │                        │                           │
        │                        │                         │                        │                        │                           │
        │                        │                         │── 4. Publish dev ──────┼───────────────────────>│                           │
        │                        │                         │      chart (.tgz)      │                        │                           │
        │                        │                         │      via GHA release   │                        │                           │
        │                        │                         │                        │                        │                           │
        │                        │                         │                        │                        │── 5. Update dev chart ───>│
        │                        │                         │                        │                        │      dependency in        │
        │                        │                         │                        │                        │      Chart.yaml & lock    │
        │                        │                         │                        │                        │                           │
        │                        │── 6. (If active RC) ────┼───────────────────────>│                        │                           │
        │                        │      Sync manifests     │                        │ (Do NOT bump version;  │                           │
        │                        │      backport (PR)      │                        │  Release Captain cuts  │                           │
        │                        │                         │                        │  RC batch release)     │                           │
        │                        │                         │                        │                        │                           │
        │                        │                         │                        │── 7. Release Captain ─>│                           │
        │                        │                         │                        │      batch bumps RC    │                           │
        │                        │                         │                        │      (e.g. 1.10.0-rc4) │                           │
        ▼                        ▼                         ▼                        ▼                        ▼                           ▼
```

### Step-by-Step Procedure:

1. **Sub-Repository Merged:**  
   Develop feature or bugfix, update CRD schemas, and merge PR in the sub-repository (e.g. `harvester/network-controller`). CI in the sub-repository builds and pushes the container image tagged as `master-head`.

2. **Sync to `harvester/charts` (`master` branch):**  
   Copy the updated CRD manifests and templates to the corresponding chart directory on `master` (e.g. `charts/harvester-network-controller/templates/crds/...`).
   * On `master`, the chart uses a base development version (e.g. `0.0.0-dev`).
   * CI on `master` tests only the changed chart without enforcing version increments.
   * Open a PR to `master` and merge it.

3. **Sync & Release on `harvester/charts` (`release` branch):**  
   Sync the same manifest changes to the `release` branch.
   * **Increment the chart version** in `charts/<chart-name>/Chart.yaml` to the next floating development version (e.g. `1.11.0-dev.0` &rarr; `1.11.0-dev.1`).
   * **Keep container image tag as `master-head`:**  
     In `values.yaml`, the image tag remains `master-head` (or the default appVersion) so that testing and ISO builds continue pulling the latest development binaries built from the controller's master branch. Only the Helm chart `version` floats and increments so that a new Helm package (`.tgz`) is published.
   * Open a PR targeting `release` and merge it.
   * Once merged, GitHub Actions packages and publishes the chart (e.g. `harvester-network-controller-1.11.0-dev.1.tgz`) to `https://charts.harvesterhci.io`.

4. **Update the Main Harvester Repository (`harvester/harvester`):**  
   In `harvester/harvester`, update the dependency version in [`deploy/charts/harvester/Chart.yaml`](https://github.com/harvester/harvester/blob/master/deploy/charts/harvester/Chart.yaml):
   ```yaml
   - name: harvester-network-controller
     version: 1.11.0-dev.1
     repository: https://charts.harvesterhci.io
   ```
   * Run `helm dependency update deploy/charts/harvester/` to regenerate `Chart.lock`.
   * Submit a PR to `harvester/harvester`. Main repo CI, development installations, and ISO builds will now consume the updated CRDs and templates while pulling the latest `master-head` controller images.

5. **Syncing to Active On-Going Release Branches (`release-v1.x`, e.g. `release-v1.10`):**  
   When an active release line is in its Release Candidate (RC) stabilization cycle (e.g. `release-v1.10` for Harvester v1.10.0), bug fixes and CRD updates must also be backported to that on-going release branch:
   * **CRITICAL RULE FOR DEVELOPERS:** Sync the manifests and templates, but **DO NOT modify the chart `version` or `appVersion`** in this PR. Developers only ensure that template and CRD contents are accurately synced and merged.
   * **Release Captain Batch RC Cuts:** When an official Release Candidate milestone is cut (e.g. `v1.10.0-rc1` &rarr; `v1.10.0-rc2` &rarr; `v1.10.0-rc3` &rarr; `v1.10.0-rc4`), the **Release Captain** (or automated bot) executes an orchestrated batch version bump across all charts on the on-going release branch (e.g., bumping all charts to `1.10.0-rc4`, as seen in commit [`247a533`](https://github.com/harvester/charts/commit/247a533703d803a2047fc26f34a6890f6b5f8ca4)) to publish the official RC charts in tandem with Harvester.

---

## Releasing Production Charts

### Scenario A: Release a Chart for the Latest Version
1. **Update `master` (if manifests changed):**  
   Update the chart manifests in the corresponding directory under `charts/` on `master` branch (e.g. `charts/harvester-node-disk-manager`). If there are no manifest changes, skip this step.
2. **Update `release` branch:**  
   Update the chart manifests and increment the `version` field in `charts/<chart-name>/Chart.yaml` following [Semantic Versioning](https://semver.org/) on the `release` branch.
3. **Automated Publishing:**  
   Once the PR is merged into `release`, GitHub Actions detects the new version, packages the chart, creates a GitHub Release, and updates the Helm repository index on `gh-pages`.

### Scenario B: Release a Chart for a Previous Maintenance Version
1. Identify the corresponding release branch matching the Harvester maintenance line (e.g. `release-1.3` for Harvester v1.3.x).
2. Update the chart manifests and increment the `version` field in `Chart.yaml` on that `release-<version>` branch following Semantic Versioning.
3. Open a PR against that release branch. Merging triggers the automated release.

---

## Out-of-Band (OOB) Charts

Four charts in this repository are **Out-of-Band (OOB)** charts. They are not bundled inside the core Harvester OS release ISO, but rather operate on independent release lifecycles and are released directly from the `release` branch:

1. **`harvester-cloud-provider`**: Deployed into tenant/guest Kubernetes clusters (RKE2/K3s) on Harvester VMs to provide Cloud Provider integration (load balancing, IPAM via `kube-vip`, node lifecycle).
2. **`harvester-csi-driver`**: Deployed into tenant/guest Kubernetes clusters to provision persistent storage volumes backed by Harvester Longhorn storage.
3. **`harvester-csi-driver-lvm`**: Deployed into tenant/guest Kubernetes clusters to provide high-performance local LVM-backed persistent volume storage.
4. **`harvester-rbac`**: Deployed onto external Rancher Manager clusters to provide Harvester RoleTemplates, cluster management RBAC, and Rancher UI permissions.

### Bumping `kube-vip` Images

`kube-vip` is a subchart dependency used by `harvester-cloud-provider`. Its default image is pulled from `rancher/mirrored-kube-vip-kube-vip-iptables`.

When upstream `kube-vip` releases new images, [rancher/image-mirror](https://github.com/rancher/image-mirror) creates automated PRs to mirror the image. If an upstream image is needed urgently before automated sync merges, refer to existing manual sync PRs (e.g. [image-mirror#1075](https://github.com/rancher/image-mirror/pull/1075)) to mirror the required tags.

---

## Continuous Integration (CI) Architecture

The GitHub Actions workflow (`.github/workflows/ci.yaml`) provides fast, reliable, and isolated validation:

```text
                             [Job 1: lint]
                      (ct lint across all charts, ~8s)
                                    │
    ┌────────────────┬──────────────┼──────────────┬────────────────┐
    ▼                ▼              ▼              ▼                ▼
[guest-cluster] [guest-lvm]  [rancher-mgr]  [harv-storage]   [harv-network] ...
  (Kind K8s 1.31)  (Kind K8s 1.31) (Kind K8s 1.31) (Kind K8s 1.31)  (Kind K8s 1.31)
    │                │              │              │                │
    └────────────────┴──────────────┼──────────────┴────────────────┘
                                    ▼
                             [Job 3: release]
                   (Runs on release* push via chart-releaser)
```

1. **Lint Job:**  
   Executes chart linting, YAML validation, and Yamale schema checks in ~8 seconds.
   * **Adaptive Version Guard:** When charts are modified on `release` branch, version increments are strictly enforced relative to the base branch. When no charts are changed (e.g., test or documentation PRs) or when PRs target `master` or ongoing `release-v1.x` branches, the version guard is skipped so unrelated changes and backports are never blocked.
2. **Install Matrix Job:**  
   Deploys charts into **9 isolated Kind clusters** (Kubernetes v1.31.2) running in parallel. Testing charts in their respective domain clusters eliminates cross-contamination (such as StorageClass webhook conflicts and host network contention).
3. **Release Job:**  
   Gated by `lint` and `install-matrix`. Uses `helm/chart-releaser-action` with concurrency locks to publish charts to `gh-pages` safely.

---

## Testing Locally (`tests/run-ci-locally.sh`)

You can test any chart or replicate the entire CI test suite on your local development machine or VM using `tests/run-ci-locally.sh`.

### Prerequisites

* [Docker](https://docs.docker.com/engine/install/) (daemon running)
* [Kind](https://kind.sigs.k8s.io/) (>= v0.20+, tested with v0.22+)
* [Helm](https://helm.sh/docs/intro/install/) (>= v3.14+)
* [kubectl](https://kubernetes.io/docs/tasks/tools/) (>= v1.28+)
* [chart-testing (`ct`)](https://github.com/helm/chart-testing) (>= v3.10+)
* Python packages: `yamale` (>= 6.0) and `yamllint` (`pip install yamale yamllint`)

### Common Usage Examples

```bash
# 1. Run static linting only across all charts (~8s, no Kind cluster needed)
./tests/run-ci-locally.sh --lint-only

# 2. Test a specific chart group (automatically provisions and tears down clean Kind cluster)
./tests/run-ci-locally.sh -g guest-cluster

# 3. Test a specific chart directly (automatically maps to its domain group)
./tests/run-ci-locally.sh -c harvester-csi-driver

# 4. Keep the Kind cluster alive after testing for live debugging with kubectl
./tests/run-ci-locally.sh -c harvester-csi-driver-lvm --keep-cluster

# 5. Validate version increments against a target branch
./tests/run-ci-locally.sh --target-branch release

# 6. Run the full test suite (lint + all 9 isolated install groups sequentially)
./tests/run-ci-locally.sh
```

View all available options and groups:
```bash
./tests/run-ci-locally.sh --help
```

---

## License

This project is licensed under the [Apache 2.0 License](LICENSE).
