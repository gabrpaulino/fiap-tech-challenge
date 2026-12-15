# Fase 4 — Observabilidade ToggleMaster

Implementação: Prometheus + Grafana + Loki, OpenTelemetry Collector Contrib, New Relic, Slack e um runbook HTTP dentro do Kubernetes. Nenhuma credencial dessas integrações está versionada. A criação das contas e a associação do Slack precisam ser feitas pelo titular.

O PagerDuty foi removido por indisponibilidade de acesso. O fluxo atual mantém alertas, Slack e self-healing; o requisito específico de gerenciamento de incidentes com PagerDuty/OpsGenie fica pendente de uma alternativa aceita pelo curso.

## Arquitetura

```mermaid
flowchart LR
  E[evaluation Go] -->|HTTP traceparent| F[flag Python]
  E -->|HTTP traceparent| T[targeting Python]
  F --> A[auth Go]
  T --> A
  E -->|SQS com traceparent| Q[SQS]
  Q --> AN[analytics Python]
  AN --> D[DynamoDB]
  E & F & T & A & AN -->|OTLP HTTP: métricas, logs, traces| O[OTel gateway]
  C[Logs de todos os contêineres] --> AG[OTel DaemonSet]
  AG -->|OTLP| O
  O -->|métricas /metrics| P[Prometheus]
  O -->|OTLP logs| L[Loki]
  O -->|OTLP TLS traces e métricas| NR[New Relic APM]
  K[kube-state-metrics / kubelet / node-exporter] --> P
  P & L --> G[Grafana]
  G -->|alerta gerenciado| AM[Alertmanager]
  AM --> S[Slack]
  AM -->|webhook autenticado| R[Runbook]
  R -->|PATCH restrito| A
```

O Prometheus coleta infraestrutura diretamente pelos exporters do kube-prometheus-stack. Toda telemetria **dos microsserviços** passa pelo Collector. O gateway expõe métricas OTLP convertidas em Prometheus na porta 8889; logs usam a API OTLP nativa do Loki 3, e traces/métricas seguem por TLS para New Relic.

O agente roda em cada nó, lê `/var/log/pods`, interpreta CRI/containerd, adiciona metadados Kubernetes e mantém checkpoints/fila em hostPath. Os logs dos próprios Collectors também são coletados; não há exporter `debug` escrevendo os registros novamente no stdout. Logs da aplicação chegam por OTLP e também existem no stdout; por isso há duas representações intencionais no Loki. Para ver apenas stdout, filtre `| log_source="container"`; para correlação use registros OTLP com `trace_id`.

## Arquivos e requisitos

| Requisito | Implementação |
|---|---|
| Charts no GitOps | `gitops/argocd/observability.yaml`, versões fixas e values no Git |
| Infraestrutura, métricas e logs | `observability/values/{prometheus,loki,otel-gateway,otel-agent}.yaml` |
| Dashboard | ConfigMap `observability/resources/dashboard.yaml`, UID `togglemaster-health` |
| Instrumentação dos 5 serviços | `telemetry.go` / `telemetry.py`, middlewares HTTP e spans de dependências |
| Tracing assíncrono | `evaluation-service/sqs.go` e `analytics-service/app.py` |
| APM comercial | New Relic via OTLP, sem SDK proprietário |
| Alerta no Grafana | `grafana.alerting` em `observability/values/prometheus.yaml` |
| Alertas e ChatOps | Receiver `auth-incident` do Alertmanager: Slack + webhook de self-healing |
| Self-healing | `automation/self-healing/app.py`, ConfigMap gerado, RBAC e Deployment |
| Validação | `.github/workflows/observability.yml`, testes Go/Python e validação dos binários |

Os helpers de telemetria são copiados entre serviços da mesma linguagem para manter os contextos Docker/CI independentes. O script de validação verifica que essas cópias continuam idênticas.

## Pré-requisitos

- Cluster Kubernetes com Argo CD **2.6 ou superior** (Applications multi-source), acesso ao Git e às imagens; namespaces dos serviços existentes.
- StorageClass padrão funcional. No EKS, configure o driver EBS CSI e permissões IAM antes da stack: Prometheus/Loki/Grafana usam PVCs de 10/10/2 GiB.
- Nós com capacidade para a stack e egress HTTPS para New Relic e Slack. OTLP entre serviços é interno; não exponha 4317/4318 ou o runbook em Ingress público.
- CNI que implemente NetworkPolicy para aplicar a restrição de entrada do runbook. O bearer token continua obrigatório mesmo sem enforcement de rede.
- PostgreSQL, Redis, SQS e DynamoDB funcionais e credenciais de aplicação válidas. O evaluation deve ter uma `SERVICE_API_KEY` registrada no auth. Permissões AWS: publicar/consumir/excluir mensagens e gravar na tabela conforme o serviço.
- Os manifests existentes incluem configurações AWS/banco do ambiente anterior. Atualize para seu ambiente; a implementação não cria nem substitui essas dependências.

## Configurar integrações e instalar

1. Na conta New Relic, obtenha uma **ingest license key**, não uma user API key. O endpoint configurado é EUA (`https://otlp.nr-data.net`). Para conta EU altere para `https://otlp.eu01.nr-data.net` em `otel-gateway.yaml`.
2. No Slack, crie um Incoming Webhook associado ao canal desejado. O canal é determinado pelo webhook; não precisa ficar no Git.
3. Confira o contexto Kubernetes e execute:

```bash
python3 scripts/configure-observability-secrets.py
```

O script solicita os valores sem eco, gera um token forte para o runbook e envia Secrets pelo stdin do kubectl. Não usa `.env` nem imprime os valores. Não execute em logs de shell com captura de entrada sensível. Em uma rotação posterior, reinicie os deployments `otel-gateway` e `self-healing`; o Alertmanager recarrega seu Secret montado.

4. Faça commit/push das mudanças no seu repositório e aguarde os pipelines existentes publicarem **as cinco novas imagens**, atualizando suas tags em `k8s/`. A aplicação Argo CD lê `main`; arquivos apenas locais não são visíveis ao cluster. Se usar fork, ajuste `repoURL` nas Applications/ApplicationSet e o link do runbook.
5. Aplique os manifests de bootstrap:

```bash
kubectl apply -f k8s/namespaces.yaml
kubectl apply -f gitops/argocd/applicationset.yaml
kubectl apply -f gitops/argocd/observability.yaml
kubectl get applications -n argocd
kubectl get pods,pvc -n observability
```

Os primeiros ciclos podem aguardar CRDs do Prometheus Operator ou serviços ainda não prontos. Aguarde todas as Applications ficarem Synced/Healthy. O runbook exige `auth-ns` existente. Não aplique os arquivos `values/*.yaml` com kubectl: são entradas dos charts.

6. Abra o Grafana:

```bash
kubectl -n observability port-forward svc/monitoring-grafana 3000:80
```

Acesse `http://localhost:3000`, usuário `admin` e a senha configurada. Dashboard **ToggleMaster — Saúde do ecossistema**, URL `/d/togglemaster-health`. Mostra CPU/memória por namespace, requisições/segundo, erros, réplicas, reinícios e logs com refresh de 5 segundos. Para streaming contínuo, abra o datasource Loki em **Explore → Live**.

## Demonstrar tracing e Service Map

Em terminais separados:

```bash
kubectl -n flag-ns port-forward svc/flag-svc 8002:8002
kubectl -n targeting-ns port-forward svc/targeting-svc 8003:8003
kubectl -n evaluation-ns port-forward svc/evaluation-svc 8004:8004
```

Execute `python3 scripts/demo-observability.py` e informe a mesma SERVICE_API_KEY válida usada no evaluation. O script cria uma flag e uma regra exclusivas de demonstração, chama evaluation e imprime um trace ID. Esses registros permanecem no banco até serem excluídos pelas APIs.

A flag nova garante **cache miss**, necessário para observar `evaluation → flag/targeting → auth`. Com cache quente (TTL de 30s) é correto ver apenas Redis e SQS. O produtor injeta W3C `traceparent/tracestate` como atributos SQS; o consumidor os extrai antes do span CONSUMER, incluindo a gravação DynamoDB no mesmo trace. A goroutine de publicação conserva o contexto do trace com timeout próprio de 10s.

No New Relic, abra APM & services e Distributed tracing. Busque o ID impresso e aguarde o processamento da fila e ingestão. Para confirmar os cinco serviços por NRQL:

```sql
FROM Span SELECT count(*) FACET service.name SINCE 30 minutes ago
```

Abra **Service map** e capture as relações dos cinco serviços. As entidades/relações são inferidas de tráfego real; não são um mapa estático provisionado. Analytics só aparece depois de consumir uma mensagem. Sem SQS, credenciais válidas ou novas imagens não é possível obter o mapa completo. A validação final dessa visualização deve ocorrer na conta New Relic.

As chamadas HTTP, PostgreSQL, Redis, SQS e DynamoDB são instrumentadas. Atributos não incluem chaves de API, headers Authorization ou credenciais. As métricas usam rotas normalizadas; parâmetros de usuário/flag não são labels. `/health` é excluído de métricas de negócio e traces.

## Alerta e fluxo de incidentes

Regra gerenciada pelo Grafana: **AuthHighErrorRate**, pasta ToggleMaster, intervalo de avaliação 1 minuto:

- Fração HTTP 5xx > 5% na janela de 5 minutos.
- Pelo menos 100 requisições de negócio na mesma janela.
- Condição sustentada por 5 minutos (`for: 5m`).
- Grupo por alerta/serviço, espera inicial de 30 segundos e repetição de notificações a cada 4 horas.

A regra consulta `tm_http_requests_total`, exportado pelo Collector. O mínimo de volume e a persistência evitam incidentes por uma única falha. Ausência de requisições não gera incidente de erro HTTP. Esse alerta não substitui detecção de serviço completamente indisponível ou falha da própria observabilidade.

Grafana encaminha o alerta para Alertmanager, que notifica o Slack com serviço, condição, início e runbook, e chama o runbook interno. Apenas o alerta de auth é encaminhado às integrações; os alertas padrão da stack permanecem consultáveis mas usam receiver `null` para não gerar ruído não calibrado.

### Teste controlado do alerta

Use **ambiente de laboratório**. Para testar o circuito sem derrubar banco/serviços, encaminhe a porta OTLP e envie métricas sintéticas com `scripts/simulate-auth-alert.py` (SDK Python de metrics instalado). Esse teste dispara um alerta real, envia mensagem e solicita reinício do auth real desse cluster. Não foi executado automaticamente pela implementação.

```bash
kubectl -n observability port-forward svc/otel-gateway 4318:4318
# Em outro terminal, num venv com requirements de um serviço Python:
python3 scripts/simulate-auth-alert.py
```

O script mantém uma série `service.instance.id=incident-drill` durante 12 minutos, com 20 requisições/s e 100% de erro, depois continua com sucesso por 10 minutos para observar a resolução. Use cluster sem tráfego significativo ou ajuste a carga do laboratório; tráfego real também participa do denominador. Não diminua os thresholds de produção para a apresentação. Depois que a simulação terminar, sua série expira no exporter; os contadores reais continuam independentes.

### Runbook auth-service

1. Abra o alerta e o dashboard; compare aumento de 5xx, rollout recente, logs OTLP e spans de banco.
2. A automação verifica nome do alerta, serviço, namespace, estado firing e início há no máximo 1h. O token é obrigatório. Payload máximo: 64 KiB.
3. Consulta somente `auth-ns/auth-deployment`. Se há rollout em andamento, deployment escalado a zero ou reinício nos últimos 30 minutos, não reinicia.
4. Faz PATCH de `spec.template.metadata.annotations["kubectl.kubernetes.io/restartedAt"]`, equivalente a `kubectl rollout restart deployment/auth-deployment -n auth-ns`. Um teste de `resourceVersion` previne concorrência e o timestamp no Deployment preserva cooldown após reinício do runbook.
5. Verifique `kubectl -n auth-ns rollout status deployment/auth-deployment` e os logs de `deployment/self-healing` em observability. `restart-requested` significa solicitação aceita, **não comprovação de recuperação**. A resolução vem da normalização da métrica e do alerta.
6. Se o problema persistir, investigue PostgreSQL, DNS, credenciais e alterações recentes; um restart não corrige dependência externa quebrada. Notificações repetidas antigas não provocam reinícios contínuos.

O ServiceAccount tem apenas `get/patch` no Deployment nomeado. Não há permissão para listar Secrets, criar Jobs ou reiniciar outros serviços. A ApplicationSet ignora somente a anotação de restart para impedir que o selfHeal do Argo CD reverta a mitigação.

Para alterar o runbook, edite `automation/self-healing/app.py` e execute `python3 scripts/sync-observability-artifacts.py`. O ConfigMap é carregado ao iniciar o processo: reinicie `deployment/self-healing` depois de sincronizar uma alteração de código.

## Validação local e CI

```bash
# Python 3.12 em venv; dependências do analytics incluem os SDKs dos testes.
pip install -r toggle-master/analytics-service/requirements.txt pyyaml==6.0.3
python -m unittest discover -s observability/tests -v
(cd toggle-master/auth-service && go test -race ./... && go vet ./...)
(cd toggle-master/evaluation-service && go test -race ./... && go vet ./...)
bash scripts/validate-observability.sh
```

O último script exige Helm, Docker e rede para baixar charts/imagens. Ele verifica YAML/JSON, sincronismo do ConfigMap/helpers, renderização de quatro charts, `otelcol validate` e `amtool check-config`. Usa credenciais fictícias e não envia mensagens às integrações. Testes de comportamento cobrem propagação HTTP/SQS, métricas HTTP, extração do trace no analytics, falha de processamento sem apagar mensagem, autenticação, cooldown, concorrência e rejeição de alertas inválidos/antigos.

As validações locais não demonstram entrega real a New Relic e Slack nem funcionamento de PVCs/RBAC no seu cluster; complete o roteiro implantado antes de entregar evidências.

## Evidências para entrega

- Applications Synced/Healthy e pods/PVCs de observability.
- Dashboard com recursos, requisições e logs, incluindo atualização temporal.
- Trace iniciado no evaluation, chamadas downstream e consumo no analytics com mesmo trace ID.
- Service Map do New Relic com os cinco serviços.
- Regra no Grafana em firing, notificação Slack de disparo e resolução.
- Logs do runbook, timestamp de restart e novos pods do auth; alerta resolvido depois da normalização.
- Resultados dos testes/CI e link do repositório/commit demonstrado.

## Limites da configuração

Stack dimensionada para laboratório: uma réplica de gateway e Loki single-binary, armazenamento local/PVC e retenção de sete dias; não é configuração HA. O gateway usa filas em memória (pod reiniciado pode perder telemetria pendente). Os agentes persistem offsets e fila no nó, sem proteção contra perda do próprio nó. Sampling de traces é 100% para facilitar a entrega; dimensione volume/retention/sampling antes de uso contínuo. SDKs e charts são fixados nas versões validadas e devem ser atualizados com testes.

## Referências

- [Collector no Kubernetes](https://opentelemetry.io/docs/platforms/kubernetes/getting-started/)
- [Ingestão OTLP nativa do Loki](https://grafana.com/docs/loki/latest/send-data/otel/)
- [New Relic: endpoint OTLP](https://docs.newrelic.com/docs/opentelemetry/best-practices/opentelemetry-otlp/)
- [New Relic: APM com OpenTelemetry e Service Map](https://docs.newrelic.com/docs/opentelemetry/get-started/apm-monitoring/opentelemetry-apm-ui/)
- [Provisionamento de alertas Grafana](https://grafana.com/docs/grafana/latest/alerting/set-up/provision-alerting-resources/file-provisioning/)
- [Configuração do Alertmanager](https://prometheus.io/docs/alerting/latest/configuration/)
