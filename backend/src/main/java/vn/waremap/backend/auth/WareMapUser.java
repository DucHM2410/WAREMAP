package vn.waremap.backend.auth;

import java.util.List;
import java.util.UUID;
import org.springframework.security.core.userdetails.User;

// Spring erases the password hash after authentication. Warehouse grants stay in PostgreSQL.
public final class WareMapUser extends User {
    private final UUID id;
    private final UUID sessionVersion;

    WareMapUser(UUID id, String email, String hash, UUID sessionVersion) {
        super(email, hash, List.of());
        this.id = id;
        this.sessionVersion = sessionVersion;
    }

    public UUID id() {
        return id;
    }

    UUID sessionVersion() {
        return sessionVersion;
    }
}
