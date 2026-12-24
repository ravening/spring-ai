# Spring AI Bank on Azure (`bank-agent-azure/`)

The same **multi-agent banking assistant** as [`../bank-agent`](../bank-agent/README.md) —
router → domain agents → writer → critic, per-customer conversation memory, scoped RAG
uploads, voice chat, async runs and a separate MCP server — but **entirely hosted in
Azure** and production-ready:

| Concern | Azure service | Where it is wired |
|---|---|---|
| Chat / agent models | **Azure AI Foundry** (Azure OpenAI deployments) | `application-azure.yml` (`AZURE_OPENAI_ENDPOINT`, `AZURE_CHAT_DEPLOYMENT`) |
| Text-to-speech | **Azure AI Foundry** `gpt-4o-mini-tts` | `bank.voice.*` + `VoiceConfig` (azure mode) |
| Speech-to-text | **Azure AI Foundry** `gpt-4o-mini-transcribe` | `bank.voice.*` + `VoiceConfig` (azure mode) |
| RAG embeddings + vector store | **Azure AI Foundry** `text-embedding-3-small` + **Azure AI Search** | `bank.rag.vector-store=azure-search`, `KnowledgeConfig` |
| Logging / tracing / metrics | **Application Insights** (Azure Monitor OTel distro) | `AppInsightsConfig` + `APPLICATIONINSIGHTS_CONNECTION_STRING` |
| Authentication + RBAC | **Microsoft Entra ID** (OAuth2 resource server, app roles → `ROLE_*`) | `EntraIdSecurityConfig`, `spring.security.oauth2.resourceserver.jwt` |
| Secrets, keys, certificates | **Azure Key Vault** (loaded at startup via managed identity) | `KeyVaultSecretsEnvironmentPostProcessor` |
| User uploads + voice audio | **Azure Storage Account** (private `bank-artifacts` container) | `BlobArtifactStore` (`bank.storage.type=blob`) |
| Chat memory + metadata | **Azure PostgreSQL Flexible Server** | `spring.datasource` in `application-azure.yml` |
| Hosting | **Azure Container Apps** (app + internal MCP server) | `infra/main.bicep` |
| Rate limiting / sessions | **Azure Cache for Redis** (recommended) | provisioned in `infra/main.bicep` |
| Async jobs | **Azure Service Bus** `bank-jobs` queue (recommended) | provisioned in `infra/main.bicep` |

Local development still works without Azure: the default profile uses DeepRelay, H2,
local disk and the local JSON vector store, so `mvn verify` runs offline in CI.

## Architecture

```
Browser UI (static/index.html)
   │  REST + JWT (Entra ID access token)  /api/**
   ▼
┌──────────────────────── bank-agent-azure app (Container App, :8195) ────────────────┐
│  Entra ID resource server (JWT, roles → ROLE_*)      App Insights (traces/logs/metrics)│
│  BankChatService (async runs)                        Key Vault → Spring Environment     │
│  BankOrchestrator: router → domain → writer → critic  Blob Storage: uploads/ + audio/   │
│  Memory: PostgreSQL JDBC ChatMemoryRepository        RAG: Azure AI Search + Foundry     │
│                                                      embeddings (azure profile)         │
└───────────────────────────────────────────────────────┬────────────────────────────────┘
                                │ streamable HTTP MCP (internal Container Apps ingress)
                                ▼
┌──────────────────────── bank MCP server (Container App, :8196) ─────────────────────┐
│  BankMcpTools (@McpTool): list_accounts, get_account_balance, list_transactions,     │
│  search_transactions, spending_summary, income_summary, list_cards,                 │
│  get_customer_profile — every tool requires userId and serves only that user's data  │
└───────────────────────────────────────────────────────────────────────────────────────┘
```

## Proactive agent, automated investments, kids accounts and tax reports

Besides the reactive chat agent, the app now runs a **proactive agent** in the
background (`proactive/` package, enabled via `bank.proactive.enabled`). It analyzes
every customer on a schedule and **always stores** the results in `proactive_insights`
(visible in the app under *Insights* and via `GET /api/proactive/insights`); push/inbox
notifications per category can be muted in Settings or via `PUT /api/proactive/preferences`
— muted categories are still analyzed and stored.

Analyses: daily spending check, daily upcoming-payments/balance projection, daily
investment report, monthly income-vs-spending insight (SIP vs. lumpsum suggestions),
weekly market sector overview, weekly kids compounding plan, a combined weekly spending
digest, a calendar-month category summary, and a previous-calendar-year spending and
investment comparison.

Spending insights use the server-side `TransactionSource` boundary. `BankData` is the
demo adapter and covers the previous calendar year plus current year-to-date; a production
adapter can supply real card transactions without changing the analyzers. Deterministic
merchant/category rules run first, and unresolved merchants can use structured Spring AI
classification only when the user enables AI classification in Settings. AI results are
cached by a hashed merchant/description fingerprint; low-confidence or failed results stay
`UNKNOWN`. Users control their timezone, AI consent, and weekly/monthly/yearly notification
preferences through `GET`/`PUT /api/proactive/settings` and `/api/proactive/preferences`.
Weekly digests cover the previous Monday–Sunday, monthly insights the previous calendar
month, and yearly insights the previous calendar year, all at 09:00 in the user's timezone.
Amounts remain separated by currency. Annual VWCE comparisons are hypothetical illustrations
using demo prices, with January 1 lump-sum and purchase-date investment scenarios; they
exclude fees, taxes, dividends, and currency conversion and are not financial advice.

Automated investments (SIPs): ask the agent *"invest 200 every month in VWCE"* or use the
*Invest* tab. Plans are recurring `invest` jobs (`InvestmentJobExecutor`) that move real
money from a funding account into an investment account (or a custodial kids account)
with idempotent orders; plans can be modified, paused, resumed or cancelled
(`POST /api/invest/plans/{id}/...`). The investment report covers own and kids accounts
(`scope=me|kids|all`).

Kids accounts (`kids/` package, `KITS` accounts): parent-controlled until the child turns
18 (withdrawals blocked before that), with a compound-growth projection endpoint used for
the "how it grows for your kid" chart.

Tax reports (`report/` package): `POST /api/reports/tax?year=&format=csv|pdf&scope=bank|invest|kids|all`
generates a yearly summary file (dependency-free CSV/PDF writer) downloadable from
`GET /api/reports/{id}/download`; the agent can also generate it via the
`generate_tax_report` tool.

## Quick start (local)

```bash
cd bank-agent-azure
export DEEPRELAY_API_KEY=your-key
./run-bank-azure-mcp.sh        # terminal 1: bank MCP server on http://localhost:8196/mcp
./run-bank-azure-app.sh        # terminal 2: bank app + UI on http://localhost:8195
```

Open <http://localhost:8195>, pick a demo customer (alice, bob or carol) and chat.
The REST API is identical to `bank-agent` (see the [bank-agent API summary](../bank-agent/README.md#api-summary)),
so the mobile app (`../bank-agent-mobile`) works unchanged.

## Run against Azure (profile `azure`)

```bash
export AI_PROVIDER=azure
# From Key Vault (managed identity or your az login) — or as env vars:
export AZURE_KEY_VAULT_NAME=<vault>          # BANK_KEYVAULT_ENABLED=true comes from the profile
export AZURE_OPENAI_ENDPOINT=https://<foundry>.openai.azure.com/openai/v1
export AZURE_TENANT_ID=<tenant-guid>
export AZURE_POSTGRES_JDBC_URL=jdbc:postgresql://<pg>.postgres.database.azure.com:5432/bankagent?sslmode=require
export AZURE_STORAGE_ACCOUNT_NAME=<storage>
export AZURE_SEARCH_ENDPOINT=https://<search>.search.windows.net
export BANK_MCP_URL=https://<mcp-container-app-fqdn>
./run-bank-azure-mcp.sh
./run-bank-azure-app.sh
```

With the `azure` profile active: chat/embeddings/TTS/STT go to Azure AI Foundry, RAG
uses Azure AI Search, uploads/audio go to Blob Storage, memory goes to PostgreSQL,
`/api/**` requires an Entra ID token and `APPLICATIONINSIGHTS_CONNECTION_STRING` turns
on Application Insights. Secrets named `AZURE-OPENAI-API-KEY`, `AZURE-POSTGRES-PASSWORD`,
… in Key Vault are automatically exposed as `AZURE_OPENAI_API_KEY`, … properties.

## Deploy to Azure

See [`infra/README.md`](infra/README.md): `infra/main.bicep` provisions Log Analytics +
App Insights, Key Vault, Storage, AI Foundry (+4 model deployments), AI Search,
PostgreSQL, Redis, Service Bus, a Container Apps environment with both apps and a
user-assigned managed identity with all RBAC role assignments. The same README lists
the additional services that make the deployment production-ready (API Management,
private endpoints, Front Door/WAF, Content Safety, Event Grid, Defender for Cloud,
ACR + CI/CD, Azure Policy, lifecycle policies).

```bash
az group create -n rg-bank-agent-azure -l westeurope
az deployment group create -g rg-bank-agent-azure -f infra/main.bicep -p infra/main.parameters.json
mvn -q -DskipTests package && docker build -t <acr>.azurecr.io/bank-agent-azure:latest .
```

## Configuration (env vars, azure profile)

| Property | Notes |
|---|---|
| `AI_PROVIDER` / `SPRING_PROFILES_ACTIVE` | `azure` for the full Azure stack |
| `AZURE_KEY_VAULT_NAME` | Vault whose secrets are loaded into the Environment (managed identity) |
| `AZURE_OPENAI_ENDPOINT`, `AZURE_OPENAI_API_KEY` (or Key Vault secret `AZURE-OPENAI-API-KEY`) | Azure AI Foundry OpenAI-compatible endpoint + key |
| `AZURE_CHAT_DEPLOYMENT`, `AZURE_EMBEDDING_DEPLOYMENT` | Foundry deployment names (default `gpt-4.1`, `text-embedding-3-small`) |
| `AZURE_STT_DEPLOYMENT`, `AZURE_TTS_DEPLOYMENT`, `AZURE_TTS_VOICE` | `gpt-4o-mini-transcribe`, `gpt-4o-mini-tts`, `alloy` |
| `AZURE_TENANT_ID` | Entra ID tenant; JWT issuer/JWKS configured from it |
| `AZURE_POSTGRES_JDBC_URL`, `AZURE_POSTGRES_USER`, `AZURE_POSTGRES_PASSWORD` | PostgreSQL Flexible Server (password recommended from Key Vault) |
| `AZURE_STORAGE_ACCOUNT_NAME`, `AZURE_STORAGE_CONTAINER` | Blob container for uploads/audio (default `bank-artifacts`) |
| `AZURE_SEARCH_ENDPOINT`, `AZURE_SEARCH_INDEX_NAME` | Azure AI Search for the RAG vector store (default index `bank-knowledge`) |
| `APPLICATIONINSIGHTS_CONNECTION_STRING` | Enables the Azure Monitor OTel distro → Application Insights |
| `BANK_MCP_URL` | Internal FQDN of the MCP container app |
| `BANK_PORT` / `BANK_MCP_PORT` | `8195` / `8196` |
| `BANK_PROACTIVE_ENABLED`, `BANK_PROACTIVE_TIMEZONE` | `true`, `UTC`; per-user settings override the default timezone |
| `BANK_PROACTIVE_AI_CLASSIFICATION_ENABLED`, `BANK_PROACTIVE_CLASSIFICATION_MIN_CONFIDENCE` | `true`, `0.75`; each user must also grant AI consent |
| `BANK_PROACTIVE_WEEKLY_MIN_JUNK_COUNT`, `BANK_PROACTIVE_PROJECTION_SYMBOL` | `3`, `VWCE`; demo-only insight configuration |

Local-only toggles (default profile): `BANK_AUTH_ENABLED` (demo tokens),
`BANK_STORAGE_TYPE=local`, `BANK_RAG_VECTOR_STORE=simple`, `BANK_VOICE_ENABLED=false`,
`DEEPRELAY_API_KEY`.

## Security notes

- **Entra ID**: `/api/**` requires a valid tenant JWT; app roles in the `roles` claim
  become `ROLE_*` authorities for `@PreAuthorize` checks; the verified userId comes
  from the token (`bank_user` claim → `preferred_username` → `oid`), never from the
  client body. The demo token interceptor is off in the azure profile.
- **Key Vault + managed identity**: no secret in code, config, image or env var.
- **Private by default in prod**: containers are private, storage container is private,
  and `infra/README.md` shows how to lock everything down with private endpoints.
- Same prompt-injection defence in depth as `bank-agent` (input caps, escaped `<data>`
  wrappers, per-user/per-chat RAG scoping, userId validation on every MCP call).
  Azure AI Content Safety is recommended on top — see `infra/README.md`.

## Build and test

```bash
mvn -q -DskipTests package   # build
mvn test                      # unit tests (run offline, local profile)
./run-bank-azure-mcp.sh       # terminal 1
./run-bank-azure-app.sh       # terminal 2
```
