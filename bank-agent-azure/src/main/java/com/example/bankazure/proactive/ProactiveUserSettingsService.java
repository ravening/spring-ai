package com.example.bankazure.proactive;

import java.time.DateTimeException;
import java.time.ZoneId;

import com.example.bankazure.users.UserDirectory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

@Service
public class ProactiveUserSettingsService {

    public record Settings(String timezone, boolean aiClassificationEnabled) {
    }

    private final ProactiveStore store;
    private final UserDirectory users;
    private final String defaultTimezone;
    private final boolean defaultAiClassificationEnabled;

    public ProactiveUserSettingsService(
            ProactiveStore store,
            UserDirectory users,
            @Value("${bank.proactive.timezone:UTC}") String defaultTimezone,
            @Value("${bank.proactive.classification.default-user-enabled:true}") boolean defaultAiClassificationEnabled) {
        this.store = store;
        this.users = users;
        this.defaultTimezone = ZoneId.of(defaultTimezone).getId();
        this.defaultAiClassificationEnabled = defaultAiClassificationEnabled;
    }

    public Settings settings(String userId) {
        users.resolve(userId);
        return store.userSettings(userId)
                .map(row -> new Settings(row.timezone(), row.aiClassificationEnabled()))
                .orElseGet(() -> new Settings(defaultTimezone, defaultAiClassificationEnabled));
    }

    public Settings update(String userId, Settings settings) {
        users.resolve(userId);
        if (settings == null || settings.timezone() == null || settings.timezone().isBlank()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "timezone is required");
        }
        try {
            ZoneId.of(settings.timezone());
        } catch (DateTimeException ex) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invalid timezone", ex);
        }
        Settings validated = new Settings(settings.timezone(), settings.aiClassificationEnabled());
        store.saveUserSettings(userId,
                new ProactiveStore.UserSettingsRow(validated.timezone(), validated.aiClassificationEnabled()));
        return validated;
    }

    public ZoneId zone(String userId) {
        return ZoneId.of(settings(userId).timezone());
    }
}
