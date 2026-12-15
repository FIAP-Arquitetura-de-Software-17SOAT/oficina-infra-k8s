# oficina-infra-k8s

Infraestrutura Kubernetes da Oficina FIAP (Tech Challenge, Fase 3), provisionada com Terraform na AWS (`us-east-2`): rede, cluster EKS com escalabilidade, registro de imagens (ECR), bucket do state do Terraform, o acesso do GitHub Actions (OIDC) de **todos** os repositórios do projeto e os parâmetros que os outros repositórios leem.

Este é um dos quatro repositórios do projeto:

| Repositório | Papel |
| --- | --- |
| **oficina-infra-k8s** (este) | Rede, EKS, ECR, state, roles de CI, parâmetros SSM |
| [oficina-fiap-api](https://github.com/FIAP-Arquitetura-de-Software-17SOAT/oficina-fiap-api) | API NestJS, Dockerfile, migrations e manifestos Kubernetes (`/k8s`) |
| `oficina-infra-db` | RDS PostgreSQL e segredos do banco |
| `oficina-auth-lambda` | Lambda de autenticação por CPF, Authorizer e API Gateway |

O Swagger e a collection do Postman das APIs estão no repositório da API.

## Tecnologias

Terraform ≥ 1.11.1 (provider AWS 6.x), módulos `terraform-aws-modules/vpc`, `eks`, GitHub Actions com OIDC, AWS (VPC, EKS, ECR, IAM, SSM, S3).

## Arquitetura

```mermaid
flowchart TB
  subgraph AWS["Conta AWS - us-east-2"]
    subgraph VPC["VPC 10.0.0.0/16 (2 AZs)"]
      PUB["Subnets públicas<br/>NAT Gateway"]
      PRIV["Subnets privadas<br/>Nós EKS (t3.small x2)"]
      DBS["Subnets de banco<br/>(usadas pelo repositório do banco)"]
    end
    ECR["ECR: oficina-api, oficina-migrator, oficina-seeder"]
    SSM["SSM Parameter Store<br/>/oficina/k8s/*"]
    S3["S3: state do Terraform"]
    OIDC["IAM OIDC (GitHub) + um role de CI por repositório"]
  end
  GH["GitHub Actions"] -->|OIDC| OIDC
  OIDC --> ECR
  OIDC --> PRIV
  SSM -. lido por .-> OTHERS["oficina-infra-db, oficina-auth-lambda, oficina-fiap-api"]
```

## O que é criado

| Pasta | Recursos |
| --- | --- |
| `bootstrap/` | Bucket S3 `oficina-fiap-tfstate-<account_id>` com versionamento, criptografia, bloqueio de acesso público, política que nega acesso sem TLS e `prevent_destroy`. O state do bootstrap fica **local** (gitignored): guarde-o |
| `shared/network.tf` | VPC, 2 subnets públicas, 2 privadas, 2 de banco (com subnet group), Internet Gateway e 1 NAT Gateway |
| `shared/eks.tf` | Cluster EKS 1.37, node group `t3.small` (2 nós), add-ons `vpc-cni`, `kube-proxy`, `coredns`, `eks-pod-identity-agent` e `metrics-server` (necessário para o HPA), access entries de admin |
| `shared/ecr.tf` | Repositórios `oficina-api`, `oficina-migrator`, `oficina-seeder`, com scan no push e retenção das 10 últimas imagens |
| `shared/github-oidc.tf` | Provedor OIDC do GitHub e **um role de CI por repositório** (`oficina-fiap-ci-<chave>`), definidos na variável `ci_repositories` |
| `shared/ssm.tf` | Parâmetros em `/oficina/k8s/*` com os IDs que os outros repositórios consomem |

### Roles de CI

| Chave | Repositório | Tipo | O que pode |
| --- | --- | --- | --- |
| `api` | `oficina-fiap-api` | deploy | Publicar imagens no ECR, descrever o cluster, ler `/oficina/*` do SSM e segredos `oficina/*`; admin no cluster |
| `infra-k8s` | este repositório | terraform | Aplicar esta infraestrutura (AdministratorAccess); admin no cluster |
| `infra-db` | `oficina-infra-db` | terraform | Aplicar o banco (AdministratorAccess) |
| `auth-lambda` | `oficina-auth-lambda` | terraform | Aplicar Lambda e API Gateway (AdministratorAccess) |

O trust de cada role aceita **só** workflows das branches `main` e `develop` do repositório correspondente. Permissão ampla com confiança estreita é uma decisão consciente para conta acadêmica (ver ADR de roles de CI).

### Parâmetros SSM publicados

`/oficina/k8s/` + `aws_region`, `account_id`, `state_bucket`, `vpc_id`, `vpc_cidr`, `public_subnet_ids`, `private_subnet_ids`, `database_subnet_group_name`, `cluster_name`, `cluster_security_group_id`, `node_security_group_id`, `oidc_provider_arn`, `ecr_api_url`, `ecr_migrator_url`, `ecr_seeder_url`, `ci_role_api`, `ci_role_infra_k8s`, `ci_role_infra_db`, `ci_role_auth_lambda`.

Listas (`*_subnet_ids`) são `StringList`. Quem consome:

```hcl
data "aws_ssm_parameter" "vpc_id" {
  name = "/oficina/k8s/vpc_id"
}
```

## Custo

Cerca de **USD 0,19 por hora** ligado (control plane do EKS USD 0,10, 2 nós `t3.small` cerca de USD 0,04, NAT Gateway cerca de USD 0,045, mais tráfego, EBS e KMS), sem contar o RDS, que é do repositório do banco. Destrua quando não estiver usando.

A conta no plano Free da AWS só lança instâncias elegíveis ao free tier e tem cota de 5 vCPU On-Demand, o que comporta 2 nós de 2 vCPU. Por isso há **um cluster** com os ambientes separados por namespace.

## Pré-requisitos

- Terraform ≥ 1.11.1, AWS CLI v2, `kubectl`, `gh` (para criar roles de outros repositórios).
- Credenciais AWS de um usuário com permissão administrativa: `aws sts get-caller-identity` precisa responder.
- **Região:** o padrão é `us-east-2` (Ohio). A conta usada no desenvolvimento pertence a uma AWS Organization cuja política de controle (SCP) **nega** EC2, EKS, RDS, Lambda, API Gateway, SSM, Secrets Manager, ECR e KMS fora do `us-east-2`; no `us-east-1` todos eles respondem "explicit deny in a service control policy". Antes de escolher a região da sua conta, teste: `aws ec2 describe-vpcs --region <região>`. Se a sua conta liberar outra região, ajuste `aws_region` e `availability_zones` (`shared/terraform.tfvars`), a região de `shared/backend.hcl` e a variável `AWS_REGION` do GitHub Actions.

## Como aplicar (primeira vez, do computador)

Os roles de CI ainda não existem, então o primeiro `apply` é manual. Todos os comandos a partir da raiz do repositório.

1. Criar o bucket do state (uma vez por conta):

   ```bash
   terraform -chdir=bootstrap init
   terraform -chdir=bootstrap apply
   terraform -chdir=bootstrap output -raw backend_config > shared/backend.hcl
   ```

2. Configurar as variáveis (inclua o seu usuário em `cluster_admin_principal_arns`, ou você não terá `kubectl`):

   ```bash
   cp shared/terraform.tfvars.example shared/terraform.tfvars
   ```

3. Inicializar com o backend remoto e aplicar (15 a 20 minutos):

   ```bash
   terraform -chdir=shared init -backend-config=backend.hcl
   terraform -chdir=shared plan -out=tfplan
   terraform -chdir=shared apply tfplan
   ```

4. Configurar o `kubectl` e conferir:

   ```bash
   $(terraform -chdir=shared output -raw configure_kubectl)
   kubectl get nodes
   kubectl top nodes
   ```

   `kubectl top nodes` responde cerca de 1 minuto depois do apply (quando o `metrics-server` está pronto).

5. Configurar o GitHub Actions deste repositório (Settings → Secrets and variables → Actions → Variables):

   | Variável | Valor |
   | --- | --- |
   | `AWS_ROLE_ARN` | `terraform -chdir=shared output -json ci_role_arns` → chave `infra-k8s` |
   | `AWS_REGION` | `us-east-2` |
   | `CLUSTER_ADMIN_PRINCIPAL_ARNS` | O mesmo valor de `cluster_admin_principal_arns`, como lista JSON, por exemplo `["arn:aws:iam::123456789012:user/voce"]` |

## CI/CD

Workflow `.github/workflows/terraform.yml`:

| Evento | O que roda |
| --- | --- |
| Pull request | `terraform fmt -check`, `validate` do `bootstrap` e do `shared` (sem acesso à AWS) |
| Push em `develop` | Validação, `terraform test` e `plan` |
| Push em `main` | Validação, `terraform test`, `plan` e **`apply`** |

`main` e `develop` são protegidas: não há commit direto, só Pull Request. Fluxo: `feature/*` → PR para `develop` → PR de `develop` para `main`.

A infraestrutura é compartilhada pelos dois ambientes (um cluster, namespaces `oficina-hml` e `oficina-prod`), então `develop` só planeja e `main` aplica.

## Roles de CI dos outros repositórios

Quando alguém criar o repositório dele, mande o prefixo OIDC (`gh api repos/<owner>/<repo>/actions/oidc/customization/sub`) para quem mantém este repositório. Ele preenche `immutable_prefix` na entrada correspondente de `ci_repositories` (`shared/variables.tf`), abre um PR e o `apply` cria o role. O ARN aparece em `ci_role_arns` e em `/oficina/k8s/ci_role_<chave>`.

## Testes

`terraform -chdir=shared test` roda os testes de plano (rede, EKS, ECR, OIDC) e `terraform -chdir=bootstrap test` o do bucket. Precisam de credenciais AWS.

## Destruir

Destrua na ordem inversa da criação, depois que os outros repositórios (banco, Lambda, API) já tiverem destruído o que depende da rede:

```bash
terraform -chdir=shared destroy
```

O bucket do state tem `prevent_destroy`; para removê-lo, esvazie-o e tire a proteção antes.
