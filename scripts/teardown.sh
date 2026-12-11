#!/usr/bin/env bash
# Destroy everything, in order: in-cluster releases -> GKE/bucket/registries/VPC.
#   teardown.sh          normal path (terraform destroy, both stages)
#   teardown.sh --force  fallback when the platform stage can't be destroyed
#                        (e.g. the cluster is already gone): deletes the cluster with gcloud,
#                        drops platform state, then destroys the infra stage.
source "$(dirname "$0")/lib.sh"
need terraform gcloud

FORCE=0
[[ "${1:-}" == "--force" ]] && FORCE=1

PROJECT_ID=$(tf_out "$INFRA_DIR" project_id)
CLUSTER=$(tf_out "$INFRA_DIR" cluster_name)
LOCATION=$(tf_out "$INFRA_DIR" cluster_location)

if [[ $FORCE -eq 0 ]]; then
  kubectl -n "$NS" delete job loadgen --ignore-not-found >/dev/null 2>&1 || true
  c_info "Destroying platform stage (Helm releases)"
  if ! terraform -chdir="$PLATFORM_DIR" destroy -auto-approve; then
    c_warn "platform destroy failed; falling back to --force"
    FORCE=1
  fi
fi

if [[ $FORCE -eq 1 ]]; then
  if [[ -n "$CLUSTER" ]] && gcloud container clusters describe "$CLUSTER" --location "$LOCATION" --project "$PROJECT_ID" >/dev/null 2>&1; then
    c_info "Deleting cluster $CLUSTER with gcloud"
    gcloud container clusters delete "$CLUSTER" --location "$LOCATION" --project "$PROJECT_ID" --quiet
  fi
  c_info "Dropping platform state (its resources lived inside the cluster)"
  rm -f "$PLATFORM_DIR"/terraform.tfstate "$PLATFORM_DIR"/terraform.tfstate.backup
fi

c_info "Destroying infra stage (cluster, node pools, bucket + weights, registries, VPC)"
terraform -chdir="$INFRA_DIR" destroy -auto-approve

c_info "Checking for anything left behind"
PROJECT_ID="$PROJECT_ID" CLUSTER="$CLUSTER" "$REPO_ROOT/scripts/check-orphans.sh"
