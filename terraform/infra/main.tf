locals {
  labels = merge({
    app        = "vllm-poc"
    managed-by = "terraform"
    poc        = var.cluster_name
  }, var.extra_labels)

  gpu_zones = length(var.gpu_zones) > 0 ? var.gpu_zones : [var.zone]

  # Workload Identity principal prefix for KSAs in the LLM namespace (no Google service accounts needed).
  wi_principal_prefix = "principal://iam.googleapis.com/projects/${data.google_project.this.number}/locations/global/workloadIdentityPools/${var.project_id}.svc.id.goog/subject/ns/${var.llm_namespace}/sa"
}

data "google_project" "this" {
  project_id = var.project_id
}

resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "container.googleapis.com",
    "artifactregistry.googleapis.com",
    "storage.googleapis.com",
    "iam.googleapis.com",
    "iamcredentials.googleapis.com",
    "logging.googleapis.com",
    "monitoring.googleapis.com",
    "cloudresourcemanager.googleapis.com",
  ])

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

resource "random_id" "suffix" {
  byte_length = 2
}
