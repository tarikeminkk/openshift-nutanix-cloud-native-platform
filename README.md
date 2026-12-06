# OpenShift on Nutanix – Cloud Native Platform

A cloud-native platform running on Nutanix AHV and Red Hat OpenShift, built around persistent storage, automated application delivery, GitOps and infrastructure monitoring.

This project started as a hands-on lab to explore OpenShift on Nutanix and gradually evolved into a complete environment covering infrastructure, storage, application deployment and observability.

---

## Platform Overview

The platform runs on a three-node OpenShift cluster with one control-plane node and two worker nodes.

The environment includes a PostgreSQL-backed inventory application, Nutanix CSI persistent storage, automated container builds, GitOps deployment and Grafana monitoring.

### Technology Stack

| Category | Technology |
|---|---|
| Virtualization | Nutanix AHV |
| Container Platform | Red Hat OpenShift 4.20 |
| Kubernetes | v1.33.13 |
| Storage | Nutanix CSI |
| Networking | OVN-Kubernetes, NMState |
| Database | PostgreSQL 16 |
| Application | Python, Flask |
| Container Build | Buildah |
| CI/CD | Tekton |
| Container Registry | GitHub Container Registry |
| GitOps | Argo CD |
| Metrics | Prometheus |
| Dashboards | Grafana |

## Infrastructure

The OpenShift environment consists of three nodes:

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

## Repository Structure

```text
openshift-nutanix-cloud-native-platform/
│
├── docs/
│   └── images/
│
├── inventory-app/
│   ├── app.py
│   ├── Containerfile
│   └── requirements.txt
│
├── manifests/
│   ├── applications/
│   │   └── inventory/
│   └── monitoring/
│
├── pipelines/
│   ├── inventory-pipeline.yaml
│   ├── inventory-pipelinerun.yaml
│   ├── eventlistener.yaml
│   ├── triggerbinding.yaml
│   ├── triggertemplate.yaml
│   ├── trigger-rbac.yaml
│   └── git-update-manifest.yaml
│
└── README.md
```
