package com.example.bankazure.proactive;

/** A proactive analysis: runs for one user and produces a storable insight. */
public interface Analyzer {

    /** Insight type, e.g. SPENDING, PORTFOLIO. Matches bank.proactive.analyses keys. */
    String type();

    /** Notification preference category, e.g. "spending", "portfolio". */
    String category();

    Insight analyze(String userId);
}
