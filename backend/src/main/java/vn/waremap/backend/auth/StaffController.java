package vn.waremap.backend.auth;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;
import java.util.Map;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;
import vn.waremap.backend.auth.StaffService.*;
import vn.waremap.backend.common.http.ApiResponse;
import vn.waremap.backend.common.http.PageResponse;
import vn.waremap.backend.common.http.PagingRequest;

@RestController
@RequestMapping("/api/v1")
public class StaffController {
    private static final String TEAM = "/organizations/{orgId}/staff";
    private static final String TOKEN = "[A-Za-z0-9_-]{43}";

    record Invite(@Email @NotBlank @Size(max = 254) String email, @NotEmpty Map<UUID, @NotNull Role> roles) {}
    record ChangeRoles(@NotNull UUID revision, @NotNull Map<UUID, @NotNull Role> roles) {}
    record ChangeStatus(@NotNull UUID revision, @NotNull Boolean enabled) {}
    record Preview(@NotNull @Pattern(regexp = TOKEN) String token) {}
    record Accept(@NotNull @Pattern(regexp = TOKEN) String token, @NotBlank @Size(max = 256) String password) {}

    private final StaffService staff;

    public StaffController(StaffService staff) {
        this.staff = staff;
    }

    @GetMapping(TEAM)
    ApiResponse<PageResponse<Staff>> list(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID orgId,
            @Valid @ModelAttribute PagingRequest page, HttpServletRequest request) {
        return ApiResponse.of(staff.list(user.id(), orgId, page), request);
    }

    @PostMapping(TEAM + "/invitations")
    @ResponseStatus(HttpStatus.CREATED)
    ApiResponse<Invitation> invite(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID orgId,
            @Valid @RequestBody Invite input, HttpServletRequest request) {
        return ApiResponse.of(staff.invite(user.id(), orgId, input.email(), input.roles()), request);
    }

    @DeleteMapping(TEAM + "/invitations/{id}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void revoke(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID orgId, @PathVariable UUID id) {
        staff.revoke(user.id(), orgId, id);
    }

    @PutMapping(TEAM + "/{id}/roles")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void roles(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID orgId, @PathVariable UUID id,
            @Valid @RequestBody ChangeRoles input) {
        staff.update(user.id(), orgId, id, input.revision(), input.roles(), null);
    }

    @PutMapping(TEAM + "/{id}/status")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void status(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID orgId, @PathVariable UUID id,
            @Valid @RequestBody ChangeStatus input) {
        staff.update(user.id(), orgId, id, input.revision(), null, input.enabled());
    }

    @PostMapping("/invitations/preview")
    ApiResponse<InviteInfo> preview(@Valid @RequestBody Preview input, HttpServletRequest request) {
        return ApiResponse.of(staff.preview(input.token()), request);
    }

    @PostMapping("/invitations/accept")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void accept(@Valid @RequestBody Accept input) {
        staff.accept(input.token(), input.password());
    }
}
