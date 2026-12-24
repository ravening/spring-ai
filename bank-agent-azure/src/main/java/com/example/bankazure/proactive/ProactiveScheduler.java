package com.example.bankazure.proactive;

import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;

import com.example.bankazure.proactive.ProactiveProperties.AnalysisConfig;
import com.example.bankazure.users.UserDirectory;
import jakarta.annotation.PostConstruct;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.context.annotation.Configuration;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.annotation.Scheduled;

/**
 * Single-instance poller for the proactive agent: every tick, for every customer and
 * every enabled analysis type, runs the analysis when its interval has elapsed since
 * the last stored insight of that type. Analysis always runs (results are stored);
 * only delivery respects the user's mute preferences.
 */
@Configuration
@EnableScheduling
public class ProactiveScheduler {

    private static final Logger log = LoggerFactory.getLogger(ProactiveScheduler.class);

    private final ProactiveProperties properties;
    private final ProactiveAgent agent;
    private final ProactiveStore store;
    private final UserDirectory users;
    private final List<Analyzer> analyzers;
    private final AnalysisPeriods periods;
    private final AtomicBoolean ticking = new AtomicBoolean(false);

    public ProactiveScheduler(ProactiveProperties properties, ProactiveAgent agent, ProactiveStore store,
            UserDirectory users, List<Analyzer> analyzers, AnalysisPeriods periods) {
        this.properties = properties;
        this.agent = agent;
        this.store = store;
        this.users = users;
        this.analyzers = analyzers;
        this.periods = periods;
    }

    @PostConstruct
    void boot() {
        if (properties.enabled()) {
            poll();
        }
    }

    @Scheduled(fixedDelayString = "${bank.proactive.poll-interval:60s}")
    void poll() {
        if (!properties.enabled() || !ticking.compareAndSet(false, true)) {
            return;
        }
        try {
            long now = System.currentTimeMillis();
            for (var user : users.list()) {
                for (Analyzer analyzer : analyzers) {
                    AnalysisConfig config = properties.analysis(analyzer.type());
                    if (config == null || !config.enabled()) {
                        continue;
                    }
                    if (analyzer instanceof CalendarScheduled calendar) {
                        String lastPeriod = store.latestPeriod(user.id(), analyzer.type()).orElse(null);
                        if (!periods.isDue(user.id(), calendar.cadence(), lastPeriod)) {
                            continue;
                        }
                    } else {
                        long intervalMs = config.intervalMinutes() * 60_000L;
                        long lastRun = store.latestRunAt(user.id(), analyzer.type()).orElse(0L);
                        if (lastRun > 0 && now - lastRun < intervalMs) {
                            continue;
                        }
                    }
                    long id = agent.run(user.id(), analyzer);
                    if (id != Long.MIN_VALUE) {
                        log.debug("Proactive {} insight stored for {} (id {})", analyzer.type(), user.id(), id);
                    }
                }
            }
        } catch (Exception ex) {
            log.error("Proactive poll failed", ex);
        } finally {
            ticking.set(false);
        }
    }
}
