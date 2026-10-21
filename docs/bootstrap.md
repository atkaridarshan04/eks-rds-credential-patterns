# Bootstrap: building this from scratch

Read `architecture.md` first if you haven't - this doc is the build order, not the rationale.

## Prerequisites

- Terraform >= 1.10 (ephemeral values), AWS provider >= 6.0
- AWS CLI configured with credentials that can create VPC/EKS/RDS/IAM resources
- `kubectl`, `docker`
- A container registry you can push to (ECR, GHCR, whatever)

## 1. State backend

This repo's root `backend "s3"` block is intentionally empty - supply it per-environment so the same code can be applied to more than one account/region without editing `.tf` files:

```
aws s3api create-bucket --bucket <your-tfstate-bucket> --region us-east-1
```

```
terraform -chdir=terraform init \
  -backend-config="bucket=<your-tfstate-bucket>" \
  -backend-config="key=eks-rds-credential-patterns/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="use_lockfile=true"
```

`use_lockfile=true` uses S3's native locking - no DynamoDB table to create.

## 2. Build and push the bootstrap image

```
cd terraform/modules/db-credentials/image
docker build -t <your-registry>/db-bootstrap:latest .
docker push <your-registry>/db-bootstrap:latest
```

## 3. Configure variables

```
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Set `bootstrap_image` to the image you just pushed. The defaults otherwise stand up one database (`appdb`) with a `appdb_migrator` and `appdb_app` role pair - add more entries to `databases` for more services/tenants.

## 4. Apply

```
terraform -chdir=terraform apply
```

In order: VPC, EKS (Pod Identity enabled, IRSA disabled), RDS (AWS-managed master password), a Pod Identity role per AWS-authenticating workload, the bootstrap Job (creates the migrator/app roles and `appdb`, sets SCRAM verifiers, grants DML), and the platform layer (ESO + Reloader via Helm, plus the `ClusterSecretStore`).

Expect this to take 15-20 minutes - EKS cluster creation dominates. One apply, no `-target` staging: the `ClusterSecretStore` uses `kubectl_manifest` (`lazy_load = true`) instead of `kubernetes_manifest`, which would otherwise need the cluster and CRD to already exist at plan time.

## 5. Verify the credential chain

```
aws eks update-kubeconfig --name eks-rds-credential-patterns
kubectl get pods -n db-bootstrap        # the bootstrap Job should show Completed
kubectl get pods -n external-secrets    # external-secrets + reloader running
kubectl get clustersecretstore          # aws-secrets-manager, status Valid
```

```
terraform -chdir=terraform output role_secret_arns
```

Each ARN there is a credential the bootstrap Job just created and set on Postgres - nothing has read it into a Kubernetes Secret yet; that's what the demo app's `ExternalSecret` does next.

To prove a credential actually works, independent of the demo app, run an ephemeral debug pod directly against it:

```
kubectl run psql-check --rm -it --restart=Never --image=postgres:16-alpine -- \
  psql "host=$(terraform -chdir=terraform output -raw rds_endpoint) user=appdb_app dbname=appdb sslmode=require" \
  -c "SELECT current_user;"
```

It'll prompt for the password - fetch it with `aws secretsmanager get-secret-value --secret-id eks-rds-credential-patterns/appdb/appdb_app --query SecretString --output text | jq -r .password`.

## 6. Deploy the demo app

See `k8s/demo-app/README.md` for building/pushing the app's image - `migrate-job.yaml` needs no separate build, it reuses the image pushed in step 2. Then, in order:

```
kubectl apply -f k8s/demo-app/namespace.yaml
kubectl apply -f k8s/demo-app/external-secret-app.yaml
kubectl apply -f k8s/demo-app/migrate-job.yaml
kubectl wait --for=condition=Complete job/demo-app-migrate -n demo-app --timeout=60s
kubectl apply -f k8s/demo-app/deployment.yaml
kubectl port-forward -n demo-app svc/demo-app-backend 8080:80
```

`http://localhost:8080` should render "Hello Docker!" - the app connected as `appdb_app`, read a row the migrator seeded, and that's the whole chain working end to end.

## 7. Prove rotation works

Routine rotation is `.github/workflows/rotate-credentials.yml` on a monthly schedule (architecture.md section 7). To see the same mechanism fire without waiting, run what the workflow runs:

```
echo 'password_versions = { appdb_migrator = 99, appdb_app = 99 }' > terraform/rotation.auto.tfvars
terraform -chdir=terraform apply
```

Watch: a new `db-bootstrap-<hash>` Job runs and `ALTER ROLE`s, the `appdb_app` secret gets a new version, ESO syncs it on the next `refreshInterval`, and Reloader rolls `demo-app-backend` - `kubectl rollout status deployment/demo-app-backend -n demo-app` shows a new generation, with no manual step.

Adopting this on an app that currently uses something weaker (a shared user, or the master password directly)? See `migration.md` instead.
