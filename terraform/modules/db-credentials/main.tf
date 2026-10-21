locals {
  # One entry per role: "<db_key>_migrator" and "<db_key>_app".
  role_specs = { for pair in flatten([
    for db_key, db in var.databases : [
      {
        key           = "${db_key}_migrator"
        database      = db.name
        role          = db.migrator_role
        purpose       = "migrator"
        migrator_role = db.migrator_role
      },
      {
        key           = "${db_key}_app"
        database      = db.name
        role          = db.app_role
        purpose       = "app"
        migrator_role = db.migrator_role
      },
    ]
  ]) : pair.key => pair }
}

# Never written to state - flows into secret_string_wo below, which Terraform accepts but never persists.
ephemeral "random_password" "this" {
  for_each = local.role_specs

  length           = 32
  special          = true
  override_special = "!#%&*-_=+"
}

resource "aws_secretsmanager_secret" "this" {
  for_each = local.role_specs

  name = "${var.project}/${each.value.database}/${each.value.role}"
  tags = var.tags
}

resource "aws_secretsmanager_secret_version" "this" {
  for_each = local.role_specs

  secret_id = aws_secretsmanager_secret.this[each.key].id

  secret_string_wo = jsonencode({
    username = each.value.role
    password = ephemeral.random_password.this[each.key].result
    host     = var.rds_endpoint
    port     = var.rds_port
    dbname   = each.value.database
  })
  secret_string_wo_version = lookup(var.password_versions, each.key, 1)
}

# Scoped to the master secret plus the role secrets this module manages, nothing else.
data "aws_iam_policy_document" "bootstrap" {
  statement {
    sid       = "ReadMasterSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.rds_master_secret_arn]
  }

  statement {
    sid       = "ReadRoleSecrets"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [for s in aws_secretsmanager_secret.this : s.arn]
  }
}

module "bootstrap_pod_identity" {
  source = "../pod-identity-role"

  name            = "${var.project}-db-bootstrap"
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = "db-bootstrap"
  policy_json     = data.aws_iam_policy_document.bootstrap.json
  tags            = var.tags
}

resource "kubernetes_namespace_v1" "this" {
  metadata {
    name = var.namespace
  }
}

resource "kubernetes_service_account_v1" "bootstrap" {
  metadata {
    name      = "db-bootstrap"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
}

resource "kubernetes_config_map_v1" "scripts" {
  metadata {
    name      = "db-bootstrap-scripts"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }

  data = {
    "bootstrap.py" = file("${path.module}/scripts/bootstrap.py")
  }
}

# Keyed off role topology, password_versions, and bootstrap.py's own hash - editing the script also forces a new Job.
locals {
  bootstrap_trigger = sha1(jsonencode({
    roles    = local.role_specs
    versions = var.password_versions
    script   = filesha256("${path.module}/scripts/bootstrap.py")
  }))
}

resource "kubernetes_job_v1" "bootstrap" {
  metadata {
    name      = "db-bootstrap-${substr(local.bootstrap_trigger, 0, 10)}"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }

  spec {
    backoff_limit = 2

    template {
      metadata {
        labels = { app = "db-bootstrap" }
      }

      spec {
        service_account_name = kubernetes_service_account_v1.bootstrap.metadata[0].name
        restart_policy       = "Never"

        container {
          name    = "bootstrap"
          image   = var.bootstrap_image
          command = ["python3", "/scripts/bootstrap.py"]

          env {
            name  = "PGHOST"
            value = var.rds_endpoint
          }
          env {
            name  = "PGPORT"
            value = tostring(var.rds_port)
          }
          env {
            name  = "MASTER_SECRET_ARN"
            value = var.rds_master_secret_arn
          }
          env {
            name = "ROLE_SPECS_JSON"
            value = jsonencode({
              for key, spec in local.role_specs : key => {
                database      = spec.database
                role          = spec.role
                purpose       = spec.purpose
                migrator_role = spec.migrator_role
                secret_arn    = aws_secretsmanager_secret.this[key].arn
              }
            })
          }

          volume_mount {
            name       = "scripts"
            mount_path = "/scripts"
          }
        }

        volume {
          name = "scripts"
          config_map {
            name         = kubernetes_config_map_v1.scripts.metadata[0].name
            default_mode = "0755"
          }
        }
      }
    }
  }

  wait_for_completion = true

  timeouts {
    create = "5m"
    update = "5m"
  }

  depends_on = [
    module.bootstrap_pod_identity,
    aws_secretsmanager_secret_version.this,
  ]
}
