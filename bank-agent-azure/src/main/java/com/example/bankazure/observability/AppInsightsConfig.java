package com.example.bankazure.observability;

import io.opentelemetry.api.OpenTelemetry;
import io.opentelemetry.sdk.autoconfigure.AutoConfiguredOpenTelemetrySdk;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

/**
 * Application Insights telemetry for the Azure deployment. Enabled when
 * {@code APPLICATIONINSIGHTS_CONNECTION_STRING} is set (Container Apps injects it from
 * the Application Insights resource). The Azure Monitor OpenTelemetry distro
 * ({@code azure-monitor-opentelemetry-autoconfigure}) builds the SDK with the Azure
 * Monitor trace/metric/log exporters; Spring Boot picks up the returned
 * {@link OpenTelemetry} bean for its observation, Micrometer and logging bridges, so
 * HTTP requests, JDBC calls, chat-model calls and logs land in Application Insights.
 *
 * <p>Alternative for container images: attach the distro as a Java agent
 * ({@code -javaagent:azure-monitor-opentelemetry.jar}) and set the same connection
 * string; no code bean is needed then.</p>
 */
@Configuration
@ConditionalOnProperty(name = "applicationinsights.connection-string")
public class AppInsightsConfig {

    @Bean
    OpenTelemetry applicationInsightsOpenTelemetry() {
        return AutoConfiguredOpenTelemetrySdk.initialize().getOpenTelemetrySdk();
    }
}
