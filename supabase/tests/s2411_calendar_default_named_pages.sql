-- Guards: CF-247 s2411 CalendarDefault-NamedPages (PA-2027-01-02-2216). Run after its own migration, then rolled back.
-- Picked at run time: one university in each of two countries whose intakes setting (active, or the newest draft, made active here only) gives the calendar's starts by default, with a finished reading of two or more bound
-- pages; and one university without such a calendar, which must stay as it is.
--   (A) the one question: no pattern names every page; a pattern names only its address, in any year; an unreadable one and a page without an address get none;
--   (B) without page_pattern nothing is held for its page;
--   (C) with a pattern that names one page: that page's rows are unchanged, every calendar row of the other pages is held CALENDAR_NOT_FOR_THIS_PAGE or for an earlier reason, and no other row changes;
--   (D) the container's candidate rows, where there are any, are held on the same pages.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare x record; y record; v_cc text[] := '{}'; v_say text[] := '{}'; v_seen text[] := '{}'; v_before jsonb; v_after jsonb; v_c1 jsonb; v_quotes text[]; v_url text; v_held integer; v_cand integer := 0; v_year integer := security.d74_reporting_year_v1(); v_plain uuid; v_job uuid;
begin
  -- (A)
  if security.calendar_default_page_v1('{"calendar": {"default_intakes": true}}', 'https://a.example/x') is not true
     or security.calendar_default_page_v1('{"calendar": {"page_pattern": "^https://a[.]example/{year}/x$"}}', 'https://a.example/2027/x') is not true
     or security.calendar_default_page_v1('{"calendar": {"page_pattern": "^https://a[.]example/{year}/x$"}}', 'https://a.example/2027/y') is not false
     or security.calendar_default_page_v1('{"calendar": {"page_pattern": "(["}}', 'https://a.example/2027/x') is not false
     or security.calendar_default_page_v1('{"calendar": {"page_pattern": "x"}}', null) is not false then raise exception '(A) the question is answered wrongly'; end if;

  for x in select z.* from (select p.id, p.canonical_name nm, k.iso_alpha2 cc, v.version, row_number() over (partition by p.id order by v.state = 'active' desc, v.version desc) rn
             from pipeline.uni_adapter_mapping_versions v join catalogue.providers p on p.id = v.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id
            where v.mapping->'calendar'->>'default_intakes' = 'true' and v.state in ('active', 'qualified', 'draft')) z where z.rn = 1 order by z.cc <> 'AU' desc, md5(z.id::text) loop
    continue when x.cc = any (v_cc);
    insert into pipeline.mapping_module_state (provider_id, module, active_version) values (x.id, 'intakes', x.version) on conflict (provider_id, module) do update set active_version = excluded.active_version;  -- test only: rolled back
    update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{calendar}', (v.mapping->'calendar') - 'page_pattern') where v.provider_id = x.id and v.version = x.version;
    select array(select q.value from jsonb_each_text(v.mapping->'calendar'->'quotes') q) into v_quotes from pipeline.uni_adapter_mapping_versions v where v.provider_id = x.id and v.version = x.version;
    v_job := null;
    for y in select j.id from pipeline.reader_jobs j where j.route = 'fields_v1' and j.state = 'done' and j.id in (select r.job_id from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.provider_id = x.id where r.route = 'fields_v1' and r.status = 'ok'
                group by r.job_id having count(distinct r.evidence_id) between 2 and 60) order by j.created_at desc limit 6 loop  -- fixed: the time limit
      select jsonb_object_agg(p.evidence_id || ':' || p.row_number, to_jsonb(p)) into v_before from security.d74_intake_proofs_v1(x.id, y.id, v_year) p;
      v_seen := v_seen || format('%s %s rows', x.cc, (select count(*) from jsonb_object_keys(coalesce(v_before, '{}'))));
      select min(e.source_url) into v_url from jsonb_each(v_before) b join pipeline.evidence_artifacts e on e.id = (b.value->>'evidence_id')::uuid where b.value->>'quote' = any (v_quotes) and b.value->>'reason' in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED', 'CALENDAR_TEXT_MISSING', 'CALENDAR_QUOTE_NOT_ON_EVIDENCE');
      if v_url is not null and exists (select 1 from jsonb_each(v_before) b join pipeline.evidence_artifacts e on e.id = (b.value->>'evidence_id')::uuid
           where e.source_url <> v_url and b.value->>'quote' = any (v_quotes) and b.value->>'reason' in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED', 'CALENDAR_TEXT_MISSING', 'CALENDAR_QUOTE_NOT_ON_EVIDENCE')) then v_job := y.id; exit; end if;
    end loop;
    continue when v_job is null;

    -- (B)
    if exists (select 1 from jsonb_each(v_before) b where b.value->>'reason' = 'CALENDAR_NOT_FOR_THIS_PAGE') then raise exception '(B) % holds without a pattern', x.nm; end if;

    -- (C) the pattern is exactly one page's address
    update pipeline.uni_adapter_mapping_versions v set mapping = jsonb_set(v.mapping, '{calendar,page_pattern}', to_jsonb('^' || regexp_replace(v_url, '([][.?+*(){}|^$\\])', '\\\1', 'g') || chr(36))) where v.provider_id = x.id and v.version = x.version;
    select jsonb_object_agg(p.evidence_id || ':' || p.row_number, to_jsonb(p)) into v_after from security.d74_intake_proofs_v1(x.id, v_job, v_year) p;
    select count(*) into v_held from jsonb_each(v_after) a where a.value->>'reason' = 'CALENDAR_NOT_FOR_THIS_PAGE';
    if v_held = 0 or exists (select 1 from jsonb_each(v_after) a join pipeline.evidence_artifacts e on e.id = (a.value->>'evidence_id')::uuid where a.value->>'reason' = 'CALENDAR_NOT_FOR_THIS_PAGE' and e.source_url = v_url)
       or exists (select 1 from jsonb_each(v_after) a where a.value->>'reason' <> 'CALENDAR_NOT_FOR_THIS_PAGE' and a.value is distinct from v_before->a.key)
       or (select count(*) from jsonb_object_keys(v_after)) <> (select count(*) from jsonb_object_keys(v_before)) then raise exception '(C) %: % held', x.nm, v_held; end if;
    if exists (select 1 from jsonb_each(v_after) a join pipeline.evidence_artifacts e on e.id = (a.value->>'evidence_id')::uuid where a.value->>'reason' in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED') and e.source_url <> v_url and a.value->>'quote' = any (v_quotes)) then
      raise exception '(C) % still takes a calendar start for a page that is not named', x.nm; end if;

    -- (D)
    select jsonb_object_agg(p.evidence_id || ':' || p.row_number, to_jsonb(p)) into v_c1 from security.d74_intake_proofs_from_candidates_v1(x.id, v_job, v_year) p;
    if exists (select 1 from jsonb_each(coalesce(v_c1, '{}')) a join pipeline.evidence_artifacts e on e.id = (a.value->>'evidence_id')::uuid where a.value->>'quote' = any (v_quotes)
                and (a.value->>'reason' = 'CALENDAR_NOT_FOR_THIS_PAGE' and e.source_url = v_url or a.value->>'reason' in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED') and e.source_url <> v_url)) then raise exception '(D) % : the container rows answer otherwise', x.nm; end if;
    v_cand := v_cand + (select count(*) from jsonb_each(coalesce(v_c1, '{}')) a where a.value->>'reason' = 'CALENDAR_NOT_FOR_THIS_PAGE');
    v_cc := v_cc || x.cc; v_say := v_say || format('%s (%s): %s rows, %s held', x.nm, x.cc, (select count(*) from jsonb_object_keys(v_after)), v_held);
    exit when cardinality(v_cc) >= 2;
  end loop;
  if cardinality(v_cc) < 2 then raise exception 's2411 setup: % universities: %; seen: %', cardinality(v_cc), v_say, v_seen; end if;

  -- a university without a calendar default: the word never appears
  select r.job_id, g.provider_id into v_job, v_plain from pipeline.mapping_module_state s join pipeline.coverage_course_pages g on g.provider_id = s.provider_id join pipeline.reader_job_item_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
   where s.module = 'intakes' and s.active_version is not null and coalesce(security.d74_active_mapping_v1(s.provider_id, 'intakes')->'calendar'->>'default_intakes', '') <> 'true' limit 1;
  if v_plain is null or exists (select 1 from security.d74_intake_proofs_v1(v_plain, v_job, v_year) p where p.reason = 'CALENDAR_NOT_FOR_THIS_PAGE') then raise exception '(B) a university without a calendar default'; end if;
  raise exception 'CF-DBTEST-PASSED s2411: %; container rows held: %; a university without a calendar default is untouched', array_to_string(v_say, '; '), v_cand;
end $t$;
