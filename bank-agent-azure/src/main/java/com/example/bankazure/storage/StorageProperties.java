package com.example.bankazure.storage;

import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Artifact storage settings. {@code type=local} (default, for dev/tests) stores files
 * under {@code local-root}; {@code type=blob} stores them in the Azure Storage Account
 * container {@code container} using the app's managed identity.
 */
@ConfigurationProperties(prefix = "bank.storage")
public record StorageProperties(
        String type,
        String localRoot,
        String accountName,
        String container) {
}
