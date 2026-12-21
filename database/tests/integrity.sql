\set ON_ERROR_STOP on
SET search_path=wm_test,waremap,pg_catalog;
DO $$
DECLARE s text:='integrity';x uuid;c uuid;id_group uuid;d uuid;
BEGIN
    PERFORM setup(s);
    d:=doc(s,'empty','SUPPLIER_RECEIPT','A',8);
    c:=ref(s,'empty_box');
    PERFORM fails(format('select receive(%L,%L,%L,null)',s,'empty','empty_box'),'Count must be an array');
    PERFORM ok(NOT EXISTS(SELECT FROM carton_receipts WHERE carton_id=c),'missing count is not an arrived empty carton');
    PERFORM receive(s,'empty','empty_box','[]');
    PERFORM ok(EXISTS(SELECT FROM carton_receipts WHERE carton_id=c AND counted_qty=0),'arrived empty carton has count zero');
    PERFORM ok((SELECT qty=8 FROM stock_exceptions WHERE id=exception_id(s,'empty_box','SHORT')),'empty carton is short by 8');

    PERFORM doc(s,'shell','SUPPLIER_RECEIPT','A',7,'box');
    PERFORM receive(s,'shell','shell_box',jsonb_build_array(item(s,'GOOD',7)));
    PERFORM put(s,'shell','shell_box','Amain','store-shell',plan(0));
    SELECT id INTO STRICT id_group FROM storage_groups WHERE carton_id=ref(s,'shell_box');
    PERFORM doc(s,'issue','ISSUE','A',7);
    PERFORM issue(s,'issue');
    PERFORM ok((SELECT present_qty=0 AND physical_carton_count=1 AND status='ACTIVE' FROM storage_groups WHERE id=id_group),'retained empty physical shell');
    PERFORM remove_empty_shell(ref(s,'staff'),id_group,'remove','physically removed');
    PERFORM ok((SELECT present_qty=0 AND physical_carton_count=0 AND status='INACTIVE' FROM storage_groups WHERE id=id_group)
       AND EXISTS(SELECT FROM group_events WHERE storage_group_id=id_group AND qty_delta=0 AND carton_count_delta=-1),'shell removal keeps stock and records history');

    PERFORM doc(s,'reject','STOCKTAKE','A',0);
    PERFORM record_count(ref(s,'staff'),ref(s,'reject_line'),'count-reject',1,'inventory');
    PERFORM reject_count(ref(s,'manager'),ref(s,'reject_line'),'reject','recount scheduled separately');
    PERFORM ok((SELECT status='REJECTED' FROM inventory_documents WHERE id=ref(s,'reject')) AND qty(s,'SLOT','Amain')=0,'count rejection does not stock');

    PERFORM fails(format('update qr_labels set token=%L where carton_id=%L','changed',c),'QR can only be revoked');
    PERFORM fails(format('insert into qr_labels(org_id,token,target_type,slot_id) values(%L,%L,%L,%L)',
       ref(s,'org'),token(s,'Amain'),'SLOT',ref(s,'Afull')),'duplicate key');
    PERFORM fails(format('update lots set expiry_date=expiry_date+1 where id=%L',ref(s,'lot')),'expiry conflict');
    PERFORM fails(format('update inventory_documents set status=%L where id=%L','DRAFT',d),'Invalid document transition');

    PERFORM doc(s,'wrong-route','ISSUE','A',1);
    INSERT INTO operations(org_id,command_key,action_type,request_payload_hash,actor_id,document_id)
       VALUES(ref(s,'org'),'bad-route','ISSUE','test',ref(s,'owner'),ref(s,'wrong-route')) RETURNING id INTO x;

    PERFORM fails(format('select move_units(%L,%L,null,%L,%L,null,%L,1)',x,ref(s,'wrong-route_line'),ref(s,'lot'),
       make_bucket(ref(s,'org'),ref(s,'A'),ref(s,'lot'),'SLOT',ref(s,'Afull')),'ISSUE'),'outside document line/route');
    PERFORM ok(NOT EXISTS(SELECT FROM inventory_movements WHERE operation_id=x),'wrong route cannot write ledger');
END $$;

-- Prove that tables and internal functions are inaccessible to a limited application login,
-- even though that role may execute a scoped read. The test role only exists in this transaction.
BEGIN;
CREATE ROLE wm_acceptance_probe NOLOGIN;
GRANT USAGE ON SCHEMA waremap,wm_test TO wm_acceptance_probe;
GRANT SELECT ON wm_test.refs TO wm_acceptance_probe;
GRANT EXECUTE ON FUNCTION waremap.read_stock(uuid,uuid), waremap.read_document(uuid,uuid), waremap.read_fefo(uuid,uuid,uuid) TO wm_acceptance_probe;
SET LOCAL ROLE wm_acceptance_probe;
SELECT ok(NOT has_table_privilege('waremap.stock_buckets','UPDATE')
  AND NOT has_function_privilege('waremap.move_units(uuid,uuid,uuid,uuid,uuid,uuid,text,bigint)','EXECUTE'),'runtime cannot edit stock directly');
SELECT ok((SELECT count(*)=1 FROM read_document(ref('ac01','dest'),ref('ac01','tr')))
  AND (SELECT count(*)=0 FROM read_stock(ref('ac06','dest'),ref('ac06','A')))
  AND (SELECT count(*)>0 FROM read_stock(ref('ac06','manager'),ref('ac06','A'))),'scoped function reads under limited role');
RESET ROLE;
SELECT ok(EXISTS(SELECT FROM read_fefo(ref('ac06','manager'),ref('ac06','A'),(SELECT sku_id FROM lots WHERE id=ref('ac06','lot')))
  WHERE lot_id=ref('ac06','lot') AND available_qty=5 AND first_receipt_at IS NOT NULL)
  AND NOT EXISTS(SELECT FROM read_fefo(ref('ac06','dest'),ref('ac06','A'),(SELECT sku_id FROM lots WHERE id=ref('ac06','lot')))),
  'FEFO checks scope and has opening receipt time');
ROLLBACK;
