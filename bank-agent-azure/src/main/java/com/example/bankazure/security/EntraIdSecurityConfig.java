package com.example.bankazure.security;

import java.util.ArrayList;
import java.util.List;

import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.method.configuration.EnableMethodSecurity;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.core.GrantedAuthority;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.oauth2.server.resource.authentication.JwtAuthenticationConverter;
import org.springframework.security.oauth2.server.resource.authentication.JwtGrantedAuthoritiesConverter;
import org.springframework.security.web.SecurityFilterChain;

/**
 * Microsoft Entra ID security for the Azure deployment
 * ({@code bank.security.entraid.enabled=true}, set by the {@code azure} profile).
 *
 * <p>The app runs as an OAuth2 resource server: every {@code /api/**} call must carry a
 * valid Entra ID access token (JWT). Tokens are validated against the tenant's signing
 * keys ({@code spring.security.oauth2.resourceserver.jwt.issuer-uri}). App roles from
 * the token's {@code roles} claim are mapped to {@code ROLE_*} authorities, so
 * endpoints can enforce role-based access control with
 * {@code @PreAuthorize("hasRole('BankAdmin')")} (see {@code TransferTools}). The static
 * UI stays public; the browser obtains tokens via the Entra ID SPA flow.</p>
 *
 * <p>When disabled (local dev/tests) the demo {@code AuthInterceptor} token mode is
 * used instead.</p>
 */
@Configuration
@EnableMethodSecurity
@ConditionalOnProperty(prefix = "bank.security.entraid", name = "enabled", havingValue = "true")
public class EntraIdSecurityConfig {

    @Bean
    SecurityFilterChain entraIdSecurityFilterChain(HttpSecurity http,
            JwtAuthenticationConverter entraIdJwtAuthenticationConverter) throws Exception {
        http
                .csrf(csrf -> csrf.disable())
                .cors(Customizer.withDefaults())
                .sessionManagement(session -> session.sessionCreationPolicy(SessionCreationPolicy.STATELESS))
                .authorizeHttpRequests(auth -> auth
                        .requestMatchers("/api/**").authenticated()
                        .anyRequest().permitAll())
                .oauth2ResourceServer(oauth2 -> oauth2.jwt(jwt -> jwt
                        .jwtAuthenticationConverter(entraIdJwtAuthenticationConverter)));
        return http.build();
    }

    /**
     * Maps the token's {@code roles} app-role claim to {@code ROLE_*} authorities and
     * keeps {@code scp} scopes as {@code SCOPE_*} authorities.
     */
    @Bean
    JwtAuthenticationConverter entraIdJwtAuthenticationConverter() {
        JwtGrantedAuthoritiesConverter scopes = new JwtGrantedAuthoritiesConverter();
        scopes.setAuthorityPrefix("SCOPE_");
        scopes.setAuthoritiesClaimName("scp");
        JwtGrantedAuthoritiesConverter roles = new JwtGrantedAuthoritiesConverter();
        roles.setAuthorityPrefix("ROLE_");
        roles.setAuthoritiesClaimName("roles");
        JwtAuthenticationConverter converter = new JwtAuthenticationConverter();
        converter.setJwtGrantedAuthoritiesConverter((Jwt jwt) -> {
            List<GrantedAuthority> authorities = new ArrayList<>();
            authorities.addAll(scopes.convert(jwt));
            authorities.addAll(roles.convert(jwt));
            return authorities;
        });
        return converter;
    }
}
