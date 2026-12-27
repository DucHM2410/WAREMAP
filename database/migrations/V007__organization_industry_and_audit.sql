-- FR-03. The client sends the revision it saw, including for the first selection.
ALTER TABLE waremap.organizations ADD COLUMN industry_revision uuid NOT NULL DEFAULT gen_random_uuid();

CREATE FUNCTION waremap.organization_settings(actor uuid)
RETURNS TABLE(org_id uuid, org_name text, industry_code text, revision uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT o.id, o.name::text, o.industry_code, o.industry_revision
    FROM org_memberships m
    JOIN users u ON u.id=m.user_id
    JOIN organizations o ON o.id=m.org_id
    WHERE m.user_id=actor AND m.status='ACTIVE' AND u.status='ACTIVE'
        AND o.status='ACTIVE' AND plan_access(o.id)
    ORDER BY o.name,o.id;
$$;

CREATE FUNCTION waremap.set_industry(actor uuid, org uuid, expected uuid, choice text, reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE previous text; current_revision uuid;
BEGIN
    PERFORM lock_staff_scope(actor,org);
    SELECT industry_code,industry_revision INTO previous,current_revision FROM organizations WHERE id=org;
    IF choice IS NULL OR choice NOT IN ('mom-baby','cosmetics') THEN
        RAISE SQLSTATE 'P1201' USING MESSAGE='Invalid industry';
    END IF;
    -- A retry of the same choice is safe even when the previous response was lost.
    IF previous=choice THEN RETURN; END IF;
    IF expected IS DISTINCT FROM current_revision THEN
        RAISE SQLSTATE 'P1007' USING MESSAGE='Industry changed';
    END IF;
    IF previous IS NOT NULL AND nullif(btrim(reason),'') IS NULL THEN
        RAISE SQLSTATE 'P1202' USING MESSAGE='Change reason required';
    END IF;
    UPDATE organizations SET industry_code=choice, industry_revision=gen_random_uuid() WHERE id=org;
    INSERT INTO audit_events(org_id,actor_id,action,object_type,object_id,result,before_json,after_json)
        VALUES(org,actor,CASE WHEN previous IS NULL THEN 'SET_INDUSTRY' ELSE 'CHANGE_INDUSTRY' END,
               'ORGANIZATION',org,'SUCCESS',jsonb_build_object('industry',previous),
               jsonb_build_object('industry',choice,'reason',reason));
END $$;

-- NFR-08. Platform administrators can review service requests. Owners can review their
-- organization's access and configuration history. Never return arbitrary audit payloads.
CREATE INDEX admin_audit_time ON waremap.audit_events(org_id,occurred_at DESC,id DESC)
    WHERE object_type IN ('ORGANIZATION','ACCESS_REQUEST','INVITATION','MEMBERSHIP');

CREATE FUNCTION waremap.management_audit(actor uuid, org uuid)
RETURNS TABLE(id uuid, occurred_at timestamptz, actor_id uuid, actor_email text, action text,
              object_id uuid, target_name text, result text, previous_industry text, industry text,
              reason text, previous_roles jsonb, roles jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
BEGIN
    IF org IS NULL THEN
        PERFORM require_platform_admin(actor);
    ELSE
        PERFORM require_owner(actor,org);
    END IF;
    RETURN QUERY
        SELECT e.id,e.occurred_at,e.actor_id,u.email_normalized::text,e.action::text,e.object_id,
               coalesce(r.company_name::text,i.email_normalized::text,recipient.email_normalized::text,o.name::text),
               e.result,e.before_json->>'industry',e.after_json->>'industry',e.after_json->>'reason',
               CASE WHEN e.action='CHANGE_ROLES' THEN e.before_json->'roles' END,
               CASE WHEN e.action='CHANGE_ROLES' THEN e.after_json->'roles' END
        FROM audit_events e
        LEFT JOIN users u ON u.id=e.actor_id
        LEFT JOIN organizations o ON o.id=e.org_id
        LEFT JOIN access_requests r ON e.object_type='ACCESS_REQUEST' AND r.id=e.object_id
        LEFT JOIN invitations i ON e.object_type='INVITATION' AND i.id=e.object_id AND i.org_id=e.org_id
        LEFT JOIN org_memberships m ON e.object_type='MEMBERSHIP' AND m.id=e.object_id AND m.org_id=e.org_id
        LEFT JOIN users recipient ON recipient.id=m.user_id
        WHERE e.object_type IN ('ORGANIZATION','ACCESS_REQUEST','INVITATION','MEMBERSHIP')
          AND ((org IS NULL AND e.object_type='ACCESS_REQUEST')
            OR (e.org_id=org AND e.action IN ('APPROVE_REQUEST','REISSUE_REQUEST','INVITE_STAFF',
                'REVOKE_INVITE','ACCEPT_INVITE','CHANGE_ROLES','LOCK_MEMBER','UNLOCK_MEMBER',
                'SET_INDUSTRY','CHANGE_INDUSTRY')));
END $$;

REVOKE EXECUTE ON FUNCTION waremap.organization_settings(uuid),
    waremap.set_industry(uuid,uuid,uuid,text,text), waremap.management_audit(uuid,uuid) FROM PUBLIC;
