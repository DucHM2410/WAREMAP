package vn.waremap.backend.receiving;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Size;
import java.util.UUID;
import org.springframework.http.HttpStatus;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.*;
import tools.jackson.databind.JsonNode;
import vn.waremap.backend.auth.WareMapUser;
import vn.waremap.backend.common.http.ApiResponse;
import vn.waremap.backend.common.http.PageResponse;
import vn.waremap.backend.common.http.PagingRequest;
import vn.waremap.backend.receiving.ReceivingService.*;

@RestController
@RequestMapping("/api/v1/organizations/{orgId}/warehouses/{warehouseId}/receiving")
public class ReceivingController {
    private final ReceivingService receiving;

    public ReceivingController(ReceivingService receiving) {
        this.receiving = receiving;
    }

    @GetMapping("/suppliers")
    ApiResponse<PageResponse<Supplier>> suppliers(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @RequestParam(defaultValue = "") @Size(max = 200) String q,
            @Valid @ModelAttribute PagingRequest page, HttpServletRequest request) {
        return ApiResponse.of(receiving.suppliers(user.id(), orgId, warehouseId, q.strip(), page), request);
    }

    @PostMapping("/suppliers")
    @ResponseStatus(HttpStatus.CREATED)
    ApiResponse<Supplier> createSupplier(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @Valid @RequestBody NewSupplier input, HttpServletRequest request) {
        return ApiResponse.of(receiving.createSupplier(user.id(), orgId, warehouseId, input), request);
    }

    @GetMapping("/skus")
    ApiResponse<PageResponse<Sku>> skus(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @RequestParam(defaultValue = "") @Size(max = 200) String q,
            @Valid @ModelAttribute PagingRequest page, HttpServletRequest request) {
        return ApiResponse.of(receiving.skus(user.id(), orgId, warehouseId, q.strip(), page), request);
    }

    @GetMapping("/skus/{skuId}/options")
    ApiResponse<JsonNode> options(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @PathVariable UUID skuId, HttpServletRequest request) {
        return ApiResponse.of(receiving.options(user.id(), orgId, warehouseId, skuId), request);
    }

    @PostMapping("/receipts")
    @ResponseStatus(HttpStatus.CREATED)
    ApiResponse<JsonNode> createReceipt(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @Valid @RequestBody Draft input, HttpServletRequest request) {
        return ApiResponse.of(receiving.createReceipt(user.id(), orgId, warehouseId, input), request);
    }

    @GetMapping("/receipts")
    ApiResponse<JsonNode> receipts(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @RequestParam(required = false) ReceiptStatus status,
            @RequestParam(defaultValue = "") @Size(max = 200) String q,
            @Valid @ModelAttribute PagingRequest page, HttpServletRequest request) {
        return ApiResponse.of(receiving.receipts(user.id(), orgId, warehouseId, status, q.strip(), page), request);
    }

    @GetMapping("/receipts/{receiptId}")
    ApiResponse<JsonNode> detail(@AuthenticationPrincipal WareMapUser user,
            @PathVariable UUID orgId, @PathVariable UUID warehouseId,
            @PathVariable UUID receiptId, HttpServletRequest request) {
        return ApiResponse.of(receiving.detail(user.id(), orgId, warehouseId, receiptId), request);
    }

    @PostMapping("/receipts/{receiptId}/cancel")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    void cancel(@AuthenticationPrincipal WareMapUser user, @PathVariable UUID orgId,
                @PathVariable UUID warehouseId, @PathVariable UUID receiptId) {
        receiving.cancel(user.id(), orgId, warehouseId, receiptId);
    }
}
