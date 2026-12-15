# Configuracao parcial: bucket e region vem de backend.hcl
# (terraform init -backend-config=backend.hcl), porque o bloco backend
# nao aceita variaveis. O bucket e criado por bootstrap/.
terraform {
  backend "s3" {
    key          = "infra-k8s/shared.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
