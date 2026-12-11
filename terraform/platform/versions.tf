terraform {
  required_version = ">= 1.6.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.40.0, < 8.0.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17" # 2.x syntax (kubernetes {} block, values = [...])
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

# Stage 2 reads stage 1's outputs, so the cluster exists before the Helm provider is configured.
data "terraform_remote_state" "infra" {
  backend = "local"
  config = {
    path = "${path.module}/../infra/terraform.tfstate"
  }
}

locals {
  infra = data.terraform_remote_state.infra.outputs
}

provider "google" {
  project = local.infra.project_id
  region  = local.infra.region
}

data "google_client_config" "default" {}

data "google_container_cluster" "this" {
  name     = local.infra.cluster_name
  location = local.infra.cluster_location
}

provider "helm" {
  kubernetes {
    host                   = "https://${data.google_container_cluster.this.endpoint}"
    token                  = data.google_client_config.default.access_token
    cluster_ca_certificate = base64decode(data.google_container_cluster.this.master_auth[0].cluster_ca_certificate)
  }
}
