# Migration: adopting this pattern on an existing app

`bootstrap.md` assumes a clean start. This covers the common real case: an app with data already in Postgres, connecting as one shared credential - often the RDS master, or a single user that owns the schema and runs queries. The problem is splitting that one identity into a migrator (owns the schema) and an app role (DML only) without losing data or downtime.

## Starting point / target state

A single role - `legacy_app` - owns every table and is what the app connects as: it can read, write, and `DROP TABLE` with the same credential. Target is `architecture.md`'s model: a `migrator` role owning the schema, an `app` role with DML only, managed by `terraform/modules/db-credentials` like any other role pair.

## Steps

**1. Point `databases` at the existing database**, with new role names (`legacyapp_migrator` / `legacyapp_app` - don't reuse `legacy_app`). `terraform apply` creates both roles with SCRAM-verified passwords and the usual grants; they just don't own anything yet.

**2. Reassign ownership**, connected as the RDS master:

```sql
REASSIGN OWNED BY legacy_app TO legacyapp_migrator;
```

Moves every table/sequence/view/function `legacy_app` owns to `legacyapp_migrator` in one statement - catalog entries only, no data copied, no rows locked.

**3. Grant the app role DML + future-table privileges** (the bootstrap Job already did this in step 1 if `databases` includes the entry - same grants as `architecture.md` section 3, now against pre-existing tables):

```sql
GRANT USAGE ON SCHEMA public TO legacyapp_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO legacyapp_app;
ALTER DEFAULT PRIVILEGES FOR ROLE legacyapp_migrator IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO legacyapp_app;
```

**4. Cut the app over** - point its `ExternalSecret` at `legacyapp_app` and let Reloader roll it. `legacy_app` connections stay valid until they close, so both credentials work during the rollout. Verify the new pods use the new role (`SELECT current_user`, or `pg_stat_activity.usename`) before moving on.

**5. Point your migration tool at `legacyapp_migrator`** - same role `k8s/demo-app/migrate-job.yaml` uses.

**6. Confirm nothing still connects as `legacy_app`** (check `pg_stat_activity`/connection logs over a window covering your longest-lived pool), then disable rather than delete:

```sql
ALTER ROLE legacy_app NOLOGIN;
```

Leave it a few days before `DROP ROLE legacy_app` - `NOLOGIN` is reversible, `DROP ROLE` isn't.

**7. Stop using the master beyond this migration.** If `legacy_app` was the master user itself, this is the step that fixes it: once step 6 is done, no app holds the master credential, and `architecture.md`'s chain - master used once, migrator for DDL, app for DML - holds going forward.

## Why this order

Step 2 before step 4: step 3's `ALTER DEFAULT PRIVILEGES FOR ROLE` needs `legacyapp_migrator` to already own the tables. Step 4 before confirming step 6 is what makes this zero-downtime: old and new credentials both work until you explicitly revoke the old one.
