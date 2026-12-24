package vn.waremap.backend.auth;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;
import vn.waremap.backend.auth.RegistrationService.*;
import vn.waremap.backend.common.http.ApiResponse;
import vn.waremap.backend.common.http.PageResponse;
import vn.waremap.backend.common.http.PagingRequest;

@RestController
@RequestMapping("/api/v1")
public class RegistrationController {
    private static final String TOKEN = "[A-Za-z0-9_-]{43}";

    record Application(@NotBlank @Size(max=150) String name, @Email @NotBlank @Size(max=254) String email,
            @NotBlank @Size(max=200) String company, @NotBlank String plan, @Positive int warehouses,
            @Positive int staff, @Size(max=2000) String note) {}
    record Lookup(@NotNull @Pattern(regexp=TOKEN) String token) {}
    record Supplement(@NotNull @Pattern(regexp=TOKEN) String token, @Positive int revision,
                      @NotBlank @Size(max=2000) String note) {}
    record Review(@Positive int revision, @NotNull Decision decision, @Size(max=2000) String note,
                  String plan, Integer warehouses, Integer staff) {}

    private final RegistrationService service;

    public RegistrationController(RegistrationService service) {
        this.service = service;
    }

    @PostMapping("/registrations")
    @ResponseStatus(HttpStatus.CREATED)
    ApiResponse<Receipt> submit(@Valid @RequestBody Application input, HttpServletRequest request) {
        return ApiResponse.of(service.submit(input.name(), input.email(), input.company(), input.plan(),
                input.warehouses(), input.staff(), input.note()), request);
    }

    @PostMapping("/registrations/status")
    ApiResponse<Progress> progress(@Valid @RequestBody Lookup input, HttpServletRequest request) {
        return ApiResponse.of(service.progress(input.token()), request);
    }

    @PostMapping("/registrations/supplement")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void supplement(@Valid @RequestBody Supplement input) {
        service.supplement(input.token(), input.revision(), input.note());
    }

    @GetMapping("/admin/registrations")
    ApiResponse<PageResponse<Registration>> queue(@AuthenticationPrincipal WareMapUser user,
            @RequestParam(required=false) Status status, @Valid @ModelAttribute PagingRequest page,
            HttpServletRequest request) {
        return ApiResponse.of(service.queue(user.id(), status, page), request);
    }

    @PostMapping("/admin/registrations/{id}/review")
    ApiResponse<ReviewResult> review(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID id,
            @Valid @RequestBody Review input, HttpServletRequest request) {
        return ApiResponse.of(service.review(user.id(), id, input.revision(), input.decision(),
                input.note(), input.plan(), input.warehouses(), input.staff()), request);
    }
}
