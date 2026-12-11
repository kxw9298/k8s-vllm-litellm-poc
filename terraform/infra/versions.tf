terraform {
  required_version = ">= 1.6.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.40.0, < 8.0.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Local state keeps the POC simple. For anything shared or longer-lived, switch to:
  # backend "gcs" { bucket = "<state-bucket>" prefix = "vllm-poc/infra" }
}

provider "google" {
  project = var.project_id
  region  = var.region

  default_labels = local.labels
}
