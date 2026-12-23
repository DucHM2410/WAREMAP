-- Local sign-in is separate from domain users and external identity subjects.
CREATE SCHEMA waremap_auth;
REVOKE ALL ON SCHEMA waremap_auth FROM PUBLIC;

CREATE TABLE waremap_auth.credentials (
    user_id uuid PRIMARY KEY REFERENCES waremap.users(id) ON DELETE CASCADE,
    password_hash text NOT NULL CHECK (btrim(password_hash) <> ''),
    session_version uuid NOT NULL DEFAULT gen_random_uuid()
);

CREATE FUNCTION waremap_auth.rotate_version() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    NEW.session_version := gen_random_uuid();
    RETURN NEW;
END $$;

CREATE TRIGGER password_changed BEFORE UPDATE OF password_hash ON waremap_auth.credentials
FOR EACH ROW EXECUTE FUNCTION waremap_auth.rotate_version();

CREATE FUNCTION waremap_auth.revoke_sessions() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    UPDATE waremap_auth.credentials SET session_version = gen_random_uuid() WHERE user_id = NEW.id;
    RETURN NEW;
END $$;

CREATE TRIGGER account_changed AFTER UPDATE OF status, email_normalized ON waremap.users
FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status OR OLD.email_normalized IS DISTINCT FROM NEW.email_normalized)
EXECUTE FUNCTION waremap_auth.revoke_sessions();

CREATE FUNCTION waremap.login_account(email text)
RETURNS TABLE (user_id uuid, password_hash text, session_version uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    SELECT c.user_id, c.password_hash, c.session_version
    FROM waremap.users u JOIN waremap_auth.credentials c ON c.user_id = u.id
    WHERE u.email_normalized = email AND u.status = 'ACTIVE';
$$;

CREATE FUNCTION waremap.session_active(actor uuid, version uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    SELECT EXISTS (
        SELECT FROM waremap.users u JOIN waremap_auth.credentials c ON c.user_id = u.id
        WHERE u.id = actor AND u.status = 'ACTIVE' AND c.session_version = version
    );
$$;

CREATE FUNCTION waremap.warehouse_permissions(actor uuid, organization uuid, site uuid)
RETURNS TABLE (org_id uuid, org_name text, warehouse_id uuid, warehouse_name text,
               role_code text, can_write boolean, can_approve boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
    SELECT o.id, o.name::text, w.id, w.name::text,
           CASE WHEN m.org_role = 'OWNER' THEN 'OWNER' ELSE g.role_code END,
           authorized(actor, o.id, w.id, 'WRITE'), authorized(actor, o.id, w.id, 'APPROVE')
    FROM org_memberships m
    JOIN organizations o ON o.id = m.org_id
    JOIN warehouses w ON w.org_id = o.id
    LEFT JOIN warehouse_grants g ON (g.org_id, g.membership_id, g.warehouse_id) = (o.id, m.id, w.id)
    WHERE m.user_id = actor AND (organization IS NULL OR o.id = organization)
      AND (site IS NULL OR w.id = site) AND authorized(actor, o.id, w.id, 'VIEW')
    ORDER BY o.name, o.id, w.name, w.id;
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA waremap_auth FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION waremap.login_account(text), waremap.session_active(uuid,uuid),
    waremap.warehouse_permissions(uuid,uuid,uuid) FROM PUBLIC;
