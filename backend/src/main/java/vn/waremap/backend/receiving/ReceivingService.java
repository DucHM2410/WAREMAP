package vn.waremap.backend.receiving;

import jakarta.validation.Valid;
import jakarta.validation.constraints.Digits;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.Size;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;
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
public class ReceivingService {
    public enum ReceiptStatus { DRAFT, PROCESSING, CLOSED, CANCELED }
    public record Supplier(UUID id, String code, String name) {}
    public record Sku(UUID id, String code, String name, String baseUom) {}
    public record NewSupplier(@NotBlank @Size(max = 60) String code, @NotBlank @Size(max = 200) String name) {}
    public record Line(@NotNull UUID skuId, @NotNull UUID lotId, @NotNull LocalDate expiryDate,
                       @NotNull UUID packageProfileId,
                       @NotNull @Size(min = 1, max = 100)
                       List<@NotNull @Positive @Digits(integer = 9, fraction = 0) BigDecimal> cartons) {}
    public record Draft(@NotNull UUID requestKey, @NotNull UUID supplierId, @NotNull LocalDate plannedDate,
                        @NotBlank @Size(max = 150) String sourceReference,
                        @NotNull @Size(min = 1, max = 100) List<@NotNull @Valid Line> lines) {}

    private final JdbcClient jdbc;
    private final ObjectMapper json;

    public ReceivingService(JdbcClient jdbc, ObjectMapper json) {
        this.jdbc = jdbc;
        this.json = json;
    }

    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public PageResponse<Supplier> suppliers(UUID actor, UUID org, UUID site, String term, PagingRequest page) {
        long total = jdbc.sql("SELECT count(*) FROM waremap.receipt_suppliers(?,?,?,?)")
                .params(actor, org, site, term).query(Long.class).single();
        var rows = jdbc.sql("SELECT * FROM waremap.receipt_suppliers(?,?,?,?) ORDER BY code,id LIMIT ? OFFSET ?")
                .params(actor, org, site, term, page.size(), page.offset()).query(Supplier.class).list();
        return PageResponse.of(rows, page, total);
    }

    public Supplier createSupplier(UUID actor, UUID org, UUID site, NewSupplier supplier) {
        return jdbc.sql("SELECT * FROM waremap.create_supplier(?,?,?,?,?)")
                .params(actor, org, site, supplier.code().strip(), supplier.name().strip())
                .query(Supplier.class).single();
    }

    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public PageResponse<Sku> skus(UUID actor, UUID org, UUID site, String term, PagingRequest page) {
        long total = jdbc.sql("SELECT count(*) FROM waremap.receipt_skus(?,?,?,?)")
                .params(actor, org, site, term).query(Long.class).single();
        var rows = jdbc.sql("SELECT * FROM waremap.receipt_skus(?,?,?,?) ORDER BY code,id LIMIT ? OFFSET ?")
                .params(actor, org, site, term, page.size(), page.offset()).query(Sku.class).list();
        return PageResponse.of(rows, page, total);
    }

    public JsonNode options(UUID actor, UUID org, UUID site, UUID sku) {
        return json.readTree(jdbc.sql("SELECT waremap.receipt_sku_options(?,?,?,?)::text")
                .params(actor, org, site, sku).query(String.class).single());
    }

    public JsonNode createReceipt(UUID actor, UUID org, UUID site, Draft input) {
        return json.readTree(jdbc.sql("SELECT waremap.create_supplier_receipt(?,?,?,?,?,?,?,?::jsonb)::text")
                .params(actor, org, site, input.requestKey(), input.supplierId(), input.plannedDate(),
                        input.sourceReference().strip(), json.writeValueAsString(input.lines()))
                .query(String.class).single());
    }

    public JsonNode receipts(UUID actor, UUID org, UUID site, ReceiptStatus status, String term, PagingRequest page) {
        return json.readTree(jdbc.sql("SELECT waremap.supplier_receipts(?,?,?,?::text,?,?,?)::text")
                .params(actor, org, site, status == null ? null : status.name(), term, page.page(), page.size())
                .query(String.class).single());
    }

    public JsonNode detail(UUID actor, UUID org, UUID site, UUID receipt) {
        return json.readTree(jdbc.sql("SELECT waremap.supplier_receipt_detail(?,?,?,?)::text")
                .params(actor, org, site, receipt).query(String.class).single());
    }

    public void cancel(UUID actor, UUID org, UUID site, UUID receipt) {
        jdbc.sql("SELECT waremap.cancel_supplier_receipt(?,?,?,?)")
                .params(actor, org, site, receipt).query().singleRow();
    }
}
