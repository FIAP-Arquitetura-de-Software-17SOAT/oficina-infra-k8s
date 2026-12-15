resource "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 1 : 0

  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_github_oidc_provider ? 0 : 1

  url = "https://token.actions.githubusercontent.com"
}

locals {
  github_oidc_provider_arn = (
    var.create_github_oidc_provider
    ? aws_iam_openid_connect_provider.github[0].arn
    : data.aws_iam_openid_connect_provider.github[0].arn
  )

  account_id  = data.aws_caller_identity.current.account_id
  cluster_arn = "arn:aws:eks:${var.aws_region}:${local.account_id}:cluster/${local.cluster_name}"

  # O nome do role e deterministico, entao o ARN pode ser montado sem referenciar
  # o recurso. Isso deixa o eks.tf comparar "quem aplica" com os roles de CI
  # ja no plan, sem depender de valores que so existem depois do apply.
  ci_role_names = { for key in keys(var.ci_repositories) : key => "${var.project_name}-ci-${key}" }
  ci_role_arns  = { for key, name in local.ci_role_names : key => "arn:aws:iam::${local.account_id}:role/${name}" }

  # Workflows que declaram "environment:" recebem outro subject
  # (repo:<repo>:environment:<nome>) e nao conseguem assumir estes roles.
  # Aceita o subject por nome e, quando o repositorio usa subject imutavel, o
  # subject com IDs (o GitHub emite apenas um dos dois).
  ci_oidc_subjects = {
    for key, repo in var.ci_repositories : key => flatten([
      for prefix in compact(["repo:${repo.repository}", repo.immutable_prefix]) : [
        for branch in repo.branches : "${prefix}:ref:refs/heads/${branch}"
      ]
    ])
  }

  ci_trust_policies = {
    for key, subjects in local.ci_oidc_subjects : key => {
      Version = "2012-10-17"
      Statement = [
        {
          Effect    = "Allow"
          Action    = "sts:AssumeRoleWithWebIdentity"
          Principal = { Federated = local.github_oidc_provider_arn }
          Condition = {
            StringEquals = {
              "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
              "token.actions.githubusercontent.com:sub" = subjects
            }
          }
        }
      ]
    }
  }

  # Role "deploy" (repositorio da API): publica imagens, descobre o cluster e le
  # a configuracao que o deploy precisa (parametros e segredos sob oficina/).
  ci_deploy_permissions = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "EcrLogin"
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Sid    = "EcrPushPull"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
        ]
        Resource = [
          for name in values(local.ecr_repositories) :
          "arn:aws:ecr:${var.aws_region}:${local.account_id}:repository/${name}"
        ]
      },
      {
        Sid      = "EksDescribeCluster"
        Effect   = "Allow"
        Action   = "eks:DescribeCluster"
        Resource = local.cluster_arn
      },
      {
        Sid      = "ReadDeployParameters"
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
        Resource = "arn:aws:ssm:${var.aws_region}:${local.account_id}:parameter/oficina/*"
      },
      {
        Sid      = "ReadDeploySecrets"
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = "arn:aws:secretsmanager:${var.aws_region}:${local.account_id}:secret:oficina/*"
      },
    ]
  }
}

resource "aws_iam_role" "ci" {
  for_each = var.ci_repositories

  name               = local.ci_role_names[each.key]
  description        = "Assumida pelo GitHub Actions (OIDC) do repositorio ${each.value.repository} (${each.value.kind})."
  assume_role_policy = jsonencode(local.ci_trust_policies[each.key])
}

resource "aws_iam_role_policy" "ci_deploy" {
  for_each = { for key, repo in var.ci_repositories : key => repo if repo.kind == "deploy" }

  name   = "ecr-push-eks-describe-config"
  role   = aws_iam_role.ci[each.key].id
  policy = jsonencode(local.ci_deploy_permissions)
}

# Roles "terraform" aplicam infraestrutura de varios servicos (IAM, Lambda, API
# Gateway, RDS...). Em conta academica aceitamos permissao ampla com a
# confianca restrita por repositorio e branch (decisao D-08 do grupo).
resource "aws_iam_role_policy_attachment" "ci_terraform" {
  for_each = { for key, repo in var.ci_repositories : key => repo if repo.kind == "terraform" }

  role       = aws_iam_role.ci[each.key].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}
