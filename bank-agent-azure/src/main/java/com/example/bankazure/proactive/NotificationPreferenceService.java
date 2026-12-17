package com.example.bankazure.proactive;

import java.util.Map;

import com.example.bankazure.users.UserDirectory;
import org.springframework.stereotype.Service;

/**
 * Per-user, per-category notification opt-outs for proactive insights. Muting a
 * category stops push/inbox delivery only; the analysis itself still runs and is
 * stored, and the reactive agent can return it on request.
 */
@Service
public class NotificationPreferenceService {

    private final ProactiveStore store;
    private final UserDirectory users;

    public NotificationPreferenceService(ProactiveStore store, UserDirectory users) {
        this.store = store;
        this.users = users;
    }

    public Map<String, Boolean> preferences(String userId) {
        users.resolve(userId);
        return store.preferences(userId);
    }

    public void update(String userId, Map<String, Boolean> changes) {
        users.resolve(userId);
        for (Map.Entry<String, Boolean> entry : changes.entrySet()) {
            String category = entry.getKey() == null ? "" : entry.getKey().trim().toLowerCase(java.util.Locale.ROOT);
            if (!ProactiveStore.CATEGORIES.contains(category)) {
                throw new org.springframework.web.server.ResponseStatusException(
                        org.springframework.http.HttpStatus.BAD_REQUEST, "Unknown category '" + category + "'");
            }
            store.setPreference(userId, category, entry.getValue());
        }
    }

    public boolean isEnabled(String userId, String category) {
        return store.isNotificationEnabled(userId, category);
    }
}
