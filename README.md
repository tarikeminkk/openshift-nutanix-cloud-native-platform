# OpenShift on Nutanix - Multi-Cluster Cloud Native Platform

An infrastructure and platform engineering lab built on Nutanix AHV,
Red Hat OpenShift and Kubernetes.

The platform combines persistent storage, infrastructure provisioning,
automated CI/CD, centralized GitOps, multi-cluster management,
governance, automatic remediation and observability.

## Platform Overview

The environment manages three Kubernetes clusters and seven nodes
through a centralized management platform.

| Cluster | Distribution | Nodes | Purpose |
|---|---|---:|---|
| local-cluster | OpenShift 4.20.49 | 3 | ACM Hub, CI/CD, GitOps and Monitoring |
| tarik-ocp-managed | OpenShift 4.20.8 | 1 | Managed Single Node OpenShift |
| baremetal-k8s | Kubernetes 1.34.10 | 3 | External Managed Kubernetes |

![ACM Managed Clusters](docs/images/acm-clusters.png)

### Technology Stack

| Category | Technology |
|---|---|
| Virtualization | Nutanix AHV |
| Container Platform | Red Hat OpenShift 4.20 |
| Kubernetes | v1.33.x / v1.34.10 |
| Storage | Nutanix CSI |
| Networking | OVN-Kubernetes, NMState |
| Database | PostgreSQL 16 |
| Application | Python, Flask |
| Container Build | Buildah |
| CI/CD | Tekton |
| Container Registry | GitHub Container Registry |
| GitOps | Argo CD / ApplicationSet |
| Multi-Cluster Management | Red Hat ACM / MCE |
| Governance | ACM Configuration Policy |
| Provisioning | Nutanix REST API / Assisted Installer |
| Automation | Bash, REST API, JSON, YAML |
| Metrics | Prometheus |
| Dashboards | Grafana |

## Platform Architecture

```mermaid
flowchart TD
    GitHub["GitHub Repository"] --> Tekton["Tekton CI/CD"]
    Tekton --> GHCR["GitHub Container Registry"]
    Tekton --> GitHub
    GitHub --> Argo["Argo CD / ApplicationSet"]

    PC["Nutanix Prism Central API"] --> AHV["Nutanix AHV"]

    subgraph Hub["OpenShift Hub"]
        ACM["Red Hat ACM"]
        Assisted["Assisted Installer"]
        Argo
        Governance["Governance"]
        Inventory["Inventory Application"]
        Database["PostgreSQL"]
        Monitoring["Prometheus / Grafana"]
    end

    AHV --> Hub
    AHV --> SNO["Managed OpenShift SNO"]
    Assisted --> SNO

    ACM --> SNO
    ACM --> K8S["External Kubernetes"]

    Argo --> Inventory
    Argo --> SNO
    Argo --> K8S

    Governance --> SNO
    Governance --> K8S
    Governance --> Inventory

    GHCR --> Inventory
    Inventory --> Database
    Monitoring --> Inventory
```

## Hub Infrastructure

The primary OpenShift hub consists of three nodes:

| Node | Role |
|---|---|
| tarik-ocp-cp01 | Control Plane / Master |
| tarik-ocp-wrk01 | Worker |
| tarik-ocp-wrk02 | Worker |

All three nodes are running and reporting Ready status.

![OpenShift Cluster Overview](docs/images/openshift-overview.png)

![OpenShift Nodes](docs/images/openshift-nodes.png)

## Nutanix CSI & Persistent Storage

One of the most involved parts of this project was integrating Nutanix CSI with OpenShift and getting persistent storage working reliably across the cluster.

The work covered CSI deployment, worker-node connectivity, dynamic provisioning, volume attachment, expansion and snapshot-based recovery.

### CSI Integration

The Nutanix CSI driver was deployed through the Nutanix CSI Operator.

- CSI Driver: `csi.nutanix.com`
- StorageClass: `nutanix-volumes`
- Provisioner: `csi.nutanix.com`
- Reclaim Policy: `Retain`
- Volume Binding: `WaitForFirstConsumer`
- Volume Expansion: Enabled
- Access Mode: ReadWriteOnce

The CSI controller and node components were checked to verify their readiness and operation.

### iSCSI Connectivity

During the integration, iSCSI connectivity between the OpenShift worker nodes and Nutanix storage services required additional configuration.

The issue was investigated through CSI logs, volume attachment resources, iSCSI connectivity checks and worker-node network routing.

NMState configurations were applied to the worker nodes to establish the required storage network routes.

After the network changes, volume attachment and filesystem mounting were successfully validated.

### Dynamic Provisioning

Dynamic provisioning was tested using PVCs in a dedicated `csi-test` namespace.

The workflow included:

1. Creating PersistentVolumeClaims.
2. Triggering dynamic volume provisioning.
3. Verifying PersistentVolume creation.
4. Attaching volumes to worker nodes.
5. Mounting the filesystems inside test workloads.

### Volume Expansion

Volume expansion was tested by increasing a test volume from 10 GiB to 15 GiB.

The process included checking the PVC capacity, volume attachment and filesystem resize status.

The filesystem expansion was successfully validated.

### Snapshot & Restore

Snapshot-based recovery was another important part of the storage testing.

The following workflow was completed:

1. Creating a VolumeSnapshot from an existing PVC.
2. Waiting for the snapshot to become ready.
3. Creating a new PVC from the snapshot.
4. Attaching the restored volume to a workload.
5. Verifying the previously written data.

The restored workload successfully read the test data:

`SNAPSHOT-RESTORE-TEST-2026`

### Persistent Storage Usage

The same Nutanix StorageClass is used by several workloads across the environment.

| Workload | PVC | Capacity |
|---|---|---:|
| PostgreSQL | data-postgresql-0 | 10 GiB |
| Grafana | platform-grafana-pvc | 5 GiB |
| CSI Test | nutanix-test-pvc | 15 GiB |
| CSI Restore | nutanix-restore-pvc | 15 GiB |
| Tekton Results | postgredb-tekton-results-postgres-0 | 1 GiB |
| Tekton Workspaces | Dynamic PVCs | 1 GiB |

![OpenShift Persistent Volume Claims](docs/images/openshift-pvc.png)

## Inventory Application

A simple inventory management application was developed using Python Flask and PostgreSQL.

The application allows users to add products and manage inventory quantities through a web interface.

### Features

- Product registration
- Inventory quantity management
- PostgreSQL database integration
- Persistent data storage
- Application health endpoint
- Prometheus metrics endpoint

### Application Endpoints

| Endpoint | Description |
|---|---|
| `/` | Inventory interface |
| `/healthz` | Application health check |
| `/metrics` | Prometheus metrics |

The application uses a PostgreSQL StatefulSet with a dedicated Nutanix CSI-backed persistent volume.

![OpenShift Application Workloads](docs/images/openshift-workloads.png)

![OpenShift Routes](docs/images/openshift-routes.png)

## Containerization

The application is packaged using Buildah and a UBI 9 Python 3.12 base image.

The container configuration includes:

- Python dependency installation
- Application source packaging
- Non-root execution
- OpenShift-compatible permissions
- Port 8080 exposure

Additional security settings are configured at the Kubernetes workload level, including dropped Linux capabilities, seccomp and resource limits.

## CI/CD – Tekton

Tekton handles the automated build and delivery process.

The `inventory-ci` pipeline connects GitHub source code, Buildah and GitHub Container Registry.

### Pipeline Workflow

```mermaid
flowchart TD
    A["GitHub Push / Webhook"] --> B["EventListener"]
    B --> C["PipelineRun"]
    C --> D["Clone Source"]
    D --> E["Buildah Image Build"]
    E --> F["Push Image to GHCR"]
    F --> G["Update GitOps Manifest"]
    G --> H["Commit Image Digest"]
    H --> I["Argo CD Sync"]
    I --> J["OpenShift Deployment"]
```

### Pipeline Stages

1. Clone the application repository.
2. Build the container image using Buildah.
3. Push the image to GHCR.
4. Retrieve the generated image digest.
5. Update the Kubernetes deployment manifest.
6. Commit the updated manifest to GitHub.
7. Trigger Argo CD reconciliation.

The pipeline was tested with successful PipelineRuns, including the complete build, push and GitOps update process.

![Tekton Pipeline](docs/images/tekton-pipeline.png)

![Tekton Pipeline Runs](docs/images/tekton-pipelines.png)

![GitHub Container Registry](docs/images/ghcr-package.png)

## GitOps – Argo CD

Argo CD manages the application deployment through the GitHub repository.

The `inventory-app` application monitors the following repository path:

`manifests/applications/inventory`

Automated synchronization and self-healing are enabled.

Whenever Tekton updates the deployment image reference in Git, Argo CD reconciles the cluster with the desired state.

The application has been verified with:

- Sync Status: Synced
- Health Status: Healthy

![Argo CD Application](docs/images/argocd-application.png)

## Multi-Cluster Management

Red Hat Advanced Cluster Management and Multicluster Engine provide
centralized management across three connected Kubernetes clusters.

Implemented capabilities:

- Managed cluster registration
- Cluster lifecycle management
- ManagedClusterSets
- Label-based Placement
- Managed service accounts
- Cluster proxy integration
- Centralized application management
- Governance and compliance

![ACM Applications](docs/images/acm-applications.png)

## OpenShift Provisioning on Nutanix AHV

A Single Node OpenShift cluster was provisioned using Nutanix Prism
Central REST APIs and Red Hat Assisted Installer.

| Resource | Configuration |
|---|---|
| OpenShift Version | 4.20.8 |
| Topology | Single Node OpenShift |
| CPU | 8 vCPU |
| Memory | 16 GiB |
| Storage | 120 GiB |
| Hypervisor | Nutanix AHV |
| Networking | Static IPv4, NMState and DNS |
| Installation | Assisted Installer |

This resource sizing is specific to the lab.

### Provisioning Workflow

```mermaid
flowchart TD
    A["Prism Central REST API"] --> B["Create Virtual Machine"]
    B --> C["Retrieve MAC Address"]
    C --> D["Configure NMState and Static IP"]
    D --> E["Create ACM Resources"]
    E --> F["Generate Discovery ISO"]
    F --> G["Upload ISO to Nutanix"]
    G --> H["Attach ISO and Boot VM"]
    H --> I["Agent Discovery and Approval"]
    I --> J["OpenShift Installation"]
    J --> K["Managed Cluster Available"]
```

The installation uses the Assisted Installer with platform type None,
rather than native Nutanix IPI integration.

![Managed OpenShift Cluster](docs/images/acm-managed-cluster.png)

### Provisioning Automation

Reusable Bash scripts were developed to automate the provisioning
workflow.

| Script | Responsibility |
|---|---|
| scripts/provision-openshift.sh | Provisioning orchestration |
| scripts/lib/nutanix.sh | Prism API and VM management |
| scripts/lib/acm.sh | ACM and NMState manifests |
| scripts/lib/install.sh | DNS, ISO and installation workflow |

Example plan:

```bash
./scripts/provision-openshift.sh --name ocp-lab-test --ip 192.168.5.30 --cpu 8 --ram 16 --disk 120 --version 4.20.8 --plan
```

Bash syntax, manifest generation and read-only Prism API checks
were successfully validated.

The manual API-based installation was completed successfully.
The full automated apply workflow has not yet been tested end to end.
Infrastructure capacity and IP availability must be verified separately.

## Centralized Multi-Cluster GitOps

ACM integrates with Argo CD through GitOpsCluster, Placement
and ManagedClusterSetBinding resources.

A single ApplicationSet dynamically generates applications
for all three selected clusters.

```mermaid
flowchart TD
    Git["GitHub Desired State"] --> AppSet["Argo CD ApplicationSet"]
    Placement["ACM Placement"] --> AppSet
    AppSet --> Hub["OpenShift Hub"]
    AppSet --> Managed["Managed OpenShift"]
    AppSet --> Kubernetes["External Kubernetes"]
```

### Deployment Validation

- Three applications generated dynamically.
- Automated synchronization enabled.
- Self-healing enabled.
- All applications reported Synced and Healthy.
- Demo application updated from version 1.0 to 1.1 through Git.
- All three applications synchronized to the new Git revision.
- Updated application content verified on both OpenShift clusters.

![Multi-Cluster GitOps](docs/images/argo-cd-applications.png)

## Governance and Compliance

ACM configuration policies provide centralized configuration
enforcement across the managed clusters.

The require-lab-namespace policy requires a dedicated test namespace
with the managed-by=acm-governance label.

### Compliance Validation

| Test | Result |
|---|---|
| Placement across three clusters | Passed |
| Inform mode detects missing namespace | NonCompliant |
| Enforce mode creates missing namespace | Passed |
| Automatic remediation | Passed |
| Final compliance state | Compliant on 3 clusters |

![Governance Overview](docs/images/acm-governance-overview.png)

![Governance Policies](docs/images/acm-governance-policies.png)

### Configuration Drift and Self-Healing

The required namespace label was manually removed from the managed
OpenShift cluster.

ACM automatically detected the configuration drift and restored
the required label without manual intervention.

```mermaid
flowchart LR
    A["Desired Configuration"] --> B["Manual Configuration Drift"]
    B --> C["ACM Detection"]
    C --> D["Automatic Remediation"]
    D --> E["Compliant"]
```

The test completed successfully without restarting workloads.

## Monitoring & Observability

Monitoring is implemented using OpenShift Prometheus and a dedicated Grafana instance.

OpenShift user workload monitoring collects application metrics through a Kubernetes ServiceMonitor.

### Application Metrics

The Flask application exposes custom metrics through `/metrics`.

Implemented metrics include:

- `inventory_http_requests_total`
- `inventory_http_request_duration_seconds`
- `inventory_database_up`
- `inventory_items_total`

The ServiceMonitor scrapes application metrics every 30 seconds.

### Grafana Dashboards

Three dashboards were created to monitor the cluster, infrastructure and application.

**1. OpenShift Cluster Overview**

Provides an overview of cluster health and resource usage.

- Node availability
- Running pods
- CPU utilization
- Memory utilization
- Namespace resource consumption
- PVC utilization

![Cluster Overview](docs/images/grafana-cluster-overview.png)

**2. Infrastructure & Performance**

Focuses on infrastructure performance and node-level metrics.

- CPU usage by node
- Memory utilization
- Network throughput
- Disk read/write activity
- Node resource consumption

![Infrastructure Performance](docs/images/grafana-infrastructure-performance.png)

![Infrastructure Performance – Additional View](docs/images/grafana-infrastructure-performance2.png)

**3. Inventory Application & SRE Observability**

Provides application-level visibility.

- Application availability
- PostgreSQL readiness
- Pod health
- Container restarts
- CPU and memory consumption
- HTTP request rate
- HTTP response duration
- Database connectivity
- Inventory record count

![Inventory Application SRE Dashboard](docs/images/grafana-inventory-sre.png)

## Validated Test Scenarios

| Capability | Status |
|---|---|
| Nutanix AHV and OpenShift | Passed |
| Nutanix CSI Dynamic Provisioning | Passed |
| Volume Expansion | Passed |
| Snapshot and Restore | Passed |
| Tekton CI/CD | Passed |
| GHCR Container Publishing | Passed |
| Inventory Application GitOps | Passed |
| API-based OpenShift Provisioning | Passed |
| Provisioning Script Plan and API Preflight | Passed |
| Fully Automated Provisioning Apply | Not Yet Tested |
| Multi-Cluster Management | Passed |
| ApplicationSet Deployment | Passed |
| Automated Git Revision Synchronization | Passed |
| Governance and Compliance | Passed |
| Automatic Remediation | Passed |
| Configuration Drift Correction | Passed |
| Monitoring and Observability | Passed |

## Repository Structure

```text
openshift-nutanix-cloud-native-platform/
├── docs/
│   └── images/
├── inventory-app/
├── manifests/
│   ├── acm/
│   ├── applications/
│   │   ├── inventory/
│   │   └── multicluster-demo/
│   ├── gitops/
│   ├── governance/
│   └── monitoring/
├── pipelines/
├── scripts/
│   ├── provision-openshift.sh
│   └── lib/
│       ├── acm.sh
│       ├── install.sh
│       └── nutanix.sh
└── README.md
```

## Security Considerations

- Keep credentials, pull secrets and kubeconfigs outside Git.
- Use trusted TLS certificates for infrastructure API access.
- Apply least-privilege access controls.
- Validate infrastructure capacity before provisioning resources.
- This project is a lab environment, not a production HA architecture.
