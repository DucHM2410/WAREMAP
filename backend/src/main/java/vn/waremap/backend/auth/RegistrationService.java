package vn.waremap.backend.auth;

import java.time.OffsetDateTime;
import java.util.Locale;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import vn.waremap.backend.common.exception.ApiException;
import vn.waremap.backend.common.http.PageResponse;
import vn.waremap.backend.common.http.PagingRequest;

@Service
public class RegistrationService {
    public enum Status { PENDING, NEEDS_INFO, APPROVED, REJECTED }
    public enum Decision { APPROVE, NEEDS_INFO, REJECT, REISSUE }
    public record Receipt(UUID id, String token) {}
    public record Progress(UUID id, String status, String decisionNote, int revision, String planCode,
                           Long warehouseLimit, Long staffLimit, OffsetDateTime endsAt) {}
    public record Registration(UUID id, String companyName, String applicantName, String applicantEmail,
            String requestedPlan, int requestedWarehouses, int requestedStaff, String applicantNote,
            OffsetDateTime submittedAt, String status, String decisionNote, int revision, String planCode,
            Long warehouseLimit, Long staffLimit, OffsetDateTime endsAt, String invitationStatus,
            OffsetDateTime expiresAt) {}
    record Result(UUID organizationId, UUID subscriptionId, UUID invitationId, boolean issued) {}
    public record ReviewResult(UUID organizationId, UUID subscriptionId, UUID invitationId, String token) {}

    private final JdbcClient jdbc;

    public RegistrationService(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    private static void checkPlan(String plan, Integer sites, Integer staff) {
        boolean valid = plan != null && sites != null && staff != null && switch (plan) {
            case "free" -> sites == 1 && staff == 4;
            case "single" -> sites == 1 && staff >= 4 && staff <= 500;
            case "chain" -> sites >= 2 && sites <= 500 && staff >= 18 && staff <= 500;
            default -> false;
        };
        if (!valid) throw new ApiException(HttpStatus.BAD_REQUEST, "INVALID_PLAN",
                "Hãy kiểm tra gói, số kho và hạn mức nhân viên.");
    }

    public Receipt submit(String contact, String email, String company, String plan, int sites, int staff, String note) {
        checkPlan(plan, sites, staff);
        String token = PrivateLinks.generate();
        UUID id = jdbc.sql("SELECT waremap.submit_registration(?,?,?,?,?,?,?,?)")
                .params(PrivateLinks.digest(token), contact.strip(), email.strip().toLowerCase(Locale.ROOT),
                        company.strip(), plan, sites, staff, note == null ? null : note.strip())
                .query(UUID.class).single();
        return new Receipt(id, token);
    }

    public Progress progress(String token) {
        return jdbc.sql("SELECT * FROM waremap.registration_status(?)")
                .param(PrivateLinks.digest(token)).query(Progress.class).optional()
                .orElseThrow(() -> new ApiException(HttpStatus.NOT_FOUND, "REQUEST_NOT_FOUND",
                        "Không tìm thấy yêu cầu đăng ký."));
    }

    public void supplement(String token, int revision, String note) {
        jdbc.sql("SELECT waremap.supplement_registration(?,?,?)")
                .params(PrivateLinks.digest(token), revision, note.strip()).query().singleRow();
    }

    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public PageResponse<Registration> queue(UUID actor, Status status, PagingRequest page) {
        String filter = status == null ? null : status.name();
        long count = jdbc.sql("SELECT count(*) FROM waremap.registration_queue(?,?)")
                .params(actor, filter).query(Long.class).single();
        var rows = jdbc.sql("""
                SELECT * FROM waremap.registration_queue(?,?)
                ORDER BY submitted_at DESC,id LIMIT ? OFFSET ?
                """).params(actor, filter, page.size(), page.offset()).query(Registration.class).list();
        return PageResponse.of(rows, page, count);
    }

    public ReviewResult review(UUID actor, UUID id, int revision, Decision decision, String note,
                               String plan, Integer sites, Integer staff) {
        boolean approving = decision == Decision.APPROVE;
        boolean explain = decision == Decision.NEEDS_INFO || decision == Decision.REJECT;
        if (approving) checkPlan(plan, sites, staff);
        if (explain && (note == null || note.isBlank())) {
            throw new ApiException(HttpStatus.BAD_REQUEST, "NOTE_REQUIRED", "Hãy nhập lý do để người đăng ký biết.");
        }
        String token = approving || decision == Decision.REISSUE ? PrivateLinks.generate() : null;
        var result = jdbc.sql("SELECT * FROM waremap.review_registration(?,?,?,?,?,?,?::integer,?::integer,?)")
                .params(actor, id, revision, decision.name(), explain ? note.strip() : null,
                        approving ? plan : null, approving ? sites : null, approving ? staff : null,
                        token == null ? null : PrivateLinks.digest(token))
                .query(Result.class).single();
        return new ReviewResult(result.organizationId(), result.subscriptionId(), result.invitationId(),
                result.issued() ? token : null);
    }
}
