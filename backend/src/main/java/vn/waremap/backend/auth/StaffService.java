package vn.waremap.backend.auth;

import java.time.OffsetDateTime;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.core.userdetails.UsernameNotFoundException;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;
import vn.waremap.backend.common.exception.ApiException;
import vn.waremap.backend.common.http.PageResponse;
import vn.waremap.backend.common.http.PagingRequest;

@Service
public class StaffService {
    public enum Role { MANAGER, STAFF, SALES }
    public record Staff(UUID id, String email, String status, JsonNode roles, UUID revision, OffsetDateTime expiresAt) {}
    public record Invitation(UUID id, String token) {}
    public record InviteInfo(String email, String orgName, boolean existing) {}

    private final JdbcClient jdbc;
    private final ObjectMapper json;
    private final AccountAccess accounts;
    private final PasswordEncoder encoder;

    public StaffService(JdbcClient jdbc, ObjectMapper json, AccountAccess accounts, PasswordEncoder encoder) {
        this.jdbc = jdbc;
        this.json = json;
        this.accounts = accounts;
        this.encoder = encoder;
    }

    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public PageResponse<Staff> list(UUID actor, UUID org, PagingRequest page) {
        long total = jdbc.sql("SELECT count(*) FROM waremap.staff_directory(?, ?)")
                .params(actor, org).query(Long.class).single();
        var rows = jdbc.sql("""
                SELECT id, email, status, coalesce(roles, '{}'::jsonb) AS roles, revision, expires_at
                FROM waremap.staff_directory(?, ?)
                ORDER BY (status='PENDING') DESC, email, id LIMIT ? OFFSET ?
                """).params(actor, org, page.size(), page.offset())
                .query((rs, index) -> new Staff(rs.getObject("id", UUID.class), rs.getString("email"),
                        rs.getString("status"), json.readTree(rs.getString("roles")),
                        rs.getObject("revision", UUID.class), rs.getObject("expires_at", OffsetDateTime.class)))
                .list();
        return PageResponse.of(rows, page, total);
    }

    public Invitation invite(UUID actor, UUID org, String email, Map<UUID, Role> roles) {
        String token = PrivateLinks.generate();
        UUID id = jdbc.sql("SELECT waremap.invite_staff(?, ?, ?, ?::jsonb, ?)")
                .params(actor, org, email.strip().toLowerCase(Locale.ROOT), json.writeValueAsString(roles), PrivateLinks.digest(token))
                .query(UUID.class).single();
        return new Invitation(id, token);
    }

    public void revoke(UUID actor, UUID org, UUID invite) {
        jdbc.sql("SELECT waremap.revoke_staff_invite(?, ?, ?)").params(actor, org, invite).query().singleRow();
    }

    public void update(UUID actor, UUID org, UUID member, UUID revision, Map<UUID, Role> roles, Boolean enabled) {
        jdbc.sql("SELECT waremap.update_staff(?, ?, ?, ?, ?::jsonb, ?)")
                .params(actor, org, member, revision, roles == null ? null : json.writeValueAsString(roles), enabled)
                .query().singleRow();
    }

    public InviteInfo preview(String token) {
        return jdbc.sql("SELECT * FROM waremap.staff_invite_info(?)").param(PrivateLinks.digest(token))
                .query(InviteInfo.class).optional()
                .orElseThrow(() -> new ApiException(HttpStatus.GONE, "INVITATION_UNAVAILABLE",
                        "Lời mời đã hết hạn, đã được sử dụng hoặc đã bị thu hồi."));
    }

    public void accept(String token, String password) {
        var invite = preview(token);
        UUID userId = null;
        UUID version = null;
        String hash = null;
        if (invite.existing()) {
            var user = verifyExisting(invite.email(), password);
            userId = user.id();
            version = user.sessionVersion();
        } else {
            if (password.length() < 12) {
                throw new ApiException(HttpStatus.BAD_REQUEST, "PASSWORD_TOO_SHORT",
                        "Mật khẩu mới cần ít nhất 12 ký tự.");
            }
            hash = encoder.encode(password);
        }
        jdbc.sql("SELECT waremap.accept_staff_invite(?, ?, ?, ?)")
                .params(PrivateLinks.digest(token), hash, userId, version).query(UUID.class).single();
    }

    private WareMapUser verifyExisting(String email, String password) {
        var failure = new ApiException(HttpStatus.FORBIDDEN, "INVALID_CREDENTIALS",
                "Hãy kiểm tra mật khẩu hiện tại và trạng thái tài khoản.");
        try {
            var user = accounts.loadUserByUsername(email);
            if (!encoder.matches(password, user.getPassword())) throw failure;
            return user;
        } catch (UsernameNotFoundException ex) {
            throw failure;
        }
    }
}
