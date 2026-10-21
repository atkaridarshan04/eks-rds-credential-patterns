module "vpc" {
  source = "./modules/vpc"

  name         = local.name
  cluster_name = local.name
  tags         = local.tags
}

module "eks" {
  source = "./modules/eks"

  cluster_name             = local.name
  vpc_id                   = module.vpc.vpc_id
  subnet_ids               = module.vpc.private_subnet_ids
  control_plane_subnet_ids = module.vpc.intra_subnet_ids
  tags                     = local.tags
}

module "rds" {
  source = "./modules/rds"

  identifier                 = "${local.name}-pg"
  vpc_id                     = module.vpc.vpc_id
  subnet_ids                 = module.vpc.private_subnet_ids
  allowed_security_group_ids = [module.eks.node_security_group_id]
  tags                       = local.tags
}

module "db_credentials" {
  source = "./modules/db-credentials"

  project               = local.name
  cluster_name          = module.eks.cluster_name
  rds_endpoint          = module.rds.endpoint
  rds_port              = module.rds.port
  rds_master_secret_arn = module.rds.master_user_secret_arn

  databases         = var.databases
  password_versions = var.password_versions
  bootstrap_image   = var.bootstrap_image

  tags = local.tags

  depends_on = [module.eks] # cluster_name alone only waits for the control plane
}

# ESO's ClusterSecretStore reads through this role, scoped to exactly these secrets.
data "aws_iam_policy_document" "external_secrets" {
  statement {
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [for arn in module.db_credentials.role_secret_arns : arn]
  }
}

module "external_secrets_pod_identity" {
  source = "./modules/pod-identity-role"

  name            = "${local.name}-external-secrets"
  cluster_name    = module.eks.cluster_name
  namespace       = var.external_secrets_namespace
  service_account = "external-secrets"
  policy_json     = data.aws_iam_policy_document.external_secrets.json
  tags            = local.tags
}

module "platform" {
  source = "./modules/platform"

  aws_region                       = var.aws_region
  external_secrets_namespace       = var.external_secrets_namespace
  external_secrets_service_account = "external-secrets"

  depends_on = [module.eks] # helm_release waits for pods Ready, so this needs a node too
}

# k8s/demo-app/migrate-job.yaml reads its own credential directly via this role -
# a one-shot Job gets nothing from going through ESO first.
data "aws_iam_policy_document" "demo_app_migrate" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [module.db_credentials.role_secret_arns["appdb_migrator"]]
  }
}

module "demo_app_migrate_pod_identity" {
  source = "./modules/pod-identity-role"

  name            = "${local.name}-demo-app-migrate"
  cluster_name    = module.eks.cluster_name
  namespace       = "demo-app"
  service_account = "demo-app-migrate"
  policy_json     = data.aws_iam_policy_document.demo_app_migrate.json
  tags            = local.tags
}
