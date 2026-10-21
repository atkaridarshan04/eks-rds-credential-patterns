# Architecture

One RDS Postgres instance on EKS, with the credential chain apps need to use it safely. This doc explains the pattern; `bootstrap.md` builds it, `migration.md` covers adopting it on an app currently using something weaker.

## 1. Instance topology

One RDS instance per environment, not per project. Services and tenants share it, separated at the database level (section 2) - fewer instances to patch and pay for. Give a service its own instance only for a hard compliance boundary or incompatible scaling/blast-radius needs.

## 2. Database and tenancy layout

Each service/tenant gets its own database on the shared instance - independent ownership, independent grants, a `DROP DATABASE` blast radius. Schema-per-tenant suits very many small tenants (connection-count overhead); shared-schema-plus-RLS suits tenants that must query across each other's data. Database-per-service/tenant is the default here.

Postgres grants `CONNECT` to `PUBLIC` on every database by default, which would let `appdb_app` reach other databases too - the bootstrap Job revokes it for databases it creates fresh; for an existing one (`migration.md`), only by hand, after confirming every current connector already has an explicit grant.

## 3. Credential chain: master → migrator → app

```mermaid
flowchart LR
    M["RDS master\n(AWS-managed secret,\nauto-rotated every 7 days)"] -->|used once,\nby the bootstrap Job only| B["Bootstrap Job\n(creates roles + databases)"]
    B -->|CREATE ROLE, GRANT| Mig["migrator role\n(owns the database, DDL)"]
    B -->|CREATE ROLE, GRANT| App["app role\n(DML only: SELECT/INSERT/UPDATE/DELETE)"]
    Mig -->|runs migrations| DB[(Postgres database)]
    App -->|runtime queries| DB
```

- **Master** - never in app config. `manage_master_user_password = true` has RDS own and auto-rotate it; the bootstrap Job is the only reader, only at apply time.
- **Migrator** - owns the database, runs DDL. Migration tooling (Flyway, Liquibase, a plain SQL file) connects as this.
- **App** - DML only, including future tables via `ALTER DEFAULT PRIVILEGES`. The running service connects as this - it cannot create or drop a table even if compromised.

Splitting migrator from app is the point: a leaked app credential lets an attacker read/write rows, not drop or create tables.

## 4. Creating a credential without plaintext existing in two places at once

```mermaid
sequenceDiagram
    participant TF as Terraform
    participant SM as Secrets Manager
    participant Job as Bootstrap Job (Pod Identity)
    participant PG as Postgres

    TF->>TF: ephemeral random_password (never written to state)
    TF->>SM: secret_string_wo (write-only argument)
    Note over TF,SM: Terraform state holds a version number, never the password
    Job->>SM: GetSecretValue (own IAM role, scoped to this ARN only)
    SM-->>Job: {username, password, host, port, dbname}
    Job->>Job: compute SCRAM-SHA-256 verifier (PBKDF2 + HMAC, RFC 5802)
    Job->>PG: ALTER ROLE "app" PASSWORD '<verifier>'
    Note over Job,PG: Postgres receives a pre-hashed verifier, never the plaintext password
```

- **Terraform state never holds the password.** `ephemeral "random_password"` can't be persisted, and flows into `aws_secretsmanager_secret_version` only through the write-only argument `secret_string_wo`. State holds just a `secret_string_wo_version` integer - bumping it is what pushes a new value.
- **Postgres never sees the plaintext either.** The bootstrap Job fetches the password from Secrets Manager and computes a SCRAM-SHA-256 verifier itself (`PBKDF2-HMAC-SHA256` → `ClientKey`/`StoredKey`/`ServerKey`). `ALTER ROLE ... PASSWORD` accepts that verifier directly, so the plaintext never appears in a SQL statement.

## 5. EKS Pod Identity, not IRSA

Every AWS-authenticating workload here - the bootstrap Job, ESO, and the demo app's migrate Job - uses EKS Pod Identity: `aws_eks_pod_identity_association` ties an IAM role directly to a `(cluster, namespace, service account)` tuple - no OIDC provider, no trust-policy conditions, no JWT audience string to maintain. This isn't just this repo's preference: AWS's own EKS user guide states "we recommend using EKS Pod Identities to grant access to AWS resources to your pods whenever possible" - IRSA remains relevant mainly outside EKS (self-managed Kubernetes, EKS Anywhere), where Pod Identity isn't available.

```mermaid
flowchart LR
    SA["ServiceAccount\n(db-bootstrap)"] -.associated via\nTerraform.-> Role["IAM role\n(scoped to exactly\nthe secret ARNs it needs)"]
    Agent["EKS Pod Identity Agent\n(node-local addon)"] -->|vends credentials| Pod["Bootstrap Job pod"]
    Pod -->|uses SA: db-bootstrap| SA
```

Each role is scoped to exactly the secret ARNs that workload needs - nothing broader.

## 6. Secrets Manager to a running pod: ESO + Reloader

```mermaid
flowchart LR
    SM[(Secrets Manager\nrole secret)] -->|ClusterSecretStore| ESO[External Secrets Operator]
    ESO -->|syncs on refreshInterval| K8sSecret["Kubernetes Secret\n(demo-app-db-credentials)"]
    K8sSecret -->|watched| Reloader[Reloader]
    Reloader -->|rolling restart on change| Deploy[App Deployment]
    Deploy -->|reconnects with new credential| DB[(Postgres)]
```

ESO mirrors a Secrets Manager secret into a Kubernetes Secret on a `refreshInterval` - it doesn't rotate anything itself. Reloader restarts anything annotated `reloader.stakater.com/auto: "true"` when that Secret changes, which is what gets a new password into a pod that only reads it once, at startup.

Two separate gaps, not one: Postgres has the new password immediately, but the Secret only catches up on ESO's next tick, and the pod only catches up once Reloader restarts it after that. `refreshInterval` is minutes, not hours, to keep the first gap short - Reloader only covers the second.

This path is for long-running workloads only. The demo app's one-shot migrate Job skips it entirely - Reloader doesn't watch Jobs (they don't get "restarted," they run once and exit), so it fetches its credential directly via its own Pod Identity role instead (section 5).

## 7. Rotation is a scheduled `terraform apply`, not a Secrets Manager Lambda

The master's 7-day auto-rotation is a special case - RDS rotates it through its own control plane, no Lambda. Any other secret's native scheduled rotation always needs a Lambda, since Secrets Manager doesn't know how to speak Postgres.

That Lambda would be a second writer of the same secret Terraform already writes (section 4), and the two don't compose safely: the bootstrap Job's version bump does an unstaged overwrite, while a rotation Lambda runs its own staged AWSPENDING/AWSCURRENT protocol - a version bump mid-rotation can pull the rug out from under the Lambda's `testSecret` step. Two owners of one secret is the hazard, not the Lambda itself.

So Terraform stays the only owner, and "scheduled" comes from scheduling the apply: `.github/workflows/rotate-credentials.yml` increments a counter in `terraform/.rotation-generation`, regenerates `rotation.auto.tfvars` from it, applies, and commits both back. The committed files are the source of truth, so a local `terraform apply` always sees the same value the last scheduled run left - no drift between what's in state and what's checked in.
