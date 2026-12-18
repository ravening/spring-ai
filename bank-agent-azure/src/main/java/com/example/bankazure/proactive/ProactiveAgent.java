package com.example.bankazure.proactive;

import com.example.bankazure.notify.NotificationDtos.NotificationEvent;
import com.example.bankazure.notify.NotificationService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

/**
 * Runs one proactive analysis for one user: the analyzer computes the insight, the
 * insight is ALWAYS stored (even when notifications are muted), and a notification
 * with a rich chat message is emitted only when the user's category preference is on.
 */
@Service
public class ProactiveAgent {

    private static final Logger log = LoggerFactory.getLogger(ProactiveAgent.class);

    private final ProactiveStore store;
    private final NotificationPreferenceService preferences;
    private final NotificationService notifications;

    public ProactiveAgent(ProactiveStore store, NotificationPreferenceService preferences,
            NotificationService notifications) {
        this.store = store;
        this.preferences = preferences;
        this.notifications = notifications;
    }

    /** Returns the stored insight id, or Long.MIN_VALUE when deduped (already ran this period). */
    public long run(String userId, Analyzer analyzer) {
        Insight insight;
        try {
            insight = analyzer.analyze(userId);
        } catch (Exception ex) {
            log.warn("Proactive analysis {} failed for {}: {}", analyzer.type(), userId, ex.getMessage());
            return Long.MIN_VALUE;
        }
        long id = store.insertInsight(userId, insight, System.currentTimeMillis());
        if (id == Long.MIN_VALUE) {
            return id;
        }
        if (insight.detail() != null && Boolean.TRUE.equals(insight.detail().get("suppressNotification"))) {
            return id;
        }
        if (!preferences.isEnabled(userId, insight.category())) {
            log.debug("Notification muted for category {} (user {}) — insight stored only", insight.category(), userId);
            return id;
        }
        String conversationId = notifications.recipientConversation(userId);
        String dedupeKey = "proactive:" + userId + ":" + insight.type() + ":" + insight.periodKey();
        notifications.emit(new NotificationEvent(userId, conversationId, "INSIGHT", insight.title(),
                truncate(insight.body()), NotificationService.json(insight.detail()), null, dedupeKey,
                insight.body()));
        return id;
    }

    private static String truncate(String text) {
        if (text == null) {
            return "";
        }
        String flat = text.replaceAll("\\s+", " ").strip();
        return flat.length() > 280 ? flat.substring(0, 277) + "..." : flat;
    }
}
