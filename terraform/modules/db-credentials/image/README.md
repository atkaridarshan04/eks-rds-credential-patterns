# db-bootstrap image

Build and push this once (and again only when `boto3`/`psycopg2-binary` versions change):

```
docker build -t <your-registry>/db-bootstrap:latest .
docker push <your-registry>/db-bootstrap:latest
```

Set `bootstrap_image` in `terraform/terraform.tfvars` to the pushed image reference. `k8s/demo-app/migrate-job.yaml` also runs this same image (it has the `boto3`/`psycopg2` it needs already) - update its hardcoded image reference to match if you're not using the exact tag shown above.
