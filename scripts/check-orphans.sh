#!/usr/bin/env bash
# Verify nothing billable is left after `make down`. Exit code 1 if something is found.
source "$(dirname "$0")/lib.sh"
need gcloud

PROJECT_ID="${PROJECT_ID:-$(tfvar project_id)}"
CLUSTER="${CLUSTER:-vllm-poc}"
[[ -n "$PROJECT_ID" ]] || { c_err "PROJECT_ID unknown"; exit 1; }
found=0

check() {
  local what="$1"; shift
  local out
  out=$("$@" 2>/dev/null || true)
  if [[ -n "$out" ]]; then
    c_warn "$what still exists:"; echo "$out" | sed 's/^/    /'; found=1
  else
    c_ok "no $what"
  fi
}

check "GKE clusters"        gcloud container clusters list --project "$PROJECT_ID" --format='value(name,location)'
check "VM instances"        gcloud compute instances list --project "$PROJECT_ID" --filter="name~^gke-${CLUSTER}" --format='value(name,zone)'
check "unattached disks"    gcloud compute disks list --project "$PROJECT_ID" --filter="-users:*" --format='value(name,zone,sizeGb)'
check "forwarding rules"    gcloud compute forwarding-rules list --project "$PROJECT_ID" --format='value(name,region)'
check "static IPs"          gcloud compute addresses list --project "$PROJECT_ID" --format='value(name,region,status)'
check "NAT routers"         gcloud compute routers list --project "$PROJECT_ID" --filter="name~^${CLUSTER}" --format='value(name,region)'
check "POC buckets"         gcloud storage buckets list --project "$PROJECT_ID" --filter="name~${CLUSTER}-models" --format='value(name)'
check "Artifact Registry repos" gcloud artifacts repositories list --project "$PROJECT_ID" --filter="name~(dockerhub-remote|llm-images)" --format='value(name)'

if [[ $found -eq 0 ]]; then
  c_ok "project $PROJECT_ID is clean"
else
  c_warn "delete the items above (or re-run: make down / make nuke)"
  exit 1
fi
