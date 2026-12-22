-- Test-only stored scenarios. Independent psql clients in run.mjs execute the races.
SET search_path=wm_test,waremap,pg_catalog;
CREATE FUNCTION ac01() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac01'; d uuid; m uuid;
BEGIN
 PERFORM setup(s); d:=doc(s,'tr','TRANSFER','A',1); m:=ref(s,'manager');
 PERFORM ok(authorized(m,ref(s,'org'),ref(s,'A'),'APPROVE') AND NOT authorized(m,ref(s,'org'),ref(s,'B'),'APPROVE'),'site roles');
 PERFORM ok(can_read_document(m,d) AND can_read_document(ref(s,'dest'),d),'document visible from both ends');
 PERFORM ok(NOT authorized(ref(s,'dest'),ref(s,'org'),ref(s,'A'),'VIEW') AND NOT authorized(m,ref(s,'org'),ref(s,'C'),'VIEW'),'no foreign stock');
 PERFORM fails(format('select close_document(%L,%L,%L)',m,d,'forbidden'),'Site permission denied');
 DELETE FROM warehouse_grants WHERE warehouse_id=ref(s,'B') AND membership_id=(SELECT id FROM org_memberships WHERE user_id=m);
 PERFORM ok(NOT authorized(m,ref(s,'org'),ref(s,'B'),'VIEW') AND can_read_document(m,d),'revocation and source scope');
 PERFORM fails(format('insert into warehouse_grants values(%L,%L,%L,%L)',ref(s,'org'),(SELECT id FROM org_memberships WHERE user_id=m),ref(s,'C'),'STAFF'),'foreign key');
END $$;

CREATE FUNCTION ac02_setup() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac02';d uuid;
BEGIN
 PERFORM setup(s); PERFORM doc(s,'first','OPENING','A',10); PERFORM doc(s,'renamed','OPENING','A',10);
 d:=doc(s,'bad','OPENING','B',10);
 INSERT INTO document_lines(org_id,document_id,line_no,lot_id,target_slot_id,planned_qty,package_profile_id)
 VALUES(ref(s,'org'),d,2,ref(s,'lot'),ref(s,'Bmain'),10,ref(s,'piece'));
 PERFORM fails(format('select post_opening(%L,%L,%L,%L)',ref(s,'owner'),d,'invalid-file',
     jsonb_build_object('1',plan(0,10),'2',plan(200,10))),'Opening placement rejected');
 PERFORM ok(qty(s,'SLOT','Bmain')=0 AND NOT EXISTS(SELECT FROM operations WHERE document_id=d),'invalid batch atomic');
END $$;
CREATE FUNCTION ac02_check() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac02';
BEGIN
 PERFORM opening(s,'first',10);
 PERFORM ok(qty(s,'SLOT','Amain')=10 AND (SELECT count(*) FROM opening_imports WHERE org_id=ref(s,'org') AND status='POSTED')=1
    AND (SELECT count(*) FROM inventory_movements WHERE org_id=ref(s,'org'))=1,'opening once');
 PERFORM fails(format('select opening(%L,%L,9)',s,'first'),'different input');
END $$;

CREATE FUNCTION ac03() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac03';d uuid;c text:='in_box';r jsonb;
BEGIN
 PERFORM setup(s); d:=doc(s,'in','SUPPLIER_RECEIPT','A',10);
 PERFORM receive(s,'in',c,jsonb_build_array(item(s,'GOOD',9)));
 r:=put(s,'in',c,'Afull','full',plan(0,9)); PERFORM ok(r->>'result'='NO_FIT' AND qty(s,'STAGING',c)=9,'full slot leaves all 9 staged');
 r:=put(s,'in',c,'Amain','fit',plan(0,9)); PERFORM ok((r->>'posted')::boolean AND qty(s,'STAGING',c)=0 AND qty(s,'SLOT','Amain')=9,'stored 9');
 PERFORM approve_short(ref(s,'owner'),ref(s,c),'short','received nine'); PERFORM close_document(ref(s,'owner'),d,'close');
 PERFORM doc(s,'out','ISSUE','A',3);
 PERFORM fails(format('select issue(%L,%L,%L)',s,'out','Afull'),'Wrong scan');
 PERFORM fails(format('select issue(%L,%L,%L,%L)',s,'out','Amain','other'),'Wrong scan');
 PERFORM issue(s,'out'); PERFORM ok(qty(s,'SLOT','Amain')=6,'9 minus 3');
END $$;

CREATE FUNCTION ac04_setup() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac04';tag text;
BEGIN
 PERFORM setup(s); PERFORM seed_stock(s,1);
 UPDATE storage_slots SET inner_w_cm=11 WHERE id=ref(s,'Amain');
 FOREACH tag IN ARRAY ARRAY['first','second','onsite'] LOOP
    PERFORM doc(s,tag,'SUPPLIER_RECEIPT','A',7,'box',CASE WHEN tag='second' THEN 'other' ELSE 'lot' END);
    PERFORM receive(s,tag,tag||'_box',jsonb_build_array(item(s,'GOOD',7,CASE WHEN tag='second' THEN 'other' ELSE 'lot' END)));
 END LOOP;
END $$;
CREATE FUNCTION ac04_check() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac04'; r jsonb;p uuid;
BEGIN
 PERFORM ok(qty(s,'SLOT','Amain')=8 AND qty(s,'STAGING','second_box','other')=7 AND
    (SELECT physical_carton_count=1 AND footprint_w_cm=10 FROM storage_groups WHERE carton_id=ref(s,'first_box')),'loose unit plus entire shell');
 r:=put(s,'onsite','onsite_box','Amanual','preview',plan(0),false);p:=(r->>'check')::uuid;
 PERFORM ok(r->>'result'='NEEDS_ONSITE','unmeasured slot requires inspection');
 UPDATE storage_slots SET inner_w_cm=99 WHERE id=ref(s,'Amanual');
 r:=put(s,'onsite','onsite_box','Amanual','stale',plan(0),true,p,'verified');
 PERFORM ok(r->>'posted'='false' AND qty(s,'STAGING','onsite_box')=7,'stale onsite confirmation');
 r:=put(s,'onsite','onsite_box','Amanual','stack',plan(0)||'{"z":1}'::jsonb,false);
 PERFORM ok(r->>'result'='NO_FIT','no stacking without measurements');
 r:=put(s,'onsite','onsite_box','Amanual','preview2',plan(0),false);
 r:=put(s,'onsite','onsite_box','Amanual','final',plan(0),true,(r->>'check')::uuid,'inspected at shelf');
 PERFORM ok(r->>'posted'='true' AND qty(s,'SLOT','Amanual')=7,'fresh confirmation accepted');
END $$;

CREATE FUNCTION ac05() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac05';l uuid;r jsonb;actor uuid;before_n int;
BEGIN
 PERFORM setup(s);PERFORM seed_stock(s,10);actor:=ref(s,'owner');
 PERFORM doc(s,'tr','TRANSFER','A',8); PERFORM pack(s,'tr','reserved',8);
 PERFORM doc(s,'count','STOCKTAKE','A',0);l:=ref(s,'count_line');
 PERFORM record_count(actor,l,'count1',9,'inventory');
 PERFORM doc(s,'out','ISSUE','A',1);PERFORM issue(s,'out');
 r:=approve_count(actor,l,'approve1');PERFORM ok(r->>'result'='RECOUNT','stale count');
 SELECT count(*) INTO before_n FROM inventory_movements WHERE org_id=ref(s,'org');
 PERFORM record_count(actor,l,'count2',7,'recount');
 PERFORM fails(format('select approve_count(%L,%L,%L)',actor,l,'approve2'),'below reserved');
 PERFORM record_count(actor,l,'count3',12,'recount');
 r:=approve_count(actor,l,'approve3',plan(99,3));PERFORM ok(r->>'result'='NO_FIT','positive count above capacity');
 PERFORM ok(qty(s,'SLOT','Amain')=9 AND (SELECT count(*) FROM inventory_movements WHERE org_id=ref(s,'org'))=before_n,'failed adjustments do not post');
 r:=approve_count(actor,l,'approve4',plan(10,3));PERFORM ok(r->>'delta'='3' AND qty(s,'SLOT','Amain')=12,'valid adjustment');
END $$;

CREATE FUNCTION ac06() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac06';d uuid;oldtoken text;r jsonb;
BEGIN
 PERFORM setup(s);PERFORM seed_stock(s,25); d:=doc(s,'tr','TRANSFER','A',20);
 PERFORM pack(s,'tr','big',12);PERFORM pack(s,'tr','old',8);oldtoken:=token(s,'old');
 PERFORM ok(qty(s,'SLOT','Amain')=25 AND (SELECT available_qty=5 FROM fefo_stock WHERE org_id=ref(s,'org')),'25 physical and 5 available');
 PERFORM cancel_packing(ref(s,'staff'),d,'undo',ref(s,'old'));
 PERFORM ok(scan(ref(s,'org'),oldtoken,'CARTON') IS NULL AND (SELECT reserved_qty=12 FROM stock_buckets WHERE slot_id=ref(s,'Amain')),'released 8 and revoked label');
 PERFORM pack(s,'tr','small',8); PERFORM ok(token(s,'small')<>oldtoken,'new label');
 r:=send(s,'tr');PERFORM ok(send(s,'tr')=r,'idempotent dispatch');
 PERFORM fails(format('select dispatch(%L,%L,%L)',ref(s,'manager'),d,'new-send'),'not ready');
 PERFORM fails(format('select cancel_packing(%L,%L,%L)',ref(s,'staff'),d,'too-late'),'Cannot cancel');
 PERFORM ok(qty(s,'SLOT','Amain')=5 AND qty(s,'TRANSIT','big')=12 AND qty(s,'TRANSIT','small')=8
   AND (SELECT reserved_qty=0 FROM stock_buckets WHERE slot_id=ref(s,'Amain')),'correct after sending');
END $$;

CREATE FUNCTION ac07() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac07';x uuid;parts jsonb;r jsonb;
BEGIN
 PERFORM setup(s);PERFORM seed_stock(s,16);PERFORM doc(s,'tr','TRANSFER','A',16);
 PERFORM pack(s,'tr','good',8);PERFORM pack(s,'tr','wrong',8);PERFORM send(s,'tr');
 PERFORM receive(s,'tr','good',jsonb_build_array(item(s,'UNKNOWN',8)));
 x:=exception_id(s,'good','UNKNOWN');parts:=jsonb_build_array(item(s,'GOOD',8));
 PERFORM ok(qty(s,'TRANSIT','good')=8 AND qty(s,'STAGING','good')=0 AND (SELECT physical_qty_remaining=8 FROM stock_exceptions WHERE id=x),'unidentified held physically');
 PERFORM fails(format('select approve_short(%L,%L,%L,%L)',ref(s,'owner'),ref(s,'good'),'early','unknown'),'not eligible');
 r:=verify_unknown(ref(s,'dest'),x,'verify',parts,'label verified');
 PERFORM ok(r=verify_unknown(ref(s,'dest'),x,'verify',parts,'label verified'),'same verification result');
 PERFORM fails(format('select verify_unknown(%L,%L,%L,%L,%L)',ref(s,'dest'),x,'new-key',parts,'verified'),'unavailable');
 PERFORM ok(qty(s,'TRANSIT','good')=0 AND qty(s,'STAGING','good')=8 AND (SELECT physical_qty_remaining=0 FROM stock_exceptions WHERE id=x)
   AND EXISTS(SELECT FROM receipt_items i JOIN carton_receipts cr ON cr.id=i.receipt_id WHERE cr.carton_id=ref(s,'good') AND i.classification='UNKNOWN' AND cr.counted_qty=8),'immutable original count');
 PERFORM receive(s,'tr','wrong',jsonb_build_array(item(s,'UNKNOWN',8)));
 PERFORM verify_unknown(ref(s,'dest'),exception_id(s,'wrong','UNKNOWN'),'wrong-lot',jsonb_build_array(item(s,'WRONG',8,'other')),'other lot');
 PERFORM ok(qty(s,'TRANSIT','wrong')=8 AND qty(s,'STAGING','wrong')=0 AND
   (SELECT balance_units=8 FROM stock_buckets WHERE exception_id=exception_id(s,'wrong','WRONG') AND lot_id=ref(s,'other')),'wrong lot stays in quarantine');
END $$;

CREATE FUNCTION ac08(s text DEFAULT 'ac08') RETURNS void LANGUAGE plpgsql AS $$
DECLARE d uuid;r jsonb;
BEGIN
 PERFORM setup(s);PERFORM seed_stock(s,25);d:=doc(s,'tr','TRANSFER','A',20);PERFORM pack(s,'tr','big',12);PERFORM pack(s,'tr','small',8);PERFORM send(s,'tr');
 PERFORM receive(s,'tr','big',jsonb_build_array(item(s,'GOOD',12)));
 PERFORM put(s,'tr','big','Bmain','put12',plan(0,12));
 PERFORM ok(qty(s,'TRANSIT','small')=8 AND NOT EXISTS(SELECT FROM carton_receipts WHERE carton_id=ref(s,'small')),'second carton not here yet');
 PERFORM receive(s,'tr','small',jsonb_build_array(item(s,'GOOD',7)));
 r:=put(s,'tr','small','Bfull','full',plan(0,7)); PERFORM ok(r->>'result'='NO_FIT' AND qty(s,'STAGING','small')=7,'seven waiting');
 PERFORM put(s,'tr','small','Bmain','put7',plan(12,7));
 PERFORM fails(format('select close_document(%L,%L,%L)',ref(s,'dest'),d,'early-close'),'Unresolved');
 PERFORM approve_short(ref(s,'dest'),ref(s,'small'),'approve-short','one missing');PERFORM close_document(ref(s,'dest'),d,'close');
 PERFORM ok(qty(s,'SLOT','Bmain')=19 AND qty(s,'TRANSIT','small')=0 AND
   (SELECT qty=1 AND status='RESOLVED' FROM stock_exceptions WHERE id=exception_id(s,'small','SHORT')) AND
   (SELECT status='CLOSED' FROM inventory_documents WHERE id=d),'19 stored and one approved short');
END $$;

CREATE FUNCTION ac09_check() RETURNS void LANGUAGE plpgsql AS $$
DECLARE s text:='ac09';x uuid;result jsonb;d uuid;c uuid;
BEGIN
 PERFORM ok((SELECT count(*)=1 AND sum(approved_qty)=1 FROM document_lines WHERE source_exception_id=exception_id(s,'small','SHORT'))
   AND (SELECT status='CLOSED' FROM inventory_documents WHERE id=ref(s,'tr')),'one late receipt against closed document');
 PERFORM doc(s,'more','SUPPLIER_RECEIPT','B',8);
 PERFORM receive(s,'more','more_box',jsonb_build_array(item(s,'GOOD',8),item(s,'EXCESS',1)));
 x:=exception_id(s,'more_box','EXCESS');PERFORM ok((SELECT balance_units=1 FROM stock_buckets WHERE exception_id=x),'one excess isolated');
 result:=receive_correction(ref(s,'dest'),x,'extra',1,'accepted');c:=(result->>'carton')::uuid;d:=(result->>'document')::uuid;
 PERFORM ok((SELECT balance_units=0 FROM stock_buckets WHERE exception_id=x) AND (SELECT balance_units=1 FROM stock_buckets WHERE carton_id=c AND kind='STAGING')
   AND EXISTS(SELECT FROM inventory_movements WHERE carton_id=c AND kind='RELEASE' AND from_bucket_id IS NOT NULL)
   AND (SELECT related_document_id=ref(s,'more') FROM inventory_documents WHERE id=d),'excess moved exactly once');
 PERFORM fails(format('select receive_correction(%L,%L,%L,1,%L)',ref(s,'dest'),x,'extra-again','accepted'),'not authorized');
END $$;
