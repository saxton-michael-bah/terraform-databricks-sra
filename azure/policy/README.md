# Azure SRA policy checks

Checks that the Azure SRA Terraform plan matches its security design before it is applied. Run them from `azure/`:

| Command | What it runs | Needs credentials |
|---|---|---|
| `make policy-ci` | Regal lint and unit tests for the rules in this folder, a Trivy scan of `tf/` and `hunting/infra/`, and both stacks' offline plan tests (every provider mocked). CI runs this on every change (`.github/workflows/azure-policy.yml`). | No |
| `make policy TFVARS=tf/my.tfvars` | `policy-ci`, then plans `tf/` and checks the plan. | `az login` |
| `make policy PLAN=tf/sra.tfplan` | `policy-ci`, then checks an existing plan (binary or JSON). | No |
| `make policy-plan-hunting TFVARS=hunting/infra/my.tfvars` | Plans `hunting/infra` and checks it against the SRA rules (`PLAN=` for an existing plan). | `az login` |

Add `SCOPE=sra`, `security` or `resiliency` to check the plan against one rule set only. Tools: `regal`, `conftest`,
`trivy`, and `terraform` for planning.

## Rule sets

- **SRA rules** (`sra/`): this repository's security design, each mapped to a NIST 800-53 control. Blocking rules
  (`deny`) fail the check; warnings (`warn`) report known gaps without failing.
- **Azure Verified Modules security rules** (`avmsec`) and the **Azure Proactive Resiliency Library v2**: cloned from
  [Azure/policy-library-avm](https://github.com/Azure/policy-library-avm) by `scripts/policy-check.sh`, pinned to
  `POLICY_LIBRARY_REF`. Update the pin deliberately and re-run `make policy`.
- **Trivy**: general Azure misconfiguration checks on the Terraform source.

Conftest runs with `capabilities.json`, which removes `http.send` and `net.lookup_ip_addr`, so no policy, including the
upstream library, can make network calls. Regenerate it with `make policy-capabilities` when you upgrade conftest.

## Layout

```
sra/
  lib/          shared helpers (reads resource_changes; skips values only known at apply)
  exceptions/   recorded exceptions to SRA rules, each with a reason
  fixtures/     test input builders
  workspace/    serverless workspaces, no classic compute (SRA-WS-012), account network policies (SRA-WS-*)
  network/      NSGs, routing, firewall and its rules                     (SRA-NET-*)
  storage/      storage accounts                                          (SRA-ST-*)
  keyvault/     Key Vault and keys                                        (SRA-KV-*)
  monitoring/   Log Analytics                                             (SRA-LOG-*)
  access/       Databricks grants, secret ACLs, permissions, admin and compute settings (SRA-ACC-*)
avmsec/         exceptions to the upstream avmsec rules
```

Each rule folder has a `*_test.rego` with a passing case and a failing case per rule.

## Exceptions

A deliberate deviation needs a written reason a reviewer can check against the code:

- **SRA rules**: add the resource to `sra/exceptions/exceptions.rego` under the rule ID. Addresses omit `[index]`, so
  one entry covers every instance. The exception applies to that resource only.
- **avmsec rules**: add the rule name to `avmsec/exception.rego`. Conftest exceptions skip the rule for the whole plan,
  so only do this when an SRA rule enforces the same control per resource.
- **Trivy**: add `#trivy:ignore:<ID>` above the resource in `tf/` with a comment giving the reason.

## Adding a rule

1. Add a `deny` (or `warn`) to the matching folder, with the next rule ID and the NIST 800-53 control in `lib.msg`.
2. Add a test that fails without the rule and one that passes for a compliant resource.
3. Run `make policy-ci`, then `make policy` against a real plan to confirm it matches the resources you expect.
