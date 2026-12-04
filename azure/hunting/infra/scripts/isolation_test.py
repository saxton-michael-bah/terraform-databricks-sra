"""Tenant isolation test.

Deployed to a Unity Catalog volume and scheduled by the enforcement stack (azure/hunting/infra). Runs as
hunt-isolation-test, the only member of the isolation-test pod, which may see only the isolation-test tenant. Exits
non-zero, failing the job, if isolation does not hold.
"""

import argparse
import sys

from pyspark.sql import SparkSession


def csv(value: str) -> list[str]:
    return [v for v in value.split(",") if v]


def classic_compute_failures() -> list[str]:
    from databricks.sdk import WorkspaceClient

    w = WorkspaceClient()
    found: list[str] = []
    classic = {"allow-cluster-create", "allow-instance-pool-create"}

    me = w.current_user.me()
    for e in me.entitlements or []:
        if e.value in classic:
            found.append(f"test principal holds entitlement {e.value}")
    for g in me.groups or []:
        try:
            group = w.groups.get(g.value)
        except Exception as exc:  # an unreadable group must not pass silently
            found.append(f"cannot read entitlements of group {g.display}: {exc}")
            continue
        for e in group.entitlements or []:
            if e.value in classic:
                found.append(f"group {g.display} grants {e.value}")

    # Each of these lists only what the caller may use.
    for p in w.cluster_policies.list():
        found.append(f"cluster policy {p.name} ({p.policy_id}) is usable")
    for c in w.clusters.list():
        found.append(f"cluster {c.cluster_name} ({c.cluster_id}) is visible")
    for ip in w.instance_pools.list():
        found.append(f"instance pool {ip.instance_pool_name} ({ip.instance_pool_id}) is visible")
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", required=True)
    parser.add_argument("--test-tenant", required=True)
    parser.add_argument("--canary-view", required=True)
    parser.add_argument("--tenant-views", type=csv, default=[])
    parser.add_argument("--shared-views", type=csv, default=[])
    parser.add_argument("--denied-schemas", type=csv, default=[])
    parser.add_argument("--require-serverless-only", action="store_true")
    args = parser.parse_args()

    spark = SparkSession.builder.getOrCreate()
    cat = f"`{args.catalog}`"
    info = f"{cat}.information_schema"
    failures: list[str] = []

    def rows(sql: str):
        return spark.sql(sql).collect()

    # 1. Canary: the filter must return exactly the test tenant's row. This fails if the filter denies everything
    #    (a test that sees nothing proves nothing) as well as if it leaks the sentinel tenant.
    canary = sorted(r.tenant_id for r in rows(f"SELECT tenant_id FROM {cat}.`analyst`.`{args.canary_view}`"))
    if canary != [args.test_tenant]:
        failures.append(f"canary view returned {canary}, expected exactly [{args.test_tenant!r}]")

    # 2. The analyst schema holds exactly what the stack published.
    expected = set(args.tenant_views) | set(args.shared_views) | {args.canary_view}
    published = {r.table_name for r in rows(f"SELECT table_name FROM {info}.tables WHERE table_schema = 'analyst'")}
    for name in sorted(expected - published):
        failures.append(f"analyst.{name}: published but not visible to the test principal")
    for name in sorted(published - expected):
        failures.append(f"analyst.{name}: not published by the enforcement stack")

    # 3. No other tenant's rows through any tenant-scoped view.
    if not args.tenant_views:
        failures.append("no tenant-scoped analyst views are published; nothing real is being tested")
    for view in args.tenant_views:
        if view not in published:
            continue
        for r in rows(
            f"SELECT tenant_id, count(*) AS n FROM {cat}.`analyst`.`{view}` "
            f"WHERE tenant_id IS NULL OR tenant_id <> '{args.test_tenant}' GROUP BY tenant_id"
        ):
            failures.append(f"analyst.{view}: {r.n} rows of tenant {r.tenant_id!r} visible")

    # 4. Unfiltered views must not carry tenant_id.
    if args.shared_views:
        names = ", ".join(f"'{v}'" for v in args.shared_views)
        for r in rows(
            f"SELECT table_name FROM {info}.columns WHERE table_schema = 'analyst' "
            f"AND table_name IN ({names}) AND lower(column_name) = 'tenant_id'"
        ):
            failures.append(f"analyst.{r.table_name}: unfiltered view exposes a tenant_id column")

    # 5. Nothing in the pipeline or control schemas: no schema privilege, no visible table or volume. information_schema
    #    lists only what the caller (or one of its groups) holds a privilege on.
    if args.denied_schemas:
        schemas = ", ".join(f"'{s}'" for s in args.denied_schemas)
        for r in rows(f"SELECT schema_name, grantee, privilege_type FROM {info}.schema_privileges WHERE schema_name IN ({schemas})"):
            failures.append(f"{r.schema_name}: {r.privilege_type} held via {r.grantee}")
        for view in ("tables", "volumes"):
            schema_col = "table_schema" if view == "tables" else "volume_schema"
            name_col = "table_name" if view == "tables" else "volume_name"
            for r in rows(f"SELECT {schema_col} AS s, {name_col} AS n FROM {info}.{view} WHERE {schema_col} IN ({schemas})"):
                failures.append(f"{r.s}.{r.n}: visible to the test principal")

    # 6. No classic compute: hunting runs only on serverless, whose egress the hunting network policy controls. Classic
    #    compute would leave through another path. The test principal belongs to the same workspace users group as
    #    every hunting principal, so an entitlement or policy granted to that group shows up here too.
    if args.require_serverless_only:
        failures.extend(classic_compute_failures())

    if failures:
        print("Tenant isolation test FAILED:\n  " + "\n  ".join(failures), file=sys.stderr)
        return 1

    print(
        f"Tenant isolation holds: canary, {len(args.tenant_views)} tenant-scoped views, "
        f"{len(args.shared_views)} unfiltered views, {len(args.denied_schemas)} restricted schemas"
        + (", no classic compute." if args.require_serverless_only else ".")
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
