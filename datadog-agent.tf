# Datadog Agent (DaemonSet) + Cluster Agent.
#
# - APM na porta 8126 e DogStatsD na 8125/udp expostos como hostPort: os pods da API
#   enviam para o IP do próprio nó (DD_AGENT_HOST = status.hostIP no Deployment).
# - Coleta os logs de todos os containers (a API escreve JSON no stdout).
# - Métricas de Kubernetes (CPU, memória, réplicas, HPA) pelo kube-state-metrics core.
resource "helm_release" "datadog" {
  name             = "datadog"
  repository       = "https://helm.datadoghq.com"
  chart            = "datadog"
  namespace        = "datadog"
  create_namespace = true
  timeout          = 600

  values = [yamlencode({
    datadog = {
      site        = var.datadog_site
      clusterName = var.cluster_name
      tags        = ["projeto:oficina"]

      # o kubelet do EKS usa certificado autoassinado
      kubelet = { tlsVerify = false }

      logs = {
        enabled             = true
        containerCollectAll = true
      }

      apm = {
        portEnabled = true
      }

      dogstatsd = {
        useHostPort     = true
        nonLocalTraffic = true
      }

      processAgent = {
        enabled           = true
        processCollection = false
      }

      kubeStateMetricsCore = { enabled = true }
      orchestratorExplorer = { enabled = true }
    }

    clusterAgent = {
      enabled = true
    }
  })]

  set_sensitive {
    name  = "datadog.apiKey"
    value = var.datadog_api_key
  }

  depends_on = [aws_eks_node_group.this]
}
