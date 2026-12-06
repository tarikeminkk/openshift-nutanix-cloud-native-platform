# OpenShift on Nutanix – Cloud Native Platform

A cloud-native enterprise platform built on Nutanix AHV and Red Hat OpenShift.

## Technology Stack

- Nutanix AHV
- Red Hat OpenShift 4.20
- Nutanix CSI
- Kubernetes NMState
- PostgreSQL 16
- Python Flask
- Podman / Buildah
- Argo CD (planned)
- Tekton CI/CD (planned)
- Prometheus / Grafana (planned)

## Architecture

The platform runs on a compact OpenShift cluster with
Nutanix persistent storage and dedicated networking.

The Inventory application uses PostgreSQL for persistent
data storage through Nutanix CSI.

## Application

Inventory Management:
- Flask-based web application
- PostgreSQL integration
- Persistent data storage
- OpenShift Route exposure
- Containerized deployment

## Project Goals

- Container image management
- GitOps with Argo CD
- CI/CD with Tekton
- Infrastructure monitoring
- Security and network policies
- Storage and recovery validation

## Project Status

Infrastructure and initial application deployment completed.
CI/CD and GitOps implementation in progress.
