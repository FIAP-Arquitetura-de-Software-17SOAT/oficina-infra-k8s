run "cluster_configuration" {
  command = plan

  assert {
    condition     = module.eks.cluster_name == "oficina-fiap-eks"
    error_message = "Cluster deve se chamar oficina-fiap-eks."
  }

  assert {
    condition     = var.kubernetes_version == "1.37"
    error_message = "Versao padrao do Kubernetes deve ser 1.37."
  }

  assert {
    condition     = toset(keys(local.cluster_addons)) == toset(["vpc-cni", "eks-pod-identity-agent", "kube-proxy", "coredns", "metrics-server"])
    error_message = "Add-ons devem ser vpc-cni, eks-pod-identity-agent, kube-proxy, coredns e metrics-server."
  }

  assert {
    condition     = local.cluster_addons["vpc-cni"].before_compute && local.cluster_addons["eks-pod-identity-agent"].before_compute
    error_message = "vpc-cni e eks-pod-identity-agent devem ser instalados antes dos nos."
  }

  assert {
    condition = (
      local.default_node_group.instance_types == tolist(["t3.small"]) &&
      local.default_node_group.capacity_type == "ON_DEMAND" &&
      local.default_node_group.min_size == 2 &&
      local.default_node_group.desired_size == 2 &&
      local.default_node_group.max_size == 2
    )
    error_message = "Node group padrao deve ser t3.small ON_DEMAND, min 2, desired 2, max 2 (plano Free da AWS: so tipos free-tier e quota de 5 vCPU)."
  }

  assert {
    condition     = local.default_node_group.metadata_options.http_tokens == "required"
    error_message = "Nos devem exigir IMDSv2."
  }

  assert {
    condition     = output.configure_kubectl == "aws eks update-kubeconfig --region us-east-2 --name oficina-fiap-eks"
    error_message = "configure_kubectl deve trazer o comando update-kubeconfig do cluster."
  }
}

run "extra_cluster_admins_get_access_entries" {
  command = plan

  variables {
    cluster_admin_principal_arns = ["arn:aws:iam::111122223333:user/colega"]
  }

  assert {
    condition     = local.cluster_access_entries["arn:aws:iam::111122223333:user/colega"].policy_associations.cluster_admin.policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
    error_message = "Colegas listados devem receber AmazonEKSClusterAdminPolicy."
  }

  assert {
    condition     = local.cluster_access_entries["arn:aws:iam::111122223333:user/colega"].policy_associations.cluster_admin.access_scope.type == "cluster"
    error_message = "Acesso de colegas deve ter escopo de cluster."
  }
}

run "caller" {
  command = plan

  module {
    source = "./tests/helpers/caller"
  }
}

run "applier_is_always_cluster_admin" {
  command = plan

  variables {
    cluster_admin_group_name = ""
  }

  assert {
    condition     = local.cluster_access_entries[run.caller.issuer_arn].policy_associations.cluster_admin.policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
    error_message = "Quem aplica deve ser admin do cluster por uma access entry indexada pelo proprio ARN."
  }

  assert {
    condition     = !contains(keys(local.cluster_access_entries), "cluster_creator")
    error_message = "Nao usar a entrada cluster_creator do modulo: ela troca de dono conforme quem aplica."
  }

  assert {
    condition     = local.cluster_admin_arns == tolist([run.caller.issuer_arn])
    error_message = "Sem colegas listados, o unico admin (cluster e KMS) e quem aplica."
  }
}

run "admin_entries_do_not_depend_on_who_applies" {
  command = plan

  variables {
    cluster_admin_principal_arns = [run.caller.issuer_arn, "arn:aws:iam::111122223333:user/colega"]
    cluster_admin_group_name     = ""
  }

  # Mesmas chaves para qualquer colega listado que rode o apply: nenhuma
  # access entry troca de dono e nenhuma e criada em duplicidade.
  assert {
    condition     = toset(local.cluster_admin_arns) == toset([run.caller.issuer_arn, "arn:aws:iam::111122223333:user/colega"]) && length(local.cluster_admin_arns) == 2
    error_message = "Admins devem ser a uniao, sem repeticao, da lista configurada com quem aplica."
  }

  assert {
    condition     = contains(keys(local.cluster_access_entries), run.caller.issuer_arn) && contains(keys(local.cluster_access_entries), "arn:aws:iam::111122223333:user/colega")
    error_message = "Cada admin deve ter access entry indexada pelo proprio ARN."
  }
}

run "group_members_become_cluster_admins" {
  command = plan

  variables {
    cluster_admin_group_name = "FIAP-POS"
  }

  # O EKS nao aceita grupo IAM em access entry: cada membro do grupo vira uma
  # entrada propria, junto com os ARNs listados e quem aplica.
  override_data {
    target          = data.aws_iam_group.cluster_admins
    override_during = plan
    values = {
      users = [
        { arn = "arn:aws:iam::111122223333:user/ana", path = "/", user_id = "AIDAANA", user_name = "ana" },
        { arn = "arn:aws:iam::111122223333:user/bia", path = "/", user_id = "AIDABIA", user_name = "bia" },
      ]
    }
  }

  assert {
    condition = alltrue([
      for arn in ["arn:aws:iam::111122223333:user/ana", "arn:aws:iam::111122223333:user/bia", run.caller.issuer_arn] :
      contains(local.cluster_admin_arns, arn)
    ])
    error_message = "Membros do grupo e quem aplica devem ser admins do cluster."
  }

  assert {
    condition     = local.cluster_access_entries["arn:aws:iam::111122223333:user/ana"].policy_associations.cluster_admin.access_scope.type == "cluster"
    error_message = "Cada membro do grupo deve ter access entry de admin com escopo de cluster."
  }
}

run "group_lookup_is_disabled_by_default" {
  command = plan

  assert {
    condition     = length(data.aws_iam_group.cluster_admins) == 0
    error_message = "Cada conta AWS do grupo e individual e nao tem o grupo FIAP-POS: a consulta fica desligada por padrao."
  }
}

run "group_lookup_can_be_enabled" {
  command = plan

  variables {
    cluster_admin_group_name = "FIAP-POS"
  }

  override_data {
    target          = data.aws_iam_group.cluster_admins
    override_during = plan
    values = {
      users = []
    }
  }

  assert {
    condition     = one(data.aws_iam_group.cluster_admins).group_name == "FIAP-POS"
    error_message = "Com cluster_admin_group_name preenchido, o grupo deve ser consultado."
  }
}

run "group_lookup_can_be_disabled" {
  command = plan

  variables {
    cluster_admin_group_name = ""
  }

  assert {
    condition     = length(data.aws_iam_group.cluster_admins) == 0
    error_message = "Com cluster_admin_group_name vazio, o grupo nao deve ser consultado."
  }
}

run "rejects_desired_size_above_max" {
  command = plan

  variables {
    node_desired_size = 5
    node_max_size     = 4
  }

  expect_failures = [var.node_desired_size]
}

run "rejects_min_size_above_desired" {
  command = plan

  variables {
    node_min_size     = 3
    node_desired_size = 2
  }

  expect_failures = [var.node_desired_size]
}

run "ci_roles_with_cluster_admin_get_access_entries" {
  command = plan

  # So api e infra-k8s tem cluster_admin = true nos valores padrao.
  assert {
    condition     = toset(local.ci_cluster_admin_keys) == toset(["api", "infra-k8s"])
    error_message = "Somente os roles api e infra-k8s devem ser admins do cluster."
  }

  assert {
    condition = (
      local.cluster_access_entries["ci-api"].policy_associations.cluster_admin.policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy" &&
      local.cluster_access_entries["ci-infra-k8s"].policy_associations.cluster_admin.policy_arn == "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
    )
    error_message = "Roles de CI com cluster_admin devem ter AmazonEKSClusterAdminPolicy."
  }

  assert {
    condition     = !contains(keys(local.cluster_access_entries), "ci-infra-db") && !contains(keys(local.cluster_access_entries), "ci-auth-lambda")
    error_message = "Roles de CI sem cluster_admin nao devem ter access entry."
  }
}

run "ci_role_is_not_duplicated_when_it_applies" {
  command = plan

  # Quando o proprio role de CI roda o apply, ele e "quem aplica". Ele ja tem a
  # entrada ci-<nome>; nao pode entrar de novo na lista de admins humanos.
  variables {
    cluster_admin_principal_arns = ["arn:aws:iam::111122223333:role/oficina-fiap-ci-infra-k8s"]
  }

  override_data {
    target          = data.aws_caller_identity.current
    override_during = plan
    values = {
      account_id = "111122223333"
      arn        = "arn:aws:sts::111122223333:assumed-role/oficina-fiap-ci-infra-k8s/GitHubActions"
      user_id    = "AROAEXAMPLE:GitHubActions"
    }
  }

  override_data {
    target          = data.aws_iam_session_context.current
    override_during = plan
    values = {
      issuer_arn = "arn:aws:iam::111122223333:role/oficina-fiap-ci-infra-k8s"
    }
  }

  assert {
    condition     = !contains(local.cluster_admin_arns, "arn:aws:iam::111122223333:role/oficina-fiap-ci-infra-k8s")
    error_message = "O role de CI que aplica nao pode estar tambem na lista de admins humanos."
  }

  assert {
    condition     = contains(keys(local.cluster_access_entries), "ci-infra-k8s")
    error_message = "O role de CI infra-k8s deve manter a propria access entry."
  }
}
