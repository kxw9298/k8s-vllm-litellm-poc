output "project_id" {
  value = var.project_id
}

output "region" {
  value = var.region
}

output "cluster_name" {
  value = google_container_cluster.this.name
}

output "cluster_location" {
  value = google_container_cluster.this.location
}

output "llm_namespace" {
  value = var.llm_namespace
}

output "models_bucket" {
  value = google_storage_bucket.models.name
}

output "gpu_node_pool" {
  value = google_container_node_pool.gpu.name
}

output "cpu_node_pool" {
  value = google_container_node_pool.cpu.name
}

output "gpu_max_nodes" {
  value = var.gpu_max_nodes
}

output "gpu_spot" {
  value = var.gpu_spot
}

output "dockerhub_remote_prefix" {
  description = "Prefix for Docker Hub images pulled through Artifact Registry (empty if disabled)."
  value       = var.create_dockerhub_remote_repo ? "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.dockerhub[0].repository_id}" : ""
}

output "images_repo" {
  value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "get_credentials" {
  value = "gcloud container clusters get-credentials ${google_container_cluster.this.name} --zone ${google_container_cluster.this.location} --project ${var.project_id}"
}
