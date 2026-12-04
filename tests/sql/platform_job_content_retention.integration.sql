-- Disposable Supabase PostgreSQL 17 + pg_cron integration test.
-- All fixtures are synthetic and the data transaction is rolled back.
begin;

do $$
declare
    job_old_succeeded uuid := '11111111-1111-4111-8111-111111111111';
    job_old_queued uuid := '22222222-2222-4222-8222-222222222222';
    job_old_running uuid := '33333333-3333-4333-8333-333333333333';
    job_recent uuid := '44444444-4444-4444-8444-444444444444';
    job_already_redacted uuid := '55555555-5555-4555-8555-555555555555';
    old_created timestamptz := now() - interval '31 days';
    recent_created timestamptz := now() - interval '29 days';
    redacted_count bigint;
    event_count integer;
    schedule_count integer;
    retention_function oid;
    retention_is_security_definer boolean;
    retention_config text[];
begin
    -- The retention RPC must be SECURITY DEFINER and executable only by service_role.
    select p.oid, p.prosecdef, p.proconfig
      into retention_function, retention_is_security_definer, retention_config
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = 'redact_expired_platform_job_content'
       and pg_get_function_identity_arguments(p.oid) = '';

    if retention_function is null then
        raise exception 'retention function is missing';
    end if;
    if retention_is_security_definer is distinct from true then
        raise exception 'retention function must be SECURITY DEFINER';
    end if;
    if not coalesce('search_path=pg_catalog, public' = any(retention_config), false) then
        raise exception 'retention function must use the reviewed search_path: pg_catalog, public';
    end if;
    if has_function_privilege('anon', retention_function, 'EXECUTE')
       or has_function_privilege('authenticated', retention_function, 'EXECUTE')
       or exists (
            select 1
              from pg_proc p,
                   lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
             where p.oid = retention_function
               and a.grantee = 0
               and a.privilege_type = 'EXECUTE'
       ) then
        raise exception 'client/PUBLIC roles must not execute retention function';
    end if;
    if not has_function_privilege('service_role', retention_function, 'EXECUTE') then
        raise exception 'service_role must execute retention function';
    end if;

    -- The migration must register one active daily cron job in this database.
    select count(*) into schedule_count
      from cron.job
     where jobname = 'redact-expired-platform-job-content'
       and schedule = '17 3 * * *'
       and command = 'select public.redact_expired_platform_job_content();'
       and "database" = current_database()
       and active;
    if schedule_count <> 1 then
        raise exception 'expected one active retention cron schedule in %, got %', current_database(), schedule_count;
    end if;

    insert into public.platform_jobs(
        job_id, tenant_id, requested_by, job_type, status, payload, result_json,
        idempotency_key, payload_hash, created_at, completed_at, lease_expires_at
    ) values
    (
        job_old_succeeded, 'retention-test-tenant', 'synthetic-user',
        'intelligence.solve', 'succeeded',
        '{"prompt":"synthetic old prompt"}'::jsonb,
        '{"answer":"synthetic old result"}'::jsonb,
        'retention-old-succeeded', 'hash-old-succeeded',
        old_created, old_created + interval '1 day', now() + interval '5 minutes'
    ),
    (
        job_old_queued, 'retention-test-tenant', 'synthetic-user',
        'intelligence.solve', 'queued',
        '{"prompt":"synthetic queued prompt"}'::jsonb,
        null,
        'retention-old-queued', 'hash-old-queued',
        old_created, null, null
    ),
    (
        job_old_running, 'retention-test-tenant', 'synthetic-user',
        'intelligence.solve', 'running',
        '{"prompt":"synthetic running prompt"}'::jsonb,
        null,
        'retention-old-running', 'hash-old-running',
        old_created, null, now() + interval '5 minutes'
    ),
    (
        job_recent, 'retention-test-tenant', 'synthetic-user',
        'intelligence.solve', 'succeeded',
        '{"prompt":"synthetic recent prompt"}'::jsonb,
        '{"answer":"synthetic recent result"}'::jsonb,
        'retention-recent', 'hash-recent',
        recent_created, recent_created + interval '1 day', null
    ),
    (
        job_already_redacted, 'retention-test-tenant', 'synthetic-user',
        'intelligence.solve', 'failed',
        '{"redacted":true}'::jsonb,
        '{"redacted":true}'::jsonb,
        'retention-already-redacted', 'hash-already-redacted',
        old_created, old_created + interval '1 day', null
    );

    select public.redact_expired_platform_job_content() into redacted_count;
    if redacted_count <> 3 then
        raise exception 'expected exactly 3 old jobs redacted, got %', redacted_count;
    end if;

    -- A terminal succeeded job retains its status and operational metadata,
    -- while prompt/result content and lease state are redacted.
    if not exists (
        select 1 from public.platform_jobs
         where job_id = job_old_succeeded
           and tenant_id = 'retention-test-tenant'
           and requested_by = 'synthetic-user'
           and status = 'succeeded'
           and error_code is null
           and payload = '{"redacted":true}'::jsonb
           and result_json = '{"redacted":true}'::jsonb
           and idempotency_key = 'retention-old-succeeded'
           and payload_hash = 'hash-old-succeeded'
           and created_at = old_created
           and completed_at = old_created + interval '1 day'
           and lease_expires_at is null
    ) then
        raise exception 'retention changed succeeded-job metadata or failed to redact content';
    end if;

    -- Queued and running jobs older than the policy window become terminal
    -- failures; payloads are redacted and any lease is cleared.
    if not exists (
        select 1 from public.platform_jobs
         where job_id = job_old_queued
           and status = 'failed'
           and error_code = 'retention_expired'
           and payload = '{"redacted":true}'::jsonb
           and result_json is null
           and completed_at is not null
           and lease_expires_at is null
           and created_at = old_created
           and idempotency_key = 'retention-old-queued'
           and payload_hash = 'hash-old-queued'
    ) then
        raise exception 'old queued job was not safely terminalized and redacted';
    end if;

    if not exists (
        select 1 from public.platform_jobs
         where job_id = job_old_running
           and status = 'failed'
           and error_code = 'retention_expired'
           and payload = '{"redacted":true}'::jsonb
           and result_json is null
           and completed_at is not null
           and lease_expires_at is null
           and created_at = old_created
           and idempotency_key = 'retention-old-running'
           and payload_hash = 'hash-old-running'
    ) then
        raise exception 'old running job was not safely terminalized and redacted';
    end if;

    -- Recent content and an already-redacted old record must remain unchanged.
    if not exists (
        select 1 from public.platform_jobs
         where job_id = job_recent
           and status = 'succeeded'
           and payload = '{"prompt":"synthetic recent prompt"}'::jsonb
           and result_json = '{"answer":"synthetic recent result"}'::jsonb
           and created_at = recent_created
           and error_code is null
    ) then
        raise exception 'recent job content was unexpectedly redacted or changed';
    end if;

    if not exists (
        select 1 from public.platform_jobs
         where job_id = job_already_redacted
           and status = 'failed'
           and error_code is null
           and payload = '{"redacted":true}'::jsonb
           and result_json = '{"redacted":true}'::jsonb
           and created_at = old_created
    ) then
        raise exception 'already-redacted record was unexpectedly modified';
    end if;

    select count(*) into event_count
      from public.platform_job_events
     where event_type = 'content_redacted'
       and job_id in (job_old_succeeded, job_old_queued, job_old_running);
    if event_count <> 3 then
        raise exception 'expected one content_redacted event per expired job, got %', event_count;
    end if;

    if exists (
        select 1 from public.platform_job_events
         where event_type = 'content_redacted'
           and job_id in (job_recent, job_already_redacted)
    ) then
        raise exception 'recent or already-redacted job received an unexpected event';
    end if;

    -- A repeated run must be a no-op and must not duplicate audit events.
    select public.redact_expired_platform_job_content() into redacted_count;
    if redacted_count <> 0 then
        raise exception 'second retention pass should be idempotent, got %', redacted_count;
    end if;

    select count(*) into event_count
      from public.platform_job_events
     where event_type = 'content_redacted'
       and job_id in (job_old_succeeded, job_old_queued, job_old_running);
    if event_count <> 3 then
        raise exception 'second retention pass duplicated content_redacted events';
    end if;
end
$$;

rollback;
