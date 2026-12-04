# Security and policy checks for the Azure SRA. Run from azure/.
#
#   make policy TFVARS=tf/my.tfvars   everything: lint and test the rules, scan the source, plan and check the plan
#   make policy PLAN=tf/sra.tfplan    the same, checking an existing plan instead of planning
#   make policy-ci                    the checks that need no Azure credentials (what CI runs)
#
# Requires regal, conftest and trivy; planning also requires terraform and `az login`.

TRIVY_SEVERITY ?= MEDIUM,HIGH,CRITICAL
SCOPE ?= all

.PHONY: policy policy-ci policy-lint policy-test trivy policy-plan

policy: policy-ci policy-plan

policy-ci: policy-lint policy-test trivy

# Lint the Rego (includes opa fmt). Vendored policies are excluded in policy/.regal/config.yaml.
policy-lint:
	regal lint policy

# Unit tests for the SRA rules.
policy-test:
	conftest verify --no-color -p policy/sra

# Scan the Terraform source. Inline #trivy:ignore comments only work on source, so scan tf/, not the plan.
trivy:
	trivy config --skip-version-check --quiet --misconfig-scanners terraform --exit-code 1 \
		--severity $(TRIVY_SEVERITY) tf

policy-plan:
ifdef PLAN
	scripts/policy-check.sh --plan $(PLAN) $(SCOPE)
else ifdef TFVARS
	scripts/policy-check.sh $(TFVARS) $(SCOPE)
else
	$(error set TFVARS=<tfvars file> to plan, or PLAN=<plan file> to check an existing plan)
endif
