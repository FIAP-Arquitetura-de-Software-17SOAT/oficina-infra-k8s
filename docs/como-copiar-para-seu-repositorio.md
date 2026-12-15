# Como usar este repositório como modelo (banco, Lambda, API)

Este repositório é o modelo de infraestrutura do projeto. Quem for criar `oficina-infra-db` ou `oficina-auth-lambda` copia o que está abaixo. Cada pessoa trabalha na própria conta AWS até o dia da integração; por isso **nada pode depender do ID de uma conta específica**.

## Regras para o seu repositório funcionar em qualquer conta

1. **Nunca escreva o ID da conta no código.** Use `data "aws_caller_identity" "current" {}` quando precisar dele.
2. **Leia a rede e o cluster do SSM**, não do state deste repositório:

   ```hcl
   data "aws_ssm_parameter" "vpc_id" {
     name = "/oficina/k8s/vpc_id"
   }

   data "aws_ssm_parameter" "private_subnet_ids" {
     name = "/oficina/k8s/private_subnet_ids"
   }

   locals {
     vpc_id             = data.aws_ssm_parameter.vpc_id.value
     private_subnet_ids = split(",", data.aws_ssm_parameter.private_subnet_ids.value)
   }
   ```

   Os parâmetros disponíveis estão no README.
3. **State no bucket da conta**, com uma chave por repositório e ambiente. O nome do bucket é `oficina-fiap-tfstate-<account_id>` e já existe (criado pelo `bootstrap/` deste repositório):

   ```hcl
   terraform {
     backend "s3" {
       key          = "infra-db/hml.tfstate" # ou infra-db/prod.tfstate, auth-lambda/hml.tfstate...
       encrypt      = true
       use_lockfile = true
     }
   }
   ```

   No `init`, passe `-backend-config="bucket=oficina-fiap-tfstate-<account_id>" -backend-config="region=us-east-2"`.
4. **Publique o que os outros precisam no SSM**, em `/oficina/<seu-repositório>/<nome>`, e segredos no Secrets Manager em `oficina/<ambiente>/<nome>`. Segredo nunca vai para SSM `String`.
5. **Nomes com o prefixo `oficina-`** e as tags padrão do provider (`Project`, `ManagedBy`, `Env`).

## Passo a passo para criar o seu repositório

1. Crie o repositório **público** na organização, a branch `develop` e convide `soat-architecture` como leitor.
2. Proteja `main` e `develop` (PR obrigatório). Se você é a única pessoa com acesso, use **0 aprovações** no começo; senão o seu próprio PR nunca poderá ser mergeado. Suba para 1 quando as outras pessoas forem colaboradoras.
3. Descubra o prefixo OIDC do seu repositório e mande para quem mantém o `oficina-infra-k8s`:

   ```bash
   gh api repos/FIAP-Arquitetura-de-Software-17SOAT/<seu-repo>/actions/oidc/customization/sub
   ```

   O role de CI `oficina-fiap-ci-<chave>` é criado aqui (ver `ci_repositories`). Quando o ARN voltar, guarde como variável `AWS_ROLE_ARN` do GitHub Actions.
4. Copie `.github/workflows/terraform.yml` deste repositório e ajuste as pastas (`shared/` → a sua pasta Terraform) e o `-chdir`.
5. Copie `.gitignore` (já ignora `*.tfstate`, `tfplan`, `terraform.tfvars` e `backend.hcl`) e `.terraform.lock.hcl` do módulo que você usar.

## Dia da integração

Quando o grupo escolher a conta que será usada para a gravação, quem mantém este repositório aplica o `shared` lá. Cada pessoa só troca a variável `AWS_ROLE_ARN` do GitHub Actions pelo ARN do role dessa conta e dispara o pipeline; como nada está preso a um ID de conta, o mesmo código sobe lá.
