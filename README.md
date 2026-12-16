# oficina-infra-k8s

Infraestrutura **Kubernetes** do sistema da oficina mecânica (Tech Challenge FIAP SOAT,
Fase 3), em **Terraform**: cluster AWS EKS, metrics-server, Datadog Agent e toda a
configuração de monitoramento no Datadog (dashboard, monitores e Synthetic test).

Faz parte de um projeto com 4 repositórios; a visão geral do sistema está no
[oficina-app](https://github.com/leonardo-abe/oficina-app#readme).

| Repositório | Responsabilidade |
|---|---|
| [oficina-app](https://github.com/leonardo-abe/oficina-app) | API FastAPI e deploy no Kubernetes (manifestos, namespaces, HPA) |
| [oficina-lambda-auth](https://github.com/leonardo-abe/oficina-lambda-auth) | API Gateway e Functions serverless (autenticação por CPF, authorizer, notificação) |
| **oficina-infra-k8s** (este) | Cluster EKS, Datadog Agent, dashboards e monitores |
| [oficina-infra-db](https://github.com/leonardo-abe/oficina-infra-db) | Bancos PostgreSQL gerenciados (RDS) |

## Propósito

Entregar a **plataforma** onde a API roda e é observada. Este repositório cuida do que
muda pouco e é compartilhado pelos dois ambientes: o cluster, os nós e o monitoramento.
O que muda a cada versão da API (Deployment, Service, HPA, ConfigMap) fica no
oficina-app, que faz o próprio deploy.

## Tecnologias

- Terraform (providers AWS 5.x, Helm 2.x e Datadog 3.x), state remoto no S3 com lock nativo
- AWS EKS (Kubernetes 1.36), node group gerenciado, add-on metrics-server
- Datadog: Agent e Cluster Agent via Helm, dashboard, monitores e Synthetic test como código
- GitHub Actions, Checkov

## Arquitetura

```mermaid
flowchart TB
    subgraph VPC["VPC default da conta"]
        subgraph EKS["EKS oficina (Kubernetes 1.36)"]
            subgraph Nodes["Node group: 2 a 4 x t3.medium"]
                subgraph DDNS["namespace datadog"]
                    Agent["Datadog Agent (DaemonSet)\nAPM :8126, DogStatsD :8125, logs"]
                    CA["Datadog Cluster Agent"]
                end
                subgraph Homolog["namespace oficina-homolog"]
                    AppH["oficina-api"]
                end
                subgraph Prod["namespace oficina-prod"]
                    AppP["oficina-api (HPA)"]
                end
                MS["metrics-server (add-on)"]
            end
        end
        NLB["NLBs internos\n(criados pelo Service da API)"]
    end

    AppH & AppP -->|"traces, métricas, logs"| Agent
    Agent --> DD[("Datadog")]
    CA --> DD
    MS -->|"CPU/memória"| HPA["HPA"]
    NLB --> AppH & AppP
    TF["Terraform (este repositório)"] -->|"cria"| EKS
    TF -->|"dashboard, monitores,\nSynthetic test"| DD
    TF -->|"/oficina/eks/cluster_name"| SSM["SSM Parameter Store"]
    SSM -->|"lido no deploy"| CI["CI do oficina-app"]
```

## O que é criado

| Recurso | Configuração |
|---|---|
| `aws_eks_cluster` | Kubernetes 1.36, logs do control plane no CloudWatch, autenticação por access entries |
| `aws_eks_node_group` | 2 a 4 nós `t3.medium`, IMDSv2 obrigatório |
| `aws_eks_addon` metrics-server | Métricas de CPU e memória para o HPA |
| `aws_ec2_tag` | Marca as subnets para os NLBs internos da API |
| `helm_release` datadog | Agent (DaemonSet) e Cluster Agent: APM, DogStatsD, logs de todos os containers, métricas de Kubernetes |
| `datadog_dashboard_json` | Dashboard "Oficina - negócio, API e Kubernetes" |
| `datadog_monitor` (6) | Alertas descritos abaixo |
| `datadog_synthetics_test` | Uptime de `/health` pelo API Gateway, um por ambiente |
| `aws_ssm_parameter` | `/oficina/eks/cluster_name`, lido pelo deploy do oficina-app |

Cluster e nós usam a `LabRole` do AWS Academy, que não permite criar IAM roles. As
subnets são as default da VPC, sem `us-east-1e`, que não aceita o control plane do EKS.

## Monitoramento

### Dashboard

| Seção | Painéis |
|---|---|
| Ordens de Serviço | OS abertas no período, **volume diário de OS**, **tempo médio por status** (diagnóstico, execução, finalização), mudanças de status |
| Erros e integrações | **Falhas nas integrações** (por integração e operação), falhas no processamento de OS, taxa de erro da API |
| API (APM) | **Latência** p50, p95 e p99, requisições por rota |
| Kubernetes | **CPU e memória** por pod, réplicas do HPA, CPU dos nós, pods disponíveis (**healthcheck**) |

Variáveis do dashboard: `env` (homolog ou prod) e `namespace`.

### Alertas

| Monitor | Dispara quando |
|---|---|
| Falha no processamento de OS | Qualquer erro interno (5xx) em operação de OS em 5 minutos |
| Muitas OS recusadas por regra de negócio | Mais de 20 recusas (409/422) em 15 minutos (aviso a partir de 10) |
| Falha em integração | Qualquer falha numa integração (ex.: notificação via SNS) em 5 minutos |
| Latência p95 alta | p95 acima de 1 s em 5 minutos (aviso a partir de 0,5 s) |
| Taxa de erro da API | Mais de 5% de erros em 10 minutos (aviso a partir de 2%) |
| API sem pods disponíveis | Nenhum pod passando no healthcheck num namespace |

O Synthetic test chama `GET /health` pelo API Gateway a cada 5 minutos e alerta se a
resposta não for 200 em até 2 s. Ele é criado quando o oficina-lambda-auth publica a URL
do gateway em `/oficina/<ambiente>/api/gateway_url`; até lá, o apply não cria nenhum.

As notificações vão para o destino da variável `ALERTA_DESTINO`, no formato de menção do
Datadog: um e-mail precedido de `@` (como `@alertas@oficina.com.br`) ou uma integração
(como `@slack-oficina-alertas`). Sem ela, os alertas aparecem só no Datadog.

## Integração com os outros repositórios

| Parâmetro no SSM | Gravado por | Lido por |
|---|---|---|
| `/oficina/eks/cluster_name` | este repositório | oficina-app (deploy) |
| `/oficina/<ambiente>/api/gateway_url` | oficina-lambda-auth | este repositório (Synthetic test) |

A API envia traces para o Agent na porta 8126 e métricas na 8125/udp do próprio nó
(`DD_AGENT_HOST` = IP do nó, configurado no Deployment do oficina-app).

Ordem para subir o projeto do zero: oficina-infra-db e **oficina-infra-k8s** →
oficina-app → oficina-lambda-auth → aplicar este repositório de novo (cria o Synthetic
test).

## CI/CD

| Evento | O que roda |
|---|---|
| Pull Request para `develop` ou `main` | `terraform fmt`, `validate`, Checkov e `plan` |
| Merge em `develop` | `plan` contra o cluster real (homologação da mudança) |
| Merge em `main` | `apply` |
| Manual (Actions → terraform → Run workflow, na `main`) | `apply` ou `destroy` |

Como o cluster é um só para os dois ambientes, a `develop` valida a mudança com um
`plan` e a `main` aplica. O `destroy` remove antes os Services LoadBalancer da API, para
os NLBs não ficarem órfãos na VPC.

- `main` e `develop` são protegidas: merge só por Pull Request.
- O `plan` e o `apply` automáticos só rodam com a variável `DEPLOY_HABILITADO=true`.
- O bucket do state (`oficina-tfstate-<account_id>`, compartilhado com o
  oficina-infra-db) é criado pelo próprio pipeline
  ([`scripts/bootstrap-state.sh`](scripts/bootstrap-state.sh)).

### Secrets e variáveis

| Escopo | Nome | Observação |
|---|---|---|
| Secret | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | Credenciais da sessão atual do AWS Academy |
| Secret | `DATADOG_API_KEY` | Organization Settings → API Keys |
| Secret | `DATADOG_APP_KEY` | Organization Settings → Application Keys |
| Variável | `DATADOG_SITE` | Site da conta (ex.: `us5.datadoghq.com`); padrão `datadoghq.com` |
| Variável | `ALERTA_DESTINO` | Opcional: destino das notificações (ex.: `@alertas@oficina.com.br`) |
| Variável | `DEPLOY_HABILITADO` | `true` para o pipeline aplicar na AWS |

## Executar manualmente

Requisitos: Terraform 1.10 ou mais recente, AWS CLI, `kubectl` e credenciais da sessão
do AWS Academy exportadas.

```bash
export TF_VAR_datadog_api_key=...      # não versione
export TF_VAR_datadog_app_key=...
export TF_VAR_datadog_site=us5.datadoghq.com

BUCKET=$(./scripts/bootstrap-state.sh)
terraform init -reconfigure \
  -backend-config="bucket=${BUCKET}" \
  -backend-config="key=oficina-infra-k8s/cluster.tfstate" \
  -backend-config="region=us-east-1"

terraform apply
```

A criação do cluster e dos nós leva de 15 a 20 minutos. Depois:

```bash
aws eks update-kubeconfig --name oficina --region us-east-1
kubectl get nodes
kubectl top nodes                         # metrics-server
kubectl get pods -n datadog               # Agent e Cluster Agent
```

### Destruir

Remova antes os Services da API (o pipeline manual faz isso sozinho):

```bash
kubectl delete svc --all -n oficina-homolog
kubectl delete svc --all -n oficina-prod
terraform destroy
```

## Segurança

- IMDSv2 obrigatório nos nós; autenticação no cluster por access entries do IAM.
- Logs do control plane (api, audit, authenticator, scheduler, controllerManager) no
  CloudWatch.
- Chaves do Datadog só em secrets do GitHub e em `set_sensitive` no Helm (fora do
  código e dos logs).
- Checkov roda em todo Pull Request. Exceções conscientes, justificadas no código:

| Regra | Motivo |
|---|---|
| Endpoint público do cluster (`CKV_AWS_38`, `CKV_AWS_39`) | O runner do GitHub Actions não tem IP fixo; o acesso continua exigindo credencial IAM |
| Criptografia de Secrets com KMS própria (`CKV_AWS_58`) | Fora do escopo do lab; o etcd do EKS já é criptografado pela AWS |
| Versão do Kubernetes (`CKV_AWS_339`) | A lista do Checkov está desatualizada; 1.36 está em suporte padrão |
| IP público nos nós (`CKV_AWS_88`; SonarCloud `S6329`) | As subnets default não têm NAT; o IP é usado só para saída e o security group não expõe portas dos nós |
| IMDS hop limit 2 (`CKV_AWS_341`) | Permite que os pods usem a `LabRole` do nó para publicar no SNS, já que o lab não permite IRSA com roles próprias |
| Parâmetro SSM sem criptografia (`CKV2_AWS_34`) | O nome do cluster não é segredo |

## AWS Academy

- As credenciais expiram em poucas horas: atualize os 3 secrets `AWS_*` a cada sessão.
- Se a sessão trocar de conta, cluster e state somem junto. Rode o workflow manual com
  `apply`: o bucket de state é recriado e o cluster sobe do zero, já com o Datadog
  Agent e o metrics-server.

## Colaboradores

<table>
  <tr>
    <td align="center">
      <a href="https://github.com/leonardo-abe">
        <img src="https://github.com/leonardo-abe.png" width="100px;" alt="Foto de Leonardo Tadanory Abe no GitHub"/>
        <br />
        <sub><b>Leonardo Tadanory Abe</b></sub>
      </a>
    </td>
  </tr>
</table>
