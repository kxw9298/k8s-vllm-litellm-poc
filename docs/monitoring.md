# Monitoring

Prometheus (`kube-prometheus-stack`) runs in the cluster and scrapes vLLM and LiteLLM through
ServiceMonitors every 15 s. KEDA reads the same Prometheus. Grafana ships with two dashboards
(folder **LLM Serving**) plus the stock Kubernetes dashboards.

```bash
make ui                   # Grafana http://localhost:3000, Prometheus http://localhost:9090
make grafana-password     # user: admin
```

Why in-cluster Prometheus instead of Google Cloud Managed Service for Prometheus? For the POC it's free
(no per-sample ingestion) and KEDA can query it directly. In production, Managed Prometheus gives you
retention and HA, but filter what you scrape: ingestion is billed per sample.

## Dashboards

**vLLM Serving & Autoscaling** (`charts/llm-stack/dashboards/vllm-serving.json`)

| Row | Panels |
|---|---|
| Overview | replicas ready, GPU nodes, running, waiting, KV cache max, output tokens/s |
| Autoscaling | HPA desired vs pods vs ready vs pending vs GPU nodes; KEDA trigger values; running/waiting per pod; KV cache per pod |
| Latency | TTFT p50/p95, inter-token latency, end-to-end latency, p95 queue vs prefill vs decode time |
| Throughput & efficiency | prompt/generation tokens/s, finished requests by reason, prefix-cache hit ratio, engine preemptions |
| Pods & nodes | cold start (pod created → ready), GPU nodes by Spot/zone, vLLM restarts, vLLM CPU/memory |

**LiteLLM Gateway** (`charts/llm-stack/dashboards/litellm-gateway.json`): requests/s, failures by exception,
error ratio, deployment state (healthy / partial / outage), upstream success/failure, cooldowns, gateway vs
upstream latency (the difference is gateway overhead), TTFT through the gateway, tokens/s, pod CPU/memory.

> If the LiteLLM panels are empty, open `http://localhost:4000/metrics/`. Some LiteLLM versions only expose
> Prometheus metrics with an Enterprise license (you'll see `litellm_not_a_premium_user_metric`). The vLLM
> dashboard still covers the serving path; LiteLLM's OpenTelemetry callback is the alternative.

To change dashboards: edit `tools/gen_dashboards.py`, run `make dashboards`, then `make platform`.

## What to watch, by layer

### User-facing SLOs

| Metric | PromQL (p95) | Why |
|---|---|---|
| Time to first token | `histogram_quantile(0.95, sum by (le) (rate(vllm:time_to_first_token_seconds_bucket[1m])))` | what users feel first |
| Inter-token latency | `…vllm:inter_token_latency_seconds_bucket…` | streaming smoothness |
| End-to-end latency | `…vllm:e2e_request_latency_seconds_bucket…` | total time per request |
| Queue time | `…vllm:request_queue_time_seconds_bucket…` | rising = need more replicas; flat while latency rises = the GPU is the bottleneck |
| Gateway errors | `sum(rate(litellm_proxy_failed_requests_metric_total[5m])) / sum(rate(litellm_proxy_total_requests_metric_total[5m]))` | what clients actually see |

### Saturation (autoscaling inputs)

| Metric | Notes |
|---|---|
| `vllm:num_requests_waiting` | main scale-out signal |
| `vllm:kv_cache_usage_perc` | 0–1; memory pressure |
| `vllm:num_requests_running` | capped by `max_num_seqs` |
| `vllm:num_preemptions_total` | vLLM evicting/recomputing requests when the KV cache is full (not Spot preemption) |

### Efficiency and cost

| Metric | Use |
|---|---|
| `rate(vllm:generation_tokens_total[1m])`, `rate(vllm:prompt_tokens_total[1m])` | tokens/s per GPU → $ per 1M tokens = GPU $/h ÷ (tokens/s × 3600) × 1e6 |
| `vllm:prefix_cache_hits_total / vllm:prefix_cache_queries_total` | prefix caching payoff (agents, RAG, long system prompts) |
| `vllm:request_success_total` by `finished_reason` | many `length` = `max_tokens` too low |
| replicas up with zero tokens/s (`GPUIdleWhileRunning`) | paying for idle GPUs |

### Scaling loop and Spot

| Signal | Source |
|---|---|
| HPA desired vs current | `kube_horizontalpodautoscaler_status_desired_replicas` (HPA is `keda-hpa-vllm`) |
| vLLM pods Pending (Spot stockout, quota) | `kube_pod_status_phase{phase="Pending"}` + `kubectl get events` |
| Cold start per pod | `kube_pod_status_ready_time - kube_pod_created` |
| KEDA health | `keda_scaler_metrics_value`, `keda_scaler_errors_total` |
| GPU nodes by Spot / zone | `kube_node_labels` (node labels are allowlisted in kube-state-metrics) |
| Spot preemptions | Cloud Logging, not Prometheus: `resource.type="gce_instance" AND protoPayload.methodName="compute.instances.preempted"` (turn it into a log-based metric for a daily count) |

## Alerts (`charts/llm-stack/templates/prometheusrule.yaml`)

| Alert | Condition | Usual cause |
|---|---|---|
| VLLMHighTimeToFirstToken | TTFT p95 > 5 s for 5 m | backlog, max replicas, cold start |
| VLLMBacklogAtMaxReplicas | waiting > 2× target and replicas = max, 5 m | need more quota/replicas, or shed load |
| VLLMKVCachePressure | KV cache > 95 % for 5 m | long contexts; lower `max_model_len` |
| VLLMEnginePreemptions | > 0.1/s for 10 m | batch too large for KV cache |
| VLLMPodPendingTooLong | vLLM pod Pending 10 m | no Spot capacity / quota |
| VLLMContainerRestarting | > 2 restarts in 15 m | OOM, driver/CUDA mismatch, bad args |
| LiteLLMHighErrorRate | > 5 % failures for 5 m | backend down, scaled to zero, timeouts |
| KEDAScalerErrors | scaler errors in 5 m | Prometheus unreachable, broken query: autoscaling is stuck |
| GPUIdleWhileRunning | replicas up, zero tokens/s for 2 h | cost |

The POC has no Alertmanager (alerts show in Prometheus → Alerts and Grafana). For production, enable
`alertmanager` in the kube-prometheus-stack values and route to PagerDuty/Slack.

## Production additions

* **GPU health and real utilization (DCGM).** Use `DCGM_FI_PROF_SM_ACTIVE` and `DCGM_FI_PROF_DRAM_ACTIVE`,
  not `DCGM_FI_DEV_GPU_UTIL` (that only says *some* kernel was running; decode is memory-bound, so DRAM
  activity is the telling one). Alert on `DCGM_FI_DEV_XID_ERRORS != 0`, ECC errors and throttling. On GKE
  the simplest route is GKE's managed DCGM metrics (Cloud Monitoring) or NVIDIA's dcgm-exporter configured
  for COS driver paths.
* **Tracing.** vLLM can export OpenTelemetry traces (`--otlp-traces-endpoint`) and LiteLLM has an OTel
  callback: traces split gateway time from engine time per request.
* **Longer retention / HA.** Managed Service for Prometheus or Thanos; keep KEDA pointed at a highly
  available query endpoint, because if KEDA can't read metrics, autoscaling stops.
* **Cost attribution.** GKE cost allocation is enabled on the cluster; resources carry `app=vllm-poc` labels.
