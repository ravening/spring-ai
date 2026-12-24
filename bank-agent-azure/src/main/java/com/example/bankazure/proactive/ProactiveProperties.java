package com.example.bankazure.proactive;

import java.time.Duration;
import java.util.Map;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

/**
 * Configuration for the proactive agent. Each analysis type has an interval (how
 * often it runs per user) and a dedupe period (DAY/WEEK/MONTH) controlling the
 * notification/insight dedupe key.
 */
@Component
public class ProactiveProperties {

    public record AnalysisConfig(boolean enabled, int intervalMinutes, String period) {
    }

    private final boolean enabled;
    private final Duration pollInterval;
    private final Map<String, AnalysisConfig> analyses;

    public ProactiveProperties(
            @Value("${bank.proactive.enabled:true}") boolean enabled,
            @Value("${bank.proactive.poll-interval:60s}") Duration pollInterval,
            @Value("${bank.proactive.analyses.spending.enabled:true}") boolean spendingEnabled,
            @Value("${bank.proactive.analyses.spending.interval-minutes:1440}") int spendingInterval,
            @Value("${bank.proactive.analyses.upcoming.enabled:true}") boolean upcomingEnabled,
            @Value("${bank.proactive.analyses.upcoming.interval-minutes:1440}") int upcomingInterval,
            @Value("${bank.proactive.analyses.portfolio.enabled:true}") boolean portfolioEnabled,
            @Value("${bank.proactive.analyses.portfolio.interval-minutes:1440}") int portfolioInterval,
            @Value("${bank.proactive.analyses.monthly.enabled:true}") boolean monthlyEnabled,
            @Value("${bank.proactive.analyses.monthly.interval-minutes:43200}") int monthlyInterval,
            @Value("${bank.proactive.analyses.market.enabled:true}") boolean marketEnabled,
            @Value("${bank.proactive.analyses.market.interval-minutes:10080}") int marketInterval,
            @Value("${bank.proactive.analyses.kids.enabled:true}") boolean kidsEnabled,
            @Value("${bank.proactive.analyses.kids.interval-minutes:10080}") int kidsInterval,
            @Value("${bank.proactive.analyses.weekly-spending.enabled:true}") boolean weeklySpendingEnabled,
            @Value("${bank.proactive.analyses.weekly-spending.interval-minutes:10080}") int weeklySpendingInterval,
            @Value("${bank.proactive.analyses.yearly-spending.enabled:true}") boolean yearlySpendingEnabled,
            @Value("${bank.proactive.analyses.yearly-spending.interval-minutes:525600}") int yearlySpendingInterval) {
        this.enabled = enabled;
        this.pollInterval = pollInterval == null || pollInterval.isNegative() || pollInterval.isZero()
                ? Duration.ofSeconds(60) : pollInterval;
        this.analyses = Map.of(
                "SPENDING", new AnalysisConfig(spendingEnabled, spendingInterval, "DAY"),
                "UPCOMING", new AnalysisConfig(upcomingEnabled, upcomingInterval, "DAY"),
                "PORTFOLIO", new AnalysisConfig(portfolioEnabled, portfolioInterval, "DAY"),
                "MONTHLY", new AnalysisConfig(monthlyEnabled, monthlyInterval, "MONTH"),
                "MARKET", new AnalysisConfig(marketEnabled, marketInterval, "WEEK"),
                "KIDS", new AnalysisConfig(kidsEnabled, kidsInterval, "WEEK"),
                "WEEKLY_SPENDING", new AnalysisConfig(weeklySpendingEnabled, weeklySpendingInterval, "WEEK"),
                "YEARLY_SPENDING", new AnalysisConfig(yearlySpendingEnabled, yearlySpendingInterval, "YEAR"));
    }

    public boolean enabled() {
        return enabled;
    }

    public Duration pollInterval() {
        return pollInterval;
    }

    public Map<String, AnalysisConfig> analyses() {
        return analyses;
    }

    public AnalysisConfig analysis(String type) {
        return analyses.get(type);
    }
}
