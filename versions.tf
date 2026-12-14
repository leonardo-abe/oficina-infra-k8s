terraform {
  required_version = ">= 1.10.0"

  # State remoto no S3 com lock nativo. Bucket e key são passados no "terraform init"
  # (ver scripts/bootstrap-state.sh e o workflow), porque o nome do bucket depende da
  # conta do AWS Academy, que muda entre sessões.
  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17"
    }
    datadog = {
      source  = "DataDog/datadog"
      version = "~> 3.50"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Projeto       = "oficina"
      Repositorio   = "oficina-infra-k8s"
      GerenciadoPor = "terraform"
    }
  }
}

# O provider Helm só se conecta ao cluster na hora do apply, com o endpoint e o token
# do cluster criado neste mesmo state: uma única execução cria o cluster e instala o
# Datadog Agent.
provider "helm" {
  kubernetes {
    host                   = aws_eks_cluster.this.endpoint
    cluster_ca_certificate = base64decode(aws_eks_cluster.this.certificate_authority[0].data)

    exec {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", aws_eks_cluster.this.name, "--region", var.aws_region]
    }
  }
}

provider "datadog" {
  api_key = var.datadog_api_key
  app_key = var.datadog_app_key
  api_url = "https://api.${var.datadog_site}/"
}
