# Azure infrastructure for `bank-agent-azure/`

`main.bicep` provisions everything the app needs in one resource group:

| Resource | Purpose |
|---|---|
| Log Analytics workspace + **Application Insights** | Central logs, traces, metrics, live metrics |
| **Key Vault** (RBAC mode) | All secrets: Foundry API key, Postgres password, connection strings |
| **Storage Account** + `bank-artifacts` container | User uploads (`uploads/…`) and TTS audio (`audio/…`), private container |
| **Azure AI Foundry** (`AIServices`) + 4 deployments | Chat `gpt-4.1`, embeddings `text-embedding-3-small`, TTS `gpt-4o-mini-tts`, STT `gpt-4o-mini-transcribe` |
| **Azure AI Search** | Vector store for the RAG pipeline (`bank-knowledge` index) |
| **PostgreSQL Flexible Server** | Chat memory + conversation/document metadata (replaces local H2) |
| **Azure Cache for Redis** | Production rate limiting / session cache (replaces in-memory) |
| **Service Bus** + `bank-jobs` queue | Durable async job processing (replaces the in-memory scheduler) |
| **Container Apps environment** + 2 apps | `ca-bank-app` (public ingress, port 8195) and `ca-bank-mcp` (internal, port 8196) |
| **User-assigned managed identity** | Single identity for the app; granted Key Vault Secrets User, Storage Blob Data Contributor, Cognitive Services OpenAI User, Search Index Data Contributor, Service Bus sender/receiver |

## Deploy

```bash
# 1. Resource group + infra
az group create -n rg-bank-agent-azure -l westeurope
az deployment group create -g rg-bank-agent-azure -f infra/main.bicep -p infra/main.parameters.json

# 2. Register the Entra ID app (once per tenant) and get tenant/client ids
az ad app create --display-name bank-agent-azure-api \
  --sign-in-audience AzureADMyOrg \
  --app-roles '[{"allowedMemberTypes":["User"],"displayName":"BankCustomer","id":"11111111-1111-1111-1111-111111111111","isEnabled":true,"value":"BankCustomer"},{"allowedMemberTypes":["User"],"displayName":"BankAdmin","id":"22222222-2222-2222-2222-222222222222","isEnabled":true,"value":"BankAdmin"}]'
# Expose the API + a SPA redirect for the web UI:
#   az ad app update --id <appId> --web-redirect-uris https://<containerAppFqdn>/ \
#     --enable-id-token-issuance
# Assign users to the app roles in Entra ID > Enterprise applications.

# 3. Store secrets in Key Vault (the managed identity already has Secrets User via
#    the bicep role assignment; for writing use your own admin role)
KV=<keyVaultName from outputs>
az keyvault secret set --vault-name $KV --name AZURE-OPENAI-API-KEY --value <foundry-key>
az keyvault secret set --vault-name $KV --name AZURE-POSTGRES-USER   --value bankadmin
az keyvault secret set --vault-name $KV --name AZURE-POSTGRES-PASSWORD --value <strong-password>
# The app reads every secret as an env-style property, e.g. AZURE-OPENAI-API-KEY -> AZURE_OPENAI_API_KEY.

# 4. Build and push the container image
cd bank-agent-azure
mvn -q -DskipTests package
az acr login -n <acr>   # or docker login ghcr.io
docker build -t <acr>.azurecr.io/bank-agent-azure:latest -f Dockerfile .
docker push <acr>.azurecr.io/bank-agent-azure:latest
# (add a Dockerfile based on eclipse-temurin:21-jre with the boot jar)

# 5. Redeploy the container apps with the image
az containerapp update -n ca-bank-app-dev -g rg-bank-agent-azure --image <image>
az containerapp update -n ca-bank-mcp-dev -g rg-bank-agent-azure --image <image>
```

## Additional services that make this production-ready

Already included above: App Insights + Log Analytics, Key Vault, Storage, AI Foundry,
AI Search, PostgreSQL, Redis, Service Bus, Container Apps, managed identity.

Recommended on top, depending on requirements:

| Service | Why |
|---|---|
| **Azure API Management** | Single public entry point in front of Container Apps: TLS, throttling/quotas per client, request validation, IP filtering, response caching |
| **Private Endpoints** (Key Vault, Storage, AI Search, Postgres, Service Bus, Redis) | Remove public network access entirely; all traffic stays on the VNet |
| **Azure Front Door / CDN** | Serve the static UI globally with WAF (OWASP rules) and DDoS protection Standard |
| **Azure AI Content Safety** | Screen user prompts and model output (prompt-injection / jailbreak detection, PII redaction) — complements the in-code prompt-injection defences |
| **Event Grid** | Blob-created events on `bank-artifacts/uploads` trigger serverless re-indexing instead of indexing at upload time |
| **Azure Monitor alerts + Action Groups** | Alert on 5xx rate, latency, Service Bus dead-letter depth, Key Vault access anomalies |
| **Microsoft Defender for Cloud** | Continuous posture management + threat protection for the resources above |
| **Azure Container Registry** + GitHub Actions/Azure DevOps pipeline | Immutable image builds, vulnerability scanning, automated deploy to Container Apps |
| **Azure Policy** | Enforce e.g. "no public network access", TLS 1.2+, soft-delete on Key Vault across the subscription |
| **Cosmos DB (NoSQL)** | Alternative to PostgreSQL if you need global multi-region writes for chat memory |
| **Blob lifecycle management + immutability (WORM)** | Cheaper storage tiers for old uploads/audio; legal hold / tamper-proof statements |
| **Temporal Server on Container Apps** | Durable transfer workflows at scale (the app already supports `TEMPORAL_TARGET`) |

## Security notes

- Managed identity everywhere; no secrets in code, config, images or env vars (Key Vault + `DefaultAzureCredential`).
- Entra ID app roles (`BankCustomer`, `BankAdmin`) map to `ROLE_*` authorities; enforce with `@PreAuthorize` on sensitive endpoints.
- Flip `publicNetworkAccess`/`disableLocalAuth` flags in `main.bicep` to `Disabled`/`true` once private endpoints are in place.
