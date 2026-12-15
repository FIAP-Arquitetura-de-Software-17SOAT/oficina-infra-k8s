variable "project_name" {
  description = "Prefixo usado nos nomes dos recursos e na tag Project."
  type        = string
  default     = "oficina-fiap"
}

variable "aws_region" {
  description = "Regiao AWS onde a infraestrutura e criada."
  type        = string
  default     = "us-east-2"
}

variable "availability_zones" {
  description = "Duas AZs usadas pelas subnets publicas, privadas e de banco."
  type        = list(string)
  default     = ["us-east-2a", "us-east-2b"]

  validation {
    condition     = length(var.availability_zones) == 2
    error_message = "Informe exatamente 2 availability zones; o layout de subnets tem 2 subnets por camada."
  }
}

variable "kubernetes_version" {
  description = "Versao do Kubernetes do EKS."
  type        = string
  default     = "1.37"
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs que alcancam o endpoint publico da API do EKS (autenticacao IAM continua obrigatoria)."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cluster_admin_principal_arns" {
  description = "ARNs IAM (usuarios/roles) que recebem acesso de admin ao cluster. Quem executa o apply ja e admin."
  type        = list(string)
  default     = []
}

variable "cluster_admin_group_name" {
  description = "Grupo IAM cujos membros recebem admin no cluster. O EKS nao aceita grupo em access entry; o Terraform le os membros e cria uma entrada para cada um. Vazio desativa (padrao: cada conta AWS do grupo e individual e nao tem esse grupo)."
  type        = string
  default     = ""
}

variable "node_instance_types" {
  description = "Tipos de instancia do node group. Contas no plano Free da AWS so aceitam tipos free-tier eligible."
  type        = list(string)
  default     = ["t3.small"]
}

variable "node_min_size" {
  description = "Minimo de nos do node group."
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Maximo de nos do node group. A quota padrao de 5 vCPU On-Demand comporta 2 nos de 2 vCPU."
  type        = number
  default     = 2
}

variable "node_desired_size" {
  description = "Quantidade desejada de nos do node group."
  type        = number
  default     = 2

  validation {
    condition     = var.node_min_size <= var.node_desired_size && var.node_desired_size <= var.node_max_size
    error_message = "Use node_min_size <= node_desired_size <= node_max_size."
  }
}

variable "create_github_oidc_provider" {
  description = "Cria o OIDC provider do GitHub. Use false se a conta ja tiver um (so existe um por conta)."
  type        = bool
  default     = true
}

variable "ci_repositories" {
  description = <<-EOT
    Repositorios do GitHub que assumem um role de CI nesta conta (um role por
    entrada, chamado <project_name>-ci-<chave>).

    - repository:       owner/nome, sem curingas.
    - kind:             "deploy" (publica imagem no ECR e le config do deploy)
                        ou "terraform" (aplica infraestrutura; AdministratorAccess).
    - immutable_prefix: prefixo do claim "sub" quando o repositorio usa subject
                        imutavel (com IDs). Descubra com:
                        gh api repos/<owner>/<repo>/actions/oidc/customization/sub
                        Vazio mantem so o formato por nome (repo:<owner>/<repo>).
    - branches:         branches cujos workflows podem assumir o role.
    - cluster_admin:    true da AmazonEKSClusterAdminPolicy ao role no cluster.
  EOT
  type = map(object({
    repository       = string
    kind             = string
    immutable_prefix = optional(string, "")
    branches         = optional(list(string), ["main", "develop"])
    cluster_admin    = optional(bool, false)
  }))

  default = {
    api = {
      repository       = "FIAP-Arquitetura-de-Software-17SOAT/oficina-fiap-api"
      kind             = "deploy"
      immutable_prefix = "repo:FIAP-Arquitetura-de-Software-17SOAT@298907907/oficina-fiap-api@1325988245"
      cluster_admin    = true
    }
    infra-k8s = {
      repository       = "FIAP-Arquitetura-de-Software-17SOAT/oficina-infra-k8s"
      kind             = "terraform"
      immutable_prefix = "repo:FIAP-Arquitetura-de-Software-17SOAT@298907907/oficina-infra-k8s@1496821314"
      cluster_admin    = true
    }
    # Os dois repositorios abaixo ainda nao existem: quando cada dono criar o
    # seu, preencha o immutable_prefix e aplique de novo.
    infra-db = {
      repository = "FIAP-Arquitetura-de-Software-17SOAT/oficina-infra-db"
      kind       = "terraform"
    }
    auth-lambda = {
      repository = "FIAP-Arquitetura-de-Software-17SOAT/oficina-auth-lambda"
      kind       = "terraform"
    }
  }

  validation {
    condition     = alltrue([for key in keys(var.ci_repositories) : can(regex("^[a-z0-9-]+$", key))])
    error_message = "As chaves de ci_repositories usam so letras minusculas, numeros e hifen (entram no nome do role)."
  }

  validation {
    condition     = alltrue([for repo in values(var.ci_repositories) : can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", repo.repository))])
    error_message = "Use o formato owner/repositorio, sem curingas."
  }

  validation {
    condition     = alltrue([for repo in values(var.ci_repositories) : contains(["deploy", "terraform"], repo.kind)])
    error_message = "kind deve ser deploy ou terraform."
  }

  validation {
    condition     = alltrue([for repo in values(var.ci_repositories) : repo.immutable_prefix == "" || can(regex("^repo:[^*?]+$", repo.immutable_prefix))])
    error_message = "immutable_prefix deve ser o prefixo exato retornado pela API do GitHub, sem curingas."
  }

  validation {
    condition     = alltrue([for repo in values(var.ci_repositories) : length(repo.branches) > 0 && alltrue([for b in repo.branches : can(regex("^[A-Za-z0-9_./-]+$", b))])])
    error_message = "Informe ao menos uma branch, com nomes exatos e sem curingas."
  }
}
