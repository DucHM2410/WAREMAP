-- scope catalog
CREATE SCHEMA waremap;
REVOKE ALL ON SCHEMA waremap FROM PUBLIC;
SET LOCAL search_path = waremap, pg_catalog;
-- Access to each exposed routine is granted explicitly to the trusted backend.
-- Schema usage is private from the first iteration.


CREATE DOMAIN positive_units AS bigint CHECK (VALUE > 0);
CREATE DOMAIN cm AS numeric(15,3) CHECK (VALUE > 0 AND VALUE < 'Infinity');
CREATE DOMAIN label AS text CHECK (btrim(VALUE) <> '');
CREATE DOMAIN life AS text CHECK (VALUE IN ('ACTIVE','INACTIVE'));
CREATE DOMAIN measurement AS text CHECK (VALUE IN ('VERIFIED','UNVERIFIED'));

CREATE TABLE organizations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code label NOT NULL UNIQUE, name label NOT NULL, industry_code text,
    status life NOT NULL DEFAULT 'ACTIVE'
);


CREATE TABLE users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email_normalized label NOT NULL UNIQUE CHECK (email_normalized = lower(btrim(email_normalized))),
    identity_subject label UNIQUE, status life NOT NULL DEFAULT 'ACTIVE', created_at timestamptz NOT NULL DEFAULT now()
);


CREATE TABLE warehouses (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    code label NOT NULL, name label NOT NULL, time_zone label NOT NULL DEFAULT 'Asia/Ho_Chi_Minh',
    near_expiry_days integer NOT NULL DEFAULT 30 CHECK (near_expiry_days >= 0), status life NOT NULL DEFAULT 'ACTIVE',
    UNIQUE (org_id, code),
    UNIQUE (org_id, id)
);


CREATE TABLE org_memberships (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    user_id uuid NOT NULL REFERENCES users, org_role text NOT NULL CHECK (org_role IN ('OWNER','MEMBER')),
    status life NOT NULL DEFAULT 'ACTIVE', UNIQUE (org_id, user_id),
    UNIQUE (org_id, id)
);


CREATE TABLE warehouse_grants (
    org_id uuid NOT NULL, membership_id uuid NOT NULL, warehouse_id uuid NOT NULL,
    role_code text NOT NULL CHECK (role_code IN ('MANAGER','STAFF','SALES')),
    PRIMARY KEY (org_id, membership_id, warehouse_id),
    FOREIGN KEY (org_id, membership_id) REFERENCES org_memberships(org_id,id),
    FOREIGN KEY (org_id, warehouse_id) REFERENCES warehouses(org_id,id)
);
CREATE TABLE platform_admins (user_id uuid PRIMARY KEY REFERENCES users, status life NOT NULL DEFAULT 'ACTIVE');

CREATE TABLE access_requests (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid REFERENCES organizations, applicant_name label NOT NULL, applicant_email label NOT NULL,
    company_name label NOT NULL, requested_plan label NOT NULL, request_key label NOT NULL UNIQUE,
    status text NOT NULL CHECK (status IN ('PENDING','APPROVED','REJECTED')),
    decided_by uuid REFERENCES platform_admins, decided_at timestamptz, decision_note text,
    CHECK ((status='PENDING' AND decided_by IS NULL AND decided_at IS NULL) OR
           (status<>'PENDING' AND decided_by IS NOT NULL AND decided_at IS NOT NULL)),
    CHECK (status<>'APPROVED' OR org_id IS NOT NULL), UNIQUE(org_id,id)
);


CREATE TABLE subscriptions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    access_request_id uuid UNIQUE, plan_code label NOT NULL, warehouse_limit positive_units NOT NULL, staff_limit positive_units NOT NULL,
    starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL CHECK (ends_at>starts_at), status life NOT NULL,
    FOREIGN KEY (org_id,access_request_id) REFERENCES access_requests(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE invitations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    issuer_id uuid NOT NULL REFERENCES users, email_normalized label NOT NULL CHECK (email_normalized=lower(btrim(email_normalized))),
    invitation_role text NOT NULL CHECK (invitation_role IN ('OWNER','MEMBER')), expires_at timestamptz NOT NULL,
    accepted_by uuid REFERENCES users, accepted_at timestamptz, status text NOT NULL CHECK(status IN ('PENDING','ACCEPTED','REVOKED','EXPIRED')),
    access_request_id uuid, provider_invite_ref text UNIQUE,
    CHECK ((status='ACCEPTED')=(accepted_at IS NOT NULL) AND (accepted_at IS NULL)=(accepted_by IS NULL) AND accepted_at<expires_at),
    FOREIGN KEY (org_id,access_request_id) REFERENCES access_requests(org_id,id),
    UNIQUE (org_id, id)
);


CREATE UNIQUE INDEX one_owner_invitation ON invitations(access_request_id) WHERE invitation_role='OWNER';

CREATE TABLE racks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    warehouse_id uuid NOT NULL, code label NOT NULL, label text, layout_x_cm numeric NOT NULL DEFAULT 0,
    layout_y_cm numeric NOT NULL DEFAULT 0, rotation_deg numeric NOT NULL DEFAULT 0, outer_w_cm cm, outer_d_cm cm, outer_h_cm cm,
    status life NOT NULL DEFAULT 'ACTIVE', UNIQUE(org_id,warehouse_id,code), UNIQUE(org_id,warehouse_id,id),
    FOREIGN KEY(org_id,warehouse_id) REFERENCES warehouses(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE rack_levels (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    warehouse_id uuid NOT NULL, rack_id uuid NOT NULL, level_no positive_units NOT NULL, elevation_cm numeric CHECK(elevation_cm>=0),
    status life NOT NULL DEFAULT 'ACTIVE', UNIQUE(org_id,rack_id,level_no), UNIQUE(org_id,warehouse_id,id),
    FOREIGN KEY(org_id,warehouse_id,rack_id) REFERENCES racks(org_id,warehouse_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE storage_slots (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    warehouse_id uuid NOT NULL, level_id uuid NOT NULL, slot_no positive_units NOT NULL, stable_code label NOT NULL,
    inner_w_cm cm, inner_d_cm cm, inner_h_cm cm, measurement_state measurement NOT NULL,
    layout_revision bigint NOT NULL DEFAULT 0 CHECK(layout_revision>=0), status life NOT NULL DEFAULT 'ACTIVE',
    CHECK(measurement_state<>'VERIFIED' OR num_nonnulls(inner_w_cm,inner_d_cm,inner_h_cm)=3),
    UNIQUE(org_id,level_id,slot_no), UNIQUE(org_id,stable_code), UNIQUE(org_id,warehouse_id,id),
    FOREIGN KEY(org_id,warehouse_id,level_id) REFERENCES rack_levels(org_id,warehouse_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE skus (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    code label NOT NULL, normalized_code text GENERATED ALWAYS AS (upper(btrim(code))) STORED,
    name label NOT NULL, variant text, category text, base_uom label NOT NULL, status life NOT NULL DEFAULT 'ACTIVE',
    UNIQUE(org_id,normalized_code),
    UNIQUE (org_id, id)
);


CREATE TABLE lots (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    sku_id uuid NOT NULL, printed_lot_code label NOT NULL,
    normalized_printed_lot_code text GENERATED ALWAYS AS (upper(btrim(printed_lot_code))) STORED,
    expiry_date date NOT NULL, production_date date CHECK(production_date<=expiry_date), origin_country text, verified_at timestamptz,
    UNIQUE(org_id,sku_id,normalized_printed_lot_code), UNIQUE(org_id,sku_id,id),
    FOREIGN KEY(org_id,sku_id) REFERENCES skus(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE suppliers (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    code label NOT NULL, name label NOT NULL, status life NOT NULL DEFAULT 'ACTIVE', UNIQUE(org_id,code),
    UNIQUE (org_id, id)
);


CREATE TABLE package_profiles (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    sku_id uuid NOT NULL, version_code label NOT NULL, mode text NOT NULL CHECK(mode IN ('PIECE','CARTON')),
    shape label NOT NULL DEFAULT 'BOX', outer_w_cm cm, outer_d_cm cm, outer_h_cm cm, units_per_carton positive_units,
    max_layers integer NOT NULL DEFAULT 1 CHECK(max_layers BETWEEN 1 AND 5), measurement_state measurement NOT NULL,
    measured_by uuid REFERENCES users, measured_at timestamptz,
    CHECK (mode<>'PIECE' OR units_per_carton IS NOT DISTINCT FROM 1),
    CHECK (measurement_state<>'VERIFIED' OR num_nonnulls(outer_w_cm,outer_d_cm,outer_h_cm,measured_by,measured_at)=5),
    UNIQUE(org_id,sku_id,version_code), FOREIGN KEY(org_id,sku_id) REFERENCES skus(org_id,id),
    UNIQUE (org_id, id)
);


CREATE INDEX lots_fefo ON lots(org_id,sku_id,expiry_date,id);
CREATE FUNCTION authorized(actor uuid, org uuid, site uuid, task text) RETURNS boolean
LANGUAGE sql STABLE SET search_path=waremap,pg_catalog AS $$
    SELECT EXISTS (SELECT FROM users u JOIN org_memberships m ON m.user_id=u.id
        JOIN organizations o ON o.id=m.org_id JOIN warehouses w ON w.org_id=o.id
        LEFT JOIN warehouse_grants g ON (g.org_id,g.membership_id,g.warehouse_id)=(o.id,m.id,w.id)
        WHERE u.id=actor AND o.id=org AND w.id=site AND u.status='ACTIVE' AND m.status='ACTIVE'
          AND w.status='ACTIVE' AND o.status='ACTIVE' AND task IN ('VIEW','WRITE','APPROVE')
          AND (m.org_role='OWNER' OR g.role_code='MANAGER' OR (g.role_code='STAFF' AND task IN ('VIEW','WRITE'))
               OR (g.role_code='SALES' AND task='VIEW')));
$$;
CREATE FUNCTION require_ok(ok boolean, message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION USING ERRCODE='P0001', MESSAGE=message; END IF;
END $$;
CREATE FUNCTION immutable_record() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Immutable record: %', TG_TABLE_NAME; END $$;
CREATE FUNCTION validate_plan() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM 1 FROM organizations WHERE id=NEW.org_id FOR UPDATE;
    IF NEW.access_request_id IS NOT NULL THEN
        PERFORM require_ok(EXISTS(SELECT FROM access_requests WHERE id=NEW.access_request_id AND org_id=NEW.org_id AND status='APPROVED'),'Request is not approved');
    END IF;
    PERFORM require_ok(NEW.status<>'ACTIVE' OR NOT EXISTS(SELECT FROM subscriptions s WHERE s.org_id=NEW.org_id
        AND s.id<>NEW.id AND s.status='ACTIVE' AND tstzrange(s.starts_at,s.ends_at) && tstzrange(NEW.starts_at,NEW.ends_at)), 'Plan overlap');
    RETURN NEW;
END $$;
CREATE TRIGGER plan_guard BEFORE INSERT OR UPDATE ON subscriptions FOR EACH ROW EXECUTE FUNCTION validate_plan();
CREATE INDEX active_subscription_lookup ON subscriptions(org_id,starts_at,ends_at) WHERE status='ACTIVE';
CREATE TRIGGER profile_version BEFORE UPDATE OR DELETE ON package_profiles FOR EACH ROW EXECUTE FUNCTION immutable_record();

-- stock and documents
CREATE TABLE inventory_documents (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    doc_no label NOT NULL, doc_type text NOT NULL, status text NOT NULL DEFAULT 'DRAFT',
    source_warehouse_id uuid, destination_warehouse_id uuid, supplier_id uuid, source_reference text, related_document_id uuid,
    assigned_to uuid, planned_date date, effective_at timestamptz, correction_kind text, closed_at timestamptz, closed_by uuid REFERENCES users,
    UNIQUE(org_id,doc_no), CHECK ((closed_at IS NOT NULL)=(status='CLOSED') AND (closed_at IS NULL)=(closed_by IS NULL)),
    CHECK (CASE doc_type
     WHEN 'TRANSFER' THEN num_nonnulls(source_warehouse_id,destination_warehouse_id)=2 AND source_warehouse_id<>destination_warehouse_id
     WHEN 'ISSUE' THEN source_warehouse_id IS NOT NULL AND destination_warehouse_id IS NULL
     WHEN 'STOCKTAKE' THEN source_warehouse_id IS NOT NULL AND destination_warehouse_id IS NULL
     WHEN 'SUPPLIER_RECEIPT' THEN destination_warehouse_id IS NOT NULL AND source_warehouse_id IS NULL AND supplier_id IS NOT NULL AND nullif(btrim(source_reference),'') IS NOT NULL
     WHEN 'OPENING' THEN destination_warehouse_id IS NOT NULL AND source_warehouse_id IS NULL
     WHEN 'CORRECTION' THEN destination_warehouse_id IS NOT NULL AND related_document_id IS NOT NULL AND correction_kind IS NOT NULL
     ELSE false END),
    CHECK((doc_type='CORRECTION')=(correction_kind IS NOT NULL) AND correction_kind IN ('LATE','EXCESS','RETURN','DISPOSE','REVERSAL')),
    CHECK (CASE doc_type WHEN 'TRANSFER' THEN status IN ('DRAFT','PACKING','SENT','PROCESSING','CLOSED','CANCELED')
     WHEN 'STOCKTAKE' THEN status IN ('DRAFT','PENDING','RECOUNT','POSTED','REJECTED')
     WHEN 'OPENING' THEN status IN ('DRAFT','POSTED') WHEN 'ISSUE' THEN status IN ('DRAFT','POSTED','CANCELED')
     ELSE status IN ('DRAFT','PROCESSING','CLOSED','CANCELED') END),
    FOREIGN KEY(org_id,source_warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,destination_warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,supplier_id) REFERENCES suppliers(org_id,id),
    FOREIGN KEY(org_id,related_document_id) REFERENCES inventory_documents(org_id,id),
    FOREIGN KEY(org_id,assigned_to) REFERENCES org_memberships(org_id,user_id),
    UNIQUE (org_id, id)
);


CREATE TABLE document_lines (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    document_id uuid NOT NULL, line_no positive_units NOT NULL, lot_id uuid NOT NULL, source_slot_id uuid, target_slot_id uuid,
    planned_qty bigint NOT NULL CHECK(planned_qty>=0), slot_address_snapshot text, related_line_id uuid, related_carton_id uuid,
    package_profile_id uuid NOT NULL, source_exception_id uuid, approved_qty bigint CHECK(approved_qty>0 AND approved_qty<=planned_qty),
    UNIQUE(org_id,document_id,line_no), UNIQUE(org_id,id,lot_id), FOREIGN KEY(org_id,document_id) REFERENCES inventory_documents(org_id,id),
    FOREIGN KEY(org_id,lot_id) REFERENCES lots(org_id,id),
    FOREIGN KEY(org_id,source_slot_id) REFERENCES storage_slots(org_id,id),
    FOREIGN KEY(org_id,target_slot_id) REFERENCES storage_slots(org_id,id),
    FOREIGN KEY(org_id,related_line_id) REFERENCES document_lines(org_id,id),
    FOREIGN KEY(org_id,package_profile_id) REFERENCES package_profiles(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE operations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    command_key label NOT NULL, action_type label NOT NULL, request_payload_hash label NOT NULL, actor_id uuid NOT NULL REFERENCES users,
    document_id uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(), result_ref jsonb, completed_at timestamptz,
    UNIQUE(org_id,command_key), CHECK((completed_at IS NULL)=(result_ref IS NULL)), FOREIGN KEY(org_id,document_id) REFERENCES inventory_documents(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE opening_imports (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    document_id uuid NOT NULL, warehouse_id uuid NOT NULL, import_key label NOT NULL, cutover_date date NOT NULL,
    source_file_ref label NOT NULL, import_payload_fingerprint label NOT NULL, approved_by uuid REFERENCES users, status text NOT NULL CHECK(status IN ('PREPARING','INVALID','READY','POSTED')),
    validation_summary jsonb, posted_at timestamptz, posted_by uuid REFERENCES users,
    CHECK((status='POSTED')=(posted_at IS NOT NULL) AND (posted_at IS NULL)=(posted_by IS NULL)),
    UNIQUE(org_id,warehouse_id,import_key), UNIQUE(org_id,document_id), FOREIGN KEY(org_id,warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,document_id) REFERENCES inventory_documents(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE stock_buckets (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    warehouse_id uuid NOT NULL, lot_id uuid NOT NULL, kind text NOT NULL, slot_id uuid, carton_id uuid, exception_id uuid,
    balance_units bigint NOT NULL DEFAULT 0 CHECK(balance_units>=0), reserved_qty bigint NOT NULL DEFAULT 0 CHECK(reserved_qty BETWEEN 0 AND balance_units),
    revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0), CHECK(kind='SLOT' OR reserved_qty=0),
    CHECK(num_nonnulls(slot_id,carton_id,exception_id)=1 AND
     ((kind='SLOT' AND slot_id IS NOT NULL) OR (kind IN ('STAGING','TRANSIT') AND carton_id IS NOT NULL) OR (kind='QUARANTINE' AND exception_id IS NOT NULL))),
    UNIQUE(org_id,id,lot_id), UNIQUE(org_id,id,slot_id,lot_id),
    FOREIGN KEY(org_id,warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,lot_id) REFERENCES lots(org_id,id),
    FOREIGN KEY(org_id,warehouse_id,slot_id) REFERENCES storage_slots(org_id,warehouse_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE storage_groups (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    slot_bucket_id uuid NOT NULL, slot_id uuid NOT NULL, lot_id uuid NOT NULL, package_profile_id uuid NOT NULL,
    present_qty bigint NOT NULL CHECK(present_qty>=0), physical_carton_count integer NOT NULL CHECK(physical_carton_count IN (0,1)),
    x_cm numeric NOT NULL CHECK(x_cm>=0 AND x_cm<'Infinity'), y_cm numeric NOT NULL CHECK(y_cm>=0 AND y_cm<'Infinity'), z_cm numeric NOT NULL CHECK(z_cm>=0 AND z_cm<'Infinity'),
    footprint_w_cm cm NOT NULL, footprint_d_cm cm NOT NULL, occupied_h_cm cm NOT NULL, layer_count integer NOT NULL CHECK(layer_count BETWEEN 1 AND 5),
    support_group_id uuid, placement_state text NOT NULL DEFAULT 'PLACED' CHECK(placement_state IN ('PLACED','REMOVED')),
    status life NOT NULL DEFAULT 'ACTIVE', carton_id uuid, stock_condition text NOT NULL DEFAULT 'GOOD' CHECK(stock_condition IN ('GOOD','BLOCKED')),
    layout_measurement_state measurement NOT NULL, CHECK(support_group_id<>id), UNIQUE(org_id,slot_id,id),
    FOREIGN KEY(org_id,slot_bucket_id,slot_id,lot_id) REFERENCES stock_buckets(org_id,id,slot_id,lot_id),
    FOREIGN KEY(org_id,slot_id,support_group_id) REFERENCES storage_groups(org_id,slot_id,id),
    FOREIGN KEY(org_id,package_profile_id) REFERENCES package_profiles(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE inventory_movements (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    operation_id uuid NOT NULL, document_line_id uuid NOT NULL, carton_id uuid, lot_id uuid NOT NULL, from_bucket_id uuid, to_bucket_id uuid,
    kind text NOT NULL CHECK(kind IN ('OPENING','RECEIVE','DISPATCH','RECEIVE_TRANSFER','PUTAWAY','SHORT','ISSUE','ISOLATE','ADJUST_IN','ADJUST_OUT','RELEASE','DISPOSE','EXPIRE','LATE','REVERSAL')),
    qty positive_units NOT NULL, posted_at timestamptz NOT NULL DEFAULT clock_timestamp(), reversal_of_movement_id uuid UNIQUE,
    CHECK(from_bucket_id IS DISTINCT FROM to_bucket_id), CHECK((kind='REVERSAL')=(reversal_of_movement_id IS NOT NULL)), UNIQUE(org_id,operation_id,id),
    FOREIGN KEY(org_id,operation_id) REFERENCES operations(org_id,id),
    FOREIGN KEY(org_id,document_line_id) REFERENCES document_lines(org_id,id),
    FOREIGN KEY(org_id,lot_id) REFERENCES lots(org_id,id),
    FOREIGN KEY(org_id,from_bucket_id,lot_id) REFERENCES stock_buckets(org_id,id,lot_id),
    FOREIGN KEY(org_id,to_bucket_id,lot_id) REFERENCES stock_buckets(org_id,id,lot_id),
    FOREIGN KEY(org_id,reversal_of_movement_id) REFERENCES inventory_movements(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE group_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    operation_id uuid NOT NULL, storage_group_id uuid NOT NULL, movement_id uuid, movement_leg text CHECK(movement_leg IN ('FROM','TO')),
    qty_delta bigint NOT NULL, before_snapshot jsonb, after_snapshot jsonb NOT NULL, carton_count_delta integer NOT NULL DEFAULT 0,
    CHECK((movement_id IS NULL AND movement_leg IS NULL AND qty_delta=0) OR
    (movement_id IS NOT NULL AND movement_leg IS NOT NULL AND ((movement_leg='FROM' AND qty_delta<0) OR (movement_leg='TO' AND qty_delta>0)))),
    FOREIGN KEY(org_id,operation_id) REFERENCES operations(org_id,id),
    FOREIGN KEY(org_id,storage_group_id) REFERENCES storage_groups(org_id,id),
    FOREIGN KEY(org_id,operation_id,movement_id) REFERENCES inventory_movements(org_id,operation_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE audit_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid REFERENCES organizations, warehouse_id uuid, actor_id uuid REFERENCES users, operation_id uuid, action label NOT NULL,
    object_type label NOT NULL, object_id uuid, result text NOT NULL, before_json jsonb, after_json jsonb, occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK(org_id IS NOT NULL OR num_nonnulls(warehouse_id,operation_id)=0), FOREIGN KEY(org_id,warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,operation_id) REFERENCES operations(org_id,id)
);


CREATE UNIQUE INDEX one_opening ON opening_imports(org_id,warehouse_id) WHERE status='POSTED';
CREATE UNIQUE INDEX slot_balance ON stock_buckets(org_id,slot_id,lot_id) WHERE kind='SLOT';
CREATE UNIQUE INDEX carton_balance ON stock_buckets(org_id,kind,carton_id,lot_id) WHERE kind IN ('TRANSIT','STAGING');
CREATE UNIQUE INDEX isolated_balance ON stock_buckets(org_id,exception_id,lot_id) WHERE kind='QUARANTINE';
CREATE INDEX available_stock ON stock_buckets(org_id,warehouse_id,lot_id,kind);
CREATE INDEX active_placements ON storage_groups(org_id,slot_id) WHERE status='ACTIVE';
CREATE INDEX sent_documents ON inventory_documents(org_id,source_warehouse_id,status);
CREATE INDEX incoming_documents ON inventory_documents(org_id,destination_warehouse_id,status);
CREATE INDEX ledger_history ON inventory_movements(org_id,lot_id,posted_at);
CREATE INDEX movement_by_line ON inventory_movements(document_line_id);
CREATE INDEX allocations ON group_events(movement_id,movement_leg);
CREATE INDEX audit_site_time ON audit_events(org_id,warehouse_id,occurred_at);
CREATE TRIGGER ledger_append_only BEFORE UPDATE OR DELETE ON inventory_movements FOR EACH ROW EXECUTE FUNCTION immutable_record();
CREATE TRIGGER history_append_only BEFORE UPDATE OR DELETE ON group_events FOR EACH ROW EXECUTE FUNCTION immutable_record();
CREATE TRIGGER audit_append_only BEFORE UPDATE OR DELETE ON audit_events FOR EACH ROW EXECUTE FUNCTION immutable_record();

CREATE FUNCTION check_line() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=NEW.document_id FOR UPDATE;
    PERFORM require_ok(d.status='DRAFT','Document no longer editable');
    PERFORM require_ok(EXISTS(SELECT FROM lots l JOIN package_profiles p ON p.sku_id=l.sku_id WHERE l.id=NEW.lot_id AND p.id=NEW.package_profile_id),'Profile and lot have different SKUs');
    PERFORM require_ok(d.doc_type='STOCKTAKE' OR NEW.planned_qty>0,'Quantity must be positive');
    PERFORM require_ok(d.doc_type NOT IN ('ISSUE','TRANSFER','STOCKTAKE') OR NEW.source_slot_id IS NOT NULL,'Source slot required');
    PERFORM require_ok(d.doc_type<>'OPENING' OR NEW.target_slot_id IS NOT NULL,'Opening slot required');
    PERFORM require_ok(NEW.source_slot_id IS NULL OR EXISTS(SELECT FROM storage_slots WHERE id=NEW.source_slot_id AND warehouse_id=d.source_warehouse_id),'Wrong source slot');
    PERFORM require_ok(NEW.target_slot_id IS NULL OR EXISTS(SELECT FROM storage_slots WHERE id=NEW.target_slot_id AND warehouse_id=d.destination_warehouse_id),'Wrong target slot');
    RETURN NEW;
END $$;
CREATE TRIGGER line_context BEFORE INSERT OR UPDATE ON document_lines FOR EACH ROW EXECUTE FUNCTION check_line();

CREATE FUNCTION can_read_document(actor uuid, doc uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=waremap,pg_catalog AS $$
 SELECT EXISTS(SELECT FROM inventory_documents WHERE id=doc AND
 (authorized(actor,org_id,source_warehouse_id,'VIEW') OR authorized(actor,org_id,destination_warehouse_id,'VIEW')));
$$;

-- posting
-- All mutations below run in the caller's transaction under the document/slot lock.
CREATE FUNCTION make_bucket(o uuid,w uuid,l uuid,k text,entity uuid) RETURNS uuid
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE b uuid;
BEGIN
    INSERT INTO stock_buckets(org_id,warehouse_id,lot_id,kind,slot_id,carton_id,exception_id)
    VALUES(o,w,l,k,CASE WHEN k='SLOT' THEN entity END, CASE WHEN k IN ('STAGING','TRANSIT') THEN entity END,
           CASE WHEN k='QUARANTINE' THEN entity END) ON CONFLICT DO NOTHING;
    SELECT id INTO STRICT b FROM stock_buckets WHERE org_id=o AND warehouse_id=w AND lot_id=l AND kind=k
        AND coalesce(slot_id,carton_id,exception_id)=entity;
    RETURN b;
END $$;

CREATE FUNCTION apply_movement() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE src text; dst text; d uuid; origin inventory_movements;
BEGIN
    SELECT document_id INTO STRICT d FROM document_lines WHERE id=NEW.document_line_id;
    PERFORM require_ok(EXISTS(SELECT FROM operations WHERE id=NEW.operation_id AND document_id=d AND completed_at IS NULL),'Movement outside command');
    SELECT kind INTO src FROM stock_buckets WHERE id=NEW.from_bucket_id;
    SELECT kind INTO dst FROM stock_buckets WHERE id=NEW.to_bucket_id;
    IF NEW.kind='REVERSAL' THEN
        SELECT * INTO STRICT origin FROM inventory_movements WHERE id=NEW.reversal_of_movement_id;
        PERFORM require_ok(origin.lot_id=NEW.lot_id AND origin.qty=NEW.qty AND origin.from_bucket_id IS NOT DISTINCT FROM NEW.to_bucket_id
          AND origin.to_bucket_id IS NOT DISTINCT FROM NEW.from_bucket_id AND EXISTS(SELECT FROM inventory_documents
          WHERE id=d AND doc_type='CORRECTION' AND related_document_id=(SELECT document_id FROM document_lines WHERE id=origin.document_line_id)), 'Invalid reversal');
    ELSE
        PERFORM require_ok(CASE NEW.kind
          WHEN 'OPENING' THEN src IS NULL AND dst='SLOT' WHEN 'ADJUST_IN' THEN src IS NULL AND dst='SLOT'
          WHEN 'ADJUST_OUT' THEN src='SLOT' AND dst IS NULL WHEN 'ISSUE' THEN src='SLOT' AND dst IS NULL
          WHEN 'DISPATCH' THEN src='SLOT' AND dst='TRANSIT' WHEN 'SHORT' THEN src='TRANSIT' AND dst IS NULL
          WHEN 'RECEIVE' THEN src IS NULL AND dst IN ('STAGING','QUARANTINE')
          WHEN 'RECEIVE_TRANSFER' THEN src='TRANSIT' AND dst IN ('STAGING','QUARANTINE')
          WHEN 'PUTAWAY' THEN src='STAGING' AND dst='SLOT' WHEN 'ISOLATE' THEN src IS NULL AND dst='QUARANTINE'
          WHEN 'EXPIRE' THEN src='STAGING' AND dst='QUARANTINE' WHEN 'RELEASE' THEN src='QUARANTINE' AND dst='STAGING'
          WHEN 'DISPOSE' THEN src='QUARANTINE' AND dst IS NULL WHEN 'LATE' THEN src IS NULL AND dst='STAGING' END,'Invalid movement direction');
    END IF;
    PERFORM id FROM stock_buckets WHERE id IN (NEW.from_bucket_id,NEW.to_bucket_id) ORDER BY id FOR UPDATE;
    UPDATE stock_buckets SET balance_units=balance_units-NEW.qty, revision=revision+1 WHERE id=NEW.from_bucket_id;
    UPDATE stock_buckets SET balance_units=balance_units+NEW.qty, revision=revision+1 WHERE id=NEW.to_bucket_id;
    RETURN NEW;
END $$;
CREATE TRIGGER move_balance BEFORE INSERT ON inventory_movements FOR EACH ROW EXECUTE FUNCTION apply_movement();

CREATE FUNCTION move_units(op uuid,line uuid,c uuid,lot uuid,src uuid,dst uuid,k text,q bigint) RETURNS uuid
LANGUAGE sql SET search_path=waremap,pg_catalog AS $$
 INSERT INTO inventory_movements(org_id,operation_id,document_line_id,carton_id,lot_id,from_bucket_id,to_bucket_id,kind,qty)
 SELECT org_id,op,line,c,lot,src,dst,k,q FROM operations WHERE id=op RETURNING id;
$$;

CREATE FUNCTION reconcile_leg() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE b stock_buckets; expected bigint; actual numeric;
BEGIN
    FOR b IN SELECT * FROM stock_buckets WHERE id IN (NEW.from_bucket_id,NEW.to_bucket_id) AND kind='SLOT' LOOP
        expected:=CASE WHEN b.id=NEW.to_bucket_id THEN NEW.qty ELSE -NEW.qty END;
        SELECT sum(e.qty_delta) INTO actual FROM group_events e JOIN storage_groups g ON g.id=e.storage_group_id
        WHERE e.movement_id=NEW.id AND g.slot_bucket_id=b.id AND e.movement_leg=CASE WHEN expected>0 THEN 'TO' ELSE 'FROM' END;
        PERFORM require_ok(actual=expected AND b.balance_units=(SELECT coalesce(sum(present_qty),0) FROM storage_groups
           WHERE slot_bucket_id=b.id AND status='ACTIVE'),'Ledger/group allocation mismatch');
    END LOOP;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER reconcile_slot AFTER INSERT ON inventory_movements DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION reconcile_leg();

-- A proposed placement is an axis-aligned grid. Dimensions of verified packs come from the catalog.
-- cols and rows are the number of pieces across and deep. Each closed carton occupies one entire shell.
CREATE FUNCTION placement(slot uuid,lot uuid,profile uuid,q bigint,plan jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE s storage_slots; p package_profiles; g storage_groups; parent storage_groups; outcome text:='FIT';
    x numeric:=(plan->>'x')::numeric; y numeric:=(plan->>'y')::numeric; z numeric:=coalesce((plan->>'z')::numeric,0);
    cols int:=coalesce((plan->>'cols')::int,1); rows_n int:=coalesce((plan->>'rows')::int,1); layers int;
    w numeric; d numeric; h numeric; tmp numeric; supports uuid:=(plan->>'support')::uuid; depth int;
BEGIN
    SELECT * INTO STRICT s FROM storage_slots WHERE id=slot FOR UPDATE;
    SELECT * INTO STRICT p FROM package_profiles WHERE id=profile;
    PERFORM require_ok(EXISTS(SELECT FROM lots WHERE id=lot AND org_id=s.org_id AND sku_id=p.sku_id),'Wrong placement SKU');
    PERFORM require_ok(q>0 AND cols>0 AND rows_n>0 AND x>=0 AND y>=0 AND z>=0 AND greatest(x,y,z)<'Infinity','Invalid placement proposal');
    layers:=CASE WHEN p.mode='CARTON' THEN 1 ELSE ceil(q::numeric/(cols::numeric*rows_n))::int END;
    IF p.measurement_state='VERIFIED' THEN
        w:=p.outer_w_cm; d:=p.outer_d_cm; h:=p.outer_h_cm*layers;
    ELSE
        w:=(plan->>'unit_w')::cm; d:=(plan->>'unit_d')::cm; h:=(plan->>'unit_h')::cm*layers;
    END IF;
    IF coalesce((plan->>'rotate')::boolean,false) THEN tmp:=w; w:=d; d:=tmp; END IF;
    w:=w*cols; d:=d*rows_n;
    PERFORM require_ok(num_nonnulls(w,d,h)=3,'Supply observed package dimensions for an unmeasured profile');
    IF s.measurement_state='UNVERIFIED' OR p.measurement_state='UNVERIFIED' THEN outcome:='NEEDS_ONSITE'; END IF;
    IF s.status<>'ACTIVE' OR layers>p.max_layers OR (p.mode='CARTON' AND (cols<>1 OR rows_n<>1 OR q>p.units_per_carton))
      OR x+w>s.inner_w_cm OR y+d>s.inner_d_cm OR z+h>s.inner_h_cm THEN outcome:='NO_FIT'; END IF;
    FOR g IN SELECT * FROM storage_groups WHERE slot_id=slot AND status='ACTIVE' LOOP
        IF g.layout_measurement_state='UNVERIFIED' AND outcome='FIT' THEN outcome:='NEEDS_ONSITE'; END IF;
        IF (g.lot_id<>lot AND coalesce((plan->>'separated')::boolean,false)=false)
          OR (x<g.x_cm+g.footprint_w_cm AND x+w>g.x_cm AND y<g.y_cm+g.footprint_d_cm AND y+d>g.y_cm
              AND z<g.z_cm+g.occupied_h_cm AND z+h>g.z_cm) THEN outcome:='NO_FIT'; END IF;
    END LOOP;
    IF z>0 THEN
        SELECT * INTO parent FROM storage_groups WHERE id=supports AND slot_id=slot AND status='ACTIVE';
        IF NOT FOUND OR parent.z_cm+parent.occupied_h_cm<>z OR x<parent.x_cm OR x+w>parent.x_cm+parent.footprint_w_cm
          OR y<parent.y_cm OR y+d>parent.y_cm+parent.footprint_d_cm THEN outcome:='NO_FIT';
        ELSE
            WITH RECURSIVE chain AS (SELECT parent.id AS id,parent.support_group_id AS sup,parent.layer_count AS n,parent.package_profile_id AS pf
                UNION ALL SELECT a.id,a.support_group_id,a.layer_count,a.package_profile_id FROM storage_groups a JOIN chain ON a.id=chain.sup)
            SELECT sum(n)+layers-least(min(pp.max_layers),p.max_layers) INTO depth FROM chain JOIN package_profiles pp ON pp.id=chain.pf;
            IF depth>0 THEN outcome:='NO_FIT'; END IF;
        END IF;
    ELSIF supports IS NOT NULL THEN outcome:='NO_FIT'; END IF;
    IF outcome='NEEDS_ONSITE' AND (z>0 OR layers>1) THEN outcome:='NO_FIT'; END IF;
    RETURN jsonb_build_object('result',outcome,'revision',s.layout_revision,'w',w,'d',d,'h',h,'layers',layers);
END $$;

CREATE FUNCTION add_group(m uuid,profile uuid,c uuid,plan jsonb,fit jsonb) RETURNS uuid
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE v inventory_movements; b stock_buckets; g storage_groups;
BEGIN
    SELECT * INTO STRICT v FROM inventory_movements WHERE id=m;
    SELECT * INTO STRICT b FROM stock_buckets WHERE id=v.to_bucket_id AND kind='SLOT';
    PERFORM require_ok(fit->>'result' IN ('FIT','NEEDS_ONSITE') AND (fit->>'revision')::bigint=(SELECT layout_revision FROM storage_slots WHERE id=b.slot_id),'Invalid layout');
    INSERT INTO storage_groups(org_id,slot_bucket_id,slot_id,lot_id,package_profile_id,present_qty,physical_carton_count,x_cm,y_cm,z_cm,
        footprint_w_cm,footprint_d_cm,occupied_h_cm,layer_count,support_group_id,carton_id,layout_measurement_state)
    SELECT b.org_id,b.id,b.slot_id,b.lot_id,p.id,v.qty,(p.mode='CARTON')::int,(plan->>'x')::numeric,(plan->>'y')::numeric,
       coalesce((plan->>'z')::numeric,0),(fit->>'w')::cm,(fit->>'d')::cm,(fit->>'h')::cm,(fit->>'layers')::int,(plan->>'support')::uuid,c,
       CASE WHEN fit->>'result'='FIT' THEN 'VERIFIED' ELSE 'UNVERIFIED' END FROM package_profiles p WHERE p.id=profile RETURNING * INTO STRICT g;
    INSERT INTO group_events(org_id,operation_id,storage_group_id,movement_id,movement_leg,qty_delta,after_snapshot,carton_count_delta)
    VALUES(b.org_id,v.operation_id,g.id,m,'TO',v.qty,to_jsonb(g),g.physical_carton_count);
    UPDATE storage_slots SET layout_revision=layout_revision+1 WHERE id=b.slot_id;
    RETURN g.id;
END $$;

CREATE FUNCTION begin_command(actor uuid,doc uuid,site uuid,task text,action text,k text,payload jsonb) RETURNS operations
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents; op operations; fingerprint text:=encode(sha256(convert_to(payload::text,'UTF8')),'hex');
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=doc FOR UPDATE;
    PERFORM require_ok(site IN (d.source_warehouse_id,d.destination_warehouse_id) AND authorized(actor,d.org_id,site,task),'Site permission denied');
    INSERT INTO operations(org_id,command_key,action_type,request_payload_hash,actor_id,document_id)
    VALUES(d.org_id,k,action,fingerprint,actor,doc) ON CONFLICT(org_id,command_key) DO NOTHING;
    SELECT * INTO STRICT op FROM operations WHERE org_id=d.org_id AND command_key=k;
    PERFORM require_ok((op.document_id,op.actor_id,op.action_type,op.request_payload_hash)=(doc,actor,action,fingerprint),'Command key reused with different input');
    RETURN op;
END $$;

CREATE FUNCTION finish_command(op uuid,site uuid,result jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    UPDATE operations SET result_ref=result,completed_at=clock_timestamp() WHERE id=op AND completed_at IS NULL;
    INSERT INTO audit_events(org_id,warehouse_id,actor_id,operation_id,action,object_type,object_id,result,after_json)
    SELECT org_id,site,actor_id,id,action_type,'DOCUMENT',document_id,'RECORDED',result FROM operations WHERE id=op;
    RETURN result;
END $$;

CREATE FUNCTION post_opening(actor uuid,doc uuid,k text,plans jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE i opening_imports; op operations; l document_lines; b uuid; m uuid; fit jsonb; plan jsonb;
BEGIN
    SELECT * INTO STRICT i FROM opening_imports WHERE document_id=doc;
    op:=begin_command(actor,doc,i.warehouse_id,'APPROVE','OPENING',k,jsonb_build_array(i.import_payload_fingerprint,plans));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM 1 FROM warehouses WHERE id=i.warehouse_id FOR UPDATE;
    PERFORM require_ok(i.status='READY' AND EXISTS(SELECT FROM inventory_documents WHERE id=doc AND doc_type='OPENING'
        AND destination_warehouse_id=i.warehouse_id AND status='DRAFT') AND NOT EXISTS(SELECT FROM opening_imports WHERE warehouse_id=i.warehouse_id
        AND status='POSTED') AND EXISTS(SELECT FROM document_lines WHERE document_id=doc),'Opening not ready or already posted');
    FOR l IN SELECT * FROM document_lines WHERE document_id=doc ORDER BY target_slot_id,line_no LOOP
        plan:=plans->l.line_no::text;
        fit:=placement(l.target_slot_id,l.lot_id,l.package_profile_id,l.planned_qty,plan);
        PERFORM require_ok(fit->>'result'='FIT' OR (fit->>'result'='NEEDS_ONSITE' AND nullif(plan->>'reason','') IS NOT NULL
           AND (plan->>'revision')::bigint=(fit->>'revision')::bigint),'Opening placement rejected');
        b:=make_bucket(i.org_id,i.warehouse_id,l.lot_id,'SLOT',l.target_slot_id);
        m:=move_units(op.id,l.id,NULL,l.lot_id,NULL,b,'OPENING',l.planned_qty);
        PERFORM add_group(m,l.package_profile_id,NULL,plan,fit);
    END LOOP;
    UPDATE opening_imports SET status='POSTED',approved_by=actor,posted_by=actor,posted_at=now() WHERE id=i.id;
    UPDATE inventory_documents SET status='POSTED',effective_at=now() WHERE id=doc;
    RETURN finish_command(op.id,i.warehouse_id,jsonb_build_object('posted',doc));
END $$;
