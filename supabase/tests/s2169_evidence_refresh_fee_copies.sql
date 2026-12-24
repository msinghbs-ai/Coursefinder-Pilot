-- CF-247 s2169 Engine-EvidenceRefresh (COORD-S1 release 159 item 3, release 158 item 4): a course fee row and a fee work row follow a newer readable
-- stored copy of the same registered address, rolled back. The registration, its qualified stored copy and three of its courses are picked at run
-- time from live rows; the older and newer copies are clones of that copy made inside the transaction the runner rolls back. No university, address,
-- course code, amount or year is written here.
--   (1) equal value moves the evidence: two courses whose fee of the year is held from an older copy of the address, read again from the newer copy
--       with the same amount, keep their value; their evidence_id moves to the newer copy, each with one evidence_refresh_v1 receipt (no fill).
--   (2) a changed value still goes through the normal write: a course printed with another amount keeps its row and its older copy, no receipt.
--   (3) links follow and the replaced copy is closed: the newer copy is linked to the moved courses; the older copy left backing nothing is closed
--       (valid_to, superseded_by), the one still backing the changed course stays open.
--   (4) a copy with no stored object is refused (EVIDENCE_OBJECT_MISSING); (5) a copy in another form is refused (EVIDENCE_FORM_NOT_REGISTERED).
--   (6) pairing follows: a fee work row paired with the copy with no stored object re-pairs, at the year read, to the newest readable copy of the
--       address in the registration's form (fee_work_repair_v1), and the copy it hands the worker reads back.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  reg pipeline.fee_schedule_registrations; src pipeline.sources; q_id uuid; e pipeline.evidence_artifacts;
  v_year int; v_ctx text; v_basis text; v_digest text; s record;
  c uuid[]; f uuid[]; amt numeric[]; code text[]; ttl text[];
  o1 uuid; o2 uuid; nx uuid; nf uuid; gid bigint; ev0 bigint; v_rows jsonb; r jsonb; w pipeline.brain_fee_schedule_work; want uuid; n int;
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

  -- fixtures: two older copies of the address (o1 for the two equal courses, o2 for the changed one); the fee rows are moved onto them
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2169 o1 ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, e.captured_at - interval '2 days', coalesce(e.metadata, '{}'::jsonb))
  returning id into o1;
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2169 o2 ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, e.captured_at - interval '2 days', coalesce(e.metadata, '{}'::jsonb))
  returning id into o2;
  update catalogue.course_fees set evidence_id = o1 where id in (f[1], f[2]);
  update catalogue.course_fees set evidence_id = o2 where id = f[3];
  if (select count(*) from catalogue.course_fees where id = any (f) and evidence_id in (o1, o2)) <> 3 then raise exception 'test setup: the fee rows did not move onto the older copies'; end if;

  -- (1, 2) read the list again from the qualified copy: courses 1 and 2 at their amount, course 3 at another amount
  select jsonb_agg(jsonb_build_object('course_cricos', code[i], 'title', ttl[i], 'amount', a, 'rules_digest', v_digest,
                                      'quote', code[i] || ' ' || ttl[i] || ' $' || trim_scale(a)::text))
    into v_rows from (select i, case when i = 3 then amt[i] + 1 else amt[i] end a from generate_series(1, 3) i) z;
  select coalesce(max(a.id), 0) into ev0 from pipeline.admin_control_events a;
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, e.id, e.content_hash, v_ctx, v_rows);
  if r->>'reason' is distinct from 'NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS' then raise exception '(1) the read was refused before the refresh: %', r; end if;
  if (r#>>'{evidence_refresh,moved}')::int is distinct from 2 then raise exception '(1) % rows moved, expected 2: %', r#>>'{evidence_refresh,moved}', r; end if;
  if (select count(*) from catalogue.course_fees x where x.id in (f[1], f[2]) and x.evidence_id = e.id and x.status = 'active') <> 2
     or exists (select from catalogue.course_fees x where x.id = any (f) and x.amount is distinct from amt[array_position(f, x.id)]) then
    raise exception '(1) equal value: evidence not moved or a value changed'; end if;
  if (select count(*) from pipeline.admin_control_events a where a.action = 'evidence_refresh_v1' and a.target in (f[1]::text, f[2]::text)
        and a.detail->>'fill' = 'false' and a.detail#>>'{before,evidence_id}' = o1::text and a.detail#>>'{after,evidence_id}' = e.id::text) <> 2
     or exists (select from pipeline.admin_control_events a where a.action = 'pilot_write_v1' and a.target = any (array[f[1]::text, f[2]::text, f[3]::text])
                  and a.id > ev0) then
    raise exception '(1) receipts: one evidence_refresh_v1 per moved row and no fill expected'; end if;
  out := array_append(out, '1 equal value moves the evidence');
  if (select x.evidence_id from catalogue.course_fees x where x.id = f[3]) is distinct from o2
     or exists (select from pipeline.admin_control_events a where a.action = 'evidence_refresh_v1' and a.target = f[3]::text) then
    raise exception '(2) a changed value moved the evidence'; end if;
  out := array_append(out, '2 changed value stays with the normal write');

  -- (3) links follow; the copy left backing nothing is closed, the one still backing a row stays open
  if (select count(*) from pipeline.evidence_entity_links l where l.evidence_id = e.id and l.entity_id in (c[1], c[2])) < 2
     or exists (select from pipeline.evidence_entity_links l where l.evidence_id = o1) then
    raise exception '(3) the evidence links did not follow'; end if;
  if (select x.valid_to is null or x.metadata->>'superseded_by' is distinct from e.id::text from pipeline.evidence_artifacts x where x.id = o1)
     or (select x.valid_to is not null from pipeline.evidence_artifacts x where x.id = o2) or (r#>>'{evidence_refresh,closed}')::int is distinct from 1 then
    raise exception '(3) closing: o1 closed and o2 open expected'; end if;
  out := array_append(out, '3 links follow and the replaced copy is closed');

  -- (4) a newer copy with no stored object, (5) a newer copy in another form: refused, nothing moved
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path || '.s2169-no-object', encode(sha256(convert_to('s2169 nx ' || gen_random_uuid(), 'UTF8')), 'hex'), e.mime_type, now(), coalesce(e.metadata, '{}'::jsonb))
  returning id into nx;
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, encode(sha256(convert_to('s2169 nf ' || gen_random_uuid(), 'UTF8')), 'hex'), 'text/markdown', now(), coalesce(e.metadata, '{}'::jsonb))
  returning id into nf;
  update catalogue.course_fees set evidence_id = o1 where id = f[1];
  if security.evidence_object_readback_v1(nx) is distinct from 'EVIDENCE_OBJECT_MISSING' then raise exception '(4) read-back of a copy with no object'; end if;
  update pipeline.course_fact_source_qualifications set metadata = metadata || jsonb_build_object('evidence_id', nx, 'sha256', (select content_hash from pipeline.evidence_artifacts where id = nx)) where id = q_id;
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, nx, (select content_hash from pipeline.evidence_artifacts where id = nx), v_ctx, v_rows);
  if r#>>'{evidence_refresh,refused}' is distinct from 'EVIDENCE_OBJECT_MISSING' or (r#>>'{evidence_refresh,moved}')::int <> 0
     or (select x.evidence_id from catalogue.course_fees x where x.id = f[1]) is distinct from o1 then
    raise exception '(4) a copy with no stored object was not refused: %', r; end if;
  out := array_append(out, '4 a copy with no stored object is refused');
  update pipeline.course_fact_source_qualifications set metadata = metadata || jsonb_build_object('evidence_id', nf, 'sha256', (select content_hash from pipeline.evidence_artifacts where id = nf)) where id = q_id;
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, nf, (select content_hash from pipeline.evidence_artifacts where id = nf), v_ctx, v_rows);
  if r#>>'{evidence_refresh,refused}' is distinct from 'EVIDENCE_FORM_NOT_REGISTERED' or (r#>>'{evidence_refresh,moved}')::int <> 0
     or (select x.evidence_id from catalogue.course_fees x where x.id = f[1]) is distinct from o1 then
    raise exception '(5) a copy in another form was not refused: %', r; end if;
  out := array_append(out, '5 a copy in another form is refused');

  -- (6) a fee work row paired with the copy with no stored object re-pairs at the year read to the newest readable copy in the registration's form
  select x.id into want from pipeline.evidence_artifacts x
   where (x.entity_id = src.provider_id or x.metadata->>'provider_id' = src.provider_id::text
          or (x.entity_id is null and coalesce(x.metadata->>'provider_id', '') = '' and security.provider_page_host_v1(src.provider_id, x.source_url) = 'own'))
     and x.source_url = reg.url and x.id <> nx and x.storage_path is not null and x.content_hash ~ '^[0-9a-f]{64}$'
     and security.fee_schedule_copy_form_ok_v1(reg.format, x.mime_type) and security.evidence_object_readback_v1(x.id) is null
   order by x.captured_at desc, x.id limit 1;
  insert into pipeline.gap_register (gap_kind, scope_kind, scope_key, provider_id, module, evidence, opened_by, source_key)
  values ('s2169_test', 'university', src.provider_id::text, src.provider_id, 'fees', jsonb_build_object('schedule_key', reg.schedule_key), 's2169_test', 's2169_test:' || gen_random_uuid())
  returning id into gid;
  insert into pipeline.brain_fee_schedule_work (gap_id, provider_id, reporting_year, schedule_key, evidence_id, sha256)
  values (gid, src.provider_id, v_year, reg.schedule_key, nx, (select content_hash from pipeline.evidence_artifacts where id = nx));
  r := security.brain_fee_schedule_step_v1(gid, 'year_context_read');
  select * into w from pipeline.brain_fee_schedule_work where gap_id = gid;
  if w.evidence_id is distinct from want or w.evidence_id = nx or security.evidence_object_readback_v1(w.evidence_id) is not null
     or not exists (select from pipeline.admin_control_events a where a.action = 'fee_work_repair_v1' and a.target = gid::text
                      and a.detail#>>'{before,fault}' = 'EVIDENCE_OBJECT_MISSING' and a.detail#>>'{after,evidence_id}' = want::text)
     or r->>'reason' is distinct from 'RETAINED_SCHEDULE_REQUESTED' then
    raise exception '(6) the work row did not re-pair: % (work copy %, expected %)', r, w.evidence_id, want; end if;
  out := array_append(out, '6 the work row re-pairs to the newest readable copy');

  raise exception 'CF-DBTEST-PASSED s2169_evidence_refresh_fee_copies: % checks: %', cardinality(out), array_to_string(out, '; ');
end $t$;
