package com.example.bankazure.report;

import java.math.BigDecimal;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.UUID;

import com.example.bankazure.bank.BankStore;
import com.example.bankazure.data.BankData;
import com.example.bankazure.invest.InstrumentCatalog;
import com.example.bankazure.invest.InvestmentService;
import com.example.bankazure.kids.KidsAccountService;
import com.example.bankazure.users.UserDirectory;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ReportTest {

    private TaxReportService reports;

    @BeforeEach
    void setUp() {
        String url = "jdbc:h2:mem:rep_" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1";
        JdbcTemplate jdbc = new JdbcTemplate(new DriverManagerDataSource(url, "sa", ""));
        UserDirectory users = new UserDirectory();
        BankData bankData = new BankData(users);
        BankStore bankStore = new BankStore(jdbc, bankData, users);
        bankStore.createTables();
        KidsAccountService kids = new KidsAccountService(jdbc, bankStore, users);
        kids.createTables();
        InvestmentService investments = new InvestmentService(jdbc, bankStore, new InstrumentCatalog(),
                users, kids, BigDecimal.valueOf(10000));
        investments.createTables();
        reports = new TaxReportService(jdbc, bankData, bankStore, investments, kids, users);
        reports.createTables();
    }

    @Test
    void simplePdfWriterProducesValidPdfStructure() {
        byte[] pdf = SimplePdfWriter.write("Tax summary 2025", List.of("Hello (world) \\ test", "Second line"));
        String head = new String(pdf, 0, Math.min(8, pdf.length), StandardCharsets.ISO_8859_1);
        assertTrue(head.startsWith("%PDF-1.4"), "PDF must start with header");
        String tail = new String(pdf, StandardCharsets.ISO_8859_1);
        assertTrue(tail.contains("%%EOF"), "PDF must end with EOF marker");
        assertTrue(tail.contains("xref"), "PDF must contain xref table");
        assertTrue(pdf.length > 200);
    }

    @Test
    void csvReportContainsBankAndKidsSections() {
        var row = reports.generate("alice", 0, "csv", "all");
        assertTrue(row.filename().endsWith(".csv"));
        var file = reports.load("alice", row.id());
        String csv = new String(file.content(), StandardCharsets.UTF_8);
        assertTrue(csv.contains("SECTION,Regular bank account"));
        assertTrue(csv.contains("SECTION,Investments"));
        assertTrue(csv.contains("SECTION,Kids accounts"));
        assertTrue(csv.contains("Emma Anderson"));
        assertEquals("text/csv", file.contentType());
    }

    @Test
    void pdfReportHasPdfContentType() {
        var row = reports.generate("alice", 2025, "pdf", "bank");
        var file = reports.load("alice", row.id());
        assertEquals("application/pdf", file.contentType());
        assertTrue(new String(file.content(), 0, 5, StandardCharsets.ISO_8859_1).startsWith("%PDF-"));
    }

    @Test
    void rejectsBadFormatAndScopeAndCrossUserAccess() {
        assertThrows(Exception.class, () -> reports.generate("alice", 2025, "xlsx", "all"));
        assertThrows(Exception.class, () -> reports.generate("alice", 2025, "csv", "nope"));
        var row = reports.generate("alice", 2025, "csv", "all");
        assertThrows(Exception.class, () -> reports.load("bob", row.id()));
    }

    @Test
    void listReturnsGeneratedReports() {
        reports.generate("alice", 2025, "csv", "all");
        reports.generate("alice", 2025, "pdf", "invest");
        assertEquals(2, reports.list("alice").size());
    }
}
