# Contrato com os outros repositorios (banco, Lambda, aplicacao): eles leem estes
# parametros com data "aws_ssm_parameter" em vez de olhar o state deste
# repositorio. So entra aqui o que nao e segredo.
#
# Os caminhos sao estaveis: renomear um parametro quebra quem le.
locals {
  ssm_prefix = "/oficina/k8s"

  ssm_parameters = merge(
    {
      aws_region                 = { type = "String", value = var.aws_region }
      account_id                 = { type = "String", value = local.account_id }
      state_bucket               = { type = "String", value = "${var.project_name}-tfstate-${local.account_id}" }
      vpc_id                     = { type = "String", value = module.vpc.vpc_id }
      vpc_cidr                   = { type = "String", value = module.vpc.vpc_cidr_block }
      public_subnet_ids          = { type = "StringList", value = join(",", module.vpc.public_subnets) }
      private_subnet_ids         = { type = "StringList", value = join(",", module.vpc.private_subnets) }
      database_subnet_group_name = { type = "String", value = module.vpc.database_subnet_group_name }
      cluster_name               = { type = "String", value = module.eks.cluster_name }
      cluster_security_group_id  = { type = "String", value = module.eks.cluster_security_group_id }
      node_security_group_id     = { type = "String", value = module.eks.node_security_group_id }
      oidc_provider_arn          = { type = "String", value = local.github_oidc_provider_arn }
    },
    {
      for key, repo in aws_ecr_repository.this : "ecr_${key}_url" => { type = "String", value = repo.repository_url }
    },
    {
      for key in keys(var.ci_repositories) : "ci_role_${replace(key, "-", "_")}" => { type = "String", value = aws_iam_role.ci[key].arn }
    },
  )
}

resource "aws_ssm_parameter" "shared" {
  for_each = local.ssm_parameters

  name  = "${local.ssm_prefix}/${each.key}"
  type  = each.value.type
  value = each.value.value
}
