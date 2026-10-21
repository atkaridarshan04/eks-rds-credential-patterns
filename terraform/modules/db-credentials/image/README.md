# db-bootstrap image

Build and push this once (and again only when `boto3`/`psycopg2-binary` versions change):

```
echo $GITHUB_TOKEN | docker login ghcr.io -u <your-github-username> --password-stdin
docker build --platform linux/amd64 -t ghcr.io/<your-github-username>/db-bootstrap:latest .
docker push ghcr.io/<your-github-username>/db-bootstrap:latest
```

`--platform linux/amd64` matters on Apple Silicon (or any arm64 machine) - without it you push an arm64 image, and the node group's `t3.medium` instances (amd64) fail to pull it with `no match for platform in manifest`.

GHCR packages are private by default - make yours public (package Settings → Change visibility), or pods will need an `imagePullSecret` this repo doesn't set up. ECR avoids that: node IAM roles already have ECR pull permission, so a private ECR image just works.

```
aws ecr create-repository --repository-name db-bootstrap
aws ecr get-login-password | docker login --username AWS --password-stdin <account>.dkr.ecr.<region>.amazonaws.com
docker build --platform linux/amd64 -t <account>.dkr.ecr.<region>.amazonaws.com/db-bootstrap:latest .
docker push <account>.dkr.ecr.<region>.amazonaws.com/db-bootstrap:latest
```

Set `bootstrap_image` in `terraform/terraform.tfvars` to whichever you pushed, and update the same reference hardcoded in `k8s/demo-app/migrate-job.yaml` and `deployment.yaml`.
