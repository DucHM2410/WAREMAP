package vn.waremap.backend;

import java.net.CookieManager;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.sql.DriverManager;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.EnabledIfEnvironmentVariable;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.jdbc.datasource.SingleConnectionDataSource;
import org.springframework.security.crypto.password.PasswordEncoder;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@EnabledIfEnvironmentVariable(named = "WAREMAP_TEST_ADMIN", matches = ".+")
class WarehouseSessionTests {
    @Value("${local.server.port}")
    int port;

    @Autowired ObjectMapper json;
    @Autowired PasswordEncoder encoder;
    @Autowired JdbcClient runtime;

    @Test
    void permissionsFollowTheCurrentAccountAndWarehouseOnEveryRequest() throws Exception {
        String url = System.getenv("WAREMAP_DB_URL");
        String database = runtime.sql("SELECT current_database()").query(String.class).single();
        assertThat(database).matches("wm_test_[a-z0-9_]+");
        assertThat(url).endsWith("/" + database);
        try (var connection = DriverManager.getConnection(url, System.getenv("WAREMAP_TEST_ADMIN"),
                     System.getenv("WAREMAP_TEST_ADMIN_PASSWORD"));
             var browser = HttpClient.newBuilder().cookieHandler(new CookieManager()).build()) {
            var fixture = JdbcClient.create(new SingleConnectionDataSource(connection, true));
            fixture.sql("SET search_path = wm_test, waremap, pg_catalog").update();
            String key = "auth" + UUID.randomUUID();
            String email = key + "manager@test.invalid";
            String password = UUID.randomUUID().toString();
            fixture.sql("SELECT setup(?)").param(key).query().singleRow();
            UUID actor = ref(fixture, key, "manager");
            UUID org = ref(fixture, key, "org");
            UUID siteA = ref(fixture, key, "A");
            UUID siteB = ref(fixture, key, "B");
            UUID siteC = ref(fixture, key, "C");
            fixture.sql("INSERT INTO waremap_auth.credentials(user_id, password_hash) VALUES (?, ?)")
                    .params(actor, encoder.encode(password)).update();

            String login = "/auth/login";
            String credentials = "email=" + email + "&password=" + password;
            String sites = "/organizations/" + org + "/warehouses/";
            String a = sites + siteA + "/permissions?action=APPROVE";
            String b = sites + siteB + "/permissions";
            get(browser, "/me", 401);
            post(browser, login, credentials, false, 403);
            post(browser, login, credentials + "wrong", true, 401);
            post(browser, login, credentials, true, 204);
            JsonNode me = get(browser, "/me", 200);
            assertThat(me.path("userId").asString()).isEqualTo(actor.toString());
            assertThat(me.path("warehouses").size()).isEqualTo(2);
            assertThat(get(browser, a, 200).path("canApprove").asBoolean()).isTrue();
            JsonNode view = get(browser, b, 200);
            assertThat(view.path("roleCode").asString()).isEqualTo("SALES");
            assertThat(view.path("canWrite").asBoolean()).isFalse();
            assertThat(view.path("canApprove").asBoolean()).isFalse();
            get(browser, b + "?action=WRITE", 403);
            get(browser, b + "?action=APPROVE", 403);
            get(browser, sites + siteC + "/permissions", 403);
            get(browser, "/organizations/" + UUID.randomUUID() + "/warehouses/" + siteA + "/permissions", 403);

            // Exercise the existing APPROVE operation under the restricted application role.
            UUID openingA = opening(fixture, key, "A");
            UUID openingB = opening(fixture, key, "B");
            approveOpening(actor, openingA, key + "a");
            assertThatThrownBy(() -> approveOpening(actor, openingB, key + "b"))
                    .isInstanceOf(DataAccessException.class).hasStackTraceContaining("Site permission denied");

            fixture.sql("DELETE FROM warehouse_grants WHERE warehouse_id=? AND role_code='SALES'")
                    .param(siteB).update();
            get(browser, b, 403);
            get(browser, a, 200);
            fixture.sql("UPDATE users SET status='INACTIVE' WHERE id=?").param(actor).update();
            get(browser, a, 401);
            get(browser, "/me", 401);
            post(browser, login, credentials, true, 401);
            fixture.sql("UPDATE users SET status='ACTIVE' WHERE id=?").param(actor).update();
            get(browser, "/me", 401);
            post(browser, login, credentials, true, 204);
            post(browser, "/auth/logout", "", true, 204);
            get(browser, "/me", 401);
            fixture.sql("DELETE FROM waremap_auth.credentials WHERE user_id=?").param(actor).update();
        }
    }

    @Test
    void ownerManagesStaffWithinOneOrganization() throws Exception {
        String database = runtime.sql("SELECT current_database()").query(String.class).single();
        String url = System.getenv("WAREMAP_DB_URL");
        assertThat(database).matches("wm_test_[a-z0-9_]+");
        assertThat(url).endsWith("/" + database);
        try (var connection = DriverManager.getConnection(url, System.getenv("WAREMAP_TEST_ADMIN"),
                     System.getenv("WAREMAP_TEST_ADMIN_PASSWORD"));
             var owner = HttpClient.newBuilder().cookieHandler(new CookieManager()).build();
             var employee = HttpClient.newBuilder().cookieHandler(new CookieManager()).build()) {
            var fixture = JdbcClient.create(new SingleConnectionDataSource(connection, true));
            fixture.sql("SET search_path = wm_test, waremap, pg_catalog").update();
            String key = "staff" + UUID.randomUUID();
            String password = UUID.randomUUID().toString();
            fixture.sql("SELECT setup(?)").param(key).query().singleRow();
            UUID org = ref(fixture, key, "org");
            UUID a = ref(fixture, key, "A");
            UUID b = ref(fixture, key, "B");
            UUID c = ref(fixture, key, "C");
            UUID foreign = fixture.sql("SELECT org_id FROM warehouses WHERE id=?").param(c).query(UUID.class).single();
            UUID ownerId = ref(fixture, key, "owner");
            fixture.sql("INSERT INTO waremap_auth.credentials(user_id,password_hash) VALUES (?,?)")
                    .params(ownerId, encoder.encode(password)).update();
            fixture.sql("""
                    INSERT INTO subscriptions(org_id,plan_code,warehouse_limit,staff_limit,starts_at,ends_at,status)
                    VALUES (?, 'test', 2, 5, now(), now()+interval '1 day','ACTIVE')
                    """).param(org).update();

            String staff = "/organizations/" + org + "/staff";
            String invitations = staff + "/invitations";
            String email = key + "@test.invalid";
            var roles = Map.of(a, "MANAGER", b, "SALES");
            var invite = Map.of("email", email, "roles", roles);
            get(owner, staff, 401);
            post(owner, "/auth/login", "email=" + key + "owner@test.invalid&password=" + password, true, 204);
            get(owner, "/organizations/" + foreign + "/staff", 403);
            write(owner, "POST", invitations, Map.of("email", email, "roles", Map.of(c, "MANAGER")), 400);
            var pending = write(owner, "POST", invitations, invite, 201);
            write(owner, "POST", invitations, invite, 409);
            String token = pending.path("token").asString();
            var proof = Map.of("token", token, "password", password);
            write(employee, "POST", "/invitations/preview", Map.of("token", token), 200);
            write(employee, "POST", "/invitations/accept", proof, 204);
            write(employee, "POST", "/invitations/accept", proof, 410);
            post(employee, "/auth/login", "email=" + email + "&password=" + password, true, 204);
            get(employee, staff, 403);
            write(employee, "POST", invitations, invite, 403);
            String sites = "/organizations/" + org + "/warehouses/";
            get(employee, sites + a + "/permissions?action=APPROVE", 200);
            get(employee, sites + b + "/permissions?action=WRITE", 403);
            var member = member(owner, staff, email);
            String target = staff + "/" + member.path("id").asString();
            var edit = Map.of("revision", member.path("revision").asString(), "roles", Map.of(b, "STAFF"));
            write(employee, "PUT", target + "/roles", edit, 403);
            write(owner, "PUT", target + "/roles", edit, 204);
            var roleEvent = get(owner, "/organizations/" + org + "/audit", 200).path("items").get(0);
            assertThat(roleEvent.path("action").asString()).isEqualTo("CHANGE_ROLES");
            assertThat(roleEvent.path("actorId").asString()).isEqualTo(ownerId.toString());
            assertThat(roleEvent.path("roles").path(b.toString()).asString()).isEqualTo("STAFF");
            assertThat(roleEvent.path("previousRoles").path(a.toString()).asString()).isEqualTo("MANAGER");
            write(owner, "PUT", target + "/roles", edit, 409);
            get(employee, sites + a + "/permissions", 403);
            get(employee, sites + b + "/permissions?action=WRITE", 200);
            get(employee, sites + b + "/permissions?action=APPROVE", 403);

            write(owner, "PUT", target + "/status", Map.of("enabled", false,
                    "revision", member(owner, staff, email).path("revision").asString()), 204);
            get(employee, "/me", 401);
            post(employee, "/auth/login", "email=" + email + "&password=" + password, true, 401);
            write(owner, "PUT", target + "/status", Map.of("enabled", true,
                    "revision", member(owner, staff, email).path("revision").asString()), 204);
            get(employee, "/me", 401);
            post(employee, "/auth/login", "email=" + email + "&password=" + password, true, 204);

            var second = write(owner, "POST", invitations, Map.of("email", "extra" + email, "roles", roles), 201);
            write(owner, "POST", invitations, Map.of("email", "full" + email, "roles", roles), 409);
            write(owner, "DELETE", invitations + "/" + second.path("id").asString(), Map.of(), 204);
            write(employee, "POST", "/invitations/accept",
                    Map.of("token", second.path("token").asString(), "password", password), 410);
        }
    }

    @Test
    void acceptingForAnExistingAccountPreservesOtherOrganizationsAndPassword() throws Exception {
        String url = System.getenv("WAREMAP_DB_URL");
        String database = runtime.sql("SELECT current_database()").query(String.class).single();
        assertThat(database).matches("wm_test_[a-z0-9_]+");
        assertThat(url).endsWith("/" + database);
        try (var connection = DriverManager.getConnection(url, System.getenv("WAREMAP_TEST_ADMIN"),
                     System.getenv("WAREMAP_TEST_ADMIN_PASSWORD"));
             var owner = HttpClient.newBuilder().cookieHandler(new CookieManager()).build();
             var employee = HttpClient.newBuilder().cookieHandler(new CookieManager()).build()) {
            var fixture = JdbcClient.create(new SingleConnectionDataSource(connection, true));
            fixture.sql("SET search_path = wm_test, waremap, pg_catalog").update();
            String key = "multi" + UUID.randomUUID();
            fixture.sql("SELECT setup(?)").param(key).query().singleRow();
            UUID firstOrg = ref(fixture, key, "org");
            UUID a = ref(fixture, key, "A");
            UUID c = ref(fixture, key, "C");
            UUID other = fixture.sql("SELECT org_id FROM warehouses WHERE id=?").param(c).query(UUID.class).single();
            UUID actor = ref(fixture, key, "manager");
            UUID ownerId = ref(fixture, key, "owner");
            String email = key + "manager@test.invalid";
            String password = UUID.randomUUID().toString();
            fixture.sql("INSERT INTO org_memberships(org_id,user_id,org_role) VALUES (?,?,'OWNER')")
                    .params(other, ownerId).update();
            fixture.sql("INSERT INTO waremap_auth.credentials(user_id,password_hash) VALUES (?,?),(?,?)")
                    .params(ownerId, encoder.encode(password), actor, encoder.encode(password)).update();
            post(owner, "/auth/login", "email=" + key + "owner@test.invalid&password=" + password, true, 204);
            post(employee, "/auth/login", "email=" + email + "&password=" + password, true, 204);

            String team = "/organizations/" + other + "/staff";
            String invites = team + "/invitations";
            // Older pending invitations have no role snapshot or activation token.
            String legacyEmail = "legacy" + email;
            fixture.sql("""
                    INSERT INTO invitations(org_id,issuer_id,email_normalized,invitation_role,expires_at,status)
                    VALUES (?, ?, ?, 'MEMBER', now()+interval '1 day', 'PENDING')
                    """).params(other, ownerId, legacyEmail).update();
            JsonNode legacy = member(owner, team, legacyEmail);
            assertThat(legacy.path("roles").size()).isZero();
            write(owner, "DELETE", invites + "/" + legacy.path("id").asString(), Map.of(), 204);
            var invite = Map.of("email", email, "roles", Map.of(c, "SALES"));
            write(owner, "POST", invites, invite, 409);
            fixture.sql("""
                    INSERT INTO subscriptions(org_id,plan_code,warehouse_limit,staff_limit,starts_at,ends_at,status)
                    VALUES (?, 'test', 1, 1, now(), now()+interval '1 day','ACTIVE')
                    """).param(other).update();
            var expired = write(owner, "POST", invites, invite, 201);
            fixture.sql("UPDATE invitations SET expires_at=now()-interval '1 minute' WHERE id=?")
                    .param(UUID.fromString(expired.path("id").asString())).update();
            write(employee, "POST", "/invitations/preview", Map.of("token", expired.path("token").asString()), 410);
            String token = write(owner, "POST", invites, invite, 201).path("token").asString();
            write(employee, "POST", "/invitations/accept", Map.of("token", token, "password", "wrong"), 403);
            write(employee, "POST", "/invitations/accept", Map.of("token", token, "password", password), 204);
            String siteC = "/organizations/" + other + "/warehouses/" + c + "/permissions";
            get(employee, siteC, 200);
            var current = member(owner, team, email);
            write(owner, "PUT", team + "/" + current.path("id").asString() + "/status",
                    Map.of("enabled", false, "revision", current.path("revision").asString()), 204);
            get(employee, siteC, 403);
            get(employee, "/organizations/" + firstOrg + "/warehouses/" + a + "/permissions?action=APPROVE", 200);
            assertThat(get(employee, "/me", 200).path("userId").asString()).isEqualTo(actor.toString());
            assertThat(fixture.sql("SELECT count(*) FROM audit_events WHERE org_id=? AND action='LOCK_MEMBER' AND actor_id=?")
                    .params(other, ownerId).query(Long.class).single()).isEqualTo(1);
        }
    }

    @Test
    void concurrentApprovalAndReplayProvisionExactlyOneOwnerAndEnforceTheGrantedPlan() throws Exception {
        String url = System.getenv("WAREMAP_DB_URL");
        String database = runtime.sql("SELECT current_database()").query(String.class).single();
        assertThat(database).matches("wm_test_[a-z0-9_]+");
        assertThat(url).endsWith("/" + database);
        try (var connection = DriverManager.getConnection(url, System.getenv("WAREMAP_TEST_ADMIN"),
                     System.getenv("WAREMAP_TEST_ADMIN_PASSWORD"));
             var admin = HttpClient.newBuilder().cookieHandler(new CookieManager()).build();
             var other = HttpClient.newBuilder().cookieHandler(new CookieManager()).build();
             var applicant = HttpClient.newBuilder().cookieHandler(new CookieManager()).build()) {
            var fixture = JdbcClient.create(new SingleConnectionDataSource(connection, true));
            fixture.sql("SET search_path = waremap, pg_catalog").update();
            String company = "registration-" + UUID.randomUUID();
            String email = company + "@test.invalid";
            String password = UUID.randomUUID().toString();
            for (var browser : java.util.List.of(admin, other)) {
                String login = UUID.randomUUID() + "@test.invalid";
                UUID actor = fixture.sql("INSERT INTO users(email_normalized) VALUES (?) RETURNING id")
                        .param(login).query(UUID.class).single();
                fixture.sql("INSERT INTO platform_admins(user_id) VALUES (?)").param(actor).update();
                fixture.sql("INSERT INTO waremap_auth.credentials(user_id,password_hash) VALUES (?,?)")
                        .params(actor, encoder.encode(password)).update();
                post(browser, "/auth/login", "email=" + login + "&password=" + password, true, 204);
                assertThat(get(browser, "/me", 200).path("platformAdmin").asBoolean()).isTrue();
            }
            String queue = "/admin/registrations";
            String submit = "/registrations";
            get(applicant, queue, 401);
            var form = Map.of("name", "Owner", "company", company, "email", email,
                    "plan", "chain", "warehouses", 5, "staff", 18);
            var receipt = write(applicant, "POST", submit, form, 201);
            String id = receipt.path("id").asString();
            String token = receipt.path("token").asString();
            String review = queue + "/" + id + "/review";
            var lookup = Map.of("token", token);
            var row = get(admin, queue + "?status=PENDING&size=1", 200).path("items").get(0);
            assertThat(row.path("id").asString()).isEqualTo(id);
            assertThat(row.has("token")).isFalse();
            write(admin, "POST", review, Map.of("revision", 1, "decision", "NEEDS_INFO", "note", "Location?"), 200);
            var status = write(applicant, "POST", submit + "/status", lookup, 200);
            assertThat(status.path("decisionNote").asString()).isEqualTo("Location?");
            var supplement = Map.of("token", token, "note", "Hanoi", "revision", 2);
            write(applicant, "POST", submit + "/supplement", supplement, 204);
            write(applicant, "POST", submit + "/supplement", supplement, 409);
            write(admin, "POST", review, Map.of("revision", 1, "decision", "REJECT", "note", "Late"), 409);
            write(admin, "POST", review, Map.of("revision", 3, "decision", "APPROVE", "plan", "free",
                    "warehouses", 5, "staff", 18), 400);
            var approve = Map.of("revision", 3, "decision", "APPROVE", "plan", "free", "warehouses", 1, "staff", 4);
            String invitation;
            UUID org;
            try (var workers = java.util.concurrent.Executors.newFixedThreadPool(2)) {
                var gate = new java.util.concurrent.CyclicBarrier(2);
                var first = workers.submit(() -> { gate.await(); return write(admin, "POST", review, approve, 200); });
                var second = workers.submit(() -> { gate.await(); return write(other, "POST", review, approve, 200); });
                var a = first.get();
                var b = second.get();
                var replay = write(admin, "POST", review, approve, 200);
                for (String field : java.util.List.of("organizationId", "subscriptionId", "invitationId")) {
                    assertThat(a.path(field).asString()).isEqualTo(b.path(field).asString())
                            .isEqualTo(replay.path(field).asString());
                }
                org = UUID.fromString(a.path("organizationId").asString());
                assertThat(a.path("token").isString()).isNotEqualTo(b.path("token").isString());
                assertThat(replay.path("token").isString()).isFalse();
                invitation = (a.path("token").isString() ? a : b).path("token").asString();
            }
            assertThat(fixture.sql("SELECT count(*) FROM organizations WHERE name=?")
                    .param(company).query(Long.class).single()).isOne();
            for (String table : java.util.List.of("subscriptions", "invitations")) {
                assertThat(fixture.sql("SELECT count(*) FROM " + table + " WHERE access_request_id=?")
                        .param(UUID.fromString(id)).query(Long.class).single()).isOne();
            }
            var approved = write(applicant, "POST", submit + "/status", lookup, 200);
            var approval = get(admin, "/admin/audit", 200).path("items").get(0);
            assertThat(approval.path("action").asString()).isEqualTo("APPROVE_REQUEST");
            assertThat(approval.path("objectId").asString()).isEqualTo(id);
            assertThat(approval.path("actorEmail").asString()).isNotBlank();
            get(admin, "/organizations/" + org + "/audit", 403);
            assertThat(approved.path("planCode").asString()).isEqualTo("free");
            assertThat(approved.has("token")).isFalse();
            write(applicant, "POST", "/invitations/preview", Map.of("token", invitation), 200);
            var renewed = write(admin, "POST", review, Map.of("revision", 4, "decision", "REISSUE"), 200);
            write(applicant, "POST", "/invitations/preview", Map.of("token", invitation), 410);
            var proof = Map.of("token", renewed.path("token").asString(), "password", password);
            write(applicant, "POST", "/invitations/accept", proof, 204);
            write(applicant, "POST", "/invitations/accept", proof, 410);
            write(admin, "POST", review, Map.of("revision", 5, "decision", "REISSUE"), 410);
            write(admin, "POST", review, approve, 200);
            assertThat(fixture.sql("SELECT count(*) FROM invitations WHERE org_id=?").param(org)
                    .query(Long.class).single()).isOne();
            post(applicant, "/auth/login", "email=" + email + "&password=" + password, true, 204);
            var managed = get(applicant, "/me", 200).path("managedOrganizations");
            assertThat(managed.size()).isOne();
            assertThat(managed.get(0).path("orgId").asString()).isEqualTo(org.toString());
            assertThat(managed.get(0).path("staffLimit").asInt()).isEqualTo(4);
            get(applicant, queue, 403);
            write(applicant, "POST", review, approve, 403);
            String add = "INSERT INTO warehouses(org_id,code,name) VALUES (?,?,'Site') RETURNING id";
            UUID site = fixture.sql(add).params(org, "A").query(UUID.class).single();
            assertThatThrownBy(() -> fixture.sql(add).params(org, "B").query(UUID.class).single())
                    .hasStackTraceContaining("Warehouse limit reached");
            String base = "/organizations/" + org;
            String permission = base + "/warehouses/" + site + "/permissions";
            get(admin, permission, 403);
            get(applicant, permission, 200);
            for (int n = 1; n <= 5; n++) {
                write(applicant, "POST", base + "/staff/invitations",
                        Map.of("email", n + email, "roles", Map.of(site, "STAFF")), n <= 4 ? 201 : 409);
            }
            fixture.sql("UPDATE subscriptions SET starts_at=now()-interval '8 days',ends_at=now()-interval '1 day' WHERE org_id=?")
                    .param(org).update();
            get(applicant, permission, 403);
            get(applicant, base + "/staff", 403);

            var denied = write(applicant, "POST", submit, form, 201);
            String reject = queue + "/" + denied.path("id").asString() + "/review";
            write(admin, "POST", reject, Map.of("revision", 1, "decision", "REJECT", "note", "Duplicate"), 200);
            write(admin, "POST", reject, approve, 409);
            var rejected = write(applicant, "POST", submit + "/status",
                    Map.of("token", denied.path("token").asString()), 200);
            assertThat(rejected.path("status").asString()).isEqualTo("REJECTED");
            assertThat(fixture.sql("SELECT count(*) FROM organizations WHERE name=?")
                    .param(company).query(Long.class).single()).isOne();
        }
    }

    @Test
    void industryFollowsTheOrganizationAcrossDevicesAndOnlyOwnersCanManageIt() throws Exception {
        String url = System.getenv("WAREMAP_DB_URL");
        String database = runtime.sql("SELECT current_database()").query(String.class).single();
        assertThat(database).matches("wm_test_[a-z0-9_]+");
        assertThat(url).endsWith("/" + database);
        try (var connection = DriverManager.getConnection(url, System.getenv("WAREMAP_TEST_ADMIN"),
                     System.getenv("WAREMAP_TEST_ADMIN_PASSWORD"));
             var owner = HttpClient.newBuilder().cookieHandler(new CookieManager()).build();
             var employee = HttpClient.newBuilder().cookieHandler(new CookieManager()).build();
             var device = HttpClient.newBuilder().cookieHandler(new CookieManager()).build()) {
            var fixture = JdbcClient.create(new SingleConnectionDataSource(connection, true));
            fixture.sql("SET search_path = wm_test, waremap, pg_catalog").update();
            String key = "industry" + UUID.randomUUID();
            fixture.sql("SELECT setup(?)").param(key).query().singleRow();
            UUID org = ref(fixture, key, "org");
            UUID originalSku = fixture.sql("SELECT id FROM skus WHERE org_id=?")
                    .param(org).query(UUID.class).single();
            UUID actor = ref(fixture, key, "owner");
            UUID other = fixture.sql("SELECT org_id FROM warehouses WHERE id=?")
                    .param(ref(fixture, key, "C")).query(UUID.class).single();
            String password = UUID.randomUUID().toString();
            fixture.sql("INSERT INTO waremap_auth.credentials(user_id,password_hash) VALUES (?,?),(?,?)")
                    .params(actor, encoder.encode(password), ref(fixture, key, "staff"), encoder.encode(password)).update();
            String login = "/auth/login";
            String ownerCredentials = "email=" + key + "owner@test.invalid&password=" + password;
            String employeeCredentials = "email=" + key + "staff@test.invalid&password=" + password;
            String root = "/organizations/" + org;
            String industry = root + "/industry";
            String audit = root + "/audit";
            get(employee, audit, 401);
            post(owner, login, ownerCredentials, true, 204);
            var initial = get(owner, "/me", 200).path("organizationSettings");
            assertThat(initial.size()).isOne();
            assertThat(initial.get(0).path("orgId").asString()).isEqualTo(org.toString());
            String revision = initial.get(0).path("revision").asString();
            var select = Map.of("revision", revision, "industryCode", "cosmetics");
            write(owner, "PUT", "/organizations/" + other + "/industry", select, 403);
            get(owner, "/organizations/" + other + "/audit", 403);
            get(owner, "/admin/audit", 403);
            write(owner, "PUT", industry, Map.of("revision", revision, "industryCode", "unknown"), 400);
            write(owner, "PUT", industry, select, 204);
            write(owner, "PUT", industry, select, 204);
            var saved = get(owner, "/me", 200).path("organizationSettings").get(0);
            assertThat(saved.path("industryCode").asString()).isEqualTo("cosmetics");
            post(owner, "/auth/logout", "", true, 204);
            post(employee, login, employeeCredentials, true, 204);
            assertThat(get(employee, "/me", 200).path("organizationSettings").get(0)).isEqualTo(saved);
            get(employee, audit, 403);
            write(employee, "PUT", industry, select, 403);
            post(device, login, ownerCredentials, true, 204);
            assertThat(get(device, "/me", 200).path("organizationSettings").get(0)).isEqualTo(saved);
            write(device, "PUT", industry, Map.of("revision", revision, "industryCode", "mom-baby",
                    "reason", "Stale selection"), 409);
            String next = saved.path("revision").asString();
            write(device, "PUT", industry, Map.of("revision", next, "industryCode", "mom-baby"), 400);
            write(device, "PUT", industry, Map.of("revision", next, "industryCode", "mom-baby",
                    "reason", "Correct selection"), 204);
            assertThat(get(employee, "/me", 200).path("organizationSettings").get(0)
                    .path("industryCode").asString()).isEqualTo("mom-baby");
            var log = get(device, audit + "?size=1", 200);
            assertThat(log.path("totalItems").asInt()).isEqualTo(2);
            var change = log.path("items").get(0);
            assertThat(change.path("actorId").asString()).isEqualTo(actor.toString());
            assertThat(change.path("occurredAt").asString()).isNotBlank();
            assertThat(change.path("industry").asString()).isEqualTo("mom-baby");
            assertThat(change.path("previousIndustry").asString()).isEqualTo("cosmetics");
            assertThat(change.path("reason").asString()).isEqualTo("Correct selection");
            assertThat(get(device, audit + "?page=2&size=1", 200).path("items").get(0)
                    .path("action").asString()).isEqualTo("SET_INDUSTRY");
            assertThat(fixture.sql("SELECT id FROM skus WHERE org_id=?")
                    .param(org).query(UUID.class).single()).isEqualTo(originalSku);
            assertThat(fixture.sql("SELECT count(*) FROM organizations WHERE id=? AND industry_code IS NULL")
                    .param(other).query(Long.class).single()).isOne();
        }
    }

    private JsonNode member(HttpClient browser, String path, String email) throws Exception {
        for (var member : get(browser, path, 200).path("items")) {
            if (member.path("email").asString().equals(email)) return member;
        }
        throw new AssertionError("Missing member");
    }

    private JsonNode write(HttpClient browser, String method, String path, Object payload, int status) throws Exception {
        var request = request(path).header("Content-Type", "application/json")
                .header("X-CSRF-TOKEN", get(browser, "/auth/csrf", 200).asString())
                .method(method, HttpRequest.BodyPublishers.ofString(json.writeValueAsString(payload))).build();
        return send(browser, request, status).path("data");
    }

    private UUID ref(JdbcClient fixture, String key, String name) {
        return fixture.sql("SELECT ref(?, ?)").params(key, name).query(UUID.class).single();
    }

    private UUID opening(JdbcClient fixture, String key, String site) {
        return fixture.sql("SELECT doc(?, ?, 'OPENING', ?, 1)").params(key, "opening" + site, site)
                .query(UUID.class).single();
    }

    private void approveOpening(UUID actor, UUID document, String command) {
        runtime.sql("""
                SELECT waremap.post_opening(?, ?, ?, '{"1":{"x":0,"y":0,"cols":1,"separated":true}}'::jsonb)
                """).params(actor, document, command).query().singleRow();
    }

    private JsonNode get(HttpClient browser, String path, int status) throws Exception {
        return send(browser, request(path).GET().build(), status).path("data");
    }

    private void post(HttpClient browser, String path, String body, boolean csrf, int status) throws Exception {
        var builder = request(path).header("Content-Type", "application/x-www-form-urlencoded");
        if (csrf) {
            builder.header("X-CSRF-TOKEN", get(browser, "/auth/csrf", 200).asString());
        }
        send(browser, builder.POST(HttpRequest.BodyPublishers.ofString(body)).build(), status);
    }

    private HttpRequest.Builder request(String path) {
        return HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + "/api/v1" + path));
    }

    private JsonNode send(HttpClient browser, HttpRequest request, int status) throws Exception {
        var response = browser.send(request, HttpResponse.BodyHandlers.ofString());
        assertThat(response.statusCode()).as(request.uri().getPath()).isEqualTo(status);
        if (status == 204) {
            assertThat(response.body()).isEmpty();
            return json.createObjectNode();
        }
        if (status >= 400) {
            assertThat(response.headers().firstValue("Content-Type").orElseThrow())
                    .startsWith("application/problem+json");
        }
        JsonNode body = json.readTree(response.body());
        assertThat(body.path("requestId").asString())
                .isEqualTo(response.headers().firstValue("X-Request-Id").orElseThrow());
        return body;
    }
}
