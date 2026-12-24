package com.example.bankazure.knowledge;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "bank.rag")
public record KnowledgeProperties(
        boolean enabled,
        int topK,
        double similarityThreshold,
        int chunkSize,
        String vectorStore,
        String vectorStoreFile,
        String azureIndexName,
        String classpathDocsLocation) {
}
