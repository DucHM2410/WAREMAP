SET LOCAL search_path = waremap, pg_catalog;

-- transfers
CREATE FUNCTION pack_carton(actor uuid,line uuid,k text,q bigint,profile uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE l document_lines;d inventory_documents;op operations;b stock_buckets;c uuid;g record;n bigint;remaining bigint:=q;
BEGIN
    SELECT * INTO STRICT l FROM document_lines WHERE id=line;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    op:=begin_command(actor,d.id,d.source_warehouse_id,'WRITE','PACK',k,jsonb_build_array(line,q,profile));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM require_ok(d.doc_type='TRANSFER' AND d.status IN ('DRAFT','PACKING') AND unexpired(l.lot_id,d.source_warehouse_id),'Cannot pack transfer');
    PERFORM 1 FROM storage_slots WHERE id=l.source_slot_id FOR UPDATE;
    SELECT * INTO STRICT b FROM stock_buckets WHERE slot_id=l.source_slot_id AND lot_id=l.lot_id FOR UPDATE;
    INSERT INTO cartons(org_id,document_line_id,package_profile_id,planned_qty,status)
      VALUES(d.org_id,line,coalesce(profile,l.package_profile_id),q,'PACKED') RETURNING id INTO c;
    FOR g IN SELECT * FROM group_availability WHERE slot_bucket_id=b.id AND available_qty>0 AND stock_condition='GOOD' ORDER BY z_cm DESC,id LOOP
        n:=least(remaining,g.available_qty);
        INSERT INTO stock_holds(org_id,carton_id,storage_group_id,qty,status,created_operation_id) VALUES(d.org_id,c,g.id,n,'ACTIVE',op.id);
        remaining:=remaining-n; EXIT WHEN remaining=0;
    END LOOP;
    PERFORM require_ok(remaining=0,'Insufficient available stock');
    UPDATE stock_buckets SET reserved_qty=reserved_qty+q,revision=revision+1 WHERE id=b.id;
    UPDATE inventory_documents SET status='PACKING' WHERE id=d.id;
    RETURN finish_command(op.id,d.source_warehouse_id,jsonb_build_object('carton',c));
END $$;


CREATE FUNCTION dispatch(actor uuid,doc uuid,k text) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;op operations;c cartons;l document_lines;h record;b uuid;t uuid;m uuid;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=doc FOR UPDATE;
    op:=begin_command(actor,doc,d.source_warehouse_id,'WRITE','DISPATCH',k,'{}');
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM require_ok(d.doc_type='TRANSFER' AND d.status='PACKING' AND EXISTS(SELECT FROM document_lines WHERE document_id=doc),'Transfer not ready');
    FOR l IN SELECT * FROM document_lines WHERE document_id=doc ORDER BY source_slot_id,line_no LOOP
        PERFORM 1 FROM storage_slots WHERE id=l.source_slot_id FOR UPDATE;
        PERFORM require_ok(unexpired(l.lot_id,d.source_warehouse_id) AND l.planned_qty=(SELECT sum(planned_qty) FROM cartons
          WHERE document_line_id=l.id AND status='PACKED'),'Line incomplete or expired');
        SELECT id INTO STRICT b FROM stock_buckets WHERE slot_id=l.source_slot_id AND lot_id=l.lot_id FOR UPDATE;
        FOR c IN SELECT * FROM cartons WHERE document_line_id=l.id AND status='PACKED' ORDER BY id LOOP
            PERFORM require_ok(c.planned_qty=(SELECT sum(qty) FROM stock_holds WHERE carton_id=c.id AND status='ACTIVE'),'Incomplete reservation');
            t:=make_bucket(d.org_id,d.destination_warehouse_id,l.lot_id,'TRANSIT',c.id);
            UPDATE stock_buckets SET reserved_qty=reserved_qty-c.planned_qty WHERE id=b;
            m:=move_units(op.id,l.id,c.id,l.lot_id,b,t,'DISPATCH',c.planned_qty);
            FOR h IN SELECT h0.*,g.z_cm FROM stock_holds h0 JOIN storage_groups g ON g.id=h0.storage_group_id
                WHERE h0.carton_id=c.id AND h0.status='ACTIVE' AND g.stock_condition='GOOD' ORDER BY g.z_cm DESC,g.id LOOP
                UPDATE stock_holds SET status='CONSUMED',released_operation_id=op.id WHERE id=h.id;
                PERFORM take_group(m,h.storage_group_id,h.qty);
            END LOOP;
            UPDATE cartons SET status='SENT',shipped_qty=planned_qty,shipped_at=now() WHERE id=c.id;
        END LOOP;
    END LOOP;
    UPDATE inventory_documents SET status='SENT',effective_at=now() WHERE id=doc;
    RETURN finish_command(op.id,d.source_warehouse_id,jsonb_build_object('sent',doc));
END $$;


CREATE FUNCTION receive_correction(actor uuid,xid uuid,k text,q bigint,note text) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents;l document_lines;c cartons;x stock_exceptions;op operations;newdoc uuid;line uuid;cid uuid;src uuid;dst uuid;used numeric;
BEGIN
    SELECT * INTO STRICT x FROM stock_exceptions WHERE id=xid;
    SELECT * INTO STRICT c FROM cartons WHERE id=x.carton_id;
    SELECT * INTO STRICT l FROM document_lines WHERE id=c.document_line_id;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    op:=begin_command(actor,d.id,x.warehouse_id,'APPROVE','CORRECT',k,jsonb_build_array(xid,q,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    SELECT * INTO STRICT x FROM stock_exceptions WHERE id=xid FOR UPDATE;
    PERFORM require_ok(q>0 AND nullif(btrim(note),'') IS NOT NULL AND ((x.exception_type='SHORT' AND x.decision='APPROVE_SHORT' AND d.status='CLOSED')
        OR (x.exception_type='EXCESS' AND x.status='OPEN')) AND unexpired(l.lot_id,x.warehouse_id),'Correction not authorized');
    SELECT coalesce(sum(approved_qty),0) INTO used FROM document_lines WHERE source_exception_id=xid;
    PERFORM require_ok(used+q<=x.qty,'Correction exceeds remaining allowance');
    IF x.exception_type='EXCESS' THEN
        SELECT id INTO STRICT src FROM stock_buckets WHERE exception_id=xid AND lot_id=l.lot_id AND kind='QUARANTINE' AND balance_units>=q FOR UPDATE;
    END IF;
    INSERT INTO inventory_documents(org_id,doc_no,doc_type,destination_warehouse_id,related_document_id,correction_kind,source_reference)
    VALUES(d.org_id,'COR-'||op.id,'CORRECTION',x.warehouse_id,d.id,CASE WHEN src IS NULL THEN 'LATE' ELSE 'EXCESS' END,note) RETURNING id INTO newdoc;
    INSERT INTO document_lines(org_id,document_id,line_no,lot_id,planned_qty,related_line_id,related_carton_id,package_profile_id,source_exception_id,approved_qty)
    VALUES(d.org_id,newdoc,1,l.lot_id,q,l.id,c.id,c.package_profile_id,xid,q) RETURNING id INTO line;
    INSERT INTO cartons(org_id,document_line_id,package_profile_id,planned_qty,status) VALUES(d.org_id,line,c.package_profile_id,q,'CHECKED') RETURNING id INTO cid;
    -- Keep the idempotency command on the original document; the posting command belongs to the correction.
    DECLARE posting operations; rid uuid;
    BEGIN
        posting:=begin_command(actor,newdoc,x.warehouse_id,'APPROVE','POST_CORRECTION','posting/'||op.id,jsonb_build_array(xid,q));
        INSERT INTO carton_receipts(org_id,carton_id,warehouse_id,counted_qty,checked_by,operation_id)
        VALUES(d.org_id,cid,x.warehouse_id,q,actor,posting.id) RETURNING id INTO rid;
        INSERT INTO receipt_items(org_id,receipt_id,observed_sku_id,observed_lot_id,classification,qty)
        SELECT d.org_id,rid,sku_id,id,'GOOD',q FROM lots WHERE id=l.lot_id;
        dst:=make_bucket(d.org_id,x.warehouse_id,l.lot_id,'STAGING',cid);
        PERFORM move_units(posting.id,line,cid,l.lot_id,src,dst,CASE WHEN src IS NULL THEN 'LATE' ELSE 'RELEASE' END,q);
        PERFORM finish_command(posting.id,x.warehouse_id,jsonb_build_object('carton',cid));
    END;
    IF src IS NOT NULL AND used+q=x.qty THEN
        UPDATE stock_exceptions SET status='RESOLVED',decision='ACCEPT_EXCESS',reason=note,decided_by=actor,decided_at=now(),
            resolved_at=now(),resolution_document_id=newdoc,resolution_operation_id=op.id WHERE id=xid;
    END IF;
    UPDATE inventory_documents SET status='PROCESSING' WHERE id=newdoc;
    RETURN finish_command(op.id,x.warehouse_id,jsonb_build_object('document',newdoc,'carton',cid));
END $$;

-- delivery and integrity
CREATE TABLE notification_events (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    warehouse_id uuid NOT NULL,event_key label NOT NULL,event_type label NOT NULL,lot_id uuid,document_id uuid,exception_id uuid,slot_id uuid,
    payload jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(org_id,event_key), FOREIGN KEY(org_id,warehouse_id) REFERENCES warehouses(org_id,id),
    FOREIGN KEY(org_id,lot_id) REFERENCES lots(org_id,id),
    FOREIGN KEY(org_id,document_id) REFERENCES inventory_documents(org_id,id),
    FOREIGN KEY(org_id,exception_id) REFERENCES stock_exceptions(org_id,id),
    FOREIGN KEY(org_id,warehouse_id,slot_id) REFERENCES storage_slots(org_id,warehouse_id,id),
    UNIQUE (org_id, id)
);
CREATE TABLE notification_deliveries (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    event_id uuid NOT NULL,recipient_id uuid NOT NULL,channel text NOT NULL CHECK(channel IN ('IN_APP','ZALO_OA')),
    status text NOT NULL CHECK(status IN ('PENDING','SENT','FAILED','SEEN')),seen_at timestamptz,attempts integer NOT NULL DEFAULT 0 CHECK(attempts>=0),
    next_retry_at timestamptz,provider_ref text, UNIQUE(org_id,event_id,recipient_id,channel),
    FOREIGN KEY(org_id,event_id) REFERENCES notification_events(org_id,id),
    FOREIGN KEY(org_id,recipient_id) REFERENCES org_memberships(org_id,user_id),
    UNIQUE (org_id, id)
);
CREATE TABLE org_integrations (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organizations(id),
    channel text NOT NULL CHECK(channel='ZALO_OA'),provider_account_ref label NOT NULL,secret_ref label NOT NULL,enabled_at timestamptz,
    status life NOT NULL,UNIQUE(org_id,channel),
    UNIQUE (org_id, id)
);

CREATE INDEX notification_inbox ON notification_deliveries(org_id,recipient_id,status);
CREATE INDEX pending_delivery ON notification_deliveries(next_retry_at) WHERE status IN ('PENDING','FAILED');
CREATE FUNCTION delivery_scope() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM require_ok(EXISTS(SELECT FROM notification_events n WHERE n.id=NEW.event_id AND n.org_id=NEW.org_id
      AND authorized(NEW.recipient_id,n.org_id,n.warehouse_id,'VIEW')),'Recipient lacks site access');
    PERFORM require_ok(NEW.channel='IN_APP' OR EXISTS(SELECT FROM org_integrations WHERE org_id=NEW.org_id AND channel='ZALO_OA' AND status='ACTIVE'),'Channel is inactive');
    RETURN NEW;
END $$;
CREATE TRIGGER check_delivery BEFORE INSERT OR UPDATE ON notification_deliveries FOR EACH ROW EXECUTE FUNCTION delivery_scope();

CREATE FUNCTION isolate_disposition(actor uuid,xid uuid,k text,outcome text,note text) RETURNS jsonb
LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE x stock_exceptions;c cartons;l document_lines;d inventory_documents;op operations;b stock_buckets;
BEGIN
    SELECT * INTO STRICT x FROM stock_exceptions WHERE id=xid;
    SELECT * INTO STRICT c FROM cartons WHERE id=x.carton_id;
    SELECT * INTO STRICT l FROM document_lines WHERE id=c.document_line_id;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id FOR UPDATE;
    op:=begin_command(actor,d.id,x.warehouse_id,'APPROVE','DISPOSITION',k,jsonb_build_array(xid,outcome,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    SELECT * INTO STRICT x FROM stock_exceptions WHERE id=xid FOR UPDATE;
    PERFORM require_ok(x.status='OPEN' AND x.exception_type IN ('WRONG','HELD','EXCESS','EXPIRED','UNKNOWN')
       AND outcome IN ('RETURN','DISPOSE') AND nullif(btrim(note),'') IS NOT NULL,'Invalid disposition');
    FOR b IN SELECT * FROM stock_buckets WHERE exception_id=xid AND balance_units>0 FOR UPDATE LOOP
        PERFORM move_units(op.id,l.id,c.id,b.lot_id,b.id,NULL,'DISPOSE',b.balance_units);
    END LOOP;
    UPDATE stock_exceptions SET status='RESOLVED',decision=outcome,reason=note,decided_by=actor,decided_at=now(),resolved_at=now(),
        physical_qty_remaining=0,resolution_operation_id=op.id WHERE id=xid;
    IF x.exception_type='UNKNOWN' THEN PERFORM finalize_count(c,d); END IF;
    RETURN finish_command(op.id,x.warehouse_id,jsonb_build_object('decision',outcome));
END $$;

CREATE FUNCTION slot_guard() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM require_ok((OLD.org_id,OLD.warehouse_id,OLD.level_id,OLD.stable_code)=(NEW.org_id,NEW.warehouse_id,NEW.level_id,NEW.stable_code),'Slot identity is immutable');
    IF NEW.status='INACTIVE' AND OLD.status='ACTIVE' THEN
        PERFORM require_ok(NOT EXISTS(SELECT FROM storage_groups WHERE slot_id=OLD.id AND status='ACTIVE')
           AND NOT EXISTS(SELECT FROM document_lines l JOIN inventory_documents d ON d.id=l.document_id
           WHERE OLD.id IN (l.source_slot_id,l.target_slot_id) AND d.status NOT IN ('CLOSED','CANCELED','POSTED','REJECTED')),'Slot still in use');
    END IF;
    IF (OLD.inner_w_cm,OLD.inner_d_cm,OLD.inner_h_cm,OLD.measurement_state,OLD.status) IS DISTINCT FROM
       (NEW.inner_w_cm,NEW.inner_d_cm,NEW.inner_h_cm,NEW.measurement_state,NEW.status) THEN
        PERFORM require_ok(NOT EXISTS(SELECT FROM storage_groups g WHERE slot_id=OLD.id AND status='ACTIVE' AND
           (g.x_cm+g.footprint_w_cm>NEW.inner_w_cm OR g.y_cm+g.footprint_d_cm>NEW.inner_d_cm OR g.z_cm+g.occupied_h_cm>NEW.inner_h_cm)), 'Resize would displace goods');
        NEW.layout_revision:=OLD.layout_revision+1;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER check_slot_change BEFORE UPDATE ON storage_slots FOR EACH ROW EXECUTE FUNCTION slot_guard();

CREATE FUNCTION hold_context() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE g storage_groups;
BEGIN
    SELECT * INTO STRICT g FROM storage_groups WHERE id=NEW.storage_group_id;
    PERFORM 1 FROM storage_slots WHERE id=g.slot_id FOR UPDATE;
    PERFORM require_ok(EXISTS(SELECT FROM cartons c JOIN document_lines l ON l.id=c.document_line_id
       WHERE c.id=NEW.carton_id AND (l.source_slot_id,l.lot_id)=(g.slot_id,g.lot_id)),'Reservation outside line');
    IF NEW.status='ACTIVE' THEN
        PERFORM require_ok(NEW.qty+(SELECT coalesce(sum(qty),0) FROM stock_holds WHERE storage_group_id=g.id AND id<>NEW.id AND status='ACTIVE')
           <=g.present_qty AND g.stock_condition='GOOD' AND g.status='ACTIVE','Group unavailable');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_hold BEFORE INSERT OR UPDATE ON stock_holds FOR EACH ROW EXECUTE FUNCTION hold_context();

CREATE FUNCTION check_putaway() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM require_ok(EXISTS(SELECT FROM capacity_checks WHERE id=NEW.capacity_check_id AND validity_state='FINAL'
        AND (input_snapshot->>'qty')::bigint=NEW.qty AND (result='FIT' OR (result='NEEDS_ONSITE' AND confirmed_by IS NOT NULL))), 'Final capacity approval required');
    RETURN NEW;
END $$;
CREATE TRIGGER final_check BEFORE INSERT ON putaways FOR EACH ROW EXECUTE FUNCTION check_putaway();
CREATE TRIGGER immutable_checks BEFORE UPDATE OR DELETE ON capacity_checks FOR EACH ROW EXECUTE FUNCTION immutable_record();

-- Stage references from Iter 1 become constrained as the receipt/transfer tables arrive.
CREATE FUNCTION bucket_context() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    IF TG_OP='UPDATE' THEN
        PERFORM require_ok((NEW.org_id,NEW.warehouse_id,NEW.kind,NEW.lot_id,NEW.slot_id,NEW.carton_id,NEW.exception_id)
        IS NOT DISTINCT FROM (OLD.org_id,OLD.warehouse_id,OLD.kind,OLD.lot_id,OLD.slot_id,OLD.carton_id,OLD.exception_id),'Bucket identity is immutable');
    ELSIF NEW.carton_id IS NOT NULL THEN
        PERFORM require_ok(EXISTS(SELECT FROM cartons c JOIN document_lines l ON l.id=c.document_line_id JOIN inventory_documents d ON d.id=l.document_id
         WHERE c.id=NEW.carton_id AND (l.lot_id,d.destination_warehouse_id)=(NEW.lot_id,NEW.warehouse_id)),'Invalid destination bucket');
    ELSIF NEW.exception_id IS NOT NULL THEN
        PERFORM require_ok(EXISTS(SELECT FROM stock_exceptions WHERE id=NEW.exception_id AND warehouse_id=NEW.warehouse_id),'Wrong quarantine site');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_bucket BEFORE INSERT OR UPDATE ON stock_buckets FOR EACH ROW EXECUTE FUNCTION bucket_context();

-- Only a trusted server may supply actor UUIDs after verifying an authenticated session.
-- The following routines expose site-filtered reads; table/maintenance access belongs to the migration owner.
CREATE FUNCTION read_stock(actor uuid,site uuid) RETURNS SETOF stock_buckets LANGUAGE sql STABLE SET search_path=waremap,pg_catalog AS $$
 SELECT b.* FROM stock_buckets b WHERE b.warehouse_id=site AND authorized(actor,b.org_id,site,'VIEW');
$$;
CREATE FUNCTION read_document(actor uuid,doc uuid) RETURNS SETOF inventory_documents LANGUAGE sql STABLE SET search_path=waremap,pg_catalog AS $$
 SELECT d.* FROM inventory_documents d WHERE d.id=doc AND can_read_document(actor,doc);
$$;
REVOKE ALL ON ALL TABLES IN SCHEMA waremap FROM PUBLIC;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA waremap FROM PUBLIC;

-- write boundaries
CREATE FUNCTION guard_document() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Cancel a document to retain its history'; END IF;
    PERFORM require_ok((NEW.id,NEW.org_id,NEW.doc_no,NEW.doc_type,NEW.source_warehouse_id,NEW.destination_warehouse_id,
        NEW.supplier_id,NEW.related_document_id,NEW.correction_kind) IS NOT DISTINCT FROM
       (OLD.id,OLD.org_id,OLD.doc_no,OLD.doc_type,OLD.source_warehouse_id,OLD.destination_warehouse_id,
        OLD.supplier_id,OLD.related_document_id,OLD.correction_kind),'Immutable document identity');
    PERFORM require_ok(OLD.status NOT IN ('CLOSED','POSTED','CANCELED','REJECTED'),'Final document is immutable');
    IF NEW.status<>OLD.status THEN
        PERFORM require_ok(CASE OLD.status
            WHEN 'DRAFT' THEN NEW.status IN ('POSTED','CANCELED','PACKING','PENDING','PROCESSING')
            WHEN 'PACKING' THEN NEW.status IN ('SENT','CANCELED')
            WHEN 'SENT' THEN NEW.status='PROCESSING'
            WHEN 'PROCESSING' THEN NEW.status='CLOSED'
            WHEN 'PENDING' THEN NEW.status IN ('POSTED','RECOUNT','REJECTED')
            WHEN 'RECOUNT' THEN NEW.status IN ('PENDING','POSTED','REJECTED')
            ELSE false END,'Invalid document transition');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER preserve_document BEFORE UPDATE OR DELETE ON inventory_documents FOR EACH ROW EXECUTE FUNCTION guard_document();

CREATE FUNCTION guard_history() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Historical record cannot be deleted'; END IF;
    IF TG_TABLE_NAME='opening_imports' THEN
        PERFORM require_ok(OLD.status<>'POSTED','Posted opening is immutable');
    ELSIF TG_TABLE_NAME='operations' THEN
        PERFORM require_ok(OLD.completed_at IS NULL,'Completed command is immutable');
    ELSIF TG_TABLE_NAME='stock_exceptions' THEN
        PERFORM require_ok(OLD.status='OPEN','Resolved exception is immutable');
    ELSIF TG_TABLE_NAME='qr_labels' THEN
        PERFORM require_ok(OLD.revoked_at IS NULL AND NEW.revoked_at IS NOT NULL
          AND (to_jsonb(OLD)-'revoked_at')=(to_jsonb(NEW)-'revoked_at'),'QR can only be revoked');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER preserve_opening BEFORE UPDATE OR DELETE ON opening_imports FOR EACH ROW EXECUTE FUNCTION guard_history();
CREATE TRIGGER preserve_command BEFORE UPDATE OR DELETE ON operations FOR EACH ROW EXECUTE FUNCTION guard_history();
CREATE TRIGGER preserve_exception BEFORE UPDATE OR DELETE ON stock_exceptions FOR EACH ROW EXECUTE FUNCTION guard_history();
CREATE TRIGGER preserve_label BEFORE UPDATE OR DELETE ON qr_labels FOR EACH ROW EXECUTE FUNCTION guard_history();

CREATE FUNCTION receipt_context() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM require_ok(EXISTS(SELECT FROM cartons c JOIN document_lines l ON l.id=c.document_line_id
      JOIN inventory_documents d ON d.id=l.document_id JOIN operations op ON op.document_id=d.id
      WHERE c.id=NEW.carton_id AND op.id=NEW.operation_id AND op.actor_id=NEW.checked_by
        AND op.completed_at IS NULL AND d.destination_warehouse_id=NEW.warehouse_id),'Receipt belongs to another site or command');
    RETURN NEW;
END $$;
CREATE TRIGGER validate_receipt BEFORE INSERT ON carton_receipts FOR EACH ROW EXECUTE FUNCTION receipt_context();

CREATE FUNCTION validate_exception() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM require_ok(EXISTS(SELECT FROM cartons c JOIN document_lines l ON l.id=c.document_line_id JOIN inventory_documents d ON d.id=l.document_id
      WHERE c.id=NEW.carton_id AND d.destination_warehouse_id=NEW.warehouse_id),'Exception outside receiving site');
    PERFORM require_ok(NEW.receipt_item_id IS NULL OR EXISTS(SELECT FROM receipt_items i JOIN carton_receipts r ON r.id=i.receipt_id
      WHERE i.id=NEW.receipt_item_id AND r.carton_id=NEW.carton_id),'Exception outside original count');
    PERFORM require_ok(NEW.exception_type<>'UNKNOWN' OR EXISTS(SELECT FROM receipt_items WHERE id=NEW.receipt_item_id
      AND classification='UNKNOWN' AND qty=NEW.qty),'Missing unknown count');
    RETURN NEW;
END $$;
CREATE TRIGGER exception_context BEFORE INSERT OR UPDATE ON stock_exceptions FOR EACH ROW EXECUTE FUNCTION validate_exception();

CREATE FUNCTION opening_context() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM require_ok(EXISTS(SELECT FROM inventory_documents WHERE id=NEW.document_id AND doc_type='OPENING'
       AND destination_warehouse_id=NEW.warehouse_id),'Wrong opening document or warehouse');
    RETURN NEW;
END $$;
CREATE TRIGGER opening_document BEFORE INSERT OR UPDATE ON opening_imports FOR EACH ROW EXECUTE FUNCTION opening_context();

CREATE FUNCTION validate_storage_group() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE p package_profiles; parent storage_groups;
BEGIN
    SELECT * INTO STRICT p FROM package_profiles WHERE id=NEW.package_profile_id;
    PERFORM require_ok(EXISTS(SELECT FROM lots WHERE id=NEW.lot_id AND sku_id=p.sku_id),'Group profile/lot mismatch');
    PERFORM require_ok(NEW.layer_count<=p.max_layers AND ((p.mode='PIECE' AND NEW.physical_carton_count=0) OR
      (p.mode='CARTON' AND ((NEW.physical_carton_count=1 AND (p.units_per_carton IS NULL OR NEW.present_qty<=p.units_per_carton))
      OR (NEW.physical_carton_count=0 AND NEW.present_qty=0)))),'Invalid occupied carton or layer count');
    PERFORM require_ok((NEW.status='ACTIVE' AND NEW.placement_state='PLACED' AND (NEW.present_qty>0 OR NEW.physical_carton_count=1))
      OR (NEW.status='INACTIVE' AND NEW.placement_state='REMOVED' AND NEW.physical_carton_count=0 AND NEW.present_qty=0),'Inconsistent physical placement');
    IF NEW.status='ACTIVE' AND NEW.z_cm>0 THEN
        SELECT * INTO STRICT parent FROM storage_groups WHERE id=NEW.support_group_id AND slot_id=NEW.slot_id AND status='ACTIVE';
        PERFORM require_ok(parent.z_cm+parent.occupied_h_cm=NEW.z_cm AND NEW.x_cm>=parent.x_cm AND NEW.y_cm>=parent.y_cm
           AND NEW.x_cm+NEW.footprint_w_cm<=parent.x_cm+parent.footprint_w_cm AND NEW.y_cm+NEW.footprint_d_cm<=parent.y_cm+parent.footprint_d_cm,'Unsupported group');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_group BEFORE INSERT OR UPDATE ON storage_groups FOR EACH ROW EXECUTE FUNCTION validate_storage_group();

CREATE FUNCTION check_group_leg() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    IF NEW.movement_id IS NOT NULL THEN
        PERFORM require_ok(EXISTS(SELECT FROM inventory_movements m JOIN storage_groups g ON g.id=NEW.storage_group_id
          WHERE m.id=NEW.movement_id AND g.slot_bucket_id=CASE NEW.movement_leg WHEN 'FROM' THEN m.from_bucket_id ELSE m.to_bucket_id END),
          'Group allocation outside movement endpoint');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_allocation BEFORE INSERT ON group_events FOR EACH ROW EXECUTE FUNCTION check_group_leg();

CREATE FUNCTION check_count_context() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    PERFORM require_ok(EXISTS(SELECT FROM document_lines l JOIN inventory_documents d ON d.id=l.document_id
      JOIN stock_buckets b ON (b.warehouse_id,b.slot_id,b.lot_id)=(d.source_warehouse_id,l.source_slot_id,l.lot_id)
      WHERE l.id=NEW.document_line_id AND d.doc_type='STOCKTAKE' AND b.id=NEW.slot_bucket_id AND b.kind='SLOT'),'Wrong stocktake bucket');
    RETURN NEW;
END $$;
CREATE TRIGGER stocktake_context BEFORE INSERT OR UPDATE ON stocktake_details FOR EACH ROW EXECUTE FUNCTION check_count_context();

CREATE FUNCTION guard_catalog() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
BEGIN
    IF TG_TABLE_NAME='warehouses' THEN
        PERFORM require_ok(EXISTS(SELECT FROM pg_timezone_names WHERE name=NEW.time_zone),'Invalid time zone');
    ELSIF TG_TABLE_NAME='skus' THEN
        PERFORM require_ok(OLD.base_uom=NEW.base_uom OR NOT EXISTS(SELECT FROM lots WHERE sku_id=OLD.id),'Base unit already used');
    ELSIF TG_TABLE_NAME='lots' THEN
        PERFORM require_ok((OLD.org_id,OLD.sku_id,OLD.normalized_printed_lot_code,OLD.expiry_date) IS NOT DISTINCT FROM
          (NEW.org_id,NEW.sku_id,upper(btrim(NEW.printed_lot_code)),NEW.expiry_date),'Lot identity/expiry conflict requires investigation');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER validate_time_zone BEFORE INSERT OR UPDATE OF time_zone ON warehouses FOR EACH ROW EXECUTE FUNCTION guard_catalog();
CREATE TRIGGER validate_uom BEFORE UPDATE OF base_uom ON skus FOR EACH ROW EXECUTE FUNCTION guard_catalog();
CREATE TRIGGER fixed_lot BEFORE UPDATE ON lots FOR EACH ROW EXECUTE FUNCTION guard_catalog();

CREATE FUNCTION validate_correction_line() RETURNS trigger LANGUAGE plpgsql SET search_path=waremap,pg_catalog AS $$
DECLARE d inventory_documents; x stock_exceptions; orig document_lines; c cartons;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=NEW.document_id;
    IF d.correction_kind IN ('LATE','EXCESS') THEN
        SELECT * INTO STRICT x FROM stock_exceptions WHERE id=NEW.source_exception_id FOR UPDATE;
        SELECT * INTO STRICT c FROM cartons WHERE id=x.carton_id;
        SELECT * INTO STRICT orig FROM document_lines WHERE id=c.document_line_id;
        PERFORM require_ok((NEW.related_line_id,NEW.related_carton_id,d.related_document_id,d.destination_warehouse_id,NEW.lot_id)=
           (orig.id,c.id,orig.document_id,x.warehouse_id,orig.lot_id) AND NEW.approved_qty=NEW.planned_qty
           AND ((d.correction_kind='LATE' AND x.decision='APPROVE_SHORT') OR (d.correction_kind='EXCESS' AND x.exception_type='EXCESS' AND x.status='OPEN')),'Correction origin mismatch');
        PERFORM require_ok(NEW.approved_qty+(SELECT coalesce(sum(approved_qty),0) FROM document_lines WHERE source_exception_id=x.id AND id<>NEW.id)<=x.qty,'Correction exceeds allowance');
    ELSE
        PERFORM require_ok(NEW.source_exception_id IS NULL AND NEW.approved_qty IS NULL,'Allowance requires a correction document');
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER correction_origin BEFORE INSERT OR UPDATE ON document_lines FOR EACH ROW EXECUTE FUNCTION validate_correction_line();

-- Actor UUIDs come from a verified session in the trusted backend.
DO $permissions$
DECLARE f record;
BEGIN
    FOR f IN SELECT p.oid::regprocedure AS signature,p.proname FROM pg_proc p WHERE p.pronamespace='waremap'::regnamespace LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path TO pg_catalog,waremap,pg_temp',f.signature);
        IF f.proname=ANY(ARRAY['read_stock','read_document','post_opening','post_issue','record_count','approve_count','receive_carton',
           'put_carton','verify_unknown','pack_carton','cancel_packing','dispatch','approve_short','close_document','receive_correction','isolate_disposition']) THEN
            EXECUTE format('ALTER FUNCTION %s SECURITY DEFINER',f.signature);
        END IF;
    END LOOP;
END $permissions$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA waremap FROM PUBLIC;

-- ledger context
CREATE FUNCTION validate_movement_context() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE l document_lines; d inventory_documents; c cartons; src stock_buckets; dst stock_buckets;
BEGIN
    SELECT * INTO STRICT l FROM document_lines WHERE id=NEW.document_line_id AND org_id=NEW.org_id;
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=l.document_id;
    SELECT * INTO src FROM stock_buckets WHERE id=NEW.from_bucket_id;
    SELECT * INTO dst FROM stock_buckets WHERE id=NEW.to_bucket_id;
    IF NEW.carton_id IS NOT NULL THEN
        SELECT * INTO STRICT c FROM cartons WHERE id=NEW.carton_id AND document_line_id=l.id;
    END IF;
    PERFORM require_ok(NEW.kind IN ('ISOLATE','DISPOSE') OR NEW.lot_id=l.lot_id,'Movement lot differs from line');
    PERFORM require_ok(CASE NEW.kind
        WHEN 'OPENING' THEN d.doc_type='OPENING' AND dst.slot_id=l.target_slot_id
        WHEN 'ISSUE' THEN d.doc_type='ISSUE' AND src.slot_id=l.source_slot_id
        WHEN 'ADJUST_IN' THEN d.doc_type='STOCKTAKE' AND dst.slot_id=l.source_slot_id
        WHEN 'ADJUST_OUT' THEN d.doc_type='STOCKTAKE' AND src.slot_id=l.source_slot_id
        WHEN 'DISPATCH' THEN d.doc_type='TRANSFER' AND src.slot_id=l.source_slot_id
            AND dst.carton_id=c.id AND dst.warehouse_id=d.destination_warehouse_id
        WHEN 'RECEIVE_TRANSFER' THEN d.doc_type='TRANSFER' AND src.carton_id=c.id
        WHEN 'SHORT' THEN d.doc_type='TRANSFER' AND src.carton_id=c.id
        WHEN 'RECEIVE' THEN d.doc_type='SUPPLIER_RECEIPT' AND c.id IS NOT NULL
        WHEN 'LATE' THEN d.correction_kind='LATE' AND dst.carton_id=c.id
        WHEN 'RELEASE' THEN d.correction_kind='EXCESS' AND src.exception_id=l.source_exception_id AND dst.carton_id=c.id
        WHEN 'PUTAWAY' THEN src.carton_id=c.id AND dst.warehouse_id=d.destination_warehouse_id
        WHEN 'EXPIRE' THEN src.carton_id=c.id AND dst.exception_id IS NOT NULL
        WHEN 'ISOLATE' THEN c.id IS NOT NULL AND dst.exception_id IS NOT NULL
        WHEN 'DISPOSE' THEN c.id IS NOT NULL AND src.exception_id IS NOT NULL
        WHEN 'REVERSAL' THEN d.correction_kind='REVERSAL'
        ELSE false END,'Movement outside document line/route');
    IF NEW.kind IN ('RECEIVE','RECEIVE_TRANSFER','ISOLATE','EXPIRE','DISPOSE') THEN
        PERFORM require_ok(EXISTS (SELECT FROM stock_exceptions e
          WHERE e.id=coalesce(dst.exception_id,src.exception_id) AND e.carton_id=c.id
            AND e.warehouse_id=d.destination_warehouse_id) OR dst.carton_id=c.id,
          'Movement outside carton or quarantine');
    END IF;
    RETURN NEW;
END $$;
-- This trigger runs before move_balance.
CREATE TRIGGER guard_movement_context BEFORE INSERT ON inventory_movements
FOR EACH ROW EXECUTE FUNCTION validate_movement_context();

CREATE FUNCTION remove_empty_shell(actor uuid,gid uuid,k text,note text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE g storage_groups; prior storage_groups; b stock_buckets; doc uuid; op operations;
BEGIN
    SELECT * INTO STRICT g FROM storage_groups WHERE id=gid;
    SELECT * INTO STRICT b FROM stock_buckets WHERE id=g.slot_bucket_id;
    SELECT o.document_id INTO STRICT doc FROM group_events e JOIN operations o ON o.id=e.operation_id
        WHERE e.storage_group_id=gid AND e.movement_leg='TO' ORDER BY o.created_at,e.id LIMIT 1;
    op:=begin_command(actor,doc,b.warehouse_id,'WRITE','REMOVE_SHELL',k,jsonb_build_array(gid,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM 1 FROM storage_slots WHERE id=g.slot_id FOR UPDATE;
    SELECT * INTO STRICT prior FROM storage_groups WHERE id=gid FOR UPDATE;
    PERFORM require_ok(prior.status='ACTIVE' AND prior.present_qty=0 AND prior.physical_carton_count=1
        AND nullif(btrim(note),'') IS NOT NULL AND NOT EXISTS(SELECT FROM storage_groups WHERE support_group_id=gid AND status='ACTIVE'),
        'Shell still in use or already removed');
    UPDATE storage_groups SET physical_carton_count=0,status='INACTIVE',placement_state='REMOVED'
        WHERE id=gid RETURNING * INTO g;
    INSERT INTO group_events(org_id,operation_id,storage_group_id,qty_delta,before_snapshot,after_snapshot,carton_count_delta)
        VALUES(g.org_id,op.id,g.id,0,to_jsonb(prior),to_jsonb(g),-1);
    UPDATE storage_slots SET layout_revision=layout_revision+1 WHERE id=g.slot_id;
    RETURN finish_command(op.id,b.warehouse_id,jsonb_build_object('group',gid,'reason',note));
END $$;

CREATE FUNCTION reject_count(actor uuid,line uuid,k text,note text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
DECLARE d inventory_documents; op operations;
BEGIN
    SELECT * INTO STRICT d FROM inventory_documents WHERE id=(SELECT document_id FROM document_lines WHERE id=line) FOR UPDATE;
    op:=begin_command(actor,d.id,d.source_warehouse_id,'APPROVE','REJECT_COUNT',k,jsonb_build_array(line,note));
    IF op.completed_at IS NOT NULL THEN RETURN op.result_ref; END IF;
    PERFORM require_ok(d.doc_type='STOCKTAKE' AND d.status IN ('PENDING','RECOUNT') AND nullif(btrim(note),'') IS NOT NULL
        AND NOT EXISTS(SELECT FROM stocktake_details s JOIN document_lines l ON l.id=s.document_line_id
          WHERE l.document_id=d.id AND s.decision='APPROVED'),'Cannot reject a count already posted in part');
    UPDATE stocktake_details SET decision='REJECTED',approved_at=now(),approved_by=actor
       WHERE document_line_id IN (SELECT id FROM document_lines WHERE document_id=d.id);
    UPDATE inventory_documents SET status='REJECTED' WHERE id=d.id;
    RETURN finish_command(op.id,d.source_warehouse_id,jsonb_build_object('rejected',d.id,'reason',note));
END $$;
CREATE FUNCTION read_fefo(actor uuid,site uuid,sku uuid)
RETURNS TABLE (lot_id uuid,slot_id uuid,expiry_date date,available_qty numeric,first_receipt_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,waremap,pg_temp AS $$
    SELECT f.lot_id,f.slot_id,f.expiry_date,f.available_qty,arrival.first_receipt_at
    FROM fefo_stock f
    CROSS JOIN LATERAL (
        SELECT min(m.posted_at) AS first_receipt_at FROM inventory_movements m
        JOIN stock_buckets b ON b.id=m.to_bucket_id
        WHERE m.org_id=f.org_id AND m.lot_id=f.lot_id AND b.warehouse_id=f.warehouse_id
          AND ((m.kind IN ('OPENING','ADJUST_IN') AND b.kind='SLOT') OR
               (m.kind IN ('RECEIVE','RECEIVE_TRANSFER','LATE','RELEASE') AND b.kind='STAGING'))
    ) arrival
    WHERE f.warehouse_id=site AND f.sku_id=sku AND authorized(actor,f.org_id,site,'VIEW')
    ORDER BY f.expiry_date,arrival.first_receipt_at NULLS LAST,f.lot_id,f.slot_id;
$$;
REVOKE EXECUTE ON FUNCTION validate_movement_context(), remove_empty_shell(uuid,uuid,text,text),
    reject_count(uuid,uuid,text,text), read_fefo(uuid,uuid,uuid) FROM PUBLIC;
