package com.example.bankazure.storage;

import com.azure.identity.DefaultAzureCredentialBuilder;
import com.azure.storage.blob.BlobContainerClient;
import com.azure.storage.blob.BlobServiceClientBuilder;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.web.server.ResponseStatusException;

/**
 * Azure Blob Storage {@link ArtifactStore} for the Azure deployment. Authenticates with
 * the app's managed identity ({@link DefaultAzureCredentialBuilder}); the container is
 * created on startup if missing. Keys map to blob names ({@code uploads/...},
 * {@code audio/...}).
 */
@Component
@ConditionalOnProperty(prefix = "bank.storage", name = "type", havingValue = "blob")
public class BlobArtifactStore implements ArtifactStore {

    private final BlobContainerClient container;

    public BlobArtifactStore(BlobContainerClient bankArtifactsContainer) {
        this.container = bankArtifactsContainer;
    }

    @Override
    public void save(String key, byte[] content, String contentType) {
        container.getBlobClient(key).upload(new java.io.ByteArrayInputStream(content), content.length, true);
        if (contentType != null) {
            container.getBlobClient(key).setHttpHeaders(
                    new com.azure.storage.blob.models.BlobHttpHeaders().setContentType(contentType));
        }
    }

    @Override
    public byte[] load(String key) {
        if (!container.getBlobClient(key).exists()) {
            return null;
        }
        return container.getBlobClient(key).downloadContent().toBytes();
    }

    @Override
    public void delete(String key) {
        container.getBlobClient(key).deleteIfExists();
    }

    @Override
    public boolean exists(String key) {
        return container.getBlobClient(key).exists();
    }

    @Configuration
    @ConditionalOnProperty(prefix = "bank.storage", name = "type", havingValue = "blob")
    static class BlobClientConfig {

        @Bean
        BlobContainerClient bankArtifactsContainer(StorageProperties properties) {
            if (properties.accountName() == null || properties.accountName().isBlank()) {
                throw new ResponseStatusException(HttpStatus.INTERNAL_SERVER_ERROR,
                        "bank.storage.account-name (AZURE_STORAGE_ACCOUNT_NAME) is required when bank.storage.type=blob");
            }
            var service = new BlobServiceClientBuilder()
                    .endpoint("https://" + properties.accountName() + ".blob.core.windows.net")
                    .credential(new DefaultAzureCredentialBuilder().build())
                    .buildClient();
            BlobContainerClient container = service.getBlobContainerClient(properties.container());
            if (!container.exists()) {
                container.create();
            }
            return container;
        }
    }
}
