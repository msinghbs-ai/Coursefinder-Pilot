-- CF-247 s1974 Engine-ContainerExecutionBoundary: per-field proof fingerprint (Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03 P0
-- Container First item 6: "Complete typed candidate admission and field-level fingerprint corrections before re-proving the 18,453 parked records";
-- COORD-S1 #3319). Fragment by S2-Build-Reader (#3310, ecb-field-fingerprint.sql md5 ab38669333d8cc7882e17b765eb69312, reader patch cb3dfafe),
-- integrated by S1-Build as given with this header, the reason catalogue row and the build declaration (as s1959) added; and (SS-Programme-Control
-- #3336) fee and English proofs fail closed when the module has no explicitly active version, as the module writers already require (s1961).
-- Version 20261217173000: above every reservation (172900 is proposed for #2271); COORD-S1 to record it.
-- Read only before release (16 Dec 17:10): the new mapping_not_active hold applies to 159 recent fee proofs (7 jobs, 4 universities) read on another
--   version. With the fail-closed rule it also holds every fee or English proof of a university whose module has no explicitly active version: of the 352
--   universities with a fields_v1 job in the last 7 days (16 Dec 18:40), fees are active for 31 and English for 1. Their module writers already refuse
--   them (s1961); the bulk path now gives the same answer.
-- Nothing re-proves the parked rows: rules_sha is unchanged, so this release by itself makes no stored proof stale; a proof made before field
--   fingerprints keeps the whole-snapshot fingerprint.
-- Replaces: security.d74_proof_snapshot_v1, security.d74_candidate_capture_tg_v1, security.d74_job_rules_v1, security.d74_proof_source_v1,
--   security.d74_container_pages_v1, security.d74_proof_compare_tick_v1, security.proof_compare_confirmed_tick_v1, public.svc_ondemand_submit_v1
--   (guarded text edits, each found the stated number of times); new security.d74_field_shas_v1 and security.d74_current_shas_v1.
-- Retires: nothing.

-- Proof fingerprint for each field (S2-Build-Reader, offline, 16 Dec 2026). A fragment for S1-Build to place in an ECB migration; not a migration by itself.
-- Faults corrected: (1) one fingerprint covered five fields; (2) the gate took the year context from the fees mapping for every field; (3) a page read
-- again on the same build got its earlier proof back after a rule change.
-- 1. security.d74_field_shas_v1(snapshot): a fingerprint for each field, from only what that field's container check reads (d74-proof.ts).
-- 2. security.d74_proof_snapshot_v1 carries them as field_shas. rules_sha itself does not change, so this release by itself makes no proof stale.
-- 3. The container returns field_shas with the proof (d74-proof.ts). A stored proof without them keeps the old fingerprint and the old rule.
-- 4. security.d74_current_shas_v1(provider, year): the fingerprints accepted now, each field under its own module's active mapping.
-- 5. The gate, the page list and both comparison ticks read the field's own fingerprint. Where the field's module has an active version,
--    the gate also asks that the job read its configuration (security.d74_job_mapping_active_v1): bulk admission had no such check of its own.
-- 6. public.svc_ondemand_submit_v1 gives an earlier fields_v1 result back only when its proof carries the fingerprints now in force.
-- No new job, setting, table or column. No catalogue value. Replaces nothing that is dropped.
create or replace function security.d74_field_shas_v1(p_snapshot jsonb)
returns jsonb language sql immutable set search_path = '' as $fn$
  with c as (
    select jsonb_build_object('v', p_snapshot->'v', 'year', p_snapshot->'year', 'domestic', p_snapshot->'domestic_view_patterns') common
  ), f(field, own, sources) as (
    select 'fees', jsonb_build_object('fees', p_snapshot->'fees'), p_snapshot->'fees'->'year_sources'
    union all select 'english', jsonb_build_object('english', p_snapshot->'english', 'block', p_snapshot->'ielts_block'), p_snapshot->'english'->'year_sources'
    union all select 'intakes', jsonb_build_object('intakes', p_snapshot->'intakes'), p_snapshot->'intakes'->'year_sources'
    union all select 'deadline', jsonb_build_object('date_formats', p_snapshot->'intakes'->'date_formats'), '[]'::jsonb
    union all select 'duration', jsonb_build_object('duration', p_snapshot->'duration'), '[]'::jsonb
  )
  -- the page heading length, the approved calendar of the year and the year context count only where the field may prove its year from them
  select jsonb_object_agg(f.field, encode(sha256(convert_to((c.common || f.own
           || case when coalesce(f.sources, '[]'::jsonb) ? 'page_heading' then jsonb_build_object('heading_chars', p_snapshot->'page_heading_chars') else '{}'::jsonb end
           || case when coalesce(f.sources, '[]'::jsonb) ? 'calendar_edition' then jsonb_build_object('edition', coalesce(p_snapshot->'calendar_editions', '[]'::jsonb) @> jsonb_build_array(p_snapshot->'year')) else '{}'::jsonb end
           || case when coalesce(f.sources, '[]'::jsonb) ? 'mapping_year_context' then jsonb_build_object('year_context', p_snapshot->'year_context') else '{}'::jsonb end)::text, 'UTF8')), 'hex'))
    from f cross join c
$fn$;
revoke all on function security.d74_field_shas_v1(jsonb) from public, anon, authenticated;
comment on function security.d74_field_shas_v1(jsonb) is 'ECB: from a D74 proof snapshot, one fingerprint for each field (fees, english, intakes, deadline, duration) over only what that field''s container check reads.';

create or replace function security.d74_current_shas_v1(p_provider uuid, p_year integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
-- ECB: {field: [accepted fingerprints]}. Each field's own fingerprint under its module's active mapping, and the whole-snapshot fingerprint that a proof
-- made before field fingerprints still carries. One snapshot is built for each different year context (usually one).
declare v_legacy jsonb := security.d74_proof_snapshot_v1(p_provider, p_year, null); s jsonb; ctx jsonb; r jsonb := '{}'::jsonb; m record;
begin
  for m in select * from (values ('fees', 'fees'), ('english', 'english'), ('intakes', 'intakes'), ('deadline', 'intakes'), ('duration', 'fees')) x(field, module) loop
    ctx := security.d74_active_mapping_v1(p_provider, m.module) -> 'year_context';
    s := case when jsonb_typeof(ctx) is distinct from 'array' or ctx = v_legacy->'year_context' then v_legacy else security.d74_proof_snapshot_v1(p_provider, p_year, ctx) end;
    r := r || jsonb_build_object(m.field, jsonb_build_array(s->'field_shas'->>m.field, v_legacy->>'rules_sha'));
  end loop;
  return r;
end $fn$;
revoke all on function security.d74_current_shas_v1(uuid, integer) from public, anon, authenticated;
comment on function security.d74_current_shas_v1(uuid, integer) is 'ECB: the proof fingerprints accepted now for a university and year, by field.';

create or replace function pg_temp.ecb_fp_edit(p_sig text, p_old text, p_new text, p_times int) returns void language plpgsql as $f$
declare v text := pg_get_functiondef(p_sig::regprocedure); n int := (length(v) - length(replace(v, p_old, ''))) / length(p_old);
begin
  if n <> p_times then raise exception 'ECB fingerprint: an edit of % is found % times, not %', p_sig, n, p_times; end if;
  execute replace(v, p_old, p_new);
end $f$;

select pg_temp.ecb_fp_edit('security.d74_proof_snapshot_v1(uuid,integer,jsonb)',
$a$  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));$a$,
$b$  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));
  r := r || jsonb_build_object('field_shas', security.d74_field_shas_v1(r));  -- ECB: after rules_sha, which stays as it was$b$, 1);

-- the stored row keeps its field's own fingerprint
select pg_temp.ecb_fp_edit('security.d74_candidate_capture_tg_v1()', $a$p ->> 'rules_sha'$a$, $b$coalesce(p -> 'field_shas' ->> (x ->> 'field'), p ->> 'rules_sha')$b$, 4);

select pg_temp.ecb_fp_edit('security.d74_job_rules_v1(uuid,uuid,text,integer)', $a$r.output -> 'd74_proof' ->> 'rules_sha'$a$,
  $b$coalesce(r.output -> 'd74_proof' -> 'field_shas' ->> p_field, r.output -> 'd74_proof' ->> 'rules_sha')$b$, 2);

select pg_temp.ecb_fp_edit('security.d74_proof_source_v1(uuid,uuid,text,integer)',
$a$  cur := security.d74_rules_sha_v1(p_provider, p_year);
  if k->>'rules_sha' is distinct from cur then return 'rules_changed'; end if;$a$,
$b$  cur := k->>'rules_sha';  -- ECB: the field's own fingerprint (a proof made before them: the whole snapshot's)
  if cur is null or not coalesce(security.d74_current_shas_v1(p_provider, p_year)->p_field ? cur, false) then return 'rules_changed'; end if;
  -- ECB: the fingerprint no longer stands in for the mapping. Where the field's module has an active version, the job must have read its configuration
  if exists (select from pipeline.mapping_module_state st where st.provider_id = p_provider and st.active_version is not null
               and st.module = case p_field when 'fees' then 'fees' when 'english' then 'english' when 'duration' then null else 'intakes' end
               and not coalesce(security.d74_job_mapping_active_v1(p_provider, p_job, st.module), false))
    then return 'mapping_not_active'; end if;
  -- s1974 (SS-Programme-Control #3336): the bulk modules fail closed. A fee or English proof needs the module's explicitly active version, read by the
  -- job (s1961, as the module writers): a module with no row, or a row with no active version, is a hold, never a fall-through to equivalence
  if p_field in ('fees', 'english') and not (exists (select from pipeline.mapping_module_state st where st.provider_id = p_provider and st.module = p_field
                                                       and st.active_version is not null)
                                          and coalesce(security.d74_job_mapping_active_v1(p_provider, p_job, p_field), false))
    then return 'mapping_not_active'; end if;$b$, 1);

select pg_temp.ecb_fp_edit('security.d74_container_pages_v1(uuid,uuid,text,integer)',
$a$  v_cur := security.d74_rules_sha_v1(p_provider, p_year);$a$,
$b$  -- ECB: the field's own fingerprint when the job's proofs carry one, else the whole snapshot's
  v_cur := security.d74_current_shas_v1(p_provider, p_year)->p_field->>(case when exists (select from pipeline.reader_job_item_results x
             where x.job_id = p_job and x.route = 'fields_v1' and x.status = 'ok' and jsonb_typeof(x.output->'d74_proof'->'field_shas') = 'object') then 0 else 1 end);$b$, 1);
select pg_temp.ecb_fp_edit('security.d74_container_pages_v1(uuid,uuid,text,integer)', $a$r.output -> 'd74_proof' ->> 'rules_sha' = v_cur$a$,
  $b$coalesce(r.output -> 'd74_proof' -> 'field_shas' ->> p_field, r.output -> 'd74_proof' ->> 'rules_sha') = v_cur$b$, 1);

-- both comparison ticks: a job is compared when its field's fingerprint is one accepted now
do $t$
declare s text;
begin
  foreach s in array array['security.d74_proof_compare_tick_v1()', 'security.proof_compare_confirmed_tick_v1()'] loop
    perform pg_temp.ecb_fp_edit(s, $a$security.d74_rules_sha_v1(p.provider_id, y) sha from$a$, $b$security.d74_current_shas_v1(p.provider_id, y) shas from$b$, 1);
    perform pg_temp.ecb_fp_edit(s, $a$cur.sha = z.rules_sha$a$, $b$cur.shas->z.field ? z.rules_sha$b$, 1);
  end loop;
end $t$;

select pg_temp.ecb_fp_edit('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])',
$a$         and r.recorded_at >= now() - v_days * interval '1 day'
       order by r.recorded_at desc limit 1) prior on true;$a$,
$b$         and r.recorded_at >= now() - v_days * interval '1 day'
         -- ECB: an earlier reading is given back only when its proof was made on the rules in force now; else the stored page is proved again
         and (p_route <> 'fields_v1' or (select pr.f is null or r.output->'d74_proof'->'field_shas' is not distinct from pr.f
               from (select v_settings->'proof'->(pipeline.evidence_provider_v1(e2.entity_id, e2.metadata, e2.id)::text)->'field_shas' f
                       from pipeline.evidence_artifacts e2 where e2.id = it.id) pr))
       order by r.recorded_at desc limit 1) prior on true;$b$, 1);

insert into pipeline.admission_reason_catalogue (reason, stage, class, owner, explanation, retry_condition) values
 ('mapping_not_active', 'proof', 'policy_hold', 'S1-Build', 'Bulk path: the job did not read the field module''s explicitly active configuration (a different version, or the module has no active version); its proof is not admitted.',
  'the field module''s active configuration read by a new job')
on conflict (reason) do nothing;

-- declare this release's own security.d74_* bodies (as s1959): the build key is kept (rejudge false); refuses if the drift holds any other body
do $declare$
declare v_unexpected text;
begin
  select string_agg(fn, ', ' order by fn) into v_unexpected from security.d74_build_drift_v1()
   where fn not like 'd74_proof_snapshot_v1(%' and fn not like 'd74_candidate_capture_tg_v1(%' and fn not like 'd74_job_rules_v1(%'
     and fn not like 'd74_proof_source_v1(%' and fn not like 'd74_container_pages_v1(%' and fn not like 'd74_proof_compare_tick_v1(%'
     and fn not like 'd74_field_shas_v1(%' and fn not like 'd74_current_shas_v1(%'
     -- s1975 (#2280, live 16 Dec 19:50) added security.d74_course_monitor_scope_v1 without declaring it; this declaration takes it in (key kept)
     and fn not like 'd74_course_monitor_scope_v1(%';
  if v_unexpected is not null then raise exception 's1974: build drift holds bodies this release did not change: %', v_unexpected; end if;
  if exists (select from security.d74_build_drift_v1()) then
    perform security.d74_build_declare_v1('s1974 ECB per-field proof fingerprint (S2-Build-Reader #3310): declares its own security.d74_* bodies; key kept', false);
  end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1974 read-back: build drift is not empty after the declaration'; end if;
end $declare$;

-- read-back
do $rb$
declare s jsonb;
begin
  s := security.d74_field_shas_v1(jsonb_build_object('v', 1, 'year', 2027, 'fees', jsonb_build_object('year_sources', '[]'::jsonb)));
  if not (s ?& array['fees', 'english', 'intakes', 'deadline', 'duration']) then raise exception 's1974 read-back: field fingerprints'; end if;
  if pg_get_functiondef('security.d74_proof_source_v1(uuid,uuid,text,integer)'::regprocedure) !~ 'mapping_not_active' then raise exception 's1974 read-back: proof source'; end if;
end $rb$;
