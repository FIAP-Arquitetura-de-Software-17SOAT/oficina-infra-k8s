run "one_role_per_repository" {
  command = plan

  assert {
    condition     = toset(keys(aws_iam_role.ci)) == toset(["api", "infra-k8s", "infra-db", "auth-lambda"])
    error_message = "Deve existir um role de CI para api, infra-k8s, infra-db e auth-lambda."
  }

  assert {
    condition     = aws_iam_role.ci["api"].name == "oficina-fiap-ci-api" && aws_iam_role.ci["auth-lambda"].name == "oficina-fiap-ci-auth-lambda"
    error_message = "Roles devem se chamar <project_name>-ci-<chave>."
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 1 && one(aws_iam_openid_connect_provider.github).url == "https://token.actions.githubusercontent.com"
    error_message = "OIDC provider do GitHub deve ser criado por padrao."
  }
}

run "trust_accepts_name_and_immutable_subjects_only_for_listed_branches" {
  command = plan

  assert {
    condition = toset(local.ci_oidc_subjects["api"]) == toset([
      "repo:FIAP-Arquitetura-de-Software-17SOAT/oficina-fiap-api:ref:refs/heads/main",
      "repo:FIAP-Arquitetura-de-Software-17SOAT/oficina-fiap-api:ref:refs/heads/develop",
      "repo:FIAP-Arquitetura-de-Software-17SOAT@298907907/oficina-fiap-api@1325988245:ref:refs/heads/main",
      "repo:FIAP-Arquitetura-de-Software-17SOAT@298907907/oficina-fiap-api@1325988245:ref:refs/heads/develop",
    ])
    error_message = "O role da api deve aceitar o subject por nome e o imutavel, so em main e develop."
  }

  # Sem immutable_prefix, so o formato por nome.
  assert {
    condition = toset(local.ci_oidc_subjects["infra-db"]) == toset([
      "repo:FIAP-Arquitetura-de-Software-17SOAT/oficina-infra-db:ref:refs/heads/main",
      "repo:FIAP-Arquitetura-de-Software-17SOAT/oficina-infra-db:ref:refs/heads/develop",
    ])
    error_message = "Sem prefixo imutavel, o role deve aceitar so o subject por nome."
  }
}

run "trust_requires_audience_and_web_identity" {
  command = plan

  assert {
    condition     = local.ci_trust_policies["api"].Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:aud"] == "sts.amazonaws.com"
    error_message = "Trust deve exigir audience sts.amazonaws.com."
  }

  assert {
    condition     = local.ci_trust_policies["api"].Statement[0].Action == "sts:AssumeRoleWithWebIdentity"
    error_message = "Trust deve usar AssumeRoleWithWebIdentity."
  }
}

run "deploy_permissions_are_scoped" {
  command = plan

  assert {
    condition     = one([for s in local.ci_deploy_permissions.Statement : s.Resource if s.Sid == "EcrLogin"]) == "*"
    error_message = "ecr:GetAuthorizationToken exige Resource *."
  }

  assert {
    condition = toset(one([for s in local.ci_deploy_permissions.Statement : s.Resource if s.Sid == "EcrPushPull"])) == toset([
      for name in ["oficina-api", "oficina-migrator", "oficina-seeder"] :
      "arn:aws:ecr:us-east-2:${data.aws_caller_identity.current.account_id}:repository/${name}"
    ])
    error_message = "Push/pull deve ficar restrito aos 3 repositorios ECR."
  }

  assert {
    condition     = one([for s in local.ci_deploy_permissions.Statement : s.Resource if s.Sid == "EksDescribeCluster"]) == "arn:aws:eks:us-east-2:${data.aws_caller_identity.current.account_id}:cluster/oficina-fiap-eks"
    error_message = "eks:DescribeCluster deve ficar restrito ao cluster oficina-fiap-eks."
  }

  assert {
    condition     = endswith(one([for s in local.ci_deploy_permissions.Statement : s.Resource if s.Sid == "ReadDeployParameters"]), ":parameter/oficina/*")
    error_message = "Leitura de SSM deve ficar restrita ao prefixo /oficina/."
  }

  assert {
    condition     = endswith(one([for s in local.ci_deploy_permissions.Statement : s.Resource if s.Sid == "ReadDeploySecrets"]), ":secret:oficina/*")
    error_message = "Leitura de segredos deve ficar restrita ao prefixo oficina/."
  }
}

run "policies_follow_the_kind" {
  command = plan

  assert {
    condition     = toset(keys(aws_iam_role_policy.ci_deploy)) == toset(["api"])
    error_message = "A politica de deploy (ECR, EKS, config) e so do role api."
  }

  assert {
    condition     = toset(keys(aws_iam_role_policy_attachment.ci_terraform)) == toset(["infra-k8s", "infra-db", "auth-lambda"])
    error_message = "Os roles que aplicam Terraform sao infra-k8s, infra-db e auth-lambda."
  }
}

run "rejects_wildcard_branch" {
  command = plan

  variables {
    ci_repositories = {
      api = {
        repository = "FIAP-Arquitetura-de-Software-17SOAT/oficina-fiap-api"
        kind       = "deploy"
        branches   = ["*"]
      }
    }
  }

  expect_failures = [var.ci_repositories]
}

run "rejects_malformed_repository" {
  command = plan

  variables {
    ci_repositories = {
      api = {
        repository = "FIAP-Arquitetura-de-Software-17SOAT/*"
        kind       = "deploy"
      }
    }
  }

  expect_failures = [var.ci_repositories]
}

run "rejects_unknown_kind" {
  command = plan

  variables {
    ci_repositories = {
      api = {
        repository = "FIAP-Arquitetura-de-Software-17SOAT/oficina-fiap-api"
        kind       = "admin"
      }
    }
  }

  expect_failures = [var.ci_repositories]
}

run "reuses_existing_oidc_provider" {
  command = plan

  variables {
    create_github_oidc_provider = false
  }

  override_data {
    target          = data.aws_iam_openid_connect_provider.github
    override_during = plan
    values = {
      arn = "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"
    }
  }

  assert {
    condition     = length(aws_iam_openid_connect_provider.github) == 0
    error_message = "Com create_github_oidc_provider = false o provider nao deve ser criado."
  }

  assert {
    condition     = local.ci_trust_policies["api"].Statement[0].Principal.Federated == "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"
    error_message = "Trust deve usar o ARN do provider existente."
  }
}
