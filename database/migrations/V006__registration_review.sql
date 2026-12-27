-- FR-20. request_key stores only a digest of the private follow-up link.
ALTER TABLE waremap.access_requests
    DROP CONSTRAINT access_requests_status_check,
    ADD CHECK (status IN ('PENDING','NEEDS_INFO','APPROVED','REJECTED')),
    ADD COLUMN requested_warehouses integer NOT NULL DEFAULT 1,
    ADD COLUMN requested_staff integer NOT NULL DEFAULT 4,
    ADD COLUMN applicant_note text,
    ADD COLUMN submitted_at timestamptz NOT NULL DEFAULT now(),
    ADD COLUMN revision integer NOT NULL DEFAULT 1;

CREATE INDEX request_queue ON waremap.access_requests(status, submitted_at DESC);

CREATE FUNCTION waremap.is_platform_admin(actor uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT EXISTS (SELECT FROM platform_admins a JOIN users u ON u.id=a.user_id
                   WHERE u.id=actor AND a.status='ACTIVE' AND u.status='ACTIVE');
$$;

CREATE FUNCTION waremap.require_platform_admin(actor uuid) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    IF NOT is_platform_admin(actor) THEN
        RAISE SQLSTATE 'P1101' USING MESSAGE='Platform administrator required';
    END IF;
END $$;

CREATE FUNCTION waremap.submit_registration(digest text, contact text, email text, company text,
    plan text, sites integer, staff integer, note text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE registration uuid;
BEGIN
    INSERT INTO access_requests(request_key,applicant_name,applicant_email,company_name,requested_plan,
                                requested_warehouses,requested_staff,applicant_note,status)
        VALUES(digest,contact,email,company,plan,sites,staff,note,'PENDING') RETURNING id INTO registration;
    INSERT INTO audit_events(action,object_type,object_id,result)
        VALUES('SUBMIT_REQUEST','ACCESS_REQUEST',registration,'SUCCESS');
    RETURN registration;
END $$;

-- Follow-up links do not expose owner activation credentials or applicant data.
CREATE FUNCTION waremap.registration_status(digest text)
RETURNS TABLE(id uuid,status text,decision_note text,revision integer,plan_code text,
              warehouse_limit bigint,staff_limit bigint,ends_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT r.id,r.status,r.decision_note,r.revision,s.plan_code::text,s.warehouse_limit::bigint,
           s.staff_limit::bigint,s.ends_at
    FROM access_requests r LEFT JOIN subscriptions s ON s.access_request_id=r.id
    WHERE r.request_key=digest;
$$;

CREATE FUNCTION waremap.supplement_registration(digest text, expected integer, note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE registration uuid;
BEGIN
    UPDATE access_requests SET status='PENDING',decided_by=NULL,decided_at=NULL,decision_note=NULL,
            applicant_note=concat_ws(E'\n',nullif(applicant_note,''),note),revision=revision+1
        WHERE request_key=digest AND status='NEEDS_INFO' AND revision=expected RETURNING id INTO registration;
    IF NOT FOUND THEN RAISE SQLSTATE 'P1007' USING MESSAGE='Request changed'; END IF;
    INSERT INTO audit_events(action,object_type,object_id,result,after_json)
        VALUES('SUPPLEMENT_REQUEST','ACCESS_REQUEST',registration,'SUCCESS',jsonb_build_object('note',note));
END $$;

CREATE FUNCTION waremap.registration_queue(actor uuid, filter_status text)
RETURNS TABLE(id uuid,company_name text,applicant_name text,applicant_email text,requested_plan text,
    requested_warehouses integer,requested_staff integer,applicant_note text,submitted_at timestamptz,
    status text,decision_note text,revision integer,plan_code text,warehouse_limit bigint,staff_limit bigint,
    ends_at timestamptz,invitation_status text,expires_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    PERFORM require_platform_admin(actor);
    RETURN QUERY
        SELECT r.id,r.company_name::text,r.applicant_name::text,r.applicant_email::text,r.requested_plan::text,
               r.requested_warehouses,r.requested_staff,r.applicant_note,r.submitted_at,
               r.status,r.decision_note,r.revision,s.plan_code::text,s.warehouse_limit::bigint,s.staff_limit::bigint,
               s.ends_at,i.status,i.expires_at
        FROM access_requests r LEFT JOIN subscriptions s ON s.access_request_id=r.id
        LEFT JOIN invitations i ON i.access_request_id=r.id AND i.invitation_role='OWNER'
        WHERE filter_status IS NULL OR r.status=filter_status;
END $$;

CREATE FUNCTION waremap.review_registration(actor uuid, registration uuid, expected integer,
    decision text, note text, plan text, sites integer, staff integer, digest text)
RETURNS TABLE(organization_id uuid, subscription_id uuid, invitation_id uuid, issued boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE r access_requests; deadline timestamptz;
BEGIN
    PERFORM require_platform_admin(actor);
    -- Serialize before creating anything. A replay must not replace an already delivered link.
    SELECT * INTO r FROM access_requests WHERE id=registration FOR UPDATE;
    IF NOT FOUND THEN RAISE SQLSTATE 'P1102' USING MESSAGE='Request missing'; END IF;
    IF decision='APPROVE' AND r.status='APPROVED' THEN
        RETURN QUERY SELECT r.org_id,s.id,i.id,false FROM subscriptions s
            JOIN invitations i ON i.access_request_id=s.access_request_id AND i.invitation_role='OWNER'
            WHERE s.access_request_id=r.id;
        RETURN;
    END IF;
    IF r.revision IS DISTINCT FROM expected THEN RAISE SQLSTATE 'P1007' USING MESSAGE='Request changed'; END IF;
    issued := false;
    IF decision='REISSUE' AND r.status='APPROVED' THEN
        organization_id := r.org_id;
        SELECT id,ends_at INTO subscription_id,deadline FROM subscriptions
            WHERE access_request_id=r.id AND status='ACTIVE' AND starts_at<=now() AND ends_at>now();
        IF NOT FOUND THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Plan unavailable'; END IF;
        UPDATE invitations SET issuer_id=actor,token_digest=digest,expires_at=least(deadline,now()+interval '72 hours')
            WHERE access_request_id=r.id AND invitation_role='OWNER' AND status='PENDING'
            RETURNING id INTO invitation_id;
        IF NOT FOUND THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Invitation unavailable'; END IF;
        UPDATE access_requests SET revision=revision+1 WHERE id=r.id;
        issued := true;
    ELSIF r.status='PENDING' AND decision='APPROVE' THEN
        INSERT INTO organizations(code,name) VALUES('WM-'||r.id,r.company_name) RETURNING id INTO organization_id;
        UPDATE access_requests SET org_id=organization_id,status='APPROVED',decided_by=actor,decided_at=now(),
            revision=revision+1 WHERE id=r.id;
        deadline := now()+CASE WHEN plan='free' THEN interval '7 days' ELSE interval '1 month' END;
        INSERT INTO subscriptions(org_id,access_request_id,plan_code,warehouse_limit,staff_limit,starts_at,ends_at,status)
            VALUES(organization_id,r.id,plan,sites,staff,now(),deadline,'ACTIVE') RETURNING id INTO subscription_id;
        INSERT INTO invitations(org_id,issuer_id,email_normalized,invitation_role,access_request_id,
                                expires_at,status,token_digest)
            VALUES(organization_id,actor,r.applicant_email,'OWNER',r.id,
                   least(deadline,now()+interval '72 hours'),'PENDING',digest) RETURNING id INTO invitation_id;
        issued := true;
    ELSIF r.status='PENDING' AND decision IN ('NEEDS_INFO','REJECT') AND btrim(note)<>'' THEN
        UPDATE access_requests SET status=CASE WHEN decision='REJECT' THEN 'REJECTED' ELSE 'NEEDS_INFO' END,
            decided_by=actor,decided_at=now(),decision_note=note,revision=revision+1 WHERE id=r.id;
    ELSE
        RAISE SQLSTATE 'P1007' USING MESSAGE='Request changed';
    END IF;
    INSERT INTO audit_events(org_id,actor_id,action,object_type,object_id,result,after_json)
        VALUES(organization_id,actor,decision||'_REQUEST','ACCESS_REQUEST',r.id,'SUCCESS',
               jsonb_build_object('note',note,'plan',plan,'warehouses',sites,'staff',staff,'invitation',invitation_id));
    RETURN NEXT;
END $$;

-- Existing installations may have organizations predating the registration flow.
CREATE FUNCTION waremap.plan_access(org uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT NOT EXISTS (SELECT FROM access_requests WHERE org_id=org AND status='APPROVED')
        OR EXISTS (SELECT FROM subscriptions WHERE org_id=org AND status='ACTIVE'
                   AND starts_at<=now() AND ends_at>now());
$$;

CREATE FUNCTION waremap.guard_warehouse_limit() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE capacity bigint;
BEGIN
    IF NEW.status='ACTIVE' THEN
        PERFORM 1 FROM organizations WHERE id=NEW.org_id FOR UPDATE;
        SELECT warehouse_limit INTO capacity FROM subscriptions WHERE org_id=NEW.org_id
            AND status='ACTIVE' AND starts_at<=now() AND ends_at>now();
        IF NOT plan_access(NEW.org_id) OR
           (SELECT count(*) FROM warehouses WHERE org_id=NEW.org_id AND status='ACTIVE' AND id<>NEW.id) >= capacity THEN
            RAISE SQLSTATE 'P1103' USING MESSAGE='Warehouse limit reached';
        END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER warehouse_limit_guard BEFORE INSERT OR UPDATE OF status,org_id ON waremap.warehouses
FOR EACH ROW EXECUTE FUNCTION waremap.guard_warehouse_limit();

CREATE OR REPLACE FUNCTION waremap.authorized(actor uuid, org uuid, site uuid, task text) RETURNS boolean
LANGUAGE sql STABLE SET search_path=waremap,pg_catalog AS $$
    SELECT EXISTS (SELECT FROM users u JOIN org_memberships m ON m.user_id=u.id
        JOIN organizations o ON o.id=m.org_id JOIN warehouses w ON w.org_id=o.id
        LEFT JOIN warehouse_grants g ON (g.org_id,g.membership_id,g.warehouse_id)=(o.id,m.id,w.id)
        WHERE plan_access(org) AND u.id=actor AND o.id=org AND w.id=site AND u.status='ACTIVE' AND m.status='ACTIVE'
          AND w.status='ACTIVE' AND o.status='ACTIVE' AND task IN ('VIEW','WRITE','APPROVE')
          AND (m.org_role='OWNER' OR g.role_code='MANAGER' OR (g.role_code='STAFF' AND task IN ('VIEW','WRITE'))
               OR (g.role_code='SALES' AND task='VIEW')));
$$;

CREATE OR REPLACE FUNCTION waremap.managed_organizations(actor uuid)
RETURNS TABLE (org_id uuid, org_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT o.id, o.name::text
    FROM org_memberships m JOIN users u ON m.user_id=u.id JOIN organizations o ON m.org_id=o.id
    WHERE plan_access(o.id) AND u.id=actor AND m.org_role='OWNER' AND m.status='ACTIVE'
        AND u.status='ACTIVE' AND o.status='ACTIVE'
    ORDER BY o.name,o.id;
$$;

CREATE FUNCTION waremap.owner_plans(actor uuid)
RETURNS TABLE(org_id uuid,org_name text,plan_code text,warehouse_limit bigint,staff_limit bigint,ends_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT m.org_id,m.org_name,s.plan_code::text,s.warehouse_limit::bigint,s.staff_limit::bigint,s.ends_at
    FROM managed_organizations(actor) m LEFT JOIN subscriptions s ON s.org_id=m.org_id
        AND s.status='ACTIVE' AND s.starts_at<=now() AND s.ends_at>now()
    ORDER BY m.org_name,m.org_id;
$$;

CREATE OR REPLACE FUNCTION waremap.staff_invite_info(digest text)
RETURNS TABLE (email text, org_name text, existing boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT i.email_normalized::text, o.name::text, EXISTS (SELECT FROM users WHERE email_normalized=i.email_normalized)
    FROM invitations i JOIN organizations o ON o.id=i.org_id
    WHERE i.token_digest=digest AND i.invitation_role IN ('MEMBER','OWNER') AND plan_access(o.id) AND i.status='PENDING'
        AND i.expires_at>now() AND o.status='ACTIVE';
$$;

-- The invitation determines the role. The client cannot choose or upgrade it.
CREATE OR REPLACE FUNCTION waremap.accept_staff_invite(digest text, new_hash text, verified_user uuid, verified_version uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE invite invitations; recipient uuid; member_id uuid;
BEGIN
    SELECT * INTO invite FROM invitations WHERE token_digest=digest;
    IF NOT FOUND THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Invitation unavailable'; END IF;
    IF invite.invitation_role='OWNER' THEN
        PERFORM 1 FROM organizations WHERE id=invite.org_id AND status='ACTIVE' FOR UPDATE;
        IF NOT FOUND OR NOT plan_access(invite.org_id) OR NOT EXISTS (
            SELECT FROM access_requests WHERE id=invite.access_request_id AND org_id=invite.org_id
                AND applicant_email=invite.email_normalized AND status='APPROVED'
        ) THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Invitation unavailable'; END IF;
    ELSE
        PERFORM lock_staff_scope(invite.issuer_id, invite.org_id);
    END IF;
    SELECT * INTO invite FROM invitations WHERE token_digest=digest
        AND status='PENDING' AND expires_at>clock_timestamp() FOR UPDATE;
    IF NOT FOUND THEN RAISE SQLSTATE 'P1006' USING MESSAGE='Invitation unavailable'; END IF;
    IF invite.invitation_role='MEMBER' THEN
        PERFORM check_staff_limit(invite.org_id,invite.id);
    END IF;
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
    INSERT INTO org_memberships(org_id,user_id,org_role) VALUES(invite.org_id,recipient,invite.invitation_role)
        ON CONFLICT (org_id,user_id) DO NOTHING RETURNING id INTO member_id;
    IF member_id IS NULL THEN RAISE SQLSTATE 'P1005' USING MESSAGE='Member exists'; END IF;
    IF invite.invitation_role='MEMBER' THEN
        PERFORM assign_staff_roles(invite.org_id,member_id,invite.proposed_roles);
    END IF;
    UPDATE invitations SET status='ACCEPTED',accepted_at=now(),accepted_by=recipient,token_digest=NULL
        WHERE id=invite.id;
    INSERT INTO audit_events(org_id,actor_id,action,object_type,object_id,result,after_json)
        VALUES(invite.org_id,recipient,'ACCEPT_INVITE','MEMBERSHIP',member_id,'SUCCESS',invite.proposed_roles);
    RETURN member_id;
END $$;

REVOKE EXECUTE ON FUNCTION
    waremap.is_platform_admin(uuid),
    waremap.submit_registration(text,text,text,text,text,integer,integer,text),
    waremap.registration_status(text),
    waremap.supplement_registration(text,integer,text),
    waremap.registration_queue(uuid,text),
    waremap.review_registration(uuid,uuid,integer,text,text,text,integer,integer,text),
    waremap.owner_plans(uuid),
    waremap.require_platform_admin(uuid), waremap.plan_access(uuid), waremap.guard_warehouse_limit()
FROM PUBLIC;
