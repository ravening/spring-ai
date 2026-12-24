package com.example.bankazure.kids;

import java.math.BigDecimal;
import java.util.List;
import java.util.Map;

import com.example.bankazure.auth.AuthSupport;
import com.example.bankazure.bank.BankStore.TransferResult;
import com.example.bankazure.kids.KidsAccountService.ProjectionPoint;
import com.example.bankazure.users.UserDirectory;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/** REST surface for custodial kids accounts (parent-controlled until the child turns 18). */
@RestController
@RequestMapping("/api/kids")
public class KidsController {

    private final KidsAccountService kids;
    private final UserDirectory users;

    public KidsController(KidsAccountService kids, UserDirectory users) {
        this.kids = kids;
        this.users = users;
    }

    public record CreateKidsRequest(String childName, String birthDate) {
    }

    public record DepositRequest(String fromAccountId, BigDecimal amount) {
    }

    @GetMapping("/accounts")
    public List<KidsAccount> list(HttpServletRequest http, @RequestParam(required = false) String userId) {
        return kids.listForParent(AuthSupport.currentUserId(http, userId));
    }

    @PostMapping("/accounts")
    public KidsAccount create(HttpServletRequest http, @RequestParam(required = false) String userId,
            @RequestBody CreateKidsRequest request) {
        String user = AuthSupport.currentUserId(http, userId);
        users.resolve(user);
        return kids.createForUser(user, request.childName(), java.time.LocalDate.parse(request.birthDate().trim()));
    }

    @PostMapping("/accounts/{id}/deposit")
    public TransferResult deposit(HttpServletRequest http, @PathVariable String id,
            @RequestParam(required = false) String userId, @RequestBody DepositRequest request) {
        return kids.deposit(AuthSupport.currentUserId(http, userId), request.fromAccountId(), id, request.amount());
    }

    @GetMapping("/accounts/{id}/projection")
    public List<ProjectionPoint> projection(HttpServletRequest http, @PathVariable String id,
            @RequestParam(required = false) String userId,
            @RequestParam(defaultValue = "100") BigDecimal monthlyAmount,
            @RequestParam(defaultValue = "20") int years,
            @RequestParam(defaultValue = "7") double annualReturnPct) {
        kids.requireOwned(AuthSupport.currentUserId(http, userId), id);
        return kids.projection(monthlyAmount, years, annualReturnPct);
    }

    @GetMapping("/accounts/{id}")
    public Map<String, Object> details(HttpServletRequest http, @PathVariable String id,
            @RequestParam(required = false) String userId) {
        KidsAccount account = kids.requireOwned(AuthSupport.currentUserId(http, userId), id);
        return Map.of("accountId", account.accountId(), "childName", account.childName(),
                "birthDate", account.birthDate().toString(),
                "age", account.age(java.time.LocalDate.now()),
                "balance", account.balance().toPlainString(), "currency", account.currency(),
                "adult", account.adult());
    }
}
