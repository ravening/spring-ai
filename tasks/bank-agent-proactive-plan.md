# Plan: proactive agent + automated investments + kids accounts + tax reports

Implemented in both `bank-agent/` and `bank-agent-azure/` (mirrored packages
`com.example.bank` / `com.example.bankazure`) and surfaced in `bank-agent-mobile/`.

## Backend

- `proactive/`: `ProactiveScheduler` (single-instance poller, `bank.proactive.poll-interval`)
  runs six analyzers per user (`SPENDING`, `UPCOMING`, `PORTFOLIO`, `MONTHLY`, `MARKET`,
  `KIDS`) on configurable intervals. `ProactiveAgent` always stores the insight in
  `proactive_insights` (dedupe key `proactive:{user}:{type}:{period}`); a notification
  (`INSIGHT` type) is emitted only when the user's category preference is enabled
  (`user_notification_preferences`, managed via `NotificationPreferenceService` and
  `PUT /api/proactive/preferences`). Stored insights are returned to the reactive agent
  through the `latest_insights` tool.
- `invest/`: `InstrumentCatalog` (deterministic demo market), `InvestmentService`
  (idempotent buys that move real money via `BankStore`, holdings, per-account and family
  portfolio), `InvestmentJobExecutor` (recurring `invest` jobs = SIPs; insufficient funds
  skip gracefully with a notification), `InvestmentTools` (create/list/modify/cancel plan,
  investment_report me/kids/all), `InvestmentController` (`/api/invest/...`).
- `kids/`: custodial `KITS` accounts (parent-controlled until 18; withdrawals blocked),
  deposits, compound projection, `KidsTools`, `KidsController` (`/api/kids/...`).
  Investment plans can target a kids account; the parent gets combined reports.
- `report/`: yearly tax summaries as CSV or a dependency-free text PDF (`SimplePdfWriter`),
  scopes `bank` / `invest` / `kids` / `all`, stored in `generated_reports`, download via
  `/api/reports/{id}/download`; agent tool `generate_tax_report`.
- Router: new `INVEST` intent -> `InvestmentAgent`. New local tools registered in
  `LocalToolCatalog`. `JobService.updateForUser` added for agent-side job updates.

## Mobile

- New screens: Insights (stored proactive insights, filterable), Invest (instruments,
  portfolio, SIP plans with pause/resume/cancel, start-SIP sheet), Kids (accounts,
  projection chart, deposit, open account).
- Settings: per-category proactive notification toggles (synced to the backend, mirrored
  locally in `settings.proactiveMuted`); notifications inbox shows INSIGHT/INVEST icons.

## Config

`bank.proactive.*` (enabled, poll-interval, per-analysis enabled/interval) and
`bank.invest.max-order-amount` in both `application.yml` files.

## Verification

- `bank-agent`: `mvn test` — 100 tests green (new: ProactiveStoreTest, AnalyzersTest,
  InvestmentServiceTest, KidsAccountServiceTest, ReportTest).
- `bank-agent-azure`: `mvn test` — 100 tests green (mirrored).
- `bank-agent-mobile`: `npx tsc --noEmit` clean, `npx jest` — 59 passed (new:
  `__tests__/proactive-api.test.ts`).
