package com.example.bankazure.report;

import com.example.bankazure.report.TaxReportService.ReportRow;
import org.springframework.ai.tool.annotation.Tool;
import org.springframework.ai.tool.annotation.ToolParam;
import org.springframework.stereotype.Component;

/** Agent tool: generate a tax-purpose summary file (CSV or PDF) for the customer. */
@Component
public class ReportTools {

    private final TaxReportService reports;

    public ReportTools(TaxReportService reports) {
        this.reports = reports;
    }

    @Tool(name = "generate_tax_report", description = """
            Generate a yearly tax-purpose summary file for the customer and store it for
            download. format is 'csv' or 'pdf'; scope is 'bank' (regular account income and
            spending), 'invest' (own investments), 'kids' (custodial kids accounts) or 'all'.
            year 0 means the current year. userId is injected automatically.""")
    public String generateTaxReport(
            @ToolParam(description = "Year, e.g. 2025 (0 = current year)", required = false) Integer year,
            @ToolParam(description = "File format: csv or pdf", required = false) String format,
            @ToolParam(description = "Scope: bank, invest, kids or all", required = false) String scope,
            @ToolParam(description = "Injected from the tool context; do not set manually.", required = false) String userId) {
        try {
            ReportRow row = reports.generate(userId, year == null ? 0 : year, format, scope);
            return "Generated " + row.filename() + " (report id " + row.id() + ", " + row.sizeBytes()
                    + " bytes). The customer can download it from the Reports section of the app "
                    + "at /api/reports/" + row.id() + "/download.";
        } catch (Exception ex) {
            return "Could not generate the tax report: " + ex.getMessage();
        }
    }
}
