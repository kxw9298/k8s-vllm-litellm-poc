locals {
  namespace       = local.infra.llm_namespace
  cpu_pool        = local.infra.cpu_node_pool
  prometheus_url  = "http://kps-prometheus.monitoring.svc.cluster.local:9090"
  cpu_node_select = { "cloud.google.com/gke-nodepool" = local.cpu_pool }

  vllm_image = var.vllm_image_override != "" ? var.vllm_image_override : (
    local.infra.dockerhub_remote_prefix != ""
    ? "${local.infra.dockerhub_remote_prefix}/vllm/vllm-openai:${var.vllm_image_tag}"
    : "docker.io/vllm/vllm-openai:${var.vllm_image_tag}"
  )

  # gs://<bucket>/models/<repo>/<revision>
  model_prefix = "models/${replace(var.model_id, "/", "--")}/${var.model_revision}"
}

resource "random_password" "grafana_admin" {
  length  = 24
  special = false
}

resource "random_password" "litellm_master_key" {
  length  = 40
  special = false
}

# ---------------------------------------------------------------- Prometheus + Grafana
resource "helm_release" "kube_prometheus_stack" {
  name             = "kps"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  version          = var.kube_prometheus_stack_version
  namespace        = "monitoring"
  create_namespace = true
  timeout          = 900
  wait             = true

  values = [yamlencode({
    fullnameOverride = "kps"

    # GKE manages the control plane; these scrapes would only fail and alert.
    kubeControllerManager = { enabled = false }
    kubeScheduler         = { enabled = false }
    kubeEtcd              = { enabled = false }
    kubeProxy             = { enabled = false }
    defaultRules = {
      rules = {
        etcd                   = false
        kubeControllerManager  = false
        kubeSchedulerAlerting  = false
        kubeSchedulerRecording = false
        kubeProxy              = false
      }
    }

    # Alerts are visible in Prometheus (Alerts tab) and Grafana; no Alertmanager for the POC.
    alertmanager = { enabled = false }

    prometheusOperator = { nodeSelector = local.cpu_node_select }

    prometheus = {
      prometheusSpec = {
        nodeSelector       = local.cpu_node_select
        scrapeInterval     = "15s"
        evaluationInterval = "15s"
        retention          = "2d"
        # Pick up ServiceMonitors / PrometheusRules from every namespace, whatever their labels.
        serviceMonitorSelectorNilUsesHelmValues = false
        podMonitorSelectorNilUsesHelmValues     = false
        ruleSelectorNilUsesHelmValues           = false
        probeSelectorNilUsesHelmValues          = false
        resources = {
          requests = { cpu = "200m", memory = "1Gi" }
          limits   = { memory = "3Gi" }
        }
      }
    }

    grafana = {
      adminPassword             = random_password.grafana_admin.result
      nodeSelector              = local.cpu_node_select
      persistence               = { enabled = false }
      defaultDashboardsTimezone = "browser"
      sidecar = {
        dashboards = {
          enabled          = true
          label            = "grafana_dashboard"
          labelValue       = "1"
          searchNamespace  = "ALL"
          folderAnnotation = "grafana_folder"
          provider         = { foldersFromFilesStructure = true }
        }
      }
    }

    "kube-state-metrics" = {
      nodeSelector = local.cpu_node_select
      # Expose node pool / accelerator / spot labels so dashboards can count GPU nodes.
      metricLabelsAllowlist = [
        "nodes=[cloud.google.com/gke-nodepool,cloud.google.com/gke-accelerator,cloud.google.com/gke-spot,topology.kubernetes.io/zone]",
      ]
    }
  })]
}

# ---------------------------------------------------------------- KEDA
resource "helm_release" "keda" {
  name             = "keda"
  repository       = "https://kedacore.github.io/charts"
  chart            = "keda"
  version          = var.keda_version
  namespace        = "keda"
  create_namespace = true
  timeout          = 600
  wait             = true

  values = [yamlencode({
    nodeSelector = local.cpu_node_select
    prometheus = {
      metricServer = {
        enabled        = true
        serviceMonitor = { enabled = true }
      }
      operator = {
        enabled        = true
        serviceMonitor = { enabled = true }
      }
    }
  })]

  depends_on = [helm_release.kube_prometheus_stack] # ServiceMonitor CRD
}

# ---------------------------------------------------------------- vLLM + LiteLLM (in-repo chart)
resource "helm_release" "llm_stack" {
  name             = "llm"
  chart            = "${path.module}/../../charts/llm-stack"
  namespace        = local.namespace
  create_namespace = true
  timeout          = 600
  # Don't block Terraform on GPU provisioning + cold start; watch it with `make status`.
  wait = false

  values = [yamlencode({
    model = {
      id              = var.model_id
      revision        = var.model_revision
      servedModelName = var.served_model_name
      bucket          = local.infra.models_bucket
      prefix          = local.model_prefix
      hfToken         = var.hf_token
    }

    platformNodeSelector = local.cpu_node_select

    vllm = {
      image                = local.vllm_image
      spot                 = local.infra.gpu_spot
      maxModelLen          = var.max_model_len
      maxNumSeqs           = var.max_num_seqs
      gpuMemoryUtilization = var.gpu_memory_utilization
      extraArgs            = var.vllm_args
    }

    autoscaling = {
      prometheusUrl                 = local.prometheus_url
      minReplicas                   = var.min_replicas
      maxReplicas                   = local.infra.gpu_max_nodes
      queueThreshold                = var.queue_threshold
      kvCacheThreshold              = var.kv_cache_threshold
      cooldownSeconds               = var.cooldown_seconds
      initialCooldownSeconds        = var.initial_cooldown_seconds
      scaleDownStabilizationSeconds = var.scale_down_stabilization_seconds
    }

    litellm = {
      image     = var.litellm_image
      masterKey = "sk-${random_password.litellm_master_key.result}"
    }
  })]

  depends_on = [
    helm_release.kube_prometheus_stack, # ServiceMonitor, PrometheusRule CRDs
    helm_release.keda,                  # ScaledObject CRD
  ]
}
