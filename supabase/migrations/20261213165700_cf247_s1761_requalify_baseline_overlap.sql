-- CF-247 s1761 (COORD-20261207-335, engine defect 1; C92): an admitted baseline is used for requalification only when it overlaps the draft's
--   qualifying pages; otherwise the draft is qualified on the sample_only basis.
--   security.d74_baseline_v1 returned admitted (fees) or admitted_subset (intakes) whenever a university had mapping.qualify_sample_pages or
--   more admitted 2027 rows, wherever those rows came from. The requalify stage then compared only the pages where the admitted rows and the
--   draft's own pages overlap. When the admitted rows came from a fee schedule or another source, that overlap was 0 pages and every draft
--   failed MODULE_DID_NOT_QUALIFY with pages 0. Live: WSU v6 intakes (job a6a45e5d) and fees (fc3b3228) at 08:06 compared 0 of 247
--   qualifying pages.
--   security.d74_baseline_v2(provider, module, year, version) keeps v1's answer only when the admitted rows sit on at least
--   mapping.qualify_sample_pages of the draft's qualifying pages (security.mapping_qualify_pages_v2), matched by the exact stored evidence
--   (the same join security.uni_adapter_mapping_qualify_v2 compares on). Otherwise it answers sample_only, so the draft is judged on the
--   stored pages instead of being refused. Live: WSU v6 overlaps 0 fee pages and 9 intake pages, so both become sample_only.
--   security.workflow_requalify_stage_v1 calls v2 with the draft version. The thresholds stay settings (G2); no threshold or year is written here.
--   The requalification input fingerprint (s1744) now includes the baseline rule, so drafts refused under the old rule (such as WSU v6) are
--   judged once more instead of being held as UNCHANGED_EVIDENCE_REFUSAL.
--   Nothing is switched on: a passing qualification still goes through the separate D72 activation step.
-- Replaces: the baseline call in security.workflow_requalify_stage_v1, and the fees and intakes comparator in
--           security.workflow_requalify_input_fingerprint_v1 (by one exact replacement each, found once).
-- Retires: requalification on an admitted baseline that shares no page with the draft.
-- One new function. No table, column, setting, job or schedule. Validator fingerprint unchanged. Nothing dropped or deleted. Consumer APIs untouched (G3).

create function security.d74_baseline_v2(p_provider uuid, p_module text, p_year integer, p_version integer)
returns text language plpgsql stable security definer set search_path='' as $fn$
declare
  sample_size integer:=security.pipeline_num_v1('mapping.qualify_sample_pages',20)::integer;
  base text:=security.d74_baseline_v1(p_provider,p_module,p_year);
  pages uuid[];
  overlap integer;
begin
  if base='sample_only' then return base; end if;
  select coalesce(array_agg(x::uuid),'{}') into pages
    from jsonb_array_elements_text(coalesce(security.mapping_qualify_pages_v2(p_provider,p_version)->'pages','[]'::jsonb)) x
   where pg_input_is_valid(x,'uuid');
  if p_module='fees' then
    select count(distinct f.evidence_id) into overlap
      from catalogue.course_fees f
      join catalogue.courses c on c.id=f.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
     where f.status='active' and f.audience='international' and f.fee_year=p_year
       and f.fee_type='provider_current_tuition' and f.evidence_id=any(pages);
  elsif p_module='intakes' then
    select count(distinct i.evidence_id) into overlap
      from catalogue.course_intakes i
      join catalogue.courses c on c.id=i.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
     where i.status='active' and i.intake_year=p_year and i.start_date is not null and i.evidence_id=any(pages);
  else
    return base;
  end if;
  return case when coalesce(overlap,0)<sample_size then 'sample_only' else base end;
end $fn$;
comment on function security.d74_baseline_v2(uuid,text,integer,integer) is
  'CF-247 s1761 (COORD-335): the requalification baseline for a draft; admitted only when admitted rows sit on at least mapping.qualify_sample_pages of the draft''s qualifying stored pages (same evidence), else sample_only.';
revoke all on function security.d74_baseline_v2(uuid,text,integer,integer) from public,anon,authenticated,service_role;

do $stage$
declare
  d text:=pg_get_functiondef('security.workflow_requalify_stage_v1(uuid,text,jsonb)'::regprocedure);
  o text:=$o$        security.d74_baseline_v1(work.provider_id,work.module,
    extract(year from (now() at time zone 'Australia/Melbourne'))::integer
      +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer));$o$;
  n text:=$n$        security.d74_baseline_v2(work.provider_id,work.module,
    extract(year from (now() at time zone 'Australia/Melbourne'))::integer
      +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer,work.draft_version));$n$;
begin
  if (length(d)-length(replace(d,o,'')))/length(o)<>1 then
    raise exception 's1761: the requalify baseline call is not the expected one';
  end if;
  execute replace(d,o,n);
end $stage$;

do $fingerprint$
declare
  d text:=pg_get_functiondef('security.workflow_requalify_input_fingerprint_v1(uuid,text,jsonb,uuid[])'::regprocedure);
  o text:=$o$    comparator:=md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure));$o$;
  n text:=$n$    comparator:=md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)
      ||pg_get_functiondef('security.d74_baseline_v2(uuid,text,integer,integer)'::regprocedure));$n$;
begin
  if (length(d)-length(replace(d,o,'')))/length(o)<>1 then
    raise exception 's1761: the fees and intakes comparator is not the expected one';
  end if;
  execute replace(d,o,n);
end $fingerprint$;
