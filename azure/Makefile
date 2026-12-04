# Security and policy checks for the Azure SRA. Run from azure/.
#
#   make policy TFVARS=tf/my.tfvars   everything: lint and test the rules, scan the source, plan and check the plan
#   make policy PLAN=tf/sra.tfplan    the same, checking an existing plan instead of planning
#   make policy-ci                    the checks that need no Azure credentials (what CI runs)
#   make policy-plan-hunting TFVARS=hunting/infra/my.tfvars   check the hunting stack's plan
#
# Requires regal, conftest and trivy; planning also requires terraform and `az login`.

TRIVY_SEVERITY ?= MEDIUM,HIGH,CRITICAL
SCOPE ?= all
# OPA version embedded in the pinned conftest; policy/capabilities.json is generated from it.
OPA_VERSION ?= 1.21.1

.PHONY: policy policy-ci policy-lint policy-test trivy plan-test policy-plan policy-plan-hunting policy-capabilities

policy: policy-ci policy-plan

policy-ci: policy-lint policy-test trivy plan-test

# Lint the Rego (includes opa fmt). Vendored policies are excluded in policy/.regal/config.yaml.
policy-lint:
	regal lint policy

# Unit tests for the SRA rules.
policy-test:
	conftest verify --no-color --capabilities policy/capabilities.json -p policy/sra

# Scan the Terraform source of both stacks. Inline #trivy:ignore comments only work on source, so scan it, not the plan.
trivy:
	trivy config --skip-version-check --quiet --misconfig-scanners terraform --exit-code 1 \
		--severity $(TRIVY_SEVERITY) tf
	trivy config --skip-version-check --quiet --misconfig-scanners terraform --exit-code 1 \
		--severity $(TRIVY_SEVERITY) hunting/infra

# Offline plan tests for both stacks. Every provider is mocked, so these need no credentials.
plan-test:
	terraform -chdir=tf init -backend=false -input=false >/dev/null
	terraform -chdir=tf test -filter=tests/mock_plan.tftest.hcl
	terraform -chdir=hunting/infra init -backend=false -input=false >/dev/null
	terraform -chdir=hunting/infra test -filter=tests/mock_plan.tftest.hcl

# The hunting stack's plan, checked against the SRA rules (Databricks access rules apply to it).
policy-plan-hunting:
ifdef PLAN
	POLICY_TF_DIR=$(CURDIR)/hunting/infra scripts/policy-check.sh --plan $(PLAN) sra
else ifdef TFVARS
	POLICY_TF_DIR=$(CURDIR)/hunting/infra scripts/policy-check.sh $(TFVARS) sra
else
	$(error set TFVARS=<tfvars file> to plan hunting/infra, or PLAN=<plan file> to check an existing plan)
endif

policy-plan:
ifdef PLAN
	scripts/policy-check.sh --plan $(PLAN) $(SCOPE)
else ifdef TFVARS
	scripts/policy-check.sh $(TFVARS) $(SCOPE)
else
	$(error set TFVARS=<tfvars file> to plan, or PLAN=<plan file> to check an existing plan)
endif

# Regenerate policy/capabilities.json when upgrading conftest: OPA_VERSION must match `conftest --version`.
policy-capabilities:
	opa version | grep -q "Version: $(OPA_VERSION)$$" || { echo "need opa $(OPA_VERSION) on PATH" >&2; exit 1; }
	opa capabilities --current \
		| jq -c '.builtins |= map(select(.name != "http.send" and .name != "net.lookup_ip_addr"))' \
		> policy/capabilities.json
