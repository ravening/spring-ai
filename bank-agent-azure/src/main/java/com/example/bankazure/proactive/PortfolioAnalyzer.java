package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import com.example.bankazure.invest.InvestmentService;
import com.example.bankazure.invest.InvestmentService.AccountPortfolio;
import com.example.bankazure.invest.InvestmentService.Holding;
import org.springframework.stereotype.Component;

/**
 * Daily investment report: value vs. invested per account (own + kids), with an
 * actionable suggestion (keep going, increase the amount, diversify, take profit).
 */
@Component
public class PortfolioAnalyzer implements Analyzer {

    private final InvestmentService investments;

    public PortfolioAnalyzer(InvestmentService investments) {
        this.investments = investments;
    }

    @Override
    public String type() {
        return "PORTFOLIO";
    }

    @Override
    public String category() {
        return "portfolio";
    }

    @Override
    public Insight analyze(String userId) {
        List<AccountPortfolio> portfolios = investments.portfolio(userId);
        BigDecimal invested = BigDecimal.ZERO;
        BigDecimal value = BigDecimal.ZERO;
        List<Holding> allHoldings = new ArrayList<>();
        StringBuilder body = new StringBuilder("**Investment report**\n\n");
        for (AccountPortfolio portfolio : portfolios) {
            if (portfolio.holdings().isEmpty()) {
                continue;
            }
            invested = invested.add(portfolio.totalInvested());
            value = value.add(portfolio.totalValue());
            allHoldings.addAll(portfolio.holdings());
            body.append("Account ").append(portfolio.accountId()).append(" (owner: ").append(portfolio.owner())
                    .append("): invested ").append(portfolio.totalInvested().toPlainString())
                    .append(", value **").append(portfolio.totalValue().toPlainString())
                    .append("**, P/L ").append(portfolio.totalProfitLoss().setScale(2, RoundingMode.HALF_UP).toPlainString())
                    .append('\n');
            for (Holding holding : portfolio.holdings()) {
                body.append("  - ").append(holding.symbol()).append(": ")
                        .append(holding.quantity().stripTrailingZeros().toPlainString()).append(" @ avg ")
                        .append(holding.avgPrice().toPlainString())
                        .append(" → value ").append(holding.currentValue().toPlainString())
                        .append(" (P/L ").append(holding.profitLoss().setScale(2, RoundingMode.HALF_UP).toPlainString())
                        .append(")\n");
            }
        }
        if (allHoldings.isEmpty()) {
            body.append("No investments yet. Starting a small monthly plan (SIP) into a diversified ETF ")
                    .append("is a simple way to begin — even 50–100 per month compounds over time.\n");
        }
        BigDecimal pnl = value.subtract(invested).setScale(2, RoundingMode.HALF_UP);
        BigDecimal pnlPct = invested.signum() == 0 ? BigDecimal.ZERO
                : pnl.divide(invested, 4, RoundingMode.HALF_UP).multiply(BigDecimal.valueOf(100)).setScale(1, RoundingMode.HALF_UP);
        body.append("\n**Total**: invested ").append(invested.toPlainString())
                .append(", current value **").append(value.setScale(2, RoundingMode.HALF_UP).toPlainString())
                .append("**, P/L ").append(pnl.toPlainString())
                .append(" (").append(pnlPct.signum() >= 0 ? "+" : "").append(pnlPct).append("%)\n\n");
        if (invested.signum() > 0 && pnl.signum() >= 0) {
            body.append("📈 Your investments are growing. Consider increasing the monthly amount if your ")
                    .append("spending check shows a surplus, or diversify across another sector.\n");
        } else if (invested.signum() > 0) {
            body.append("📉 Your investments are down right now — normal in the short term. Keep the monthly ")
                    .append("plan running (buying while prices are lower can help long-term), and check that ")
                    .append("you are diversified across sectors.\n");
        }

        Holding best = allHoldings.stream().max((a, b) -> a.profitLoss().compareTo(b.profitLoss())).orElse(null);
        Holding worst = allHoldings.stream().min((a, b) -> a.profitLoss().compareTo(b.profitLoss())).orElse(null);
        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("totalInvested", invested.setScale(2, RoundingMode.HALF_UP).toPlainString());
        detail.put("totalValue", value.setScale(2, RoundingMode.HALF_UP).toPlainString());
        detail.put("profitLoss", pnl.toPlainString());
        detail.put("profitLossPct", pnlPct.toPlainString());
        detail.put("accounts", portfolios.size());
        if (best != null) {
            detail.put("best", best.symbol());
        }
        if (worst != null) {
            detail.put("worst", worst.symbol());
        }
        String title = invested.signum() == 0 ? "No investments yet"
                : pnl.signum() >= 0 ? "Portfolio growing (+" + pnlPct.toPlainString() + "%)"
                        : "Portfolio down " + pnlPct.toPlainString() + "%";
        return new Insight(type(), category(), title, body.toString(), detail, LocalDate.now().toString());
    }
}
