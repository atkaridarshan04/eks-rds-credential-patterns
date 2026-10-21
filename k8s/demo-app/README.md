# Demo app

A ~20-line Python HTTP server proving the credential plumbing works end to end - not part of the pattern itself. It returns the `greetings` row `migrate-job.yaml` seeds as JSON, reconnecting fresh on every request so a 200 proves the live credential works, not just whatever was valid at pod start.

No build: reuses `bootstrap_image` (`terraform/modules/db-credentials/image`), already has `psycopg2`/`boto3`. Update the hardcoded image reference in `deployment.yaml` if your tag differs.

`migrate-job.yaml` is a separate Job, not a Deployment init container: an init container reruns per pod (N times across `replicas: 2`, and again on every Reloader restart), where a Job runs once per release.

## Apply order

```
kubectl apply -f namespace.yaml
kubectl apply -f external-secret-app.yaml
kubectl wait --for=condition=Ready externalsecret -n demo-app demo-app-db-credentials --timeout=60s
kubectl apply -f migrate-job.yaml
kubectl wait --for=condition=Complete job/demo-app-migrate -n demo-app --timeout=60s
kubectl apply -f deployment.yaml
```

Then `kubectl port-forward -n demo-app svc/demo-app-backend 8080:80` and `curl localhost:8080` - it should return `{"status": "ok", "greeting": "Docker"}`.

See `docs/bootstrap.md` for the full build order, including testing a rotation against this app.
