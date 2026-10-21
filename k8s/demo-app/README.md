# Demo app

A small, unmodified Spring Boot + Postgres app, used only to prove the credential plumbing actually works end to end - it is not part of the pattern itself.

Source: [`docker/awesome-compose/spring-postgres/backend`](https://github.com/docker/awesome-compose/tree/main/spring-postgres/backend). One table (`greetings`), one page that reads a row from it. Good fit: Spring Boot reads `spring.datasource.*` from env vars with no code change (`SPRING_DATASOURCE_URL/USERNAME/PASSWORD`) - exactly what `external-secret-app.yaml` populates.

## Build

```
git clone https://github.com/docker/awesome-compose.git
cd awesome-compose/spring-postgres/backend
docker build -t <your-registry>/demo-app-backend:latest .
docker push <your-registry>/demo-app-backend:latest
```

Update the image reference in `deployment.yaml` to match. `migrate-job.yaml` needs no build of its own - it reuses whatever you pushed for `bootstrap_image` (`terraform/modules/db-credentials/image`); update its hardcoded image reference too if that tag differs from the placeholder.

`migrate-job.yaml` is a separate Job, not a Deployment init container: an init container reruns per pod (N times across `replicas: 2`, and again on every Reloader-triggered restart), where a Job runs once per release. Automating the sequencing further would mean a Helm or ArgoCD hook; here it's just applied in order.

## Apply order

```
kubectl apply -f namespace.yaml
kubectl apply -f external-secret-app.yaml
kubectl wait --for=condition=Ready externalsecret -n demo-app demo-app-db-credentials --timeout=60s
kubectl apply -f migrate-job.yaml
kubectl wait --for=condition=Complete job/demo-app-migrate -n demo-app --timeout=60s
kubectl apply -f deployment.yaml
```

Then `kubectl port-forward -n demo-app svc/demo-app-backend 8080:80` and open `http://localhost:8080` - it should render "Hello Docker!".

See `docs/bootstrap.md` for the full build order, including testing a rotation against this app.
