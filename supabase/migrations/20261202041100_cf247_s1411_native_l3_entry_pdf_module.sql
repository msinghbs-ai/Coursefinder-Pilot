-- CF-247 s1411 (30 Nov 2026, S2-Build, PC-20261130-NATIVE-GDAM DW-04.N2; PC-20261130-1235-ALL-LANES): native L3 module native-l3-entry-pdf.
-- The coverage-sweep worker reads a held entry PDF's gated pages with the qualified entry-matrix model (existing route and profile), keeps only rows whose
-- quote, country, qualification, minimum and value with scale are printed on one line of a sent page (supabase/functions/coverage-sweep/native-l3.ts), and
-- records the read as held through the existing writer public.svc_entry_matrix_record with error 'held_native_l3: ...' and result {native_l3: <candidate>}.
-- That writer already keeps a held read whole in pipeline.entry_matrix_runs.previous_results; nothing new stores it (no new table or queue).
-- security.native_l3_entry_pdf_v1 (this release) is the module's registered caller. It runs inside the database as one target of the existing rollup
-- scheduler (no new cron job), takes up to batch.native_l3_entry_pdf such held reads not yet submitted, binds each candidate to its run (domain aer,
-- scope provider_minimum, the run's provider, the registered source URL and the stored copy's content hash replace whatever the worker wrote), and
-- submits them through security.native_intake_submit_v1. From there the intake verifier proves every quote again on the stored copy, and
-- security.gdam_entry_matrix_admit_v1 (s1403) hands the rows to public.svc_entry_matrix_record: the matrix machine rules decide, otherwise a person in
-- Layer 4. Nothing is admitted by this module; nothing is published.
-- Requires s1403 and s1410 (merge order 3 and 4; this is after them). The pre-check refuses to run without them.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if to_regclass('pipeline.native_intake_modules') is null or to_regprocedure('security.native_intake_submit_v1(text,text,jsonb)') is null then
    raise exception 'CF-247 s1411: the s1398 native intake boundary is not live';
  end if;
  if to_regprocedure('security.gdam_entry_matrix_admit_v1(uuid,jsonb)') is null
     or position('v_scope <> ''provider_minimum''' in pg_get_functiondef('security.structured_intake_submit_v1(text,text,jsonb,text)'::regprocedure)) = 0 then
    raise exception 'CF-247 s1411: s1403 and s1410 (provider entry matrix adapter and wiring) must be applied first';
  end if;
  if exists (select 1 from pipeline.native_intake_modules where module_key = 'native-l3-entry-pdf')
     or exists (select 1 from pipeline.rollup_targets where target_code = 'native-l3-entry-pdf') then
    raise exception 'CF-247 s1411: native-l3-entry-pdf is already registered';
  end if;
end $g$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'batch.native_l3_entry_pdf', 'Native L3 entry PDFs: held reads submitted a run',
   'How many held native L3 entry-matrix reads (stored PDF pages read by the qualified model, every row printed on its page) one run submits to the governed intake. Each is proved again on the stored copy; the matrix rules or a person decide.',
   'number', to_jsonb(5), 1, 50, 'reads', 1611, 'Job sizes', 'security.native_l3_entry_pdf_v1 (rollup target native-l3-entry-pdf)', 'CF-247 s1411 (PC-20261130-NATIVE-GDAM DW-04.N2)')
on conflict do nothing;

create or replace function security.native_l3_entry_pdf_v1()
returns jsonb language plpgsql volatile security definer set search_path to '' as $f$
-- CF-247 s1411: registered caller of native module native-l3-entry-pdf (see the migration header)
declare
  v_lim int := greatest(1, security.pipeline_num_v1('batch.native_l3_entry_pdf', 5)::int);
  r record; c jsonb; v_items jsonb := '[]'::jsonb; v_runs uuid[] := '{}'; v_skip jsonb := '[]'::jsonb; v_res jsonb;
begin
  for r in
    select m.id, m.provider_id, m.content_hash, s.url, s.content_hash as source_hash, last.e
      from pipeline.entry_matrix_runs m
      join pipeline.entry_matrix_sources s on s.id = m.source_id
      cross join lateral (select x.e from jsonb_array_elements(coalesce(m.previous_results, '[]'::jsonb)) with ordinality x(e, o) order by x.o desc limit 1) last
     where m.state = 'failed'
       and last.e->>'reason' like 'held_native_l3%'
       and jsonb_typeof(last.e->'result'->'native_l3') = 'object'
       and not exists (select 1 from pipeline.structured_intake_items i
                        where i.submitter = 'native-l3-entry-pdf' and i.candidate_key = last.e->'result'->'native_l3'->>'provisional_key')
     order by m.updated_at
     limit v_lim
  loop
    c := r.e->'result'->'native_l3';
    -- the stored copy the worker read must still be the source's current copy; otherwise the source is re-read, not submitted
    if r.content_hash is null or r.content_hash is distinct from r.source_hash then
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('run', r.id, 'reason', 'stored copy changed since the read')); continue;
    end if;
    if jsonb_typeof(c->'proof') <> 'array' or jsonb_array_length(c->'proof') = 0 or jsonb_typeof(c->'facts'->'rows') <> 'array' then
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('run', r.id, 'reason', 'no rows or no proof')); continue;
    end if;
    c := c || jsonb_build_object(
      'domain', 'aer', 'scope', 'provider_minimum', 'provider_id', r.provider_id,
      'facts', (c->'facts') || jsonb_build_object('source_url', r.url, 'reader', 'native-l3-v1', 'entry_matrix_run', r.id),
      'proof', (select jsonb_agg(p || jsonb_build_object('final_url', r.url, 'sha256', r.content_hash) order by y.o)
                  from jsonb_array_elements(c->'proof') with ordinality y(p, o)));
    v_items := v_items || jsonb_build_array(c);
    v_runs := v_runs || r.id;
  end loop;
  if jsonb_array_length(v_items) = 0 then
    return jsonb_build_object('submitted', 0, 'skipped', v_skip);
  end if;
  v_res := security.native_intake_submit_v1('native-l3-entry-pdf',
             'native-l3-entry-pdf:' || to_char(now() at time zone 'Australia/Melbourne', 'YYYYMMDD"T"HH24MI'), v_items);
  return jsonb_build_object('submitted', jsonb_array_length(v_items), 'runs', to_jsonb(v_runs), 'skipped', v_skip, 'intake', v_res);
end $f$;
revoke all on function security.native_l3_entry_pdf_v1() from public, anon, authenticated, service_role;
comment on function security.native_l3_entry_pdf_v1() is 'CF-247 s1411 (DW-04.N2): registered caller of native module native-l3-entry-pdf. Submits held native L3 entry-matrix reads (pipeline.entry_matrix_runs, last held result native_l3) bound to their run''s provider, registered source URL and stored copy hash through security.native_intake_submit_v1; skips a read whose stored copy has changed. Never admits or publishes; the intake verifier, gdam_entry_matrix_admit_v1 and svc_entry_matrix_record decide.';

insert into pipeline.native_intake_modules (module_key, layer, caller_proc, domains, enabled, owner_lane, reason, change_ref)
values ('native-l3-entry-pdf', 'l3', 'security.native_l3_entry_pdf_v1()', array['aer'], true, 'S2-Build',
        'Native L3 entry-matrix reads of stored PDFs the deterministic readers hold; every row printed on its page, proved again on the stored copy',
        'CF-247 s1411 (PC-20261130-NATIVE-GDAM DW-04.N2)');

-- G1: one target of the existing rollup scheduler (no new cron job). A run with nothing held is one indexed read.
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note)
values ('native-l3-entry-pdf', null, $c$select security.native_l3_entry_pdf_v1()$c$, md5($c$select security.native_l3_entry_pdf_v1()$c$),
        '23 * * * *', 'A', 50, true, 'live', 5000,
        's1411 (30 Nov 2026): submits held native L3 entry-matrix reads to the governed intake (batch.native_l3_entry_pdf a run); nothing held is a no-op');

do $p$ begin
  if not exists (select 1 from pipeline.native_intake_modules where module_key = 'native-l3-entry-pdf' and caller_proc = 'security.native_l3_entry_pdf_v1()' and enabled) then
    raise exception 'post-check: native-l3-entry-pdf is not registered';
  end if;
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r(n)
              where exists (select 1 from pg_catalog.pg_roles x where x.rolname = r.n)
                and pg_catalog.has_function_privilege(r.n, 'security.native_l3_entry_pdf_v1()'::regprocedure, 'execute')) then
    raise exception 'post-check: a client role can execute the native caller';
  end if;
end $p$;
