#!/usr/bin/env bash
# Live, one-line-per-tick view of the scaling loop:
#   vLLM queue/running/KV -> KEDA/HPA desired -> pods (ready/pending) -> GPU nodes.
# Reads Prometheus through the API server proxy, so no port-forward is needed.
# Usage: scripts/watch-scaling.sh [interval_seconds]   (Ctrl-C to stop)
source "$(dirname "$0")/lib.sh"
need kubectl jq
INTERVAL="${1:-10}"
SEL="namespace=\"$NS\""

printf '%-8s %7s %7s %6s %8s %6s %6s %7s %5s\n' TIME waiting running kv HPAdes pods ready pending gpuN
while true; do
  waiting=$(prom_query "sum(vllm:num_requests_waiting{$SEL}) or vector(0)")
  running=$(prom_query "sum(vllm:num_requests_running{$SEL}) or vector(0)")
  kv=$(prom_query "max(vllm:kv_cache_usage_perc{$SEL}) or vector(0)")
  desired=$(kubectl -n "$NS" get hpa -o jsonpath='{.items[0].status.desiredReplicas}' 2>/dev/null || true)
  pods=$(kubectl -n "$NS" get pods -l app.kubernetes.io/name=vllm --no-headers 2>/dev/null | wc -l | tr -d ' ')
  ready=$(kubectl -n "$NS" get deploy vllm -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)
  pending=$(kubectl -n "$NS" get pods -l app.kubernetes.io/name=vllm --field-selector=status.phase=Pending --no-headers 2>/dev/null | wc -l | tr -d ' ')
  gpun=$(kubectl get nodes -l cloud.google.com/gke-accelerator --no-headers 2>/dev/null | wc -l | tr -d ' ')
  printf '%-8s %7s %7s %6s %8s %6s %6s %7s %5s\n' "$(date +%T)" \
    "${waiting%.*}" "${running%.*}" "$(printf '%.2f' "${kv/-/0}" 2>/dev/null || echo -)" \
    "${desired:--}" "$pods" "${ready:-0}" "$pending" "$gpun"
  sleep "$INTERVAL"
done
