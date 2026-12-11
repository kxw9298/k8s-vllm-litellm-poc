# Testing scale up and scale down

## How the autoscaling works

```mermaid
sequenceDiagram
  autonumber
  participant L as loadgen / clients
  participant G as LiteLLM
  participant V as vLLM (replica 1)
  participant P as Prometheus
  participant K as KEDA + HPA
  participant C as Cluster autoscaler
  participant N as New Spot L4 node

  L->>G: 48 concurrent streams
  G->>V: forward
  Note over V: 16 running (max_num_seqs), ~32 waiting
  P->>V: scrape /metrics every 15 s
  K->>P: sum(vllm:num_requests_waiting) every 15 s
  K->>K: desired = ceil(32 / 4) = 8, capped at maxReplicas = 2
  K-->>C: replica 2 Pending (no GPU free)
  C->>N: create Spot g2-standard-8 (any zone in gpu_zones)
  N->>N: driver ready, pull image, stream weights from GCS, engine init
  N-->>G: replica 2 Ready, joins the vllm Service
  Note over G,N: load split across 2 replicas
  L->>G: load stops
  K->>K: queue = 0 for 120 s, desired 2 -> 1
  K->>K: no in-flight requests for 120 s (cooldown), 1 -> 0
  C->>N: remove empty GPU nodes
```

### The three triggers (`charts/llm-stack/templates/scaledobject.yaml`)

| Trigger | Query | Type / target | Role |
|---|---|---|---|
| `queue-depth` | `sum(vllm:num_requests_waiting{namespace="llm"})` | AverageValue 4 per replica | main scale-out signal |
| `kv-cache` | `avg(vllm:kv_cache_usage_perc{namespace="llm"})` | Value 0.8 | scale out under KV pressure (long prompts) |
| `in-flight` | running + waiting | AverageValue 100000 | never adds replicas; keeps the ScaledObject active while requests run, so scale-to-zero waits for real idleness |

HPA behaviour: scale up immediately (1 pod / 30 s), scale down after a 120 s stabilization window
(1 pod / 60 s). KEDA: `cooldownPeriod` 120 s before going to zero, `initialCooldownPeriod` 1500 s so the
fresh deployment isn't scaled to zero before you test it.

**Scale from zero:** with zero pods there are no vLLM metrics, so these triggers can't wake the
deployment. The POC uses `make wake` (sets `minReplicaCount: 1`). For production, add a trigger on
something that exists at zero: LiteLLM's request counter, the KEDA HTTP add-on (it holds requests while
a pod starts), or a cron trigger for working hours, plus a LiteLLM fallback model for the cold-start window.

## Test 1: scale out to 2 replicas and back to 0 (the main test)

```bash
make watch                 # terminal B
make load                  # 4 streams x 60 s, then 48 streams x 600 s
make load-logs
```

Pass criteria:

* HPA desired reaches 2 within ~30–60 s of the burst starting.
* A second GPU node appears (`gpuN` = 2) and the second pod becomes Ready.
* `waiting` falls and TTFT p95 / tokens/s improve once both replicas serve.
* No sustained LiteLLM errors (a few retries while a replica joins are fine).
* After the load ends: 2 → 1 → 0 replicas, then GPU nodes are removed.

Tune the shape:

```bash
make load STAGES="8:120,32:600"         # gentler burst
make load STAGES="64:900" MAX_TOKENS=1024
kubectl -n llm delete job loadgen       # stop early
```

## Test 2: scale from zero (cold start on demand)

After Test 1 has scaled to zero:

```bash
make wake                  # minReplicaCount=1
make smoke                 # times the wait until the first replica is ready
make sleep                 # minReplicaCount=0 (scales to zero after the 120 s cooldown)
```

Compare the cold start with the first one: the second time the bucket is warm and the image is
cached in Artifact Registry, so it should be faster.

## Test 3 (optional): simulate a Spot preemption

Spot VMs get a ~30 s notice and pods only ~15 s to stop. To approximate that, delete the VM under
a serving replica while load is running:

```bash
NODE=$(kubectl -n llm get pod -l app.kubernetes.io/name=vllm -o jsonpath='{.items[0].spec.nodeName}')
ZONE=$(kubectl get node "$NODE" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}')
gcloud compute instances delete "$NODE" --zone "$ZONE" --quiet
```

Watch: in-flight streams on that replica fail (LiteLLM retries `num_retries=2` times), the pod is
rescheduled, the node group recreates a node, and alerts `VLLMPodPendingTooLong` / restarts may fire.

## What "good" looks like vs. what it tells you

| Observation | Meaning | Action |
|---|---|---|
| Pod Pending for many minutes, event `FailedScaleUp` / `ZONE_RESOURCE_POOL_EXHAUSTED` | No Spot L4 capacity in your zones | add zones to `gpu_zones`; consider on-demand fallback |
| Pod Pending, event about quota | L4 quota too low | raise `PREEMPTIBLE_NVIDIA_L4_GPUS` / `GPUS_ALL_REGIONS` |
| HPA desired stays 1 under load | KEDA can't read the metric | `kubectl -n llm describe scaledobject vllm`; check the query in Prometheus |
| Queue grows, KV cache < 50% | `max_num_seqs` is the limit, not memory | raise `max_num_seqs` if latency allows |
| KV cache near 100%, engine preemptions rising | memory is the limit | lower `max_model_len`, keep FP8, or scale out sooner (`kv_cache_threshold`) |
| Replica flaps 1 ↔ 2 | thresholds too tight for the traffic | raise `scale_down_stabilization_seconds` |
