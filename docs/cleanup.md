# Cleanup

## Normal path

```bash
make down
```

`scripts/teardown.sh` does, in order:

1. Deletes the `loadgen` Job (if any).
2. `terraform -chdir=terraform/platform destroy`: uninstalls the `llm`, `keda` and `kps` Helm releases.
3. `terraform -chdir=terraform/infra destroy`: deletes node pools, the GKE cluster, the models bucket
   **including the weights** (`force_destroy`, soft delete disabled), both Artifact Registry repos
   (including the cached vLLM image), the node service account and IAM bindings, the VPC/subnet
   (and Cloud NAT if `private_nodes = true`).
4. Runs `scripts/check-orphans.sh` and exits non-zero if anything billable is left.

APIs enabled by Terraform are left enabled (`disable_on_destroy = false`); they cost nothing.

## If `make down` fails

```bash
make nuke       # gcloud-deletes the cluster, drops platform state, destroys the infra stage
make orphans    # verify
```

Typical causes: the cluster was already deleted (the Helm provider can't connect), or your
`gcloud` access token expired mid-destroy (re-run `gcloud auth application-default login`).

## Verify by hand

```bash
P=<project-id>
gcloud container clusters list --project $P
gcloud compute instances list --project $P
gcloud compute disks list --project $P --filter="-users:*"       # unattached disks
gcloud compute forwarding-rules list --project $P                 # load balancers (none expected)
gcloud compute addresses list --project $P                        # static IPs (none expected)
gcloud storage buckets list --project $P
gcloud artifacts repositories list --project $P
```

All of these should be empty for a dedicated POC project.

## Cost traps

| Trap | Why it happens | Prevention in this repo |
|---|---|---|
| GPU node left running | test ended at 1 replica, cluster kept | `make down` deletes the cluster; `GPUIdleWhileRunning` alert |
| Orphaned load balancer | a `type: LoadBalancer` Service deleted after the cluster | no LoadBalancers/Ingress at all (port-forward only); HTTP LB add-on disabled |
| Orphaned PD disks | PVCs with `Retain` | no PVCs: Prometheus/Grafana use ephemeral storage |
| 7-day soft-deleted weights | GCS soft delete default | `soft_delete_policy` retention 0 |
| Managed Prometheus samples | managed collection scraping everything | disabled on the cluster |
| Second GKE cluster fee | free tier covers one zonal cluster per billing account | zonal cluster; delete when done |

Set a budget alert on the project (e.g. $10) as a backstop: Billing → Budgets & alerts.
