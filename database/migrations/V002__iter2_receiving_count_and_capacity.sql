SET LOCAL search_path = waremap, pg_catalog;

-- receipts and capacity
CREATE TABLE cartons (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    document_line_id uuid NOT NULL, package_profile_id uuid NOT NULL, planned_qty positive_units NOT NULL, shipped_qty positive_units,
    status text NOT NULL CHECK(status IN ('DRAFT','PACKED','SENT','ARRIVED_PENDING_VERIFICATION','CHECKED','SHORT','CANCELED')),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(), shipped_at timestamptz, canceled_at timestamptz,
    CHECK ((shipped_qty IS NULL)=(shipped_at IS NULL) AND shipped_qty=planned_qty AND (status='CANCELED')=(canceled_at IS NOT NULL)),
    FOREIGN KEY(org_id,document_line_id) REFERENCES document_lines(org_id,id),
    FOREIGN KEY(org_id,package_profile_id) REFERENCES package_profiles(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE qr_labels (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    token label NOT NULL UNIQUE DEFAULT gen_random_uuid()::text,target_type text NOT NULL, lot_id uuid,slot_id uuid,carton_id uuid,
    issued_at timestamptz NOT NULL DEFAULT now(),revoked_at timestamptz,
    CHECK(num_nonnulls(lot_id,slot_id,carton_id)=1 AND ((target_type='LOT' AND lot_id IS NOT NULL) OR
    (target_type='SLOT' AND slot_id IS NOT NULL) OR (target_type='CARTON' AND carton_id IS NOT NULL))),
    UNIQUE(lot_id), UNIQUE(slot_id), UNIQUE(carton_id), FOREIGN KEY(org_id,lot_id) REFERENCES lots(org_id,id),
    FOREIGN KEY(org_id,slot_id) REFERENCES storage_slots(org_id,id),
    FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE carton_receipts (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    carton_id uuid NOT NULL UNIQUE, warehouse_id uuid NOT NULL, counted_qty bigint NOT NULL CHECK(counted_qty>=0),
    checked_by uuid NOT NULL REFERENCES users,checked_at timestamptz NOT NULL DEFAULT now(),operation_id uuid NOT NULL UNIQUE,
    UNIQUE(org_id,carton_id,id), FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id),
    FOREIGN KEY(org_id,warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,operation_id) REFERENCES operations(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE receipt_items (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    receipt_id uuid NOT NULL, observed_sku_id uuid, observed_lot_id uuid, observed_label text,
    classification text NOT NULL CHECK(classification IN ('GOOD','HELD','EXCESS','WRONG','UNKNOWN')),qty positive_units NOT NULL,
    CHECK((classification='UNKNOWN' AND observed_lot_id IS NULL AND nullif(btrim(observed_label),'') IS NOT NULL)
     OR (classification<>'UNKNOWN' AND num_nonnulls(observed_sku_id,observed_lot_id)=2)),
    FOREIGN KEY(org_id,receipt_id) REFERENCES carton_receipts(org_id,id),
    FOREIGN KEY(org_id,observed_sku_id) REFERENCES skus(org_id,id),
    FOREIGN KEY(org_id,observed_sku_id,observed_lot_id) REFERENCES lots(org_id,sku_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE stock_exceptions (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    carton_id uuid NOT NULL, receipt_item_id uuid, warehouse_id uuid NOT NULL, exception_type text NOT NULL
    CHECK(exception_type IN ('SHORT','HELD','EXCESS','WRONG','UNKNOWN','EXPIRED')),qty positive_units NOT NULL,
    status text NOT NULL DEFAULT 'OPEN' CHECK(status IN ('OPEN','RESOLVED')), decision text, reason text, decided_by uuid REFERENCES users,decided_at timestamptz,
    resolution_document_id uuid, resolution_operation_id uuid,resolved_at timestamptz,
    physical_qty_remaining bigint NOT NULL DEFAULT 0 CHECK(physical_qty_remaining BETWEEN 0 AND qty AND (exception_type='UNKNOWN' OR physical_qty_remaining=0)),
    verified_lot_id uuid,verified_by uuid REFERENCES users,verified_at timestamptz,verification_operation_id uuid,verification_breakdown jsonb,
    CHECK(status<>'RESOLVED' OR (num_nonnulls(decision,reason,decided_by,decided_at,resolution_operation_id,resolved_at)=6 AND physical_qty_remaining=0)),
    FOREIGN KEY(org_id,warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id),
    FOREIGN KEY(org_id,receipt_item_id) REFERENCES receipt_items(org_id,id),
    FOREIGN KEY(org_id,resolution_document_id) REFERENCES inventory_documents(org_id,id),
    FOREIGN KEY(org_id,resolution_operation_id) REFERENCES operations(org_id,id),
    FOREIGN KEY(org_id,verified_lot_id) REFERENCES lots(org_id,id),
    FOREIGN KEY(org_id,verification_operation_id) REFERENCES operations(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE capacity_checks (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    slot_id uuid NOT NULL, carton_id uuid,document_line_id uuid,proposed_operation text NOT NULL CHECK(proposed_operation IN ('PUTAWAY','ADJUST_IN')),
    result text NOT NULL CHECK(result IN ('FIT','NO_FIT','NEEDS_ONSITE')),checked_revision bigint NOT NULL CHECK(checked_revision>=0),
    input_snapshot jsonb NOT NULL, checked_at timestamptz NOT NULL DEFAULT clock_timestamp(), confirmed_by uuid REFERENCES users,confirmed_at timestamptz,
    confirmation_reason text, operation_id uuid NOT NULL,checked_by uuid NOT NULL REFERENCES users,proposal_key label NOT NULL,
    validity_state text NOT NULL CHECK(validity_state IN ('PREVIEW','FINAL')),
    CHECK((proposed_operation='PUTAWAY' AND carton_id IS NOT NULL AND document_line_id IS NULL)
     OR (proposed_operation='ADJUST_IN' AND carton_id IS NULL AND document_line_id IS NOT NULL)),
    CHECK(num_nonnulls(confirmed_by,confirmed_at,confirmation_reason)=0 OR (result='NEEDS_ONSITE' AND num_nonnulls(confirmed_by,confirmed_at,confirmation_reason)=3)),
    UNIQUE(org_id,slot_id,carton_id,operation_id,id), FOREIGN KEY(org_id,slot_id) REFERENCES storage_slots(org_id,id),
    FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id),
    FOREIGN KEY(org_id,document_line_id) REFERENCES document_lines(org_id,id),
    FOREIGN KEY(org_id,operation_id) REFERENCES operations(org_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE putaways (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    carton_id uuid NOT NULL UNIQUE, slot_id uuid NOT NULL, operation_id uuid NOT NULL, capacity_check_id uuid NOT NULL UNIQUE,
    qty positive_units NOT NULL, stored_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    FOREIGN KEY(org_id,slot_id,carton_id,operation_id,capacity_check_id) REFERENCES capacity_checks(org_id,slot_id,carton_id,operation_id,id),
    UNIQUE (org_id, id)
);


CREATE TABLE stocktake_details (
    org_id uuid NOT NULL, document_line_id uuid NOT NULL, slot_bucket_id uuid NOT NULL, counted_qty bigint NOT NULL CHECK(counted_qty>=0),
    book_qty_at_count bigint NOT NULL CHECK(book_qty_at_count>=0), counted_revision bigint NOT NULL CHECK(counted_revision>=0),
    counted_at timestamptz NOT NULL DEFAULT clock_timestamp(), reason label NOT NULL, decision text NOT NULL CHECK(decision IN ('PENDING','APPROVED','RECOUNT','REJECTED')),
    approved_by uuid REFERENCES users, approved_at timestamptz, PRIMARY KEY(org_id,document_line_id),
    FOREIGN KEY(org_id,document_line_id) REFERENCES document_lines(org_id,id),
FOREIGN KEY(org_id,slot_bucket_id) REFERENCES stock_buckets(org_id,id)
);
ALTER TABLE document_lines ADD FOREIGN KEY(org_id,source_exception_id) REFERENCES stock_exceptions(org_id,id);
ALTER TABLE document_lines ADD FOREIGN KEY(org_id,related_carton_id) REFERENCES cartons(org_id,id);
ALTER TABLE stock_buckets ADD FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id);
ALTER TABLE stock_buckets ADD FOREIGN KEY(org_id,exception_id) REFERENCES stock_exceptions(org_id,id);
ALTER TABLE storage_groups ADD FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id);
ALTER TABLE inventory_movements ADD FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id);

CREATE UNIQUE INDEX original_shortage ON stock_exceptions(carton_id) WHERE exception_type='SHORT';
CREATE UNIQUE INDEX unknown_verification ON stock_exceptions(receipt_item_id) WHERE exception_type='UNKNOWN';
CREATE INDEX open_exceptions ON stock_exceptions(org_id,warehouse_id,status,carton_id);
CREATE INDEX carton_line ON cartons(document_line_id,status);
CREATE INDEX receipt_breakdown ON receipt_items(receipt_id);
CREATE INDEX applied_corrections ON document_lines(source_exception_id) WHERE source_exception_id IS NOT NULL;
CREATE INDEX slot_checks ON capacity_checks(slot_id,checked_at);
CREATE TRIGGER receipt_immutable BEFORE UPDATE OR DELETE ON carton_receipts FOR EACH ROW EXECUTE FUNCTION immutable_record();
CREATE TRIGGER count_immutable BEFORE UPDATE OR DELETE ON receipt_items FOR EACH ROW EXECUTE FUNCTION immutable_record();
CREATE TRIGGER putaway_immutable BEFORE UPDATE OR DELETE ON putaways FOR EACH ROW EXECUTE FUNCTION immutable_record();

CREATE FUNCTION receipt_total() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE r carton_receipts;
BEGIN
    SELECT * INTO STRICT r FROM carton_receipts WHERE id=CASE WHEN TG_TABLE_NAME='carton_receipts' THEN NEW.id ELSE (to_jsonb(NEW)->>'receipt_id')::uuid END;
    PERFORM require_ok(r.counted_qty=(SELECT coalesce(sum(qty),0) FROM receipt_items WHERE receipt_id=r.id),'Original count differs from item totals');
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER check_received AFTER INSERT ON carton_receipts DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION receipt_total();
CREATE CONSTRAINT TRIGGER check_items AFTER INSERT ON receipt_items DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION receipt_total();

CREATE FUNCTION carton_guard() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE l document_lines; d inventory_documents;
BEGIN
    SELECT * INTO STRICT l FROM document_lines WHERE id=NEW.document_line_id;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    IF TG_OP='INSERT' THEN
        PERFORM require_ok((d.doc_type='TRANSFER' AND d.status IN ('DRAFT','PACKING') AND NEW.status='PACKED')
          OR (d.doc_type='SUPPLIER_RECEIPT' AND d.status IN ('DRAFT','PROCESSING') AND NEW.status='DRAFT')
          OR (d.doc_type='CORRECTION' AND d.status='DRAFT' AND NEW.status='CHECKED'),'Cannot declare carton');
        PERFORM require_ok(NEW.planned_qty+(SELECT coalesce(sum(planned_qty),0) FROM cartons WHERE document_line_id=l.id AND status<>'CANCELED')<=l.planned_qty,'Cartons exceed planned quantity');
        PERFORM require_ok(EXISTS(SELECT FROM package_profiles p JOIN lots t ON t.sku_id=p.sku_id WHERE t.id=l.lot_id AND p.id=NEW.package_profile_id
            AND (p.mode='PIECE' OR p.units_per_carton IS NULL OR NEW.planned_qty<=p.units_per_carton)),
            'Wrong carton SKU or quantity exceeds the declared pack');
    ELSE
        PERFORM require_ok((NEW.document_line_id,NEW.package_profile_id,NEW.planned_qty)=(OLD.document_line_id,OLD.package_profile_id,OLD.planned_qty)
            AND (OLD.shipped_at IS NULL OR (NEW.shipped_at,NEW.shipped_qty) IS NOT DISTINCT FROM (OLD.shipped_at,OLD.shipped_qty)), 'Immutable carton contents');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_carton BEFORE INSERT OR UPDATE ON cartons FOR EACH ROW EXECUTE FUNCTION carton_guard();
CREATE FUNCTION label_carton() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    INSERT INTO qr_labels(org_id,target_type,carton_id) VALUES(NEW.org_id,'CARTON',NEW.id);
    RETURN NEW;
END $$;
CREATE TRIGGER new_carton_label AFTER INSERT ON cartons FOR EACH ROW EXECUTE FUNCTION label_carton();

CREATE FUNCTION scan(o uuid,token_in text,type_in text) RETURNS uuid LANGUAGE sql STABLE SET search_path=waremap,pg_catalog AS $$
 SELECT coalesce(slot_id,lot_id,carton_id) FROM qr_labels WHERE org_id=o AND token=token_in AND target_type=type_in AND revoked_at IS NULL;
$$;

-- receiving
CREATE FUNCTION unexpired(l uuid,w uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=waremap,pg_catalog AS $$
 SELECT expiry_date >= (now() AT TIME ZONE time_zone)::date FROM lots JOIN warehouses USING(org_id) WHERE lots.id=l AND warehouses.id=w;
$$;

-- Each accepted item consumes only its own carton's transit. Unidentified physical units
-- remain on the original exception until a supervisor identifies them.
CREATE FUNCTION classify(op uuid,c cartons,l document_lines,d inventory_documents,item uuid,cls text,observed uuid,q bigint)
RETURNS void LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE x uuid; dst uuid; src uuid; allowance bigint; dest uuid:=d.destination_warehouse_id;
BEGIN
    PERFORM require_ok(q>0 AND cls IN ('GOOD','HELD','WRONG','EXCESS','UNKNOWN'),'Invalid receipt classification');
    IF cls='UNKNOWN' THEN
        INSERT INTO stock_exceptions(org_id,carton_id,warehouse_id,receipt_item_id,exception_type,qty,physical_qty_remaining)
        VALUES(d.org_id,c.id,dest,item,cls,q,q);
        RETURN;
    END IF;
    PERFORM require_ok(EXISTS(SELECT FROM lots WHERE id=observed AND org_id=d.org_id),'Unknown observed lot');
    IF cls IN ('GOOD','HELD','EXCESS') THEN PERFORM require_ok(observed=l.lot_id,'Unexpected lot'); END IF;
    IF cls='WRONG' THEN PERFORM require_ok(observed<>l.lot_id,'Wrong classification for expected lot'); END IF;
    IF cls='GOOD' THEN PERFORM require_ok(unexpired(observed,dest),'Expired goods require isolation'); END IF;
    IF cls IN ('GOOD','HELD') THEN
        SELECT coalesce(c.shipped_qty,c.planned_qty)-coalesce(sum(qty),0) INTO allowance FROM inventory_movements
        WHERE carton_id=c.id AND kind IN ('RECEIVE','RECEIVE_TRANSFER');
        PERFORM require_ok(q<=allowance,'Correct items exceed declared quantity');
        IF d.doc_type='TRANSFER' THEN src:=make_bucket(d.org_id,dest,l.lot_id,'TRANSIT',c.id); END IF;
    END IF;
    IF cls='GOOD' THEN dst:=make_bucket(d.org_id,dest,l.lot_id,'STAGING',c.id);
    ELSE
        INSERT INTO stock_exceptions(org_id,carton_id,warehouse_id,receipt_item_id,exception_type,qty)
        VALUES(d.org_id,c.id,dest,item,cls,q) RETURNING id INTO x;
        dst:=make_bucket(d.org_id,dest,observed,'QUARANTINE',x);
    END IF;
    PERFORM move_units(op,l.id,c.id,observed,src,dst,CASE WHEN cls IN ('WRONG','EXCESS') THEN 'ISOLATE'
        WHEN src IS NULL THEN 'RECEIVE' ELSE 'RECEIVE_TRANSFER' END,q);
END $$;

CREATE FUNCTION finalize_count(c cartons,d inventory_documents) RETURNS void LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE missing bigint;
BEGIN
    IF EXISTS(SELECT FROM stock_exceptions WHERE carton_id=c.id AND exception_type='UNKNOWN' AND status='OPEN') THEN
        UPDATE cartons SET status='ARRIVED_PENDING_VERIFICATION' WHERE id=c.id;
        RETURN;
    END IF;
    SELECT coalesce(c.shipped_qty,c.planned_qty)-coalesce(sum(qty),0) INTO missing FROM inventory_movements
    WHERE carton_id=c.id AND kind IN ('RECEIVE','RECEIVE_TRANSFER');
    IF missing>0 THEN
        INSERT INTO stock_exceptions(org_id,warehouse_id,carton_id,exception_type,qty)
        VALUES(d.org_id,d.destination_warehouse_id,c.id,'SHORT',missing);
    END IF;
    UPDATE cartons SET status='CHECKED' WHERE id=c.id;
END $$;

CREATE FUNCTION receive_carton(actor uuid,doc uuid,k text,token_in text,items jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents; c cartons; l document_lines; op operations; rid uuid; iid uuid; i jsonb; n bigint; observed uuid;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=doc FOR UPDATE;
    op:=begin_command(actor,doc,d.destination_warehouse_id,'WRITE','RECEIVE',k,jsonb_build_array(token_in,items));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    SELECT * INTO STRICT c FROM cartons WHERE id=scan(d.org_id,token_in,'CARTON');
    SELECT * INTO STRICT l FROM document_lines WHERE id=c.document_line_id AND document_id=doc;
    PERFORM require_ok((d.doc_type='TRANSFER' AND d.status IN ('SENT','PROCESSING') AND c.status='SENT')
        OR (d.doc_type='SUPPLIER_RECEIPT' AND d.status IN ('DRAFT','PROCESSING') AND c.status='DRAFT'),'Unexpected or already received carton');
    PERFORM require_ok(jsonb_typeof(items)='array','Count must be an array; use an empty array for an arrived empty carton');
    SELECT coalesce(sum((value->>'qty')::bigint),0) INTO n FROM jsonb_array_elements(items);
    INSERT INTO carton_receipts(org_id,carton_id,warehouse_id,counted_qty,checked_by,operation_id)
    VALUES(d.org_id,c.id,d.destination_warehouse_id,n,actor,op.id) RETURNING id INTO rid;
    FOR i IN SELECT value FROM jsonb_array_elements(items) LOOP
        observed:=(i->>'lot')::uuid;
        INSERT INTO receipt_items(org_id,receipt_id,observed_sku_id,observed_lot_id,observed_label,classification,qty)
        VALUES(d.org_id,rid,(SELECT sku_id FROM lots WHERE id=observed),observed,i->>'label',i->>'class',(i->>'qty')::bigint) RETURNING id INTO iid;
        PERFORM classify(op.id,c,l,d,iid,i->>'class',observed,(i->>'qty')::bigint);
    END LOOP;
    PERFORM finalize_count(c,d);
    UPDATE inventory_documents SET status='PROCESSING' WHERE id=doc;
    RETURN finish_command(op.id,d.destination_warehouse_id,jsonb_build_object('receipt',rid,'count',n));
END $$;

CREATE FUNCTION verify_unknown(actor uuid,xid uuid,k text,parts jsonb,note text) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE x stock_exceptions; c cartons; l document_lines; d inventory_documents; op operations; i jsonb; n bigint; one_lot uuid;
BEGIN
    SELECT * INTO STRICT x FROM stock_exceptions WHERE id=xid;
    SELECT * INTO STRICT c FROM cartons WHERE id=x.carton_id;
    SELECT * INTO STRICT l FROM document_lines WHERE id=c.document_line_id;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    op:=begin_command(actor,d.id,x.warehouse_id,'APPROVE','VERIFY',k,jsonb_build_array(xid,parts,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    SELECT * INTO STRICT x FROM stock_exceptions WHERE id=xid FOR UPDATE;
    PERFORM require_ok(x.exception_type='UNKNOWN' AND x.status='OPEN' AND nullif(btrim(note),'') IS NOT NULL,'Verification unavailable');
    SELECT sum((value->>'qty')::bigint),CASE WHEN count(DISTINCT value->>'lot')=1 THEN min(value->>'lot')::uuid END
    INTO n,one_lot FROM jsonb_array_elements(parts);
    PERFORM require_ok(n=x.physical_qty_remaining,'Verify the entire original item');
    FOR i IN SELECT value FROM jsonb_array_elements(parts) LOOP
        PERFORM require_ok(i->>'class'<>'UNKNOWN','Observed lot required');
        PERFORM classify(op.id,c,l,d,x.receipt_item_id,i->>'class',(i->>'lot')::uuid,(i->>'qty')::bigint);
    END LOOP;
    UPDATE stock_exceptions SET physical_qty_remaining=0,status='RESOLVED',decision='VERIFIED',reason=note,decided_by=actor,
      decided_at=now(),resolution_operation_id=op.id,resolved_at=now(),verified_lot_id=one_lot,verified_by=actor,verified_at=now(),
      verification_operation_id=op.id,verification_breakdown=parts WHERE id=xid;
    PERFORM finalize_count(c,d);
    RETURN finish_command(op.id,x.warehouse_id,jsonb_build_object('verified',xid));
END $$;

CREATE FUNCTION check_proposal(op operations,slot uuid,c uuid,line uuid,profile uuid,lot uuid,q bigint,plan jsonb,
    preview uuid,note text,finalize boolean) RETURNS capacity_checks
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE fit jsonb; key text; prior capacity_checks; check_row capacity_checks; confirmed boolean:=false;
BEGIN
    fit:=placement(slot,lot,profile,q,plan);
    key:=encode(sha256(convert_to(jsonb_build_array(plan,lot,profile,q)::text,'UTF8')),'hex');
    IF finalize AND fit->>'result'='NEEDS_ONSITE' THEN
        SELECT * INTO prior FROM capacity_checks WHERE id=preview;
        confirmed:=FOUND AND prior.org_id=op.org_id AND prior.slot_id=slot AND prior.carton_id IS NOT DISTINCT FROM c
            AND prior.document_line_id IS NOT DISTINCT FROM line AND prior.checked_revision=(fit->>'revision')::bigint
            AND prior.proposal_key=key AND prior.result='NEEDS_ONSITE' AND prior.validity_state='PREVIEW' AND nullif(btrim(note),'') IS NOT NULL;
    END IF;
    INSERT INTO capacity_checks(org_id,slot_id,carton_id,document_line_id,proposed_operation,result,checked_revision,input_snapshot,
       confirmed_by,confirmed_at,confirmation_reason,operation_id,checked_by,proposal_key,validity_state)
    VALUES(op.org_id,slot,c,line,CASE WHEN c IS NULL THEN 'ADJUST_IN' ELSE 'PUTAWAY' END,fit->>'result',(fit->>'revision')::bigint,
       jsonb_build_object('plan',plan,'fit',fit,'qty',q,'profile',profile,'lot',lot),CASE WHEN confirmed THEN op.actor_id END,
       CASE WHEN confirmed THEN now() END,CASE WHEN confirmed THEN note END,op.id,op.actor_id,key,CASE WHEN finalize THEN 'FINAL' ELSE 'PREVIEW' END)
    RETURNING * INTO check_row;
    RETURN check_row;
END $$;

CREATE FUNCTION put_carton(actor uuid,doc uuid,k text,slot_token text,carton_token text,plan jsonb,
    finalize boolean DEFAULT true,preview uuid DEFAULT NULL,note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;c cartons;l document_lines;s storage_slots;op operations;b stock_buckets;
    ck capacity_checks;target uuid;m uuid;x uuid;result jsonb;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=doc FOR UPDATE;
    op:=begin_command(actor,doc,d.destination_warehouse_id,'WRITE','PUTAWAY',k,jsonb_build_array(slot_token,carton_token,plan,finalize,preview,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    SELECT * INTO STRICT c FROM cartons WHERE id=scan(d.org_id,carton_token,'CARTON') AND status='CHECKED';
    SELECT * INTO STRICT l FROM document_lines WHERE id=c.document_line_id AND document_id=doc;
    SELECT * INTO STRICT s FROM storage_slots WHERE id=scan(d.org_id,slot_token,'SLOT') AND warehouse_id=d.destination_warehouse_id FOR UPDATE;
    SELECT * INTO STRICT b FROM stock_buckets WHERE kind='STAGING' AND carton_id=c.id AND lot_id=l.lot_id AND balance_units>0 FOR UPDATE;
    PERFORM require_ok(d.status='PROCESSING','Document not ready for putaway');
    IF NOT unexpired(l.lot_id,s.warehouse_id) THEN
       IF NOT finalize THEN RETURN finish_command(op.id,s.warehouse_id,'{"result":"EXPIRED"}'); END IF;
       INSERT INTO stock_exceptions(org_id,carton_id,warehouse_id,exception_type,qty) VALUES(d.org_id,c.id,s.warehouse_id,'EXPIRED',b.balance_units) RETURNING id INTO x;
       target:=make_bucket(d.org_id,s.warehouse_id,l.lot_id,'QUARANTINE',x);
       PERFORM move_units(op.id,l.id,c.id,l.lot_id,b.id,target,'EXPIRE',b.balance_units);
       RETURN finish_command(op.id,s.warehouse_id,jsonb_build_object('result','EXPIRED','exception',x));
    END IF;
    ck:=check_proposal(op,s.id,c.id,NULL,c.package_profile_id,l.lot_id,b.balance_units,plan,preview,note,finalize);
    result:=jsonb_build_object('result',ck.result,'check',ck.id,'posted',false);
    IF finalize AND (ck.result='FIT' OR ck.confirmed_by IS NOT NULL) THEN
        target:=make_bucket(d.org_id,s.warehouse_id,l.lot_id,'SLOT',s.id);
        m:=move_units(op.id,l.id,c.id,l.lot_id,b.id,target,'PUTAWAY',b.balance_units);
        PERFORM add_group(m,c.package_profile_id,c.id,plan,ck.input_snapshot->'fit');
        INSERT INTO putaways(org_id,carton_id,slot_id,operation_id,capacity_check_id,qty) VALUES(d.org_id,c.id,s.id,op.id,ck.id,b.balance_units);
        result:=result||'{"posted":true}'::jsonb;
    END IF;
    RETURN finish_command(op.id,s.warehouse_id,result);
END $$;

-- issue and count
CREATE TABLE stock_holds (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    carton_id uuid NOT NULL, storage_group_id uuid NOT NULL, qty positive_units NOT NULL,
    status text NOT NULL CHECK(status IN ('ACTIVE','RELEASED','CONSUMED')),created_operation_id uuid NOT NULL,released_operation_id uuid,
    CHECK((status='ACTIVE')=(released_operation_id IS NULL)), FOREIGN KEY(org_id,carton_id) REFERENCES cartons(org_id,id),
    FOREIGN KEY(org_id,storage_group_id) REFERENCES storage_groups(org_id,id),
    FOREIGN KEY(org_id,created_operation_id) REFERENCES operations(org_id,id),
    FOREIGN KEY(org_id,released_operation_id) REFERENCES operations(org_id,id),
    UNIQUE (org_id, id)
);

CREATE UNIQUE INDEX active_carton_hold ON stock_holds(carton_id,storage_group_id) WHERE status='ACTIVE';
CREATE INDEX group_reservations ON stock_holds(storage_group_id) WHERE status='ACTIVE';

CREATE FUNCTION take_group(m uuid,gid uuid,q bigint,remove_shell boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE old_group storage_groups; g storage_groups; v inventory_movements; left_qty bigint; remove_group boolean;
BEGIN
    SELECT * INTO STRICT v FROM inventory_movements WHERE id=m;
    SELECT * INTO STRICT old_group FROM storage_groups WHERE id=gid AND slot_bucket_id=v.from_bucket_id AND status='ACTIVE' FOR UPDATE;
    left_qty:=old_group.present_qty-q;
    PERFORM require_ok(q>0 AND left_qty>=(SELECT coalesce(sum(qty),0) FROM stock_holds WHERE storage_group_id=gid AND status='ACTIVE'),'Insufficient unreserved stock');
    remove_group:=left_qty=0 AND (old_group.physical_carton_count=0 OR remove_shell);
    PERFORM require_ok(NOT remove_group OR NOT EXISTS(SELECT FROM storage_groups WHERE support_group_id=gid AND status='ACTIVE'),'Remove supported goods first');
    UPDATE storage_groups SET present_qty=left_qty, status=CASE WHEN remove_group THEN 'INACTIVE' ELSE 'ACTIVE' END,
      placement_state=CASE WHEN remove_group THEN 'REMOVED' ELSE 'PLACED' END,
      physical_carton_count=CASE WHEN remove_group THEN 0 ELSE physical_carton_count END WHERE id=gid RETURNING * INTO g;
    INSERT INTO group_events(org_id,operation_id,storage_group_id,movement_id,movement_leg,qty_delta,before_snapshot,after_snapshot,carton_count_delta)
    VALUES(v.org_id,v.operation_id,gid,m,'FROM',-q,to_jsonb(old_group),to_jsonb(g),g.physical_carton_count-old_group.physical_carton_count);
    UPDATE storage_slots SET layout_revision=layout_revision+1 WHERE id=g.slot_id;
END $$;

CREATE VIEW group_availability AS
 SELECT g.*,g.present_qty-coalesce((SELECT sum(h.qty) FROM stock_holds h WHERE h.storage_group_id=g.id AND h.status='ACTIVE'),0)::bigint AS available_qty
 FROM storage_groups g WHERE g.status='ACTIVE';
CREATE VIEW fefo_stock AS
 SELECT b.org_id,b.warehouse_id,l.sku_id,b.lot_id,b.slot_id,l.expiry_date,sum(g.available_qty) AS available_qty
 FROM group_availability g JOIN stock_buckets b ON b.id=g.slot_bucket_id JOIN lots l ON l.id=b.lot_id
 WHERE g.stock_condition='GOOD' AND unexpired(b.lot_id,b.warehouse_id) AND g.available_qty>0
 GROUP BY b.org_id,b.warehouse_id,l.sku_id,b.lot_id,b.slot_id,l.expiry_date;

CREATE FUNCTION allocate_out(op uuid,l document_lines,q bigint,k text) RETURNS void
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE b stock_buckets; g record; m uuid; remaining bigint:=q; n bigint;
BEGIN
    PERFORM 1 FROM storage_slots WHERE id=l.source_slot_id FOR UPDATE;
    SELECT * INTO STRICT b FROM stock_buckets WHERE slot_id=l.source_slot_id AND lot_id=l.lot_id FOR UPDATE;
    m:=move_units(op,l.id,NULL,l.lot_id,b.id,NULL,k,q);
    FOR g IN SELECT * FROM group_availability WHERE slot_bucket_id=b.id AND available_qty>0
              AND (k='ADJUST_OUT' OR stock_condition='GOOD') ORDER BY z_cm DESC,id LOOP
        n:=least(remaining,g.available_qty);
        PERFORM take_group(m,g.id,n);
        remaining:=remaining-n; EXIT WHEN remaining=0;
    END LOOP;
    PERFORM require_ok(remaining=0,'Insufficient eligible stock');
END $$;

CREATE FUNCTION post_issue(actor uuid,doc uuid,k text,scans jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;op operations;l document_lines; qr jsonb;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=doc FOR UPDATE;
    op:=begin_command(actor,doc,d.source_warehouse_id,'WRITE','ISSUE',k,scans);
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM require_ok(d.doc_type='ISSUE' AND d.status='DRAFT' AND EXISTS(SELECT FROM document_lines WHERE document_id=doc),'Invalid issue state');
    FOR l IN SELECT * FROM document_lines WHERE document_id=doc ORDER BY source_slot_id,line_no LOOP
        qr:=scans->l.line_no::text;
        PERFORM require_ok(scan(d.org_id,qr->>'slot','SLOT')=l.source_slot_id AND scan(d.org_id,qr->>'lot','LOT')=l.lot_id
          AND unexpired(l.lot_id,d.source_warehouse_id),'Wrong scan or expired lot');
        PERFORM allocate_out(op.id,l,l.planned_qty,'ISSUE');
    END LOOP;
    UPDATE inventory_documents SET status='POSTED',effective_at=now() WHERE id=doc;
    RETURN finish_command(op.id,d.source_warehouse_id,jsonb_build_object('posted',doc));
END $$;

CREATE FUNCTION record_count(actor uuid,line uuid,k text,n bigint,note text) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE l document_lines;d inventory_documents;op operations;b stock_buckets;
BEGIN
    SELECT * INTO STRICT l FROM document_lines WHERE id=line;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    op:=begin_command(actor,d.id,d.source_warehouse_id,'WRITE','COUNT',k,jsonb_build_array(line,n,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM require_ok(d.doc_type='STOCKTAKE' AND d.status IN ('DRAFT','RECOUNT','PENDING') AND NOT EXISTS(
        SELECT FROM stocktake_details WHERE document_line_id=line AND decision='APPROVED'),'Cannot count posted line');
    PERFORM 1 FROM storage_slots WHERE id=l.source_slot_id FOR UPDATE;
    b.id:=make_bucket(d.org_id,d.source_warehouse_id,l.lot_id,'SLOT',l.source_slot_id);
    SELECT * INTO STRICT b FROM stock_buckets WHERE id=b.id FOR UPDATE;
    INSERT INTO stocktake_details(org_id,document_line_id,slot_bucket_id,counted_qty,book_qty_at_count,counted_revision,reason,decision)
    VALUES(d.org_id,line,b.id,n,b.balance_units,b.revision,note,'PENDING') ON CONFLICT(org_id,document_line_id) DO UPDATE SET
      counted_qty=n,book_qty_at_count=b.balance_units,counted_revision=b.revision,counted_at=now(),reason=note,decision='PENDING';
    UPDATE inventory_documents SET status='PENDING' WHERE id=d.id;
    RETURN finish_command(op.id,d.source_warehouse_id,jsonb_build_object('count',n));
END $$;

CREATE FUNCTION approve_count(actor uuid,line uuid,k text,plan jsonb DEFAULT '{}',finalize boolean DEFAULT true,
    preview uuid DEFAULT NULL,note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE l document_lines;d inventory_documents;op operations;b stock_buckets;s stocktake_details;diff bigint;ck capacity_checks;m uuid;
BEGIN
    SELECT * INTO STRICT l FROM document_lines WHERE id=line;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    op:=begin_command(actor,d.id,d.source_warehouse_id,'APPROVE','APPROVE_COUNT',k,jsonb_build_array(line,plan,finalize,preview,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    SELECT * INTO STRICT s FROM stocktake_details WHERE document_line_id=line AND decision='PENDING';
    PERFORM 1 FROM storage_slots WHERE id=l.source_slot_id FOR UPDATE;
    SELECT * INTO STRICT b FROM stock_buckets WHERE id=s.slot_bucket_id AND slot_id=l.source_slot_id AND lot_id=l.lot_id FOR UPDATE;
    IF b.revision<>s.counted_revision THEN
        UPDATE stocktake_details SET decision='RECOUNT' WHERE document_line_id=line;
        UPDATE inventory_documents SET status='RECOUNT' WHERE id=d.id;
        RETURN finish_command(op.id,d.source_warehouse_id,'{"result":"RECOUNT"}');
    END IF;
    PERFORM require_ok(s.counted_qty>=b.reserved_qty,'Count below reserved quantity');
    diff:=s.counted_qty-b.balance_units;
    IF diff>0 THEN
        ck:=check_proposal(op,l.source_slot_id,NULL,line,l.package_profile_id,l.lot_id,diff,plan,preview,note,finalize);
        IF NOT finalize OR (ck.result<>'FIT' AND ck.confirmed_by IS NULL) THEN
            RETURN finish_command(op.id,d.source_warehouse_id,jsonb_build_object('result',ck.result,'check',ck.id));
        END IF;
        m:=move_units(op.id,line,NULL,l.lot_id,NULL,b.id,'ADJUST_IN',diff);
        PERFORM add_group(m,l.package_profile_id,NULL,plan,ck.input_snapshot->'fit');
    ELSIF diff<0 THEN PERFORM allocate_out(op.id,l,-diff,'ADJUST_OUT'); END IF;
    UPDATE stocktake_details SET decision='APPROVED',approved_at=now(),approved_by=actor WHERE document_line_id=line;
    IF NOT EXISTS(SELECT FROM document_lines dl WHERE dl.document_id=d.id AND NOT EXISTS(
        SELECT FROM stocktake_details sd WHERE sd.document_line_id=dl.id AND sd.decision='APPROVED')) THEN
        UPDATE inventory_documents SET status='POSTED',effective_at=now() WHERE id=d.id;
    END IF;
    RETURN finish_command(op.id,d.source_warehouse_id,jsonb_build_object('delta',diff));
END $$;
CREATE FUNCTION approve_short(actor uuid,cid uuid,k text,note text) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;l document_lines;c cartons;op operations;x stock_exceptions;b uuid;
BEGIN
    SELECT * INTO STRICT c FROM cartons WHERE id=cid;
    SELECT * INTO STRICT l FROM document_lines WHERE id=c.document_line_id;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    op:=begin_command(actor,d.id,d.destination_warehouse_id,'APPROVE','SHORT',k,jsonb_build_array(cid,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    SELECT * INTO STRICT c FROM cartons WHERE id=cid FOR UPDATE;
    PERFORM require_ok(d.status IN ('SENT','PROCESSING') AND c.status IN ('CHECKED','SENT') AND nullif(btrim(note),'') IS NOT NULL,'Shortage not eligible');
    IF c.status='SENT' THEN
        INSERT INTO stock_exceptions(org_id,warehouse_id,carton_id,exception_type,qty)
        VALUES(d.org_id,d.destination_warehouse_id,cid,'SHORT',c.shipped_qty);
        UPDATE cartons SET status='SHORT' WHERE id=cid;
    END IF;
    SELECT * INTO STRICT x FROM stock_exceptions WHERE carton_id=cid AND exception_type='SHORT' AND status='OPEN' FOR UPDATE;
    IF d.doc_type='TRANSFER' THEN
        SELECT id INTO STRICT b FROM stock_buckets WHERE carton_id=cid AND kind='TRANSIT' AND balance_units=x.qty;
        PERFORM move_units(op.id,l.id,cid,l.lot_id,b,NULL,'SHORT',x.qty);
    END IF;
    UPDATE stock_exceptions SET status='RESOLVED',decision='APPROVE_SHORT',reason=note,decided_by=actor,decided_at=now(),
       resolution_operation_id=op.id,resolved_at=now() WHERE id=x.id;
    UPDATE inventory_documents SET status='PROCESSING' WHERE id=d.id;
    RETURN finish_command(op.id,d.destination_warehouse_id,jsonb_build_object('exception',x.id,'short',x.qty));
END $$;

CREATE FUNCTION close_document(actor uuid,doc uuid,k text) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;op operations;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=doc FOR UPDATE;
    op:=begin_command(actor,doc,d.destination_warehouse_id,'APPROVE','CLOSE',k,'{}');
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM require_ok(d.status='PROCESSING' AND EXISTS(SELECT FROM document_lines WHERE document_id=doc)
        AND NOT EXISTS(SELECT FROM document_lines l WHERE l.document_id=doc AND
          l.planned_qty<>(SELECT coalesce(sum(planned_qty),0) FROM cartons WHERE document_line_id=l.id AND status<>'CANCELED'))
        AND NOT EXISTS(SELECT FROM cartons c JOIN document_lines l ON l.id=c.document_line_id WHERE l.document_id=doc AND
          (c.status NOT IN ('CHECKED','SHORT','CANCELED') OR EXISTS(SELECT FROM stock_exceptions WHERE carton_id=c.id AND status='OPEN')
           OR EXISTS(SELECT FROM stock_buckets WHERE carton_id=c.id AND balance_units>0))), 'Unresolved cartons, balances or exceptions');
    UPDATE inventory_documents SET status='CLOSED',closed_at=now(),closed_by=actor WHERE id=doc;
    RETURN finish_command(op.id,d.destination_warehouse_id,jsonb_build_object('closed',doc));
END $$;
CREATE FUNCTION cancel_packing(actor uuid,doc uuid,k text,carton uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;op operations;c cartons;h record;site uuid;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=doc FOR UPDATE;
    site:=coalesce(d.source_warehouse_id,d.destination_warehouse_id);
    op:=begin_command(actor,doc,site,'WRITE','CANCEL',k,jsonb_build_array(carton));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM require_ok(d.doc_type IN ('TRANSFER','SUPPLIER_RECEIPT','ISSUE') AND d.status IN ('DRAFT','PACKING'),'Cannot cancel after posting');
    PERFORM 1 FROM storage_slots WHERE id IN (SELECT source_slot_id FROM document_lines WHERE document_id=doc) ORDER BY id FOR UPDATE;
    IF carton IS NOT NULL THEN PERFORM require_ok(d.doc_type='TRANSFER' AND EXISTS(SELECT FROM cartons c0 JOIN document_lines l ON l.id=c0.document_line_id
        WHERE l.document_id=doc AND c0.id=carton AND c0.status='PACKED'),'Carton not packed on this document'); END IF;
    FOR c IN SELECT c0.* FROM cartons c0 JOIN document_lines l ON l.id=c0.document_line_id WHERE l.document_id=doc
             AND c0.status<>'CANCELED' AND (carton IS NULL OR c0.id=carton) ORDER BY c0.id LOOP
        FOR h IN SELECT h0.*,g.slot_bucket_id FROM stock_holds h0 JOIN storage_groups g ON g.id=h0.storage_group_id
          WHERE h0.carton_id=c.id AND h0.status='ACTIVE' LOOP
            UPDATE stock_holds SET status='RELEASED',released_operation_id=op.id WHERE id=h.id;
            UPDATE stock_buckets SET reserved_qty=reserved_qty-h.qty,revision=revision+1 WHERE id=h.slot_bucket_id;
        END LOOP;
        UPDATE cartons SET status='CANCELED',canceled_at=now() WHERE id=c.id;
        UPDATE qr_labels SET revoked_at=now() WHERE carton_id=c.id;
    END LOOP;
    IF carton IS NULL THEN UPDATE inventory_documents SET status='CANCELED' WHERE id=doc; END IF;
    RETURN finish_command(op.id,site,jsonb_build_object('canceled',coalesce(carton,doc)));
END $$;
