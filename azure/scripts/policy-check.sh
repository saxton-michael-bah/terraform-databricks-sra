#!/usr/bin/env bash
# Checks a Terraform plan of azure/tf with conftest against:
#   sra         the SRA rules in azure/policy/sra (NIST 800-53 mapped; see azure/policy/README.md)
#   security    Azure Verified Modules security rules (avmsec, aligned to the Microsoft Cloud Security Benchmark)
#   resiliency  Azure Proactive Resiliency Library v2
#   all         all of the above (default)
#
# Usage: scripts/policy-check.sh <tfvars-file> [scope]       plans azure/tf with the tfvars file, then checks the plan
#        scripts/policy-check.sh --plan <file> [scope]      checks an existing plan (binary from -out, or its JSON)
#
# Planning requires terraform and an authenticated `az login` (the plan reads Azure and Databricks account data).
# The upstream library is cloned and pinned to POLICY_LIBRARY_REF so new upstream rules cannot change results without
# a commit here. It is cloned rather than fetched with conftest --update because the repo contains symlinks, which
# go-getter refuses to copy. Set POLICY_LIBRARY_DIR to use a different clone location.
set -euo pipefail

usage="usage: $0 <tfvars-file> [sra|security|resiliency|all]  or  $0 --plan <plan-file> [scope]"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AZURE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# POLICY_TF_DIR selects the stack to plan: azure/tf (default) or azure/hunting/infra.
TF_DIR="${POLICY_TF_DIR:-$AZURE_DIR/tf}"
SRA_POLICY="$AZURE_DIR/policy/sra"
AVM_EXCEPTIONS="$AZURE_DIR/policy/avmsec/exception.rego"
# OPA capabilities without http.send and net.lookup_ip_addr, so no policy (ours or upstream) can make network calls.
CAPABILITIES="$AZURE_DIR/policy/capabilities.json"
LIB_DIR="${POLICY_LIBRARY_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/policy-library-avm}"
LIB_REF="${POLICY_LIBRARY_REF:-c840dd700c58d47573aaa48446879c4fb62e1cbc}"

abspath() { echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"; }

if [ "${1:-}" = "--plan" ]; then
  PLAN_FILE="$(abspath "${2:?$usage}")"
  SCOPE="${3:-all}"
else
  TFVARS="$(abspath "${1:?$usage}")"
  SCOPE="${2:-all}"
fi

case "$SCOPE" in
  sra|security|resiliency|all) ;;
  *) echo "unknown scope '$SCOPE'" >&2; echo "$usage" >&2; exit 2 ;;
esac

# Plans contain tenant, subscription and resource details: keep them out of the repo and remove them on exit.
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
PLAN_JSON="$WORK_DIR/tfplan.json"

if [ -n "${PLAN_FILE:-}" ]; then
  if jq -e '.resource_changes' "$PLAN_FILE" >/dev/null 2>&1; then
    cp "$PLAN_FILE" "$PLAN_JSON"
  else
    terraform -chdir="$TF_DIR" show -json "$PLAN_FILE" > "$PLAN_JSON"
  fi
else
  terraform -chdir="$TF_DIR" init -input=false >/dev/null
  terraform -chdir="$TF_DIR" plan -input=false -var-file="$TFVARS" -out="$WORK_DIR/tfplan.binary"
  terraform -chdir="$TF_DIR" show -json "$WORK_DIR/tfplan.binary" > "$PLAN_JSON"
fi

POLICY_ARGS=()
if [ "$SCOPE" != "sra" ]; then
  if [ ! -d "$LIB_DIR/.git" ]; then
    git clone --quiet https://github.com/Azure/policy-library-avm.git "$LIB_DIR"
  fi
  if ! git -C "$LIB_DIR" cat-file -e "$LIB_REF^{commit}" 2>/dev/null; then
    git -C "$LIB_DIR" fetch --quiet origin "$LIB_REF"
  fi
  # Export the pinned commit rather than using the clone's working tree, so local edits or untracked files in the
  # cache cannot change which policies run.
  mkdir -p "$WORK_DIR/policy-library"
  git -C "$LIB_DIR" archive "$LIB_REF" policy | tar -x -C "$WORK_DIR/policy-library"
fi
LIB_POLICY="$WORK_DIR/policy-library/policy"

case "$SCOPE" in
  sra)        POLICY_ARGS+=(-p "$SRA_POLICY") ;;
  security)   POLICY_ARGS+=(-p "$LIB_POLICY/avmsec" -p "$LIB_POLICY/common" -p "$AVM_EXCEPTIONS") ;;
  resiliency) POLICY_ARGS+=(-p "$LIB_POLICY/Azure-Proactive-Resiliency-Library-v2" -p "$LIB_POLICY/common") ;;
  all)        POLICY_ARGS+=(-p "$SRA_POLICY" -p "$LIB_POLICY" -p "$AVM_EXCEPTIONS") ;;
esac

cd "$WORK_DIR"
conftest test --all-namespaces --no-color --capabilities "$CAPABILITIES" "${POLICY_ARGS[@]}" tfplan.json
