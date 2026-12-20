-- CF-247 s2112 Engine-ReaderGateMaintenance: unchanged evidence whose signed fee differs from the canonical value, or whose course holds a fee
-- slot with more than one active row, is read again from the stored page and handed to the governed fee writer (COORD-S1 release 95 §3;
-- S3-UniAdmit 21 Dec 06:23; MANDATE-ONDEMAND-V743 §3.5-3.6).
--   * Defect: a cohort key whose bound evidence has the same content hash as its last comparable check is routed UNCHANGED_EVIDENCE at cycle start
--     (security.mdg_source_outcome_v1) and gets no reader job, so the governed writer is never called for it. SAE 105481E: bound evidence
--     a36c39bd signs A$29,640 annual for 2027 (current build, exact identity, international, every fee check true), but two active 2027 annual
--     rows exist (A$27,960 and A$29,640) and both consumers show A$27,960. Admit now examined 0 and called no writer. 7 such duplicate slots are
--     known live.
--   * Cause, second part: such a course's fees keys are settled (nothing ready or dirty), so the burst cohort does not even include them; an
--     Admit now run of the university never examines the course.
--   * Fix: new security.fee_canonical_differs_v1(course, evidence): true when the course holds a fee slot (audience, fee type, year, campus,
--     basis) with more than one active row, or when a fee the container signed for that evidence (its latest fields_v1 read, d74_proof fees
--     row, quote on page) matches no active canonical amount (as printed or annualised by security.fee_annualise_v1). In
--     security.mdg_cycle_start_v1, before the bursts start, the settled fees keys of such a course are marked dirty through
--     security.mdg_completeness_mark_v1 (event 's2112:canonical_differs'), so they enter the cohort; such a fees key keeps its truthful source outcome (UNCHANGED_EVIDENCE in
--     source_check_outcomes) but is
--     counted as fees:UNCHANGED_EVIDENCE_CANONICAL_DIFFERS and its stored page is read in a fees reader job (container, stored copy, no fetch),
--     unless the cycle already reads that page for fees. The existing governed writer (security.native_fee_admit_v1 through
--     security.reader_job_admit_fees_governed_v1) then replaces the value or supersedes the duplicate (security.fee_slot_supersede_v1, s2093),
--     the old values kept in its fee_slot_replace receipt. Manual locks, Layer 4, fences and the validator apply unchanged. An equal value in a
--     slot with one row is not read again (still UNCHANGED_EVIDENCE).
-- No fee value is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job, schedule or spend.
-- Replaces: the unconditional skip of an unchanged-evidence fees key at cycle start
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2112-admit-now-differing-value-contract.spec.mjs; rolled-back database test supabase/tests/s2112_admit_now_differing_value.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.fee_canonical_differs_v1(p_course uuid, p_evidence uuid)
returns boolean language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2112 (release 95 §3): the course's canonical fees need the governed writer although its evidence is unchanged: a slot holds more
  -- than one active row, or a fee the container signed for this evidence matches no active amount (as printed or annualised)
  select exists (select 1 from catalogue.course_fees x where x.course_id = p_course and x.status = 'active'
                  group by x.audience, x.fee_type, x.fee_year, x.campus_id, x.basis having count(*) > 1)
      or exists (
        select 1
          from (select r.output from pipeline.reader_job_item_results r
                 where r.evidence_id = p_evidence and r.status = 'ok' and r.route = 'fields_v1' order by r.recorded_at desc limit 1) o
          cross join lateral jsonb_array_elements(case when jsonb_typeof(o.output->'d74_proof'->'rows') = 'array' then o.output->'d74_proof'->'rows' else '[]'::jsonb end) x
         where x->>'field' = 'fees' and x->'checks'->'quote_on_page' = 'true'::jsonb and pg_input_is_valid(x->>'amount', 'numeric')
           and not exists (select 1 from catalogue.course_fees f where f.course_id = p_course and f.status = 'active'
                             and (f.amount = (x->>'amount')::numeric
                                  or f.amount = (security.fee_annualise_v1((x->>'amount')::numeric, coalesce(x->>'period', 'year'), null, null)->>'amount')::numeric)))
$f$;
comment on function security.fee_canonical_differs_v1(uuid, uuid) is
  'CF-247 s2112: true when the course''s canonical fees need the governed writer although its evidence is unchanged (a duplicate active slot, or a signed fee matching no active amount).';
revoke all on function security.fee_canonical_differs_v1(uuid, uuid) from public, anon, authenticated;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2112 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2112 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure, 'e15a0f7ef6e3ab6064b1f30530cd06f7',
  array[
$oa$        j jsonb; v_pages int := 0;$oa$,
$ob$    v_src := jsonb_set(v_src, array[k.domain || ':' || (v_o->>'routed')], to_jsonb(coalesce((v_src->>(k.domain || ':' || (v_o->>'routed')))::int, 0) + 1));
    if v_o->>'routed' = 'READY' and k.evidence_id is not null and k.provider_id is not null then
      v_ready := v_ready || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain));
    end if;
  end loop;$ob$,
$oc$     where case when v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes' then 'both' else r->>'d' end = g;$oc$,
$od$  foreach d in array array['fees', 'intakes'] loop$od$],
  array[
$na$        j jsonb; v_pages int := 0;
        v_route text; v_differs jsonb := '[]'::jsonb;  -- CF-247 s2112$na$,
$nb$    v_route := v_o->>'routed';
    -- CF-247 s2112 (release 95 §3): unchanged evidence whose signed fee differs from the canonical value, or whose course holds a fee slot with
    -- more than one active row, is read again from its stored page (no fetch) and handed to the governed writer; its source outcome stays true
    if v_route = 'UNCHANGED_EVIDENCE' and k.domain = 'fees' and k.evidence_id is not null and k.provider_id is not null
       and security.fee_canonical_differs_v1(k.entity_id, k.evidence_id) then
      v_route := 'UNCHANGED_EVIDENCE_CANONICAL_DIFFERS';
      v_differs := v_differs || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', 'fees', 'o', true));
    end if;
    v_src := jsonb_set(v_src, array[k.domain || ':' || v_route], to_jsonb(coalesce((v_src->>(k.domain || ':' || v_route))::int, 0) + 1));
    if v_route = 'READY' and k.evidence_id is not null and k.provider_id is not null then
      v_ready := v_ready || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain));
    end if;
  end loop;
  -- CF-247 s2112: a differing page the cycle does not already read for fees (a READY fees key, or a READY key of a fees-and-intakes job) is read in
  -- a fees-only job
  v_ready := v_ready || coalesce((select jsonb_agg(distinct x) from jsonb_array_elements(v_differs) x
                                   where not exists (select 1 from jsonb_array_elements(v_ready) r
                                                      where r->>'e' = x->>'e' and (r->>'d' = 'fees' or v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes'))),
                                 '[]'::jsonb);$nb$,
$nc$     where case when r ? 'o' then r->>'d' when v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes' then 'both' else r->>'d' end = g;$nc$,
$nd$  -- CF-247 s2112 (release 95 §3): a settled fees key (nothing ready or dirty) of a course whose canonical fees need the writer is marked dirty through
  -- the completeness path, so it enters this cycle's cohort and is judged below (a fresh container read of its stored page, then the writer)
  perform security.mdg_completeness_mark_v1(e.entity_type, e.entity_id, e.domain, e.scope_payload, e.country_id, e.target_mask, e.target_mask, 's2112:canonical_differs')
     from pipeline.entity_completeness e
     join catalogue.courses c on c.id = e.entity_id and c.lifecycle_status = 'active'
     join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null
                    order by g.bound_at desc nulls last limit 1) g on true
    where e.entity_type = 'course' and e.domain = 'fees' and e.ready_mask = 0 and e.dirty_mask = 0 and e.country_id is not distinct from v_country
      and c.provider_id = any (array(select x.key::uuid from jsonb_each(v_plans) x where jsonb_typeof(x.value->'fees') = 'number'))
      and security.fee_canonical_differs_v1(c.id, g.evidence_id);
  foreach d in array array['fees', 'intakes'] loop$nd$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure);
begin
  if strpos(d, 'security.fee_canonical_differs_v1(k.entity_id, k.evidence_id)') = 0 or strpos(d, 'UNCHANGED_EVIDENCE_CANONICAL_DIFFERS') = 0
     or strpos(d, 'when r ? ''o'' then r->>''d''') = 0 or strpos(d, '''s2112:canonical_differs''') = 0 then
    raise exception 's2112 read-back: the cycle start does not hand a differing unchanged fees key to a reader job'; end if;
  if has_function_privilege('authenticated', 'security.fee_canonical_differs_v1(uuid,uuid)', 'execute') then
    raise exception 's2112 read-back: the helper is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2112 read-back: build drift is not empty'; end if;
end $rb$;
