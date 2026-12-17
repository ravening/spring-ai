package com.example.bankazure.proactive;

import java.util.Map;

/** One proactive analysis result, ready to be stored and optionally notified. */
public record Insight(
        String type,
        String category,
        String title,
        String body,
        Map<String, Object> detail,
        String periodKey) {
}
