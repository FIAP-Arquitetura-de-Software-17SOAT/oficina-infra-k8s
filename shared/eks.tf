locals {
  cluster_name             = "${var.project_name}-eks"
  cluster_admin_policy_arn = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"

  cluster_addons = {
    vpc-cni                = { before_compute = true }
    eks-pod-identity-agent = { before_compute = true }
    kube-proxy             = {}
    coredns                = {}
    # Necessario para o HPA escalar por CPU/memoria.
    metrics-server = {}
  }

  default_node_group = {
    ami_type       = "AL2023_x86_64_STANDARD"
    instance_types = var.node_instance_types
    capacity_type  = "ON_DEMAND"
    min_size       = var.node_min_size
    max_size       = var.node_max_size
    desired_size   = var.node_desired_size
    subnet_ids     = module.vpc.private_subnets

    # Nome exibido na coluna "Name" das instancias no console do EC2.
    tags = {
      Name = "${var.project_name}-eks-worker"
    }

    metadata_options = {
      http_endpoint               = "enabled"
      http_tokens                 = "required"
      http_put_response_hop_limit = 1
    }
  }

  # Admins humanos = membros do grupo IAM + colegas listados + quem aplica,
  # cada um com access entry indexada pelo proprio ARN. A entrada
  # "cluster_creator" do modulo nao e usada: ela troca de dono conforme quem
  # roda o apply e colidiria (ResourceInUseException) com a entrada do colega
  # que aplicou antes.
  #
  # Os roles de CI com cluster_admin = true ficam de fora desta lista (tem a
  # propria entrada, abaixo). Sem isso, quando o proprio role de CI roda o
  # apply ele entraria duas vezes: como "quem aplica" e como role de CI.
  cluster_admin_arns = sort([
    for arn in distinct(concat(
      [for user in try(data.aws_iam_group.cluster_admins[0].users, []) : user.arn],
      var.cluster_admin_principal_arns,
      [data.aws_iam_session_context.current.issuer_arn],
    )) : arn if !contains(values(local.ci_role_arns), arn)
  ])

  ci_cluster_admin_keys = sort([for key, repo in var.ci_repositories : key if repo.cluster_admin])

  cluster_access_entries = merge(
    {
      for arn in local.cluster_admin_arns : arn => {
        principal_arn = arn
        policy_associations = {
          cluster_admin = {
            policy_arn   = local.cluster_admin_policy_arn
            access_scope = { type = "cluster" }
          }
        }
      }
    },
    {
      # CI/CD aplica os manifestos do repositorio da API (inclusive recursos de
      # escopo cluster, como Namespace). A chave e estatica (ci-<nome>) porque
      # o ARN do role so existe depois do apply.
      for key in local.ci_cluster_admin_keys : "ci-${key}" => {
        principal_arn = aws_iam_role.ci[key].arn
        policy_associations = {
          cluster_admin = {
            policy_arn   = local.cluster_admin_policy_arn
            access_scope = { type = "cluster" }
          }
        }
      }
    },
  )
}

# Access entries do EKS aceitam so usuarios e roles, nao grupos: os membros
# do grupo sao lidos aqui. Quem entrar no grupo ganha acesso no proximo apply.
data "aws_iam_group" "cluster_admins" {
  count = var.cluster_admin_group_name == "" ? 0 : 1

  group_name = var.cluster_admin_group_name
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.29.0"

  name               = local.cluster_name
  kubernetes_version = var.kubernetes_version

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  # Endpoint publico: kubectl local e runners hospedados do GitHub Actions.
  endpoint_public_access       = true
  endpoint_private_access      = true
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs

  authentication_mode                      = "API"
  enable_cluster_creator_admin_permissions = false
  access_entries                           = local.cluster_access_entries

  # Mesmos admins na chave KMS dos secrets do cluster; o padrao do modulo
  # tambem seguiria quem aplica.
  kms_key_administrators = concat(
    local.cluster_admin_arns,
    [for key in local.ci_cluster_admin_keys : aws_iam_role.ci[key].arn],
  )

  cloudwatch_log_group_retention_in_days = 7

  addons = local.cluster_addons

  eks_managed_node_groups = {
    workers = local.default_node_group
  }
}
