package com.example.bankazure.knowledge;

import java.util.List;

import com.azure.identity.DefaultAzureCredentialBuilder;
import com.azure.search.documents.indexes.SearchIndexClient;
import com.azure.search.documents.indexes.SearchIndexClientBuilder;

import org.springframework.ai.embedding.EmbeddingModel;
import org.springframework.ai.vectorstore.SimpleVectorStore;
import org.springframework.ai.vectorstore.VectorStore;
import org.springframework.ai.vectorstore.azure.AzureVectorStore;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpStatus;
import org.springframework.web.server.ResponseStatusException;

/**
 * RAG vector store. {@code bank.rag.vector-store=simple} (default, local dev) uses an
 * in-memory {@link SimpleVectorStore} persisted to a JSON file. {@code azure-search}
 * (the {@code azure} profile) uses Azure AI Search as the production vector database,
 * reached with the app's managed identity.
 */
@Configuration
public class KnowledgeConfig {

    @Bean
    @ConditionalOnProperty(prefix = "bank.rag", name = "vector-store", havingValue = "simple", matchIfMissing = true)
    VectorStore simpleVectorStore(EmbeddingModel embeddingModel) {
        return SimpleVectorStore.builder(embeddingModel).build();
    }

    @Bean
    @ConditionalOnProperty(prefix = "bank.rag", name = "vector-store", havingValue = "azure-search")
    VectorStore azureSearchVectorStore(SearchIndexClient searchIndexClient, EmbeddingModel embeddingModel,
            KnowledgeProperties properties) {
        return AzureVectorStore.builder(searchIndexClient, embeddingModel)
                .indexName(properties.azureIndexName())
                .initializeSchema(true)
                .filterMetadataFields(List.of(
                        AzureVectorStore.MetadataField.text("source"),
                        AzureVectorStore.MetadataField.text("doc_id"),
                        AzureVectorStore.MetadataField.text("filename"),
                        AzureVectorStore.MetadataField.text("scope"),
                        AzureVectorStore.MetadataField.text("conversation_id"),
                        AzureVectorStore.MetadataField.text("user_id")))
                .build();
    }

    @Bean
    @ConditionalOnProperty(prefix = "bank.rag", name = "vector-store", havingValue = "azure-search")
    SearchIndexClient searchIndexClient(KnowledgeProperties properties,
            org.springframework.core.env.Environment environment) {
        String endpoint = environment.getProperty("AZURE_SEARCH_ENDPOINT",
                environment.getProperty("bank.rag.azure-search-endpoint", ""));
        if (endpoint.isBlank()) {
            throw new ResponseStatusException(HttpStatus.INTERNAL_SERVER_ERROR,
                    "AZURE_SEARCH_ENDPOINT is required when bank.rag.vector-store=azure-search");
        }
        return new SearchIndexClientBuilder()
                .endpoint(endpoint)
                .credential(new DefaultAzureCredentialBuilder().build())
                .buildClient();
    }
}
