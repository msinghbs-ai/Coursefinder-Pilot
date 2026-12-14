-- CF-247 s1957: UniPIM v7.4 Admission Completion (Platform Admin, 15 Dec 2026 02:11 AEDT, approved by name):
--   Engine-BuildKeyStableIdentity, Engine-TransientWriteRetry, Engine-RestoreMissingAdmitted, Engine-IntakePresenceByStart.
--   Ships in the same release as s1956 (Engine-AdmissionSingleQueue RC1).
-- 1. Engine-BuildKeyStableIdentity: security.d74_build_key_v1 returns the declared build identity (pipeline.d74_build_identity), captured here
--    from the live computed key before any body changes, so a writer-only change no longer re-judges every job. Evidence, page proofs, reader rules,
--    calendars, mappings and settings still re-judge through their own keys (unchanged). security.d74_build_drift_v1 lists every security.d74_*
--    body that differs from the declared manifest; security.d74_build_declare_v1(reason, rejudge) records a new manifest and, with rejudge, a new key.
-- 2. Engine-TransientWriteRetry: native_fee_admit_v1 returns the SQLSTATE of a refused row. A lock wait, time-out, deadlock, serialisation or
--    connection-limit failure becomes WRITE_TRANSIENT_RETRY (not the permanent NATIVE_FEE_ROW_REFUSED), is offered again after a back-off and is
--    held WRITE_TRANSIENT_AFTER_RETRIES after admit.transient_retry_max tries.
-- 3. Engine-RestoreMissingAdmitted (fees): when the international fee for the year is missing and the engine's own row for that key
--    (upper(course_code):d74:year) is superseded, the proof is judged again from its stored page and the same row is made active again.
--    Never restored: a withdrawn (inactive) or unverified fee for the course and year, a hard-deleted row (nothing to restore), a course whose last
--    fee change was a delete, or a manual lock (the existing triggers). Intakes are not restored (an inactive intake is a deliberate date change).
-- 4. Engine-IntakePresenceByStart: a dated intake proof is missing unless the same start date is held; the intake writer treats a row as already
--    filled only when the same start (or the same intake with another date) is held, so an additional intake is admitted and existing dates stay.
--    A calendar-default row never adds to a course that already holds dated intakes.
-- 5. Engine-AdmissionSingleQueue (NO_WRITER_ROW): a settlement measures an intake key's current row on the writer's own proof source
--    (security.admit_intake_writer_rows_v1, as security.d74_intake_proofs_pick_v1), and a key held NO_WRITER_ROW is offered once more.
-- No catalogue value, consumer object, job, page proof key or spend changes. Writers are not in the page-proof walks; the D74 build key is unchanged.
-- Replaces: security.d74_build_key_v1 (computed body kept as security.d74_build_computed_v1)
-- Replaces (in place, guarded): security.admit_no_decision_settle_v1 missing-value test (row-level for dated intakes); security.native_fee_admit_v1 refusal result; security.d74_fee_batch_v1 pick, request filter and outcome map;
--   security.d74_intake_batch_v1 already-filled test; security.d74_write_refusal_reasons_v1 list; security.admit_ready_tick_v1 steps 2, 3 and 5a
-- Retires: the whole-function build key as the job identity (kept as the computed fallback); the course-level intake already-filled test
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure;
  -- the s1956 body (this release); the s1955 body is accepted too so the rolled-back gate, which runs each new file alone on live, exercises this file
  if v is distinct from 'cb011bd88c0c9d7cb66518d5915ce6ae' and v is distinct from '31ccb6466b359f578ca6d178d0321c76' then
    raise exception 's1957: security.admit_ready_tick_v1 is not the reviewed s1956 or s1955 body (%)', v;
  end if;
  perform set_config('s1957.tick_base', case when v = '31ccb6466b359f578ca6d178d0321c76' then 's1955' else 's1956' end, true);
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.d74_build_key_v1()'::regprocedure;
  if v is distinct from '9bc8fd2d0d5a16c7767c65b1a806deb0' then raise exception 's1957: security.d74_build_key_v1 is not the reviewed body (%)', v; end if;
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure;
  if v is distinct from '59a0e4679de6f0335a544dd193831b88' then raise exception 's1957: security.native_fee_admit_v1 is not the reviewed body (%)', v; end if;
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.d74_fee_batch_v1'::regproc;
  if v is distinct from 'f7f660de255192861a054edf79935f84' then raise exception 's1957: security.d74_fee_batch_v1 is not the reviewed body (%)', v; end if;
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.d74_intake_batch_v1'::regproc;
  if v is distinct from 'f6dca7db689dabbca2184e6ce6dbc658' then raise exception 's1957: security.d74_intake_batch_v1 is not the reviewed body (%)', v; end if;
  perform set_config('s1957.build_key', security.d74_build_key_v1(), true);
end $guard$;

-- 1. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'admit.transient_retry_max', 'Admission: tries for a transient write failure', 'How many times a fee row refused by a lock wait, time-out, deadlock or connection limit is offered again before it is held WRITE_TRANSIENT_AFTER_RETRIES.',
  'number', to_jsonb(3), 1, 10, 'tries', 4050, 'D74 checks', 'security.admit_transient_reason_v1 (s1957)', 'CF-247 s1957 Engine-TransientWriteRetry (Platform Admin, 15 Dec 2026)'),
 ('pipeline', 'admit.transient_retry_backoff_seconds', 'Admission: wait before a transient retry', 'Seconds before a row refused by a transient database failure is offered to the writer again.',
  'number', to_jsonb(60), 10, 3600, 'seconds', 4051, 'D74 checks', 'security.admit_row_rewrite_due_v1, security.admit_ready_tick_v1 (s1957)', 'CF-247 s1957 Engine-TransientWriteRetry (Platform Admin, 15 Dec 2026)'),
 ('pipeline', 'admit.restore_max_offers', 'Admission: offers to restore a missing admitted value', 'How many times a written key, or one held ADMITTED_VALUE_MISSING, is offered again to restore the engine''s own superseded value.',
  'number', to_jsonb(2), 0, 10, 'offers', 4052, 'D74 checks', 'security.admit_ready_tick_v1 (s1957)', 'CF-247 s1957 Engine-RestoreMissingAdmitted (Platform Admin, 15 Dec 2026)'),
 ('pipeline', 'admit.presence_wake_per_run', 'Admission: intake keys offered again per run', 'Most dated intake keys, parked or settled already filled while their own start date is not held, offered once more in one run (Engine-IntakePresenceByStart).',
  'number', to_jsonb(50), 0, 1000, 'keys', 4054, 'D74 checks', 'security.admit_ready_tick_v1 (s1957)', 'CF-247 s1957 Engine-IntakePresenceByStart (Platform Admin, 15 Dec 2026)'),
 ('pipeline', 'admit.row_recheck_per_run', 'Admission: NO_WRITER_ROW keys offered again per run', 'Most keys held NO_WRITER_ROW offered once more in one run, now measured on the writer''s own proof source.',
  'number', to_jsonb(50), 0, 1000, 'keys', 4055, 'D74 checks', 'security.admit_ready_tick_v1 (s1957)', 'CF-247 s1957 Engine-AdmissionSingleQueue (Platform Admin, 15 Dec 2026)'),
 ('pipeline', 'admit.restore_wake_per_run', 'Admission: restore offers per run', 'Most keys checked in one run for a missing admitted value or receipt: offered again for restoration, or held ADMITTED_VALUE_REMOVED or RECEIPT_MISSING.',
  'number', to_jsonb(50), 0, 1000, 'keys', 4053, 'D74 checks', 'security.admit_ready_tick_v1 (s1957)', 'CF-247 s1957 Engine-RestoreMissingAdmitted (Platform Admin, 15 Dec 2026)')
on conflict do nothing;

-- 2. Engine-BuildKeyStableIdentity
create table if not exists pipeline.d74_build_identity (
  id bigint generated always as identity primary key,
  build_key text not null,
  manifest jsonb not null,
  reason text not null check (length(btrim(reason)) >= 8),
  rejudged boolean not null default false,
  declared_by text not null default current_user,
  declared_at timestamptz not null default now(),
  active boolean not null default true);
create unique index if not exists d74_build_identity_one_active on pipeline.d74_build_identity ((true)) where active;
comment on table pipeline.d74_build_identity is 'CF-247 s1957 Engine-BuildKeyStableIdentity: the declared D74 build key (one active row) and the manifest of security.d74_* bodies it was declared for. security.d74_build_key_v1 returns it; security.d74_build_drift_v1 lists bodies that differ; security.d74_build_declare_v1 records a new one.';
revoke all on table pipeline.d74_build_identity from public, anon, authenticated;
grant select on table pipeline.d74_build_identity to service_role;

-- the computed key exactly as before (the fallback when nothing is declared)
create or replace function security.d74_build_computed_v1()
returns text language sql stable security definer set search_path = '' as $fn$
  select md5(coalesce(string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname, p.oid), '') || '|' || coalesce(security.pilot_write_validator_md5_v1(), '-'))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname like 'd74\_%'
$fn$;
comment on function security.d74_build_computed_v1() is 'CF-247 s1957: the D74 build key computed from every security.d74_* body and the validator (the pre-s1957 security.d74_build_key_v1 body).';

create or replace function security.d74_build_manifest_v1()
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select coalesce(jsonb_object_agg(p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')', md5(p.prosrc)), '{}'::jsonb)
         || jsonb_build_object('#validator', coalesce(security.pilot_write_validator_md5_v1(), '-'))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname like 'd74\_%'
$fn$;

create or replace function security.d74_build_drift_v1()
returns table (fn text, change text) language sql stable security definer set search_path = '' as $fn$
  with d as (select manifest from pipeline.d74_build_identity where active), c as (select security.d74_build_manifest_v1() m)
  select k, case when d.manifest ? k and c.m ? k then 'changed' when c.m ? k then 'added' else 'removed' end
    from d, c, lateral (select jsonb_object_keys(d.manifest) k union select jsonb_object_keys(c.m)) ks
   where (d.manifest -> k) is distinct from (c.m -> k)
   order by 1
$fn$;
comment on function security.d74_build_drift_v1() is 'CF-247 s1957: security.d74_* bodies (and the validator) that differ from the declared build manifest. Empty after a release that declares its bodies.';

create or replace function security.d74_build_declare_v1(p_reason text, p_rejudge boolean)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_old text; v_new text;
begin
  if p_reason is null or length(btrim(p_reason)) < 8 then raise exception 'INVALID_INPUT: a reason is required'; end if;
  select build_key into v_old from pipeline.d74_build_identity where active for update;
  v_new := case when p_rejudge or v_old is null then security.d74_build_computed_v1() else v_old end;
  update pipeline.d74_build_identity set active = false where active;
  insert into pipeline.d74_build_identity (build_key, manifest, reason, rejudged) values (v_new, security.d74_build_manifest_v1(), btrim(p_reason), v_new is distinct from v_old);
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('d74', 'build_identity_declared_v1', v_new, jsonb_build_object('previous', v_old, 'rejudge', v_new is distinct from v_old, 'reason', btrim(p_reason)));
  return jsonb_build_object('build_key', v_new, 'previous', v_old, 'rejudge', v_new is distinct from v_old);
end $fn$;
comment on function security.d74_build_declare_v1(text, boolean) is 'CF-247 s1957: records the current security.d74_* manifest as declared. rejudge true sets a new build key (every job is judged again); false keeps the key.';

insert into pipeline.d74_build_identity (build_key, manifest, reason)
select current_setting('s1957.build_key'), security.d74_build_manifest_v1(), 's1957 release: build identity declared from the live computed key'
 where not exists (select from pipeline.d74_build_identity where active);

create or replace function security.d74_build_key_v1()
returns text language sql stable security definer set search_path = '' as $fn$
  -- CF-247 s1957 Engine-BuildKeyStableIdentity: the declared build key; the computed key only when none is declared
  select coalesce((select d.build_key from pipeline.d74_build_identity d where d.active), security.d74_build_computed_v1())
$fn$;

revoke all on function security.d74_build_computed_v1() from public, anon, authenticated;
revoke all on function security.d74_build_manifest_v1() from public, anon, authenticated;
revoke all on function security.d74_build_drift_v1() from public, anon, authenticated;
revoke all on function security.d74_build_declare_v1(text, boolean) from public, anon, authenticated, service_role;
grant execute on function security.d74_build_drift_v1() to service_role;

-- 3. helpers (Engine-TransientWriteRetry, Engine-RestoreMissingAdmitted, Engine-IntakePresenceByStart)
create or replace function security.admit_write_transient_v1(p_sqlstate text)
returns boolean language sql immutable set search_path = '' as $fn$
  -- fixed: the SQLSTATEs of a write that can succeed unchanged when tried again (serialisation, deadlock, lock wait, statement time-out, connection limit)
  select coalesce(p_sqlstate = any (array['40001', '40P01', '55P03', '57014', '53300']), false)
$fn$;

create or replace function security.admit_transient_reason_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint)
returns text language sql stable security definer set search_path = '' as $fn$
  select case when (select count(*) from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                     where b.provider_id = p_provider and b.job_id = p_job and b.field = p_field and b.reporting_year = p_year
                       and (d.evidence_id, d.row_number) = (p_evidence, p_row) and d.reason = 'WRITE_TRANSIENT_RETRY') + 1
                   >= greatest(1, security.pipeline_num_v1('admit.transient_retry_max', 3)::integer)
              then 'WRITE_TRANSIENT_AFTER_RETRIES' else 'WRITE_TRANSIENT_RETRY' end
$fn$;

create or replace function security.admit_fee_restorable_v1(p_course uuid, p_year integer)
returns boolean language sql stable security definer set search_path = '' as $fn$
  -- the international fee for the year is missing, the engine's own row for that key is superseded, and nothing says the value was withdrawn,
  -- left unverified or deleted on purpose
  select security.admit_course_lacks_v1(p_course, 'fees', p_year)
     and exists (select from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
                  where f.course_id = p_course and f.fee_year = p_year and f.status = 'superseded'
                    and f.source_fee_key = upper(c.course_code) || ':d74:' || p_year)
     and not exists (select from catalogue.course_fees f where f.course_id = p_course and f.fee_year = p_year and f.audience = 'international'
                       and f.status in ('inactive', 'unverified'))
     and not exists (select from pipeline.entity_completeness e where e.entity_type = 'course' and e.entity_id = p_course and e.domain = 'fees'
                       and e.last_event_ref like 'course\_fees:DELETE:%')
$fn$;

create or replace function security.admit_row_rewrite_due_v1(p_provider uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint, p_course uuid)
returns boolean language sql stable security definer set search_path = '' as $fn$
  select exists (select from pipeline.d74_row_judgements j
                  where (j.provider_id, j.field, j.reporting_year, j.evidence_id, j.row_number) = (p_provider, p_field, p_year, p_evidence, p_row)
                    and j.reason = 'WRITE_TRANSIENT_RETRY'  -- not again in the same pass: after the same wait the tick gives (next_at); tries counted by security.admit_transient_reason_v1
                    and j.judged_at <= now() - make_interval(secs => security.pipeline_num_v1('admit.transient_retry_backoff_seconds', 60)::integer))
      or (p_field = 'fees' and p_course is not null
          and coalesce((select j.reason in ('ADMITTED', 'FIELD_ALREADY_FILLED') from pipeline.d74_row_judgements j
                         where (j.provider_id, j.field, j.reporting_year, j.evidence_id, j.row_number) = (p_provider, p_field, p_year, p_evidence, p_row)), true)
          and security.admit_fee_restorable_v1(p_course, p_year))
$fn$;

create or replace function security.admit_intake_held_v1(p_course uuid, p_year integer, p_campus uuid, p_label text, p_start date)
returns boolean language sql stable security definer set search_path = '' as $fn$
  -- the same intake is held: the same start (same campus, or a campus not known on either side), or the same campus with the same label or month
  -- and another date (a date change, judged by on_filled). An intake with another start is an additional intake.
  select exists (select from catalogue.course_intakes i where i.course_id = p_course and i.intake_year = p_year and i.status = 'active' and i.start_date is not null
                   and (i.start_date = p_start and (i.campus_id is null or p_campus is null or i.campus_id = p_campus)
                        or i.campus_id is not distinct from p_campus
                           and (lower(btrim(i.intake_label)) = lower(btrim(coalesce(p_label, ''))) or date_trunc('month', i.start_date) = date_trunc('month', p_start))))
$fn$;

create or replace function security.admit_intake_calendar_row_v1(p_provider uuid, p_year integer, p_start date, p_quote text)
returns boolean language sql stable security definer set search_path = '' as $fn$
  -- a row the approved calendar supplies by default (the page printed no date): it never adds to a course that already holds dated intakes
  select exists (select from jsonb_array_elements(security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider, 'intakes'), p_year, '{}'::jsonb)) f
                  where f->>'date' = p_start::text and f->>'quote' is not distinct from p_quote)
$fn$;

create or replace function security.admit_intake_rewrite_due_v1(p_provider uuid, p_job uuid, p_year integer, p_evidence uuid, p_row bigint, p_course uuid,
                                                                 p_campus uuid, p_label text, p_start date, p_quote text)
returns boolean language plpgsql stable security definer set search_path = '' as $fn$
declare v_scope text := nullif(current_setting('admit.scope', true), '');
begin
  -- a dated row judged FIELD_ALREADY_FILLED while another intake of the course was held is judged again when its own start is not held
  -- (an additional intake); a fast-path run keeps to its own claimed proofs, as security.admit_row_take_v1
  if p_start is null or p_course is null then return false; end if;
  if v_scope is not null and not exists (select from pipeline.admit_ready_items i where i.run_id = v_scope::bigint and i.job_id = p_job and i.field = 'intakes'
                                           and (i.evidence_id = p_evidence or i.course_id = p_course)) then
    return false;
  end if;
  return exists (select from pipeline.d74_row_judgements j
                  where (j.provider_id, j.field, j.reporting_year, j.evidence_id, j.row_number) = (p_provider, 'intakes', p_year, p_evidence, p_row)
                    and j.reason = 'FIELD_ALREADY_FILLED')
     and not security.admit_intake_held_v1(p_course, p_year, p_campus, p_label, p_start)
     and not security.admit_intake_calendar_row_v1(p_provider, p_year, p_start, p_quote);
end $fn$;

create or replace function security.admit_intake_writer_rows_v1(p_provider uuid, p_job uuid, p_year integer)
returns table (evidence_id uuid, row_number bigint, course_id uuid, reason text) language plpgsql stable security definer set search_path = '' as $fn$
declare cp uuid[];
begin
  -- the intake rows the writer itself reads (the same source choice as security.d74_intake_proofs_pick_v1), so a settlement measures the
  -- writer's current row and not another proof source (the 38 NO_WRITER_ROW keys of 14 Dec 2026 were measured on the database proofs while
  -- their jobs are proved from container candidates)
  if security.d74_proof_source_v1(p_provider, p_job, 'intakes', p_year) = 'candidates' then
    return query select v.evidence_id, v.row_number, v.course_id, v.reason from security.d74_intake_proofs_from_candidates_v1(p_provider, p_job, p_year) v;
    return;
  end if;
  cp := security.d74_container_pages_v1(p_provider, p_job, 'intakes', p_year);
  if cardinality(cp) > 0 then
    return query select v.evidence_id, v.row_number, v.course_id, v.reason from security.d74_intake_proofs_from_candidates_v1(p_provider, p_job, p_year) v where v.evidence_id = any (cp);
  end if;
  if security.d74_proof_ready_v1(p_provider, p_job, 'intakes', p_year) then
    return query select v.evidence_id, v.row_number, v.course_id, v.reason from security.d74_proof_rows_intakes_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  else
    return query select v.evidence_id, v.row_number, v.course_id, v.reason from security.d74_intake_proofs_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));
  end if;
end $fn$;

create or replace function security.admit_key_missing_v1(p_course uuid, p_field text, p_year integer, p_source text, p_source_row bigint)
returns boolean language sql stable security definer set search_path = '' as $fn$
  -- tick step 3: a dated intake proof is missing unless its own start date is held; every other key as security.admit_field_missing_v1
  select case when p_field = 'intakes' and p_source = 'proved_row'
               and exists (select from pipeline.d74_proved_rows r where r.id = p_source_row and r.value->>'kind' = 'dated' and pg_input_is_valid(r.value->>'date', 'date'))
              then security.admit_field_missing_v1(p_course, p_field, p_year)
                   or exists (select from catalogue.courses c where c.id = p_course and c.lifecycle_status = 'active' and c.open_to_international is true)
                      and not exists (select from catalogue.course_intakes i join pipeline.d74_proved_rows r on r.id = p_source_row
                                       where i.course_id = p_course and i.intake_year = p_year and i.status = 'active' and i.start_date = (r.value->>'date')::date)
              else security.admit_field_missing_v1(p_course, p_field, p_year) end
$fn$;

do $grants$
declare f text;
begin
  foreach f in array array['security.admit_write_transient_v1(text)', 'security.admit_transient_reason_v1(uuid,uuid,text,integer,uuid,bigint)',
    'security.admit_fee_restorable_v1(uuid,integer)', 'security.admit_row_rewrite_due_v1(uuid,text,integer,uuid,bigint,uuid)',
    'security.admit_intake_held_v1(uuid,integer,uuid,text,date)', 'security.admit_intake_calendar_row_v1(uuid,integer,date,text)',
    'security.admit_key_missing_v1(uuid,text,integer,text,bigint)', 'security.admit_intake_writer_rows_v1(uuid,uuid,integer)', 'security.admit_intake_rewrite_due_v1(uuid,uuid,integer,uuid,bigint,uuid,uuid,text,date,text)'] loop
    execute format('revoke all on function %s from public, anon, authenticated, service_role', f);
  end loop;
end $grants$;

-- 4. guarded in-place edits (each anchor found exactly once)
create or replace function pg_temp.s1957_edit(p_fn regprocedure, p_pairs text[])
returns void language plpgsql as $fn$
declare d text := pg_get_functiondef(p_fn); i integer;
begin
  for i in 1 .. array_length(p_pairs, 1) / 2 loop
    if (length(d) - length(replace(d, p_pairs[2*i-1], ''))) / length(p_pairs[2*i-1]) <> 1 then
      raise exception 's1957: anchor % of % not found exactly once', i, p_fn;
    end if;
    d := replace(d, p_pairs[2*i-1], p_pairs[2*i]);
  end loop;
  execute d;
end $fn$;

-- 4a. native_fee_admit_v1: a refused row carries its SQLSTATE
select pg_temp.s1957_edit('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure, array[
  $a$v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200));$a$,
  $b$v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200), 'sqlstate', sqlstate);  -- s1957 Engine-TransientWriteRetry$b$]);

-- 4b. d74_fee_batch_v1: re-pick transient and restorable rows; the engine's own superseded row no longer blocks its restoration; transient outcome
select pg_temp.s1957_edit((select oid from pg_proc where oid = 'security.d74_fee_batch_v1'::regproc)::regprocedure, array[
  $a$or security.d74_row_retry_due_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or$a$,
  $b$or security.d74_row_retry_due_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or security.admit_row_rewrite_due_v1(p_provider,'fees',p_year,p.evidence_id,p.row_number,p.course_id) or$b$,
  $a$or f.source_id=source and f.source_fee_key=upper(c.course_code)||':d74:'||p_year));$a$,
  $b$or f.source_id=source and f.source_fee_key=upper(c.course_code)||':d74:'||p_year
            and not (f.status='superseded' and security.admit_fee_restorable_v1(p.course_id,p_year))));  -- s1957: the engine's own superseded row is restored$b$,
  $a$when writer_row->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'$a$,
  $b$when writer_row->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        when writer_row->>'outcome'='failed' and security.admit_write_transient_v1(writer_row->>'sqlstate')
          then security.admit_transient_reason_v1(p_provider,p_job,'fees',p_year,item.evidence_id,item.row_number)  -- s1957$b$,
  $a$'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,$a$,
  $b$'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,
            'restored',(select rf.created_at<now() from catalogue.course_fees rf where rf.id=(writer_row->>'fee_id')::uuid),  -- s1957$b$]);

-- 4c. d74_intake_batch_v1: already filled only when the same intake is held; an additional dated intake is written
select pg_temp.s1957_edit((select oid from pg_proc where oid = 'security.d74_intake_batch_v1'::regproc)::regprocedure, array[
  $a$      where security.admit_row_take_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote)$a$,
  $b$      where security.admit_intake_rewrite_due_v1(p_provider,p_job,p_year,v.evidence_id,v.row_number,v.course_id,v.campus_id,v.intake_label,v.start_date,v.quote) or  -- s1957: an additional intake
        security.admit_row_take_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote)$b$,
  $a$array_agg(distinct x.course_id) filter(where x.reason in ('ROW_VERIFIED','ROW_SUPERSEDES'))$a$,
  $b$array_agg(distinct x.course_id) filter(where x.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') or x.reason='FIELD_ALREADY_FILLED' and x.start_date is not null
      and not security.admit_intake_held_v1(x.course_id,p_year,x.campus_id,x.intake_label,x.start_date))  -- s1957$b$,
  $a$exists(select from catalogue.course_intakes i where i.course_id=r.course_id
    and i.intake_year=p_year and i.status='active' and i.start_date is not null) filled_after_fence$a$,
  $b$security.admit_intake_held_v1(r.course_id,p_year,r.campus_id,r.intake_label,r.start_date) filled_after_fence  -- s1957 Engine-IntakePresenceByStart$b$,
  $a$    if disposition='ROW_VERIFIED' and item.filled_after_fence then disposition:='FIELD_ALREADY_FILLED'; end if;$a$,
  $b$    if disposition='FIELD_ALREADY_FILLED' and item.start_date is not null and not item.filled_after_fence
       and not security.admit_intake_calendar_row_v1(p_provider,p_year,item.start_date,item.quote) then disposition:='ROW_VERIFIED'; end if;  -- s1957: an additional intake
    if disposition='ROW_VERIFIED' and item.filled_after_fence then disposition:='FIELD_ALREADY_FILLED'; end if;$b$]);

-- 4d. d74_write_refusal_reasons_v1: a transient failure kept after its tries is judged again when its row's judgement key changes
select pg_temp.s1957_edit('security.d74_write_refusal_reasons_v1()'::regprocedure, array[
  $a$'SUPERSEDE_ROLLED_BACK']::text[]$a$,
  $b$'SUPERSEDE_ROLLED_BACK',
    -- s1957: a transient write failure held after its bounded tries
    'WRITE_TRANSIENT_AFTER_RETRIES']::text[]$b$]);

-- 4e. admit_ready_tick_v1: step 2 offers restorable missing values again (bounded); step 3 parks a dated intake only when its start is held;
--     5a offers a transient write failure again after a back-off (bounded by the run's offers)
select pg_temp.s1957_edit('security.admit_ready_tick_v1()'::regprocedure, array[
  $a$  select count(*) filter (where changed) into v_woken from u;$a$,
  $b$  select count(*) filter (where changed) into v_woken from u;
  -- s1957 Engine-RestoreMissingAdmitted: a written fee key, or one held ADMITTED_VALUE_MISSING, whose engine row is superseded with no value left is offered again (bounded)
  with h as (
    select i.id from pipeline.admit_ready_items i
     where (i.state = 'held' and i.reason = 'ADMITTED_VALUE_MISSING' or i.state = 'written') and i.field = 'fees' and i.course_id is not null
       and coalesce((i.settle_detail->>'restore_offers')::integer, 0) < security.pipeline_num_v1('admit.restore_max_offers', 2)::integer
       and security.admit_fee_restorable_v1(i.course_id, i.reporting_year)
     order by i.id limit security.pipeline_num_v1('admit.restore_wake_per_run', 50)::integer
     for update skip locked
  ), u2 as (
    update pipeline.admit_ready_items i set state = 'ready', run_id = null, next_at = null, checked_at = now(), updated_at = now(),
           settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('restore_offers', coalesce((i.settle_detail->>'restore_offers')::integer, 0) + 1)
      from h where i.id = h.id returning i.id
  )
  select v_woken + count(*) into v_woken from u2;
  -- s1957 Engine-IntakePresenceByStart: a dated intake key parked or settled already filled while its own start is not held is offered once more
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state in ('not_lacking', 'already_filled') and i.field = 'intakes' and i.reporting_year = v_year and i.course_id is not null
       and coalesce((i.settle_detail->>'presence_offers')::integer, 0) < 1
       and security.admit_key_missing_v1(i.course_id, i.field, i.reporting_year, i.source, i.source_row_id)
     order by i.id limit security.pipeline_num_v1('admit.presence_wake_per_run', 50)::integer
     for update skip locked
  ), u3 as (
    update pipeline.admit_ready_items i set state = 'ready', reason = null, run_id = null, next_at = null, offers = 0, checked_at = now(), updated_at = now(),
           settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('presence_offers', 1, 'earlier_reason', i.reason)
      from h where i.id = h.id returning i.id
  )
  select v_woken + count(*) into v_woken from u3;
  -- s1957: a key held NO_WRITER_ROW (its row was measured on another proof source, or was not yet readable) is offered once more
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state = 'held' and i.reason = 'NO_WRITER_ROW' and (i.settle_detail->>'row_recheck') is null
     order by i.id limit security.pipeline_num_v1('admit.row_recheck_per_run', 50)::integer
     for update skip locked
  ), u4 as (
    update pipeline.admit_ready_items i set state = 'ready', reason = null, run_id = null, next_at = null, offers = 0, checked_at = now(), updated_at = now(),
           settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('row_recheck', 1, 'earlier_reason', i.reason)
      from h where i.id = h.id returning i.id
  )
  select v_woken + count(*) into v_woken from u4;
  -- s1957 (scenario 35): a written key whose receipt event is gone is no longer reported admitted; it is held RECEIPT_MISSING for its owner
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state = 'written'
       and exists (select from unnest(coalesce(i.receipt_ids, array[i.receipt_id])) r(id)
                    where r.id is null or not exists (select from pipeline.admin_control_events e where e.id = r.id))
     order by i.id limit security.pipeline_num_v1('admit.restore_wake_per_run', 50)::integer
     for update skip locked
  )
  update pipeline.admit_ready_items i set state = 'held', reason = 'RECEIPT_MISSING', settled_by = 'value_check', checked_at = now(), updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('earlier_reason', i.reason, 'receipt_ids', to_jsonb(i.receipt_ids))
    from h where i.id = h.id;
  -- s1957 (scenario 37): a written key whose value was then withdrawn or deleted on purpose is no longer reported admitted
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state = 'written' and i.field in ('fees', 'intakes') and i.course_id is not null
       and security.admit_field_missing_v1(i.course_id, i.field, i.reporting_year)
       and not (i.field = 'fees' and security.admit_fee_restorable_v1(i.course_id, i.reporting_year))
     order by i.id limit security.pipeline_num_v1('admit.restore_wake_per_run', 50)::integer
     for update skip locked
  )
  update pipeline.admit_ready_items i set state = 'held', reason = 'ADMITTED_VALUE_REMOVED', settled_by = 'value_check', checked_at = now(), updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('earlier_reason', i.reason, 'value_missing_now', true)
    from h where i.id = h.id;$b$,
  $a$       and not security.admit_field_missing_v1(i.course_id, i.field, i.reporting_year)$a$,
  $b$       and not security.admit_key_missing_v1(i.course_id, i.field, i.reporting_year, i.source, i.source_row_id)  -- s1957 Engine-IntakePresenceByStart$b$,
  $a$    v_written := v_written + v_n;$a$,
  $b$    v_written := v_written + v_n;
    -- s1957 Engine-TransientWriteRetry: a row refused by a transient database failure is offered again after a back-off
    update pipeline.admit_ready_items i set state = case when i.offers >= v_max_offers then 'held' else 'ready' end,
           reason = case when i.offers >= v_max_offers then 'WRITE_TRANSIENT_AFTER_RETRIES' else i.reason end,
           next_at = now() + make_interval(secs => security.pipeline_num_v1('admit.transient_retry_backoff_seconds', 60)::integer),
           run_id = case when i.offers >= v_max_offers then i.run_id end, settled_by = 'transient_retry', updated_at = now()
     where i.run_id = v_run and i.state = 'held' and i.reason = 'WRITE_TRANSIENT_RETRY' and (i.provider_id, i.job_id, i.field) = (g.provider_id, g.job_id, g.field);$b$]);

-- 4f. admit_no_decision_settle_v1 (s1956 body, this release): a dated intake whose own start is not held is missing (as tick step 3), so an earlier
--     ADMITTED decision for it settles ADMITTED_VALUE_MISSING, never ADMITTED. Skipped only when the gate runs this file alone on the s1955 body.
do $settle$
begin
  if current_setting('s1957.tick_base') = 's1955' then
    raise notice 's1957: s1956 is not applied (the gate runs this file alone); step 4f is skipped';
    return;
  end if;
  perform pg_temp.s1957_edit('security.admit_no_decision_settle_v1(bigint,uuid,uuid,text,integer,jsonb,timestamptz)'::regprocedure, array[
    $a$            and security.admit_field_missing_v1(i.course_id, i.field, i.reporting_year)) gone$a$,
    $b$            and security.admit_key_missing_v1(i.course_id, i.field, i.reporting_year, i.source, i.source_row_id)) gone  -- s1957: a dated intake by its own start$b$,
    $a$        from security.d74_intake_proofs_v1(p_provider, p_job, p_year) p$a$,
    $b$        from security.admit_intake_writer_rows_v1(p_provider, p_job, p_year) p  -- s1957: the writer's own proof source$b$]);
end $settle$;

-- 5. reasons and register
insert into pipeline.admission_reason_catalogue(reason, stage, class, owner, explanation, retry_condition) values
 ('WRITE_TRANSIENT_RETRY', 'write', 'unfinished', 'S1-Build', 'The database refused the write for a passing reason (lock wait, time-out, deadlock or connection limit). Offered again after a short wait.', 'automatic, after admit.transient_retry_backoff_seconds'),
 ('WRITE_TRANSIENT_AFTER_RETRIES', 'write', 'failure', 'S1-Build', 'The write kept failing for a passing reason after admit.transient_retry_max tries. Held; no value was written.', 'a new reading of the page, or the key judged again')
 ,('RECEIPT_MISSING', 'decision', 'failure', 'S1-Build', 'The key was written, but its receipt event is no longer stored. Held and not counted as admitted until the owner checks the write.', 'the owner restores or re-records the receipt; a new reading of the page')
 ,('ADMITTED_VALUE_REMOVED', 'decision', 'policy_hold', 'S1-Build', 'The engine admitted this value; it was later withdrawn or deleted on purpose, so it is not restored and no longer counted as admitted.', 'a new reading of the page with a value that may be written')
on conflict (reason) do nothing;
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values ('table', 'pipeline.d74_build_identity', 'Platform', 'D74 checks', 'Declared D74 build key and the manifest of security.d74_* bodies it was declared for', 'active', '{}', null, 's1957', null, '{}'::jsonb,
        'CF-247 s1957 Engine-BuildKeyStableIdentity', now(), now()),
       ('function', 'security.admit_fee_restorable_v1', 'Platform', 'D74 checks', 'A missing international fee whose engine row is superseded and was not withdrawn or deleted', 'active', '{}', null, 's1957', null, '{}'::jsonb,
        'CF-247 s1957 Engine-RestoreMissingAdmitted', now(), now()),
       ('function', 'security.admit_intake_held_v1', 'Platform', 'D74 checks', 'The same intake (same start, or the same intake with another date) is held', 'active', '{}', null, 's1957', null, '{}'::jsonb,
        'CF-247 s1957 Engine-IntakePresenceByStart', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = excluded.note, updated_at = now();

do $end$
begin
  if security.d74_build_key_v1() is distinct from current_setting('s1957.build_key') then raise exception 's1957: the D74 build key moved'; end if;
  update pipeline.d74_build_identity set manifest = security.d74_build_manifest_v1() where active;  -- the bodies this release declares
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1957: build drift after the declaration'; end if;
end $end$;
