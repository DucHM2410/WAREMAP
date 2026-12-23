\set ON_ERROR_STOP on
BEGIN;
GRANT USAGE ON SCHEMA waremap TO :"backend_role";
GRANT EXECUTE ON FUNCTION
    waremap.managed_organizations(uuid),
    waremap.staff_directory(uuid,uuid),
    waremap.invite_staff(uuid,uuid,text,jsonb,text),
    waremap.revoke_staff_invite(uuid,uuid,uuid),
    waremap.staff_invite_info(text),
    waremap.accept_staff_invite(text,text,uuid,uuid),
    waremap.update_staff(uuid,uuid,uuid,uuid,jsonb,boolean),
    waremap.login_account(text),
    waremap.session_active(uuid,uuid),
    waremap.warehouse_permissions(uuid,uuid,uuid),
    waremap.read_stock(uuid,uuid),
    waremap.read_fefo(uuid,uuid,uuid),
    waremap.read_document(uuid,uuid),
    waremap.post_opening(uuid,uuid,text,jsonb),
    waremap.post_issue(uuid,uuid,text,jsonb),
    waremap.record_count(uuid,uuid,text,bigint,text),
    waremap.approve_count(uuid,uuid,text,jsonb,boolean,uuid,text),
    waremap.reject_count(uuid,uuid,text,text),
    waremap.receive_carton(uuid,uuid,text,text,jsonb),
    waremap.put_carton(uuid,uuid,text,text,text,jsonb,boolean,uuid,text),
    waremap.verify_unknown(uuid,uuid,text,jsonb,text),
    waremap.pack_carton(uuid,uuid,text,bigint,uuid),
    waremap.cancel_packing(uuid,uuid,text,uuid),
    waremap.dispatch(uuid,uuid,text),
    waremap.approve_short(uuid,uuid,text,text),
    waremap.close_document(uuid,uuid,text),
    waremap.receive_correction(uuid,uuid,text,bigint,text),
    waremap.isolate_disposition(uuid,uuid,text,text,text),
    waremap.remove_empty_shell(uuid,uuid,text,text)
TO :"backend_role";
COMMIT;
