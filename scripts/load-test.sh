#!/usr/bin/env bash
# Run the staged load generator as an in-cluster Job (on the CPU pool) against LiteLLM.
#   STAGES="4:60,48:600"  -> 4 concurrent streams for 60 s, then 48 for 600 s
# With max_num_seqs=16 per replica, 48 streams leave ~32 requests waiting, which drives
# the queue-depth trigger and a scale-out to the second Spot L4 node.
source "$(dirname "$0")/lib.sh"
need kubectl terraform

STAGES="${STAGES:-4:60,48:600}"
MAX_TOKENS="${MAX_TOKENS:-512}"
MODEL=$(tf_out "$PLATFORM_DIR" served_model_name)
CPU_POOL=$(tf_out "$INFRA_DIR" cpu_node_pool)
[[ -n "$MODEL" ]] || { c_err "platform stage not applied (make platform)"; exit 1; }

kubectl -n "$NS" delete job loadgen --ignore-not-found --wait=true >/dev/null

kubectl -n "$NS" apply -f - <<EOF
apiVersion: batch/v1
kind: Job
metadata:
  name: loadgen
  labels: {app.kubernetes.io/name: loadgen}
spec:
  backoffLimit: 0
  ttlSecondsAfterFinished: 3600
  template:
    metadata:
      labels: {app.kubernetes.io/name: loadgen}
    spec:
      restartPolicy: Never
      nodeSelector: {cloud.google.com/gke-nodepool: "${CPU_POOL:-cpu-pool}"}
      containers:
        - name: loadgen
          image: python:3.12-slim
          command: ["bash", "-c", "pip install --no-cache-dir --quiet --disable-pip-version-check 'httpx>=0.27,<1' && python -u /scripts/loadgen.py"]
          env:
            - {name: TARGET_URL, value: "http://litellm.${NS}.svc.cluster.local:4000/v1/chat/completions"}
            - {name: MODEL, value: "${MODEL}"}
            - {name: STAGES, value: "${STAGES}"}
            - {name: MAX_TOKENS, value: "${MAX_TOKENS}"}
            - name: API_KEY
              valueFrom: {secretKeyRef: {name: llm-secrets, key: LITELLM_MASTER_KEY}}
          resources:
            requests: {cpu: 250m, memory: 256Mi}
            limits: {memory: 1Gi}
          volumeMounts: [{name: scripts, mountPath: /scripts}]
      volumes:
        - name: scripts
          configMap: {name: llm-scripts}
EOF

c_ok "load test started: STAGES=$STAGES MAX_TOKENS=$MAX_TOKENS"
echo "  follow:  kubectl -n $NS logs -f job/loadgen      (or: make load-logs)"
echo "  watch:   make watch      Grafana: make ui"
echo "  stop:    kubectl -n $NS delete job loadgen"
