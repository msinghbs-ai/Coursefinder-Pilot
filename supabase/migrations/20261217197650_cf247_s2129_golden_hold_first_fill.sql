-- CF-247 s2129 Engine-ReaderGateMaintenance: a golden-page hold stands only on a page finding, and it never refuses a proved first fill
-- (COORD-S1 release 117 item 2(a) and 2(b); S3-FieldConfig ANU 20:46; S3-UniAdmit Adelaide P0 20:42; S1-Build NOTE 22:02).
--   * Faults (live read 21 Dec 2026 22:30 AEDT):
--       - security.module_canary_stage_v1 sets a specimen `held` on any outcome other than PASS, including outcomes that say nothing about the
--         page: the reader could not be asked (READER_SUBMISSION_FAILED), did not answer (READER_NO_RESULT), answered without its own signed
--         provenance (READER_PROVENANCE_FAILED) or had no active reader or mapping (NO_ACTIVE_READER_OR_MAPPING). 34 of the 53 held fee specimens
--         were held this way on 16–17 Dec (around the reader build change); no canary has run since, so nothing ever re-checked them;
--       - security.mdg_write_fence_trg_v1 then refuses every fee write of the university while any of its specimens is held, including a first
--         fill: ANU's four missing 2027 international fees (no active 2027 fee, no lock, every D74 proof passing) were refused GOLDEN_PAGE_HOLD.
--   * Fix:
--       - the canary stage: an infrastructure outcome leaves the specimen's hold as it was (never newly held, never released); PASS releases;
--         FIELD_DRIFT and EVIDENCE_CHANGED hold, as before. The outcome is still recorded on the check, the run and the flag;
--       - the write fence, while a specimen of the module is held: inside a governed write (the governed writer has already applied the D74
--         identity, audience, year, basis and quote fences), a course_fees INSERT for a course with no active fee of the same year and audience
--         (a first fill), and the previous-year roll-over that insert causes (an active row of an earlier year set superseded, nothing else
--         changed, when an active row of a later year of the same type and audience exists), are allowed. Every replacement, every other
--         update or delete, and every ungoverned write stay refused GOLDEN_PAGE_HOLD. Intakes are unchanged;
--       - security.golden_specimen_recheck_held_v1(provider, module, reason, actor): one governed call that opens the existing on-demand recheck
--         (security.golden_specimen_recheck_v1, one sandbox canary run on the intended build) for every held specimen of a university's module;
--         a hold clears only when that run passes. Running it on live specimens is a lane or COORD action, not this migration;
--       - the lane call (release 118 §2): security.ondemand_api_v1 action `golden_recheck`, body {"universities": [<provider id>], "module":
--         "fees"} (module defaults to fees), with the lane's own key, e.g. public.ondemand_api_v1('<lane key>', 'golden_recheck', <body>); it
--         answers per university with the specimens opened or why not (run_in_flight). Progress: module_canary_checks outcome per run.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the canary stage's hold on infrastructure outcomes; the write fence's refusal of a governed first fill while a specimen is held
--   (the on-demand API gains the action golden_recheck; its other actions are unchanged)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2129-golden-hold-first-fill-contract.spec.mjs; rolled-back database test supabase/tests/s2129_golden_hold_first_fill.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2129 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2129 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- (b) the canary stage: an infrastructure outcome changes no hold
select pg_temp.cf_edit_def('security.module_canary_stage_v1(uuid,text)'::regprocedure, '4708c907d6cf29855d0c88621990fd6a',
  array[
$oa$    update pipeline.module_golden_pages set held=(verdict<>'PASS'),last_checked_at=now() where id=g.id;$oa$],
  array[
$na$    -- CF-247 s2129 (release 117 item 2(b)): an outcome that says nothing about the page (the reader not asked, no answer, no signed provenance,
    -- no active reader or mapping) leaves the hold as it was; PASS releases; FIELD_DRIFT and EVIDENCE_CHANGED hold
    update pipeline.module_golden_pages
       set held = case when verdict in ('READER_SUBMISSION_FAILED', 'READER_NO_RESULT', 'READER_PROVENANCE_FAILED', 'NO_ACTIVE_READER_OR_MAPPING')
                       then held else (verdict <> 'PASS') end,
           last_checked_at = now()
     where id = g.id;$na$]);

-- (a) the write fence: a governed first fill (and its previous-year roll-over) passes a held specimen
select pg_temp.cf_edit_def('security.mdg_write_fence_trg_v1()'::regprocedure, '24df43df949ba124f378cf71613aff91',
  array[
$ob$    if g.held then raise exception 'GOLDEN_PAGE_HOLD: % %',tg_table_name,v_course using errcode='P0001'; end if;$ob$],
  array[
$nb$    -- CF-247 s2129 (release 117 item 2(a)): while a specimen is held, a governed write (the D74 identity, audience, year, basis and quote fences
    -- already applied by the governed writer) may still fill a fee the course does not have for that year and audience, with the previous-year
    -- roll-over that insert causes; every replacement, other update, delete and ungoverned write stays refused
    if g.held and not (v_governed and tg_table_name = 'course_fees' and (
         (tg_op = 'INSERT'
          and not exists (select 1 from catalogue.course_fees f where f.course_id = new.course_id and f.status = 'active' and f.id <> new.id
                            and f.fee_year is not distinct from new.fee_year and f.audience is not distinct from new.audience))
         or (tg_op = 'UPDATE' and old.status = 'active' and new.status = 'superseded'
             and (to_jsonb(new) - array['status', 'updated_at', 'notes']) = (to_jsonb(old) - array['status', 'updated_at', 'notes'])
             and exists (select 1 from catalogue.course_fees f where f.course_id = old.course_id and f.status = 'active' and f.id <> old.id
                           and f.fee_type = old.fee_type and f.audience is not distinct from old.audience and f.fee_year > old.fee_year)))) then
      raise exception 'GOLDEN_PAGE_HOLD: % %',tg_table_name,v_course using errcode='P0001';
    end if;$nb$]);

-- (b) one governed call re-checks every held specimen of a university's module on the intended build
create or replace function security.golden_specimen_recheck_held_v1(p_provider uuid, p_module text, p_reason text, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2129 (release 117 item 2(b)): open the existing on-demand recheck for each held, current specimen of the university's module; a hold
-- clears only when that canary run passes (security.module_canary_stage_v1). Specimens with a run in flight are reported, not opened twice.
declare g record; v_out jsonb := '[]'::jsonb; v_r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_provider is null or coalesce(btrim(p_module), '') = '' or coalesce(btrim(p_reason), '') = '' then
    raise exception 'INVALID_INPUT: a university, a module and a reason are required' using errcode = '22023';
  end if;
  for g in select s.id from pipeline.module_golden_pages s
            where s.provider_id = p_provider and s.module = p_module and s.retired_at is null and s.held order by s.id loop
    v_r := security.golden_specimen_recheck_v1(g.id, p_reason, p_actor);
    v_out := v_out || jsonb_build_array(jsonb_build_object('specimen', g.id) || v_r);
  end loop;
  return jsonb_build_object('provider_id', p_provider, 'module', p_module, 'held', jsonb_array_length(v_out),
                            'opened', (select count(*) from jsonb_array_elements(v_out) x where (x->>'opened')::boolean), 'specimens', v_out);
end $function$;
revoke all on function security.golden_specimen_recheck_held_v1(uuid, text, text, text) from public, anon, authenticated;
comment on function security.golden_specimen_recheck_held_v1(uuid, text, text, text) is
  'CF-247 s2129: opens the on-demand golden recheck (golden_specimen_recheck_v1) for every held, current specimen of a university''s module; a hold clears only on PASS.';

-- the lane call: golden_recheck through the on-demand API with the lane's own key
select pg_temp.cf_edit_def('security.ondemand_api_v1(text,text,jsonb)'::regprocedure, '6cea60004e3854159ff96ce09877c925',
  array[
$oc$  raise exception 'INVALID_INPUT: action must be run, preview, status or admit_now' using errcode = '22023';$oc$],
  array[
$nc$  -- CF-247 s2129 (release 118 §2): re-check the held golden specimens of the lane's universities on the intended build (a hold clears only on PASS)
  if p_action = 'golden_recheck' then
    if jsonb_typeof(p_body->'universities') is distinct from 'array' or jsonb_array_length(p_body->'universities') = 0
       or exists (select 1 from jsonb_array_elements(p_body->'universities') x where jsonb_typeof(x) <> 'string' or not pg_input_is_valid(x #>> '{}', 'uuid')) then
      raise exception 'INVALID_INPUT: universities must be a list of provider ids' using errcode = '22023'; end if;
    v_ids := array(select distinct (x #>> '{}')::uuid from jsonb_array_elements(p_body->'universities') x);
    if exists (select 1 from unnest(v_ids) i where not exists (select 1 from catalogue.providers p where p.id = i)) then
      raise exception 'INVALID_INPUT: a university is not a known provider' using errcode = '22023'; end if;
    return jsonb_build_object('lane', a.lane, 'action', 'golden_recheck',
      'universities', (select jsonb_agg(security.golden_specimen_recheck_held_v1(i, coalesce(nullif(btrim(p_body->>'module'), ''), 'fees'),
                                                                                   'on-demand golden recheck by lane ' || a.lane, a.lane) order by i)
                         from unnest(v_ids) i));
  end if;
  raise exception 'INVALID_INPUT: action must be run, preview, status, admit_now or golden_recheck' using errcode = '22023';$nc$]);

-- read-back
do $rb$
declare s text := pg_get_functiondef('security.module_canary_stage_v1(uuid,text)'::regprocedure);
        f text := pg_get_functiondef('security.mdg_write_fence_trg_v1()'::regprocedure);
begin
  if strpos(s, '''READER_PROVENANCE_FAILED'', ''NO_ACTIVE_READER_OR_MAPPING'')') = 0 or strpos(s, 'then held else (verdict <> ''PASS'') end') = 0 then
    raise exception 's2129 read-back: the canary stage still holds on an infrastructure outcome'; end if;
  if strpos(f, 'if g.held and not (v_governed and tg_table_name = ''course_fees''') = 0
     or strpos(f, 'GOLDEN_PAGE_HOLD') = 0 then
    raise exception 's2129 read-back: the write fence does not tell a first fill from a replacement'; end if;
  if to_regprocedure('security.golden_specimen_recheck_held_v1(uuid,text,text,text)') is null then raise exception 's2129 read-back: no held recheck route'; end if;
  if strpos(pg_get_functiondef('security.ondemand_api_v1(text,text,jsonb)'::regprocedure), 'if p_action = ''golden_recheck'' then') = 0 then
    raise exception 's2129 read-back: the lane call golden_recheck is missing'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2129 read-back: build drift is not empty'; end if;
end $rb$;
