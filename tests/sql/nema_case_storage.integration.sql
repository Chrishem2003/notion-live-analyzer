begin;

do $$
declare
    table_name text;
    table_ref text;
    role_name text;
begin
    foreach table_name in array array['nema_cases', 'nema_case_audit'] loop
        table_ref := format('public.%I', table_name);

        if not exists (
            select 1
              from pg_class c
              join pg_namespace n on n.oid = c.relnamespace
             where n.nspname = 'public'
               and c.relname = table_name
               and c.relrowsecurity
        ) then
            raise exception 'RLS is not enabled on %', table_ref;
        end if;

        if exists (
            select 1
              from pg_policies
             where schemaname = 'public'
               and tablename = table_name
        ) then
            raise exception 'unexpected client-facing policy exists on %', table_ref;
        end if;

        foreach role_name in array array['anon', 'authenticated'] loop
            if has_table_privilege(role_name, table_ref, 'SELECT')
               or has_table_privilege(role_name, table_ref, 'INSERT')
               or has_table_privilege(role_name, table_ref, 'UPDATE')
               or has_table_privilege(role_name, table_ref, 'DELETE') then
                raise exception 'client role % has direct privileges on %', role_name, table_ref;
            end if;
        end loop;

        if not has_table_privilege('service_role', table_ref, 'SELECT') then
            raise exception 'service_role is missing read access to %', table_ref;
        end if;

        if has_table_privilege('service_role', table_ref, 'INSERT')
           or has_table_privilege('service_role', table_ref, 'UPDATE')
           or has_table_privilege('service_role', table_ref, 'DELETE') then
            raise exception 'service_role must remain read-only on %', table_ref;
        end if;
    end loop;

    if not exists (
        select 1
          from pg_trigger t
          join pg_class c on c.oid = t.tgrelid
          join pg_namespace n on n.oid = c.relnamespace
         where n.nspname = 'public'
           and c.relname = 'nema_case_audit'
           and t.tgname = 'nema_case_audit_no_update'
           and not t.tgisinternal
    ) then
        raise exception 'append-only audit UPDATE trigger is missing';
    end if;

    if not exists (
        select 1
          from pg_trigger t
          join pg_class c on c.oid = t.tgrelid
          join pg_namespace n on n.oid = c.relnamespace
         where n.nspname = 'public'
           and c.relname = 'nema_case_audit'
           and t.tgname = 'nema_case_audit_no_delete'
           and not t.tgisinternal
    ) then
        raise exception 'append-only audit DELETE trigger is missing';
    end if;

    insert into public.nema_cases (
        case_id, record_json, created_at, updated_at
    ) values (
        'NEMA-CI-SYNTHETIC-ONLY',
        '{"source":"ci","synthetic":true}'::jsonb,
        now(),
        now()
    );

    insert into public.nema_case_audit (
        audit_id, case_id, event_type, event_json, created_at
    ) values (
        'NEMA-CI-AUDIT-SYNTHETIC-ONLY',
        'NEMA-CI-SYNTHETIC-ONLY',
        'case_created',
        '{"source":"ci","synthetic":true}'::jsonb,
        now()
    );

    begin
        update public.nema_case_audit
           set event_json = '{"source":"ci","synthetic":true,"changed":true}'::jsonb
         where audit_id = 'NEMA-CI-AUDIT-SYNTHETIC-ONLY';
        raise exception 'expected audit UPDATE to be rejected';
    exception when others then
        if sqlerrm <> 'NEMA case audit events are append-only' then
            raise;
        end if;
    end;

    begin
        delete from public.nema_case_audit
         where audit_id = 'NEMA-CI-AUDIT-SYNTHETIC-ONLY';
        raise exception 'expected audit DELETE to be rejected';
    exception when others then
        if sqlerrm <> 'NEMA case audit events are append-only' then
            raise;
        end if;
    end;
end;
$$;

rollback;
