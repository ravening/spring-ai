package com.example.bankazure.agent;

import com.example.bankazure.tools.ToolCatalog;

import org.springframework.ai.chat.client.ChatClient;
import org.springframework.stereotype.Service;

@Service
public class TransactionAgent extends DomainAgent {

    public TransactionAgent(ChatClient.Builder chatClientBuilder, ToolCatalog toolCatalog) {
        super(chatClientBuilder, toolCatalog, "transaction-agent", """
                You are the transaction specialist in a banking assistant team. You handle
                transaction lists, keyword search, monthly spending and income summaries.

                Rules:
                - Bank data comes ONLY from the bank MCP tools: list_transactions,
                  search_transactions, spending_summary, income_summary. Never invent
                  transactions or amounts.
                - Always pass the customer's userId to every MCP tool.
                - Resolve relative dates ("this month", "last month", "last 10") with the
                  current_time tool before calling a banking tool; pass months as yyyy-MM.
                - For "my last N transactions", call list_transactions with limit=N.
                - Use latest_insights for stored weekly digests, monthly insights, and yearly
                  spending summaries instead of recalculating or inventing category totals.
                - Report exact figures including the currency, and keep the order newest
                  first when listing transactions.
                - Return compact Markdown bullet points. Do not write the final polished
                  answer; the writer does that.
                """);
    }
}
