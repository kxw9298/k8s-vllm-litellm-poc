# ---------------------------------------------------------------- model
variable "model_id" {
  description = "Hugging Face repo of the model."
  type        = string
  default     = "Qwen/Qwen3.5-9B"
}

variable "model_revision" {
  description = "HF revision. Pin a commit SHA for reproducibility (the download Job logs the resolved SHA)."
  type        = string
  default     = "main"
}

variable "served_model_name" {
  description = "Model name exposed by vLLM and LiteLLM."
  type        = string
  default     = "qwen3.5-9b"
}

variable "hf_token" {
  description = "Hugging Face token (only needed for gated models). Pass via TF_VAR_hf_token, not a file."
  type        = string
  default     = ""
  sensitive   = true
}

# ---------------------------------------------------------------- vLLM
variable "vllm_image_tag" {
  description = <<-EOT
    vllm/vllm-openai tag. v0.32.0-cu129 is the last CUDA 12.9 build; v0.33+ is CUDA 13 only and
    needs NVIDIA driver >= 580 on the nodes.
  EOT
  type        = string
  default     = "v0.32.0-cu129"
}

variable "vllm_image_override" {
  description = "Full image reference to use instead of <dockerhub-remote>/vllm/vllm-openai:<tag> (e.g. a mirrored copy)."
  type        = string
  default     = ""
}

variable "vllm_args" {
  description = "Extra vLLM engine args (FP8 on-the-fly quantization, tool calling and reasoning parsers for Qwen3.5)."
  type        = list(string)
  default = [
    "--quantization", "fp8",
    "--enable-auto-tool-choice",
    "--tool-call-parser", "qwen3_coder",
    "--reasoning-parser", "qwen3",
  ]
}

variable "max_model_len" {
  type    = number
  default = 16384
}

variable "max_num_seqs" {
  description = "Max concurrent sequences per replica. Low on an L4 so requests queue (and KEDA scales) before latency collapses."
  type        = number
  default     = 16
}

variable "gpu_memory_utilization" {
  type    = number
  default = 0.90
}

# ---------------------------------------------------------------- autoscaling
variable "min_replicas" {
  description = "KEDA minReplicaCount. 0 = scale to zero when idle (wake with `make wake`)."
  type        = number
  default     = 0
}

variable "queue_threshold" {
  description = "Target waiting requests per replica (vllm:num_requests_waiting)."
  type        = number
  default     = 4
}

variable "kv_cache_threshold" {
  description = "Target average KV-cache usage (vllm:kv_cache_usage_perc, 0-1)."
  type        = number
  default     = 0.8
}

variable "cooldown_seconds" {
  description = "Idle time before KEDA scales to zero. Short for the POC; 600-900 s is saner in production."
  type        = number
  default     = 120
}

variable "initial_cooldown_seconds" {
  description = "Grace period after deploy before scale-to-zero is allowed (covers the first cold start + smoke test)."
  type        = number
  default     = 1500
}

variable "scale_down_stabilization_seconds" {
  description = "HPA scale-down stabilization window. Short for the POC."
  type        = number
  default     = 120
}

# ---------------------------------------------------------------- LiteLLM
variable "litellm_image" {
  description = "LiteLLM image. Pin a version (and ideally a digest after `cosign verify`). Avoid 1.82.7/1.82.8 and 1.107.0 (compromised releases)."
  type        = string
  default     = "ghcr.io/berriai/litellm:v1.108.25"
}

# ---------------------------------------------------------------- charts
variable "kube_prometheus_stack_version" {
  type    = string
  default = "87.19.0"
}

variable "keda_version" {
  type    = string
  default = "2.21.0"
}
