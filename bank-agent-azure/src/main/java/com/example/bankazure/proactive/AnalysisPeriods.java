package com.example.bankazure.proactive;

import java.time.Clock;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.Year;
import java.time.YearMonth;
import java.time.ZonedDateTime;
import java.time.ZoneId;
import java.time.temporal.TemporalAdjusters;
import java.time.temporal.WeekFields;
import java.util.Locale;

import org.springframework.stereotype.Component;

@Component
public class AnalysisPeriods {

    public record Period(String key, LocalDate start, LocalDate end, ZonedDateTime deliveryAt) {
    }

    private final Clock clock;
    private final ProactiveUserSettingsService settings;

    public AnalysisPeriods(Clock clock, ProactiveUserSettingsService settings) {
        this.clock = clock;
        this.settings = settings;
    }

    public Period previous(String userId, AnalysisCadence cadence) {
        ZoneId zone = settings.zone(userId);
        LocalDate today = LocalDate.now(clock.withZone(zone));
        return switch (cadence) {
            case WEEKLY -> weekly(today, zone);
            case MONTHLY -> monthly(today, zone);
            case YEARLY -> yearly(today, zone);
        };
    }

    public boolean isDue(String userId, AnalysisCadence cadence, String lastPeriod) {
        Period period = previous(userId, cadence);
        if (period.key().equals(lastPeriod)) {
            return false;
        }
        ZoneId zone = settings.zone(userId);
        ZonedDateTime now = ZonedDateTime.now(clock).withZoneSameInstant(zone);
        return !now.isBefore(period.deliveryAt());
    }

    private static Period weekly(LocalDate today, ZoneId zone) {
        LocalDate thisWeek = today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));
        LocalDate start = thisWeek.minusWeeks(1);
        LocalDate end = thisWeek.minusDays(1);
        int year = start.get(WeekFields.ISO.weekBasedYear());
        int week = start.get(WeekFields.ISO.weekOfWeekBasedYear());
        String key = String.format(Locale.ROOT, "%d-W%02d", year, week);
        return new Period(key, start, end, thisWeek.atTime(9, 0).atZone(zone));
    }

    private static Period monthly(LocalDate today, ZoneId zone) {
        YearMonth thisMonth = YearMonth.from(today);
        YearMonth previous = thisMonth.minusMonths(1);
        return new Period(previous.toString(), previous.atDay(1), previous.atEndOfMonth(),
                thisMonth.atDay(1).atTime(9, 0).atZone(zone));
    }

    private static Period yearly(LocalDate today, ZoneId zone) {
        Year previous = Year.of(today.getYear() - 1);
        return new Period(Integer.toString(previous.getValue()), previous.atDay(1), previous.atDay(previous.length()),
                LocalDate.of(today.getYear(), 1, 1).atTime(9, 0).atZone(zone));
    }
}
