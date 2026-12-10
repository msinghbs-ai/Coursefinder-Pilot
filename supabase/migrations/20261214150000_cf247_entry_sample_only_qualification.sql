-- CF-247 PR F "Entry module sample_only qualification" (E-1). APPROVED BY NAME: Platform Admin, 10 Dec 2026 15:28 AEDT (RULE 0), relayed in
-- COORD-20261210-1530-APPROVED-E1E3. Generic engine work: no university, course, word list, pattern, amount or date is written here (RULE 0.5, 0.7).
-- Design: admin docs/platform/globaled-pim/v7.2/ENTRY-SAMPLE-ONLY-QUALIFICATION.md.
--
-- Problem: an entry module qualifies only by comparison with that university's reviewed, admitted entry receipts
-- (pipeline.current_module_comparison_cases). A university with none can never qualify: svc_module_compare_submit_v1 refuses
-- ("No reviewed baseline receipts") and engine_module_qualify_v1 has no cases to count. Fees (C89) and intakes (C81) have a sample_only route.
-- Change: the same sample_only route for entry, with the same proof rules:
--   1. svc_module_compare_submit_v1: entry with no reviewed cases submits a sample of the university's own stored entry pages
--      (security.entry_sample_pages_v1: pipeline.entry_matrix_sources, stored own-site HTML; pages the version names first, then a stable hash),
--      at most mapping.qualify_sample_pages; the job is labelled
--      e4s-entry-<job>. Everything else (route, per-evidence mapping, signed queue, manifest) is the existing entry path.
--   2. engine_module_qualify_v1: entry with no reviewed cases is judged by security.engine_entry_sample_qualify_v1 on the job's own proven rows:
--      each value printed on the page's stored text (GOLD2), a course row only when its name is the exact title of exactly one active course of the
--      university, a course policy only through a literal line of its named section and only for the university's own active courses; at least
--      mapping.qualify_min_ok_rows proven rows, none contradicting an admitted value, and enough sampled pages. The result is recorded and saved as
--      the existing path does (baseline sample_only). A passing result qualifies a mapping version only: nothing is admitted here; every value still
--      goes through D74 and the write validator. Universities with reviewed cases keep the existing comparison, unchanged.
-- Guards: each live body is md5-checked first (read 10 Dec 2026 15:40 AEDT); each edit point is found exactly once; read-back below.
-- G1: no new job. G2: existing settings (mapping.qualify_sample_pages, mapping.qualify_min_ok_rows). G3: no consumer object. No spend. Nothing dropped.
-- live md5 before: security.engine_module_qualify_v1 06fcbcba231aeda4021f5760c2d43cac; public.svc_module_compare_submit_v1 65ac9275839f4866b0658c51009c4a3a.
-- Replaces: security.engine_module_qualify_v1, public.svc_module_compare_submit_v1 (entry with no reviewed cases takes the sample_only route; in place)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

-- the pages an entry sample_only qualification reads: the university's own stored entry pages (pipeline.entry_matrix_sources, stored HTML),
-- the pages the version itself names first (entry.provider_matrix.sources, entry.fixture(s), entry.mappings_by_evidence), then a stable hash order
create or replace function security.entry_sample_pages_v1(p_provider uuid, p_version integer)
returns jsonb language sql stable security definer set search_path = '' as $fn$
  with v as (select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version),
  named as (
    select x #>> '{}' id from v cross join lateral jsonb_path_query(v.mapping, 'strict $.entry.provider_matrix.sources[*].id') x
    union select x #>> '{}' from v cross join lateral jsonb_path_query(v.mapping, 'strict $.entry.fixture.id') x
    union select x #>> '{}' from v cross join lateral jsonb_path_query(v.mapping, 'strict $.entry.fixtures[*].id') x
    union select k from v cross join lateral jsonb_object_keys(case when jsonb_typeof(v.mapping#>'{entry,mappings_by_evidence}') = 'object'
                                                                  then v.mapping#>'{entry,mappings_by_evidence}' else '{}'::jsonb end) k),
  cand as (
    select distinct s.evidence_id, s.evidence_id::text in (select id from named) is_named
      from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
     where s.provider_id = p_provider and e.storage_path is not null and e.mime_type = 'text/html'),
  pick as (select cand.evidence_id from cand order by cand.is_named desc, md5(cand.evidence_id::text)
            limit greatest(security.pipeline_num_v1('mapping.qualify_sample_pages', 20)::int, 1))
  select jsonb_build_object('available', (select count(*) from cand), 'named', (select count(*) from cand where is_named),
                            'pages', coalesce((select jsonb_agg(pick.evidence_id order by pick.evidence_id) from pick), '[]'::jsonb))
$fn$;
comment on function security.entry_sample_pages_v1(uuid, integer) is
  'CF-247 PR F (E-1): the stored own-site entry pages an entry sample_only qualification reads (pages the version names first, then a stable hash order), at most mapping.qualify_sample_pages.';
revoke all on function security.entry_sample_pages_v1(uuid, integer) from public;

-- the sample_only judgement of one entry qualification job
create or replace function security.engine_entry_sample_qualify_v1(p_provider uuid, p_version integer, p_job uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  v_mapping jsonb;
  v_build text;
  v_route text;
  v_items jsonb;
  v_min integer := greatest(ceil(security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5))::integer, 1);
  v_need integer := greatest(security.pipeline_num_v1('mapping.qualify_sample_pages', 20)::integer, 1);
  v_available integer;
  r jsonb;
begin
  select v.mapping into v_mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version;
  select j.reader_build, j.route into v_build, v_route from pipeline.reader_jobs j where j.id = p_job;
  select m.items into v_items from pipeline.reader_job_manifests m where m.job_id = p_job;
  -- the university's own stored entry pages that could be sampled
  v_available := (security.entry_sample_pages_v1(p_provider, p_version)->>'available')::int;
  with pg as (  -- each sampled page's own result in this job: fenced, on its stored bytes, by the job's build
    select raw.evidence_id, raw.output o, raw.evidence_sha256 sha
      from pipeline.reader_job_item_results raw join pipeline.reader_job_items it using (job_id, evidence_id, route)
      join pipeline.evidence_artifacts e on e.id = raw.evidence_id and e.content_hash = raw.evidence_sha256
     where raw.job_id = p_job and raw.status = 'ok' and raw.outcome = 'new' and raw.stored_by_job = p_job and it.fenced and raw.reader_build = v_build
       and exists (select from jsonb_array_elements(v_items) i where i->>'evidence_id' = raw.evidence_id::text and i->>'sha256' = raw.evidence_sha256)),
  txt as (  -- the page's stored text: the latest page_text_v1 reading on the same bytes
    select pg.*, (select r2.output->>'text' from pipeline.reader_job_item_results r2 join pipeline.reader_jobs j2 on j2.id = r2.job_id
                   where j2.route = 'page_text_v1' and r2.evidence_id = pg.evidence_id and r2.evidence_sha256 = pg.sha and r2.status = 'ok'
                     and nullif(r2.output->>'text', '') is not null order by r2.recorded_at desc limit 1) t
      from pg),
  tab as (  -- entry_tables_v1: every row of a proven table
    select txt.evidence_id, txt.t, x row from txt
     cross join lateral jsonb_array_elements(case when v_route = 'entry_tables_v1' and txt.o->'proven' = 'true'::jsonb
                                                   then coalesce(txt.o#>'{result,rows}', '[]'::jsonb) || coalesce(txt.o#>'{result,qualification_rows}', '[]'::jsonb)
                                                   else '[]'::jsonb end) x),
  tabv as (
    select tab.evidence_id, tab.row, case
        when tab.t is null then 'no_page_text'
        when nullif(btrim(tab.row->>'country_code'), '') is null or nullif(btrim(tab.row->>'qualification_name'), '') is null
          or nullif(btrim(tab.row->>'min_grade'), '') is null then 'row_incomplete'
        when not security.gdam_printed_v1(tab.row->>'quote', tab.row->>'min_grade') then 'grade_not_in_quote'
        when not security.gdam_printed_v1(tab.t, tab.row->>'min_grade') or not security.gdam_printed_v1(tab.t, tab.row->>'qualification_name')
          then 'value_not_on_page'
        when nullif(btrim(tab.row->>'course_name'), '') is not null
          and (select count(*) from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'
                and lower(btrim(c.canonical_title)) = lower(btrim(tab.row->>'course_name'))) <> 1 then 'course_not_proven'  -- GOLD2: exact unique title
        else 'ok' end verdict
      from tab),
  pol as (  -- page_text_v1: each reviewed course policy of the version, through a literal line of its named section
    select txt.evidence_id, rule, security.engine_entry_passage_v1(txt.o, rule->>'curriculum_heading', rule->>'quote') line
      from txt cross join lateral jsonb_array_elements(case when v_route = 'page_text_v1' and jsonb_typeof(v_mapping#>'{entry,policy_rules}') = 'array'
                                                             then v_mapping#>'{entry,policy_rules}' else '[]'::jsonb end) rule
     where txt.o ? 'text'),
  polv as (
    select pol.evidence_id, pol.rule, case
        when pol.line is null then 'passage_not_on_page'
        when jsonb_typeof(pol.rule->'course_ids') is distinct from 'array' or jsonb_array_length(pol.rule->'course_ids') = 0 then 'course_not_proven'
        when exists (select from jsonb_array_elements_text(pol.rule->'course_ids') ci
                      where not pg_input_is_valid(ci, 'uuid')
                         or not exists (select from catalogue.courses c where c.id = ci::uuid and c.provider_id = p_provider and c.lifecycle_status = 'active'))
          then 'course_not_proven'
        else 'ok' end verdict
      from pol),
  contra as (  -- a proven provider-level row that disagrees with an admitted value of the same country, qualification and level
    select tabv.evidence_id, tabv.row from tabv
     where tabv.verdict = 'ok' and nullif(btrim(tabv.row->>'course_name'), '') is null
       and exists (select from catalogue.provider_entry_matrix a where a.provider_id = p_provider and a.status = 'active'
                     and lower(a.country_code) = lower(tabv.row->>'country_code') and lower(a.qualification_name) = lower(tabv.row->>'qualification_name')
                     and coalesce(lower(a.level_label), '') = coalesce(lower(tabv.row#>>'{conditions,level_label}'), '')
                     and lower(btrim(a.min_grade)) <> lower(btrim(tabv.row->>'min_grade')))
       and not exists (select from catalogue.provider_entry_matrix a where a.provider_id = p_provider and a.status = 'active'
                         and lower(a.country_code) = lower(tabv.row->>'country_code') and lower(a.qualification_name) = lower(tabv.row->>'qualification_name')
                         and lower(btrim(a.min_grade)) = lower(btrim(tabv.row->>'min_grade')))),
  allv as (select evidence_id, verdict from tabv union all select evidence_id, verdict from polv)
  select jsonb_build_object(
           'module', 'entry', 'baseline', 'sample_only', 'version_tested', p_version, 'job', p_job, 'reader_build', v_build, 'route', v_route,
           'sample_pages', (select count(*) from pg), 'pages_available', v_available,
           'pages_needed', least(v_need, coalesce(v_available, v_need)),
           'rows', (select count(*) from allv), 'ok', (select count(*) from allv where verdict = 'ok'),
           'pages_with_ok', (select count(distinct evidence_id) from allv where verdict = 'ok'),
           'held', (select coalesce(jsonb_object_agg(h.verdict, h.n), '{}'::jsonb) from (select verdict, count(*) n from allv where verdict <> 'ok' group by 1) h),
           'contradicting', (select count(*) from contra),
           'contradictions', (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', c.evidence_id, 'country_code', c.row->>'country_code',
                                'qualification_name', c.row->>'qualification_name', 'min_grade', c.row->>'min_grade') order by c.evidence_id), '[]'::jsonb) from contra c),
           'sample', (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', t.evidence_id, 'country_code', t.row->>'country_code',
                        'qualification_name', t.row->>'qualification_name', 'min_grade', t.row->>'min_grade', 'course_name', t.row->>'course_name',
                        'verdict', t.verdict) order by t.evidence_id), '[]'::jsonb) from tabv t)
                     || (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', p.evidence_id, 'rule_id', p.rule->>'rule_id', 'curriculum_heading', p.rule->>'curriculum_heading',
                        'verdict', p.verdict) order by p.evidence_id), '[]'::jsonb) from polv p),
           'min_ok_rows', v_min) into r;
  return r || jsonb_build_object('passed', (r->>'ok')::int >= v_min and (r->>'contradicting')::int = 0
                                           and (r->>'sample_pages')::int >= (r->>'pages_needed')::int);
end $fn$;
comment on function security.engine_entry_sample_qualify_v1(uuid, integer, uuid) is
  'CF-247 PR F (E-1): the sample_only judgement of an entry qualification job: values printed on the stored page (GOLD2), course rows by exact unique title, course policies by a literal line of the named section; passes on mapping.qualify_min_ok_rows proven rows with none contradicting an admitted value and enough pages. Qualifies a version only; admits nothing.';
revoke all on function security.engine_entry_sample_qualify_v1(uuid, integer, uuid) from public;

-- the two guarded in-place edits
do $do$
declare
  v_def text; v_n int;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'public.svc_module_compare_submit_v1(uuid,integer,text,text,text)', 'md5', '65ac9275839f4866b0658c51009c4a3a', 'pairs', jsonb_build_array(
      jsonb_build_array(
        '  if ids is null then return jsonb_build_object(''refused'',''No reviewed baseline receipts''); end if;',
        '  -- CF-247 PR F (E-1): entry with no reviewed cases is judged sample_only on the university''s own stored entry pages
  if ids is null and p_module = ''entry'' then
    select array_agg((x #>> ''{}'')::uuid order by x #>> ''{}'') into ids
      from jsonb_array_elements(security.entry_sample_pages_v1(p_provider, p_version)->''pages'') x;
    if ids is null then return jsonb_build_object(''refused'', ''No reviewed baseline receipts and no stored entry pages to sample''); end if;
    sample := jsonb_build_object(''sample_only'', true);
  end if;
  if ids is null then return jsonb_build_object(''refused'',''No reviewed baseline receipts''); end if;'),
      jsonb_build_array('  label:=''e4-''||p_module||''-''||job;',
        '  label:=case when sample ? ''sample_only'' then ''e4s-'' else ''e4-'' end||p_module||''-''||job;  -- CF-247 PR F: a sample_only job is named so'),
      jsonb_build_array('  if jsonb_array_length(sample) is distinct from cardinality(ids) then',
        '  if jsonb_array_length(sample) is distinct from cardinality(ids) then  -- CF-247 PR F: the sample_only marker is replaced by the item list above')
    )),
    jsonb_build_object('fn', 'security.engine_module_qualify_v1(uuid,integer,uuid,text,text)', 'md5', '06fcbcba231aeda4021f5760c2d43cac', 'pairs', jsonb_build_array(
      jsonb_build_array(
        '  for c in select x.* from pipeline.current_module_comparison_cases x where x.provider_id=p_provider and x.module=p_module order by x.subject_key,x.evidence_id loop',
        '  -- CF-247 PR F (E-1): entry with no reviewed cases is judged sample_only on the job''s own proven rows (admits nothing)
  if p_module=''entry'' and not exists(select from pipeline.current_module_comparison_cases x where x.provider_id=p_provider and x.module=p_module) then
    result:=security.engine_entry_sample_qualify_v1(p_provider,p_version,p_job)||jsonb_build_object(''cohort'',security.reviewed_module_cohort_v1(p_provider,p_module));
  else
  for c in select x.* from pipeline.current_module_comparison_cases x where x.provider_id=p_provider and x.module=p_module order by x.subject_key,x.evidence_id loop'),
      jsonb_build_array(
        '    and coverage>=security.pipeline_num_v1(reg.qualify->>''coverage_setting'',0.9),false));',
        '    and coverage>=security.pipeline_num_v1(reg.qualify->>''coverage_setting'',0.9),false));
  end if;  -- CF-247 PR F: sample_only')
    )));
  ed jsonb; pr jsonb;
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR F: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR F: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 PR F' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR F: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;

-- read-back: the existing path is untouched for a university with reviewed cases; the sample path is reachable
do $chk$
begin
  if position('engine_entry_sample_qualify_v1' in (select prosrc from pg_proc where oid = 'security.engine_module_qualify_v1(uuid,integer,uuid,text,text)'::regprocedure)) = 0
     or position('e4s-' in (select prosrc from pg_proc where oid = 'public.svc_module_compare_submit_v1(uuid,integer,text,text,text)'::regprocedure)) = 0 then
    raise exception 'post-check: PR F edits missing';
  end if;
end $chk$;
