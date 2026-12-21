package vn.waremap.backend;

import org.junit.jupiter.api.Test;
import org.springframework.boot.test.context.SpringBootTest;

@SpringBootTest(properties = {
        "spring.autoconfigure.exclude=org.springframework.boot.jdbc.autoconfigure.DataSourceAutoConfiguration",
        "management.health.db.enabled=false"
})
class WaremapBackendApplicationTests {

	@Test
	void contextLoads() {
	}

}
