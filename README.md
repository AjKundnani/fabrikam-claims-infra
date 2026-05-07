# Fabrikam Health — Claims Processing Infrastructure

Greenfield infrastructure for Fabrikam Health's claims processing platform on Azure.

## Architecture

| Tier | Resource | SKU | Purpose |
|------|----------|-----|----------|
| API | VMSS (4 instances) | Standard_D8s_v5 | Claims API processing behind Standard LB |
| Worker | VM | Standard_E16s_v5 | Long-running claims batch processor (PHI) |
| Data | VM (SQL Server) | Standard_E32s_v5 | Claims database (SQL Server 2022 Enterprise) |

## Network Topology

- VNet: `10.50.0.0/16`
  - `snet-api`: `10.50.1.0/24` — API VMSS + Load Balancer
  - `snet-worker`: `10.50.2.0/24` — Claims worker VM
  - `snet-data`: `10.50.3.0/24` — SQL Server VM

## Deployment

Infrastructure is deployed via GitHub Actions on push to `main`.

### Prerequisites

- Azure subscription with resource group `rg-fabrikam-claims` in `westus3`
- GitHub Actions secrets configured:
  - `AZURE_CLIENT_ID` — Service principal / federated identity
  - `AZURE_TENANT_ID` — Azure AD tenant
  - `VM_ADMIN_PASSWORD` — VM administrator password

### CI/CD Pipeline

| Stage | Trigger | Action |
|-------|---------|--------|
| Validate | Every PR | Bicep lint + what-if |
| Deploy | Push to main | `az deployment group create` |

## Resource Group

- **Name**: `rg-fabrikam-claims`
- **Region**: `westus3`
- **Subscription**: `d978fb46-d408-4e80-b1a1-db3bb535cfba`
