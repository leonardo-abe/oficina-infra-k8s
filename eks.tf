data "aws_caller_identity" "current" {}

locals {
  # O AWS Academy não permite criar IAM roles: cluster e nós usam a LabRole, que já tem
  # as policies do EKS anexadas.
  lab_role_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/LabRole"
}

# VPC default da conta: a mesma usada pelo RDS (oficina-infra-db) e pelas Functions
# (oficina-lambda-auth). Cada repositório a encontra sozinho, sem depender de outro state.
data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "cluster" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

data "aws_subnet" "cluster" {
  for_each = toset(data.aws_subnets.cluster.ids)
  id       = each.value
}

locals {
  subnet_ids = [
    for s in data.aws_subnet.cluster : s.id if !contains(var.zonas_excluidas, s.availability_zone)
  ]
}

# O Service da API é um NLB interno criado pelo Kubernetes; a tag indica em quais
# subnets ele pode ser criado.
resource "aws_ec2_tag" "internal_elb" {
  for_each    = toset(local.subnet_ids)
  resource_id = each.value
  key         = "kubernetes.io/role/internal-elb"
  value       = "1"
}

resource "aws_eks_cluster" "this" {
  #checkov:skip=CKV_AWS_39:endpoint público necessário para o runner do GitHub Actions (IPs variáveis); acesso exige credencial IAM
  #checkov:skip=CKV_AWS_38:mesmo motivo do CKV_AWS_39
  #checkov:skip=CKV_AWS_339:a lista de versões do Checkov está desatualizada; 1.36 está em suporte padrão no EKS (aws eks describe-cluster-versions)
  #checkov:skip=CKV_AWS_58:criptografia de Secrets com KMS própria fora do escopo do lab; Secrets ficam no etcd criptografado pela AWS
  name     = var.cluster_name
  role_arn = local.lab_role_arn
  version  = var.kubernetes_version

  vpc_config {
    subnet_ids              = local.subnet_ids
    endpoint_public_access  = true
    endpoint_private_access = true
  }

  # Quem cria o cluster (a sessão do AWS Academy, a mesma usada pelo CI) vira admin.
  access_config {
    authentication_mode                         = "API_AND_CONFIG_MAP"
    bootstrap_cluster_creator_admin_permissions = true
  }

  enabled_cluster_log_types = ["api", "audit", "authenticator", "controllerManager", "scheduler"]
}

resource "aws_launch_template" "nodes" {
  #checkov:skip=CKV_AWS_88:subnets default sem NAT; o IP público é só de saída, o security group do EKS não expõe portas dos nós
  #checkov:skip=CKV_AWS_341:hop limit 2 permite que os pods usem a LabRole do nó (SNS), já que o lab não permite IRSA com roles próprias
  name_prefix = "${var.cluster_name}-nodes-"

  # As subnets default não têm NAT: o IP público é o caminho de SAÍDA dos nós (imagens
  # do GHCR, Datadog). Nenhuma porta dos nós é aberta para a internet: o security group
  # do EKS só aceita tráfego do control plane e entre os nós, e a API fica atrás de um
  # NLB interno.
  network_interfaces {
    associate_public_ip_address = true # NOSONAR: necessário sem NAT; entrada bloqueada pelo security group
  }

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.cluster_name}-node"
    }
  }
}

resource "aws_eks_node_group" "this" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.cluster_name}-nodes"
  node_role_arn   = local.lab_role_arn
  subnet_ids      = local.subnet_ids
  instance_types  = [var.node_instance_type]

  launch_template {
    id      = aws_launch_template.nodes.id
    version = aws_launch_template.nodes.latest_version
  }

  scaling_config {
    desired_size = var.node_desired_size
    min_size     = var.node_min_size
    max_size     = var.node_max_size
  }

  update_config {
    max_unavailable = 1
  }
}

# Métricas de CPU e memória para o HPA (kubectl top / HorizontalPodAutoscaler).
resource "aws_eks_addon" "metrics_server" {
  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = "metrics-server"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.this]
}

# Contrato com o oficina-app: o deploy descobre o cluster por aqui.
resource "aws_ssm_parameter" "cluster_name" {
  #checkov:skip=CKV2_AWS_34:nome do cluster não é segredo
  name        = "/oficina/eks/cluster_name"
  description = "Nome do cluster EKS do projeto oficina"
  type        = "String"
  value       = aws_eks_cluster.this.name
}
