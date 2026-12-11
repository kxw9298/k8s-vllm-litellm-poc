#!/usr/bin/env bash
# Optional, run BEFORE the 1-hour window: copy the vLLM image into the standard Artifact
# Registry repo (llm-images) with Cloud Build + gcrane, entirely inside GCP. Images in a
# standard AR repo are the safest bet for GKE Image streaming (faster cold starts).
# Then set in terraform/platform: vllm_image_override = "<printed image>".
#
# Needs the infra stage applied (creates the repo) and the Cloud Build API enabled.
source "$(dirname "$0")/lib.sh"
need gcloud terraform

TAG="${1:-v0.32.0-cu129}"
PROJECT_ID=$(tf_out "$INFRA_DIR" project_id)
REPO=$(tf_out "$INFRA_DIR" images_repo)
[[ -n "$REPO" ]] || { c_err "apply the infra stage first (make infra)"; exit 1; }
SRC="docker.io/vllm/vllm-openai:${TAG}"
DST="${REPO}/vllm-openai:${TAG}"

gcloud services enable cloudbuild.googleapis.com --project "$PROJECT_ID"
c_info "Copying $SRC -> $DST (Cloud Build, ~5-10 min)"
gcloud builds submit --no-source --project "$PROJECT_ID" --timeout=1800s \
  --config=/dev/stdin <<EOF
steps:
  - name: gcr.io/go-containerregistry/gcrane
    args: ["cp", "${SRC}", "${DST}"]
EOF
c_ok "mirrored. In terraform/platform/terraform.tfvars set:"
echo "  vllm_image_override = \"${DST}\""
