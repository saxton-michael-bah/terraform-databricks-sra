#!/usr/bin/env bash
# Runs the Azure Verified Modules policy library (avmsec security rules, aligned to the Microsoft Cloud Security
# Benchmark, and the Azure Proactive Resiliency Library v2) against a Terraform plan of azure/tf with conftest.
#
# Usage: scripts/policy-check.sh <tfvars-file> [security|resiliency|all]   (default: all)
#
# Requires terraform, conftest, git, and an authenticated `az login` (the plan reads Azure and Databricks account data).
# The library is cloned locally because conftest's --update cannot fetch it: the repo contains symlinks, which
# go-getter refuses to copy. Set POLICY_LIBRARY_DIR to use a different clone location.
set -euo pipefail

TFVARS="${1:?usage: $0 <tfvars-file> [security|resiliency|all]}"
SCOPE="${2:-all}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/../tf"
LIB_DIR="${POLICY_LIBRARY_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/policy-library-avm}"
EXCEPTIONS="$TF_DIR/policy/exception.rego"
TFVARS_ABS="$(cd "$(dirname "$TFVARS")" && pwd)/$(basename "$TFVARS")"

if [ -d "$LIB_DIR/.git" ]; then
  git -C "$LIB_DIR" pull --quiet --ff-only
else
  git clone --quiet --depth 1 https://github.com/Azure/policy-library-avm.git "$LIB_DIR"
fi

case "$SCOPE" in
  security)   POLICY_ARGS=(-p "$LIB_DIR/policy/avmsec" -p "$LIB_DIR/policy/common") ;;
  resiliency) POLICY_ARGS=(-p "$LIB_DIR/policy/Azure-Proactive-Resiliency-Library-v2" -p "$LIB_DIR/policy/common") ;;
  all)        POLICY_ARGS=(-p "$LIB_DIR/policy") ;;
  *) echo "unknown scope '$SCOPE' (expected security, resiliency, or all)" >&2; exit 2 ;;
esac
[ -f "$EXCEPTIONS" ] && POLICY_ARGS+=(-p "$EXCEPTIONS")

cd "$TF_DIR"
terraform init -input=false >/dev/null
terraform plan -input=false -var-file="$TFVARS_ABS" -out=tfplan.binary
terraform show -json tfplan.binary > tfplan.json

conftest test --all-namespaces "${POLICY_ARGS[@]}" tfplan.json
