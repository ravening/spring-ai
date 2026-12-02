package com.example.bankazure.auth;

import jakarta.servlet.http.HttpServletRequest;

import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.oauth2.jwt.Jwt;

/**
 * Single place where controllers decide which userId a request acts as. The verified
 * identity comes from the demo token interceptor ({@link AuthInterceptor}) or, when
 * Entra ID security is enabled, from the validated JWT: a custom {@code bank_user}
 * claim wins, then {@code preferred_username}, then the Entra object id ({@code oid}).
 * Only when neither is present does the client-supplied userId apply (demo mode).
 */
public final class AuthSupport {

    private AuthSupport() {
    }

    public static String currentUserId(HttpServletRequest request, String supplied) {
        Object verified = request.getAttribute(AuthInterceptor.USER_ID_ATTRIBUTE);
        if (verified instanceof String userId) {
            return userId;
        }
        String entraUserId = entraUserId();
        return entraUserId != null ? entraUserId : supplied;
    }

    public static boolean authenticated(HttpServletRequest request) {
        return request.getAttribute(AuthInterceptor.USER_ID_ATTRIBUTE) != null || entraUserId() != null;
    }

    private static String entraUserId() {
        Authentication authentication = SecurityContextHolder.getContext().getAuthentication();
        if (authentication instanceof Jwt jwt) {
            for (String claim : new String[] { "bank_user", "preferred_username", "oid" }) {
                Object value = jwt.getClaim(claim);
                if (value instanceof String userId && !userId.isBlank()) {
                    return userId;
                }
            }
            return authentication.getName();
        }
        return null;
    }
}
