# ---------------------------------------------------------------- model weights bucket
resource "google_storage_bucket" "models" {
  name     = "${var.project_id}-${var.cluster_name}-models-${random_id.suffix.hex}"
  location = var.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true # `make down` removes the weights too

  # No 7-day soft-delete copy of ~20 GB of weights after cleanup.
  soft_delete_policy {
    retention_duration_seconds = 0
  }

  depends_on = [google_project_service.apis]
}

# Workload Identity: bind Kubernetes service accounts directly (no Google service accounts).
# The pool <project>.svc.id.goog only exists once a WI-enabled cluster exists.
resource "google_storage_bucket_iam_member" "vllm_reader" {
  for_each = toset(["roles/storage.objectViewer", "roles/storage.legacyBucketReader"])

  bucket = google_storage_bucket.models.name
  role   = each.value
  member = "${local.wi_principal_prefix}/vllm"

  depends_on = [google_container_cluster.this]
}

resource "google_storage_bucket_iam_member" "downloader_writer" {
  for_each = toset(["roles/storage.objectUser", "roles/storage.legacyBucketReader"])

  bucket = google_storage_bucket.models.name
  role   = each.value
  member = "${local.wi_principal_prefix}/model-downloader"

  depends_on = [google_container_cluster.this]
}

# ---------------------------------------------------------------- container images
# Pull-through cache for Docker Hub (vLLM image), kept in-region.
resource "google_artifact_registry_repository" "dockerhub" {
  count = var.create_dockerhub_remote_repo ? 1 : 0

  location      = var.region
  repository_id = "dockerhub-remote"
  description   = "Docker Hub pull-through cache for ${var.cluster_name}"
  format        = "DOCKER"
  mode          = "REMOTE_REPOSITORY"

  remote_repository_config {
    description = "Docker Hub"
    docker_repository {
      public_repository = "DOCKER_HUB"
    }
  }

  depends_on = [google_project_service.apis]
}

# Standard repo for an optional mirrored copy of the vLLM image (scripts/mirror-vllm-image.sh),
# which is the most reliable way to get Image streaming.
resource "google_artifact_registry_repository" "images" {
  location      = var.region
  repository_id = "llm-images"
  description   = "Mirrored images for ${var.cluster_name}"
  format        = "DOCKER"

  depends_on = [google_project_service.apis]
}
