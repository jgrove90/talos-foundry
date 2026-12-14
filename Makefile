# talos-foundry operator commands. Run from the repo root.
#
#   make help                     list targets
#   make plan ENV=prod            plan prod (ENV defaults to dev)
#   make apply ENV=prod           apply the saved plan
#
# Credentials:
#   env.sh       state backend (RustFS) keys + Tailscale OAuth client. Loaded
#                into each recipe's shell only, never into your own shell.
#   AWS_PROFILE  AWS CLI profile for AWS itself (default: "default"). Passed to
#                Terraform as var.aws_profile.

SHELL       := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help

ENV         ?= dev
ENVS        := dev prod
AWS_PROFILE ?= default
TF_DIR      := enviroments/$(ENV)
CREDS       := $(TF_DIR)/credentials
PLATFORMS   := -platform=linux_amd64 -platform=darwin_arm64 -platform=darwin_amd64
REQUIRED_ENV := AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY TAILSCALE_OAUTH_CLIENT_ID TAILSCALE_OAUTH_CLIENT_SECRET

ifeq ($(filter $(ENV),$(ENVS)),)
$(error ENV must be one of: $(ENVS))
endif

LOAD_ENV := set -a; source ./env.sh; set +a;
# AWS_ACCESS_KEY_ID/SECRET (from env.sh) are the backend's. Strip anything from
# your shell that could pair with them or override them: a stray session token
# or profile would send the wrong credentials to RustFS. The AWS provider gets
# its profile explicitly through TF_VAR_aws_profile.
TF       := $(LOAD_ENV) TF_VAR_aws_profile=$(AWS_PROFILE) \
            env -u AWS_PROFILE -u AWS_DEFAULT_PROFILE -u AWS_SESSION_TOKEN terraform -chdir=$(TF_DIR)
TALOSCTL := talosctl --talosconfig $(CREDS)/talosconfig
KUBECTL  := KUBECONFIG=$(CREDS)/kubeconfig kubectl
CLUSTER_ENV := KUBECONFIG=$(abspath $(CREDS))/kubeconfig TALOSCONFIG=$(abspath $(CREDS))/talosconfig
need_creds = @test -f $(CREDS)/kubeconfig || { echo "no credentials for $(ENV): run make apply ENV=$(ENV)"; exit 1; }

# First control plane IP / router instance ID from state (no jq needed).
first_output = $$($(TF) output -json $(1) | tr -d '[]" \n' | cut -d, -f1)

.PHONY: help check fmt fmt-check validate lock init plan apply output destroy \
        health dashboard nodes cilium router-shell kubeconfig shell k9s karpenter clean

help: ## Show this help
	@grep -hE '^[a-z0-9-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'
	@echo; echo "  ENV=$(ENV) (dev|prod)  AWS_PROFILE=$(AWS_PROFILE)"

# --- code ----------------------------------------------------------------

fmt: ## Format all Terraform files
	terraform fmt -recursive

fmt-check: ## Fail if any file needs formatting
	terraform fmt -recursive -check -diff

validate: fmt-check ## Validate both environments in a scratch copy (no backend, no credentials)
	@tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	tar --exclude=.git --exclude=.terraform --exclude=credentials -cf - . | tar -x -C "$$tmp"; \
	for e in $(ENVS); do \
	  echo "== $$e"; \
	  terraform -chdir="$$tmp/enviroments/$$e" init -backend=false -input=false >/dev/null; \
	  terraform -chdir="$$tmp/enviroments/$$e" validate; \
	done

lock: ## Regenerate both .terraform.lock.hcl files for linux/macOS
	@tmp=$$(mktemp -d); trap 'rm -rf "$$tmp"' EXIT; \
	tar --exclude=.git --exclude=.terraform --exclude=credentials -cf - . | tar -x -C "$$tmp"; \
	for e in $(ENVS); do \
	  rm -f "$$tmp/enviroments/$$e/.terraform.lock.hcl"; \
	  terraform -chdir="$$tmp/enviroments/$$e" init -backend=false -input=false >/dev/null; \
	  terraform -chdir="$$tmp/enviroments/$$e" providers lock $(PLATFORMS) >/dev/null; \
	  cp "$$tmp/enviroments/$$e/.terraform.lock.hcl" enviroments/$$e/; \
	  echo "updated enviroments/$$e/.terraform.lock.hcl"; \
	done

# --- deploy (owner only) -------------------------------------------------

check: ## Check env.sh, required variables and terraform.tfvars
	@test -f env.sh || { echo "env.sh missing: cp env.sh.example env.sh and fill it in"; exit 1; }
	@$(LOAD_ENV) for v in $(REQUIRED_ENV); do \
	  [ -n "$${!v:-}" ] || { echo "env.sh: $$v is not set"; exit 1; }; done
	@test -f $(TF_DIR)/terraform.tfvars || { echo "$(TF_DIR)/terraform.tfvars missing (needs vpc_cidr_block)"; exit 1; }
	@echo "ok: ENV=$(ENV), AWS_PROFILE=$(AWS_PROFILE)"

init: check ## terraform init (connects to the state backend)
	$(TF) init

# init is idempotent and quick; running it first means a new module or
# provider never fails with "Module not installed".
plan: check ## terraform plan, saved to tfplan (runs init first)
	@$(TF) init -input=false >/dev/null
	$(TF) plan -out=tfplan
	@echo; echo "Look for 'must be replaced' on aws_instance.control_plane: that destroys etcd data on that node."

apply: check ## Apply the saved tfplan (run make plan first)
	@test -f $(TF_DIR)/tfplan || { echo "no saved plan: run make plan ENV=$(ENV)"; exit 1; }
	@# A saved plan is single-use: stale after any apply, successful or not.
	$(TF) apply tfplan || { rm -f $(TF_DIR)/tfplan; echo "apply failed; fix the cause, then make plan ENV=$(ENV) again"; exit 1; }
	@rm -f $(TF_DIR)/tfplan
	@echo; echo "Cluster tools: make shell ENV=$(ENV)  (or make k9s ENV=$(ENV))"

output: check ## Show non-sensitive outputs
	$(TF) output

destroy: check ## Destroy the environment (asks for confirmation)
	@echo "This destroys $(ENV), including etcd data and the cluster PKI in state."
	@read -r -p "Type '$(ENV)' to continue: " ans; [ "$$ans" = "$(ENV)" ] || { echo aborted; exit 1; }
	@$(TF) init -input=false >/dev/null
	$(TF) destroy

# --- cluster -------------------------------------------------------------

health: ## talosctl health against the first control plane node
	$(TALOSCTL) --nodes $(call first_output,control_plane_private_ips) health

dashboard: ## talosctl dashboard on the first control plane node
	$(TALOSCTL) --nodes $(call first_output,control_plane_private_ips) dashboard

nodes: ## kubectl get nodes
	$(KUBECTL) get nodes -o wide

cilium: ## Cilium pod status
	$(KUBECTL) -n kube-system get pods -l 'app.kubernetes.io/part-of=cilium' -o wide

karpenter: ## Karpenter controller, NodePools, NodeClaims and nodes
	$(KUBECTL) -n kube-system get pods -l app.kubernetes.io/name=karpenter -o wide
	$(KUBECTL) get nodepools,nodeclaims
	$(KUBECTL) get nodes -L karpenter.sh/nodepool,node.kubernetes.io/instance-type,topology.kubernetes.io/zone

router-shell: ## Shell on the first Tailscale router via SSM (needs session-manager-plugin)
	@command -v session-manager-plugin >/dev/null || { echo "install the AWS session-manager-plugin first (or use EC2 console > Connect > Session Manager)"; exit 1; }
	aws ssm start-session --profile $(AWS_PROFILE) --region us-west-2 \
	  --target $(call first_output,tailscale_router_instance_ids)

# bash: the variables are set in an rcfile *after* ~/.bashrc, so a
# KUBECONFIG/TALOSCONFIG exported there (e.g. for a home lab) cannot win.
# Other shells inherit them from the environment instead.
shell: ## Subshell with kubectl/k9s/talosctl pointed at ENV (exit to leave)
	$(need_creds)
	@rc=$$(mktemp); trap 'rm -f "$$rc"' EXIT; \
	printf '%s\n' \
	  '[ -f ~/.bashrc ] && . ~/.bashrc' \
	  'unset MAKELEVEL MAKEFLAGS MFLAGS' \
	  'export $(CLUSTER_ENV) TALOS_FOUNDRY_ENV=$(ENV)' \
	  'echo "kubectl, k9s, talosctl -> $(ENV) (context: $$(kubectl config current-context 2>/dev/null)). Type exit to go back."' \
	  > "$$rc"; \
	case "$${SHELL:-bash}" in \
	  */bash) bash --rcfile "$$rc" -i ;; \
	  *) echo "kubectl, k9s, talosctl -> $(ENV). Type exit to go back."; \
	     env -u MAKELEVEL -u MAKEFLAGS -u MFLAGS $(CLUSTER_ENV) TALOS_FOUNDRY_ENV=$(ENV) "$$SHELL" -i ;; \
	esac

k9s: ## Open k9s on ENV
	$(need_creds)
	@$(CLUSTER_ENV) k9s

kubeconfig: ## Print export lines, for eval in your current shell
	@echo "export KUBECONFIG=$(abspath $(CREDS))/kubeconfig"
	@echo "export TALOSCONFIG=$(abspath $(CREDS))/talosconfig"

clean: ## Remove saved plans
	rm -f enviroments/*/tfplan
