package com.example.bankazure.proactive;

import java.util.List;

import com.example.bankazure.proactive.ProactiveStore.InsightRow;
import org.springframework.ai.tool.annotation.Tool;
import org.springframework.ai.tool.annotation.ToolParam;
import org.springframework.stereotype.Component;

/**
 * Lets the reactive agent answer "what have you noticed about my account?" from the
 * stored proactive insights — including for users who muted notifications.
 */
@Component
public class ProactiveTools {

    private final ProactiveStore store;

    public ProactiveTools(ProactiveStore store) {
        this.store = store;
    }

    @Tool(name = "latest_insights", description = """
            Return the customer's most recent stored proactive insights (spending check,
            upcoming payments, portfolio report, monthly insight, weekly spending digest,
            yearly spending and opportunity summary, market overview, kids plan).
            Use this when the customer asks what the proactive agent found. type filters one
            kind (SPENDING, UPCOMING, PORTFOLIO, MONTHLY, WEEKLY_SPENDING, YEARLY_SPENDING,
            MARKET, KIDS). userId is injected automatically.""")
    public String latestInsights(
            @ToolParam(description = "Optional insight type filter", required = false) String type,
            @ToolParam(description = "Max number of insights (default 5)", required = false) Integer limit,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        int max = limit == null || limit < 1 ? 5 : Math.min(limit, 20);
        List<InsightRow> rows = store.listInsights(userId, type, max);
        if (rows.isEmpty()) {
            return "No proactive insights stored yet.";
        }
        StringBuilder sb = new StringBuilder("Stored proactive insights:\n");
        for (InsightRow row : rows) {
            sb.append("\n## ").append(row.title()).append(" [").append(row.type()).append("]\n")
                    .append(row.body()).append('\n');
        }
        return sb.toString().trim();
    }
}
