SHELL        := /bin/bash
INFRA        := terraform/infra
PLATFORM     := terraform/platform
NS           ?= llm
AUTO_APPROVE ?= -auto-approve
STAGES       ?= 4:60,48:600
MAX_TOKENS   ?= 512

.DEFAULT_GOAL := help
.PHONY: help preflight init infra creds platform up status watch ui smoke load load-logs \
        wake sleep key grafana-password down nuke orphans dashboards diagram lint

help: ## Show targets
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

# ------------------------------------------------------------------ prerequisites
preflight: ## Check tools, auth, billing and Spot L4 quota
	@./scripts/preflight.sh

init: ## terraform init both stages
	terraform -chdir=$(INFRA) init -upgrade
	terraform -chdir=$(PLATFORM) init -upgrade

# ------------------------------------------------------------------ stand up
infra: ## Stage 1: VPC, GKE (Spot CPU + Spot L4 pools), bucket, registries, IAM (~10 min)
	terraform -chdir=$(INFRA) apply $(AUTO_APPROVE)

creds: ## kubectl credentials for the cluster
	@eval "$$(terraform -chdir=$(INFRA) output -raw get_credentials)"

platform: ## Stage 2: Prometheus+Grafana, KEDA, vLLM+LiteLLM chart, model download (~5 min)
	terraform -chdir=$(PLATFORM) apply $(AUTO_APPROVE)

up: init infra creds platform status ## Everything: init + infra + creds + platform

# ------------------------------------------------------------------ operate / test
status: ## Nodes, pods, ScaledObject/HPA, model download, recent events
	@./scripts/status.sh

watch: ## Live scaling view: queue -> HPA -> pods -> GPU nodes (Ctrl-C to stop)
	@./scripts/watch-scaling.sh 10

ui: ## Port-forward Grafana :3000, Prometheus :9090, LiteLLM :4000
	@./scripts/port-forward.sh

smoke: ## Wait for vLLM, then call it through LiteLLM
	@./scripts/smoke-test.sh

load: ## Start the load test Job (STAGES="4:60,48:600" MAX_TOKENS=512)
	@STAGES="$(STAGES)" MAX_TOKENS="$(MAX_TOKENS)" ./scripts/load-test.sh

load-logs: ## Follow load test output
	kubectl -n $(NS) logs -f job/loadgen

wake: ## Scale vLLM up from zero (minReplicaCount=1)
	@./scripts/wake.sh 1

sleep: ## Allow scale-to-zero again (minReplicaCount=0)
	@./scripts/wake.sh 0

key: ## Print the LiteLLM master key
	@terraform -chdir=$(PLATFORM) output -raw litellm_master_key; echo

grafana-password: ## Print the Grafana admin password
	@terraform -chdir=$(PLATFORM) output -raw grafana_admin_password; echo

# ------------------------------------------------------------------ clean up
down: ## Destroy everything (platform, then infra) and check for leftovers
	@./scripts/teardown.sh

nuke: ## Fallback teardown if `make down` fails (gcloud-deletes the cluster first)
	@./scripts/teardown.sh --force

orphans: ## List anything billable left in the project
	@./scripts/check-orphans.sh

# ------------------------------------------------------------------ dev
dashboards: ## Regenerate Grafana dashboard JSON
	python3 tools/gen_dashboards.py

diagram: ## Regenerate docs/architecture.svg
	python3 tools/gen_architecture_svg.py

lint: ## terraform fmt/validate + helm lint (needs terraform and helm locally)
	terraform -chdir=$(INFRA) fmt -check -recursive && terraform -chdir=$(INFRA) validate
	terraform -chdir=$(PLATFORM) fmt -check -recursive && terraform -chdir=$(PLATFORM) validate
	helm lint charts/llm-stack --set model.bucket=x --set litellm.masterKey=sk-x
