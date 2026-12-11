#!/usr/bin/env bash
# shellcheck disable=SC2034  # variables are used by the scripts that source this file
# Shared helpers for the scripts in this directory.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFRA_DIR="$REPO_ROOT/terraform/infra"
PLATFORM_DIR="$REPO_ROOT/terraform/platform"
NS="${NS:-llm}"
PROM_SVC="kps-prometheus:9090"

c_info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
c_warn() { printf '\033[1;33m[warn]\033[0m %s\n' "$*" >&2; }
c_err()  { printf '\033[1;31m[error]\033[0m %s\n' "$*" >&2; }
c_ok()   { printf '\033[1;32m[ok]\033[0m %s\n' "$*"; }

need() {
  for bin in "$@"; do
    command -v "$bin" >/dev/null 2>&1 || { c_err "missing required tool: $bin"; exit 1; }
  done
}

# terraform output from a stage; empty string if not applied yet.
tf_out() {
  local dir="$1" name="$2"
  terraform -chdir="$dir" output -raw "$name" 2>/dev/null || true
}

# Read a "key = "value"" line from terraform/infra/terraform.tfvars.
tfvar() {
  local key="$1" default="${2:-}"
  local file="$INFRA_DIR/terraform.tfvars" val=""
  [[ -f "$file" ]] && val=$(sed -n "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*\"\(.*\)\".*/\1/p" "$file" | head -1)
  echo "${val:-$default}"
}

# Instant PromQL query through the API server's service proxy (no port-forward needed).
# Prints the first sample value or "-".
prom_query() {
  local q enc
  q="$1"
  enc=$(jq -rn --arg q "$q" '$q|@uri')
  kubectl get --raw "/api/v1/namespaces/monitoring/services/${PROM_SVC}/proxy/api/v1/query?query=${enc}" 2>/dev/null \
    | jq -r '.data.result[0].value[1] // "-"' 2>/dev/null || echo "-"
}
