package com.example.bankazure.proactive;

import java.time.Clock;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneOffset;
import java.util.UUID;

import com.example.bankazure.users.UserDirectory;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DriverManagerDataSource;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class AnalysisPeriodsTest {

    private ProactiveUserSettingsService settings;

    @BeforeEach
    void setUp() {
        String url = "jdbc:h2:mem:ap_" + UUID.randomUUID() + ";DB_CLOSE_DELAY=-1";
        JdbcTemplate jdbc = new JdbcTemplate(new DriverManagerDataSource(url, "sa", ""));
        ProactiveStore store = new ProactiveStore(jdbc);
        store.createTables();
        settings = new ProactiveUserSettingsService(store, new UserDirectory(), "UTC", false);
    }

    @Test
    void computesPreviousCompletedPeriods() {
        AnalysisPeriods periods = at("2026-01-15T10:00:00Z");

        AnalysisPeriods.Period weekly = periods.previous("alice", AnalysisCadence.WEEKLY);
        assertEquals("2026-W02", weekly.key());
        assertEquals(LocalDate.of(2026, 1, 5), weekly.start());
        assertEquals(LocalDate.of(2026, 1, 11), weekly.end());
        assertEquals(Instant.parse("2026-01-12T09:00:00Z"), weekly.deliveryAt().toInstant());

        AnalysisPeriods.Period monthly = periods.previous("alice", AnalysisCadence.MONTHLY);
        assertEquals("2025-12", monthly.key());
        assertEquals(LocalDate.of(2025, 12, 1), monthly.start());
        assertEquals(LocalDate.of(2025, 12, 31), monthly.end());

        AnalysisPeriods.Period yearly = periods.previous("alice", AnalysisCadence.YEARLY);
        assertEquals("2025", yearly.key());
        assertEquals(LocalDate.of(2025, 1, 1), yearly.start());
        assertEquals(LocalDate.of(2025, 12, 31), yearly.end());
    }

    @Test
    void dueOnlyAfterDeliveryAndOncePerPeriod() {
        AnalysisPeriods early = at("2026-01-01T08:59:00Z");
        assertFalse(early.isDue("alice", AnalysisCadence.YEARLY, null));
        AnalysisPeriods due = at("2026-01-01T09:00:00Z");
        assertTrue(due.isDue("alice", AnalysisCadence.YEARLY, null));
        assertFalse(due.isDue("alice", AnalysisCadence.YEARLY, "2025"));
    }

    @Test
    void deliveryUsesUserTimezone() {
        settings.update("alice", new ProactiveUserSettingsService.Settings("America/New_York", false));
        assertFalse(at("2026-01-01T13:30:00Z").isDue("alice", AnalysisCadence.YEARLY, null));
        assertTrue(at("2026-01-01T14:00:00Z").isDue("alice", AnalysisCadence.YEARLY, null));
    }

    private AnalysisPeriods at(String instant) {
        Clock clock = Clock.fixed(Instant.parse(instant), ZoneOffset.UTC);
        return new AnalysisPeriods(clock, settings);
    }
}
