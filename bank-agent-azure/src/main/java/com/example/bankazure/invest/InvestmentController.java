package com.example.bankazure.invest;

import java.util.List;
import java.util.Map;

import com.example.bankazure.auth.AuthSupport;
import com.example.bankazure.invest.InvestmentService.AccountPortfolio;
import com.example.bankazure.invest.InvestmentService.OrderRow;
import com.example.bankazure.jobs.JobDtos.JobDto;
import com.example.bankazure.jobs.JobService;
import com.example.bankazure.users.UserDirectory;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** REST surface for instruments, portfolios and investment plans (recurring invest jobs). */
@RestController
@RequestMapping("/api/invest")
public class InvestmentController {

    private final InstrumentCatalog instruments;
    private final InvestmentService investments;
    private final JobService jobs;
    private final UserDirectory users;

    public InvestmentController(InstrumentCatalog instruments, InvestmentService investments,
            JobService jobs, UserDirectory users) {
        this.instruments = instruments;
        this.investments = investments;
        this.jobs = jobs;
        this.users = users;
    }

    @GetMapping("/instruments")
    public List<Instrument> instruments(HttpServletRequest http, @RequestParam(required = false) String userId) {
        users.resolve(AuthSupport.currentUserId(http, userId));
        return instruments.list();
    }

    @GetMapping("/sectors")
    public List<Map.Entry<String, Double>> sectors(HttpServletRequest http,
            @RequestParam(required = false) String userId) {
        users.resolve(AuthSupport.currentUserId(http, userId));
        return instruments.sectorOverview();
    }

    @GetMapping("/portfolio")
    public List<AccountPortfolio> portfolio(HttpServletRequest http, @RequestParam(required = false) String userId) {
        return investments.portfolio(AuthSupport.currentUserId(http, userId));
    }

    @GetMapping("/portfolio/family")
    public Map<String, Object> family(HttpServletRequest http, @RequestParam(required = false) String userId) {
        return investments.familySummary(AuthSupport.currentUserId(http, userId));
    }

    @GetMapping("/orders")
    public List<OrderRow> orders(HttpServletRequest http, @RequestParam(required = false) String userId,
            @RequestParam(defaultValue = "50") int limit) {
        return investments.orders(AuthSupport.currentUserId(http, userId), limit);
    }

    @GetMapping("/plans")
    public List<JobDto> plans(HttpServletRequest http, @RequestParam(required = false) String userId) {
        String user = AuthSupport.currentUserId(http, userId);
        return jobs.listForUser(user, null, null).stream().filter(j -> "invest".equals(j.type())).toList();
    }

    @PostMapping("/plans/{id}/pause")
    public JobDto pause(HttpServletRequest http, @PathVariable String id, @RequestParam(required = false) String userId) {
        String user = AuthSupport.currentUserId(http, userId);
        return jobs.updateForUser(user, id, new com.example.bankazure.jobs.JobDtos.UpdateJobRequest(
                user, null, null, null, null, null, null, "PAUSED"));
    }

    @PostMapping("/plans/{id}/resume")
    public JobDto resume(HttpServletRequest http, @PathVariable String id, @RequestParam(required = false) String userId) {
        String user = AuthSupport.currentUserId(http, userId);
        return jobs.updateForUser(user, id, new com.example.bankazure.jobs.JobDtos.UpdateJobRequest(
                user, null, null, null, null, null, null, "PENDING"));
    }

    @PostMapping("/plans/{id}/cancel")
    public Map<String, String> cancel(HttpServletRequest http, @PathVariable String id,
            @RequestParam(required = false) String userId) {
        jobs.cancelForUser(AuthSupport.currentUserId(http, userId), id);
        return Map.of("id", id, "status", "CANCELLED");
    }
}
