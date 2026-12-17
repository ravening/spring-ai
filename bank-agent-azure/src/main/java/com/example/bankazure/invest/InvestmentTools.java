package com.example.bankazure.invest;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import com.example.bankazure.invest.InvestmentService.AccountPortfolio;
import com.example.bankazure.invest.InvestmentService.Holding;
import com.example.bankazure.jobs.JobDtos.CreateJobRequest;
import com.example.bankazure.jobs.JobDtos.JobDto;
import com.example.bankazure.jobs.JobDtos.UpdateJobRequest;
import com.example.bankazure.jobs.JobService;
import com.example.bankazure.kids.KidsAccountService;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.ai.tool.annotation.Tool;
import org.springframework.ai.tool.annotation.ToolParam;
import org.springframework.stereotype.Component;

/**
 * Agent tools for automated investments (SIPs). Plans are recurring 'invest' jobs,
 * so scheduling, retries and idempotency come from the job infrastructure.
 */
@Component
public class InvestmentTools {

    private final JobService jobs;
    private final InvestmentService investments;
    private final InstrumentCatalog instruments;
    private final KidsAccountService kids;
    private final ObjectMapper mapper = new ObjectMapper();

    public InvestmentTools(JobService jobs, InvestmentService investments, InstrumentCatalog instruments,
            KidsAccountService kids) {
        this.jobs = jobs;
        this.investments = investments;
        this.instruments = instruments;
        this.kids = kids;
    }

    @Tool(name = "create_investment_plan", description = """
            Create a recurring investment plan (SIP): invest a fixed amount every month into an
            instrument. dayOfMonth is 1-28. The target is the customer's own investment account
            (targetAccountId) or a custodial kids account (kitsAccountId, parent-controlled until
            the child turns 18). conversationId and userId are injected automatically.""")
    public String createInvestmentPlan(
            @ToolParam(description = "Amount per month, e.g. 200", required = true) String amount,
            @ToolParam(description = "Instrument symbol, e.g. VWCE or SAP", required = true) String symbol,
            @ToolParam(description = "Day of month (1-28) the investment runs", required = true) Integer dayOfMonth,
            @ToolParam(description = "Funding account id (usually the checking account)", required = true) String fromAccountId,
            @ToolParam(description = "Own investment account id to invest into (optional)", required = false) String targetAccountId,
            @ToolParam(description = "Kids account id to invest into for a child (optional)", required = false) String kitsAccountId,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String conversationId,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        try {
            BigDecimal value = new BigDecimal(amount.trim()).setScale(2, RoundingMode.HALF_UP);
            int day = dayOfMonth == null ? 1 : Math.max(1, Math.min(28, dayOfMonth));
            instruments.find(symbol).orElseThrow(() -> new IllegalArgumentException(
                    "Unknown instrument '" + symbol + "'. Available: " + symbols()));
            String target = kitsAccountId != null && !kitsAccountId.isBlank()
                    ? kids.requireOwned(userId, kitsAccountId).accountId()
                    : targetAccountId;
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("symbol", symbol.trim().toUpperCase(java.util.Locale.ROOT));
            payload.put("amount", value.toPlainString());
            payload.put("fromAccountId", fromAccountId);
            if (target != null) {
                payload.put("targetAccountId", target);
            }
            // 6-field cron: at 09:00 on the chosen day of month.
            String cron = "0 0 9 " + day + " * *";
            JobDto job = jobs.createForUser(userId, new CreateJobRequest(userId, conversationId,
                    "invest", mapper.writeValueAsString(payload), null, null, cron, null, "Europe/Berlin"));
            return "Created investment plan " + job.id() + ": " + value.toPlainString() + " every month on day "
                    + day + " into " + symbol.trim().toUpperCase(java.util.Locale.ROOT)
                    + (target != null ? " on account " + target : "") + ".";
        } catch (Exception ex) {
            return "Could not create the investment plan: " + ex.getMessage();
        }
    }

    @Tool(name = "list_investment_plans", description = "List the customer's investment plans (recurring invest jobs) with their status. userId is injected automatically.")
    public String listInvestmentPlans(
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        List<JobDto> plans = jobs.listForUser(userId, null, null).stream()
                .filter(j -> "invest".equals(j.type()))
                .toList();
        if (plans.isEmpty()) {
            return "No investment plans yet.";
        }
        StringBuilder sb = new StringBuilder("Investment plans:\n");
        for (JobDto plan : plans) {
            sb.append("- ").append(plan.id()).append(" | status=").append(plan.status())
                    .append(" | cron=").append(plan.cron() == null ? "-" : plan.cron())
                    .append(" | payload=").append(plan.payload())
                    .append(" | runs=").append(plan.runCount()).append('\n');
        }
        return sb.toString().trim();
    }

    @Tool(name = "modify_investment_plan", description = """
            Modify an ongoing investment plan: change amount, instrument, day of month, funding
            or target account. Only the fields provided are changed. userId is injected automatically.""")
    public String modifyInvestmentPlan(
            @ToolParam(description = "Id of the investment plan (job id)", required = true) String planId,
            @ToolParam(description = "New monthly amount (optional)", required = false) String amount,
            @ToolParam(description = "New instrument symbol (optional)", required = false) String symbol,
            @ToolParam(description = "New day of month 1-28 (optional)", required = false) Integer dayOfMonth,
            @ToolParam(description = "New funding account id (optional)", required = false) String fromAccountId,
            @ToolParam(description = "New target account id (optional)", required = false) String targetAccountId,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        try {
            JobDto current = jobs.listForUser(userId, null, null).stream()
                    .filter(j -> j.id().equals(planId) && "invest".equals(j.type()))
                    .findFirst()
                    .orElseThrow(() -> new IllegalArgumentException("Investment plan not found: " + planId));
            JsonNode node = mapper.readTree(current.payload());
            Map<String, Object> payload = mapper.convertValue(node, Map.class);
            if (amount != null && !amount.isBlank()) {
                payload.put("amount", new BigDecimal(amount.trim()).setScale(2, RoundingMode.HALF_UP).toPlainString());
            }
            if (symbol != null && !symbol.isBlank()) {
                instruments.find(symbol).orElseThrow(() -> new IllegalArgumentException("Unknown instrument '" + symbol + "'"));
                payload.put("symbol", symbol.trim().toUpperCase(java.util.Locale.ROOT));
            }
            if (fromAccountId != null && !fromAccountId.isBlank()) {
                payload.put("fromAccountId", fromAccountId);
            }
            if (targetAccountId != null && !targetAccountId.isBlank()) {
                payload.put("targetAccountId", targetAccountId);
            }
            String cron = current.cron();
            if (dayOfMonth != null) {
                int day = Math.max(1, Math.min(28, dayOfMonth));
                cron = "0 0 9 " + day + " * *";
            }
            JobDto updated = jobs.updateForUser(userId, planId, new UpdateJobRequest(userId,
                    mapper.writeValueAsString(payload), null, null, cron, null, null, null));
            return "Updated investment plan " + updated.id() + ": " + updated.payload()
                    + (cron != null ? " | cron=" + cron : "");
        } catch (Exception ex) {
            return "Could not modify the investment plan: " + ex.getMessage();
        }
    }

    @Tool(name = "cancel_investment_plan", description = "Cancel an ongoing investment plan (recurring invest job). userId is injected automatically.")
    public String cancelInvestmentPlan(
            @ToolParam(description = "Id of the investment plan (job id)", required = true) String planId,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        jobs.cancelForUser(userId, planId);
        return "Investment plan " + planId + " cancelled. No further amounts will be invested.";
    }

    @Tool(name = "investment_report", description = """
            Report on investments: current value, invested amount and profit/loss per holding and
            per account. scope is 'me' (own accounts), 'kids' (custodial kids accounts) or 'all'.
            userId is injected automatically.""")
    public String investmentReport(
            @ToolParam(description = "Scope: me, kids or all (default all)", required = false) String scope,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        String s = scope == null || scope.isBlank() ? "all" : scope.trim().toLowerCase(java.util.Locale.ROOT);
        StringBuilder sb = new StringBuilder();
        for (AccountPortfolio portfolio : investments.portfolio(userId)) {
            boolean isKids = !"me".equals(portfolio.owner());
            if ("me".equals(s) && isKids) {
                continue;
            }
            if ("kids".equals(s) && !isKids) {
                continue;
            }
            sb.append("Account ").append(portfolio.accountId()).append(" (").append(portfolio.accountName())
                    .append(", owner: ").append(portfolio.owner()).append(")\n");
            sb.append("- cash: ").append(portfolio.cashBalance().setScale(2, RoundingMode.HALF_UP).toPlainString())
                    .append(' ').append(portfolio.currency()).append('\n');
            for (Holding holding : portfolio.holdings()) {
                sb.append("- ").append(holding.symbol()).append(": qty=")
                        .append(holding.quantity().stripTrailingZeros().toPlainString())
                        .append(", avg=").append(holding.avgPrice().toPlainString())
                        .append(", invested=").append(holding.invested().setScale(2, RoundingMode.HALF_UP).toPlainString())
                        .append(", value=").append(holding.currentValue().toPlainString())
                        .append(", P/L=").append(holding.profitLoss().setScale(2, RoundingMode.HALF_UP).toPlainString())
                        .append('\n');
            }
            sb.append("- total invested=").append(portfolio.totalInvested().setScale(2, RoundingMode.HALF_UP).toPlainString())
                    .append(", value=").append(portfolio.totalValue().setScale(2, RoundingMode.HALF_UP).toPlainString())
                    .append(", P/L=").append(portfolio.totalProfitLoss().setScale(2, RoundingMode.HALF_UP).toPlainString())
                    .append('\n');
        }
        Map<String, Object> family = investments.familySummary(userId);
        sb.append("Family total: invested=").append(family.get("totalInvested"))
                .append(", value=").append(family.get("totalValue"))
                .append(", P/L=").append(family.get("totalProfitLoss")).append('\n');
        return sb.toString().trim();
    }

    @Tool(name = "list_instruments", description = "List all instruments (stocks and ETFs) the customer can invest in, with sector, price and daily change.")
    public String listInstruments() {
        return symbols();
    }

    private String symbols() {
        StringBuilder sb = new StringBuilder("Available instruments:\n");
        for (Instrument instrument : instruments.list()) {
            sb.append("- ").append(instrument.symbol()).append(" | ").append(instrument.name())
                    .append(" | ").append(instrument.kind()).append(" | ").append(instrument.sector())
                    .append(" | ").append(instrument.price().toPlainString()).append(' ').append(instrument.currency())
                    .append(" | day ").append(String.format(java.util.Locale.ROOT, "%+.1f%%", instrument.dayChangePct()))
                    .append('\n');
        }
        return sb.toString().trim();
    }
}
