package vn.waremap.backend.auth;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;
import vn.waremap.backend.auth.OrganizationService.AuditEvent;
import vn.waremap.backend.common.http.ApiResponse;
import vn.waremap.backend.common.http.PageResponse;
import vn.waremap.backend.common.http.PagingRequest;

@RestController
@RequestMapping("/api/v1")
public class OrganizationController {
    record IndustryChange(@NotNull UUID revision, @NotBlank @Size(max = 40) String industryCode,
                          @Size(max = 500) String reason) {}

    private final OrganizationService organizations;

    public OrganizationController(OrganizationService organizations) {
        this.organizations = organizations;
    }

    @PutMapping("/organizations/{orgId}/industry")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void setIndustry(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID orgId,
                     @Valid @RequestBody IndustryChange input) {
        organizations.setIndustry(user.id(), orgId, input.revision(), input.industryCode(), input.reason());
    }

    @GetMapping("/organizations/{orgId}/audit")
    ApiResponse<PageResponse<AuditEvent>> organizationAudit(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @Valid @ModelAttribute PagingRequest page, HttpServletRequest request) {
        return ApiResponse.of(organizations.audit(user.id(), orgId, page), request);
    }

    @GetMapping("/admin/audit")
    ApiResponse<PageResponse<AuditEvent>> platformAudit(@AuthenticationPrincipal WareMapUser user,
            @Valid @ModelAttribute PagingRequest page, HttpServletRequest request) {
        return ApiResponse.of(organizations.audit(user.id(), null, page), request);
    }
}
