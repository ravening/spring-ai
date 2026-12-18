package com.example.bankazure.proactive;

import java.util.List;
import java.util.Map;
import java.util.UUID;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class ProactiveStoreTest {

    private ProactiveStore store;

    @BeforeEach
    void setUp() {
        String url = "jdbc:h2:mem:ps_" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1";
        JdbcTemplate jdbc = new JdbcTemplate(new DriverManagerDataSource(url, "sa", ""));
        store = new ProactiveStore(jdbc);
        store.createTables();
    }

    private Insight insight(String type, String period) {
        return new Insight(type, "spending", "Title " + type, "Body of " + type,
                Map.of("k", "v"), period);
    }

    @Test
    void insertIsIdempotentPerUserTypePeriod() {
        long first = store.insertInsight("alice", insight("SPENDING", "2025-01-01"), 1000L);
        long second = store.insertInsight("alice", insight("SPENDING", "2025-01-01"), 2000L);
        long otherDay = store.insertInsight("alice", insight("SPENDING", "2025-01-02"), 3000L);
        long otherUser = store.insertInsight("bob", insight("SPENDING", "2025-01-01"), 4000L);
        assertTrue(first > 0);
        assertEquals(Long.MIN_VALUE, second);
        assertTrue(otherDay > 0);
        assertTrue(otherUser > 0);
    }

    @Test
    void listFiltersByTypeAndOrdersNewestFirst() {
        store.insertInsight("alice", insight("SPENDING", "2025-01-01"), 1000L);
        store.insertInsight("alice", insight("PORTFOLIO", "2025-01-01"), 2000L);
        store.insertInsight("alice", insight("SPENDING", "2025-01-02"), 3000L);
        List<ProactiveStore.InsightRow> all = store.listInsights("alice", null, 50);
        assertEquals(3, all.size());
        assertEquals("SPENDING", all.get(0).type());
        List<ProactiveStore.InsightRow> spending = store.listInsights("alice", "spending", 50);
        assertEquals(2, spending.size());
    }

    @Test
    void preferencesDefaultToEnabledAndCanBeMuted() {
        Map<String, Boolean> initial = store.preferences("alice");
        assertTrue(initial.get("portfolio"));
        assertTrue(store.isNotificationEnabled("alice", "kids"));
        store.setPreference("alice", "portfolio", false);
        assertFalse(store.isNotificationEnabled("alice", "portfolio"));
        assertTrue(store.isNotificationEnabled("alice", "kids"));
        assertFalse(store.preferences("alice").get("portfolio"));
    }

    @Test
    void latestRunAtTracksNewestInsight() {
        assertTrue(store.latestRunAt("alice", "SPENDING").isEmpty());
        store.insertInsight("alice", insight("SPENDING", "2025-01-01"), 1000L);
        store.insertInsight("alice", insight("SPENDING", "2025-01-02"), 5000L);
        assertEquals(5000L, store.latestRunAt("alice", "SPENDING").orElseThrow());
    }

    @Test
    void latestPeriodAndUserSettingsArePersistent() {
        store.insertInsight("alice", insight("WEEKLY_SPENDING", "2025-W01"), 1000L);
        store.insertInsight("alice", insight("WEEKLY_SPENDING", "2025-W02"), 2000L);
        assertEquals("2025-W02", store.latestPeriod("alice", "WEEKLY_SPENDING").orElseThrow());

        assertTrue(store.userSettings("alice").isEmpty());
        store.saveUserSettings("alice", new ProactiveStore.UserSettingsRow("Europe/Berlin", false));
        ProactiveStore.UserSettingsRow settings = store.userSettings("alice").orElseThrow();
        assertEquals("Europe/Berlin", settings.timezone());
        assertFalse(settings.aiClassificationEnabled());
        assertTrue(store.preferences("alice").containsKey("weekly"));
        assertTrue(store.preferences("alice").containsKey("yearly"));
    }
}
