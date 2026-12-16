# OpenAIOps: chart Helm

Instala no seu Kubernetes o **OpenAIOps**, uma plataforma de AIOps *local-first*: um agente de IA que lê o seu cluster, junta evidências de um incidente e **propõe** a correção. Nada muda no cluster sem a aprovação de uma pessoa, e tudo fica numa trilha de auditoria.

O chart sobe:

| Componente | O que é | Sempre? |
|---|---|---|
| `backend` | API (FastAPI) e o agente | sim |
| `frontend` | Interface web (Next.js) | sim |
| `postgres` | Banco dentro do cluster (StatefulSet + PVC) | opcional: pode usar um banco seu |
| `ingress` e `ingress-hooks` | Acesso por domínio, e um Ingress só para receber alertas | opcional |
| `rbac`, `networkPolicy`, `serviceAccount` | Leitura do próprio cluster e isolamento de rede | opcional |

O chart é genérico: **nenhuma imagem, domínio ou registry de terceiros vem embutido**. As mesmas imagens servem a qualquer ambiente, porque nenhuma URL fica gravada nelas.

---

## 1. Início rápido

**Requisitos:** Kubernetes 1.25+, Helm 3.14+ e acesso às imagens (veja a seção 2).

```bash
# 1) Adicionar o repositório do chart
helm repo add openaiops https://danield2dan2.github.io/openaiops-chart
helm repo update

# 2) Criar o Secret com a chave-mestra e a senha do banco (o chart NÃO gera mais a chave; veja "Segredos")
kubectl create namespace aiops
PGPASS=$(openssl rand -base64 24 | tr -d '/+=')
kubectl -n aiops create secret generic aiops-secrets \
  --from-literal=SECRET_KEY="$(openssl rand -base64 48)" \
  --from-literal=POSTGRES_PASSWORD="$PGPASS" \
  --from-literal=DATABASE_URL="postgresql+psycopg://openaiops:${PGPASS}@aiops-openaiops-postgres:5432/openaiops"

# 3) Instalar (Postgres dentro do cluster, acesso por port-forward)
helm install aiops openaiops/openaiops -n aiops \
  --set secrets.existingSecret=aiops-secrets
# (as imagens públicas danielalmeida2019/openaiops-backend e openaiops-frontend já são o padrão)

# 4) Abrir a interface (um port-forward só)
kubectl -n aiops port-forward svc/aiops-openaiops-frontend 3000:3000
# http://localhost:3000  ->  crie o administrador na primeira tela
```

> **Guarde a chave-mestra** (`SECRET_KEY`) em local seguro. Sem ela, as credenciais guardadas ficam ilegíveis. Veja [Segredos](#segredos).
>
> **Só para teste local** (`kind`, `minikube`), sem criar Secret: `--set secrets.generateForTesting=true`. A chave é gerada a cada renderização, então **não serve** para GitOps (Argo CD, Flux, `helm template`) nem para upgrade.

Não gosta de `--set`? Use um arquivo de valores: há exemplos prontos em [`examples/`](examples/).

> O nome dos recursos é `<release>-openaiops-...`. Nos exemplos o release se chama `aiops`; se usar outro, troque nos comandos.

---

## 2. Imagens

Há duas imagens, `openaiops-backend` e `openaiops-frontend`. Elas precisam estar em um registry que o cluster alcance. Por padrão o chart usa as imagens públicas do Docker Hub, `danielalmeida2019/openaiops-backend` e `danielalmeida2019/openaiops-frontend`, e `image.*.tag` é o `appVersion` do chart. Para usar o seu registry, informe `image.*.repository`.

Construir e publicar no seu registry (na raiz do código do OpenAIOps):

```bash
docker build -t REGISTRY/openaiops-backend:0.6.0  ./backend
docker build -t REGISTRY/openaiops-frontend:0.6.0 ./frontend
docker push REGISTRY/openaiops-backend:0.6.0
docker push REGISTRY/openaiops-frontend:0.6.0
```

- **Uma imagem só para todos os ambientes.** O navegador chama `/api` no mesmo endereço em que abriu a página; ninguém precisa reconstruir a imagem para trocar de domínio.
- **Registry privado:** crie um Secret `docker-registry` no namespace e informe em `imagePullSecrets`.
- **Um único repositório** (por exemplo um registry de nuvem): backend e frontend podem dividi-lo, com tags diferentes: `image.backend.tag=backend-0.6.0`, `image.frontend.tag=frontend-0.6.0`.
- **Fixar por digest (opcional, nunca obrigatório):** `image.backend.digest=sha256:...`, `image.frontend.digest=sha256:...` e `postgres.image.digest=sha256:...` têm precedência sobre a tag. Descubra o digest de uma imagem publicada com `docker buildx imagetools inspect REGISTRY/openaiops-backend:0.6.0`. Os Dockerfiles aceitam `--build-arg PYTHON_IMAGE=python:3.12-slim@sha256:...` e `--build-arg NODE_IMAGE=node:22-alpine@sha256:...` para fixar também as imagens base.
- Só se a API ficar num endereço **diferente** do frontend (não recomendado) existe `--build-arg NEXT_PUBLIC_API_URL=https://api.exemplo.com` no build do frontend. Isso exige `backend.corsOrigins` e uma imagem própria.

---

## 3. Como o acesso funciona

O navegador sempre fala com **um endereço só**. Quem separa o que é página e o que é API depende de como você expõe a plataforma:

```
Com Ingress                          Sem Ingress (port-forward)
navegador ─► https://aiops.x.com     navegador ─► localhost:3000 (frontend)
              ├─ /     ─► frontend                       └─ /api ─► (proxy do frontend) ─► backend
              └─ /api  ─► backend
```

- **Com Ingress:** `/` vai ao frontend e `/api` ao backend, no mesmo host. Não há CORS e o cookie de sessão mantém `SameSite=Strict`.
- **Sem Ingress:** o próprio frontend repassa `/api` ao backend, lendo `BACKEND_URL` **a cada requisição**. O chart já define esse valor (o Service do backend do release); só mude `frontend.backendUrl` se o backend estiver em outro lugar. Um port-forward do frontend basta.
- **`backend.publicUrl`** é o endereço pelo qual as pessoas abrem a plataforma. Serve de base para o redirect do SSO. Padrão: `http(s)://<ingress.host>` com Ingress, ou `http://localhost:3000` sem Ingress. Se usar outra porta ou domínio, defina-o. **Ele também é a origem que o backend aceita** nas requisições que alteram estado (proteção anti-CSRF): se o endereço no navegador for diferente de `backend.publicUrl`, o login falha com "origem não permitida".

---

## 4. Cenários de instalação

### A. Teste rápido (Postgres no cluster, port-forward)
É o início rápido acima (com o Secret `aiops-secrets`; só em teste local vale `secrets.generateForTesting=true`). Se o cluster **não tem StorageClass padrão**, informe uma (senão o PVC fica `Pending`): `--set postgres.storage.storageClassName=gp3`.
Arquivo pronto: [`examples/values-postgres-no-pod.yaml`](examples/values-postgres-no-pod.yaml).

### B. Banco externo (RDS, Aurora, Cloud SQL ou PostgreSQL 16+)
```bash
kubectl -n aiops create secret generic aiops-db \
  --from-literal=DATABASE_URL='postgresql+psycopg://usuario:SENHA@HOST:5432/openaiops?sslmode=require'
kubectl -n aiops create secret generic aiops-secrets --from-literal=SECRET_KEY="$(openssl rand -base64 48)"

helm install aiops openaiops/openaiops -n aiops \
  --set secrets.existingSecret=aiops-secrets \
  --set postgres.enabled=false --set externalDatabase.existingSecret=aiops-db ...
```
Crie um banco e um usuário dedicados em um PostgreSQL 16+ (a mesma geração da imagem embutida, `pgvector/pgvector:pg16`, que já inclui a extensão pgvector prevista na arquitetura para a base de conhecimento), libere a porta 5432 para os nodes e use `?sslmode=require`. Senha com caracteres especiais vai codificada em URL. O esquema é criado e atualizado pelo backend na subida, por migrações versionadas (Alembic): **faça um `pg_dump` antes de adotar um banco existente e antes de cada upgrade** (a rotina de backup do banco embutido não faz parte desta versão). Arquivo pronto: [`examples/values-external-db.yaml`](examples/values-external-db.yaml).

### C. Domínio próprio com Ingress e HTTPS
```bash
helm install aiops openaiops/openaiops -n aiops \
  --set ingress.enabled=true --set ingress.className=nginx --set ingress.host=aiops.exemplo.com \
  --set ingress.tls.enabled=true --set ingress.tls.secretName=aiops-tls ...
```
- Use a `className` que **já existe** no seu cluster: assim o Ingress reaproveita o balanceador atual e não cria outro. Os Services do chart são `ClusterIP` (sem IP público).
- O DNS de `ingress.host` precisa apontar para o seu Ingress. O chart não cria registros DNS.
- **O chat do agente responde em stream.** Timeouts curtos no Ingress cortam a conversa. Para o ingress-nginx: `proxy-read-timeout`, `proxy-send-timeout` e `proxy-buffering: "off"` (veja o exemplo). Para ALB, aumente o *idle timeout*.
- **TLS:** o chart não instala cert-manager. Informe um Secret TLS existente, ou termine o HTTPS no balanceador (nesse caso `ingress.tls.enabled=false`, `backend.secureCookies=true` e `backend.publicUrl=https://...`).
Arquivo pronto: [`examples/values-ingress-tls.yaml`](examples/values-ingress-tls.yaml).

### Atualizar e desinstalar

> **MUDANÇA INCOMPATÍVEL na 0.5.0: o `helm upgrade` FALHA de propósito sem `secrets.existingSecret`.** Até a 0.4.x o chart gerava a chave-mestra (`SECRET_KEY`) com `lookup` + `randAlphaNum`; isso trocava a chave em silêncio sob GitOps e tornava ilegíveis os segredos cifrados no banco. A partir da 0.5.0 a chave tem de ser informada. **Para quem já tem uma instalação com chave gerada pelo chart, faça ANTES do upgrade:**
> 1. **Guarde a chave atual** em local seguro (perdê-la perde os segredos cifrados):
>    ```bash
>    kubectl -n aiops get secret aiops-openaiops-secrets -o jsonpath='{.data.SECRET_KEY}' | base64 -d
>    ```
> 2. Faça um `pg_dump` do banco (recomendado: o backend passa a adotar o banco existente por migrações versionadas na primeira subida).
> 3. Aponte `secrets.existingSecret` para o Secret que **já existe** (`<release>-openaiops-secrets`, protegido por `helm.sh/resource-policy: keep`; contém `SECRET_KEY`, `POSTGRES_PASSWORD` e `DATABASE_URL`):
>    ```bash
>    helm upgrade aiops openaiops/openaiops -n aiops --reset-then-reuse-values \
>      --set secrets.existingSecret=aiops-openaiops-secrets
>    ```
> A imagem do backend 0.5.0 também precisa estar publicada: ela traz o `GET /api/ready` que o chart passa a usar na readiness e na startup. O backend sobe em até 5 minutos (`backend.probes.startup`) enquanto as migrações rodam.

```bash
helm repo update
helm upgrade aiops openaiops/openaiops -n aiops --reset-then-reuse-values \
  --set image.backend.tag=0.6.0 --set image.frontend.tag=0.6.0
helm uninstall aiops -n aiops
```
`--reset-then-reuse-values` mantém o que você já configurou e aplica os padrões novos do chart (sem ele, valores novos podem faltar). O Secret com a `SECRET_KEY` e o PVC do Postgres **não são apagados** no `uninstall`: remova-os à mão se tiver certeza.

---

## 5. Tudo o que é configurável

Todos os valores estão comentados em [`values.yaml`](values.yaml). Resumo:

### Imagens
| Valor | Padrão | Descrição |
|---|---|---|
| `image.backend.repository`, `image.frontend.repository` | `danielalmeida2019/openaiops-backend`, `danielalmeida2019/openaiops-frontend` | Onde estão as imagens (troque pelo seu registry se quiser) |
| `image.*.tag` | `appVersion` do chart | Tag |
| `image.*.digest`, `postgres.image.digest` | vazio | `sha256:...` (opcional); tem precedência sobre a tag |
| `image.*.pullPolicy` | `IfNotPresent` | |
| `imagePullSecrets` | `[]` | Secrets de registry privado |

### Backend
| Valor | Padrão | Descrição |
|---|---|---|
| `backend.replicas` | `1` | **Valor maior que 1 faz a renderização falhar** (veja [Limites](#limites)) |
| `backend.probes.startup` / `.readiness` / `.liveness` | 5 s x 60 / 10 s x 3 / 20 s x 3 | Sondas do backend: startup e readiness em `/api/ready` (banco + esquema), liveness em `/api/health` (só o processo). **`timeoutSeconds` de cada sonda (padrão 3 s) deve ser MAIOR que `READY_DB_TIMEOUT_S` (padrão 2 s, até 30 s; `backend.env`)**; senão o kubelet encerra a sonda antes de o backend responder `503` e a falha de banco lenta vira timeout |
| `backend.publicUrl` | automático | Endereço pelo qual as pessoas abrem a plataforma (base do SSO e do redirect URI do OAuth das integrações). Para OAuth tem de ser **HTTPS** (`http` só em `localhost`) |
| `backend.secureCookies` | `null` | `true` quando há HTTPS. `null` = `true` se `ingress.tls.enabled` |
| `backend.corsOrigins` | automático | Só para API em outro endereço. No modo mesma origem não é usado |
| `backend.logging.level` | `INFO` | `DEBUG`, `INFO`, `WARNING`, `ERROR`, `CRITICAL` |
| `backend.logging.format` | `json` | `json` (uma linha por evento) ou `text` |
| `backend.env` | `{}` | Variáveis extras (tabela abaixo) |
| `backend.resources` | 100m/192Mi → 1 CPU/512Mi | |

Variáveis aceitas em `backend.env` (todas opcionais):

| Variável | Padrão | Efeito |
|---|---|---|
| `MAX_AGENT_STEPS` | `10` | Máximo de passos por investigação |
| `TOOL_OUTPUT_LIMIT` | `8000` | Caracteres máximos devolvidos por ferramenta ao modelo |
| `SESSION_ABSOLUTE_HOURS` | `12` | Duração máxima de uma sessão |
| `SESSION_IDLE_MINUTES` | `30` | Inatividade até a sessão expirar |
| `ALERT_WORKERS` | `4` | Investigações automáticas simultâneas (1 a 8) |
| `ALERT_RETENTION_DAYS` | `30` | Retenção do histórico de alertas |
| `READY_DB_TIMEOUT_S` | `2` | Prazo (s) da consulta ao banco em `GET /api/ready` (1 a 30). Deve ser menor que o `timeoutSeconds` das sondas |
| `BOOTSTRAP_TOKEN` | vazio | Token pedido na tela de setup do primeiro administrador (mínimo 16 caracteres). Vazio = o backend gera e imprime uma vez no log (`bootstrap_token`) |
| `TRUSTED_PROXIES` | vazio | CIDRs (separados por vírgula) dos proxies confiáveis; só com eles o `X-Forwarded-For` vale como IP do cliente (redes do seu ingress/balanceador) |

### Frontend
| Valor | Padrão | Descrição |
|---|---|---|
| `frontend.replicas` | `1` | |
| `frontend.backendUrl` | Service do backend | Destino do proxy `/api` (sem Ingress) |
| `frontend.trustForwardedFor` | `false` | `true` só com ingress/balanceador confiável na frente: o frontend repassa o `X-Forwarded-For` recebido ao backend |
| `frontend.resources` | 50m/96Mi → 300m/256Mi | |

### Banco
| Valor | Padrão | Descrição |
|---|---|---|
| `postgres.enabled` | `true` | `false` = banco externo |
| `postgres.image.*` | `pgvector/pgvector:pg16` | Em cluster sem acesso ao Docker Hub, espelhe a imagem e ajuste |
| `postgres.storage.size` / `storageClassName` | `10Gi` / padrão do cluster | |
| `postgres.resources` | 100m/256Mi → 1 CPU/1Gi | |
| `postgres.user`, `postgres.database` | `openaiops` | |
| `postgres.password` | *(obrigatório com banco embutido)* | Exigida, a menos que `secrets.existingSecret` (ou `generateForTesting`, só local) |
| `externalDatabase.existingSecret` ou `.url` | vazio | Com `postgres.enabled=false` |

### Acesso
| Valor | Padrão | Descrição |
|---|---|---|
| `ingress.enabled` | `false` | |
| `ingress.className`, `ingress.host` | vazio | Host é obrigatório se habilitado |
| `ingress.annotations` | `{}` | Timeouts, limites, allowlist... (dependem do seu controller) |
| `ingress.tls.enabled`, `ingress.tls.secretName` | `false`, vazio | |
| `ingress.hooks.*` | desligado | Ingress separado só para `/api/hooks` (alertas) |

### Segurança e cluster
| Valor | Padrão | Descrição |
|---|---|---|
| `secrets.existingSecret` | vazio | **Recomendado.** Seu Secret (External Secrets, Sealed Secrets...) com `SECRET_KEY` e, com banco embutido, `POSTGRES_PASSWORD` e `DATABASE_URL` |
| `secrets.secretKey` | vazio | Alternativa: chave-mestra explícita (`openssl rand -base64 48`) |
| `secrets.generateForTesting` | `false` | **Só uso local**: gera a chave na renderização. Não serve para GitOps nem upgrade |
| `rbac.readOnly` | `false` | ClusterRole **somente leitura** (sem `secrets`) para investigar o próprio cluster. Só é criado junto com o ServiceAccount do chart (`serviceAccount.create=true`, o padrão) |
| `rbac.readRules` | lista de leitura | Regras do ClusterRole (`get`, `list`, `watch`). É a mesma lista do botão "Gerar acesso"; inclui os tipos lidos pela **Topologia** (Ingress, HPA, Jobs, CronJobs, PVC, PV, Endpoints, EndpointSlices, NetworkPolicy) |
| `serviceAccount.create`, `.annotations` | `true`, `{}` | Anotações úteis para IRSA/Workload Identity |
| `networkPolicy.enabled` | `false` | Entrada e saída do backend e do frontend; isola o banco (exige CNI com suporte). Veja [Rede](#rede-networkpolicy) |
| `networkPolicy.ingressControllerNamespace` | vazio | Namespace do seu ingress controller (sem ele o ingress não alcança backend nem frontend) |
| `networkPolicy.egress.mode` | `open-internet` | `open-internet` ou `strict` |
| `networkPolicy.egress.clusterApi.cidrs` / `.ports` | `[]` / `[443, 6443]` | IP do API server; **obrigatório** com `rbac.readOnly=true` |
| `networkPolicy.egress.allow` | `[]` | Destinos extras por CIDR: `[{cidr, ports, except}]` |
| `networkPolicy.egress.extraExcept` | `[]` | CIDRs a mais para excluir do `open-internet` |
| `networkPolicy.egress.dns.namespace` | `kube-system` | Namespace do DNS do cluster |
| `networkPolicy.egress.dns.cidrs` | `[]` | IPs extras de DNS (porta 53 UDP/TCP) para backend e frontend. **Obrigatório com NodeLocal DNSCache**: `["169.254.20.10/32"]` |
| `networkPolicy.ingress.extraFrom` | `[]` | Outros pares autorizados a falar com backend e frontend |
| `nodeSelector`, `tolerations`, `affinity` | vazio | Agendamento |

---

## 6. Funcionalidades opt-in

Nada abaixo vem ligado. Você escolhe o que usar.

| Funcionalidade | Como ligar | Observação |
|---|---|---|
| **Banco externo** | `postgres.enabled=false` + `externalDatabase.*` | Em vez do Postgres no cluster |
| **Ingress e HTTPS** | `ingress.enabled=true`, `ingress.host`, `ingress.tls.*` | Reaproveita o seu ingress controller |
| **Investigar o próprio cluster** | `rbac.readOnly=true` | Só leitura e sem `secrets`. Cadastre-o em **Clusters** com conexão `in_cluster` |
| **Outros clusters** | Na tela **Clusters** | kubeconfig ou ServiceAccount, cadastrados na interface |
| **Receber alertas** (Datadog, New Relic, Alertmanager...) | Tela **Integrações** → "Hook de alertas" | Opcional: `ingress.hooks.*` expõe só `/api/hooks` |
| **Login único (SSO/OIDC)** | Tela **Plataforma → SSO** (só admin) | Qualquer provedor OIDC; veja abaixo |
| **Conectar GitHub, Bitbucket e Slack por OAuth** | Tela **Integrações** (só admin cadastra o app) | Exige `backend.publicUrl` em HTTPS; veja [Conexão por OAuth](#conexão-por-oauth-integrações) |
| **Modelos de IA** | Tela **Modelos** | Escolha o provedor; a chave é guardada cifrada |
| **Isolamento de rede** | `networkPolicy.enabled=true` | Exige CNI com suporte; veja [Rede](#rede-networkpolicy) |
| **Segredos gerenciados por você** | `secrets.existingSecret` | Obrigatório (ou `secrets.secretKey`) desde a 0.5.0 |
| **Logs em texto** | `backend.logging.format=text` | O padrão é JSON para o agente de logs |
| **Mais cuidado com custo** | `ALERT_WORKERS`, `MAX_AGENT_STEPS` em `backend.env` | Cada alerta aceito inicia uma investigação com o modelo |

---

## Segredos
- `SECRET_KEY` (chave-mestra que cifra as credenciais guardadas) e a senha do Postgres **nunca são geradas em tempo de renderização**: `lookup` é vazio em `helm template`, Argo CD e Flux, e uma chave nova a cada renderização tornaria ilegíveis os segredos já cifrados. Informe **uma** destas fontes (sem nenhuma, a renderização falha dizendo quais):
  1. `secrets.existingSecret`: o nome de um Secret seu com `SECRET_KEY` e, com banco embutido, `POSTGRES_PASSWORD` e `DATABASE_URL` (o chart não cria Secret nesse caso). É o caminho recomendado.
  2. Valores explícitos: `secrets.secretKey` e `postgres.password` (ficam no values; em GitOps prefira a opção 1).
  - `secrets.generateForTesting=true` mantém o conforto do `helm install` local, **só para uso local**: a chave muda a cada renderização.
- Com a mesma entrada, duas renderizações produzem exatamente o mesmo Secret (`helm template` duas vezes e `diff`).
- O Secret criado pelo chart tem `helm.sh/resource-policy: keep` (sobrevive ao `uninstall` e à troca para `existingSecret`).
- **Guarde a `SECRET_KEY`** em local seguro:
  ```bash
  kubectl -n aiops get secret aiops-openaiops-secrets -o jsonpath='{.data.SECRET_KEY}' | base64 -d
  ```
  Para trocá-la: `python -m app.cli rotate-key` no pod do backend.
- **Migração de quem veio da 0.4.x:** veja o aviso em [Atualizar e desinstalar](#atualizar-e-desinstalar).
- Segredos cadastrados na interface (chaves de modelos, kubeconfigs, `client_secret` do SSO) são cifrados com essa chave e **nunca voltam** em respostas, exportações, logs nem auditoria.

## Rede (NetworkPolicy)
Com `networkPolicy.enabled=true` (exige CNI com suporte, como Calico ou Cilium) o chart cria políticas para o banco, o backend e o frontend:
- **Banco:** só aceita o backend na 5432 e não inicia conexões.
- **Backend, entrada:** só o próprio release (o frontend) e o ingress controller (`networkPolicy.ingressControllerNamespace`, que também serve o ingress de hooks). Outros pares: `networkPolicy.ingress.extraFrom`.
- **Frontend, entrada:** o ingress controller e o próprio release. **Saída:** só DNS e o backend (não restringida se `frontend.backendUrl` aponta para outro destino).
- **Backend, saída**, por `networkPolicy.egress.mode`:
  - `open-internet` (padrão): DNS, banco embutido, API do cluster e **a internet pública**, com as faixas privadas (RFC 1918, CGNAT `100.64.0.0/10`, `fc00::/7`), link-local (`169.254.0.0/16`, que cobre o metadado de AWS, GCP e outros), o WireServer do Azure (`168.63.129.16/32`), faixas reservadas/multicast e NAT64/6to4 **fora**. Todas as portas ficam abertas para a internet pública; restrinja por `networkPolicy.egress.mode=strict` se precisar. Bloqueia o pior do SSRF sem exigir CIDR por provedor. `secrets.generateForTesting` falha em `helm upgrade` (trocaria a chave a cada upgrade). A guarda de SSRF do backend continua sendo a defesa de aplicação; a política é defesa em profundidade.
  - `strict`: só DNS, banco, API do cluster e o que estiver em `networkPolicy.egress.allow` (por CIDR).
- **DNS com NodeLocal DNSCache:** nesse cluster o pod consulta o resolvedor local do nó (por padrão `169.254.20.10`), que não é pod do namespace do DNS e está na faixa link-local `169.254.0.0/16` excluída do `open-internet`. Sem liberar esse IP a resolução de nomes falha (backend e frontend). Informe `networkPolicy.egress.dns.cidrs=["169.254.20.10/32"]` (porta 53 UDP e TCP, nos dois componentes). Padrão vazio: nada muda.
- **Destinos privados** (LLM local como Ollama, Prometheus ou Datadog internos, banco externo, cluster privado) **ficam bloqueados no `open-internet`**: libere-os em `networkPolicy.egress.allow`, por exemplo `[{ cidr: "10.9.0.5/32", ports: [5432] }]`. Vale nos dois modos.
- **API do cluster** (`rbac.readOnly=true`): o IP do API server costuma ser privado e por isso precisa ser informado em `networkPolicy.egress.clusterApi.cidrs` (a renderização falha sem ele). Descubra com `kubectl get endpoints kubernetes -n default`.
- **Limitação:** NetworkPolicy não filtra por nome DNS, então provedores por nome (OpenAI, Anthropic, Datadog, Slack, GitHub, Bitbucket) só podem ser restritos por CIDR, que é frágil para SaaS com IPs rotativos. Para restringir por FQDN use a política do seu CNI (Cilium `toFQDNs`, Calico). Hosts que o produto contata: o provedor de LLM configurado, `github.com` e `api.github.com`, `bitbucket.org` e `api.bitbucket.org`, `slack.com` (estes, tanto para ler quanto para o OAuth das integrações), a API do Datadog do seu site, o Prometheus cadastrado e os API servers dos clusters cadastrados.
- A política vem **desligada** por padrão.

## Acesso ao cluster
Por padrão o pod **não** recebe token do Kubernetes. Com `rbac.readOnly=true` cria-se um ClusterRole somente leitura (sem `secrets`). Ações de escrita nunca são concedidas pelo chart: usam um token separado, que você cadastra na tela **Clusters**, e cada ação exige aprovação de uma pessoa.

**Tipos lidos (somente `get`, `list`, `watch`)**: pods (e `pods/log`), events, nodes, namespaces, services, configmaps, PVC, PV e endpoints (grupo core); deployments, statefulsets, daemonsets e replicasets (`apps`); ingresses e networkpolicies (`networking.k8s.io`); horizontalpodautoscalers (`autoscaling`); jobs e cronjobs (`batch`); endpointslices (`discovery.k8s.io`). Nunca `secrets`, `*` nem verbos de escrita. A lista vive em `rbac.readRules` e é a mesma de `READ_RULES` no backend (um teste de contrato compara as duas).

**Reaplicar após atualizar**: quem já usava `rbac.readOnly=true` recebe as permissões novas com `helm upgrade`. Quem conectou clusters com o manifesto do botão **Gerar acesso** deve gerar o manifesto de novo e rodar `kubectl apply -f -`. Sem as permissões novas a **Topologia** continua funcionando, mas mostra um aviso por tipo sem permissão e marca os nós dependentes como "não verificado".

## Receber alertas
O hook é criado na tela **Integrações** (tipo "Hook de alertas"). A ferramenta de monitoramento envia o alerta a `POST /api/hooks/<chave>` com o segredo do hook, e a investigação começa sozinha.

- Se a interface é privada mas a ferramenta precisa alcançar a plataforma, exponha **só** `/api/hooks` em outro host:
  ```bash
  --set ingress.hooks.enabled=true --set ingress.hooks.className=nginx --set ingress.hooks.host=hooks.exemplo.com \
  --set ingress.hooks.tls.enabled=true --set ingress.hooks.tls.secretName=hooks-tls
  ```
  Restrinja por IP em `ingress.hooks.annotations` (a sintaxe depende do seu controller). Exemplo para o ingress-nginx:
  ```yaml
  ingress:
    hooks:
      annotations:
        nginx.ingress.kubernetes.io/whitelist-source-range: "203.0.113.0/24"   # IPs de saída da ferramenta
        nginx.ingress.kubernetes.io/limit-rps: "5"
        nginx.ingress.kubernetes.io/proxy-body-size: "256k"
        nginx.ingress.kubernetes.io/proxy-read-timeout: "15"
  ```
- O atraso por tentativas erradas vale por hook e por endereço. Atrás de proxy ou balanceador, o backend vê o IP do proxy e todos os remetentes dividem o mesmo contador: por isso restrinja por IP na borda. **Não** configure `--forwarded-allow-ips=*` no uvicorn: o `X-Forwarded-For` passaria a ser forjável.
- A tela mostra a URL do hook com o endereço pelo qual você está acessando a plataforma. Se os hooks usam outro host, troque o host na URL copiada.

## Logs
O backend escreve **uma linha JSON por evento no stdout**, que o agente de logs do cluster (Datadog Agent, Fluent Bit, CloudWatch...) coleta sem configuração extra. Campos: `timestamp` (UTC), `level`, `logger`, `message`, `request_id`, `user` (no evento de acesso, quando há sessão) e, nos acessos, `method`, `path`, `status` e `duration_ms`.
- Nível e formato: `backend.logging.level` e `backend.logging.format`. Valor inválido impede o pod de subir, com o nome da variável no erro.
- Cada requisição tem um `request_id`, também devolvido em `X-Request-ID`. As investigações disparadas por alerta saem com `request_id` = `alert:<id do alerta>`.
- O log de acesso não grava query string, corpo, cookies nem cabeçalhos, e a chave do hook aparece mascarada (`/api/hooks/[REDACTED]`). Segredos são redigidos em todos os campos. Os probes de saúde só aparecem com `DEBUG`.
- A auditoria é outra coisa: fica numa tabela do banco, visível na tela **Auditoria**.

## Login único (SSO)
Configurado na própria interface, em **Plataforma → SSO** (só administradores), com qualquer provedor OpenID Connect (Google, Microsoft Entra ID, Okta, Keycloak...). Nada de provedor vem fixo no chart.
1. Defina `backend.publicUrl` se o endereço de acesso não for o padrão. A URL de retorno a cadastrar no provedor é `<publicUrl>/api/auth/sso/callback` (a tela mostra o valor exato).
2. No provedor, crie um aplicativo web com essa URL de retorno.
3. Na tela: informe o emissor, o `client_id`, o `client_secret` e os domínios de e-mail permitidos. Salve, use **Testar configuração** e ative.
4. Sem grupos mapeados, todos entram como `viewer`; mapeie um grupo para `admin` na própria tela.

- Google não envia grupos; no Microsoft Entra ID ative o claim `groups` (vem o ID do grupo); no Okta e no Keycloak adicione o claim `groups` ao token de ID.
- Exige `email_verified` verdadeiro e domínio na lista permitida (lista vazia nega todos).
- A conta criada no primeiro acesso é a **conta de emergência**: continua entrando por senha mesmo com o login local restrito. Se ninguém conseguir entrar, no pod do backend: `python -m app.cli sso-disable` desativa o SSO e devolve o login local.

## Conexão por OAuth (Integrações)
Em vez de colar token, a integração de **GitHub**, **Bitbucket Cloud** ou **Slack** (bot) pode ser conectada por OAuth: o admin cadastra o app do provedor na tela **Integrações** e cada pessoa (ou uma conta de serviço) clica em **Conectar**. Sempre somente leitura; os escopos são fixos no código. Nada de provedor ou segredo vem no chart: `client_id` e `client_secret` ficam na interface, cifrados com a `SECRET_KEY`, e **nunca voltam** em respostas, logs nem auditoria. Atlassian (Jira/Confluence) não faz parte desta entrega.
1. **`backend.publicUrl` é obrigatória e em HTTPS** (o OAuth não habilita o app sem ela; `http` só vale em `localhost`). Vazia, vale `https://<ingress.host>` quando `ingress.tls.enabled=true`; com TLS terminado no balanceador defina `backend.publicUrl=https://...`. O backend nunca usa o cabeçalho `Host` para montar o retorno.
2. **Redirect URI** a cadastrar em cada provedor, letra por letra (a tela mostra o valor exato, com botão de copiar):

   | Provedor | Redirect URI | Escopos/permissões mínimos (leitura) |
   |---|---|---|
   | GitHub (**GitHub App**, não OAuth App) | `<publicUrl>/api/oauth/github/callback` | Permissões do app: `Metadata`, `Contents`, `Pull requests` (read-only); manter ligada a expiração dos tokens de usuário (8 h); instalar o app nos repositórios que o agente pode ler |
   | Bitbucket Cloud (consumidor OAuth) | `<publicUrl>/api/oauth/bitbucket/callback` | Marcar no consumidor: `Account: Read`, `Repositories: Read`, `Pull requests: Read`. Nunca Write, Admin nem Webhooks |
   | Slack (instalação do bot) | `<publicUrl>/api/oauth/slack/callback` (HTTPS obrigatório) | Bot: `chat:write` e, só para ler canais, `channels:history` e `groups:history` |

3. O ingress precisa levar `/api/oauth/<provedor>/callback` ao backend pelo mesmo host (o `/api` já vai ao backend). O retorno é uma navegação do navegador, sem cookie de sessão; por isso o callback é a única rota pública do OAuth e só grava um código cifrado de uso único: quem conclui a conexão é a própria sessão do usuário.
4. Com `networkPolicy.enabled`, o backend precisa alcançar `github.com`, `api.github.com`, `bitbucket.org`, `api.bitbucket.org` e `slack.com` (a guarda de SSRF do backend também só aceita esses endereços fixos). Veja [Rede](#rede-networkpolicy).
5. **Reconectar e revogar:** o estado "precisa reconectar" (refresh recusado, autorização removida no provedor ou 401) pede **Reconectar** em Integrações; o usuário revoga a própria conexão e o admin revoga qualquer uma (só revoga, não lê token). Revogar apaga os tokens locais e pede a revogação ao provedor: no GitHub remove a autorização inteira da pessoa para o app; no Bitbucket não há revogação pela API, remova a autorização também lá. Trocar a `SECRET_KEY` (`rotate-key`) mantém as conexões.
6. O token colado de antes não é apagado ao ligar OAuth (permite voltar); o admin o remove na tela. Datadog e Prometheus seguem só com chave.

Passo a passo completo por provedor, diagnóstico e o roteiro de aceite manual: `docs/runbooks/oauth-integracoes.md` do repositório da aplicação. A tela de Integrações é igual em qualquer instalação; o chart só precisa do `publicUrl` correto.

---

## 7. Publicar este chart no seu GitHub

Há dois jeitos de oferecer o chart a quem for instalar.

### Opção 1: repositório Helm no GitHub Pages (`helm repo add`)
O repositório `https://github.com/danield2dan2/openaiops-chart` guarda o código do chart na raiz e o repositório Helm (pacote + índice) na pasta `docs/`, que o GitHub Pages serve.

**Uma vez:** crie o repositório `openaiops-chart` no GitHub, suba o conteúdo desta pasta e ative o Pages em *Settings → Pages → Branch: `main`, pasta `/docs`*. O endereço fica `https://danield2dan2.github.io/openaiops-chart` — a raiz mostra uma página de apresentação (`docs/index.html`) com instruções de instalação e links; o Helm ignora esse arquivo.

**A cada versão nova:**
```bash
# 1) aumente version (e appVersion) em Chart.yaml, depois empacote para docs/
helm package . -d docs
# 2) atualize o índice mantendo as versões antigas
helm repo index docs --url https://danield2dan2.github.io/openaiops-chart --merge docs/index.yaml
# 3) git add docs && git commit && git push
```
(Na primeira versão não existe `docs/index.yaml`: rode o `helm repo index` sem o `--merge`.)

**Quem for usar:**
```bash
helm repo add openaiops https://danield2dan2.github.io/openaiops-chart
helm repo update
helm search repo openaiops            # confira a versão
helm install aiops openaiops/openaiops -n aiops --create-namespace -f meus-valores.yaml
```
Para automatizar os passos 1 e 2 a cada push, existe a ação [`helm/chart-releaser-action`](https://github.com/helm/chart-releaser-action).

### Opção 2: OCI no GitHub Container Registry (sem Pages)
```bash
helm package .
echo $GITHUB_TOKEN | helm registry login ghcr.io -u danield2dan2 --password-stdin
helm push openaiops-0.6.1.tgz oci://ghcr.io/danield2dan2/charts
```
Quem for usar (não precisa de `helm repo add`):
```bash
helm install aiops oci://ghcr.io/danield2dan2/charts/openaiops --version 0.6.1 -n aiops --create-namespace -f meus-valores.yaml
```
Deixe o pacote **público** em *Package settings* para quem não tem login.

### Antes de publicar
- Confirme que o repositório se chama `openaiops-chart` (se tiver outro nome, ajuste a URL do Pages no README e no `helm repo index`).
- As imagens públicas já estão no Docker Hub (`danielalmeida2019/openaiops-backend` e `openaiops-frontend`, tags `0.6.0` e `latest`) e são o padrão em `values.yaml`.
- Defina uma licença (arquivo `LICENSE`) e confira que nenhum dado seu ou da sua empresa ficou nos exemplos.

---

## 8. Solução de problemas

| Sintoma | Causa provável | O que fazer |
|---|---|---|
| Pod `ImagePullBackOff` | Registry inacessível ou privado | Confira `image.*.repository`/`tag` e `imagePullSecrets` |
| PVC do Postgres `Pending` | Sem StorageClass padrão | `postgres.storage.storageClassName=...` |
| Backend reinicia 1 ou 2 vezes na primeira subida | O Postgres ainda não estava pronto | Normal; estabiliza sozinho |
| Tela de login com "Failed to fetch" | Imagem do frontend construída com `NEXT_PUBLIC_API_URL` apontando para outro endereço | Use o frontend padrão (mesma origem) |
| Login falha com "origem não permitida" | O endereço aberto no navegador (ex.: `localhost:8080`) não é o `backend.publicUrl` | `--set backend.publicUrl=http://localhost:8080` (o mesmo endereço da barra do navegador) |
| `502 Não foi possível alcançar o backend` | `BACKEND_URL` errado ou backend fora do ar | `kubectl get pods`; confira `frontend.backendUrl` |
| Login "funciona" mas a sessão cai logo | `secureCookies=true` sem HTTPS (ou o contrário) | Acesso por HTTP exige `backend.secureCookies=false` |
| SSO volta com erro genérico | URL de retorno diferente da cadastrada no provedor | Confira `backend.publicUrl` e o valor mostrado na tela |
| Não dá para habilitar o app OAuth, ou o provedor diz "redirect_uri mismatch" | `backend.publicUrl` vazia ou sem HTTPS, ou o redirect cadastrado difere de `<publicUrl>/api/oauth/<provedor>/callback` | Defina `backend.publicUrl` em HTTPS e copie o valor exato mostrado na tela |
| Chat é cortado no meio | Timeout curto no Ingress | Aumente os timeouts (seção 4C) |
| `helm upgrade`/`install` falha com "chave-mestra ausente" | Desde a 0.5.0 o chart não gera a chave | Informe `secrets.existingSecret` (ou `secrets.secretKey`); veja [Atualizar](#atualizar-e-desinstalar) |
| Renderização falha com "backend.replicas maior que 1" | O estado em memória não é compartilhado | Use `backend.replicas=1` |
| Backend não fica `Ready` (readiness em `/api/ready` falha) | Banco inalcançável ou migração em andamento/falha | `kubectl logs deploy/<release>-openaiops-backend`: procure `migration.failed revision=...`; `python -m app.cli db-version` no pod mostra a versão do esquema |
| Pod reiniciando por falha de migração | Uma migração falhou (o processo sai de propósito) | Veja o log (nome da revisão, sem segredos); restaure o `pg_dump` se necessário |
| Backend não alcança LLM/Prometheus/banco com `networkPolicy.enabled` | Destino privado fora do `open-internet`, ou em `strict` sem estar na lista | Inclua o CIDR em `networkPolicy.egress.allow` |

## Verificar o chart localmente
Sem cluster (só `helm lint` e `helm template`). Troque `r/b` e `r/f` pelos seus repositórios; o resto são valores de exemplo:
```bash
B="--set image.backend.repository=r/b --set image.frontend.repository=r/f"
K="--set secrets.secretKey=K --set postgres.password=P"
helm lint . $B $K
for f in examples/*.yaml; do helm lint . -f "$f" $B; helm template t . -f "$f" $B >/dev/null; done
helm template t . $B 2>&1 | head -1                                   # sem chave: falha com mensagem clara
helm template t . $B $K > a.yaml; helm template t . $B $K > b.yaml; diff a.yaml b.yaml && echo "determinístico"
helm template t . $B $K --set backend.replicas=2                      # deve falhar
helm template t . $B $K --set postgres.image.digest=sha256:abc | grep pgvector   # usa o digest, não a tag
helm template t . $B $K --set networkPolicy.enabled=true --set networkPolicy.ingressControllerNamespace=ingress-nginx
helm template t . $B $K --set networkPolicy.enabled=true --set networkPolicy.egress.mode=strict
```

## Limites
- **Backend em 1 réplica** (`Recreate`): o semáforo e o cache da topologia, o dispatcher do Slack, o atraso de login e a fila de alertas guardam estado em memória. `backend.replicas` maior que 1 **faz a renderização falhar**; o valor continua existindo para ser liberado quando houver estado compartilhado. O frontend não tem estado e pode ter mais réplicas.
- **Sem rotina de backup** do Postgres embutido nesta versão: faça `pg_dump` antes de adotar um banco existente e de cada upgrade.
- O Ingress só encaminha `/api` ao backend; a documentação interativa da API e o resto ficam fora.
- Atrás de proxy, o backend vê o IP do proxy: o limite de iniciações de SSO (30 por minuto) é compartilhado.
- Recursos padrão: backend 100m/192Mi (limite 1 CPU/512Mi), frontend 50m/96Mi (300m/256Mi), Postgres 100m/256Mi (1 CPU/1Gi).

## O que foi verificado
- `helm lint` e `helm template` nos cenários: Postgres em pod, banco externo (Secret e URL), Ingress com TLS, Ingress de hooks, NetworkPolicy, Secret próprio e as falhas intencionais de valores obrigatórios.
- Instalação real em um cluster EKS de desenvolvimento (Postgres em pod, acesso por port-forward) e atualização por `helm upgrade`.
- Imagens executadas com as restrições do chart (não-root, filesystem somente leitura) contra um Postgres 16 real: criação do administrador, login, hook e alertas.

**Não verificado:** Ingress e domínio reais (só renderização de `helm template`), conversa longa do chat atravessando o proxy do frontend, SSO com um provedor real, OAuth das integrações com GitHub, Bitbucket e Slack reais (só provedor falso; roteiro de aceite pendente), o acesso do pod a bancos gerenciados e à internet (modelos de IA, Datadog, Slack) e a imagem do Postgres puxada do Docker Hub em clusters restritos.
