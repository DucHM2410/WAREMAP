package vn.waremap.backend;

import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.test.context.bean.override.mockito.MockitoBean;

@SpringBootTest(properties = {
        "spring.autoconfigure.exclude=org.springframework.boot.jdbc.autoconfigure.DataSourceAutoConfiguration",
        "management.health.db.enabled=false"
})
class WaremapBackendApplicationTests {

    @MockitoBean
    JdbcClient jdbc;

	@Test
	void contextLoads() {
	}

}
