# Spring AI Bank (`bank-agent/`)

A fully working demo **banking assistant**: a Spring Boot + Spring AI app where
customers chat with a **team of agents** that call a separate **MCP server** for all
bank data, remember the full conversation, and can read **uploaded documents (RAG)**.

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

## Quick start

```bash
cd bank-agent
export DEEPRELAY_API_KEY=your-key
./run-bank-mcp.sh   # terminal 1: bank MCP server on http://localhost:8096/mcp
./run-bank-app.sh   # terminal 2: bank app + UI on http://localhost:8095
```

Azure / Microsoft Foundry alternative:

```bash
cd bank-agent
export AI_PROVIDER=azure
export AZURE_OPENAI_ENDPOINT=https://<resource-name>.openai.azure.com/openai/v1
export AZURE_OPENAI_API_KEY=your-key
export AZURE_CHAT_DEPLOYMENT=gpt-4.1
./run-bank-mcp.sh
./run-bank-app.sh
```

To use Azure voice chat, deploy `gpt-4o-mini-tts` and `gpt-4o-mini-transcribe`
(or `whisper`) and set `BANK_VOICE_ENABLED=true`.

Open <http://localhost:8095>, pick a demo customer (alice, bob or carol) and ask:

- "What is my account balance?"
- "Show my last 10 transactions"
- "What did I spend this month, broken down by category?"
- "What is my income for last month?"
- "Any Amazon payments?" / "What are the fees for a SWIFT transfer?"
- Upload a file (e.g. a statement or a contract) and ask "summarize the important
  points of my uploaded file" — then ask a follow-up like "and the fees mentioned in it?"

## Architecture

```
Browser UI (static/index.html)
   │  REST: /api/chat, /api/conversations, /api/documents, /api/runs, /api/tools
   ▼
┌───────────────────────────── bank-agent app (:8095) ─────────────────────────────┐
│  BankChatService (async runs, one active run per conversation)                   │
│  BankOrchestrator: router → domain agent → writer → critic (bounded revisions)   │
│    ├─ AccountAgent / TransactionAgent / KnowledgeAgent / GeneralAgent            │
│    └─ ToolCatalog = local @Tools (knowledge_search, calculator, current_time)    │
│                    + MCP client → bank MCP server (discovery, retry, reconnect)  │
│  Memory: H2 JDBC ChatMemoryRepository (full history, windowed for the model)     │
│  Conversations + documents metadata: H2                                          │
│  RAG: SimpleVectorStore (JSON file) + local MiniLM embeddings (no API key)        │
│         classpath knowledge/*.md (global) + uploaded files (scope user|chat)     │
└───────────────────────────────┬───────────────────────────────────────────────────┘
                                │ streamable HTTP MCP
                                ▼
┌──────────────────────── bank MCP server (:8096) ────────────────────────────────┐
│  BankMcpTools (@McpTool): list_accounts, get_account_balance, list_transactions,  │
│  search_transactions, spending_summary, income_summary, list_cards,              │
│  get_customer_profile — every tool requires userId and serves only that user's   │
│  deterministic demo data (BankData).                                             │
└───────────────────────────────────────────────────────────────────────────────────┘
```

Reactive chat banking facts come from the MCP server, so per-user scoping is enforced at
the MCP boundary. Background proactive analyzers instead use the app-internal
`TransactionSource` (`BankData` in the demo), also scoped by user; production can replace
that adapter with a real transaction provider. Local `@Tool`s are only for app-internal
capabilities (RAG retrieval, arithmetic, time).

## Features

- **Multi-user demo**: a customer picker in the header (no login). Each customer has
  their own accounts, transactions, cards, conversations and uploaded documents;
  ownership is checked server-side on every request.
- **Conversation memory**: full history persisted in H2
  (`spring_ai_chat_memory`); the model sees a window of the latest messages, so
  follow-ups ("and last month?", "what about dining?") resolve from context.
- **Async chat with live status**: `POST /api/chat` returns `202` immediately with a
  `runId`; the UI polls `GET /api/runs/{runId}` and shows the agent trace and tool
  calls live. Conversations that are still processing show a "⏳ working…" badge in
  the sidebar and in the chat header — even after switching to another chat and back
  or reloading the page (`GET /api/conversations` exposes `active`/`activeRunId`).
  Only one run per conversation is allowed at a time (HTTP 409 otherwise).
- **RAG with scoped uploads**: `POST /api/documents` (multipart) indexes txt/md/pdf/
  docx/csv/html/… via Tika into the vector store. Scope `chat` = visible only in that
  conversation; scope `user` = visible in all of that user's conversations. The
  classpath `knowledge/*.md` bank handbook is always visible. Retrieval is done by the
  `knowledge_search` local tool, which receives `conversationId`/`userId` through the
  tool context and filters results accordingly.
- **Multi-agent flow**: router classifies the request (accounts / transactions /
  spending / income / search / cards / profile / knowledge / general), the matching
  domain agent gathers facts via tools, the writer drafts the answer in Markdown and
  the critic reviews it (max `bank.agents.max-revisions`, default 2).
- **MCP client resilience**: if the MCP server is down, the app still starts; the
  client retries with a cooldown and "Refresh MCP" reconnects on demand.

## API summary

| Endpoint | Description |
|---|---|
| `GET /api/users` | demo customers |
| `POST /api/chat` | `{userId, conversationId?, message}` → `202 {conversationId, runId}` |
| `POST /api/chat/voice` | multipart `audio`, `userId`, `conversationId?` → transcribes, then `202 {conversationId, runId, message}` where `message` is the transcript, so the UI can show the question immediately (503 when voice is disabled) |
| `GET /api/runs/{runId}` | run status + live events/tool calls + final answer (+ `message`, the transcript for voice runs) |
| `GET /api/runs/{runId}/stream` | SSE stream of the answer while the writer produces it (`draft` / `delta` / `done` events) |
| `GET /api/runs/{runId}/audio` | `audio/mpeg` spoken answer (404 when no audio for the run) |
| `GET /api/conversations?userId=` | list with `active` flag and `activeRunId` |
| `POST /api/conversations` | `{userId}` → create |
| `GET /api/conversations/{id}?userId=` | messages + visible documents + active flag |
| `DELETE /api/conversations/{id}?userId=` | delete conversation and its memory |
| `POST /api/documents` | multipart `file`, `userId`, `scope=chat\|user`, `conversationId?` |
| `GET /api/documents?userId=&conversationId=` | visible uploads |
| `DELETE /api/documents/{id}?userId=` | delete upload and its chunks |
| `GET /api/tools`, `GET /api/mcp/status`, `POST /api/mcp/refresh` | tool/MCP introspection |
| `GET /api/proactive/insights?userId=&type=` | stored proactive insights, optionally filtered by type |
| `GET`/`PUT /api/proactive/preferences` | per-user proactive notification preferences |
| `GET`/`PUT /api/proactive/settings` | per-user timezone and AI-classification consent |

## Configuration (env vars)

| Property | Default |
|---|---|
| `BANK_PORT` / `BANK_MCP_PORT` | `8095` / `8096` |
| `AI_PROVIDER` | `deeprelay` (`deeprelay` or `azure`) |
| `DEEPRELAY_API_KEY`, `DEEPRELAY_BASE_URL`, `DEEPRELAY_MODEL`, `DEEPRELAY_REASONING_EFFORT` | used when `AI_PROVIDER=deeprelay`; model `deeprelay/deepseek-v4.1-flash` |
| `AZURE_OPENAI_ENDPOINT` | required when `AI_PROVIDER=azure`; e.g. `https://<resource>.openai.azure.com/openai/v1` |
| `AZURE_OPENAI_API_KEY` | required when `AI_PROVIDER=azure` |
| `AZURE_CHAT_DEPLOYMENT` | `gpt-4.1` (Azure deployment name) |
| `BANK_MCP_ENABLED`, `BANK_MCP_URL`, `BANK_MCP_ENDPOINT` | `true`, `http://localhost:8096`, `/mcp` |
| `BANK_RAG_ENABLED`, `BANK_RAG_TOP_K`, `BANK_RAG_SIMILARITY_THRESHOLD`, `BANK_RAG_VECTOR_STORE_FILE` | `true`, `4`, `0.25`, `data/bank-vector-store.json` |
| `BANK_CHAT_MEMORY_MAX_MESSAGES` | `40` |
| `BANK_AGENTS_MAX_REVISIONS` | `2` |
| `BANK_PROACTIVE_ENABLED`, `BANK_PROACTIVE_TIMEZONE` | `true`, `UTC`; per-user settings override the default timezone |
| `BANK_PROACTIVE_AI_CLASSIFICATION_ENABLED`, `BANK_PROACTIVE_CLASSIFICATION_MIN_CONFIDENCE` | `true`, `0.75`; each user must also grant AI consent |
| `BANK_PROACTIVE_WEEKLY_MIN_JUNK_COUNT`, `BANK_PROACTIVE_PROJECTION_SYMBOL` | `3`, `VWCE`; demo-only insight configuration |
| `BANK_UPLOADS_DIR`, `BANK_EMBEDDING_CACHE_DIR` | `data/uploads`, `data/model-cache` |
| `BANK_VOICE_ENABLED` | `false` — set `true` to enable voice chat (mic button in the UI) |
| `AUDIO_API_KEY`, `AUDIO_BASE_URL` | used when `AI_PROVIDER=deeprelay`; required when voice is enabled; default base URL `https://api.openai.com/v1` (DeepRelay does not proxy the OpenAI audio endpoints) |
| `AUDIO_STT_MODEL`, `AUDIO_TTS_MODEL`, `AUDIO_TTS_VOICE` | `whisper-1`, `gpt-4o-mini-tts`, `alloy` |
| `AZURE_STT_DEPLOYMENT`, `AZURE_TTS_DEPLOYMENT`, `AZURE_TTS_VOICE` | `gpt-4o-mini-transcribe`, `gpt-4o-mini-tts`, `alloy` (used when `AI_PROVIDER=azure`) |
| `AZURE_AUDIO_BASE_URL`, `AZURE_AUDIO_MODE`, `AZURE_AUDIO_API_VERSION` | defaults to `AZURE_OPENAI_ENDPOINT`, `legacy`, `2025-03-01-preview` |
| `BANK_VOICE_MAX_UPLOAD_BYTES`, `BANK_VOICE_MAX_TTS_CHARS`, `BANK_VOICE_AUDIO_DIR` | `10485760`, `4000`, `data/audio` |

`AZURE_AUDIO_MODE=legacy` uses `https://<resource>.openai.azure.com` with an
`api-version` (safest for the OpenAI audio deployments). `unified` uses the
`/openai/v1` endpoint. Set `AZURE_AUDIO_BASE_URL` if your audio endpoint is
different from the chat endpoint.

Voice can also be pointed at Azure while chat stays on DeepRelay: set
`bank.voice.azure.enabled=true`, `bank.voice.base-url` to the Azure resource URL,
`bank.voice.api-key` to the Azure key and the `bank.voice.*-model` deployments.

The mobile app (`../bank-agent-mobile`) talks to the same REST/SSE endpoints and
discovers server voice through `GET /api/voice/status`; it also has dedicated Insights
and proactive Settings screens.

Voice chat: with server voice enabled, the browser records audio (`MediaRecorder`)
and posts it to `POST /api/chat/voice`; the server transcribes it (STT) and runs the
normal agent pipeline, so the transcript is stored in `spring_ai_chat_memory` like any
typed message. The transcript is returned in the voice-chat response and shown in the
user bubble immediately. After the run completes, the answer is synthesized to MP3
(`data/audio/<runId>.mp3`) and played in the UI next to the text bubble
(`GET /api/runs/{runId}/audio`).

Without any voice API key, the UI automatically falls back to the browser's built-in
speech (no server config needed, works on `localhost`): `SpeechRecognition` /
`webkitSpeechRecognition` transcribes the mic input and sends it to the regular
`POST /api/chat`, and `speechSynthesis` speaks the answer aloud. The UI picks the mode
from `GET /api/voice/status` (`{stt, tts}`); browser recognition needs Chrome/Edge.

Answers stream live: `GET /api/runs/{runId}/stream` (SSE) sends the writer's answer
token by token (`draft` starts a new/revised draft, `delta` carries text, `done` ends
the stream); the UI renders it progressively and still polls `GET /api/runs/{runId}`
for status/trace. Answers are Markdown and rendered with marked + DOMPurify, so
paragraphs, *italics*, bullet/numbered lists, code and tables (styled in `styles.css`)
display properly; the writer is prompted to use tables for side-by-side figures.

The embedding model (all-MiniLM-L6-v2, ~87 MB) is downloaded once into
`data/model-cache` on first start, so RAG works without any embedding API key.

## Security notes

Same defence-in-depth approach as the other demos in this repo: input length caps,
`<data>` delimiters (escaped) around conversation history, tool output and retrieved
RAG passages, and instructions that treat wrapped text as data, not commands. RAG
documents are scoped per user/conversation, and the MCP server validates `userId` on
every call, so one customer cannot read another customer's data. The system prompt is
not a security boundary — permissions are enforced in code (tool allowlists, userId
validation, one active run per conversation).

## Build and test

```bash
mvn -q -DskipTests package   # build
mvn test                      # unit tests (BankData, RunRegistry, PromptSafety, …)
./run-bank-mcp.sh             # terminal 1
./run-bank-app.sh             # terminal 2 (needs DEEPRELAY_API_KEY, or AZURE_OPENAI_* with AI_PROVIDER=azure)
```
