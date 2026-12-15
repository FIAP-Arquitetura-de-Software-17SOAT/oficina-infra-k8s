output "aws_region" {
  description = "Regiao AWS da infraestrutura."
  value       = var.aws_region
}

output "ecr_repository_urls" {
  description = "URLs dos repositorios ECR das imagens runtime, migrator e seeder."
  value       = { for key, repo in aws_ecr_repository.this : key => repo.repository_url }
}

output "cluster_name" {
  description = "Nome do cluster EKS."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "Endpoint da API do Kubernetes."
  value       = module.eks.cluster_endpoint
}

output "configure_kubectl" {
  description = "Comando para configurar o kubectl local."
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}

output "ci_role_arns" {
  description = "ARN do role de CI de cada repositorio (variavel AWS_ROLE_ARN no GitHub Actions). Tambem publicados no SSM."
  value       = { for key, role in aws_iam_role.ci : key => role.arn }
}

output "ssm_parameter_prefix" {
  description = "Prefixo dos parametros do SSM que os outros repositorios leem."
  value       = local.ssm_prefix
}
