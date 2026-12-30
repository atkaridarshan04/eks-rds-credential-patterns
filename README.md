# eks-rds-credential-patterns

A reference implementation of RDS credential management done properly on EKS: one RDS Postgres instance, a master credential that's never embedded in application config, a `migrator` role (DDL) split from an `app` role (DML-only), passwords that never touch Terraform state or Postgres's logs in plaintext, and the Kubernetes plumbing (EKS Pod Identity, External Secrets Operator, Reloader) that gets a rotated credential into a running pod with no manual step.

## Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./docs/assets/architecture-dark.svg">
  <img src="./docs/assets/architecture-light.svg" alt="Architecture: Change the database password without touching the app">
</picture>

[Open the diagram in full size](./docs/assets/architecture-full.png)

## Docs

- [`docs/architecture.md`](./docs/architecture.md) - the pattern itself: credential chain, SCRAM mechanism, Pod Identity, why rotation is a scheduled apply. Read this first.
- [`docs/bootstrap.md`](./docs/bootstrap.md) - building this from scratch.
- [`docs/migration.md`](./docs/migration.md) - adopting this pattern on an app that already has a shared/master credential.

## Layout

```bash
terraform/
├── modules/
│   ├── vpc/                 terraform-aws-modules/vpc/aws wrapper
│   ├── eks/                 terraform-aws-modules/eks/aws wrapper, Pod Identity enabled
│   ├── pod-identity-role/   reusable IAM role + aws_eks_pod_identity_association
│   ├── rds/                 single Postgres instance, AWS-managed master password
│   ├── db-credentials/      per-role creds (ephemeral + write-only) + bootstrap Job
│   └── platform/            External Secrets Operator + Reloader (Helm), ClusterSecretStore
└── *.tf                     root wiring: vpc -> eks -> rds -> db-credentials -> platform

.github/workflows/
└── rotate-credentials.yml   scheduled apply that rotates migrator/app credentials

k8s/
├── platform/               notes on what the platform module gives every namespace
└── demo-app/               tiny Python + Postgres demo app proving the chain works

docs/
├── architecture.md         the pattern itself - read this first
├── bootstrap.md            building this from scratch
└── migration.md            adopting this pattern on an app with a shared/master credential
```

## Quickstart

Full walkthrough in [docs/bootstrap.md](./docs/bootstrap.md); short version:

1. Create a state bucket, `terraform init` with `-backend-config`.
2. Build and push the image in `terraform/modules/db-credentials/image`.
3. `cp terraform/terraform.tfvars.example terraform/terraform.tfvars`, set `bootstrap_image`.
4. `terraform apply` - one pass, no `-target` staging needed.
5. Deploy `k8s/demo-app/` (see its README for the apply order).
6. Rotation runs on `rotate-credentials.yml`'s schedule; to force one now, write a new value to `terraform/rotation.auto.tfvars` and apply.
