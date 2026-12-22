-- CF-247 s2132 Engine-ReaderGateMaintenance: the admitted_subset intake baseline after an admitted cycle is the active rows written from the
-- job's own page (COORD-S1 release 117 item 4; MARATHON-PLAN-22-23-DEC §4 item 4; S3-FieldConfig UQ 20:57 P0 and Swinburne 22:46 P0).
--   * Fault (live read 21 Dec 2026 23:50 AEDT): security.uni_adapter_mapping_qualify_v2 sets the admitted intake baseline of every page to [] as
--     soon as any admitted mdg cycle exists for the university ("intake rows carry no write time"). With baseline admitted_subset that leaves
--     admitted_rows 0, so the intakes module can never pass at a university that has ever had a cycle admitted: UQ v27 on job 1b1be615 (admitted
--     0 / matched 0 / mapping-only 10, saved nothing) and Swinburne v28 on job 296d2544 (passed on fees only, intake_compared 0, mapping-only 7,
--     no intakes module saved although all 8 registered intake cases matched). Every lane's intake qualification after a first cycle stops here.
--   * Fix: for baseline admitted_subset only, when the university has an admitted cycle, the page's baseline is the course's active, dated
--     intake rows of the target year whose evidence is that same page of the job (i.evidence_id = the result's evidence), so the comparison is
--     against what the university's own stored page already proved. The single-course identity (one course per page), the target year, the
--     admitted ⊆ mapping rule, the sampled quote check (ok / ok_calendar only), the agreement threshold and every fee rule are unchanged.
--     A version that is already the university's active intakes version is never its own baseline (it keeps []), so re-qualifying an active
--     version cannot pass on rows it wrote itself. The pilot and admitted baselines, sample_only and cases are unchanged.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the empty admitted_subset intake baseline after an admitted cycle
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2132-qualify-subset-baseline-contract.spec.mjs; rolled-back database test supabase/tests/s2132_qualify_subset_baseline.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2132 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2132 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure, '8934e682b34e7a2e208b802cf1e9b0e9',
  array[
$oa$          'intakes', case when exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and y.admitted_at is not null) then '[]'::jsonb$oa$],
  array[
$na$          -- CF-247 s2132 (release 117 item 4): after an admitted cycle, the admitted_subset baseline is the course's active dated rows of the target
          -- year written from this same page of the job; an active intakes version is never its own baseline; other baselines unchanged
          'intakes', case when p_baseline = 'admitted_subset'
                           and exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and y.admitted_at is not null) then
                            case when exists (select 1 from pipeline.mapping_module_state ms where ms.provider_id = p_provider and ms.module = 'intakes'
                                                and ms.active_version = p_version) then '[]'::jsonb
                                 else (select coalesce(jsonb_agg(jsonb_build_object('month', extract(month from i.start_date)::int, 'label', i.intake_label, 'date', i.start_date)
                                                                 order by i.start_date, i.id), '[]'::jsonb)
                                         from catalogue.course_intakes i where i.course_id = k.cs[1] and i.evidence_id = res.evidence_id and i.status = 'active'
                                          and i.intake_year = v_year and i.start_date is not null) end
                          when exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and y.admitted_at is not null) then '[]'::jsonb$na$]);

-- read-back
do $rb$
declare q text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
begin
  if strpos(q, 'from catalogue.course_intakes i where i.course_id = k.cs[1] and i.evidence_id = res.evidence_id and i.status = ''active''') = 0
     or strpos(q, 'and ms.active_version = p_version) then ''[]''::jsonb') = 0 then
    raise exception 's2132 read-back: the admitted_subset intake baseline after a cycle is not the job page''s own rows'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2132 read-back: build drift is not empty'; end if;
end $rb$;
