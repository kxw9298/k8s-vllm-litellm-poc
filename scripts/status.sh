#!/usr/bin/env bash
# One-shot view of the stack: nodes, pods, autoscaling objects, model download.
source "$(dirname "$0")/lib.sh"
need kubectl

c_info "Nodes"
kubectl get nodes -L cloud.google.com/gke-nodepool,cloud.google.com/gke-spot,topology.kubernetes.io/zone

c_info "Pods in $NS"
kubectl -n "$NS" get pods -o wide

c_info "Model download"
kubectl -n "$NS" get jobs -l app.kubernetes.io/name=model-download 2>/dev/null || true
job=$(kubectl -n "$NS" get jobs -l app.kubernetes.io/name=model-download -o name 2>/dev/null | head -1)
[[ -n "$job" ]] && kubectl -n "$NS" logs "$job" --tail=5 2>/dev/null || true

c_info "KEDA ScaledObject / HPA"
kubectl -n "$NS" get scaledobject vllm 2>/dev/null || true
kubectl -n "$NS" get hpa 2>/dev/null || true

c_info "Recent vLLM events"
kubectl -n "$NS" get events --field-selector involvedObject.kind=Pod --sort-by=.lastTimestamp 2>/dev/null \
  | grep -E 'vllm|TriggeredScaleUp|FailedScheduling|NotTriggerScaleUp|Preempt' | tail -10 || true
