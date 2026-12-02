package com.example.bankazure.keyvault;

import java.util.HashMap;
import java.util.Map;

import com.azure.identity.DefaultAzureCredentialBuilder;
import com.azure.security.keyvault.secrets.SecretClient;
import com.azure.security.keyvault.secrets.SecretClientBuilder;
import com.azure.security.keyvault.secrets.models.SecretProperties;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.env.EnvironmentPostProcessor;
import org.springframework.core.Ordered;
import org.springframework.core.env.ConfigurableEnvironment;
import org.springframework.core.env.MapPropertySource;
import org.springframework.core.env.StandardEnvironment;
import org.springframework.util.StringUtils;

/**
 * Loads all secrets from Azure Key Vault into the Spring {@code Environment} when
 * {@code bank.keyvault.enabled=true} (set by the {@code azure} profile) and
 * {@code AZURE_KEY_VAULT_NAME} names the vault. Authentication uses the app's managed
 * identity via {@link DefaultAzureCredentialBuilder}, so no secret is stored in code,
 * config or environment variables.
 *
 * <p>Secret names use {@code -} as separator (Key Vault naming rule); they are exposed
 * as properties with {@code -} replaced by {@code _} (env-style, e.g.
 * {@code AZURE-OPENAI-API-KEY} becomes {@code AZURE_OPENAI_API_KEY}) and additionally
 * with {@code --} mapped to {@code .} for relaxed binding. The property source sits
 * right after system environment variables, so real env vars still win.</p>
 */
public class KeyVaultSecretsEnvironmentPostProcessor implements EnvironmentPostProcessor, Ordered {

    static final String PROPERTY_SOURCE_NAME = "azureKeyVaultSecrets";

    @Override
    public void postProcessEnvironment(ConfigurableEnvironment environment, SpringApplication application) {
        boolean enabled = Boolean.parseBoolean(environment.getProperty("bank.keyvault.enabled", "false"));
        String vaultName = environment.getProperty("AZURE_KEY_VAULT_NAME",
                environment.getProperty("bank.keyvault.name", ""));
        if (!enabled || !StringUtils.hasText(vaultName)) {
            return;
        }
        String vaultUrl = "https://" + vaultName.trim() + ".vault.azure.net";
        SecretClient client = new SecretClientBuilder()
                .vaultUrl(vaultUrl)
                .credential(new DefaultAzureCredentialBuilder().build())
                .buildClient();
        Map<String, Object> secrets = new HashMap<>();
        for (SecretProperties metadata : client.listPropertiesOfSecrets()) {
            String name = metadata.getName();
            String value = client.getSecret(name).getValue();
            secrets.put(name.replace('-', '_'), value);
            secrets.put(name.replace("--", ".").replace('-', '_'), value);
        }
        environment.getPropertySources().addAfter(StandardEnvironment.SYSTEM_ENVIRONMENT_PROPERTY_SOURCE_NAME,
                new MapPropertySource(PROPERTY_SOURCE_NAME, secrets));
    }

    @Override
    public int getOrder() {
        return Ordered.LOWEST_PRECEDENCE;
    }
}
