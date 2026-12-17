package com.example.bankazure.invest;

import java.math.RoundingMode;
import java.util.LinkedHashMap;
import java.util.Map;

import com.example.bankazure.invest.InvestmentService.BuyResult;
import com.example.bankazure.jobs.JobDtos.JobResult;
import com.example.bankazure.jobs.JobDtos.JobRow;
import com.example.bankazure.jobs.JobService;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;

/**
 * Recurring investment plan (SIP): each occurrence buys the configured instrument
 * with the configured amount. The order idempotency key contains the scheduled run
 * time, so a retried occurrence can never invest twice. Insufficient funds skip the
 * run gracefully (the customer is notified instead of the job failing).
 */
@Component
public class InvestmentJobExecutor implements com.example.bankazure.jobs.JobExecutor {

    private final InvestmentService investments;
    private final ObjectMapper mapper = new ObjectMapper();

    public InvestmentJobExecutor(InvestmentService investments) {
        this.investments = investments;
    }

    @Override
    public String type() {
        return "invest";
    }

    @Override
    public void validate(String payload, String userId) {
        parse(payload);
        String symbol = text(parse(payload), "symbol");
        if (symbol.isEmpty()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invest payload needs a 'symbol'");
        }
        String amount = text(parse(payload), "amount");
        if (amount.isEmpty() || new java.math.BigDecimal(amount).signum() <= 0) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invest payload needs a positive 'amount'");
        }
    }

    @Override
    public JobResult execute(JobRow job) {
        JsonNode payload = parse(job.payload());
        String symbol = text(payload, "symbol");
        java.math.BigDecimal amount = new java.math.BigDecimal(text(payload, "amount"))
                .setScale(2, RoundingMode.HALF_UP);
        String fromAccountId = text(payload, "fromAccountId");
        String targetAccountId = text(payload, "targetAccountId");
        String idempotencyKey = "invest-job:" + job.id() + ":run:" + job.runAt();

        BuyResult result;
        try {
            result = investments.buy(job.userId(), fromAccountId, targetAccountId, symbol, amount, idempotencyKey);
        } catch (ResponseStatusException ex) {
            if (ex.getStatusCode() == HttpStatus.BAD_REQUEST && ex.getMessage() != null
                    && ex.getMessage().contains("Insufficient funds")) {
                String skipSummary = "Investment in " + symbol + " skipped: insufficient funds";
                String skipMessage = "⚠️ **Investment skipped**\n\nThe planned **" + amount.toPlainString()
                        + "** purchase of **" + symbol + "** was skipped because account `" + fromAccountId
                        + "` has insufficient funds. Top up the account or lower the plan amount.";
                Map<String, Object> skipDetail = new LinkedHashMap<>();
                skipDetail.put("symbol", symbol);
                skipDetail.put("amount", amount.toPlainString());
                skipDetail.put("reason", "insufficient_funds");
                skipDetail.put("skipped", true);
                return new JobResult(skipSummary, skipMessage, JobService.json(skipDetail));
            }
            throw ex;
        }

        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("symbol", result.symbol());
        detail.put("amount", result.amount().setScale(2, RoundingMode.HALF_UP).toPlainString());
        detail.put("currency", result.currency());
        detail.put("price", result.price().toPlainString());
        detail.put("quantity", result.quantity().stripTrailingZeros().toPlainString());
        detail.put("orderId", result.orderId());
        detail.put("newBalance", result.fromBalance().setScale(2, RoundingMode.HALF_UP).toPlainString());

        String amountText = result.amount().setScale(2, RoundingMode.HALF_UP).toPlainString() + " " + result.currency();
        String summary = "Invested " + amountText + " in " + result.symbol();
        String message = "📈 **Investment executed**\n\n**" + amountText + "** bought into **" + result.symbol()
                + "** at " + result.price().toPlainString() + " " + result.currency()
                + " (" + result.quantity().stripTrailingZeros().toPlainString() + " shares).  \n"
                + "Funding account balance now: **" + result.fromBalance().setScale(2, RoundingMode.HALF_UP)
                        .toPlainString() + " " + result.currency() + "**.  \nOrder `" + result.orderId() + "`.";
        return new JobResult(summary, message, JobService.json(detail));
    }

    private JsonNode parse(String payload) {
        try {
            return mapper.readTree(payload == null ? "" : payload);
        } catch (Exception ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invalid invest job payload");
        }
    }

    private static String text(JsonNode node, String field) {
        JsonNode value = node == null ? null : node.get(field);
        return value == null || value.isNull() ? "" : value.asText().strip();
    }
}
