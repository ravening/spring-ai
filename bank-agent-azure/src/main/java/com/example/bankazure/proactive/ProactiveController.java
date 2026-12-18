package com.example.bankazure.proactive;

import java.util.List;
import java.util.Map;

import com.example.bankazure.auth.AuthSupport;
import com.example.bankazure.proactive.ProactiveStore.InsightRow;
import com.example.bankazure.users.UserDirectory;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * REST surface for stored proactive insights (available even when notifications are
 * muted) and for the per-category notification preferences.
 */
@RestController
@RequestMapping("/api/proactive")
public class ProactiveController {

    private final ProactiveStore store;
    private final NotificationPreferenceService preferences;
    private final ProactiveUserSettingsService settings;
    private final UserDirectory users;

    public ProactiveController(ProactiveStore store, NotificationPreferenceService preferences,
            ProactiveUserSettingsService settings, UserDirectory users) {
        this.store = store;
        this.preferences = preferences;
        this.settings = settings;
        this.users = users;
    }

    @GetMapping("/insights")
    public List<InsightRow> insights(HttpServletRequest http, @RequestParam(required = false) String userId,
            @RequestParam(required = false) String type, @RequestParam(defaultValue = "50") int limit) {
        String user = AuthSupport.currentUserId(http, userId);
        users.resolve(user);
        return store.listInsights(user, type, limit);
    }

    @GetMapping("/preferences")
    public Map<String, Boolean> getPreferences(HttpServletRequest http, @RequestParam(required = false) String userId) {
        return preferences.preferences(AuthSupport.currentUserId(http, userId));
    }

    @PutMapping("/preferences")
    public Map<String, Boolean> putPreferences(HttpServletRequest http, @RequestParam(required = false) String userId,
            @RequestBody Map<String, Boolean> changes) {
        String user = AuthSupport.currentUserId(http, userId);
        preferences.update(user, changes);
        return preferences.preferences(user);
    }

    @GetMapping("/settings")
    public ProactiveUserSettingsService.Settings settings(HttpServletRequest http,
            @RequestParam(required = false) String userId) {
        return settings.settings(AuthSupport.currentUserId(http, userId));
    }

    @PutMapping("/settings")
    public ProactiveUserSettingsService.Settings putSettings(HttpServletRequest http,
            @RequestParam(required = false) String userId,
            @RequestBody ProactiveUserSettingsService.Settings settings) {
        return this.settings.update(AuthSupport.currentUserId(http, userId), settings);
    }
}
