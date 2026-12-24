-- CF-247 s2170 (COORD-S1 release 163 §5, release 161 §2): a stored copy closed under the release 105 B2 and B5 retention rules (valid_to set) is never
-- chosen by the evidence refresh (public.svc_fee_schedule_apply_verified_v1) or by the fee work repair (security.brain_fee_schedule_step_v1), rolled
-- back. The registration, its qualified stored copy and three of its courses are picked at run time from live rows exactly as in s2169; every other
-- copy is a clone of that copy made inside the transaction the runner rolls back. No university, address, course code, amount or year is written here.
--   (1) a closed newer copy is refused for the refresh (EVIDENCE_CLOSED): nothing moves, no receipt.
--   (2) control: the same copy left open moves the two equal-value rows (the filter is specific to valid_to).
--   (3) the repair never chooses a closed copy: a work row on an older open copy, with a closed copy newer than every open one, re-pairs to the
--       newest open readable copy, never to the closed one.
--   (4) a work row paired with a closed copy is a pair fault (EVIDENCE_CLOSED) and re-pairs to the newest open readable copy.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  reg pipeline.fee_schedule_registrations; src pipeline.sources; q_id uuid; e pipeline.evidence_artifacts;
  v_year int; v_ctx text; v_basis text; v_digest text; s record;
  c uuid[]; f uuid[]; amt numeric[]; code text[]; ttl text[];
  o1 uuid; o3 uuid; cl uuid; op uuid; cl2 uuid; gid bigint; v_rows jsonb; r jsonb; w pipeline.brain_fee_schedule_work; want uuid;
  out text[] := '{}';
begin
  v_year := extract(year from now() at time zone 'Australia/Melbourne')::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  if security.pilot_write_validator_md5_v1() is distinct from (select x.validator_md5 from pipeline.pilot_write_validator_qualifications x where x.verdict = 'pass' order by x.id desc limit 1) then
    raise exception 'test setup: the write validator is not qualified now'; end if;

  -- pick: an active annual registration of the reporting year, its qualified source and qualified stored copy (reads back, in its own form), the
  -- university not under a held fees golden page and with one CRICOS registration, and three of its courses with a fee of the year held as this
  -- route writes it (one active course per code, the registration's code list, no lock, no claim held)
  <<pick>>
  for s in select r0.ctid rid, s0.id sid, q0.id qid, (q0.metadata->>'evidence_id')::uuid eid
             from pipeline.fee_schedule_registrations r0
             join pipeline.sources s0 on s0.source_type = 'provider_fee_schedule' and s0.url = r0.url and s0.status = 'active'
             join pipeline.course_fact_source_qualifications q0 on q0.source_id = s0.id and q0.qualification_status = 'qualified'
              and 'international_fee' = any(q0.admitted_domains) and q0.metadata->>'schedule_key' = r0.schedule_key
              and pg_input_is_valid(q0.metadata->>'evidence_id', 'uuid')
            where r0.state = 'active' and not r0.capture_only and r0.fee_year = v_year and not coalesce(r0.authorised_scope_required, false)
              and r0.basis in ('annual', 'indicative_annual') and security.fee_schedule_period_v1(r0) is distinct from 'first_year'
              and security.provider_page_host_v1(s0.provider_id, r0.url) = 'own'
              and not exists (select from pipeline.module_golden_pages g where g.retired_at is null and g.module = 'fees' and g.held and g.provider_id = s0.provider_id)
              and (select count(distinct upper(btrim(pr.registration_code))) from catalogue.provider_registrations pr
                    where pr.provider_id = s0.provider_id and pr.status = 'active' and lower(pr.registration_scheme) = 'cricos') = 1
            order by r0.schedule_key, q0.id loop
    select * into reg from pipeline.fee_schedule_registrations where ctid = s.rid;
    select * into src from pipeline.sources where id = s.sid;
    select * into e from pipeline.evidence_artifacts x where x.id = s.eid and x.content_hash = (select q1.metadata->>'sha256' from pipeline.course_fact_source_qualifications q1 where q1.id = s.qid)
      and x.source_url = reg.url and x.storage_path is not null;
    continue when e.id is null or security.evidence_object_readback_v1(e.id) is not null or not security.fee_schedule_copy_form_ok_v1(reg.format, e.mime_type);
    v_basis := case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(reg), 'year')) = 'annual' then 'annual'
                    else security.fee_basis_family_v1(security.fee_schedule_period_v1(reg)) end;
    select array_agg(z.course_id order by z.course_id), array_agg(z.id order by z.course_id), array_agg(z.amount order by z.course_id),
           array_agg(z.code order by z.course_id), array_agg(z.canonical_title order by z.course_id) into c, f, amt, code, ttl
      from (select distinct on (fe.course_id) fe.course_id, fe.id, fe.amount, upper(btrim(cr.registration_code)) code, co.canonical_title
              from catalogue.course_fees fe
              join catalogue.courses co on co.id = fe.course_id and co.provider_id = src.provider_id and co.lifecycle_status = 'active'
              join catalogue.course_registrations cr on cr.course_id = co.id and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) ~ '^[0-9]{6}[0-9A-Z]$'
             where fe.status = 'active' and fe.fee_type = 'provider_current_tuition' and fe.audience = 'international' and fe.currency_code = 'AUD'
               and fe.fee_year = reg.fee_year and fe.basis = v_basis and fe.amount > 0 and fe.evidence_id is not null
               and (select count(distinct c2.id) from catalogue.course_registrations r2 join catalogue.courses c2 on c2.id = r2.course_id and c2.lifecycle_status = 'active'
                     where lower(r2.scheme) = 'cricos' and upper(btrim(r2.registration_code)) = upper(btrim(cr.registration_code))) = 1
               and (coalesce(cardinality(reg.codes), 0) = 0 and not exists (select from pipeline.fee_schedule_registrations o
                      where o.schedule_key <> reg.schedule_key and o.state = 'active' and o.url = reg.url and o.fee_year = reg.fee_year
                        and upper(btrim(cr.registration_code)) = any (coalesce(o.codes, '{}'::text[])))
                    or upper(btrim(cr.registration_code)) = any (reg.codes))
               and (select count(*) from catalogue.course_fees f2 where f2.course_id = fe.course_id and f2.status = 'active' and f2.fee_type = 'provider_current_tuition') = 1
               and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = fe.course_id)
               and not exists (select from pipeline.work_resource_claims k where k.resource_key = security.mdg_fence_key_v1(fe.course_id, 'fees')
                                 and k.state = 'active' and k.lease_until > clock_timestamp())
             order by fe.course_id limit 3) z;
    if cardinality(c) = 3 then q_id := s.qid; exit pick; end if;
  end loop;
  if q_id is null then raise exception 'test setup: no qualified registration copy with three fee rows of the year'; end if;
  v_ctx := 'International tuition fees ' || reg.fee_year;
  v_digest := security.fee_schedule_rules_digest_v1(src.provider_id);

  -- fixtures: an older open copy o1 holding courses 1 and 2; a newer copy cl, closed; the qualification names cl
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2170 o1 ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, e.captured_at - interval '2 days', coalesce(e.metadata, '{}'::jsonb))
  returning id into o1;
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata, valid_to)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2170 cl ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, now() - interval '1 minute',
          coalesce(e.metadata, '{}'::jsonb) || jsonb_build_object('closed_by', 's2170_test'), now() - interval '30 seconds')
  returning id into cl;
  update catalogue.course_fees set evidence_id = o1 where id in (f[1], f[2]);
  if security.evidence_object_readback_v1(cl) is not null or not security.fee_schedule_copy_form_ok_v1(reg.format, (select mime_type from pipeline.evidence_artifacts where id = cl)) then
    raise exception 'test setup: the closed copy must read back and be in the registration form, so only valid_to can refuse it'; end if;
  select jsonb_agg(jsonb_build_object('course_cricos', code[i], 'title', ttl[i], 'amount', amt[i], 'rules_digest', v_digest,
                                      'quote', code[i] || ' ' || ttl[i] || ' $' || trim_scale(amt[i])::text)) into v_rows from generate_series(1, 2) i;

  -- (1) the closed copy is refused for the refresh
  update pipeline.course_fact_source_qualifications set metadata = metadata || jsonb_build_object('evidence_id', cl, 'sha256', (select content_hash from pipeline.evidence_artifacts where id = cl)) where id = q_id;
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, cl, (select content_hash from pipeline.evidence_artifacts where id = cl), v_ctx, v_rows);
  if r#>>'{evidence_refresh,refused}' is distinct from 'EVIDENCE_CLOSED' or coalesce((r#>>'{evidence_refresh,moved}')::int, -1) <> 0
     or (select count(*) from catalogue.course_fees x where x.id in (f[1], f[2]) and x.evidence_id = o1) <> 2
     or exists (select from pipeline.admin_control_events a where a.action = 'evidence_refresh_v1' and a.detail#>>'{after,evidence_id}' = cl::text) then
    raise exception '(1) a closed copy was chosen by the refresh: %', r; end if;
  out := array_append(out, '1 the refresh refuses a closed copy (EVIDENCE_CLOSED)');

  -- (2) control: an open clone of the same copy moves both rows
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2170 op ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, now() - interval '1 minute', coalesce(e.metadata, '{}'::jsonb))
  returning id into op;
  update pipeline.course_fact_source_qualifications set metadata = metadata || jsonb_build_object('evidence_id', op, 'sha256', (select content_hash from pipeline.evidence_artifacts where id = op)) where id = q_id;
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, op, (select content_hash from pipeline.evidence_artifacts where id = op), v_ctx, v_rows);
  if r#>>'{evidence_refresh,refused}' is not null or (r#>>'{evidence_refresh,moved}')::int is distinct from 2
     or (select count(*) from catalogue.course_fees x where x.id in (f[1], f[2]) and x.evidence_id = op) <> 2 then
    raise exception '(2) the open copy did not move the rows: %', r; end if;
  out := array_append(out, '2 the same copy left open moves the rows');

  -- (3) the repair never chooses a closed copy: work on an older open copy o3; a closed copy cl2 newer than every open copy
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2170 o3 ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, e.captured_at - interval '3 days', coalesce(e.metadata, '{}'::jsonb))
  returning id into o3;
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata, valid_to)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2170 cl2 ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, now() + interval '1 day',
          coalesce(e.metadata, '{}'::jsonb) || jsonb_build_object('closed_by', 's2170_test'), now())
  returning id into cl2;
  select x.id into want from pipeline.evidence_artifacts x
   where (x.entity_id = src.provider_id or x.metadata->>'provider_id' = src.provider_id::text
          or (x.entity_id is null and coalesce(x.metadata->>'provider_id', '') = '' and security.provider_page_host_v1(src.provider_id, x.source_url) = 'own'))
     and x.source_url = reg.url and x.id <> o3 and x.storage_path is not null and x.content_hash ~ '^[0-9a-f]{64}$' and x.valid_to is null
     and security.fee_schedule_copy_form_ok_v1(reg.format, x.mime_type) and security.evidence_object_readback_v1(x.id) is null
   order by x.captured_at desc, x.id limit 1;
  if want is null or want = cl2 then raise exception 'test setup: no open readable copy to re-pair to'; end if;
  insert into pipeline.gap_register (gap_kind, scope_kind, scope_key, provider_id, module, evidence, opened_by, source_key)
  values ('s2170_test', 'university', src.provider_id::text, src.provider_id, 'fees', jsonb_build_object('schedule_key', reg.schedule_key), 's2170_test', 's2170_test:' || gen_random_uuid())
  returning id into gid;
  insert into pipeline.brain_fee_schedule_work (gap_id, provider_id, reporting_year, schedule_key, evidence_id, sha256)
  values (gid, src.provider_id, v_year, reg.schedule_key, o3, (select content_hash from pipeline.evidence_artifacts where id = o3));
  r := security.brain_fee_schedule_step_v1(gid, 'year_context_read');
  select * into w from pipeline.brain_fee_schedule_work where gap_id = gid;
  if w.evidence_id = cl2 or w.evidence_id is distinct from want
     or exists (select from pipeline.admin_control_events a where a.action = 'fee_work_repair_v1' and a.detail#>>'{after,evidence_id}' in (cl::text, cl2::text)) then
    raise exception '(3) the repair chose a closed copy or not the newest open one: % (work copy %, expected %, closed %)', r, w.evidence_id, want, cl2; end if;
  out := array_append(out, '3 the repair passes over a closed copy newer than every open one');

  -- (4) a work row paired with a closed copy re-pairs to the newest open readable copy
  update pipeline.brain_fee_schedule_work set evidence_id = cl, sha256 = (select content_hash from pipeline.evidence_artifacts where id = cl),
         year_context = null, preview = null, registration = null, request_action = null, request_id = null, lost_retry_of = null where gap_id = gid;
  r := security.brain_fee_schedule_step_v1(gid, 'year_context_read');
  select * into w from pipeline.brain_fee_schedule_work where gap_id = gid;
  if w.evidence_id is distinct from want
     or not exists (select from pipeline.admin_control_events a where a.action = 'fee_work_repair_v1' and a.target = gid::text
                      and a.detail#>>'{before,fault}' = 'EVIDENCE_CLOSED' and a.detail#>>'{before,evidence_id}' = cl::text and a.detail#>>'{after,evidence_id}' = want::text) then
    raise exception '(4) a work row on a closed copy did not re-pair: % (work copy %, expected %)', r, w.evidence_id, want; end if;
  out := array_append(out, '4 a work row on a closed copy re-pairs (EVIDENCE_CLOSED)');

  raise exception 'CF-DBTEST-PASSED s2170_closed_copies_never_chosen: % checks: %', cardinality(out), array_to_string(out, '; ');
end $t$;
