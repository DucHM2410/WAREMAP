package vn.waremap.backend;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.crypto.password.Pbkdf2PasswordEncoder;
import org.springframework.security.web.AuthenticationEntryPoint;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.authentication.AnonymousAuthenticationFilter;
import org.springframework.security.web.authentication.logout.HttpStatusReturningLogoutSuccessHandler;
import tools.jackson.databind.ObjectMapper;
import vn.waremap.backend.auth.AccountAccess;
import vn.waremap.backend.auth.SessionValidationFilter;
import vn.waremap.backend.common.exception.ApiProblems;

@Configuration(proxyBeanMethods = false)
class SecurityConfiguration {

    @Bean
    PasswordEncoder passwordEncoder() {
        return Pbkdf2PasswordEncoder.defaultsForSpringSecurity_v5_8();
    }

    @Bean
    SecurityFilterChain securityFilterChain(HttpSecurity http, ObjectMapper json, AccountAccess accounts) {
        AuthenticationEntryPoint authenticationRequired = (request, response, failure) -> {
            response.setStatus(HttpStatus.UNAUTHORIZED.value());
            response.setContentType(MediaType.APPLICATION_PROBLEM_JSON_VALUE);
            json.writeValue(response.getOutputStream(), ApiProblems.create(HttpStatus.UNAUTHORIZED,
                    "AUTHENTICATION_REQUIRED", "Bạn cần đăng nhập để thực hiện yêu cầu.", request));
        };
        return http
                .requestCache(cache -> cache.disable())
                .addFilterBefore(new SessionValidationFilter(accounts), AnonymousAuthenticationFilter.class)
                .formLogin(login -> login
                        .loginPage("/api/v1/auth/login")
                        .loginProcessingUrl("/api/v1/auth/login")
                        .usernameParameter("email")
                        .successHandler((request, response, auth) -> response.setStatus(HttpStatus.NO_CONTENT.value()))
                        .failureHandler((request, response, failure) -> {
                            response.setStatus(HttpStatus.UNAUTHORIZED.value());
                            response.setContentType(MediaType.APPLICATION_PROBLEM_JSON_VALUE);
                            json.writeValue(response.getOutputStream(), ApiProblems.create(HttpStatus.UNAUTHORIZED,
                                    "INVALID_CREDENTIALS", "Email hoặc mật khẩu không hợp lệ.", request));
                        }))
                .logout(logout -> logout.logoutUrl("/api/v1/auth/logout")
                        .logoutSuccessHandler(new HttpStatusReturningLogoutSuccessHandler(HttpStatus.NO_CONTENT)))
                .authorizeHttpRequests(requests -> requests
                        .requestMatchers(HttpMethod.GET, "/actuator/health", "/api/v1/auth/csrf").permitAll()
                        .requestMatchers(HttpMethod.POST, "/api/v1/invitations/preview",
                                "/api/v1/invitations/accept", "/api/v1/registrations",
                                "/api/v1/registrations/status", "/api/v1/registrations/supplement").permitAll()
                        .requestMatchers("/api/v1/admin/registrations",
                                "/api/v1/admin/registrations/*/review").authenticated()
                        .requestMatchers("/api/v1/organizations/{orgId}/staff",
                                "/api/v1/organizations/{orgId}/staff/**").authenticated()
                        .requestMatchers(HttpMethod.PUT, "/api/v1/organizations/{orgId}/industry").authenticated()
                        .requestMatchers(HttpMethod.GET,
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/receipts",
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/receipts/{receiptId}",
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/suppliers",
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/skus",
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/skus/{skuId}/options").authenticated()
                        .requestMatchers(HttpMethod.POST,
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/receipts/{receiptId}/cancel",
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/suppliers",
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving/receipts").authenticated()
                        .requestMatchers(HttpMethod.GET, "/api/v1/admin/audit",
                                "/api/v1/organizations/{orgId}/audit").authenticated()
                        .requestMatchers(HttpMethod.GET, "/api/v1/me",
                                "/api/v1/organizations/{orgId}/warehouses/{warehouseId}/permissions").authenticated()
                        .anyRequest().denyAll())
                .exceptionHandling(errors -> errors.authenticationEntryPoint(authenticationRequired)
                        .accessDeniedHandler((request, response, failure) -> {
                            response.setStatus(HttpStatus.FORBIDDEN.value());
                            response.setContentType(MediaType.APPLICATION_PROBLEM_JSON_VALUE);
                            json.writeValue(response.getOutputStream(), ApiProblems.create(HttpStatus.FORBIDDEN,
                                    "ACCESS_DENIED", "Bạn không có quyền truy cập.", request));
                        }))
                .build();
    }
}
