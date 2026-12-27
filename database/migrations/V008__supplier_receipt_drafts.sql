SET LOCAL search_path = waremap, pg_catalog;

-- Master data is organization-wide. Only callers who can prepare a receipt
-- at the selected warehouse can use these lookups.
CREATE FUNCTION require_receiving_access(actor uuid, org uuid, site uuid) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, waremap, pg_temp AS $$
BEGIN
    IF NOT authorized(actor,org,site,'WRITE') THEN
        RAISE EXCEPTION USING ERRCODE='P2001', MESSAGE='Warehouse write access required';
    END IF;
END $$;

CREATE FUNCTION receipt_suppliers(actor uuid, org uuid, site uuid, term text)
RETURNS TABLE(id uuid, code text, name text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    RETURN QUERY SELECT s.id,s.code::text,s.name::text FROM suppliers s
        WHERE s.org_id=org AND s.status='ACTIVE'
          AND (strpos(lower(s.code),lower(term))>0 OR strpos(lower(s.name),lower(term))>0);
END $$;

CREATE FUNCTION create_supplier(actor uuid, org uuid, site uuid, supplier_code text, supplier_name text)
RETURNS TABLE(id uuid, code text, name text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
DECLARE supplier suppliers;
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    IF coalesce(length(btrim(supplier_code)),0) NOT BETWEEN 1 AND 60
       OR coalesce(length(btrim(supplier_name)),0) NOT BETWEEN 1 AND 200 THEN
        RAISE EXCEPTION USING ERRCODE='P2002', MESSAGE='Invalid supplier';
    END IF;
    INSERT INTO suppliers(org_id,code,name)
        VALUES(org,btrim(supplier_code),btrim(supplier_name))
        ON CONFLICT DO NOTHING RETURNING * INTO supplier;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE='P2003', MESSAGE='Supplier code in use';
    END IF;
    INSERT INTO audit_events(org_id,warehouse_id,actor_id,action,object_type,object_id,result)
        VALUES(org,site,actor,'CREATE_SUPPLIER','SUPPLIER',supplier.id,'RECORDED');
    RETURN QUERY SELECT supplier.id,supplier.code::text,supplier.name::text;
END $$;

CREATE FUNCTION receipt_skus(actor uuid, org uuid, site uuid, term text)
RETURNS TABLE(id uuid, code text, name text, base_uom text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    RETURN QUERY SELECT s.id,s.code::text,s.name::text,s.base_uom::text FROM skus s
        WHERE s.org_id=org AND s.status='ACTIVE'
          AND (strpos(lower(s.code),lower(term))>0 OR strpos(lower(s.name),lower(term))>0);
END $$;

CREATE FUNCTION receipt_sku_options(actor uuid, org uuid, site uuid, sku uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    IF NOT EXISTS (SELECT FROM skus WHERE org_id=org AND id=sku AND status='ACTIVE') THEN
        RAISE EXCEPTION USING ERRCODE='P2004', MESSAGE='Unknown SKU';
    END IF;
    RETURN jsonb_build_object('skuId',sku,
        'lots',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'printedLotCode',printed_lot_code,
            'expiryDate',expiry_date) ORDER BY expiry_date,id)
            FROM lots WHERE org_id=org AND sku_id=sku),'[]'),
        'packageProfiles',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'versionCode',version_code,
            'mode',mode,'unitsPerCarton',units_per_carton) ORDER BY version_code,id)
            FROM package_profiles WHERE org_id=org AND sku_id=sku),'[]'));
END $$;

CREATE SEQUENCE receipt_number;

CREATE FUNCTION create_supplier_receipt(actor uuid, org uuid, site uuid, request_key uuid,
    supplier uuid, planned date, source_ref text, items jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
DECLARE
    command text := 'SUPPLIER_RECEIPT:' || request_key;
    payload jsonb := jsonb_build_array(site,supplier,planned,btrim(source_ref),items);
    op operations;
    doc inventory_documents;
    item record;
    line_id uuid;
    line_total bigint;
    pack_limit bigint;
    lot_expiry date;
    box_id uuid;
    box_qty bigint;
    qr text;
    boxes jsonb;
    lines jsonb := '[]';
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    IF request_key IS NULL OR planned IS NULL OR coalesce(length(btrim(source_ref)),0) NOT BETWEEN 1 AND 150
       OR jsonb_typeof(items) IS DISTINCT FROM 'array' OR jsonb_array_length(items) NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION USING ERRCODE='P2005', MESSAGE='Invalid receipt';
    END IF;

    -- A draft has no document row to lock yet. Serialize only this creation key.
    PERFORM pg_advisory_xact_lock(hashtextextended(org::text || command,0));
    SELECT * INTO op FROM operations WHERE org_id=org AND command_key=command;
    IF FOUND THEN
        IF op.actor_id<>actor OR op.action_type<>'CREATE_RECEIPT'
           OR op.request_payload_hash<>encode(sha256(convert_to(payload::text,'UTF8')),'hex') THEN
            RAISE EXCEPTION USING ERRCODE='P2006', MESSAGE='Creation key already used';
        END IF;
        RETURN op.result_ref;
    END IF;
    PERFORM 1 FROM suppliers WHERE org_id=org AND id=supplier AND status='ACTIVE' FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE='P2002', MESSAGE='Supplier unavailable';
    END IF;
    INSERT INTO inventory_documents(org_id,doc_no,doc_type,destination_warehouse_id,supplier_id,planned_date,source_reference)
    VALUES(org,'PN-' || nextval('waremap.receipt_number'),'SUPPLIER_RECEIPT',site,supplier,planned,btrim(source_ref))
    RETURNING * INTO doc;
    op := begin_command(actor,doc.id,site,'WRITE','CREATE_RECEIPT',command,payload);

    FOR item IN SELECT * FROM jsonb_to_recordset(items)
        AS x("skuId" uuid,"lotId" uuid,"expiryDate" date,"packageProfileId" uuid,cartons jsonb)
    LOOP
        SELECT l.expiry_date,CASE WHEN p.mode='CARTON' THEN p.units_per_carton END
        INTO lot_expiry,pack_limit
        FROM skus s JOIN lots l ON l.sku_id=s.id JOIN package_profiles p ON p.sku_id=s.id
        WHERE s.org_id=org AND s.id=item."skuId" AND s.status='ACTIVE'
          AND l.id=item."lotId" AND p.id=item."packageProfileId" FOR SHARE OF s,l;
        IF NOT FOUND THEN
            RAISE EXCEPTION USING ERRCODE='P2004', MESSAGE='Invalid SKU, lot or package';
        END IF;
        IF lot_expiry IS DISTINCT FROM item."expiryDate" THEN
            RAISE EXCEPTION USING ERRCODE='P2007', MESSAGE='Expiry differs from catalog';
        END IF;
        IF jsonb_typeof(item.cartons) IS DISTINCT FROM 'array' OR jsonb_array_length(item.cartons) NOT BETWEEN 1 AND 100
           OR EXISTS(SELECT FROM jsonb_array_elements(item.cartons) AS b(v)
                     WHERE jsonb_typeof(v) <> 'number' OR v::text !~ '^[1-9][0-9]{0,8}$'
                       OR (pack_limit IS NOT NULL AND v > to_jsonb(pack_limit))) THEN
            RAISE EXCEPTION USING ERRCODE='P2008', MESSAGE='Invalid carton quantity';
        END IF;
        SELECT sum(q::bigint) INTO line_total FROM jsonb_array_elements_text(item.cartons) AS b(q);
        INSERT INTO document_lines(org_id,document_id,line_no,lot_id,package_profile_id,planned_qty)
        VALUES(org,doc.id,jsonb_array_length(lines)+1,item."lotId",item."packageProfileId",line_total)
        RETURNING id INTO line_id;

        boxes := '[]';
        FOR box_qty IN SELECT value::bigint FROM jsonb_array_elements_text(item.cartons) LOOP
            INSERT INTO cartons(org_id,document_line_id,package_profile_id,planned_qty,status)
            VALUES(org,line_id,item."packageProfileId",box_qty,'DRAFT') RETURNING id INTO box_id;
            -- V002 issues the label. Return its persistent token, never a browser-generated code.
            SELECT token INTO STRICT qr FROM qr_labels WHERE carton_id=box_id;
            boxes := boxes || jsonb_build_object('id',box_id,'plannedQty',box_qty,'qrToken',qr);
        END LOOP;
        lines := lines || jsonb_build_object('id',line_id,'lineNo',jsonb_array_length(lines)+1,
            'skuId',item."skuId",'lotId',item."lotId",'expiryDate',lot_expiry,
            'packageProfileId',item."packageProfileId",'plannedQty',line_total,'cartons',boxes);
    END LOOP;
    RETURN finish_command(op.id,site,jsonb_build_object('id',doc.id,'docNo',doc.doc_no,'status',doc.status,
        'warehouseId',site,'supplierId',supplier,'plannedDate',planned,'sourceReference',doc.source_reference,
        'lines',lines));
END $$;

REVOKE EXECUTE ON FUNCTION require_receiving_access(uuid,uuid,uuid),
    receipt_suppliers(uuid,uuid,uuid,text), create_supplier(uuid,uuid,uuid,text,text),
    receipt_skus(uuid,uuid,uuid,text), receipt_sku_options(uuid,uuid,uuid,uuid),
    create_supplier_receipt(uuid,uuid,uuid,uuid,uuid,date,text,jsonb) FROM PUBLIC;
