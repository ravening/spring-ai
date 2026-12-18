package com.example.bankazure.proactive;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.Locale;
import java.util.Optional;

import com.example.bankazure.data.BankTransaction;
import jakarta.annotation.PostConstruct;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
public class MerchantClassificationStore {

    public record CachedClassification(String category, String group, double confidence) {
    }

    private static final String VERSION = "AI_1";

    private final JdbcTemplate jdbc;

    public MerchantClassificationStore(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @PostConstruct
    void createTables() {
        jdbc.execute("""
                CREATE TABLE IF NOT EXISTS merchant_classifications (
                    user_id VARCHAR(64) NOT NULL,
                    classification_key VARCHAR(64) NOT NULL,
                    category VARCHAR(32) NOT NULL,
                    spending_group VARCHAR(32) NOT NULL,
                    confidence DOUBLE PRECISION NOT NULL,
                    classifier_version VARCHAR(32) NOT NULL,
                    updated_at BIGINT NOT NULL,
                    PRIMARY KEY (user_id, classification_key)
                )
                """);
    }

    public Optional<CachedClassification> find(String userId, String key) {
        return jdbc.query("""
                SELECT category, spending_group, confidence FROM merchant_classifications
                WHERE user_id = ? AND classification_key = ? AND classifier_version = ?
                """, (rs, rowNum) -> new CachedClassification(
                        rs.getString(1), rs.getString(2), rs.getDouble(3)), userId, key, VERSION)
                .stream().findFirst();
    }

    public void save(String userId, String key, CachedClassification classification) {
        int updated = jdbc.update("""
                UPDATE merchant_classifications SET category = ?, spending_group = ?, confidence = ?,
                    classifier_version = ?, updated_at = ?
                WHERE user_id = ? AND classification_key = ?
                """, classification.category(), classification.group(), classification.confidence(),
                VERSION, System.currentTimeMillis(), userId, key);
        if (updated > 0) {
            return;
        }
        try {
            jdbc.update("""
                    INSERT INTO merchant_classifications
                        (user_id, classification_key, category, spending_group, confidence,
                         classifier_version, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """, userId, key, classification.category(), classification.group(),
                    classification.confidence(), VERSION, System.currentTimeMillis());
        } catch (DuplicateKeyException ex) {
            jdbc.update("""
                    UPDATE merchant_classifications SET category = ?, spending_group = ?, confidence = ?,
                        classifier_version = ?, updated_at = ?
                    WHERE user_id = ? AND classification_key = ?
                    """, classification.category(), classification.group(), classification.confidence(),
                    VERSION, System.currentTimeMillis(), userId, key);
        }
    }

    public static String key(BankTransaction transaction) {
        String merchant = normalize(transaction.merchant());
        String description = normalize(transaction.description());
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest((merchant + "\n" + description).getBytes(StandardCharsets.UTF_8));
            return HexFormat.of().formatHex(digest);
        } catch (NoSuchAlgorithmException ex) {
            throw new IllegalStateException("SHA-256 is unavailable", ex);
        }
    }

    private static String normalize(String value) {
        return value == null ? "" : value.strip().toLowerCase(Locale.ROOT).replaceAll("\\s+", " ");
    }
}
