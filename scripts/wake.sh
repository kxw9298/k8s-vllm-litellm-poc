#!/usr/bin/env bash
# Set KEDA's minReplicaCount at runtime.
#   wake.sh 1  -> bring vLLM back from zero (vLLM metrics don't exist at zero replicas,
#                 so nothing else can trigger scale-from-zero in this POC)
#   wake.sh 0  -> allow scale-to-zero again
# Note: the next `terraform apply` of the platform stage resets this to var.min_replicas.
source "$(dirname "$0")/lib.sh"
need kubectl
MIN="${1:-1}"
kubectl -n "$NS" patch scaledobject vllm --type merge -p "{\"spec\":{\"minReplicaCount\":${MIN}}}"
c_ok "minReplicaCount=$MIN"
