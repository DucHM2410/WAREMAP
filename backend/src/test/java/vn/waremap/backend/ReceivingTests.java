package vn.waremap.backend;

import java.net.CookieManager;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.sql.Connection;
import java.sql.DriverManager;
import java.time.LocalDate;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.jdbc.datasource.SingleConnectionDataSource;
import tools.jackson.databind.JsonNode;

import static org.assertj.core.api.Assertions.assertThat;

@EnabledIfEnvironmentVariable(named = "WAREMAP_TEST_ADMIN", matches = ".+")
class ReceivingTests extends DatabaseApiTestSupport {
    private final String key = "receipt" + UUID.randomUUID();
    private final HttpClient browser = HttpClient.newBuilder().cookieHandler(new CookieManager()).build();
    private Connection connection;
    private JdbcClient fixture;
    private UUID org;
    private String path;
    private UUID sku;
    private LocalDate expiry;

    @BeforeEach
    void prepare() throws Exception {
        String url = System.getenv("WAREMAP_DB_URL");
        String database = runtime.sql("SELECT current_database()").query(String.class).single();
        assertThat(database).matches("wm_test_[a-z0-9_]+");
        assertThat(url).endsWith("/" + database);
        connection = DriverManager.getConnection(url, System.getenv("WAREMAP_TEST_ADMIN"),
                System.getenv("WAREMAP_TEST_ADMIN_PASSWORD"));
        fixture = JdbcClient.create(new SingleConnectionDataSource(connection, true));
        fixture.sql("SET search_path = wm_test, waremap, pg_catalog").update();
        fixture.sql("SELECT setup(?)").param(key).query().singleRow();
        org = id("org");
        sku = fixture.sql("SELECT sku_id FROM lots WHERE id=?").param(id("lot")).query(UUID.class).single();
        expiry = fixture.sql("SELECT expiry_date FROM lots WHERE id=?").param(id("lot")).query(LocalDate.class).single();
        String password = UUID.randomUUID().toString();
        fixture.sql("INSERT INTO waremap_auth.credentials(user_id,password_hash) VALUES (?,?)")
                .params(id("manager"), encoder.encode(password)).update();
        path = "/organizations/" + org + "/warehouses/" + id("A") + "/receiving";
        get(browser, path + "/suppliers", 401);
        post(browser, "/auth/login", "email=" + key + "manager@test.invalid&password=" + password, true, 204);
    }

    @AfterEach
    void close() throws Exception {
        browser.close();
        if (connection != null) connection.close();
    }

    private UUID id(String tag) {
        return ref(fixture, key, tag);
    }

    private Map<String, Object> line(String lot, List<? extends Number> quantities) {
        return new HashMap<>(Map.of("skuId", sku, "lotId", id(lot), "expiryDate", expiry,
                "packageProfileId", id("box"), "cartons", quantities));
    }

    private Map<String, Object> draft(List<Map<String, Object>> lines) {
        return new HashMap<>(Map.of("supplierId", id("supplier"), "plannedDate", "2026-12-27",
                "sourceReference", "HD-001", "requestKey", UUID.randomUUID(), "lines", lines));
    }

    private JsonNode save(Object input, int status) throws Exception {
        return write(browser, "POST", path + "/receipts", input, status);
    }

    private long count(String sql) {
        return fixture.sql(sql).param(org).query(Long.class).single();
    }

    @Test
    void suppliersAndCatalogAreScopedToTheReceivingWarehouse() throws Exception {
        var supplier = Map.of("code", "NCC01", "name", "Nhà cung cấp thử");
        var created = write(browser, "POST", path + "/suppliers", supplier, 201);
        write(browser, "POST", path + "/suppliers", supplier, 409);
        var result = get(browser, path + "/suppliers?q=ncc&size=1", 200);
        assertThat(result.path("totalItems").asInt()).isOne();
        assertThat(result.path("items").get(0)).isEqualTo(created);
        var product = get(browser, path + "/skus?q=sun", 200).path("items").get(0);
        assertThat(product.path("id").asString()).isEqualTo(sku.toString());
        assertThat(product.path("baseUom").asString()).isEqualTo("piece");
        var options = get(browser, path + "/skus/" + sku + "/options", 200);
        assertThat(options.path("lots").size()).isEqualTo(2);
        assertThat(options.path("packageProfiles").size()).isEqualTo(2);
        assertThat(options.path("lots").get(0).path("expiryDate").asString()).isEqualTo(expiry.toString());
        var input = draft(List.of(line("lot", List.of(10))));
        input.put("supplierId", created.path("id").asString());
        for (String site : List.of("B", "C")) {
            String denied = path.replace(id("A").toString(), id(site).toString());
            get(browser, denied + "/suppliers", 403);
            get(browser, denied + "/skus", 403);
            get(browser, denied + "/skus/" + sku + "/options", 403);
            write(browser, "POST", denied + "/suppliers", supplier, 403);
            write(browser, "POST", denied + "/receipts", input, 403);
        }
        var receipt = save(input, 201);
        assertThat(receipt.path("supplierId")).isEqualTo(created.path("id"));
        assertThat(receipt.path("lines").get(0).path("plannedQty").asInt()).isEqualTo(10);
        assertThat(count("SELECT count(*) FROM stock_buckets WHERE org_id=?")).isZero();
        assertThat(count("SELECT count(*) FROM inventory_movements WHERE org_id=?")).isZero();
    }

    @Test
    void draftIssuesUniquePersistentLabelsWithoutChangingExistingStock() throws Exception {
        fixture.sql("SELECT seed_stock(?,7)").param(key).query().singleRow();
        String balances = "SELECT * FROM stock_buckets WHERE org_id=? ORDER BY id";
        var before = fixture.sql(balances).param(org).query().listOfRows();
        assertThat(before).hasSize(1);
        var input = draft(List.of(line("lot", List.of(10, 5)), line("other", List.of(8))));
        var receipt = save(input, 201);
        assertThat(receipt.path("status").asString()).isEqualTo("DRAFT");
        assertThat(receipt.path("docNo").asString()).startsWith("PN-");
        assertThat(receipt.path("lines").size()).isEqualTo(2);
        assertThat(receipt.path("lines").get(0).path("plannedQty").asInt()).isEqualTo(15);
        assertThat(receipt.path("lines").get(1).path("plannedQty").asInt()).isEqualTo(8);
        var tokens = new HashSet<String>();
        for (var row : receipt.path("lines")) {
            for (var carton : row.path("cartons")) {
                String token = carton.path("qrToken").asString();
                assertThat(token).isNotBlank();
                tokens.add(token);
                var stored = fixture.sql("""
                        SELECT q.token FROM qr_labels q JOIN cartons c ON c.id=q.carton_id
                        JOIN document_lines l ON c.document_line_id=l.id
                        WHERE c.id=? AND c.org_id=? AND c.status='DRAFT' AND c.planned_qty=?
                          AND l.document_id=? AND l.lot_id=? AND q.revoked_at IS NULL AND q.target_type='CARTON'
                        """).params(UUID.fromString(carton.path("id").asString()), org, carton.path("plannedQty").asInt(),
                        UUID.fromString(receipt.path("id").asString()), UUID.fromString(row.path("lotId").asString()))
                        .query(String.class).single();
                assertThat(stored).isEqualTo(token);
            }
        }
        assertThat(tokens).hasSize(3);
        assertThat(save(input, 201)).isEqualTo(receipt);
        input.put("sourceReference", "HD-002");
        save(input, 409);
        assertThat(count("""
                SELECT count(*) FROM inventory_documents WHERE org_id=? AND doc_type='SUPPLIER_RECEIPT'
                  AND source_reference='HD-001' AND status='DRAFT' AND planned_date=date '2026-12-27'
                """)).isOne();
        assertThat(count("SELECT count(*) FROM audit_events WHERE org_id=? AND action='CREATE_RECEIPT'")).isOne();
        assertThat(count("SELECT count(*) FROM cartons WHERE org_id=?")).isEqualTo(3);
        assertThat(fixture.sql(balances).param(org).query().listOfRows()).isEqualTo(before);
        assertThat(count("SELECT count(*) FROM inventory_movements WHERE org_id=? AND kind<>'OPENING'")).isZero();
        assertThat(count("SELECT count(*) FROM carton_receipts WHERE org_id=?")).isZero();
    }

    @Test
    void invalidLinesRollbackTheWholeDraftAndItsLabels() throws Exception {
        var first = line("lot", List.of(10));
        var second = line("other", List.of(5));
        var input = draft(List.of(first, second));
        second.put("expiryDate", expiry.plusDays(1));
        save(input, 409);
        second.put("expiryDate", expiry);
        for (var bad : List.of(List.of(), List.of(0), List.of(-1), List.of(1.5), List.of(13))) {
            second.put("cartons", bad);
            save(input, 400);
        }
        second.put("cartons", List.of(5));
        String foreign = key + "external";
        fixture.sql("SELECT setup(?)").param(foreign).query().singleRow();
        second.put("lotId", ref(fixture, foreign, "lot"));
        save(input, 400);
        second.put("lotId", id("other"));
        second.put("packageProfileId", ref(fixture, foreign, "box"));
        save(input, 400);
        second.put("packageProfileId", id("box"));
        input.put("supplierId", ref(fixture, foreign, "supplier"));
        save(input, 400);
        assertThat(count("SELECT count(*) FROM inventory_documents WHERE org_id=?")).isZero();
        assertThat(count("SELECT count(*) FROM qr_labels WHERE org_id=? AND target_type='CARTON'")).isZero();
        assertThat(count("SELECT count(*) FROM operations WHERE org_id=?")).isZero();
        input.put("supplierId", id("supplier"));
        save(input, 201);
    }

    @Test
    void staffCanDraftButLosingWriteAccessAlsoBlocksReplay() throws Exception {
        String password = UUID.randomUUID().toString();
        fixture.sql("INSERT INTO waremap_auth.credentials(user_id,password_hash) VALUES (?,?)")
                .params(id("staff"), encoder.encode(password)).update();
        var input = draft(List.of(line("lot", List.of(10))));
        try (var staff = HttpClient.newBuilder().cookieHandler(new CookieManager()).build()) {
            post(staff, "/auth/login", "email=" + key + "staff@test.invalid&password=" + password, true, 204);
            var receipt = write(staff, "POST", path + "/receipts", input, 201);
            UUID document = UUID.fromString(receipt.path("id").asString());
            assertThat(fixture.sql("""
                    SELECT actor_id FROM audit_events WHERE org_id=? AND warehouse_id=?
                      AND object_id=? AND action='CREATE_RECEIPT'
                    """).params(org, id("A"), document).query(UUID.class).single()).isEqualTo(id("staff"));
            save(input, 409);
            fixture.sql("""
                    UPDATE warehouse_grants SET role_code='SALES' WHERE warehouse_id=?
                    AND membership_id=(SELECT id FROM org_memberships WHERE org_id=? AND user_id=?)
                    """).params(id("A"), org, id("staff")).update();
            write(staff, "POST", path + "/receipts", input, 403);
            assertThat(count("SELECT count(*) FROM inventory_documents WHERE org_id=?")).isOne();
        }
    }

    @Test
    void listAndDetailKeepLabelsUntilIdempotentCancellation() throws Exception {
        String receipts = path + "/receipts";
        var first = save(draft(List.of(line("lot", List.of(10, 5)), line("other", List.of(3)))), 201);
        String detail = receipts + "/" + first.path("id").asString();
        var next = draft(List.of(line("lot", List.of(8))));
        next.put("sourceReference", "HD-002");
        save(next, 201);
        var page = get(browser, receipts + "?size=1&page=2&status=DRAFT&q=supplier", 200);
        assertThat(page.path("totalItems").asInt()).isEqualTo(2);
        assertThat(page.path("items").get(0).path("id")).isEqualTo(first.path("id"));
        assertThat(page.path("items").get(0).path("cartonCount").asInt()).isEqualTo(3);
        assertThat(page.toString()).doesNotContain("qrToken");
        assertThat(get(browser, receipts + "?q=hd-001", 200).path("totalItems").asInt()).isOne();
        var saved = get(browser, detail, 200);
        assertThat(saved.path("supplierCode").asString()).isEqualTo("SUP");
        assertThat(saved.path("lines").get(0).path("printedLotCode").asString()).isEqualTo("lot");
        for (var row : first.path("lines")) {
            for (var carton : row.path("cartons")) {
                assertThat(saved.toString()).contains(carton.path("qrToken").asString());
            }
        }
        write(browser, "POST", detail + "/cancel", Map.of(), 204);
        write(browser, "POST", detail + "/cancel", Map.of(), 204);
        var canceled = get(browser, detail, 200);
        assertThat(canceled.path("status").asString()).isEqualTo("CANCELED");
        for (var row : canceled.path("lines")) {
            for (var carton : row.path("cartons")) {
                assertThat(carton.path("status").asString()).isEqualTo("CANCELED");
                assertThat(carton.path("qrToken").isNull()).isTrue();
            }
        }
        assertThat(get(browser, receipts + "?status=CANCELED", 200).path("totalItems").asInt()).isOne();
        assertThat(get(browser, receipts + "?status=DRAFT", 200).path("totalItems").asInt()).isOne();
        assertThat(count("SELECT count(*) FROM qr_labels WHERE org_id=? AND revoked_at IS NOT NULL")).isEqualTo(3);
        assertThat(count("SELECT count(*) FROM audit_events WHERE org_id=? AND action='CANCEL'")).isOne();
        assertThat(count("SELECT count(*) FROM inventory_movements WHERE org_id=?")).isZero();
    }

    @Test
    void cannotCancelOtherSitesOtherDocumentTypesOrStartedReceipts() throws Exception {
        var receipt = save(draft(List.of(line("lot", List.of(10)))), 201);
        String receipts = path + "/receipts";
        String detail = receipts + "/" + receipt.path("id").asString();
        String denied = receipts.replace(id("A").toString(), id("B").toString());
        get(browser, denied, 403);
        get(browser, detail.replace(receipts, denied), 403);
        write(browser, "POST", detail.replace(receipts, denied) + "/cancel", Map.of(), 403);
        fixture.sql("SELECT doc(?, 'otherSite', 'SUPPLIER_RECEIPT', 'B', 5)").param(key).query().singleRow();
        fixture.sql("SELECT doc(?, 'issue', 'ISSUE', 'A', 1)").param(key).query().singleRow();
        for (String tag : List.of("otherSite", "issue")) {
            get(browser, receipts + "/" + id(tag), 404);
            write(browser, "POST", receipts + "/" + id(tag) + "/cancel", Map.of(), 404);
        }
        assertThat(get(browser, receipts, 200).path("totalItems").asInt()).isOne();
        fixture.sql("SELECT receive_carton(?,?,'first-check',?,'[]'::jsonb)")
                .params(id("manager"), UUID.fromString(receipt.path("id").asString()),
                        receipt.path("lines").get(0).path("cartons").get(0).path("qrToken").asString())
                .query().singleRow();
        write(browser, "POST", detail + "/cancel", Map.of(), 409);
        assertThat(get(browser, detail, 200).path("status").asString()).isEqualTo("PROCESSING");
        assertThat(count("SELECT count(*) FROM qr_labels WHERE org_id=? AND revoked_at IS NOT NULL")).isZero();
    }

    @Test
    void concurrentRetriesReturnTheSameDraft() throws Exception {
        var input = draft(List.of(line("lot", List.of(10))));
        var request = request(path + "/receipts").header("Content-Type", "application/json")
                .header("X-CSRF-TOKEN", get(browser, "/auth/csrf", 200).asString())
                .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(input))).build();
        var one = browser.sendAsync(request, HttpResponse.BodyHandlers.ofString());
        var two = browser.sendAsync(request, HttpResponse.BodyHandlers.ofString());
        assertThat(one.join().statusCode()).isEqualTo(201);
        assertThat(two.join().statusCode()).isEqualTo(201);
        assertThat(json.readTree(one.join().body()).path("data")).isEqualTo(json.readTree(two.join().body()).path("data"));
        assertThat(count("SELECT count(*) FROM inventory_documents WHERE org_id=?")).isOne();
        assertThat(count("SELECT count(*) FROM cartons WHERE org_id=?")).isOne();
        assertThat(count("SELECT count(*) FROM qr_labels WHERE org_id=? AND target_type='CARTON'")).isOne();
    }
}
