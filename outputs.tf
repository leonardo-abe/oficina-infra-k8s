output "cluster_name" {
  description = "Nome do cluster (também em /oficina/eks/cluster_name no SSM)."
  value       = aws_eks_cluster.this.name
}

output "cluster_endpoint" {
  description = "Endpoint da API do Kubernetes."
  value       = aws_eks_cluster.this.endpoint
}

output "kubeconfig_command" {
  description = "Comando para configurar o kubectl."
  value       = "aws eks update-kubeconfig --name ${aws_eks_cluster.this.name} --region ${var.aws_region}"
}

output "datadog_dashboard_url" {
  description = "Dashboard do projeto no Datadog."
  value       = "https://app.${var.datadog_site}${datadog_dashboard_json.oficina.url}"
}

output "synthetic_tests" {
  description = "Synthetic tests de uptime criados (um por ambiente com API Gateway publicado)."
  value       = { for k, t in datadog_synthetics_test.health : k => t.public_id }
}
