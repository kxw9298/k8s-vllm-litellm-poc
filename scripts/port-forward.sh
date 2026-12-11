#!/usr/bin/env bash
# Open local tunnels to Grafana, Prometheus and LiteLLM (nothing is exposed publicly).
source "$(dirname "$0")/lib.sh"
need kubectl terraform

pids=()
cleanup() { kill "${pids[@]}" 2>/dev/null || true; }
trap cleanup EXIT INT TERM

kubectl -n monitoring port-forward svc/kps-grafana 3000:80 >/dev/null 2>&1 & pids+=($!)
kubectl -n monitoring port-forward svc/kps-prometheus 9090:9090 >/dev/null 2>&1 & pids+=($!)
kubectl -n "$NS" port-forward svc/litellm 4000:4000 >/dev/null 2>&1 & pids+=($!)
sleep 2

cat <<EOF
Grafana     http://localhost:3000   user: admin   password: $(tf_out "$PLATFORM_DIR" grafana_admin_password)
            Dashboards > LLM Serving > "vLLM Serving & Autoscaling" and "LiteLLM Gateway"
Prometheus  http://localhost:9090   (Alerts tab shows the llm-alerts rules)
LiteLLM     http://localhost:4000   key: run 'make key'

Ctrl-C to close the tunnels.
EOF
wait
