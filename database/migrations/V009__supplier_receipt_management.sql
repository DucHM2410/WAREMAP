SET LOCAL search_path = waremap, pg_catalog;

-- Private projection shared by list and detail. No label tokens on the list.
CREATE FUNCTION receipt_header(d inventory_documents) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, waremap, pg_temp AS $$
    SELECT jsonb_build_object('id',d.id,'docNo',d.doc_no,'status',d.status,
        'sourceReference',d.source_reference,'plannedDate',d.planned_date,
        'supplierId',s.id,'supplierName',s.name,'supplierCode',s.code,
        'warehouseId',w.id,'warehouseName',w.name,
        'cartonCount',(SELECT count(*) FROM document_lines l JOIN cartons c ON c.document_line_id=l.id
                       WHERE l.document_id=d.id))
    FROM suppliers s JOIN warehouses w ON w.org_id=s.org_id
    WHERE s.id=d.supplier_id AND w.id=d.destination_warehouse_id;
$$;

CREATE FUNCTION supplier_receipts(actor uuid, org uuid, site uuid, state_filter text, term text,
    page_no integer, page_size integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
DECLARE result jsonb;
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    WITH matches AS (
        SELECT d.id, d.planned_date, op.created_at
        FROM inventory_documents d JOIN suppliers s ON s.id=d.supplier_id
        LEFT JOIN operations op ON op.document_id=d.id AND op.action_type='CREATE_RECEIPT'
        WHERE d.org_id=org AND d.destination_warehouse_id=site AND d.doc_type='SUPPLIER_RECEIPT'
          AND (state_filter IS NULL OR d.status=state_filter)
          AND (term='' OR strpos(lower(concat_ws(' ',d.doc_no,d.source_reference,s.code,s.name)),lower(term))>0)
    ), page_rows AS (
        SELECT * FROM matches ORDER BY created_at DESC NULLS LAST, planned_date DESC NULLS LAST, id
        LIMIT page_size OFFSET (page_no-1)::bigint * page_size
    )
    SELECT jsonb_build_object('page',page_no,'size',page_size,'totalItems',count(*),
        'totalPages',ceil(count(*)::numeric/page_size),
        'items',coalesce((SELECT jsonb_agg(receipt_header(d) ORDER BY p.created_at DESC NULLS LAST,
                p.planned_date DESC NULLS LAST,p.id)
            FROM page_rows p JOIN inventory_documents d ON d.id=p.id),'[]'))
    INTO result FROM matches;
    RETURN result;
END $$;

CREATE FUNCTION supplier_receipt_detail(actor uuid, org uuid, site uuid, doc uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
DECLARE d inventory_documents; items jsonb;
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    SELECT * INTO d FROM inventory_documents WHERE id=doc AND org_id=org
        AND destination_warehouse_id=site AND doc_type='SUPPLIER_RECEIPT';
    IF NOT FOUND THEN
        RAISE SQLSTATE 'P2009' USING MESSAGE='Receipt not found';
    END IF;
    SELECT jsonb_agg(jsonb_build_object('id',l.id,'lineNo',l.line_no,'plannedQty',l.planned_qty,
        'skuId',s.id,'skuCode',s.code,'skuName',s.name,'baseUom',s.base_uom,
        'lotId',t.id,'printedLotCode',t.printed_lot_code,'expiryDate',t.expiry_date,
        'packageProfileId',p.id,'versionCode',p.version_code,
        'cartons',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'plannedQty',c.planned_qty,
            'status',c.status,'qrToken',CASE WHEN d.status<>'CANCELED' AND c.status<>'CANCELED'
                AND q.revoked_at IS NULL THEN q.token END) ORDER BY c.created_at,c.id)
            FROM cartons c LEFT JOIN qr_labels q ON q.carton_id=c.id
            WHERE c.document_line_id=l.id),'[]')) ORDER BY l.line_no)
    INTO items FROM document_lines l JOIN lots t ON t.id=l.lot_id JOIN skus s ON s.id=t.sku_id
    JOIN package_profiles p ON p.id=l.package_profile_id WHERE l.document_id=doc;
    RETURN receipt_header(d) || jsonb_build_object('lines',coalesce(items,'[]'));
END $$;

CREATE FUNCTION cancel_supplier_receipt(actor uuid, org uuid, site uuid, doc uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, waremap, pg_temp AS $$
DECLARE current_state text;
BEGIN
    PERFORM require_receiving_access(actor,org,site);
    -- receive_carton takes the same document lock before counting the first carton.
    SELECT status INTO current_state FROM inventory_documents WHERE id=doc AND org_id=org
        AND destination_warehouse_id=site AND doc_type='SUPPLIER_RECEIPT' FOR UPDATE;
    IF NOT FOUND THEN
        RAISE SQLSTATE 'P2009' USING MESSAGE='Receipt not found';
    END IF;
    IF current_state='CANCELED' THEN RETURN; END IF;
    IF current_state<>'DRAFT' THEN
        RAISE SQLSTATE 'P2010' USING MESSAGE='Only drafts can be canceled';
    END IF;
    PERFORM cancel_packing(actor,doc,'CANCEL_RECEIPT:' || doc,NULL);
END $$;

REVOKE EXECUTE ON FUNCTION receipt_header(inventory_documents),
    supplier_receipts(uuid,uuid,uuid,text,text,integer,integer),
    supplier_receipt_detail(uuid,uuid,uuid,uuid),
    cancel_supplier_receipt(uuid,uuid,uuid,uuid) FROM PUBLIC;
