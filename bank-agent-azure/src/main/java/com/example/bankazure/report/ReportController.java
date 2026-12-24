package com.example.bankazure.report;

import java.util.List;

import com.example.bankazure.auth.AuthSupport;
import com.example.bankazure.report.TaxReportService.ReportFile;
import com.example.bankazure.report.TaxReportService.ReportRow;
import com.example.bankazure.users.UserDirectory;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** Generate and download tax-purpose summary files (CSV or PDF). */
@RestController
@RequestMapping("/api/reports")
public class ReportController {

    private final TaxReportService reports;
    private final UserDirectory users;

    public ReportController(TaxReportService reports, UserDirectory users) {
        this.reports = reports;
        this.users = users;
    }

    @PostMapping("/tax")
    public ReportRow generateTax(HttpServletRequest http, @RequestParam(required = false) String userId,
            @RequestParam(defaultValue = "0") int year,
            @RequestParam(defaultValue = "csv") String format,
            @RequestParam(defaultValue = "all") String scope) {
        String user = AuthSupport.currentUserId(http, userId);
        users.resolve(user);
        return reports.generate(user, year, format, scope);
    }

    @GetMapping
    public List<ReportRow> list(HttpServletRequest http, @RequestParam(required = false) String userId) {
        return reports.list(AuthSupport.currentUserId(http, userId));
    }

    @GetMapping("/{id}/download")
    public ResponseEntity<byte[]> download(HttpServletRequest http, @PathVariable String id,
            @RequestParam(required = false) String userId) {
        ReportFile file = reports.load(AuthSupport.currentUserId(http, userId), id);
        return ResponseEntity.ok()
                .contentType(MediaType.parseMediaType(file.contentType()))
                .header(HttpHeaders.CONTENT_DISPOSITION, "attachment; filename=\"" + file.meta().filename() + "\"")
                .body(file.content());
    }
}
