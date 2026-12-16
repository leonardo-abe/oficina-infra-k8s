# Dashboards, monitores e Synthetic test do Datadog, versionados como código.
#
# Métricas usadas (emitidas pela API, ver oficina-app):
#   oficina.os.abertas           distribuição de valor 1 por OS aberta (contar com count:)
#   oficina.os.transicoes        contador de mudanças de status (status_anterior, status_novo)
#   oficina.os.tempo_no_status   distribuição, em segundos, do tempo que a OS ficou em cada status
#   oficina.os.falhas            falhas no processamento de OS (operacao, tipo)
#   oficina.integracao.falhas    falhas em integrações externas (integracao, operacao)
#   trace.fastapi.request.*      APM (ddtrace) da API

locals {
  servico_api = "service:oficina-api"
  rodape      = var.alerta_destino == "" ? "" : "\n\nNotificar: ${var.alerta_destino}"
  tags_dd     = ["projeto:oficina", "gerenciado_por:terraform"]
}

# ---------------------------------------------------------------------------
# Dashboard
# ---------------------------------------------------------------------------

resource "datadog_dashboard_json" "oficina" {
  dashboard = jsonencode({
    title       = "Oficina - negócio, API e Kubernetes"
    description = "Volume de OS, tempo por status, falhas de integração, latência da API e consumo do cluster. Gerenciado pelo oficina-infra-k8s (Terraform)."
    layout_type = "ordered"
    template_variables = [
      { name = "env", prefix = "env", available_values = ["homolog", "prod"], default = "prod" },
      { name = "namespace", prefix = "kube_namespace", available_values = ["oficina-homolog", "oficina-prod"], default = "oficina-prod" },
    ]
    widgets = [
      {
        definition = {
          type        = "group"
          title       = "Ordens de Serviço"
          layout_type = "ordered"
          widgets = [
            {
              definition = {
                type      = "query_value"
                title     = "OS abertas no período"
                autoscale = true
                precision = 0
                requests = [{
                  response_format = "scalar"
                  queries         = [{ data_source = "metrics", name = "q1", query = "count:oficina.os.abertas{$env}", aggregator = "sum" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "Volume diário de OS"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "bars"
                  queries         = [{ data_source = "metrics", name = "q1", query = "count:oficina.os.abertas{$env}.rollup(sum, 86400)" }]
                  formulas        = [{ formula = "q1", alias = "OS abertas" }]
                }]
              }
            },
            {
              definition = {
                type  = "toplist"
                title = "Tempo médio por status (horas)"
                requests = [{
                  response_format = "scalar"
                  queries         = [{ data_source = "metrics", name = "q1", query = "avg:oficina.os.tempo_no_status{$env} by {status}", aggregator = "avg" }]
                  formulas        = [{ formula = "q1 / 3600", alias = "horas" }]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "Tempo médio em diagnóstico, execução e finalização (horas)"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "line"
                  queries = [
                    { data_source = "metrics", name = "diag", query = "avg:oficina.os.tempo_no_status{$env,status:em_diagnostico}" },
                    { data_source = "metrics", name = "exec", query = "avg:oficina.os.tempo_no_status{$env,status:em_execucao}" },
                    { data_source = "metrics", name = "fin", query = "avg:oficina.os.tempo_no_status{$env,status:finalizada}" },
                  ]
                  formulas = [
                    { formula = "diag / 3600", alias = "Diagnóstico" },
                    { formula = "exec / 3600", alias = "Execução" },
                    { formula = "fin / 3600", alias = "Finalização (até a entrega)" },
                  ]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "Mudanças de status"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "bars"
                  queries         = [{ data_source = "metrics", name = "q1", query = "sum:oficina.os.transicoes{$env} by {status_novo}.as_count()" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
          ]
        }
      },
      {
        definition = {
          type        = "group"
          title       = "Erros e integrações"
          layout_type = "ordered"
          widgets = [
            {
              definition = {
                type  = "timeseries"
                title = "Falhas nas integrações"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "bars"
                  queries         = [{ data_source = "metrics", name = "q1", query = "sum:oficina.integracao.falhas{$env} by {integracao,operacao}.as_count()" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "Falhas no processamento de OS"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "bars"
                  queries         = [{ data_source = "metrics", name = "q1", query = "sum:oficina.os.falhas{$env} by {tipo,operacao}.as_count()" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
            {
              definition = {
                type      = "query_value"
                title     = "Taxa de erro da API (%)"
                autoscale = true
                precision = 2
                requests = [{
                  response_format = "scalar"
                  queries = [
                    { data_source = "metrics", name = "erros", query = "sum:trace.fastapi.request.errors{${local.servico_api},$env}.as_count()", aggregator = "sum" },
                    { data_source = "metrics", name = "total", query = "sum:trace.fastapi.request.hits{${local.servico_api},$env}.as_count()", aggregator = "sum" },
                  ]
                  formulas = [{ formula = "100 * erros / total" }]
                }]
              }
            },
          ]
        }
      },
      {
        definition = {
          type        = "group"
          title       = "API (APM)"
          layout_type = "ordered"
          widgets = [
            {
              definition = {
                type  = "timeseries"
                title = "Latência da API (segundos)"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "line"
                  queries = [
                    { data_source = "metrics", name = "p50", query = "p50:trace.fastapi.request{${local.servico_api},$env}" },
                    { data_source = "metrics", name = "p95", query = "p95:trace.fastapi.request{${local.servico_api},$env}" },
                    { data_source = "metrics", name = "p99", query = "p99:trace.fastapi.request{${local.servico_api},$env}" },
                  ]
                  formulas = [{ formula = "p50", alias = "p50" }, { formula = "p95", alias = "p95" }, { formula = "p99", alias = "p99" }]
                }]
              }
            },
            {
              definition = {
                type  = "toplist"
                title = "Requisições por rota"
                requests = [{
                  response_format = "scalar"
                  queries         = [{ data_source = "metrics", name = "q1", query = "sum:trace.fastapi.request.hits{${local.servico_api},$env} by {resource_name}.as_count()", aggregator = "sum" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
          ]
        }
      },
      {
        definition = {
          type        = "group"
          title       = "Kubernetes"
          layout_type = "ordered"
          widgets = [
            {
              definition = {
                type  = "timeseries"
                title = "CPU por pod da API (millicores)"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "line"
                  queries         = [{ data_source = "metrics", name = "q1", query = "sum:kubernetes.cpu.usage.total{kube_deployment:oficina-api,$namespace} by {pod_name}" }]
                  formulas        = [{ formula = "q1 / 1000000" }]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "Memória por pod da API"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "line"
                  queries         = [{ data_source = "metrics", name = "q1", query = "sum:kubernetes.memory.usage{kube_deployment:oficina-api,$namespace} by {pod_name}" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "Réplicas da API (HPA)"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "line"
                  queries = [
                    { data_source = "metrics", name = "atual", query = "avg:kubernetes_state.hpa.current_replicas{$namespace}" },
                    { data_source = "metrics", name = "desejado", query = "avg:kubernetes_state.hpa.desired_replicas{$namespace}" },
                  ]
                  formulas = [{ formula = "atual", alias = "atuais" }, { formula = "desejado", alias = "desejadas" }]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "CPU dos nós (%)"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "line"
                  queries         = [{ data_source = "metrics", name = "q1", query = "avg:system.cpu.user{kube_cluster_name:${var.cluster_name}} by {host}" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
            {
              definition = {
                type  = "timeseries"
                title = "Pods da API disponíveis (healthcheck)"
                requests = [{
                  response_format = "timeseries"
                  display_type    = "line"
                  queries         = [{ data_source = "metrics", name = "q1", query = "sum:kubernetes_state.deployment.replicas_available{kube_deployment:oficina-api} by {kube_namespace}" }]
                  formulas        = [{ formula = "q1" }]
                }]
              }
            },
          ]
        }
      },
    ]
  })
}

# ---------------------------------------------------------------------------
# Monitores (alertas)
# ---------------------------------------------------------------------------

resource "datadog_monitor" "falha_processamento_os" {
  name    = "[Oficina] Falha no processamento de OS ({{env.name}})"
  type    = "query alert"
  query   = "sum(last_5m):sum:oficina.os.falhas{tipo:erro_interno} by {env,operacao}.as_count() > 0"
  message = <<-EOT
    Erro interno ao processar Ordens de Serviço em {{env.name}} (operação {{operacao.name}}).
    Verifique os logs da API com status 5xx e o trace correspondente no APM.${local.rodape}
  EOT

  monitor_thresholds {
    critical = 0
  }

  notify_no_data      = false
  require_full_window = false
  tags                = local.tags_dd
}

resource "datadog_monitor" "regra_negocio_os" {
  name    = "[Oficina] Muitas OS recusadas por regra de negócio ({{env.name}})"
  type    = "query alert"
  query   = "sum(last_15m):sum:oficina.os.falhas{tipo:regra_negocio} by {env}.as_count() > 20"
  message = <<-EOT
    Mais de 20 operações de OS recusadas (409/422) em 15 minutos em {{env.name}}: pode
    ser estoque zerado, fluxo de status incorreto no front ou integração enviando dados
    inválidos.${local.rodape}
  EOT

  monitor_thresholds {
    warning  = 10
    critical = 20
  }

  notify_no_data      = false
  require_full_window = false
  tags                = local.tags_dd
}

resource "datadog_monitor" "falha_integracao" {
  name    = "[Oficina] Falha em integração: {{integracao.name}} ({{env.name}})"
  type    = "query alert"
  query   = "sum(last_5m):sum:oficina.integracao.falhas{*} by {env,integracao}.as_count() > 0"
  message = <<-EOT
    A integração {{integracao.name}} falhou em {{env.name}}. A mudança de status da OS foi
    gravada, mas o cliente pode não ter sido notificado.${local.rodape}
  EOT

  monitor_thresholds {
    critical = 0
  }

  notify_no_data      = false
  require_full_window = false
  tags                = local.tags_dd
}

resource "datadog_monitor" "latencia_api" {
  name    = "[Oficina] Latência p95 da API alta ({{env.name}})"
  type    = "query alert"
  query   = "percentile(last_5m):p95:trace.fastapi.request{${local.servico_api}} by {env} > 1"
  message = <<-EOT
    O p95 de latência da API passou de 1 s em {{env.name}}. Veja no APM quais rotas
    estão lentas e se o HPA está escalando.${local.rodape}
  EOT

  monitor_thresholds {
    warning  = 0.5
    critical = 1
  }

  notify_no_data      = false
  require_full_window = false
  tags                = local.tags_dd
}

resource "datadog_monitor" "taxa_erro_api" {
  name    = "[Oficina] Taxa de erro da API acima de 5% ({{env.name}})"
  type    = "query alert"
  query   = "sum(last_10m):sum:trace.fastapi.request.errors{${local.servico_api}} by {env}.as_count() / sum:trace.fastapi.request.hits{${local.servico_api}} by {env}.as_count() > 0.05"
  message = <<-EOT
    Mais de 5% das requisições à API falharam nos últimos 10 minutos em {{env.name}}.${local.rodape}
  EOT

  monitor_thresholds {
    warning  = 0.02
    critical = 0.05
  }

  notify_no_data      = false
  require_full_window = false
  tags                = local.tags_dd
}

resource "datadog_monitor" "api_indisponivel" {
  name    = "[Oficina] API sem pods disponíveis ({{kube_namespace.name}})"
  type    = "query alert"
  query   = "max(last_5m):sum:kubernetes_state.deployment.replicas_available{kube_cluster_name:${var.cluster_name},kube_deployment:oficina-api} by {kube_namespace} < 1"
  message = <<-EOT
    Nenhum pod da API passa no healthcheck (/health) em {{kube_namespace.name}}. Verifique
    os eventos do Deployment e a conexão com o banco.${local.rodape}
  EOT

  monitor_thresholds {
    critical = 1
  }

  notify_no_data      = false
  require_full_window = false
  tags                = local.tags_dd
}

# ---------------------------------------------------------------------------
# Synthetic test: uptime de /health pelo API Gateway
# ---------------------------------------------------------------------------

# A URL do gateway é publicada pelo oficina-lambda-auth, que sobe depois deste
# repositório. Enquanto ela não existe, nenhum teste é criado; o próximo apply cria.
data "aws_ssm_parameters_by_path" "oficina" {
  path      = "/oficina"
  recursive = true
}

locals {
  gateways = {
    for i, nome in data.aws_ssm_parameters_by_path.oficina.names :
    regex("^/oficina/([^/]+)/api/gateway_url$", nome)[0] => nonsensitive(data.aws_ssm_parameters_by_path.oficina.values[i])
    if can(regex("^/oficina/([^/]+)/api/gateway_url$", nome))
  }
}

resource "datadog_synthetics_test" "health" {
  for_each = local.gateways

  name      = "[Oficina] Uptime /health (${each.key})"
  type      = "api"
  subtype   = "http"
  status    = "live"
  locations = ["aws:us-east-1"]
  message   = "A API não respondeu 200 em /health pelo API Gateway (${each.key}).${local.rodape}"
  tags      = concat(local.tags_dd, ["env:${each.key}"])

  request_definition {
    method = "GET"
    url    = "${trimsuffix(each.value, "/")}/health"
  }

  assertion {
    type     = "statusCode"
    operator = "is"
    target   = "200"
  }

  assertion {
    type     = "responseTime"
    operator = "lessThan"
    target   = "2000"
  }

  options_list {
    tick_every = 300

    retry {
      count    = 1
      interval = 1000
    }

    monitor_options {
      renotify_interval = 120
    }
  }
}
