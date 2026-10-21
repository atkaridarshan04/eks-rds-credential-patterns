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
aws s3api create-bucket --bucket <your-tfstate-bucket> --region ap-south-1
```

```
terraform -chdir=terraform init \
  -backend-config="bucket=<your-tfstate-bucket>" \
  -backend-config="key=eks-rds-credential-patterns/terraform.tfstate" \
  -backend-config="region=ap-south-1" \
  -backend-config="use_lockfile=true"
```

`use_lockfile=true` uses S3's native locking - no DynamoDB table to create.

## 2. Build and push the bootstrap image

```
cd terraform/modules/db-credentials/image
echo $GITHUB_TOKEN | docker login ghcr.io -u <your-github-username> --password-stdin
docker build --platform linux/amd64 -t ghcr.io/<your-github-username>/db-bootstrap:latest .
docker push ghcr.io/<your-github-username>/db-bootstrap:latest
```

See the image's own README for why this is private by default (and the ECR alternative if you'd rather not deal with that).

## 3. Configure variables

```
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
```

Set `bootstrap_image` to the image you just pushed. The defaults otherwise stand up one database (`appdb`) with a `appdb_migrator` and `appdb_app` role pair - add more entries to `databases` for more services/tenants.

## 4. Apply

```
terraform -chdir=terraform plan
terraform -chdir=terraform apply
```

In order: VPC, EKS (Pod Identity enabled, IRSA disabled), RDS (AWS-managed master password), a Pod Identity role per AWS-authenticating workload, the bootstrap Job (creates the migrator/app roles and `appdb`, sets SCRAM verifiers, grants DML), and the platform layer (ESO + Reloader via Helm, plus the `ClusterSecretStore`).

Expect this to take 15-20 minutes - EKS cluster creation dominates. One apply, no `-target` staging: `ClusterSecretStore` uses `kubectl_manifest` (`lazy_load = true`) instead of `kubernetes_manifest`, and `db_credentials`/`platform` each carry an explicit `depends_on = [module.eks]` so nodes are actually ready first, not just the control plane.

## 5. Verify the credential chain

```
aws eks update-kubeconfig --name eks-rds-credential-patterns
kubectl get pods -n db-bootstrap        # the bootstrap Job should show Completed
kubectl get pods -n external-secrets    # external-secrets + reloader running
kubectl get clustersecretstore          # aws-secrets-manager, status Valid
```

![bootstrap Job completed, logs showing database/role creation](assets/bootstrap-job-logs.png)

```
terraform -chdir=terraform output role_secret_arns
```

Each ARN there is a credential the bootstrap Job just created and set on Postgres - nothing has read it into a Kubernetes Secret yet; that's what the demo app's `ExternalSecret` does next.

To prove a credential actually works, independent of the demo app, run an ephemeral debug pod directly against it:

```
kubectl run psql-check --rm -it --restart=Never --image=postgres:18-alpine -- \
  psql "host=$(terraform -chdir=terraform output -raw rds_endpoint) user=appdb_app dbname=appdb sslmode=require" \
  -c "SELECT current_user;"
```

![psql confirming current_user is appdb_app](assets/verify-psql-current-user.png)

It'll prompt for the password - fetch it with `aws secretsmanager get-secret-value --secret-id eks-rds-credential-patterns/appdb/appdb_app --query SecretString --output text | jq -r .password`.

## 6. Deploy the demo app

No separate build - the demo app and `migrate-job.yaml` both reuse the image pushed in step 2 (see `k8s/demo-app/README.md`). Then, in order:

```
kubectl apply -f k8s/demo-app/namespace.yaml
kubectl apply -f k8s/demo-app/external-secret-app.yaml
kubectl apply -f k8s/demo-app/migrate-job.yaml
kubectl wait --for=condition=Complete job/demo-app-migrate -n demo-app --timeout=60s
kubectl apply -f k8s/demo-app/deployment.yaml
kubectl port-forward -n demo-app svc/demo-app-backend 8080:80
```

`curl localhost:8080` should return `{"status": "ok", "greeting": "Docker"}` - the app connected as `appdb_app`, read a row the migrator seeded, and that's the whole chain working end to end.

To see the same row directly, independent of the app:

```
kubectl run psql-check --rm -it --restart=Never --image=postgres:18-alpine -- \
  psql "host=$(terraform -chdir=terraform output -raw rds_endpoint) user=appdb_app dbname=appdb sslmode=require" \
  -c "SELECT * FROM greetings;"
```

![psql showing the greetings row the migrator seeded](assets/verify-psql-greetings-row.png)

Password: `aws secretsmanager get-secret-value --secret-id eks-rds-credential-patterns/appdb/appdb_app --query SecretString --output text | jq -r .password`.

To check the roles themselves, connect the same way as `appdb_migrator` instead (swap `user=` and fetch its own secret from `.../appdb/appdb_migrator`), then run `\du appdb*` - confirms both roles exist with the expected split: migrator can create objects, app is login-only with no creation rights.

## 7. Prove rotation works

Routine rotation is `.github/workflows/rotate-credentials.yml` on a monthly schedule (architecture.md section 7). To see the same mechanism fire without waiting, run what the workflow runs:

```
echo 'password_versions = { appdb_migrator = 99, appdb_app = 99 }' > terraform/rotation.auto.tfvars
terraform -chdir=terraform apply
```

Watch: a new `db-bootstrap-<hash>` Job runs and `ALTER ROLE`s, the `appdb_app` secret gets a new version, ESO syncs it on the next `refreshInterval`, and Reloader rolls `demo-app-backend` - `kubectl rollout status deployment/demo-app-backend -n demo-app` shows a new generation, with no manual step.

Adopting this on an app that currently uses something weaker (a shared user, or the master password directly)? See `migration.md` instead.
