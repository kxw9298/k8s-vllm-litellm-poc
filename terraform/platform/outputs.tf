output "namespace" {
  value = local.namespace
}

output "vllm_image" {
  value = local.vllm_image
}

output "model_uri" {
  value = "gs://${local.infra.models_bucket}/${local.model_prefix}"
}

output "served_model_name" {
  value = var.served_model_name
}

output "grafana_admin_password" {
  value     = random_password.grafana_admin.result
  sensitive = true
}

output "litellm_master_key" {
  value     = "sk-${random_password.litellm_master_key.result}"
  sensitive = true
}
