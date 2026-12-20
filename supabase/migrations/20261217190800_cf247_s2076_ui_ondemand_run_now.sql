-- CF-247 s2076 UI-OnDemandRunNow (Platform Admin approval by name, 20 Dec 2026 about 11:20 AEDT: "approve(remove the reason requirement), and update
-- design v7.4.3 ondemand and make sure it uses container route"; COORD-S1 release 62; design 2026-12-20/V743-ONDEMAND-RUN-DESIGN-AMENDMENT.md).
--   * public.admin_ondemand_run_v1 (guarded edits):
--       - a Pipeline Operator (rank 4) and above runs a request whose steps are all stored-pages-only (read, admit, validate, publish, report); any
--         other step (uniscout, website_discover, plan, fetch, currency_validator) still needs the Platform Admin (rank 6). Preview stays at rank 4.
--       - no reason is asked for (none was a parameter); the actor, time, scope, steps and result are recorded as before.
--       - a stored-only request opens its on-demand window with no Firecrawl or OpenRouter toolset; a request with fetch or AI steps keeps both.
--       - the request and its answer carry the route: the fields the run's read step reads in the reader container (reader-burst fields_v1 through the
--         controller cycle, admitted from its typed results) and, held with a typed reason, the fields whose proof still parses page text in the
--         database or an edge function (links, deadlines, fee schedules). Nothing falls back silently: the run does not admit those fields.
--   * public.admin_ondemand_requests_v1 (guarded edit): each request lists its route.
-- No catalogue value. G3 untouched. No setting changed. Nothing dropped or deleted. Spend: none.
-- Replaces: the Platform-Admin-only run of stored-pages-only steps
-- Retires: nothing
-- Guards: md5 pre-checks; each edit point found exactly once. Spec: tests/uat/cf-247-s2076-ui-ondemand-run-now-contract.spec.mjs.
-- Rolled-back proof: supabase/tests/s2076_ui_ondemand_run_now.sql.

set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2076 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2076 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure, 'd4630e724c3c3b7186dbe1d16dd276e1',
  array[
$o1$  v_runs uuid[] := '{}'; v_joined uuid[] := '{}'; v_refused jsonb := '[]'::jsonb; v_reason text;
begin$o1$,
$o2$  v_preview := security.ondemand_preview_v1(v_providers, v_steps);
  if p_mode = 'preview' then return v_preview || jsonb_build_object('mode', 'preview', 'can_run', v_rank >= 6); end if; -- fixed: Platform Admin runs

  if v_rank < 6 then raise exception 'Signed Platform Admin required to run' using errcode = '42501'; end if; -- fixed: Platform Admin runs$o2$,
$o3$  v_reason := 'On-demand request ' || v_req || ' (Platform Admin, s1795)';$o3$,
$o4$array['firecrawl', 'openrouter']);$o4$,
$o5$                            'window', v_win, 'steps', to_jsonb(v_steps),$o5$
  ],
  array[
$n1$  v_runs uuid[] := '{}'; v_joined uuid[] := '{}'; v_refused jsonb := '[]'::jsonb; v_reason text;
  v_stored boolean; v_route jsonb;  -- CF-247 s2076 UI-OnDemandRunNow
begin$n1$,
$n2$  v_preview := security.ondemand_preview_v1(v_providers, v_steps);
  -- CF-247 s2076 UI-OnDemandRunNow (Platform Admin 20 Dec 2026): stored-pages-only steps run from a Pipeline Operator up; fetch, plan, discovery and
  -- AI steps stay with the Platform Admin
  v_stored := v_steps <@ array['read', 'admit', 'validate', 'publish', 'report']::text[];  -- fixed: the steps that read stored pages only
  -- the container route (design amendment 20 Dec 2026): what the read step reads in the reader container, and what it holds with a typed reason
  -- because that field's proof still parses page text in the database or an edge function (moved by Untether-Core C1, in this order)
  v_route := case when 'read' = any (v_steps) then jsonb_build_object(
    'container', jsonb_build_array(
      jsonb_build_object('field', 'fees', 'read', 'reader container fields_v1 through the controller cycle (security.mdg_cycle_start_v1)',
                         'admit', 'security.reader_job_admit_fees_v1 from the typed results'),
      jsonb_build_object('field', 'intakes', 'read', 'reader container fields_v1 through the controller cycle (security.mdg_cycle_start_v1)',
                         'admit', 'security.reader_job_admit_intakes_v1 from the typed results')),
    'held', jsonb_build_array(
      jsonb_build_object('field', 'links', 'hold', 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE', 'c1_order', 1,
                         'proof', 'security.d74_link_proofs_v1: a database proof over the stored page text'),
      jsonb_build_object('field', 'deadlines', 'hold', 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE', 'c1_order', 2,
                         'proof', 'security.d74_deadline_proofs_v1, d74_deadline_central_proofs_v1 and d74_deadline_term_row_proofs_v1: database parsing of the stored page text'),
      jsonb_build_object('field', 'fee_schedules', 'hold', 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE', 'c1_order', 3,
                         'proof', 'edge function fee-schedule-etl: the schedule document is parsed in the edge function'))) end;
  v_preview := v_preview || jsonb_strip_nulls(jsonb_build_object('stored_only', v_stored, 'route', v_route));
  if p_mode = 'preview' then return v_preview || jsonb_build_object('mode', 'preview', 'can_run', v_rank >= 6 or (v_rank >= 4 and v_stored)); end if;

  if v_rank < 6 and not (v_rank >= 4 and v_stored) then  -- fixed: Pipeline Operator for stored-pages-only steps, Platform Admin for the rest
    raise exception 'Signed Platform Admin required to run fetch, plan, discovery or AI steps; a Pipeline Operator runs read, admit, validate, publish and report' using errcode = '42501';
  end if;$n2$,
$n3$  v_reason := 'On-demand request ' || v_req || ' (rank ' || v_rank || case when v_stored then ', stored pages only' else '' end || '; s1795, s2076)';$n3$,
$n4$case when v_stored then array[]::text[] else array['firecrawl', 'openrouter'] end);  -- s2076: stored-pages-only opens no Firecrawl or OpenRouter toolset$n4$,
$n5$                            'window', v_win, 'steps', to_jsonb(v_steps), 'stored_only', v_stored, 'route', v_route,$n5$
  ]);

select pg_temp.cf_edit_def('public.admin_ondemand_requests_v1(uuid)'::regprocedure, 'fcac5529d61e744aae1914a3c7e1d4b6',
  array[$o6$'estimate', r.preview->'totals', 'overrides', r.overrides,$o6$],
  array[$n6$'estimate', r.preview->'totals', 'stored_only', r.preview->'stored_only', 'route', r.preview->'route', 'overrides', r.overrides,$n6$]);
