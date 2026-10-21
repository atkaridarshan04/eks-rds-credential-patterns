output "vpc_id" {
  value = module.vpc.vpc_id
}

output "private_subnet_ids" {
  description = "Subnets for EKS worker nodes and the RDS subnet group."
  value       = module.vpc.private_subnets
}

output "public_subnet_ids" {
  value = module.vpc.public_subnets
}

output "intra_subnet_ids" {
  description = "Subnets reserved for the EKS control plane's cross-account ENIs."
  value       = module.vpc.intra_subnets
}
