package com.example.bankazure;

import org.junit.jupiter.api.Test;
import org.springframework.ai.chat.model.ChatModel;
import org.springframework.ai.openai.OpenAiChatModel;
import org.springframework.ai.openai.OpenAiChatOptions;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.core.env.Environment;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * Boots the bank application with the Azure profile and a dummy key. This
 * verifies the Microsoft Foundry OpenAI properties, the voice azure binding and
 * that the Azure-only beans (Entra ID security, Key Vault, Blob storage, AI
 * Search) stay off when their toggles are disabled. Voice and MCP are disabled,
 * and no model call is made.
 */
@SpringBootTest(properties = {
        "spring.profiles.active=azure",
        "spring.ai.openai.base-url=https://example.openai.azure.com/openai/v1",
        "spring.ai.openai.api-key=test-key",
        // Resolves the azure profile's Entra ID issuer-uri placeholder.
        "AZURE_TENANT_ID=00000000-0000-0000-0000-000000000000",
        // Keep the test on H2 + local artifacts + local vector store: the azure
        // profile points these at PostgreSQL / Blob Storage / Azure AI Search.
        "spring.datasource.url=jdbc:h2:mem:bank-azure-test;DB_CLOSE_DELAY=-1",
        "spring.datasource.driver-class-name=org.h2.Driver",
        "spring.datasource.username=sa",
        "spring.datasource.password=",
        "spring.ai.model.embedding=transformers",
        "bank.storage.type=local",
        "bank.rag.vector-store=simple",
        "bank.rag.vector-store-file=target/test-bank-vector-store-azure.json",
        "bank.security.entraid.enabled=false",
        "bank.keyvault.enabled=false",
        "bank.mcp.enabled=false",
        "bank.mcp.url=http://localhost:8196",
        "bank.jobs.enabled=false",
        "bank.proactive.enabled=false",
        "bank.voice.enabled=false",
        // No Temporal server in tests: create the client but do not start workers.
        "spring.temporal.start-workers=false"
})
class AzureProfileTests {

    @Autowired
    private ChatModel chatModel;

    @Autowired
    private Environment environment;

    @Test
    void contextLoadsWithAzureChatAndVoiceProperties() {
        assertThat(environment.getProperty("spring.ai.openai.microsoft-foundry", Boolean.class)).isTrue();
        assertThat(environment.getProperty("bank.voice.azure.enabled", Boolean.class)).isTrue();
        assertThat(environment.getProperty("bank.voice.azure.mode")).isEqualTo("legacy");
        assertThat(environment.getProperty("bank.storage.type")).isEqualTo("local");
        assertThat(environment.getProperty("bank.rag.vector-store")).isEqualTo("simple");
        assertThat(chatModel).isInstanceOf(OpenAiChatModel.class);
        OpenAiChatOptions options = ((OpenAiChatModel) chatModel).getOptions();
        assertThat(options.getModel()).isEqualTo("gpt-4.1");
    }
}
