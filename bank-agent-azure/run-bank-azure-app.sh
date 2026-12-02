#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

port="${BANK_PORT:-8195}"
if command -v lsof >/dev/null 2>&1 && lsof -iTCP:"$port" -sTCP:LISTEN -n -P >/dev/null 2>&1; then
    echo "Port $port is already in use. Stop the other bank app instance first." >&2
    exit 1
fi

provider="${AI_PROVIDER:-deeprelay}"
if [[ "$provider" == "azure" || "${SPRING_PROFILES_ACTIVE:-}" == *azure* ]]; then
    provider="azure"
    # Full Azure stack (Entra ID, Key Vault, Blob Storage, AI Search, Postgres,
    # Application Insights) is enabled by the azure profile. Locally you can run it
    # against real Azure resources by exporting the AZURE_* variables; secrets can
    # come from Key Vault when AZURE_KEY_VAULT_NAME + BANK_KEYVAULT_ENABLED=true.
    if [[ -z "${AZURE_OPENAI_API_KEY:-}" || -z "${AZURE_OPENAI_ENDPOINT:-}" ]]; then
        echo "AI_PROVIDER=azure requires AZURE_OPENAI_ENDPOINT and AZURE_OPENAI_API_KEY" >&2
        echo "(or store AZURE-OPENAI-API-KEY in Key Vault and set AZURE_KEY_VAULT_NAME)." >&2
        exit 1
    fi
    if [[ "${BANK_VOICE_ENABLED:-false}" == "true" ]]; then
        echo "Voice enabled: make sure ${AZURE_STT_DEPLOYMENT:-gpt-4o-mini-transcribe} and ${AZURE_TTS_DEPLOYMENT:-gpt-4o-mini-tts} are deployed in Azure AI Foundry."
    fi
elif [[ -z "${DEEPRELAY_API_KEY:-}" ]]; then
    echo "DEEPRELAY_API_KEY is not set. Export your model API key before starting the bank app." >&2
    exit 1
fi

echo "Starting bank-agent-azure app + UI on http://localhost:$port (provider: $provider)"
echo "Keep this terminal open. Start the MCP server in another terminal first."
exec mvn spring-boot:run
