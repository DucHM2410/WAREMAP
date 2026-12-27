package vn.waremap.backend;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.UUID;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.security.crypto.password.PasswordEncoder;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import static org.assertj.core.api.Assertions.assertThat;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
abstract class DatabaseApiTestSupport {
    @Value("${local.server.port}")
    int port;

    @Autowired ObjectMapper json;
    @Autowired PasswordEncoder encoder;
    @Autowired JdbcClient runtime;

    protected JsonNode write(HttpClient browser, String method, String path, Object payload, int status) throws Exception {
        var request = request(path).header("Content-Type", "application/json")
                .header("X-CSRF-TOKEN", get(browser, "/auth/csrf", 200).asString())
                .method(method, HttpRequest.BodyPublishers.ofString(json.writeValueAsString(payload))).build();
        return send(browser, request, status).path("data");
    }

    protected UUID ref(JdbcClient fixture, String key, String name) {
        return fixture.sql("SELECT ref(?, ?)").params(key, name).query(UUID.class).single();
    }

    protected JsonNode get(HttpClient browser, String path, int status) throws Exception {
        return send(browser, request(path).GET().build(), status).path("data");
    }

    protected void post(HttpClient browser, String path, String body, boolean csrf, int status) throws Exception {
        var builder = request(path).header("Content-Type", "application/x-www-form-urlencoded");
        if (csrf) {
            builder.header("X-CSRF-TOKEN", get(browser, "/auth/csrf", 200).asString());
        }
        send(browser, builder.POST(HttpRequest.BodyPublishers.ofString(body)).build(), status);
    }

    protected HttpRequest.Builder request(String path) {
        return HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + "/api/v1" + path));
    }

    protected JsonNode send(HttpClient browser, HttpRequest request, int status) throws Exception {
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
