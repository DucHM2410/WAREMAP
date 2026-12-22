\set ON_ERROR_STOP on
CREATE SCHEMA wm_test;
SET search_path=wm_test,waremap,pg_catalog;

-- Each case uses a separate organization. Keys below are local aliases in test data only.
CREATE TABLE refs (case_no text, name text, id uuid NOT NULL, PRIMARY KEY(case_no,name));
CREATE FUNCTION remember(s text,n text,v uuid) RETURNS uuid LANGUAGE sql AS $$
 INSERT INTO refs VALUES(s,n,v) RETURNING id;
$$;
CREATE FUNCTION ref(s text,n text) RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT id FROM refs WHERE case_no=s AND name=n;
$$;
CREATE FUNCTION ok(v boolean,msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAILED: %', msg; END IF; END $$;
CREATE FUNCTION fails(statement text,expected text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN EXECUTE statement;
    EXCEPTION WHEN OTHERS THEN
        IF position(expected IN SQLERRM)>0 THEN RETURN; END IF;
        RAISE EXCEPTION 'Wrong failure: expected "%", got "%"',expected,SQLERRM;
    END;
    RAISE EXCEPTION 'Expected rejection "%", command succeeded',expected;
END $$;
CREATE FUNCTION token(s text,n text) RETURNS text LANGUAGE sql STABLE AS $$
 SELECT token FROM qr_labels WHERE coalesce(carton_id,slot_id,lot_id)=ref(s,n);
$$;
CREATE FUNCTION qty(s text,kind_in text,entity text,lotname text DEFAULT 'lot') RETURNS bigint LANGUAGE sql STABLE AS $$
 SELECT coalesce(sum(balance_units),0)::bigint FROM stock_buckets WHERE kind=kind_in AND lot_id=ref(s,lotname)
 AND coalesce(slot_id,carton_id,exception_id)=ref(s,entity);
$$;
CREATE FUNCTION site(s text,n text,o uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE w uuid;r uuid;lev uuid;sid uuid;tag text;
BEGIN
 INSERT INTO warehouses(org_id,code,name) VALUES(o,n,n) RETURNING id INTO w; PERFORM remember(s,n,w);
 INSERT INTO racks(org_id,warehouse_id,code) VALUES(o,w,'R') RETURNING id INTO r;
 INSERT INTO rack_levels(org_id,warehouse_id,rack_id,level_no) VALUES(o,w,r,1) RETURNING id INTO lev;
 FOREACH tag IN ARRAY ARRAY['main','full','manual'] LOOP
   INSERT INTO storage_slots(org_id,warehouse_id,level_id,slot_no,stable_code,inner_w_cm,inner_d_cm,inner_h_cm,measurement_state)
   VALUES(o,w,lev,CASE tag WHEN 'main' THEN 1 WHEN 'full' THEN 2 ELSE 3 END,n||tag,
     CASE tag WHEN 'full' THEN 1 ELSE 100 END,10,CASE tag WHEN 'manual' THEN NULL ELSE 10 END,
     CASE tag WHEN 'manual' THEN 'UNVERIFIED' ELSE 'VERIFIED' END) RETURNING id INTO sid;
   PERFORM remember(s,n||tag,sid);
   INSERT INTO qr_labels(org_id,target_type,slot_id) VALUES(o,'SLOT',sid);
 END LOOP;
 RETURN w;
END $$;
CREATE FUNCTION setup(s text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE o uuid; other_org uuid;u uuid;m uuid;w uuid;sku uuid;l uuid;p uuid;tag text;
BEGIN
 INSERT INTO organizations(code,name) VALUES(s,s) RETURNING id INTO o; PERFORM remember(s,'org',o);
 INSERT INTO organizations(code,name) VALUES(s||'-foreign','foreign') RETURNING id INTO other_org;
 PERFORM site(s,'A',o); PERFORM site(s,'B',o); PERFORM site(s,'C',other_org);
 FOREACH tag IN ARRAY ARRAY['owner','manager','staff','dest'] LOOP
   INSERT INTO users(email_normalized) VALUES(lower(s||tag)||'@test.invalid') RETURNING id INTO u; PERFORM remember(s,tag,u);
   INSERT INTO org_memberships(org_id,user_id,org_role) VALUES(o,u,CASE WHEN tag='owner' THEN 'OWNER' ELSE 'MEMBER' END) RETURNING id INTO m;
   IF tag IN ('manager','staff') THEN INSERT INTO warehouse_grants VALUES(o,m,ref(s,'A'),CASE WHEN tag='manager' THEN 'MANAGER' ELSE 'STAFF' END); END IF;
   IF tag='manager' THEN INSERT INTO warehouse_grants VALUES(o,m,ref(s,'B'),'SALES'); END IF;
   IF tag='dest' THEN INSERT INTO warehouse_grants VALUES(o,m,ref(s,'B'),'MANAGER'); END IF;
 END LOOP;
 INSERT INTO suppliers(org_id,code,name) VALUES(o,'SUP','Supplier') RETURNING id INTO u; PERFORM remember(s,'supplier',u);
 INSERT INTO skus(org_id,code,name,base_uom) VALUES(o,'SUN','Sun','piece') RETURNING id INTO sku;
 FOREACH tag IN ARRAY ARRAY['lot','other'] LOOP
   INSERT INTO lots(org_id,sku_id,printed_lot_code,expiry_date) VALUES(o,sku,tag,current_date+365) RETURNING id INTO l;
   PERFORM remember(s,tag,l); INSERT INTO qr_labels(org_id,target_type,lot_id) VALUES(o,'LOT',l);
 END LOOP;
 FOREACH tag IN ARRAY ARRAY['piece','box'] LOOP
   INSERT INTO package_profiles(org_id,sku_id,version_code,mode,outer_w_cm,outer_d_cm,outer_h_cm,units_per_carton,
       max_layers,measurement_state,measured_by,measured_at) VALUES(o,sku,tag,CASE WHEN tag='piece' THEN 'PIECE' ELSE 'CARTON' END,
       CASE WHEN tag='piece' THEN 1 ELSE 10 END,1,1,CASE WHEN tag='piece' THEN 1 ELSE 12 END,3,'VERIFIED',ref(s,'owner'),now()) RETURNING id INTO p;
   PERFORM remember(s,tag,p);
 END LOOP;
END $$;
CREATE FUNCTION doc(s text,n text,typ text,wh text,amount bigint,profile text DEFAULT 'piece',lotname text DEFAULT 'lot')
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE d uuid;l uuid;i uuid; w uuid:=ref(s,wh);o uuid:=ref(s,'org');
BEGIN
 INSERT INTO inventory_documents(org_id,doc_no,doc_type,source_warehouse_id,destination_warehouse_id,supplier_id,source_reference)
 VALUES(o,n,typ,CASE WHEN typ IN ('ISSUE','TRANSFER','STOCKTAKE') THEN w END,
 CASE WHEN typ='TRANSFER' THEN ref(s,'B') WHEN typ IN ('OPENING','SUPPLIER_RECEIPT') THEN w END,
 CASE WHEN typ='SUPPLIER_RECEIPT' THEN ref(s,'supplier') END,n) RETURNING id INTO d;
 PERFORM remember(s,n,d);
 INSERT INTO document_lines(org_id,document_id,line_no,lot_id,source_slot_id,target_slot_id,planned_qty,package_profile_id)
 VALUES(o,d,1,ref(s,lotname),CASE WHEN typ IN ('ISSUE','TRANSFER','STOCKTAKE') THEN ref(s,wh||'main') END,
 CASE WHEN typ='OPENING' THEN ref(s,wh||'main') END,amount,ref(s,profile)) RETURNING id INTO l; PERFORM remember(s,n||'_line',l);
 IF typ='OPENING' THEN
    INSERT INTO opening_imports(org_id,document_id,warehouse_id,import_key,cutover_date,source_file_ref,import_payload_fingerprint,status)
     VALUES(o,d,w,n,current_date,n||'.csv','fingerprint-'||n,'READY');
 ELSIF typ='SUPPLIER_RECEIPT' THEN
    INSERT INTO cartons(org_id,document_line_id,package_profile_id,planned_qty,status)
      VALUES(o,l,ref(s,profile),amount,'DRAFT') RETURNING id INTO i; PERFORM remember(s,n||'_box',i);
 END IF;
 RETURN d;
END $$;
CREATE FUNCTION plan(x int,cols int DEFAULT 1) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
 SELECT jsonb_build_object('x',x,'y',0,'cols',cols,'separated',true);
$$;
CREATE FUNCTION opening(s text,n text,amount int) RETURNS jsonb LANGUAGE sql AS $$
 SELECT post_opening(ref(s,'owner'),ref(s,n),'post-'||n,jsonb_build_object('1',plan(0,amount)));
$$;
CREATE FUNCTION seed_stock(s text,amount int) RETURNS void LANGUAGE plpgsql AS $$
BEGIN PERFORM doc(s,'opening','OPENING','A',amount); PERFORM opening(s,'opening',amount); END $$;
CREATE FUNCTION pack(s text,n text,c text,q int) RETURNS uuid LANGUAGE sql AS $$
 SELECT remember(s,c,(pack_carton(ref(s,'staff'),ref(s,n||'_line'),'pack-'||c,q)->>'carton')::uuid);
$$;
CREATE FUNCTION send(s text,n text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT dispatch(ref(s,'manager'),ref(s,n),'send-'||n);
$$;
CREATE FUNCTION item(s text,cls text,n int,l text DEFAULT 'lot') RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_strip_nulls(jsonb_build_object('class',cls,'qty',n,'lot',CASE WHEN cls<>'UNKNOWN' THEN ref(s,l) END,'label','observed-label'));
$$;
CREATE FUNCTION receive(s text,n text,c text,items jsonb) RETURNS jsonb LANGUAGE sql AS $$
 SELECT receive_carton(ref(s,'owner'),ref(s,n),'receive-'||c,token(s,c),items);
$$;
CREATE FUNCTION put(s text,n text,c text,slot text,k text,p jsonb,finalize boolean DEFAULT true,previous uuid DEFAULT NULL,note text DEFAULT NULL)
RETURNS jsonb LANGUAGE sql AS $$
 SELECT put_carton(ref(s,'owner'),ref(s,n),k,token(s,slot),token(s,c),p,finalize,previous,note);
$$;
CREATE FUNCTION issue(s text,n text,slot text DEFAULT 'Amain',l text DEFAULT 'lot') RETURNS jsonb LANGUAGE sql AS $$
 SELECT post_issue(ref(s,'manager'),ref(s,n),'issue-'||n,jsonb_build_object('1',jsonb_build_object('slot',token(s,slot),'lot',token(s,l))));
$$;
CREATE FUNCTION exception_id(s text,c text,typ text) RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT id FROM stock_exceptions WHERE carton_id=ref(s,c) AND exception_type=typ;
$$;
