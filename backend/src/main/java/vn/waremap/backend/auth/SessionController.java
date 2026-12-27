package vn.waremap.backend.auth;

import jakarta.servlet.http.HttpServletRequest;
import java.util.List;
import java.util.UUID;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.web.csrf.CsrfToken;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import vn.waremap.backend.auth.AccountAccess.Action;
import vn.waremap.backend.auth.AccountAccess.WarehousePermissions;
import vn.waremap.backend.common.http.ApiResponse;

@RestController
@RequestMapping("/api/v1")
public class SessionController {
    public record Profile(UUID userId, String email, List<WarehousePermissions> warehouses,
                          List<AccountAccess.Organization> managedOrganizations, boolean platformAdmin,
                          List<AccountAccess.Settings> organizationSettings) {}

    private final AccountAccess accounts;

    public SessionController(AccountAccess accounts) {
        this.accounts = accounts;
    }

    @GetMapping("/auth/csrf")
    ApiResponse<String> csrf(CsrfToken token, HttpServletRequest request) {
        return ApiResponse.of(token.getToken(), request);
    }

    @GetMapping("/me")
    ApiResponse<Profile> profile(@AuthenticationPrincipal WareMapUser user, HttpServletRequest request) {
        return ApiResponse.of(new Profile(user.id(), user.getUsername(), accounts.warehouses(user),
                accounts.organizationsManagedBy(user), accounts.isPlatformAdmin(user),
                accounts.organizationSettings(user)), request);
    }

    @GetMapping("/organizations/{orgId}/warehouses/{warehouseId}/permissions")
    ApiResponse<WarehousePermissions> permissions(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @RequestParam(defaultValue = "VIEW") Action action, HttpServletRequest request) {
        return ApiResponse.of(accounts.require(user, orgId, warehouseId, action), request);
    }
}
