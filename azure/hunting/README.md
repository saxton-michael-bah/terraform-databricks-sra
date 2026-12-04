# Managed hunting: enforcement stack

Terraform that sets up and enforces tenant isolation for the managed hunting platform on the SRA spoke workspace. It
is separate from the pipeline bundle: **this stack decides who can see what; the bundle only moves data.**

```
azure/tf          SRA platform: hub, firewall, workspace, CMK, logging    (apply first)
azure/hunting/infra   this stack: catalog, identities, grants, serverless egress policy, analyst views, isolation test
<pipeline bundle>     separate repo: ingestion and transformation pipelines
```

## Isolation model

All customers' telemetry lives in shared tables clustered by `tenant_id`. Isolation fails closed:

| Schema | Written by | Readable by |
|---|---|---|
| `raw`, `silver`, `detections`, `intel` | pipeline bundle (as `hunt-platform`) | `hunt-platform`, `hunt-fleet` |
| `analyst` | this stack (views) | analyst pods, `hunt-fleet` |
| `control` | this stack (registry, pod mapping) | `hunt-platform` (registry volume only) |
| `enforcement` | this stack (isolation test script, canary) | `hunt-isolation-test` (its script only) |

- Analysts have **no** grants on pipeline schemas. They read views in `analyst` that return only rows whose
  `tenant_id` is mapped to a pod they belong to. A new pipeline table is invisible to analysts until it is added to
  `analyst_views` here, which makes every new dataset a reviewed change.
- `control.pod_tenants` is a view generated from `var.tenants`, so tenant-to-pod assignment is code-reviewed.
- Unfiltered views can only be published from `intel` (validated), which must never hold tenant data.
- `hunt-fleet` sees every tenant. Only service principals hold it permanently; humans get it through Entra PIM for
  Groups, time-limited.
- Catalog and schema grants are authoritative: grants made by hand on them are removed on the next apply. Table-level
  grants made by a table's owner are not, but they are inert for analysts, who have no `USE SCHEMA` on pipeline
  schemas; the isolation test also reports any privilege its principal holds there.
- `hunt-platform-admins` holds `ALL_PRIVILEGES` on the catalog and therefore sees every tenant unfiltered. Treat it as
  break-glass: no standing members, just-in-time membership through Entra PIM, audited.
- Accepted risk: the analyst views filter rows correctly and deny by default, but they are dynamic views, and
  Databricks does not guarantee that a dynamic view stops a user inferring facts about rows it hides (for example from
  predicates evaluated before the filter). "Fails closed" means no other tenant's rows are returned, not that nothing
  about them can be inferred. Unity Catalog row filters on the tenant-bearing tables would be the stronger control;
  they are not applied yet because their interaction with the owner's-rights views needs testing first.
- `hunt-isolation-test` runs hourly as a principal that may see only the test tenant `zz_isolation_test`. A sentinel
  tenant `zz_isolation_other` belongs to a pod with no members. The job fails, and emails `alert_email_addresses`, if
  the principal:
  - does not see exactly the test tenant's row in the canary view (so a filter that denies everything also fails),
  - sees any other tenant's row through an analyst view, or a `tenant_id` column through an unfiltered view,
  - finds anything in `analyst` this stack did not publish, or
  - holds any privilege on, or sees any table or volume in, a pipeline or control schema, or
  - can create or use classic compute: a cluster or pool entitlement (its own or a group's), a usable cluster policy,
    or a visible cluster or instance pool.

  Its script lives in a Unity Catalog volume only admins can write, not in `/Workspace/Shared` (which every workspace
  user can edit), because the job runs as a service principal.

## Contract with the pipeline bundle

Read `terraform output pipeline_bundle_inputs`.

1. Run as the `hunt-platform` service principal (`run_as_sp_app_id`).
2. Write only to `writable_schemas` in `catalog`.
3. Build one ingestion flow per enabled tenant from `registry_path` (`tenants[]`: Event Hubs host, hub, consumer group,
   Entra tenant). Authenticate with the multi-tenant app (`ingest_client_id` in the registry, secret in
   `secret_scope`/`client_secret_key`) against `https://<login_host>/<entra_tenant_id>/oauth2/v2.0/token`.
4. Set `tenant_id` from the registry entry of the source the row was read from, **never from the payload**. Keep the
   payload's own tenant claim in a separate column so mismatches can be investigated.
5. Every tenant-bearing table has a non-null `tenant_id` column and clusters on `tenant_id` and event time.
6. Run on serverless compute only (serverless pipelines or jobs). Hunting principals cannot create or use classic
   compute. Serverless egress is limited by this stack's network policy to SRA's spoke allowlist, the Entra token
   endpoint and enabled tenants' Event Hubs namespaces.
   - Pipelines set `serverless: true` and have no `clusters` block. Jobs leave out every cluster setting and take
     libraries from a job `environments` entry, with pinned versions.
   - Python dependencies are installed from PyPI, which the network policy allows only if SRA's `allowed_fqdns`
     includes it.
   - Streams use `availableNow` triggers (serverless has no `processingTime` trigger). For always-on ingestion, use a
     continuous pipeline, run by a continuous job so its performance mode applies.
   - Set `performance_target` on the job that runs each pipeline: `STANDARD` for batch work, `PERFORMANCE_OPTIMIZED`
     only where detection latency has a stated target.

## Serverless only

Everything runs on serverless: the analyst warehouse, the isolation test and the pipeline bundle. Classic compute is
blocked for every hunting principal (`compute.tf`):

- Entitlements on the pod groups, `hunt-fleet`, `hunt-platform` and `hunt-isolation-test` are set authoritatively, without
  cluster or instance pool creation.
- The plan fails if the workspace `users` group, which every hunting principal inherits from, can create clusters or
  pools.
- This stack creates and grants no cluster policies, clusters or pools. The isolation test fails if its principal can
  use any.

Egress is controlled by the spoke's serverless network policy, which this stack owns (`egress.tf`). It copies SRA's
spoke allowlist and ingress rules from `spoke_platform.serverless_egress` and adds the Entra token endpoint and the
Event Hubs namespace of each enabled tenant. SRA still binds the workspace to it:

1. Apply this stack. It creates `np-<suffix>-hunt` (output `network_policy_id`) and warns that the spoke is not bound
   to it yet.
2. In the SRA tfvars set `spoke_network_policy_override = "<network_policy_id>"` and apply `azure/tf`.
3. Re-apply this stack whenever SRA's `allowed_fqdns` or ingress settings change, so the copy stays current.

The policy applies to the whole workspace: any serverless workload in the spoke can reach enabled tenants' Event Hubs
namespaces. Reading a hub still requires the ingest app's secret. Only `hunt-platform` has an ACL on its secret scope, but every
admin of the spoke workspace can grant themselves access to any secret scope and edit jobs that run as the pipeline
identity, so spoke workspace admins are inside the all-tenant boundary. Assign that role through the same just-in-time
process as the fleet group.

## Onboarding a customer

1. Customer: create an Event Hubs namespace and hub, point the Defender XDR streaming API at it, create a consumer
   group (default `databricks-hunt`), then create our app's service principal and grant it read on that hub only:
   ```
   az ad sp create --id <ingest_app_client_id>
   az role assignment create --assignee <ingest_app_client_id> \
     --role "Azure Event Hubs Data Receiver" --scope <event hub resource ID>
   ```
   No subscription-level role is needed, and the customer can revoke access at any time.
2. Us: add the tenant to `tenants` (and the pod), apply. Egress (the network policy), registry and analyst access
   follow. Network policy changes reach serverless compute within about ten minutes.

## Offboarding a customer

1. Set `enabled = false` and apply: ingestion stops and egress is removed; the pod keeps access to history.
2. Customer removes the role assignment and service principal.
3. Delete the tenant's rows from every pipeline table (`DELETE ... WHERE tenant_id = '<id>'`), purge deletion vectors
   (`REORG TABLE ... APPLY (PURGE)`), then `VACUUM` once the retention period has passed. Remove the tenant from
   `tenants` and apply.

## Deploy

```
cd azure/hunting/infra
terraform init
terraform apply -var-file=<your>.tfvars
```

The SRA state is read through `sra_state` (local `../../tf/terraform.tfstate` by default). This stack's state contains
the ingestion app's client secret: use a backend with encryption and restricted access.

If SCIM or the account console already created any of the groups (`hunt-pod-<pod>`, `hunt-fleet`,
`hunt-platform-admins`), import them first, for example
`terraform import 'databricks_group.fleet' <group id>`, or the apply fails on a name conflict.

Things to confirm on the first deployment:
- Serverless egress to Event Hubs on port 9093 (Kafka). Databricks does not document port limits for network policy
  destinations. Test with the first tenant, and watch the denials in `system.access.outbound_network`. If 9093 is
  blocked, read the hub over AMQP on WebSockets (443) instead.
- The isolation test reads the entitlements of each group its principal belongs to. If the workspace refuses that to
  a non-admin service principal, the test fails with "cannot read entitlements of group"; fix that before relying on
  the hourly alert.
- Group membership: add analysts to `hunt-pod-<pod>`. Never add anyone to `hunt-pod-isolation-test` or
  `hunt-pod-isolation-other`.
- The registry and test script are written through the Files API to the catalog's storage, which has public network
  access disabled. If those writes fail, the Files API path is not reaching the storage account; check the NCC private
  endpoint rules the catalog module creates.
- Error-based side channels: Databricks views do not guarantee that an analyst's own predicates (for example a cast
  that fails on some values) are evaluated only after the tenant filter. Test this with a pod user against a view
  holding another tenant's rows before onboarding production customers.
