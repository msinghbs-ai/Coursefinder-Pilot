-- CF-247 s2095 on-demand engine: unchanged evidence is not a failed read; a READY source always gets a reader job; unchanged counts reach
-- Admit now (COORD-S1 release 88; S1-Build standing order v7.4.3 §2, inside the approved on-demand engine item; generic).
--   * Item 1. A cycle whose every cohort key was routed UNCHANGED_EVIDENCE (an actual successful comparison with the baseline; nothing to read)
--     and that started no reader job now ends admitted with its unchanged keys counted (c23 passed, note all_unchanged), not HELD:NO_READ_RESULT.
--     The s2077 negative controls stay: a cohort with any key not unchanged, a missing job, all missing receipts or zero usable results for required
--     work still fails C23 and the run, with no downstream write.
--   * Item 2. A READY source (changed stored evidence) always gets a reader job. The cycle start now reads its READY pages with
--     ondemand.skip_filled = off for its own transaction: read.skip_filled dropped Griffith's one READY page as "already filled" (read_skip_runs
--     688: asked 1, skipped 1), so the cycle had fees:READY 1 and no job. An item already waiting in a job in flight is taken into the cycle's jobs
--     (that job reads it), when the job exists.
--   * Item 3. Admit now's per-field unchanged count adds the cycle's UNCHANGED_EVIDENCE keys of that field (counted once, from the cycle's own
--     source outcomes), beside the writer's unchanged values.
-- G3 untouched. Nothing dropped. Spend: none (stored pages only).
-- Replaces: HELD:NO_READ_RESULT for an all-unchanged cohort; the skip of filled pages in on-demand cycle reads
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2095-unchanged-cycles-contract.spec.mjs; rolled-back database test supabase/tests/s2095_unchanged_cycles.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2095 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2095 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- item 1: an all-unchanged cohort with no job ends admitted, unchanged counted
select pg_temp.cf_edit_def('security.mdg_cycle_admit_v1(uuid)'::regprocedure, 'db219f108bddd4b8404964d941c4fb77',
  array[$oa$        v_rc jsonb; v_inc int; v_keys int; v_out int; v_pubc int; v_puba int; v_c23 jsonb; v_stop text; v_refkeys jsonb;$oa$,
        $ob$  if coalesce((v_rc->>'results_ok')::int, 0) = 0 and (coalesce((v_rc->>'items')::int, 0) > 0 or v_keys > 0) then
    v_stop := 'HELD:NO_READ_RESULT ('$ob$],
  array[$na$        v_rc jsonb; v_inc int; v_keys int; v_out int; v_pubc int; v_puba int; v_c23 jsonb; v_stop text; v_refkeys jsonb; v_unch int;$na$,
        $nb$  -- CF-247 s2095 (release 88 item 1): every cohort key routed UNCHANGED_EVIDENCE and no job started: the cycle ends unchanged, not a failed read
  select coalesce(sum(z.value::int), 0) into v_unch from jsonb_each_text(coalesce(cy.sources, '{}'::jsonb)) z
   where z.key like '%:UNCHANGED_EVIDENCE' and z.value ~ '^[0-9]+$';
  if v_keys > 0 and v_unch = v_keys and jsonb_array_length(coalesce(cy.jobs, '[]'::jsonb)) = 0
     and coalesce((v_rc->>'items')::int, 0) = 0 and coalesce((v_rc->>'jobs')::int, 0) = 0 then
    v_c23 := jsonb_build_object('receipts', v_rc, 'source_outcomes', jsonb_build_object('keys', v_keys, 'unchanged', v_unch), 'refused_keys', v_refkeys,
                                'passed', true, 'note', 'all_unchanged');
    update pipeline.mdg_cycles set state = 'admitted', admitted_at = now(),
           report = report || jsonb_build_object('fees', '[]'::jsonb, 'intakes', '[]'::jsonb, 'unchanged', v_unch, 'c23', v_c23, 'stop', null)
     where id = p_cycle;
    v_step := security.mdg_cycle_step_v1(p_cycle);
    return jsonb_build_object('cycle', p_cycle, 'state', 'admitted', 'unchanged', v_unch, 'c23', v_c23, 'bursts', v_step->'bursts');
  end if;
  if coalesce((v_rc->>'results_ok')::int, 0) = 0 and (coalesce((v_rc->>'items')::int, 0) > 0 or v_keys > 0) then
    v_stop := 'HELD:NO_READ_RESULT ('$nb$]);

-- item 2: the cycle's READY pages are read even when filled; an item already waiting in a job in flight joins the cycle through that job
select pg_temp.cf_edit_def('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure, '7724765bd90e02414a4f556d1519da02',
  array[$oa$  foreach g in array array['both', 'fees', 'intakes'] loop$oa$,
        $ob$    for j in select x from jsonb_array_elements(coalesce(v_sub->'jobs', '[]'::jsonb)) x loop$ob$],
  array[$na$  -- CF-247 s2095 (release 88 item 2): a READY source always gets a reader job; a filled course page is read too (on demand overwrites)
  perform set_config('ondemand.skip_filled', 'off', true);
  foreach g in array array['both', 'fees', 'intakes'] loop$na$,
        $nb$    for j in select distinct x from jsonb_array_elements(coalesce(v_sub->'jobs', '[]'::jsonb)
                                                 || coalesce((select jsonb_agg(q) from jsonb_array_elements(case when jsonb_typeof(v_sub->'already_queued_jobs') = 'array' then v_sub->'already_queued_jobs' else '[]'::jsonb end) q
                                                               where exists (select 1 from pipeline.reader_jobs rj where rj.id::text = q #>> '{}')), '[]'::jsonb)) x
              where not v_jobs @> jsonb_build_array(x) loop$nb$]);

-- item 3: Admit now's unchanged count per field carries the cycle's unchanged keys of that field
select pg_temp.cf_edit_def('security.admit_now_read_v1(uuid)'::regprocedure, 'a76609424a0af8c3e64439b340bfefe3',
  array[$oa$'unchanged', coalesce((o->>'unchanged')::int, 0), 'failed', coalesce((o->>'failed')::int, 0),$oa$],
  array[$na$'unchanged', coalesce((o->>'unchanged')::int, 0)
                                         + coalesce((select (y.sources->>(f || ':UNCHANGED_EVIDENCE'))::int from pipeline.mdg_cycles y where y.id = v_cycle), 0),  -- CF-247 s2095
                            'failed', coalesce((o->>'failed')::int, 0),$na$]);

-- read-back
do $rb$
begin
  if strpos(pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure), '''note'', ''all_unchanged''') = 0 then
    raise exception 's2095 read-back: the all-unchanged cycle does not end unchanged'; end if;
  if strpos(pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure), 'perform set_config(''ondemand.skip_filled'', ''off'', true);') = 0 then
    raise exception 's2095 read-back: the cycle start still skips filled pages'; end if;
  if strpos(pg_get_functiondef('security.admit_now_read_v1(uuid)'::regprocedure), ':UNCHANGED_EVIDENCE''))::int from pipeline.mdg_cycles y where y.id = v_cycle') = 0 then
    raise exception 's2095 read-back: Admit now does not carry the unchanged keys'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2095 read-back: build drift is not empty'; end if;
end $rb$;
