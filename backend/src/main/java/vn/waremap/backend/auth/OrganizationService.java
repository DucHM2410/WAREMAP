package vn.waremap.backend.auth;

import java.time.OffsetDateTime;
import java.util.UUID;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;
import vn.waremap.backend.common.http.PageResponse;
import vn.waremap.backend.common.http.PagingRequest;

@Service
public class OrganizationService {
    public record AuditEvent(UUID id, OffsetDateTime occurredAt, UUID actorId, String actorEmail,
            String action, UUID objectId, String targetName, String result, String previousIndustry,
            String industry, String reason, JsonNode previousRoles, JsonNode roles) {}

    private final JdbcClient jdbc;
    private final ObjectMapper json;

    public OrganizationService(JdbcClient jdbc, ObjectMapper json) {
        this.jdbc = jdbc;
        this.json = json;
    }

    public void setIndustry(UUID actor, UUID org, UUID revision, String industryCode, String reason) {
        jdbc.sql("SELECT waremap.set_industry(?,?,?,?,?)")
                .params(actor, org, revision, industryCode, reason == null ? null : reason.strip())
                .query().singleRow();
    }

    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public PageResponse<AuditEvent> audit(UUID actor, UUID org, PagingRequest page) {
        long total = jdbc.sql("SELECT count(*) FROM waremap.management_audit(?,?::uuid)")
                .params(actor, org).query(Long.class).single();
        var events = jdbc.sql("""
                SELECT * FROM waremap.management_audit(?,?::uuid)
                ORDER BY occurred_at DESC, id DESC LIMIT ? OFFSET ?
                """).params(actor, org, page.size(), page.offset())
                .query((rs, index) -> new AuditEvent(rs.getObject("id", UUID.class),
                        rs.getObject("occurred_at", OffsetDateTime.class), rs.getObject("actor_id", UUID.class),
                        rs.getString("actor_email"), rs.getString("action"), rs.getObject("object_id", UUID.class),
                        rs.getString("target_name"), rs.getString("result"), rs.getString("previous_industry"),
                        rs.getString("industry"), rs.getString("reason"), roles(rs.getString("previous_roles")),
                        roles(rs.getString("roles"))))
                .list();
        return PageResponse.of(events, page, total);
    }

    private JsonNode roles(String value) {
        return value == null ? null : json.readTree(value);
    }
}
