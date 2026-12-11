# 1-hour runbook

Everything below is scripted; the times are estimates for us-central1 with Spot capacity available.
Keep three terminals: **A** (commands), **B** (`make watch`), **C** (`make ui`).

## The day before (not part of the hour, ~free)

| Step | Command | Why |
|---|---|---|
| Quota | Request `PREEMPTIBLE_NVIDIA_L4_GPUS` ≥ 2 (region) and `GPUS_ALL_REGIONS` ≥ 2 | Approval can take hours |
| Config | `cp terraform/infra/terraform.tfvars.example terraform/infra/terraform.tfvars` | set `project_id`, `gpu_zones` |
| Check | `make preflight` | tools, ADC auth, billing, quota |
| Init | `make init` | downloads the Terraform providers |
| Optional dry run | `make up && make smoke && make down` | ~$1; flushes out org-policy/quota surprises |
| Optional mirror | `make infra && ./scripts/mirror-vllm-image.sh` then set `vllm_image_override` in `terraform/platform/terraform.tfvars` | standard Artifact Registry image = Image streaming = faster cold start. (If you do this, don't run `make down` before the POC, or re-run it.) |

## T+0 – T+15: stand up

```bash
make up            # = init + infra + creds + platform + status
```

* `infra` (~8–12 min): APIs, VPC, zonal GKE cluster, Spot CPU pool (1 node), Spot L4 pool (0 nodes),
  bucket, Artifact Registry repos, Workload Identity bindings.
* `platform` (~3–5 min): kube-prometheus-stack, KEDA, then the `llm-stack` chart:
  * the **model-download Job** starts on the CPU node (HF → GCS, ~19 GB, a few minutes),
  * the **vLLM Deployment** (1 replica) goes Pending → the autoscaler creates the first Spot L4 node →
    the image pulls while the init container waits for `gs://…/_SUCCESS`.

Terraform does not wait for the GPU (`wait = false`), so `make up` returns before vLLM is ready.

## T+15 – T+30: first cold start + smoke test

```bash
make status        # model download log tail, pods, events
make smoke         # waits for readiness, then GET /v1/models + one chat completion via LiteLLM
make ui            # terminal C: Grafana http://localhost:3000 (admin / `make grafana-password`)
make watch         # terminal B
```

Record the first cold start (Grafana → "Pod time from creation to ready"). It includes Spot node
provisioning, image pull, weight streaming, FP8 quantization and CUDA-graph capture.

Expected `make watch` once ready:

```
TIME     waiting running     kv   HPAdes   pods  ready pending  gpuN
10:21:40       0       0   0.00        1      1      1       0     1
```

## T+30 – T+50: scale up and down

```bash
make load          # STAGES=4:60,48:600 by default
make load-logs     # throughput, TTFT p50/p95, errors every 15 s
```

What you should see:

1. **Warm-up (1 min, 4 streams):** waiting = 0, running ≈ 4.
2. **Burst (48 streams):** running = 16 (capped by `max_num_seqs`), waiting ≈ 32.
   KEDA's queue-depth trigger asks for ceil(32 / 4) = 8 replicas; `maxReplicas` caps it at 2.
   HPA desired → 2, a second pod goes **Pending**, the autoscaler adds a **second Spot L4 node**,
   the pod cold-starts (usually faster than the first: the bucket is already filled and, with the
   Artifact Registry cache or mirror, so is the image).
3. **Both replicas serving:** waiting drops, TTFT p95 falls, tokens/s roughly doubles.
4. **Load ends:** queue drains; after the 120 s HPA stabilization window desired → 1, then after
   the 120 s idle cooldown KEDA scales to **0**; the autoscaler removes the empty GPU nodes
   (`OPTIMIZE_UTILIZATION` profile, typically several minutes).

Optional, if time allows (see [testing.md](testing.md)):

```bash
make wake          # scale from zero (minReplicaCount=1), time the cold start
make sleep         # allow scale-to-zero again
```

## T+50 – T+60: tear down

```bash
make down          # platform destroy -> infra destroy -> orphan check
```

`make down` deletes the cluster, node pools, bucket (with the weights), Artifact Registry repos and the
VPC, then lists anything billable that is left. If it fails: `make nuke`, then `make orphans`.
Details in [cleanup.md](cleanup.md).

## Results template

| Measurement | Value |
|---|---|
| First cold start: pod created → Ready (Spot node + image + weights + engine init) | |
| …of which: node provisioning (pod Pending time) | |
| Scale-up reaction: waiting > 0 → HPA desired = 2 | |
| Second replica: pod created → Ready | |
| TTFT p95 with 1 replica / with 2 replicas (48 streams) | |
| Output tokens/s with 1 replica / with 2 replicas | |
| Scale-down: load stop → 1 replica → 0 replicas → GPU nodes gone | |
| Spot preemptions observed | |
| Total cost (Billing → Reports, filter by label `app=vllm-poc`, next day) | |
