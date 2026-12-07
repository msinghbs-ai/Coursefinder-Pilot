-- CF-247 s1767 (COORD-20261207-387 queue items 1, 2 and 4; Decision D80; engine defects 16 and 12). Three generic engine changes, live on deploy.
--   (1) D80, calendar.default_intakes. When an international course page prints no intake of the reporting year and the university's mapping
--       has calendar.default_intakes = true, the calendar block (calendar.periods {period: date}, calendar.quotes {period: quote},
--       calendar.evidence {period: {id}} or calendar.evidence_id) gives one dated intake per period of that year. The rows are made from the
--       mapping in the database at proof time (security.d74_calendar_intakes_v1), so no reader build changes and no reader build confirmation is
--       disturbed.
--       Each row is proven (security.d74_calendar_default_v1) on the stored calendar evidence, not on the course page:
--         - the evidence belongs to the university;
--         - its latest page_text_v1 text prints the quote;
--         - the quote prints the date's day and month;
--         - the date is in the reporting year.
--       Otherwise the row is held with CALENDAR_EVIDENCE_MISSING, CALENDAR_TEXT_MISSING, CALENDAR_QUOTE_NOT_ON_EVIDENCE or
--       CALENDAR_DATE_NOT_IN_QUOTE. The course page's own checks still apply first: hash, domestic view, official binding, international view.
--       The admitted row's receipt carries the calendar proof (evidence, sha256, url, quote).
--       The sample_only qualification uses the same rows and proof, so a draft with a calendar block can qualify (verdict ok_calendar).
--   (2) Defect 16. security.mapping_qualify_pages_v2 matched stored addresses against the raw url_pattern, so a pattern with {year} (ANU
--       programsandcourses\.anu\.edu\.au/{year}/program/) selected 0 of 194 stored 2027 pages. {year} is now replaced with the reporting year
--       before matching, as the runtime does.
--   (3) Defect 12. When a page_text_v1 result lands for a stored page, the page's latest QUOTE_NOT_ON_PAGE rows are queued once on the existing
--       D74 retained-row recheck path (one trigger, no cron, D82). The migration queues, once, the held rows whose page has text now.
--   The reporting year is security.d74_reporting_year_v1() everywhere. No year is written here.
-- Replaces: the intake fact source and the quote line of security.d74_intake_proofs_v1, the job filter of security.d74_intake_candidates_v1
--           (a university whose active intakes mapping sets calendar.default_intakes), the receipt of security.d74_intake_batch_v1, the
--           sample rows and verdict of the sample_only branch of security.uni_adapter_mapping_qualify_v2, and the pattern match of
--           security.mapping_qualify_pages_v2 (exact replacements, each found once).
-- Retires: course pages without printed intakes left empty when the university's mapping gives an approved calendar block; {year} patterns
--          that select no page; QUOTE_NOT_ON_PAGE rows never re-proved after their page text arrives.
-- Four new functions, one trigger and one partial index. No table, column, setting or job. Nothing dropped or deleted. Consumer APIs untouched (G3).

create function security.d74_calendar_intakes_v1(p_mapping jsonb, p_year integer, p_output jsonb) returns jsonb
language sql stable set search_path='' as $fn$
  select case
    when jsonb_typeof(p_output->'intakes') = 'array'
         and exists (select from jsonb_array_elements(p_output->'intakes') i where i->>'year' = p_year::text) then p_output->'intakes'
    when coalesce(p_mapping->'calendar'->>'default_intakes', '') = 'true' and jsonb_typeof(p_mapping->'calendar'->'periods') = 'object' then
      coalesce((select jsonb_agg(jsonb_build_object('kind', 'calendar_default', 'period', p.key, 'date', p.value, 'year', p_year, 'campus', '',
                                                    'quote', p_mapping->'calendar'->'quotes'->>p.key,
                                                    'evidence_id', coalesce(p_mapping->'calendar'->'evidence'->p.key->>'id', p_mapping->'calendar'->>'evidence_id'),
                                                    'year_basis', 'calendar') order by p.value, p.key)
                  from jsonb_each_text(p_mapping->'calendar'->'periods') p
                 where pg_input_is_valid(p.value, 'date') and extract(year from p.value::date) = p_year), '[]'::jsonb)
    when jsonb_typeof(p_output->'intakes') = 'array' then p_output->'intakes'
    else '[]'::jsonb end
$fn$;
comment on function security.d74_calendar_intakes_v1(jsonb, integer, jsonb) is
  'CF-247 s1767 (D80): a page''s intake facts; when the page prints none of the year and the mapping sets calendar.default_intakes, one calendar_default fact per calendar period of the year (date, quote and evidence from the calendar block).';
revoke all on function security.d74_calendar_intakes_v1(jsonb, integer, jsonb) from public, anon, authenticated, service_role;

create function security.d74_calendar_default_v1(p_provider uuid, p_year integer, p_fact jsonb) returns jsonb
language plpgsql stable security definer set search_path='' as $fn$
declare
  e record;
  v_text text;
  v_quote text := btrim(coalesce(p_fact->>'quote', ''));
  v_date date := case when pg_input_is_valid(p_fact->>'date', 'date') then (p_fact->>'date')::date end;
  v_q text;
begin
  if v_date is null or extract(year from v_date) <> p_year then return jsonb_build_object('reason', 'CALENDAR_DATE_NOT_IN_QUOTE'); end if;
  select a.id, a.content_hash, a.source_url into e from pipeline.evidence_artifacts a
   where pg_input_is_valid(p_fact->>'evidence_id', 'uuid') and a.id = (p_fact->>'evidence_id')::uuid and a.content_hash ~ '^[0-9a-f]{64}$'
     and (a.entity_id = p_provider or exists (select from catalogue.courses c where c.id = a.entity_id and c.provider_id = p_provider));
  if e.id is null then return jsonb_build_object('reason', 'CALENDAR_EVIDENCE_MISSING'); end if;
  select r.output->>'text' into v_text from pipeline.reader_job_item_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.output->>'text' is not null order by r.recorded_at desc limit 1;
  if v_text is null then return jsonb_build_object('reason', 'CALENDAR_TEXT_MISSING', 'evidence_id', e.id); end if;
  if v_quote = '' or not coalesce(security.gdam_printed_v1(v_text, v_quote), false) then
    return jsonb_build_object('reason', 'CALENDAR_QUOTE_NOT_ON_EVIDENCE', 'evidence_id', e.id);
  end if;
  v_q := lower(regexp_replace(replace(v_quote, ',', ' '), '\s+', ' ', 'g'));
  if not (v_q ~ ('(^|[^0-9])0?' || extract(day from v_date)::int || '([^0-9]|$)')
          and v_q ~ ('(^|[^a-z])(' || lower(to_char(v_date, 'FMMonth')) || '|' || lower(to_char(v_date, 'Mon')) || ')([^a-z]|$)')) then
    return jsonb_build_object('reason', 'CALENDAR_DATE_NOT_IN_QUOTE', 'evidence_id', e.id);
  end if;
  return jsonb_build_object('reason', null, 'basis', 'calendar_default', 'evidence_id', e.id, 'sha256', e.content_hash, 'url', e.source_url,
                            'quote', v_quote, 'date', v_date, 'period', p_fact->>'period');
end $fn$;
comment on function security.d74_calendar_default_v1(uuid, integer, jsonb) is
  'CF-247 s1767 (D80): proves a calendar_default intake on the university''s stored calendar evidence: its page text prints the quote, and the quote prints the date''s day and month in the reporting year; else a typed CALENDAR_* reason.';
revoke all on function security.d74_calendar_default_v1(uuid, integer, jsonb) from public, anon, authenticated, service_role;

create function security.d74_active_mapping_v1(p_provider uuid, p_module text) returns jsonb
language sql stable security definer set search_path='' as $fn$
  select v.mapping from pipeline.mapping_module_state s
    join pipeline.uni_adapter_mapping_versions v on (v.provider_id, v.version) = (s.provider_id, s.active_version)
   where s.provider_id = p_provider and s.module = p_module
$fn$;
comment on function security.d74_active_mapping_v1(uuid, text) is 'CF-247 s1767: the mapping of a university''s active version of one module (D56 state).';
revoke all on function security.d74_active_mapping_v1(uuid, text) from public, anon, authenticated, service_role;

do $proof$
declare
  d text := pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure);
  o1 text := $o$    from pages p cross join lateral jsonb_array_elements(case when jsonb_typeof(p.output->'intakes')='array'
      then p.output->'intakes' else '[]'::jsonb end) with ordinality r(fact,ordinal)$o$;
  n1 text := $n$    from pages p cross join lateral jsonb_array_elements(  -- s1767 (D80): calendar-default rows when the page prints none
      security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,p.output)) with ordinality r(fact,ordinal)$n$;
  o2 text := $o$      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'$o$;
  n2 text := $n$      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence
        security.d74_calendar_default_v1(p_provider,p_year,r.fact)->>'reason',
        case when exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
          and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED' else 'ROW_VERIFIED' end)
      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1767: the D74 intake fact source is not the expected one'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1767: the D74 quote line is not the expected one'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $proof$;

do $candidates$
declare
  d text := pg_get_functiondef('security.d74_intake_candidates_v1(integer,integer)'::regprocedure);
  o text := $o$        and case when jsonb_typeof(r.output->'intakes')='array' then jsonb_array_length(r.output->'intakes')>0 else false end)$o$;
  n text := $n$        and (case when jsonb_typeof(r.output->'intakes')='array' then jsonb_array_length(r.output->'intakes')>0 else false end
          or coalesce(security.d74_active_mapping_v1(p.id,'intakes')->'calendar'->>'default_intakes','')='true'))  -- s1767 (D80)$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1767: the D74 intake candidates are not the expected ones'; end if;
  execute replace(d, o, n);
end $candidates$;

do $receipt$
declare
  d text := pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  o text := $o$              'write','insert','quote',item.quote,'after',intended,$o$;
  n text := $n$              'write','insert','quote',item.quote,'after',intended,
              'calendar',(select security.d74_calendar_default_v1(p_provider,p_year,f)
                            from jsonb_array_elements(security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,'{}'::jsonb)) f
                           where f->>'date'=item.start_date::text and f->>'quote' is not distinct from item.quote limit 1),  -- s1767 (D80)$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1767: the D74 intake receipt is not the expected one'; end if;
  execute replace(d, o, n);
end $receipt$;

do $qualify$
declare
  d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
  o1 text := $o$m as (select sp.evidence_id, z->>'date' d, z->>'quote' q, z->>'period' p from sp cross join jsonb_array_elements(coalesce(sp.o->'intakes', '[]'::jsonb)) z$o$;
  n1 text := $n$m as (select sp.evidence_id, z->>'date' d, z->>'quote' q, z->>'period' p, z->>'kind' k, z fact from sp cross join jsonb_array_elements(security.d74_calendar_intakes_v1(v.mapping, v_year, sp.o)) z$n$;
  o2 text := $o$vd as (select m.*, case when t.t is null then 'no_page_text'$o$;
  n2 text := $n$vd as (select m.*, case when m.k = 'calendar_default' then  -- s1767 (D80): proven on the stored calendar evidence
                       case when security.d74_calendar_default_v1(p_provider, v_year, m.fact)->>'reason' is null then 'ok_calendar' else 'calendar_unproved' end
                     when t.t is null then 'no_page_text'$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1767: the sample rows are not the expected ones'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1767: the sample verdict is not the expected one'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $qualify$;

do $pages$
declare
  d text := pg_get_functiondef('security.mapping_qualify_pages_v2(uuid,integer)'::regprocedure);
  o text := $o$  if v_pat is null then raise exception 'INVALID_INPUT: the version has no url_pattern' using errcode = '22023'; end if;$o$;
  n text := $n$  if v_pat is null then raise exception 'INVALID_INPUT: the version has no url_pattern' using errcode = '22023'; end if;
  v_pat := replace(v_pat, '{year}', security.d74_reporting_year_v1()::text);  -- s1767 (defect 16): {year} is the reporting year, as at runtime$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1767: the qualify page picker is not the expected one'; end if;
  execute replace(d, o, n);
end $pages$;

-- Defect 12: page text arriving re-queues the page's held QUOTE_NOT_ON_PAGE rows.
create index if not exists d74_disposition_quote_recheck_idx on pipeline.d74_row_dispositions (evidence_id) where reason = 'QUOTE_NOT_ON_PAGE';

create function security.d74_quote_recheck_enqueue_v1(p_evidence uuid) returns integer
language plpgsql security definer set search_path='' as $fn$
declare n integer;
begin
  insert into pipeline.d74_official_link_rechecks
    (source_batch_id,provider_id,course_id,field,reporting_year,job_id,evidence_id,source_url,row_number,official_link_id,link_revision)
  select distinct on (x.job_id,x.evidence_id,x.row_number)
    x.batch_id,x.provider_id,x.course_id,x.field,x.reporting_year,x.job_id,x.evidence_id,e.source_url,x.row_number,l.id,
    security.d74_official_link_revision_v1(l.id,l.evidence_id)
  from (
    select distinct on (b.job_id,d.evidence_id,d.row_number,b.field) d.batch_id,d.evidence_id,d.row_number,d.course_id,d.reason,
      b.provider_id,b.job_id,b.reporting_year,b.field
    from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
    where d.evidence_id = p_evidence
    order by b.job_id,d.evidence_id,d.row_number,b.field,b.created_at desc,b.id
  ) x
  join pipeline.evidence_artifacts e on e.id=x.evidence_id
  join catalogue.course_links l on l.course_id=x.course_id and l.url=e.source_url and l.status='active'
    and l.link_type in ('official_course','official')
  where x.reason='QUOTE_NOT_ON_PAGE'
  order by x.job_id,x.evidence_id,x.row_number,l.updated_at desc nulls last,l.id
  on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $fn$;
comment on function security.d74_quote_recheck_enqueue_v1(uuid) is
  'CF-247 s1767 (defect 12): queues a stored page''s latest QUOTE_NOT_ON_PAGE rows (any field) once on the D74 retained-row recheck path.';
revoke all on function security.d74_quote_recheck_enqueue_v1(uuid) from public, anon, authenticated, service_role;

create function security.d74_quote_recheck_tg_v1() returns trigger language plpgsql security definer set search_path='' as $fn$
begin
  if exists (select from pipeline.d74_row_dispositions d where d.evidence_id = new.evidence_id and d.reason = 'QUOTE_NOT_ON_PAGE') then
    perform security.d74_quote_recheck_enqueue_v1(new.evidence_id);
  end if;
  return null;
end $fn$;
comment on function security.d74_quote_recheck_tg_v1() is 'CF-247 s1767 (defect 12): a page_text_v1 result re-queues the page''s held QUOTE_NOT_ON_PAGE rows.';
revoke all on function security.d74_quote_recheck_tg_v1() from public, anon, authenticated, service_role;

create trigger d74_quote_recheck_on_page_text after insert or update of status, output on pipeline.reader_job_results
  for each row when (new.route = 'page_text_v1' and new.status = 'ok') execute function security.d74_quote_recheck_tg_v1();

-- Once: the held rows whose page has text now.
do $backfill$
declare r record; n integer := 0;
begin
  for r in select distinct d.evidence_id from pipeline.d74_row_dispositions d
            where d.reason = 'QUOTE_NOT_ON_PAGE'
              and exists (select from pipeline.reader_job_item_results t where t.evidence_id = d.evidence_id and t.route = 'page_text_v1' and t.status = 'ok')
  loop
    n := n + security.d74_quote_recheck_enqueue_v1(r.evidence_id);
  end loop;
  raise notice 's1767 defect 12 backfill queued % rows', n;
end $backfill$;
