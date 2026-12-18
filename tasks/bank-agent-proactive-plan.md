# Plan: proactive agent + automated investments + kids accounts + tax reports

Implemented in both `bank-agent/` and `bank-agent-azure/` (mirrored packages
`com.example.bank` / `com.example.bankazure`) and surfaced in `bank-agent-mobile/`.

## Backend

- `proactive/`: `ProactiveScheduler` (single-instance poller, `bank.proactive.poll-interval`)
  runs the original six analyzers (`SPENDING`, `UPCOMING`, `PORTFOLIO`, `MONTHLY`, `MARKET`,
  `KIDS`) plus `WEEKLY_SPENDING`, `MONTHLY_SPENDING`, and `YEARLY_SPENDING` per user.
  `ProactiveAgent` always stores the insight in `proactive_insights` (dedupe key
  `proactive:{user}:{type}:{period}`); a notification (`INSIGHT` type) is emitted only when
  the user's category preference is enabled (`user_notification_preferences`, managed via
  `NotificationPreferenceService` and `PUT /api/proactive/preferences`). Stored insights are
  returned to the reactive agent through the `latest_insights` tool.
- Spending analysis reads through `TransactionSource`; the demo `BankData` adapter includes
  the previous calendar year and current YTD and supports uncapped inclusive period queries.
  A production transaction provider can implement the same boundary. Rules classify known
  merchants first; unresolved descriptions use structured Spring AI only with per-user
  consent. Results are cached by SHA-256 merchant/description fingerprints, and failed or
  low-confidence classifications remain `UNKNOWN`.
- Weekly analysis covers the previous Monday–Sunday, monthly analysis the previous calendar
  month, and yearly analysis the previous calendar year. Delivery is due at 09:00 in each
  user's configured timezone. Aggregates keep currencies separate. Yearly messages include
  deterministic hypothetical VWCE scenarios (January 1 lump sum and each purchase date), with
  fees, taxes, dividends, FX, and financial-advice disclaimers.
- `GET`/`PUT /api/proactive/settings` manages timezone and AI consent;
  `GET`/`PUT /api/proactive/preferences` manages notification categories, including the new
  weekly/monthly/yearly types. Web and mobile both consume these endpoints.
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

## Web and mobile

- Browser and mobile Insights screens filter stored insights and render category totals,
  unknown amounts, projection scenarios, and disclaimers.
- Settings expose weekly/monthly/yearly notification toggles, timezone, and AI consent.
- Mobile notification inbox shows INSIGHT/INVEST icons; existing Invest and Kids screens
  remain available.

## Config

`bank.proactive.*` (enabled, poll-interval, timezone, per-analysis enabled/interval),
`bank.proactive.classification.*` (AI fallback, confidence, batch size),
`bank.proactive.weekly.*` (junk-count/share thresholds), and
`bank.proactive.yearly.projection-symbol` in both `application.yml` files, plus
`bank.invest.max-order-amount`.

## Verification

- `bank-agent`: `mvn -B -ntp verify`.
- `bank-agent-azure`: `mvn -B -ntp verify`.
- `bank-agent-mobile`: `npm run typecheck` and `npm test -- --runInBand`.
- Browser scripts: `node --check` for both static `app.js` files; repository:
  `git diff --check`.
