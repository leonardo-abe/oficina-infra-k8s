variable "aws_region" {
  description = "Região AWS."
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "Nome do cluster EKS. Publicado em /oficina/eks/cluster_name no SSM."
  type        = string
  default     = "oficina"
}

variable "kubernetes_version" {
  description = "Versão do Kubernetes no EKS (use uma em suporte padrão: aws eks describe-cluster-versions)."
  type        = string
  default     = "1.36"
}

variable "zonas_excluidas" {
  description = "Zonas de disponibilidade fora do cluster. us-east-1e não aceita o control plane do EKS."
  type        = list(string)
  default     = ["us-east-1e"]
}

variable "node_instance_type" {
  description = "Tipo de instância dos nós. O AWS Academy limita a classes pequenas e médias."
  type        = string
  default     = "t3.medium"
}

variable "node_desired_size" {
  description = "Quantidade inicial de nós."
  type        = number
  default     = 2
}

variable "node_min_size" {
  description = "Quantidade mínima de nós."
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Quantidade máxima de nós."
  type        = number
  default     = 4
}

variable "datadog_api_key" {
  description = "API key do Datadog (Agent e provider)."
  type        = string
  sensitive   = true
}

variable "datadog_app_key" {
  description = "Application key do Datadog (provider: dashboards, monitores e Synthetic test)."
  type        = string
  sensitive   = true
}

variable "datadog_site" {
  description = "Site da conta Datadog (datadoghq.com, us3.datadoghq.com, us5.datadoghq.com, datadoghq.eu...)."
  type        = string
  default     = "datadoghq.com"
}

variable "alerta_destino" {
  description = "Destino das notificações dos monitores, no formato do Datadog (ex.: @alertas@oficina.com.br). Vazio: alerta só no Datadog."
  type        = string
  default     = ""
}
