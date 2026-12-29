-- Guards: CF-247 s2240 IntakeGate-IdentityStep2 widened (COORD-S1 release 417 §2). Run after the migration, then rolled back.
--   (A) security.intake_read_names_course_v2 exists, owner only, as v1; v1 is unchanged (prosrc md5 c4b3b009);
--   (B) Auckland University of Technology (39301fa8), every active course on its bound copy with a signed fields read: v1 names none of them
--       (before); v2 names exactly those whose stored copy's identity is that one course (after), more than none; none named by v2 whose
--       identity is another course or no course;
--   (C) security.intake_fill_gate_v2 on that university's intake rows: the step 2 condition of before (printed register code equal to the
--       course's own) passes none; after, no row whose evidence's identity is exactly its course holds COURSE_IDENTITY_UNRESOLVED, and every
--       row whose identity is not its course still does (or holds at step 1 or earlier); outcomes counted by reason;
--   (D) Australian National University 096442B and Southern Cross University 022342G: their bound copies state no register code (A14), so v2
--       does not name them and their identity gives no row;
--   (E) the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- The Australian list of rows now named by own code or exact title is the separate rolled-back trial s2240_intake_gate_identity_au_trial_a.sql and _b.sql.
-- Every assertion is null-safe. Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_nz uuid := '39301fa8-bff2-4389-bbcd-32d8415fae04';
  v_n jsonb; v_g jsonb; v_d jsonb; v_vmd5 text; v_bkey text; v_cron bigint; v_bad bigint;
begin
  v_vmd5 := security.pilot_write_validator_md5_v1(); v_bkey := security.d74_build_key_v1();
  select count(*) into v_cron from cron.job where active;

  -- (A)
  if to_regprocedure('security.intake_read_names_course_v2(uuid,text,jsonb,text,uuid)') is null then raise exception 's2240 (A): v2 missing'; end if;
  if (select proacl::text from pg_proc where oid = 'security.intake_read_names_course_v2(uuid,text,jsonb,text,uuid)'::regprocedure)
     is distinct from (select proacl::text from pg_proc where oid = 'security.intake_read_names_course_v1(uuid,text,jsonb,text)'::regprocedure) then
    raise exception 's2240 (A): v2 privileges differ from v1'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_read_names_course_v1(uuid,text,jsonb,text)'::regprocedure) is distinct from 'c4b3b009f9c65587466ccaa122eee4b6' then
    raise exception 's2240 (A): v1 changed'; end if;

  -- (B)
  with b as (
    select g.course_id, c.course_code, c.provider_id, g.evidence_id, g.url,
           (select r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok' and r.route = 'fields_v1' order by r.recorded_at desc limit 1) o
      from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
     where g.status = 'bound' and g.evidence_id is not null and c.provider_id = v_nz),
  x as (select b.*, coalesce(security.intake_read_names_course_v1(course_id, course_code, o, url), false) v1,
               security.intake_read_names_course_v2(course_id, course_code, o, url, evidence_id) v2,
               (select array_agg(s.course_id) from security.course_identity_v2(provider_id, evidence_id) s) idn
          from b where o is not null)
  select jsonb_build_object('read', count(*), 'intake_read', count(*) filter (where o->>'intake_status' = 'read'),
                            'v1', count(*) filter (where v1), 'v2', count(*) filter (where v2),
                            'v2_intake_read', count(*) filter (where v2 and o->>'intake_status' = 'read'),
                            'v2_not_own', count(*) filter (where v2 and idn is distinct from array[course_id]),
                            'own_not_v2', count(*) filter (where not v2 and idn is not distinct from array[course_id]))
    into v_n from x;
  if (v_n->>'v1')::int is distinct from 0 then raise exception 's2240 (B): v1 already names % courses: %', v_n->>'v1', v_n; end if;
  if coalesce((v_n->>'v2')::int, 0) < 1 then raise exception 's2240 (B): v2 names none: %', v_n; end if;
  if (v_n->>'v2_not_own')::int is distinct from 0 or (v_n->>'own_not_v2')::int is distinct from 0 then raise exception 's2240 (B): v2 and identity disagree: %', v_n; end if;

  -- (C)
  with r as (
    select i.id, i.course_id, i.evidence_id, c.course_code, c.provider_id,
           (select array_agg(s.course_id) from security.course_identity_v2(c.provider_id, i.evidence_id) s) idn,
           (select upper(btrim(security.read_register_code_v1(c.provider_id, o.output))) from pipeline.reader_job_item_results o
             where o.evidence_id = i.evidence_id and o.status = 'ok' order by o.recorded_at desc limit 1) printed,
           upper(security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(c.provider_id))) cal
      from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
     where c.provider_id = v_nz and i.status = 'active' and i.evidence_id is not null),
  q as (select r.*, security.intake_fill_gate_v2(r.id, '{}'::text[], null, null, false, '{}'::text[], null) ->> 'hold' h from r)
  select jsonb_build_object('rows', count(*),
                            'before_step2_pass', count(*) filter (where printed is not distinct from upper(course_code)),
                            'own_identity', count(*) filter (where idn is not distinct from array[course_id]),
                            'own_identity_unresolved', count(*) filter (where idn is not distinct from array[course_id] and h = 'COURSE_IDENTITY_UNRESOLVED'),
                            'other_past_step2', count(*) filter (where idn is distinct from array[course_id] and printed is distinct from upper(course_code)
                                                                   and h is distinct from 'COURSE_IDENTITY_UNRESOLVED'
                                                                   and h is distinct from 'INTAKE_EVIDENCE_NOT_READ' and h is distinct from cal),
                            'by_reason', (select jsonb_object_agg(coalesce(hh, 'apply'), n) from (select h hh, count(*) n from q group by h) z))
    into v_g from q;
  if (v_g->>'before_step2_pass')::int is distinct from 0 then raise exception 's2240 (C): a printed code already passed step 2: %', v_g; end if;
  if (v_g->>'own_identity_unresolved')::int is distinct from 0 then raise exception 's2240 (C): a row proved by identity still holds at step 2: %', v_g; end if;
  if (v_g->>'other_past_step2')::int is distinct from 0 then raise exception 's2240 (C): a row with no own identity got past step 2: %', v_g; end if;

  -- (D)
  select jsonb_agg(jsonb_build_object('code', c.course_code, 'v2', security.intake_read_names_course_v2(c.id, c.course_code, o.output, g.url, g.evidence_id),
                                      'identity_rows', (select count(*) from security.course_identity_v2(c.provider_id, g.evidence_id))))
    into v_d
    from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null
    left join lateral (select r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok' and r.route = 'fields_v1' order by r.recorded_at desc limit 1) o on true
   where c.course_code in ('096442B', '022342G') and c.lifecycle_status = 'active';
  if jsonb_array_length(coalesce(v_d, '[]'::jsonb)) is distinct from 2 then raise exception 's2240 (D): cases not found: %', v_d; end if;
  select count(*) into v_bad from jsonb_array_elements(v_d) e where (e->>'v2')::boolean is distinct from false or (e->>'identity_rows')::int is distinct from 0;
  if v_bad is distinct from 0::bigint then raise exception 's2240 (D): a page stating no register code was named: %', v_d; end if;

  -- (E)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2240 (E): the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2240 (E): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) is distinct from v_cron then raise exception 's2240 (E): the active jobs moved'; end if;

  raise exception 'CF-DBTEST-PASSED s2240 (A) to (E): reads %; gate %; named cases %', v_n, v_g, v_d;
end $t$;
