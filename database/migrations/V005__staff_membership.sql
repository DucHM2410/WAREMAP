-- Staff invitations hold a snapshot until the recipient accepts. Only the digest is persisted.
ALTER TABLE waremap.invitations
    ADD COLUMN token_digest text UNIQUE,
    ADD COLUMN proposed_roles jsonb;
ALTER TABLE waremap.org_memberships ADD COLUMN revision uuid NOT NULL DEFAULT gen_random_uuid();

CREATE FUNCTION waremap.managed_organizations(actor uuid)
RETURNS TABLE (org_id uuid, org_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT o.id, o.name::text
    FROM org_memberships m JOIN users u ON m.user_id=u.id JOIN organizations o ON m.org_id=o.id
    WHERE u.id=actor AND m.org_role='OWNER' AND m.status='ACTIVE'
        AND u.status='ACTIVE' AND o.status='ACTIVE'
    ORDER BY o.name,o.id;
$$;

CREATE FUNCTION waremap.require_owner(actor uuid, org uuid) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM managed_organizations(actor) WHERE org_id=org) THEN
        RAISE SQLSTATE 'P1001' USING MESSAGE='Owner required';
    END IF;
END $$;

-- Serialize invitations, activation and membership edits per organization.
CREATE FUNCTION waremap.lock_staff_scope(actor uuid, org uuid) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    PERFORM 1 FROM organizations WHERE id=org FOR UPDATE;
    PERFORM require_owner(actor,org);
END $$;

CREATE FUNCTION waremap.check_staff_limit(org uuid, accepting uuid DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE capacity bigint;
BEGIN
    SELECT staff_limit INTO capacity FROM subscriptions WHERE org_id=org AND status='ACTIVE'
        AND starts_at<=now() AND ends_at>now();
    IF capacity IS NULL THEN
        RAISE SQLSTATE 'P1002' USING MESSAGE='No active subscription';
    END IF;
    IF (SELECT count(*) FROM org_memberships WHERE org_id=org AND org_role='MEMBER')
       + (SELECT count(*) FROM invitations WHERE org_id=org AND invitation_role='MEMBER'
           AND status='PENDING' AND expires_at>now() AND id IS DISTINCT FROM accepting) >= capacity THEN
        RAISE SQLSTATE 'P1003' USING MESSAGE='Staff limit reached';
    END IF;
END $$;

CREATE FUNCTION waremap.validate_staff_roles(org uuid, roles jsonb) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    IF jsonb_typeof(roles) IS DISTINCT FROM 'object' OR EXISTS (
        SELECT FROM jsonb_each_text(roles) r
        LEFT JOIN warehouses w ON w.org_id=org AND w.id::text=r.key AND w.status='ACTIVE'
        WHERE w.id IS NULL OR r.value IS NULL OR r.value NOT IN ('MANAGER','STAFF','SALES')
    ) THEN
        RAISE SQLSTATE 'P1004' USING MESSAGE='Invalid warehouse or role';
    END IF;
END $$;

CREATE FUNCTION waremap.member_roles(member_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT coalesce(jsonb_object_agg(warehouse_id, role_code),'{}'::jsonb)
    FROM warehouse_grants WHERE membership_id=member_id;
$$;

CREATE FUNCTION waremap.staff_directory(actor uuid, org uuid)
RETURNS TABLE (id uuid, email text, status text, roles jsonb, revision uuid, expires_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    PERFORM require_owner(actor,org);
    RETURN QUERY
        SELECT m.id, u.email_normalized::text, m.status::text, member_roles(m.id), m.revision, NULL::timestamptz
        FROM org_memberships m JOIN users u ON m.user_id=u.id
        WHERE m.org_id=org AND m.org_role='MEMBER'
        UNION ALL
        SELECT i.id, i.email_normalized::text, 'PENDING', i.proposed_roles, NULL::uuid, i.expires_at
        FROM invitations i WHERE i.org_id=org AND i.invitation_role='MEMBER'
            AND i.status='PENDING' AND i.expires_at>now();
END $$;

CREATE FUNCTION waremap.invite_staff(actor uuid, org uuid, email text, roles jsonb, digest text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE invitation_id uuid;
BEGIN
    PERFORM lock_staff_scope(actor,org);
    PERFORM validate_staff_roles(org,roles);
    IF roles='{}'::jsonb THEN RAISE SQLSTATE 'P1004' USING MESSAGE='Missing warehouse'; END IF;
    IF EXISTS (SELECT FROM org_memberships m JOIN users u ON m.user_id=u.id
               WHERE m.org_id=org AND u.email_normalized=email)
        OR EXISTS (SELECT FROM invitations WHERE org_id=org AND email_normalized=email
                   AND status='PENDING' AND expires_at>now()) THEN
        RAISE SQLSTATE 'P1005' USING MESSAGE='Member or invitation already exists';
    END IF;
    PERFORM check_staff_limit(org);
    INSERT INTO invitations(org_id,issuer_id,email_normalized,invitation_role,expires_at,status,token_digest,proposed_roles)
        VALUES(org,actor,email,'MEMBER',now()+interval '72 hours','PENDING',digest,roles)
        RETURNING id INTO invitation_id;
    INSERT INTO audit_events(org_id,actor_id,action,object_type,object_id,result,after_json)
        VALUES(org,actor,'INVITE_STAFF','INVITATION',invitation_id,'SUCCESS',roles);
    RETURN invitation_id;
END $$;

CREATE FUNCTION waremap.revoke_staff_invite(actor uuid, org uuid, invitation_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    PERFORM lock_staff_scope(actor,org);
    UPDATE invitations SET status='REVOKED',token_digest=NULL
        WHERE id=invitation_id AND org_id=org AND invitation_role='MEMBER' AND status='PENDING';
    IF NOT FOUND THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Invitation unavailable'; END IF;
    INSERT INTO audit_events(org_id,actor_id,action,object_type,object_id,result)
        VALUES(org,actor,'REVOKE_INVITE','INVITATION',invitation_id,'SUCCESS');
END $$;

CREATE FUNCTION waremap.staff_invite_info(digest text)
RETURNS TABLE (email text, org_name text, existing boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT i.email_normalized::text, o.name::text, EXISTS (SELECT FROM users WHERE email_normalized=i.email_normalized)
    FROM invitations i JOIN organizations o ON o.id=i.org_id
    WHERE i.token_digest=digest AND i.invitation_role='MEMBER' AND i.status='PENDING'
        AND i.expires_at>now() AND o.status='ACTIVE';
$$;

CREATE FUNCTION waremap.assign_staff_roles(org uuid, member_id uuid, roles jsonb)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    PERFORM validate_staff_roles(org,roles);
    DELETE FROM warehouse_grants WHERE org_id=org AND membership_id=member_id;
    INSERT INTO warehouse_grants(org_id,membership_id,warehouse_id,role_code)
        SELECT org, member_id, key::uuid, value FROM jsonb_each_text(roles);
END $$;

-- Existing users must prove their identity. An invitation never resets a password.
CREATE FUNCTION waremap.accept_staff_invite(digest text, new_hash text, verified_user uuid, verified_version uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE invite invitations; recipient uuid; member_id uuid;
BEGIN
    SELECT * INTO invite FROM invitations WHERE token_digest=digest AND invitation_role='MEMBER';
    IF NOT FOUND THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Invitation unavailable'; END IF;
    PERFORM lock_staff_scope(invite.issuer_id, invite.org_id);
    SELECT * INTO invite FROM invitations WHERE token_digest=digest AND invitation_role='MEMBER'
        AND status='PENDING' AND expires_at>clock_timestamp() FOR UPDATE;
    IF NOT FOUND THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Invitation unavailable'; END IF;
    PERFORM check_staff_limit(invite.org_id,invite.id);
    IF verified_user IS NULL THEN
        INSERT INTO users(email_normalized) VALUES(invite.email_normalized)
            ON CONFLICT (email_normalized) DO NOTHING RETURNING id INTO recipient;
        IF recipient IS NULL THEN RAISE SQLSTATE 'P1007' USING MESSAGE='Account changed'; END IF;
        INSERT INTO waremap_auth.credentials(user_id,password_hash) VALUES(recipient,new_hash);
    ELSE
        SELECT id INTO recipient FROM users WHERE id=verified_user AND email_normalized=invite.email_normalized
            AND status='ACTIVE' FOR UPDATE;
        IF recipient IS NULL OR NOT session_active(recipient,verified_version) THEN
            RAISE SQLSTATE 'P1007' USING MESSAGE='Account changed';
        END IF;
    END IF;
    INSERT INTO org_memberships(org_id,user_id,org_role) VALUES(invite.org_id,recipient,'MEMBER')
        ON CONFLICT (org_id,user_id) DO NOTHING RETURNING id INTO member_id;
    IF member_id IS NULL THEN RAISE SQLSTATE 'P1005' USING MESSAGE='Member exists'; END IF;
    PERFORM assign_staff_roles(invite.org_id,member_id,invite.proposed_roles);
    UPDATE invitations SET status='ACCEPTED',accepted_at=now(),accepted_by=recipient,token_digest=NULL
        WHERE id=invite.id;
    INSERT INTO audit_events(org_id,actor_id,action,object_type,object_id,result,after_json)
        VALUES(invite.org_id,recipient,'ACCEPT_INVITE','MEMBERSHIP',member_id,'SUCCESS',invite.proposed_roles);
    RETURN member_id;
END $$;

CREATE FUNCTION waremap.update_staff(actor uuid, org uuid, member_id uuid, expected uuid, roles jsonb, enabled boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE member org_memberships; previous_roles jsonb; change_type text;
BEGIN
    PERFORM lock_staff_scope(actor,org);
    SELECT * INTO member FROM org_memberships WHERE id=member_id AND org_id=org AND org_role='MEMBER' FOR UPDATE;
    IF NOT FOUND THEN RAISE SQLSTATE 'P1001' USING MESSAGE='Invalid member'; END IF;
    IF member.revision IS DISTINCT FROM expected THEN RAISE SQLSTATE 'P1007' USING MESSAGE='Member changed'; END IF;
    previous_roles := member_roles(member_id);
    IF roles IS NOT NULL AND enabled IS NULL THEN
        PERFORM assign_staff_roles(org,member_id,roles);
        change_type := 'CHANGE_ROLES';
    ELSIF enabled IS NOT NULL AND roles IS NULL THEN
        UPDATE org_memberships SET status=CASE WHEN enabled THEN 'ACTIVE' ELSE 'INACTIVE' END WHERE id=member_id;
        change_type := CASE WHEN enabled THEN 'UNLOCK_MEMBER' ELSE 'LOCK_MEMBER' END;
    ELSE
        RAISE SQLSTATE 'P1004' USING MESSAGE='Invalid update';
    END IF;
    UPDATE org_memberships SET revision=gen_random_uuid() WHERE id=member_id;
    INSERT INTO audit_events(org_id,actor_id,action,object_type,object_id,result,before_json,after_json)
        SELECT org, actor, change_type,'MEMBERSHIP',member_id,'SUCCESS',
            jsonb_build_object('status',member.status,'roles',previous_roles),
            jsonb_build_object('status',m.status,'roles',member_roles(member_id))
        FROM org_memberships m WHERE m.id=member_id;
END $$;

-- A business owner can suspend membership only in their own organization.
CREATE FUNCTION waremap_auth.has_access(actor uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT EXISTS(SELECT FROM org_memberships m JOIN organizations o ON m.org_id=o.id
                  WHERE m.user_id=actor AND m.status='ACTIVE' AND o.status='ACTIVE')
        OR EXISTS(SELECT FROM platform_admins WHERE user_id=actor AND status='ACTIVE');
$$;

CREATE FUNCTION waremap_auth.membership_changed() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    IF NOT waremap_auth.has_access(NEW.user_id) THEN
        UPDATE waremap_auth.credentials SET session_version=gen_random_uuid() WHERE user_id=NEW.user_id;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER membership_suspended AFTER UPDATE OF status ON waremap.org_memberships
FOR EACH ROW WHEN (OLD.status='ACTIVE' AND NEW.status='INACTIVE')
EXECUTE FUNCTION waremap_auth.membership_changed();

CREATE OR REPLACE FUNCTION waremap.login_account(email text)
RETURNS TABLE (user_id uuid, password_hash text, session_version uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
    SELECT c.user_id, c.password_hash, c.session_version
    FROM waremap.users u JOIN waremap_auth.credentials c ON c.user_id=u.id
    WHERE u.email_normalized=email AND u.status='ACTIVE' AND waremap_auth.has_access(u.id);
$$;

CREATE OR REPLACE FUNCTION waremap.session_active(actor uuid, version uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
    SELECT EXISTS (SELECT FROM waremap.users u JOIN waremap_auth.credentials c ON c.user_id=u.id
        WHERE u.id=actor AND u.status='ACTIVE' AND c.session_version=version AND waremap_auth.has_access(actor));
$$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA waremap_auth FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION waremap.managed_organizations(uuid), waremap.require_owner(uuid,uuid),
    waremap.lock_staff_scope(uuid,uuid), waremap.check_staff_limit(uuid,uuid),
    waremap.validate_staff_roles(uuid,jsonb), waremap.member_roles(uuid), waremap.staff_directory(uuid,uuid),
    waremap.invite_staff(uuid,uuid,text,jsonb,text), waremap.revoke_staff_invite(uuid,uuid,uuid),
    waremap.staff_invite_info(text), waremap.assign_staff_roles(uuid,uuid,jsonb),
    waremap.accept_staff_invite(text,text,uuid,uuid), waremap.update_staff(uuid,uuid,uuid,uuid,jsonb,boolean)
FROM PUBLIC;
