variable "project_id" {
  description = "GCP project ID. Use a dedicated project for the POC so cleanup is easy to verify."
  type        = string
}

variable "region" {
  description = "Region for the bucket, Artifact Registry and the cluster's zone(s)."
  type        = string
  default     = "us-central1"
}

variable "zone" {
  description = "Zone for the (zonal) GKE control plane and the CPU node pool."
  type        = string
  default     = "us-central1-a"
}

variable "gpu_zones" {
  description = <<-EOT
    Zones the Spot L4 pool may use. Spot capacity is the main risk, so listing 2-3 zones
    lets the autoscaler find capacity (location_policy = ANY). Empty = only var.zone.
  EOT
  type        = list(string)
  default     = []
}

variable "cluster_name" {
  description = "GKE cluster name (also used as a prefix for other resources)."
  type        = string
  default     = "vllm-poc"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,18}[a-z0-9]$", var.cluster_name))
    error_message = "Use 4-20 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "release_channel" {
  description = "GKE release channel."
  type        = string
  default     = "REGULAR"
}

# ---------------------------------------------------------------- CPU pool
variable "cpu_machine_type" {
  description = "Machine type for LiteLLM, Prometheus, Grafana, KEDA and the model-download Job."
  type        = string
  default     = "e2-standard-4"
}

variable "cpu_spot" {
  description = "Use Spot VMs for the CPU pool. Fine for the POC; use on-demand in production."
  type        = bool
  default     = true
}

variable "cpu_max_nodes" {
  description = "Max nodes in the CPU pool."
  type        = number
  default     = 2
}

# ---------------------------------------------------------------- GPU pool
variable "gpu_machine_type" {
  description = "G2 machine type (1x L4 for g2-standard-4/8/12/16/32)."
  type        = string
  default     = "g2-standard-8"
}

variable "gpu_type" {
  description = "Accelerator type."
  type        = string
  default     = "nvidia-l4"
}

variable "gpu_spot" {
  description = "Use Spot VMs for the GPU pool."
  type        = bool
  default     = true
}

variable "gpu_max_nodes" {
  description = "Upper bound on GPU nodes (and therefore on spend). Needs matching L4 quota."
  type        = number
  default     = 2
}

variable "gpu_driver_version" {
  description = <<-EOT
    GKE-managed NVIDIA driver: LATEST or DEFAULT. vLLM images >= v0.33 are CUDA 13 only and
    need driver >= 580; the default vLLM image in this repo is the CUDA 12.9 build.
  EOT
  type        = string
  default     = "LATEST"
}

variable "gpu_boot_disk_gb" {
  description = "Boot disk for GPU nodes (holds the ~9 GB compressed vLLM image)."
  type        = number
  default     = 200
}

variable "enable_image_streaming" {
  description = "Enable GKE Image streaming on node pools (applies to eligible Artifact Registry images)."
  type        = bool
  default     = true
}

# ---------------------------------------------------------------- networking
variable "private_nodes" {
  description = "Nodes without external IPs (adds Cloud Router + Cloud NAT). Use if org policy forbids external IPs."
  type        = bool
  default     = false
}

variable "master_authorized_cidrs" {
  description = "Optional CIDRs allowed to reach the control plane, e.g. [{cidr = \"203.0.113.4/32\", name = \"me\"}]."
  type = list(object({
    cidr = string
    name = string
  }))
  default = []
}

variable "subnet_cidr" {
  type    = string
  default = "10.10.0.0/20"
}

variable "pods_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "services_cidr" {
  type    = string
  default = "10.30.0.0/20"
}

# ---------------------------------------------------------------- misc
variable "llm_namespace" {
  description = "Kubernetes namespace for vLLM/LiteLLM (used for Workload Identity principals)."
  type        = string
  default     = "llm"
}

variable "create_dockerhub_remote_repo" {
  description = "Create an Artifact Registry remote repo that caches Docker Hub (vLLM image) in-region."
  type        = bool
  default     = true
}

variable "extra_labels" {
  description = "Extra labels for all resources."
  type        = map(string)
  default     = {}
}
