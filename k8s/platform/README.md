# Platform layer

External Secrets Operator and Reloader are installed by Terraform (`terraform/modules/platform`), not as raw manifests here - both depend on the Pod Identity role Terraform also creates for ESO, so they stay in the same apply.

What this gives every namespace in the cluster, with no further setup:

- A single `ClusterSecretStore` named `aws-secrets-manager`, backed by the `external-secrets` service account's Pod Identity role (read-only, scoped to the role secrets this stack generates — see `terraform/main.tf`'s `external_secrets` policy document).
- Reloader watching Secrets/ConfigMaps cluster-wide (`reloader.watchGlobally=true`), also in the `external-secrets` namespace, not its own. A Deployment opts into a rolling restart on Secret change with one annotation:

```yaml
metadata:
  annotations:
    reloader.stakater.com/auto: "true"
```

See `k8s/demo-app/` for a worked example: an `ExternalSecret` pointed at the `ClusterSecretStore`, and a `Deployment` with that annotation. The one exception is `migrate-job.yaml` - a one-shot Job gets nothing from ESO/Reloader, so it fetches its credential directly via its own Pod Identity role instead (see `docs/architecture.md` section 6).
