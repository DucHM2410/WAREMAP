package vn.waremap.backend.auth;

import java.util.List;
import java.util.Locale;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.core.userdetails.UserDetailsService;
import org.springframework.security.core.userdetails.UsernameNotFoundException;
import org.springframework.stereotype.Service;
import vn.waremap.backend.common.exception.ApiException;

@Service
public class AccountAccess implements UserDetailsService {

    public enum Action { VIEW, WRITE, APPROVE }
    public record Organization(UUID orgId, String orgName, String planCode, Long warehouseLimit,
                               Long staffLimit, java.time.OffsetDateTime endsAt) {}

    public record Settings(UUID orgId, String orgName, String industryCode, UUID revision) {}

    List<Settings> organizationSettings(WareMapUser user) {
        return jdbc.sql("SELECT * FROM waremap.organization_settings(?)")
                .param(user.id()).query(Settings.class).list();
    }

    boolean isPlatformAdmin(WareMapUser user) {
        return jdbc.sql("SELECT waremap.is_platform_admin(?)").param(user.id()).query(Boolean.class).single();
    }

    List<Organization> organizationsManagedBy(WareMapUser user) {
        return jdbc.sql("SELECT * FROM waremap.owner_plans(?)")
                .param(user.id()).query(Organization.class).list();
    }

    public record WarehousePermissions(UUID orgId, String orgName, UUID warehouseId, String warehouseName,
                                       String roleCode, boolean canWrite, boolean canApprove) {
        // The database only returns warehouses with VIEW access.
        public boolean allows(Action action) {
            return switch (action) {
                case VIEW -> true;
                case WRITE -> canWrite;
                case APPROVE -> canApprove;
            };
        }
    }

    private final JdbcClient jdbc;

    public AccountAccess(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public WareMapUser loadUserByUsername(String username) {
        String email = username.strip().toLowerCase(Locale.ROOT);
        return jdbc.sql("SELECT * FROM waremap.login_account(?)")
                .param(email)
                .query((rs, row) -> new WareMapUser(rs.getObject("user_id", UUID.class), email,
                        rs.getString("password_hash"), rs.getObject("session_version", UUID.class)))
                .optional().orElseThrow(() -> new UsernameNotFoundException("Invalid credentials"));
    }

    public boolean isActive(WareMapUser user) {
        return jdbc.sql("SELECT waremap.session_active(?, ?)")
                .params(user.id(), user.sessionVersion()).query(Boolean.class).single();
    }

    List<WarehousePermissions> warehouses(WareMapUser user) {
        return jdbc.sql("SELECT * FROM waremap.warehouse_permissions(?, NULL, NULL)")
                .param(user.id()).query(WarehousePermissions.class).list();
    }

    public WarehousePermissions require(WareMapUser user, UUID orgId, UUID warehouseId, Action action) {
        return jdbc.sql("SELECT * FROM waremap.warehouse_permissions(?, ?, ?)")
                .params(user.id(), orgId, warehouseId).query(WarehousePermissions.class)
                .optional().filter(grant -> grant.allows(action))
                .orElseThrow(() -> new ApiException(HttpStatus.FORBIDDEN, "ACCESS_DENIED",
                        "Bạn không có quyền thực hiện thao tác tại kho này."));
    }
}
