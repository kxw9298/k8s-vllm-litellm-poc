#!/usr/bin/env bash
# Run before the 1-hour window: tools, auth, billing and (most importantly) Spot L4 quota.
source "$(dirname "$0")/lib.sh"

need gcloud terraform kubectl jq
command -v gke-gcloud-auth-plugin >/dev/null 2>&1 \
  || c_warn "gke-gcloud-auth-plugin not found: gcloud components install gke-gcloud-auth-plugin"

PROJECT_ID="${PROJECT_ID:-$(tfvar project_id)}"
REGION="${REGION:-$(tfvar region us-central1)}"
GPU_MAX="${GPU_MAX:-2}"
[[ -n "$PROJECT_ID" ]] || { c_err "set project_id in terraform/infra/terraform.tfvars (or PROJECT_ID=...)"; exit 1; }
c_info "project=$PROJECT_ID region=$REGION"

terraform version | head -1
gcloud auth application-default print-access-token >/dev/null 2>&1 \
  && c_ok "application-default credentials present (used by Terraform)" \
  || { c_err "run: gcloud auth application-default login"; exit 1; }

billing=$(gcloud billing projects describe "$PROJECT_ID" --format='value(billingEnabled)' 2>/dev/null || echo "unknown")
[[ "$billing" == "True" ]] && c_ok "billing enabled" || c_warn "billing enabled: $billing (free-trial accounts get no GPU quota)"

# Terraform reads the project (Resource Manager) at plan time and quota needs Compute, so these two
# must be on before the first apply. Enabling APIs is free; Terraform enables the rest.
enabled=$(gcloud services list --project "$PROJECT_ID" --enabled --format='value(config.name)' 2>/dev/null || true)
for api in cloudresourcemanager.googleapis.com compute.googleapis.com; do
  if ! grep -q "^${api}$" <<<"$enabled"; then
    c_info "enabling $api (free, needed before the first terraform plan)"
    gcloud services enable "$api" --project "$PROJECT_ID"
  fi
done

c_info "GPU quota (need >= $GPU_MAX for the scale-out test)"
gcloud compute regions describe "$REGION" --project "$PROJECT_ID" --format=json \
  | jq -r '.quotas[] | select(.metric=="PREEMPTIBLE_NVIDIA_L4_GPUS" or .metric=="NVIDIA_L4_GPUS")
           | "\(.metric): limit=\(.limit) usage=\(.usage)"'
gcloud compute project-info describe --project "$PROJECT_ID" --format=json \
  | jq -r '.quotas[] | select(.metric=="GPUS_ALL_REGIONS") | "\(.metric): limit=\(.limit) usage=\(.usage)"'

spot_limit=$(gcloud compute regions describe "$REGION" --project "$PROJECT_ID" --format=json \
  | jq -r '[.quotas[] | select(.metric=="PREEMPTIBLE_NVIDIA_L4_GPUS") | .limit][0] // 0')
global_limit=$(gcloud compute project-info describe --project "$PROJECT_ID" --format=json \
  | jq -r '[.quotas[] | select(.metric=="GPUS_ALL_REGIONS") | .limit][0] // 0')
if (( ${spot_limit%.*} < GPU_MAX )) || (( ${global_limit%.*} < GPU_MAX )); then
  c_warn "request quota first: PREEMPTIBLE_NVIDIA_L4_GPUS (in $REGION) and GPUS_ALL_REGIONS >= $GPU_MAX"
  echo "  Console: IAM & Admin > Quotas & System Limits. Approval can take hours to a day."
else
  c_ok "Spot L4 quota looks sufficient"
fi
