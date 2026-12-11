# Troubleshooting

Start with `make status` (pods, events, model download log) and `make watch`.

## vLLM pod stuck in Pending

```bash
kubectl -n llm describe pod -l app.kubernetes.io/name=vllm | sed -n '/Events/,$p'
```

| Event | Fix |
|---|---|
| `pod didn't trigger scale-up` … `GCE quota exceeded` / `Insufficient nvidia.com/gpu` with no scale-up | raise `PREEMPTIBLE_NVIDIA_L4_GPUS` and `GPUS_ALL_REGIONS` |
| `FailedScaleUp` / `ZONE_RESOURCE_POOL_EXHAUSTED` / `stockout` | no Spot L4 capacity: add zones to `gpu_zones` and `make infra`; or temporarily `gpu_spot = false` |
| Nothing for > 5 min | `kubectl get nodes`; check Cloud Logging for the node pool's managed instance group errors |

## vLLM container crashes / restarts

```bash
kubectl -n llm logs deploy/vllm -c vllm --previous | tail -50
kubectl -n llm logs deploy/vllm -c wait-for-weights
```

| Symptom | Fix |
|---|---|
| `CUDA driver version is insufficient` | image newer than the node driver. Keep `vllm_image_tag = "v0.32.0-cu129"` or, for v0.33+ (CUDA 13), make sure nodes run driver ≥ 580 (`gpu_driver_version = "LATEST"` on a recent GKE version) |
| CUDA out of memory at startup | lower `max_model_len` (e.g. 8192) or `gpu_memory_utilization` (0.85); keep `--quantization fp8`; or use `model_id = "Qwen/Qwen3.5-4B"` |
| `OOMKilled` (CPU RAM) | lower the streamer buffer: `vllm.loaderExtraConfig` `memory_limit` |
| Unknown model architecture / parser errors | vLLM too old for the model; Qwen3.5 needs vLLM ≥ 0.17 |
| 403 from GCS in the streamer or init container | Workload Identity binding missing/propagating: `kubectl -n llm get sa vllm`; wait a minute; re-run `make infra` |
| init container never sees `_SUCCESS` | check the download Job: `kubectl -n llm logs job/<model-download-…>` |

To try a quick fix without Terraform: `helm -n llm upgrade llm charts/llm-stack --reuse-values --set vllm.maxModelLen=8192`
(then put the same value in Terraform so the next apply keeps it).

## Model download Job fails

* `401/403` from Hugging Face: gated model; `export TF_VAR_hf_token=hf_...` and `make platform`.
* `No space left on device`: the CPU node boot disk is 100 GB; larger models need a bigger disk.
* `403` writing to GCS: Workload Identity for `model-downloader` (see above).

## KEDA doesn't scale

```bash
kubectl -n llm describe scaledobject vllm      # conditions: Ready/Active, trigger errors
kubectl -n llm get hpa keda-hpa-vllm -o yaml | sed -n '/status:/,$p'
kubectl -n keda logs deploy/keda-operator | tail -30
```

* Run the trigger query in Prometheus (`http://localhost:9090`): `sum(vllm:num_requests_waiting{namespace="llm"})`.
  Empty = Prometheus isn't scraping vLLM: check **Status → Targets** for `serviceMonitor/llm/vllm`.
* Scaled to zero and won't come back: expected (no metrics at zero). `make wake`.

## LiteLLM

* `401`: use the key from `make key` (`Authorization: Bearer sk-…`).
* `404 model not found`: the request `model` must equal `served_model_name` (default `qwen3.5-9b`).
* Errors while vLLM is at zero replicas or a replica is cold-starting: expected; LiteLLM retries
  `num_retries` times and then cools the deployment down for 30 s.
* Empty LiteLLM dashboard: see the note in [monitoring.md](monitoring.md) (Prometheus may be an Enterprise feature in your version).

## Verifying and pinning the LiteLLM image

LiteLLM had compromised releases in 2026 (1.82.7/1.82.8 on PyPI in March; 1.107.0 including Docker images
in October). LiteLLM signs its images with cosign; verify, then pin the digest:

```bash
cosign verify \
  --key https://raw.githubusercontent.com/BerriAI/litellm/0112e53046018d726492c814b3644b7d376029d0/cosign.pub \
  ghcr.io/berriai/litellm:v1.108.25
# then in terraform/platform/terraform.tfvars:
# litellm_image = "ghcr.io/berriai/litellm@sha256:<digest from the output>"
```

If the tag doesn't exist, pick the current release from LiteLLM's release notes and verify it the same way.

## Terraform

* `Error: Kubernetes cluster unreachable` in the platform stage: run `make infra` first; tokens expire after
  ~1 h, so re-run if the apply sat idle.
* Org policy blocks external IPs: set `private_nodes = true` (adds Cloud NAT).
* `googleapi: Error 409 … already exists` after a failed run: `terraform import` the resource or `make nuke` and retry.
