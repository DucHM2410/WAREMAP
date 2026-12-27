package vn.waremap.backend.auth;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.web.authentication.logout.SecurityContextLogoutHandler;
import org.springframework.web.filter.OncePerRequestFilter;

public final class SessionValidationFilter extends OncePerRequestFilter {
    private final AccountAccess accounts;
    private final SecurityContextLogoutHandler logout = new SecurityContextLogoutHandler();

    public SessionValidationFilter(AccountAccess accounts) {
        this.accounts = accounts;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws IOException, ServletException {
        var authentication = SecurityContextHolder.getContext().getAuthentication();
        if (authentication != null && authentication.getPrincipal() instanceof WareMapUser user
                && !accounts.isActive(user)) {
            logout.logout(request, response, authentication);
        }
        chain.doFilter(request, response);
    }
}
