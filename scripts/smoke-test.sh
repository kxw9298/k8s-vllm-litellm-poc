#!/usr/bin/env bash
# End-to-end check: client -> LiteLLM -> vLLM. Waits for a ready vLLM replica first.
source "$(dirname "$0")/lib.sh"
need kubectl curl jq terraform

KEY=$(tf_out "$PLATFORM_DIR" litellm_master_key)
MODEL=$(tf_out "$PLATFORM_DIR" served_model_name)
[[ -n "$KEY" && -n "$MODEL" ]] || { c_err "platform stage not applied (make platform)"; exit 1; }

c_info "Waiting for a ready vLLM replica (cold start can take 5-15 min)..."
start=$(date +%s)
until [[ "$(kubectl -n "$NS" get deploy vllm -o jsonpath='{.status.readyReplicas}' 2>/dev/null)" -ge 1 ]] 2>/dev/null; do
  replicas=$(kubectl -n "$NS" get deploy vllm -o jsonpath='{.spec.replicas}' 2>/dev/null || echo "?")
  if [[ "$replicas" == "0" ]]; then
    c_warn "vLLM is scaled to zero. Run 'make wake' first."; exit 1
  fi
  printf '  %3ss  %s\n' "$(( $(date +%s) - start ))" \
    "$(kubectl -n "$NS" get pods -l app.kubernetes.io/name=vllm --no-headers 2>/dev/null | awk '{print $1" "$2" "$3}' | head -2 | tr '\n' ' ')"
  sleep 15
done
c_ok "vLLM ready after $(( $(date +%s) - start ))s of waiting"

PORT=14000
kubectl -n "$NS" port-forward svc/litellm "$PORT:4000" >/dev/null 2>&1 &
PF=$!
trap 'kill $PF 2>/dev/null || true' EXIT
sleep 3

c_info "GET /v1/models"
curl -sf -H "Authorization: Bearer $KEY" "http://localhost:$PORT/v1/models" | jq -r '.data[].id'

c_info "POST /v1/chat/completions"
resp=$(curl -sf -w '\n%{time_total}' -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
  "http://localhost:$PORT/v1/chat/completions" \
  -d "$(jq -n --arg m "$MODEL" '{model:$m, max_tokens:128,
        messages:[{role:"user",content:"In two sentences: why scale LLM inference on queue depth instead of GPU utilization?"}],
        chat_template_kwargs:{enable_thinking:false}}')")
echo "$resp" | sed '$d' | jq -r '.choices[0].message.content, "usage: \(.usage)"'
echo "latency: $(echo "$resp" | tail -1)s"
c_ok "smoke test passed"
