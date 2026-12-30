-- Guards: CF-247 s2342 FeeSchedule-RegisterWithoutCricos, part (a) (COORD-S1 release 573 section 5). Run after the migration's file in one transaction, then rolled back.
-- (1) Every list held today reads as before: the worker's answer, the binding and the preview, today's own definitions side by side with the new ones, on every active list's university.
-- (2) A list of another register is refused at its registration until the Platform Admin's paste; with it (the same statement, in this transaction) the list is registered under its own
--     register, read back with its country and currency, and a university of a country with no active register stays refused.
-- (3) Its rows, from the list's own stored text, by name: each row that is one printed line with one amount for each year of its heading goes to the one course of that exact title; written in
--     the country's currency for the named year, one receipt each, and the receipts validate.
-- (4) Refused or held, each with its reason: last year's amount, a range, words after the name, a table with the year twice, a missing cell, a name on two rows, a code beside a name list, a
--     course of another university. Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
CREATE OR REPLACE FUNCTION security.t2342_old_fee_schedule_bind_v1(p_provider uuid, p_code text, p_title text)
 RETURNS TABLE(course_id uuid, course_cricos text, bound_by text, conflict text, conflict_course uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1804: bind one schedule row to one active course of the provider: by CRICOS, else by the university's own course code read from the course's bound official
-- page address (identity.course_code_pattern). A conflict is returned, never bound.
declare v_code text := upper(btrim(coalesce(p_code, ''))); v_title text := lower(regexp_replace(coalesce(p_title, ''), '[^[:alnum:]]', '', 'g'));
        v_re text := security.mapping_course_code_pattern_v1(p_provider); v_n int; v_c uuid; v_t uuid; v_other text;
begin
  -- the course whose title the row prints (exact letters and digits), when exactly one
  if length(v_title) >= 8 then  -- fixed: a title of fewer than eight letters and digits is too short to name one course
    select (array_agg(c.id))[1] into v_t from catalogue.courses c
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(regexp_replace(c.canonical_title, '[^[:alnum:]]', '', 'g')) = v_title having count(*) = 1;
  end if;
  -- s1990: a row with no code binds by its exact title, unique among the university's active courses
  if v_code = '' then
    if v_t is not null then
      return query select v_t, (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = v_t and lower(cr.scheme) = 'cricos'
                                  and coalesce(cr.status, 'active') = 'active' order by cr.registration_code limit 1), 'exact_title'::text, null::text, null::uuid;
    end if;
    return;
  end if;
  if v_code ~ '^[0-9]{6}[0-9A-Z]$' then
    select count(distinct c.id), (array_agg(distinct c.id))[1] into v_n, v_c from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = v_code;
    if v_n = 1 then
      if v_t is not null and v_t <> v_c then return query select null::uuid, null::text, null::text, 'code_conflicts_bound_page'::text, v_t; return; end if;
      return query select v_c, v_code, 'cricos'::text, null::text, null::uuid; return;
    end if;
    if v_n = 0 and v_t is not null and exists (select 1 from catalogue.course_registrations cr where cr.course_id = v_t and lower(cr.scheme) = 'cricos') then
      return query select null::uuid, null::text, null::text, 'cricos_differs_from_course_page'::text, v_t; return;
    end if;
    return;
  end if;
  if v_re is null then return; end if;
  -- the university's own course code, as the bound official page address prints it
  select count(distinct l.course_id), (array_agg(distinct l.course_id))[1] into v_n, v_c
    from catalogue.course_links l join catalogue.courses c on c.id = l.course_id
   where c.provider_id = p_provider and c.lifecycle_status = 'active' and l.status = 'active' and l.link_type in ('official_course', 'official')
     and upper(substring(l.url from v_re)) = v_code;
  if v_n > 1 then return query select null::uuid, null::text, null::text, 'code_on_several_course_pages'::text, null::uuid; return; end if;
  if v_n = 1 then
    -- the course's own pages must not print a different code, and the row's title must not name another course
    select string_agg(distinct upper(substring(l.url from v_re)), ',') into v_other from catalogue.course_links l
     where l.course_id = v_c and l.status = 'active' and l.link_type in ('official_course', 'official') and upper(substring(l.url from v_re)) <> v_code;
    if v_other is not null or (v_t is not null and v_t <> v_c) then
      return query select null::uuid, null::text, null::text, 'code_conflicts_bound_page'::text, coalesce(v_t, v_c); return;
    end if;
    return query select v_c, (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = v_c and lower(cr.scheme) = 'cricos'
                               order by cr.registration_code limit 1), 'course_code'::text, null::text, null::uuid;
    return;
  end if;
  if v_t is not null and exists (select 1 from catalogue.course_links l where l.course_id = v_t and l.status = 'active' and l.link_type in ('official_course', 'official')
                                    and substring(l.url from v_re) is not null) then
    return query select null::uuid, null::text, null::text, 'code_differs_from_course_page'::text, v_t; return;
  end if;
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_svc_fee_schedule_preview(p_provider_cricos text, p_fee_year integer, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'catalogue', 'pipeline', 'ref'
AS $function$
declare v_provider uuid; v_out jsonb;
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  if jsonb_typeof(p_rows)<>'array' or jsonb_array_length(p_rows)>3000 then raise exception 'rows must be an array of at most 3000'; end if;
  select pr.provider_id into v_provider from catalogue.provider_registrations pr join catalogue.providers p on p.id=pr.provider_id join ref.countries c on c.id=p.country_id
   where c.iso_alpha2='AU' and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)) limit 1;
  if v_provider is null then raise exception 'provider CRICOS not resolved'; end if;
  with r as (
    select upper(btrim(x->>'course_cricos')) code, x->>'title' title, (x->>'amount')::numeric amount, ord
      from jsonb_array_elements(p_rows) with ordinality z(x,ord)
  ), b as (
    select r.*, cr.course_id, cr.conflict cr_conflict, cr.bound_by, c.canonical_title, c.lifecycle_status,
           (select jsonb_build_object('amount',f.amount,'fee_year',f.fee_year,'basis',f.basis) from catalogue.course_fees f
             where f.course_id=cr.course_id and f.fee_type='provider_current_tuition' and coalesce(f.status,'active')='active'
             order by f.fee_year desc nulls last limit 1) cur,
           (select f.amount from catalogue.course_fees f where f.course_id=cr.course_id and f.fee_type='tuition' and f.basis='registered_total_course' and coalesce(f.status,'active')='active' limit 1) cricos_total
      from r left join lateral security.fee_schedule_bind_v1(v_provider, r.code, r.title) cr on true  -- s1804: CRICOS, else the university's own course code
      left join catalogue.courses c on c.id=cr.course_id
  ), d as (
    select b.*, case
      when cr_conflict is not null then 'identity_conflict'
      when course_id is null then 'unbound'
      when lifecycle_status<>'active' then 'course_not_active'
      when cur is null then 'insert'
      when (cur->>'fee_year')::int is null or (cur->>'fee_year')::int < p_fee_year then 'replace_older_year'
      when (cur->>'fee_year')::int > p_fee_year then 'newer_exists'
      when (cur->>'amount')::numeric = amount then 'same'
      else 'conflict_same_year' end action
    from b
  )
  select jsonb_build_object(
    'provider_id',v_provider,'fee_year',p_fee_year,'rows',(select count(*) from d),
    'bound',(select count(*) from d where course_id is not null),
    'bound_by',(select jsonb_object_agg(coalesce(bound_by, 'none'), n) from (select bound_by, count(*) n from d group by 1) z),
    'identity_conflicts',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'title',title,'conflict',cr_conflict)),'[]'::jsonb) from (select * from d where cr_conflict is not null order by ord limit 20) u),
    'actions',(select jsonb_object_agg(action,n) from (select action,count(*) n from d group by 1) a),
    'duplicate_codes',(select count(*) from (select code from d group by code having count(*)>1) q),
    'provider_active_courses',(select count(*) from catalogue.courses c where c.provider_id=v_provider and c.lifecycle_status='active'),
    'amount_range',(select jsonb_build_object('min',min(amount),'max',max(amount)) from d),
    'annual_vs_cricos_total_ratio',(select jsonb_build_object('min',round(min(cricos_total/nullif(amount,0)),2),'max',round(max(cricos_total/nullif(amount,0)),2)) from d where cricos_total is not null),
    'unbound_sample',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'title',title)),'[]'::jsonb) from (select * from d where action='unbound' order by ord limit 10) u),
    'conflict_sample',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'schedule',amount,'current',cur)),'[]'::jsonb) from (select * from d where action in ('conflict_same_year','newer_exists') order by ord limit 10) u),
    'sample',(select coalesce(jsonb_agg(jsonb_build_object('code',code,'title',title,'amount',amount,'action',action,'catalogue_title',canonical_title)),'[]'::jsonb) from (select * from d order by ord limit 8) u)
  ) into v_out;
  return v_out;
end $function$;
CREATE OR REPLACE FUNCTION security.t2342_old_svc_fee_schedule_registrations_v2(p_include_held boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(r.schedule_key, jsonb_strip_nulls(jsonb_build_object('provider_cricos', r.provider_cricos, 'url', r.url, 'fee_year', r.fee_year,
           'basis', r.basis, 'label', r.label, 'format', r.format, 'header', r.header_regex, 'bareAmounts', case when r.bare_amounts then true end, 'amountHeader', r.amount_header_quote, 'codes', to_jsonb(r.codes),
           'captureOnly', case when r.capture_only then true end, 'fee_period', security.fee_schedule_period_v1(r), 'periods_per_year', r.periods_per_year,
           'held', case when r.state = 'held' then true end,
           'rowCode', case when r.row_code <> 'registry' then r.row_code end, 'amountByHeader', case when r.amount_by_header then true end,  -- CF-247 s2225
           'tableHeading', r.table_heading,  -- CF-247 s2234: present only when the registration names its table
           'groupRows', case when security.fee_basis_family_v1(r.basis) = 'total' then true end)))  -- CF-247 s2238: a whole-course total list is read by its group rows
     from pipeline.fee_schedule_registrations r where r.state = 'active' or (p_include_held and r.state = 'held')), '{}'::jsonb);
end $function$;

do $t$
declare
  v_ev uuid := '1be6f057-9623-4071-b677-a900d5995483'; u uuid; v_sha text; v_url text; v_txt text; v_reg jsonb; v_key text; v_rows jsonb; v_all jsonb; v_code text; v_src jsonb; v_app jsonb; v_in jsonb; v_ctx text; v_dig text;
  v_hdr text := '2027 Estimated Fees'; v_h text := 'Course 2026 Fees 2027 Fees'; n int; m int; b int := 0; k int; x jsonb; r record; q record; v_ref text; v_bad int := 0; v_held jsonb; v_t timestamptz; v_ms int; v_val jsonb; v_ex text; v_other uuid; v_paths text;
begin
  select e.content_hash, e.source_url, pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_sha, v_url, u from pipeline.evidence_artifacts e where e.id = v_ev;
  select z.output->>'text' into v_txt from pipeline.reader_job_results z where z.evidence_id = v_ev and z.route = 'page_text_v1' and z.status = 'ok' and z.evidence_sha256 = v_sha order by z.recorded_at desc limit 1;
  -- (1)
  v_t := clock_timestamp();
  if public.svc_fee_schedule_registrations_v2(true) is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(true)
     or public.svc_fee_schedule_registrations_v2(false) is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(false) then raise exception 's2342 (1): a list held today reads differently'; end if;
  for r in select distinct s.provider_cricos, pr.provider_id from pipeline.fee_schedule_registrations s join catalogue.provider_registrations pr on lower(pr.registration_scheme) = 'cricos' and pr.registration_code = s.provider_cricos and pr.status = 'active' where s.state = 'active' loop
    select coalesce(jsonb_agg(jsonb_build_object('course_cricos', y.code, 'title', y.t, 'amount', 30000 + y.o)), '[]'::jsonb) into x from (
      select z.*, row_number() over () o from (select c.course_code code, c.canonical_title t from catalogue.courses c where c.provider_id = r.provider_id and c.lifecycle_status = 'active' order by c.id limit 12) z
      union all select '', z.t, 100 + row_number() over () from (select c.canonical_title t from catalogue.courses c where c.provider_id = r.provider_id and c.lifecycle_status = 'active' order by c.id desc limit 12) z
      union all select 'ZZ99', 'No such course at all', 900 union all select '999999Z', 'No such course', 901) y;
    if public.svc_fee_schedule_preview(r.provider_cricos, 2027, x) is distinct from security.t2342_old_svc_fee_schedule_preview(r.provider_cricos, 2027, x) then raise exception 's2342 (1): the preview differs for %', r.provider_cricos; end if;
    for q in select y->>'course_cricos' c, y->>'title' t from jsonb_array_elements(x) y loop
      if (select jsonb_agg(to_jsonb(z)) from security.fee_schedule_bind_v1(r.provider_id, q.c, q.t) z) is distinct from (select jsonb_agg(to_jsonb(z)) from security.t2342_old_fee_schedule_bind_v1(r.provider_id, q.c, q.t) z) then
        raise exception 's2342 (1): % "%" binds differently', q.c, q.t; end if;
      b := b + 1;
    end loop;
  end loop;
  v_ms := round(1000 * extract(epoch from clock_timestamp() - v_t));
  -- (2)
  begin perform security.fee_schedule_register_v1(u, v_url, 2027, 'annual', 'year', 's2342 rolled-back proof', 's2342 rolled-back proof', 'active', 'html'); v_ref := null; exception when check_violation then v_ref := sqlerrm; end;
  if v_ref is null then raise exception 's2342 (2): a code of another register passed before the paste'; end if;
  alter table pipeline.fee_schedule_registrations drop constraint fee_schedule_registrations_provider_cricos_check, add constraint fee_schedule_registrations_provider_cricos_check check (case when provider_register = 'cricos' then provider_cricos ~ '^[0-9]{5}[A-Z]$' else provider_cricos ~ '^[0-9A-Z]{2,40}$' end);
  v_reg := security.fee_schedule_register_v1(u, v_url, 2027, 'annual', 'year', 's2342 rolled-back proof', 's2342 rolled-back proof', 'active', 'html'); v_key := v_reg->>'schedule_key';
  if v_reg->>'registered' is distinct from 'true' then raise exception 's2342 (2): %', v_reg; end if;
  select s.provider_cricos into v_code from pipeline.fee_schedule_registrations s where s.schedule_key = v_key and s.provider_register = any (security.provider_register_schemes_v1(u));
  begin perform security.fee_schedule_registration_rows_by_title_set_v1(v_key, true, 's2342 rolled-back proof'); v_ref := null; exception when others then v_ref := sqlerrm; end;
  if v_ref is null or v_ref not like '%own column first%' then raise exception 's2342 (2): by name without the year''s column: %', v_ref; end if;
  perform security.fee_schedule_registration_amount_header_set_v1(v_key, v_hdr, 's2342 rolled-back proof: header');
  perform security.fee_schedule_registration_rows_by_title_set_v1(v_key, true, 's2342 rolled-back proof: rows by name');
  x := public.svc_fee_schedule_registrations_v2(true)->v_key;
  if x->>'rowsByTitle' is distinct from 'true' or x->>'country' is distinct from (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = u)
     or x->>'currency' is distinct from (select c.default_currency_code from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = u) or x->>'register' is null then raise exception 's2342 (2): read back %', x; end if;
  v_paths := 'layer2/' || (x->>'country') || '/fee-schedules/' || v_code || '/2027/' || v_sha || '.html';
  if (public.svc_fee_schedule_capture_v1(v_code, 2027, v_paths, v_url, v_sha, v_key, 1, 'text/html')->>'evidence_id')::uuid is distinct from v_ev then raise exception 's2342 (2): the stored copy of the same bytes is not reused'; end if;
  if (public.svc_fee_schedule_registrations_v2(true) - v_key) is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(true) - v_key then raise exception 's2342 (2): another list reads differently'; end if;
  -- (3) every printed line that ends in amounts, the name in front, the last amount of the line's second half's first cell: what a reader hands on, right or wrong
  perform security.reader_rule_set_v1('provider', u, 'all', 'identity_title_ignore_patterns', '["\\s*\\(Level [0-9]+\\)\\s*$", "\\s+\\((B|M)[A-Z][A-Za-z]*\\)\\s*$"]'::jsonb, 's2342 rolled-back proof');
  v_dig := security.fee_schedule_rules_digest_v1(u); v_ctx := 'International Tuition Fees and Costs' || E'\n' || 'Qualification 2026 Estimated Fees 2027 Estimated Fees';
  select jsonb_agg(jsonb_build_object('title', z.m[1], 'amount', translate(z.a[case when cardinality(z.a) >= 3 then 3 else cardinality(z.a) end], '$,', '')::numeric, 'quote', z.l, 'rules_digest', v_dig, 'course_cricos', '') order by z.o) into v_all
    from (select y.*, regexp_split_to_array(btrim(y.m[2]), ' ') a from (select l.x l, l.o o, regexp_match(l.x, '^([^$]+?)((?: [$][0-9,]+)+)$') m from regexp_split_to_table(v_txt, E'\n') with ordinality l(x, o)) y where y.m is not null) z;
  select jsonb_agg(y) into v_rows from jsonb_array_elements(v_all) y where security.fee_schedule_title_row_check_v1(v_txt, v_hdr, 2027, y->>'title', (y->>'amount')::numeric, y->>'quote') is null and (select f.course_id from security.fee_schedule_bind_v1(u, '', y->>'title') f) is not null;
  n := coalesce(jsonb_array_length(v_rows), 0); if n < 5 then raise exception 's2342 (3): only % of % rows are proved and named', n, jsonb_array_length(v_all); end if;
  v_src := security.fee_schedule_source_register_v1(v_key, public.svc_fee_schedule_registrations_v2(false)->v_key, v_ev, v_sha, v_rows);
  if v_src->>'registered' is distinct from 'true' then raise exception 's2342 (3): not qualified: % rows %', v_src, left(v_rows::text, 1500); end if;
  -- (4) before the write
  select y into x from jsonb_array_elements(v_rows) y where y->>'title' like 'Bachelor of%' limit 1;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(x || jsonb_build_object('amount', translate((regexp_match(x->>'quote', '[$][0-9,]+'))[1], '$,', '')::numeric)));
  if v_app->'title_held'->0->>'reason' is distinct from 'AMOUNT_NOT_IN_YEAR_COLUMN' then raise exception 's2342 (4): last year''s amount: %', left(v_app::text, 500); end if;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(x || jsonb_build_object('course_cricos', 'ZZ99')));
  if v_app->>'reason' is distinct from 'TITLE_LIST_FORM_NOT_BUILT' then raise exception 's2342 (4): a code on a list of names: %', left(v_app::text, 500); end if;
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, jsonb_build_array(x, x));
  if v_app->'title_held'->0->>'reason' is distinct from 'NAME_ON_TWO_ROWS' or jsonb_array_length(v_app->'title_held') <> 2 then raise exception 's2342 (4): a name on two rows: %', left(v_app::text, 500); end if;
  for q in select * from (values
      ('Course One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006', null),
      ('Course One', 44006, 'Course One | $ 41,910 | $ 44,006', v_h || E'\nCourse Two $1,910 $4,006\n\nCourse One  $41,910 $44,006', null),
      ('Course One', 41910, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006', 'AMOUNT_NOT_IN_YEAR_COLUMN'),
      ('Course One', 44342, 'Course One $32,400 - $42,230 $34,020 - $44,342', v_h || E'\nCourse One $32,400 - $42,230 $34,020 - $44,342', 'WORDS_BESIDE_THE_AMOUNTS'),
      ('Course One', 44006, 'Course One all subjects $41,910 $44,006', v_h || E'\nCourse One all subjects $41,910 $44,006', 'WORDS_BESIDE_THE_AMOUNTS'),
      ('Course One', 44006, 'Course One $44,006', v_h || E'\nCourse One $44,006', 'CELLS_DO_NOT_MATCH_HEADING'),
      ('Course One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006\nHome students\nCourse One $41,910 $44,006', 'ROW_NOT_ONE_PRINTED_LINE'),
      ('Course One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse Two $41,910 $44,006\nHome students\nCourse One $41,910 $44,006', 'HEADING_NOT_ABOVE_ROW'),
      ('Course One', 44006, 'Course One $41,910 $44,006', E'Course One $41,910 $44,006\n' || v_h, 'HEADING_NOT_ABOVE_ROW'),
      ('Course One', 44006, 'Course One $41,910 $44,006', E'Course 2026 Fees 2027 Fees 2027 Fees\nCourse One $41,910 $44,006', 'HEADING_NOT_ABOVE_ROW'),
      ('Course One', 44006, 'Course One $41,910 $44,006', E'Course 2027 Total 2027 Fees\nCourse One $41,910 $44,006', 'YEAR_COLUMN_NOT_ONE'),
      ('One', 44006, 'Course One $41,910 $44,006', v_h || E'\nCourse One $41,910 $44,006', 'NAME_NOT_AT_ROW_START'),
      ('Course One', 44006, 'Course One $41,910 $44,006', '', 'LIST_TEXT_NOT_READ')) w(t, a, qt, txt, want) loop
    v_ref := security.fee_schedule_title_row_check_v1(q.txt, '2027 Fees', 2027, q.t, q.a, q.qt); k := coalesce(k, 0) + 1;
    if v_ref is distinct from q.want then raise exception 's2342 (4): case % gives % and not %', k, v_ref, q.want; end if;
  end loop;
  if security.fee_schedule_title_row_check_v1(v_h || E'\nCourse One $41,910 $44,006', 'Fees', 2027, 'Course One', 44006, 'Course One $41,910 $44,006') is distinct from 'YEAR_COLUMN_NOT_NAMED' then raise exception 's2342 (4): a column with no year'; end if;
  -- (3) the write: every row, the unproved ones too
  v_app := public.svc_fee_schedule_apply_verified_v1(v_code, 2027, v_key, v_ev, v_sha, v_ctx, v_all);
  n := coalesce((v_app->>'applied')::int, 0); if n < 1 then raise exception 's2342 (3): nothing written: % rows %', left(v_app::text, 1800), left(v_rows::text, 900); end if;
  select jsonb_object_agg(z.w, z.c) into v_held from (select h->>'reason' w, count(*) c from jsonb_array_elements(v_app->'title_held') h group by 1) z;
  select count(*), min(c.canonical_title || ' ' || f.amount || ' ' || f.currency_code || ' ' || f.fee_year || ' ' || f.basis) into m, v_ex from pipeline.admin_control_events e join catalogue.course_fees f on f.id::text = e.target join catalogue.courses c on c.id = f.course_id and c.provider_id = u
    join jsonb_array_elements(v_all) y on y->>'quote' = e.detail->>'quote'
   where e.id in (select y2::bigint from jsonb_array_elements_text(v_app->'receipts') y2) and f.status = 'active' and f.fee_year = 2027 and f.evidence_id = v_ev and f.amount = (y->>'amount')::numeric
     and f.currency_code = (select c2.default_currency_code from catalogue.providers p join ref.countries c2 on c2.id = p.country_id where p.id = u)
     and (select z.course_id from security.fee_schedule_bind_v1(u, '', y->>'title') z) = f.course_id
     and security.fee_schedule_title_row_check_v1(v_txt, v_hdr, 2027, y->>'title', f.amount, y->>'quote') is null;
  if m <> n then raise exception 's2342 (3): % of % receipts stand on their own printed row', m, n; end if;
  select jsonb_agg(security.pilot_write_validate_v1(y::bigint)) into v_val from (select y from jsonb_array_elements_text(v_app->'receipts') y limit 3) z;
  select x2.id into v_other from catalogue.courses x2 where x2.provider_id <> u and x2.lifecycle_status = 'active' limit 1;
  begin
    perform public.svc_coursefacts_apply_record((v_app->'native_result'->>'source_id')::uuid, v_ev, v_code, 'T:x', 's2342:x', v_url, v_sha, jsonb_build_object('fee_amount', 1000, 'fee_year', 2027, 'fee_basis', 'annual', 'currency_code', 'XXX', 'audience', 'international', 'identity_match', true, 'bound_course_id', v_other), false); v_ref := null;
  exception when others then v_ref := sqlerrm; end;
  if v_ref is null or v_ref not like '%course register code not resolved%' then raise exception 's2342 (4): a course of another university: %', v_ref; end if;
  if public.svc_fee_schedule_registrations_v2(true) - v_key is distinct from security.t2342_old_svc_fee_schedule_registrations_v2(true) - v_key then raise exception 's2342: another registered list reads differently'; end if;
  raise exception 'CF-DBTEST-PASSED s2342: every list held today reads as before, % bindings and every preview equal side by side (% ms); another register refused before the paste, registered after it; % printed rows, held %, not of one course or already this year the rest; written % (for example %), qualified by % (compared %, agreed %); validated %; writer: %',
    b, v_ms, jsonb_array_length(v_all), v_held, n, v_ex, v_src->'preview'->>'bound', v_src->'preview'->>'compared', v_src->'preview'->>'agreed', left(v_val::text, 900), left((v_app->'native_result')::text, 700);
end $t$;
