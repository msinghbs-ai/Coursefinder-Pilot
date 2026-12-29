-- CF-247 s2269 Entry-CountryRowsOnCoursePage (named and approved by COORD-S1 under item 2 of 26 Dec 2026, release 439 section 4; author lane S1-Build-3; S1-Build
-- numbers, merges and deploys). Generic engine: no country, university, address, qualification, label, mark or scale is written here.
--   Some universities print the entry mark of a country's qualification on each course's own page (a label with its mark below it, or in one sentence). The
--   entry matrix already holds course rows by country and both v3 feeds take them first, but only a prospectus table could fill them.
--   (1) rule key aer.course_country_rows: which labels a university prints, each with its country, scale and where the mark stands; optionally the wording
--       that prints the intake year, and the explanation lines under a repeated label that state no mark. No value: the university is not read.
--   (2) the reading is the reader container's (MANDATE-V743 section 2 rule 3; COORD-S1 release 447 section 1): operation course_country_rows reads the page
--       text the shared reader stored, by that rule, on the route of s2264 (ondemand-reader-callback, action ops_read; the signed answer is stored once).
--       One mark for each label on the page; two different marks, a mark that is no plain number or only part of one, or a sign that contradicts the scale is
--       held. No signed answer: held by name. There is no database reading. security.entry_country_rows_rule_v1 checks a value when it is saved.
--   (3) security.admit_now_country_rows_proofs_v1: read only. The course's bound page on the university's own site, its identity exactly this course (GOLD2), a
--       complete signed page text on the copy's own bytes, the international view proved by the fields reading of the same bytes, no not_offered wording, the
--       container's signed answer on exactly this text, course and rule with every quote at its place, the printed year (when configured) the reporting
--       year, no lock, no course override answering first, no other live row for the country, not withdrawn from this very copy.
--   (4) security.admit_now_country_rows_v1: writes the verified rows, each with its exact quote, the whole printed line and one reversible receipt, publishes
--       the course and reads both feeds back: the same qualification, mark and scale in one row, or nothing is kept. The reverse is the governed route that
--       exists: security.entry_matrix_row_withdraw_v1. (public.svc_entry_matrix_record files a course row by a printed title, linked later; these rows are
--       proved on the course's own page.)
--   Nothing runs by itself: no job, schedule or setting. No value is written by this migration.
-- Consumer API: untouched (G3); the feeds read the entry matrix as before. Nothing dropped or deleted. No table. No temporary objects. Spend: none.
-- Replaces: security.reader_rule_check_v1 (one branch: the new key's format), security.untether_op_version_v1, security.untether_op_field_v1, security.untether_op_cases_v1,
--   security.untether_op_shape_v1, security.untether_op_reads_rows_v1 (one line each: this operation)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2269-entry-country-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2269_entry_country_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure) is distinct from '332b6c11b5ffae716eed319e5636e71e' then
    raise exception 's2269 pre-flight: security.reader_rule_check_v1 is not the live definition this change replaces'; end if;
  if to_regprocedure('security.untether_op_field_v1(text)') is null or to_regclass('pipeline.untether_op_answers') is null then
    raise exception 's2269 pre-flight: the store of signed answers (s2264, s2267, s2253) is not in place'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('aer', 'course_country_rows', 'Entry marks by country on course pages',
        'The qualification labels the university prints on its own course pages with their entry marks. One line per label: "row:<country code>|<scale>|<below or beside>|<qualification name>=<regular expression>" (scale: percentage, points, aggregate, gpa or rank). below: the expression is the whole label line and the mark is the whole next line. beside: label and mark are on one line and the first capture group is the mark. Optional "year=<regular expression>": its first capture group is the intake year the marks are printed for; a page printing another year, or none, is held. Optional "note=<regular expression>": a whole line that explains a label printed above it (how an average is worked out) and states no mark; that place is set aside. Any other line that is no number, and two different marks for one label, hold the page. No value: the university is not read.',
        'text_list', null, 1, 'lines', 'reader container operation course_country_rows; security.admit_now_country_rows_proofs_v1 (s2269 Entry-CountryRowsOnCoursePage)', true, 93, 'CF-247 s2269 Entry-CountryRowsOnCoursePage (COORD-S1 release 439 section 4)')
on conflict (field, rule_key) do nothing;

create or replace function security.entry_country_rows_rule_v1(p_rule jsonb)
returns jsonb language plpgsql immutable set search_path to ''
as $function$
-- the value of aer.course_country_rows read into its rows and year wording; problem names the first line that does not fit the format
declare x text; v_role text; v_re text; f text[]; v_rows jsonb := '[]'::jsonb; v_years jsonb := '[]'::jsonb; v_notes jsonb := '[]'::jsonb; v_bad text;
begin
  if jsonb_typeof(p_rule) is distinct from 'array' then return jsonb_build_object('problem', 'a list of lines is needed'); end if;
  for x in select e from jsonb_array_elements_text(p_rule) e loop
    v_role := btrim(split_part(x, '=', 1)); v_re := btrim(substr(x, strpos(x, '=') + 1)); v_bad := null;
    if strpos(x, '=') = 0 or v_re = '' then v_bad := 'needs a role, = and a regular expression';
    else
      begin perform '' ~* v_re; exception when others then v_bad := 'the regular expression is not valid'; end;
    end if;
    if v_bad is null and v_role = 'year' then
      if v_re !~ '\((?!\?)' then v_bad := 'the year needs a capture group'; else v_years := v_years || to_jsonb(v_re); end if;
    elsif v_bad is null and v_role = 'note' then v_notes := v_notes || to_jsonb(v_re);
    elsif v_bad is null and left(v_role, 4) = 'row:' then
      f := array(select btrim(y) from unnest(string_to_array(substr(v_role, 5), '|')) with ordinality u(y, o) order by u.o);
      if cardinality(f) <> 4 then v_bad := 'a row names country|scale|place|qualification';
      elsif f[1] !~ '^[A-Z]{2}$' then v_bad := 'the country is its two-letter code';
      elsif f[2] not in ('percentage', 'points', 'aggregate', 'gpa', 'rank') then v_bad := 'the scale is percentage, points, aggregate, gpa or rank';
      elsif f[3] not in ('below', 'beside') then v_bad := 'the place is below or beside';
      elsif f[4] = '' then v_bad := 'the qualification has a name';
      elsif f[3] = 'beside' and v_re !~ '\((?!\?)' then v_bad := 'a mark beside its label needs a capture group';
      else v_rows := v_rows || jsonb_build_object('country', f[1], 'scale', f[2], 'place', f[3], 'qualification', f[4], 're', v_re); end if;
    elsif v_bad is null then v_bad := 'the role is row:..., year or note'; end if;
    if v_bad is not null then return jsonb_build_object('problem', left(x, 120) || ': ' || v_bad); end if;
  end loop;
  if jsonb_array_length(v_rows) = 0 then return jsonb_build_object('problem', 'at least one row line is needed'); end if;
  return jsonb_build_object('rows', v_rows, 'years', v_years, 'notes', v_notes);
end $function$;
comment on function security.entry_country_rows_rule_v1(jsonb) is 'CF-247 s2269: reads and checks a value of the rule key aer.course_country_rows. Pure.';

create or replace function security.untether_course_country_rows_keys_v1(p_provider uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the operation's rule key (op-course-country-rows.ts KEYS) as the university holds it; null while it has no value that can be used
  select jsonb_build_object('aer.course_country_rows', k.v) from (select security.reader_rule_v1(p_provider, 'aer', 'course_country_rows', null) v) k
   where jsonb_typeof(k.v) = 'array' and not security.entry_country_rows_rule_v1(k.v) ? 'problem'
$function$;
comment on function security.untether_course_country_rows_keys_v1(uuid) is 'CF-247 s2269: the rule key the operation course_country_rows is asked with; null while it has no usable value.';

create or replace function security.untether_course_country_rows_ref_v1(p_keys jsonb, p_text text, p_input jsonb)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the stored page text, the course asked for and the rule key
  select jsonb_build_object('kind', 'course_country_rows', 'copy', encode(sha256(convert_to(p_text, 'UTF8')), 'hex'),
           'key', encode(sha256(convert_to(p_input ->> 'course', 'UTF8')), 'hex'), 'registration', encode(sha256(convert_to(p_input::text, 'UTF8')), 'hex'),
           'rules', encode(sha256(convert_to(p_keys::text, 'UTF8')), 'hex'))
   where p_text is not null and p_input is not null and p_keys is not null
$function$;
comment on function security.untether_course_country_rows_ref_v1(jsonb, text, jsonb) is 'CF-247 s2269: the digests one course_country_rows reading is proved on.';

create or replace function security.untether_course_country_rows_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer as the proofs read it: a hold, or each label, and each code of the page, with the place and words of its own span; one without that span gives null. It parses nothing
  with a as (select p_answer -> 'result' res, case when jsonb_typeof(p_answer -> 'spans') = 'array' then p_answer -> 'spans' else '[]'::jsonb end spans),
  w as (select n, e, (select s from jsonb_array_elements(a.spans) s where s ->> 'id' = e ->> 'span' limit 1) s
          from a, jsonb_array_elements(case when jsonb_typeof(a.res -> 'rows') = 'array' then a.res -> 'rows' else '[]'::jsonb end) with ordinality z(e, n)),
  k as (select n, e, (select s from jsonb_array_elements(a.spans) s where s ->> 'id' = e ->> 'span' limit 1) s
          from a, jsonb_array_elements(case when jsonb_typeof(a.res -> 'codes') = 'array' then a.res -> 'codes' else '[]'::jsonb end) with ordinality z(e, n)),
  c as (select coalesce(jsonb_agg((k.e - 'span') || jsonb_build_object('start', (k.s ->> 'start')::int + 1, 'length', (k.s ->> 'end')::int - (k.s ->> 'start')::int, 'quote', k.s -> 'text') order by k.n), '[]'::jsonb) codes,
               coalesce(bool_and(k.s is not null and strpos(upper(k.s ->> 'text'), k.e ->> 'own') > 0 and (k.e ->> 'beside' is null or strpos(upper(k.s ->> 'text'), k.e ->> 'beside') > 0)), true) backed from k)
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not coalesce(a.res ? 'hold', false) or not c.backed then null
    when jsonb_typeof(a.res -> 'hold') = 'string' then jsonb_strip_nulls(jsonb_build_object('hold', a.res -> 'hold', 'detail', a.res -> 'detail', 'codes', c.codes))
    when jsonb_typeof(a.res -> 'rows') is distinct from 'array' or exists (select 1 from w where jsonb_typeof(w.e -> 'hold') = 'null'
           and (w.s is null or strpos(w.s ->> 'text', w.e ->> 'mark') = 0 or (w.s ->> 'end')::int <= (w.s ->> 'start')::int or jsonb_typeof(w.e -> 'value') is distinct from 'number')) then null
    else jsonb_build_object('hold', null, 'year', a.res -> 'year', 'codes', c.codes, 'rows', coalesce((select jsonb_agg((w.e - 'span' - 'percent')
           || case when jsonb_typeof(w.e -> 'hold') = 'null' then jsonb_build_object('unit_printed', w.e -> 'percent', 'start', (w.s ->> 'start')::int + 1, 'length', (w.s ->> 'end')::int - (w.s ->> 'start')::int,
                                                                                       'quote', w.s -> 'text') else '{}'::jsonb end order by w.n) from w), '[]'::jsonb)) end
    from a, c
$function$;
comment on function security.untether_course_country_rows_shape_v1(jsonb) is 'CF-247 s2269: a course_country_rows answer with the place and words of each span; it parses and fills nothing.';

create or replace function security.course_country_rows_page_v1(p_provider uuid, p_course uuid, p_keys jsonb)
returns table(evidence_id uuid, source_url text, content_hash text, storage_path text, valid_to timestamptz, job_id uuid, printed text, input jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- one course's bound copy, the newest complete page text read on its bytes, and what the container is asked about it. Used by the list of readings to ask
  -- for and by the proofs, so the two can never differ
  select g.evidence_id, e.source_url, e.content_hash, e.storage_path, e.valid_to::timestamptz, t.job_id, t.printed, q.input, security.untether_course_country_rows_ref_v1(p_keys, t.printed, q.input)
    from (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = p_course and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
    join pipeline.evidence_artifacts e on e.id = g.evidence_id
    left join lateral (select r.job_id, r.output ->> 'text' printed from pipeline.reader_job_results r
                        where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash and security.page_text_complete_v1(e.id, e.content_hash)
                        order by r.recorded_at desc, r.job_id limit 1) t on nullif(t.printed, '') is not null
    cross join (select jsonb_build_object('course', p_course, 'width', 300) input) q  -- fixed: the quote column's own width
$function$;
comment on function security.course_country_rows_page_v1(uuid, uuid, jsonb) is 'CF-247 s2269: one course''s bound copy with its complete page text and the question the reader container is asked about it.';

create or replace function security.untether_course_country_rows_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every active course of the university that has a page text; intake_id holds the course (the lists' shared column). today is null: the database has no reading
  with k as materialized (select security.untether_course_country_rows_keys_v1(p_provider) keys)
  select pg.evidence_id, c.id, pg.printed, k.keys, pg.input, pg.ref, null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active'
    cross join lateral security.course_country_rows_page_v1(p_provider, c.id, k.keys) pg
   where pg.printed is not null and security.provider_page_host_v1(p_provider, pg.source_url) = 'own'
$function$;
comment on function security.untether_course_country_rows_requests_v1(uuid) is 'CF-247 s2269: every course_country_rows reading of one university. Reads only.';

create or replace function security.admit_now_country_rows_proofs_v1(p_courses uuid[])
returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, country_code text, qualification text, scale text, mark text, mark_value numeric, unit_printed boolean,
              intake_year integer, quote text, start_at integer, reason text, detail jsonb)
language plpgsql stable security definer set search_path to ''
as $function$
declare r record; pg record; x jsonb; v_loc jsonb; v_keys jsonb; v_job uuid; v_reason text; v_ident jsonb; v_aud jsonb; v_build text := security.reader_build_intended_v1() ->> 'build'; v_signed jsonb; v_year int := security.d74_reporting_year_v1(); v_live jsonb; v_cc uuid;
begin
  for r in
    select u.id rid, c.id, c.provider_id pid, c.lifecycle_status, g.ev, e.source_url, e.content_hash, e.storage_path, e.valid_to
      from (select distinct z id from unnest(coalesce(p_courses, '{}'::uuid[])) z where z is not null) u
      left join catalogue.courses c on c.id = u.id
      left join lateral (select gg.evidence_id ev from pipeline.coverage_course_pages gg where gg.course_id = u.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g on true
      left join pipeline.evidence_artifacts e on e.id = g.ev
     order by c.provider_id, u.id
  loop
    v_job := null; v_loc := null; v_ident := null; v_aud := null; v_signed := null; pg := null;
    v_keys := security.untether_course_country_rows_keys_v1(r.pid);
    select z.* into pg from security.course_country_rows_page_v1(r.pid, r.id, v_keys) z;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when v_keys is null then 'RULE_NOT_SET'
      when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = r.id or m.entity = 'provider' and m.entity_id = r.pid)
                      and m.field in ('entry_matrix', 'entry_requirements', 'all')) then 'MANUAL_LOCK'
      when r.ev is null then 'NO_BOUND_PAGE'
      when r.storage_path is null or coalesce(r.content_hash, '') !~ '^[0-9a-f]{64}$' or r.valid_to <= now() then 'COPY_NOT_OPEN'
      when security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own' then 'COPY_NOT_OWN_HOST'
      when security.d74_domestic_course_url_v2(r.pid, r.source_url) then 'DOMESTIC_VIEW_SELECTED' end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, r.ev) i;
      if (v_ident ->> 'n')::int <> 1 or (v_ident ->> 'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; end if;
    end if;
    if v_reason is null then
      -- the international view: the newest fields reading of this copy's own bytes says so
      if (select f.output -> 'international_view' from pipeline.reader_job_results f where f.evidence_id = r.ev and f.route = 'fields_v1' and f.status = 'ok' and f.evidence_sha256 = r.content_hash
           order by f.recorded_at desc limit 1) is distinct from 'true'::jsonb then v_reason := 'INTERNATIONAL_VIEW_NOT_PROVED'; end if;
    end if;
    if v_reason is null then
      v_aud := security.page_audience_outcome_v1(r.pid, r.ev);
      if v_aud is not null then v_reason := 'AUDIENCE_' || upper(coalesce(v_aud ->> 'outcome', 'unread')); end if;
    end if;
    if v_reason is null then
      v_job := pg.job_id;
      if pg.printed is null then v_reason := 'PAGE_TEXT_NOT_READ'; end if;
    end if;
    if v_reason is null then
      -- the container's signed reading of exactly this text, course and rule, on the confirmed reader build. There is no other reading
      select security.untether_course_country_rows_shape_v1(a.answer) into v_loc from pipeline.untether_op_answers a
       where a.operation = 'course_country_rows' and a.copy_digest = pg.ref ->> 'copy' and a.registration = pg.ref ->> 'registration' and a.rule_set_version = pg.ref ->> 'rules' and a.reader_build = v_build;
      v_signed := pg.ref || jsonb_build_object('operation', 'course_country_rows', 'reader_build', v_build);
      v_reason := case when v_loc is null then 'NO_SIGNED_READING' when exists (select 1 from jsonb_array_elements(v_loc -> 'codes') k where substr(pg.printed, (k ->> 'start')::int, (k ->> 'length')::int) is distinct from k ->> 'quote') then 'SIGNED_READING_NOT_ON_COPY'
                       when v_loc ->> 'hold' is not null then v_loc ->> 'hold'
                       when exists (select 1 from jsonb_array_elements(v_loc -> 'rows') w where w ->> 'hold' is null
                                       and (substr(pg.printed, (w ->> 'start')::int, (w ->> 'length')::int) is distinct from w ->> 'quote' or length(w ->> 'quote') > (pg.input ->> 'width')::int
                                            or w ? 'line' and strpos(pg.printed, w ->> 'line') = 0)) then 'SIGNED_READING_NOT_ON_COPY'
                       when jsonb_typeof(v_loc -> 'year') = 'number' and (v_loc ->> 'year')::int is distinct from v_year then 'YEAR_NOT_CURRENT' end;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := r.ev; job_id := v_job; url := r.source_url;
    country_code := null; qualification := null; scale := null; mark := null; mark_value := null; unit_printed := null; intake_year := null; quote := null; start_at := null;
    if v_reason is not null then
      reason := v_reason; detail := coalesce(v_aud, case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident end, v_loc - 'rows' - 'codes');
      return next; continue;
    end if;
    for x in select e from jsonb_array_elements(v_loc -> 'rows') e loop
      country_code := x ->> 'country'; qualification := x ->> 'qualification'; scale := x ->> 'scale'; mark := x ->> 'mark'; mark_value := (x ->> 'value')::numeric;
      unit_printed := (x ->> 'unit_printed')::boolean; intake_year := (v_loc ->> 'year')::int; quote := x ->> 'quote'; start_at := (x ->> 'start')::int; detail := null; reason := x ->> 'hold';
      if reason is not null then detail := x - 'hold'; return next; continue; end if;
      select k.id into v_cc from ref.countries k where k.iso_alpha2 = x ->> 'country';
      if v_cc is null then reason := 'COUNTRY_UNKNOWN'; return next; continue; end if;
      -- live rows of this course and country: this route's own row of the same qualification, or any other row
      select jsonb_agg(jsonb_build_object('id', p.id, 'mark', p.min_grade, 'value', p.min_value, 'scale', p.grade_scale, 'year', p.intake_year, 'qualification', p.qualification_name,
                                          'own', p.provenance ->> 'contract' = 's2269')) into v_live
        from catalogue.provider_entry_matrix p where p.course_id = r.id and p.status = 'active' and p.country_code = x ->> 'country'
         and (p.provenance ->> 'contract' is distinct from 's2269' or lower(btrim(p.qualification_name)) = lower(x ->> 'qualification'));
      reason := case
        when security.entry_resolve_v1(r.id, x ->> 'country') ->> 'step' = '1' then 'COURSE_OVERRIDE_FIRST'  -- the course's own override answers first: a new row would not show
        when exists (select 1 from jsonb_array_elements(coalesce(v_live, '[]'::jsonb)) l where not coalesce((l ->> 'own')::boolean, false)) then 'OTHER_LIVE_ROW'
        when exists (select 1 from jsonb_array_elements(coalesce(v_live, '[]'::jsonb)) l where (l ->> 'value')::numeric = mark_value and l ->> 'scale' = scale and l ->> 'year' is not distinct from v_loc ->> 'year') then 'ALREADY'
        when v_live is not null then 'DIFFERENT_LIVE_MARK'
        when exists (select 1 from catalogue.provider_entry_matrix w where w.course_id = r.id and w.country_code = x ->> 'country' and w.status = 'inactive' and w.withdrawal_reason is not null
                        and w.evidence_id = r.ev and lower(btrim(w.qualification_name)) = lower(x ->> 'qualification')) then 'WITHDRAWN_FROM_THIS_COPY'
        else 'ROW_VERIFIED' end;
      detail := case when reason in ('OTHER_LIVE_ROW', 'DIFFERENT_LIVE_MARK') then v_live when reason = 'ROW_VERIFIED' then jsonb_strip_nulls(jsonb_build_object('signed_reading', v_signed, 'more', jsonb_build_object('line', x -> 'line'))) end;
      return next;
    end loop;
  end loop;
end $function$;
comment on function security.admit_now_country_rows_proofs_v1(uuid[]) is 'CF-247 s2269: the entry marks by country each named course''s own bound page prints, with every check of the writer and the reason of each hold. Reads only.';

create or replace function security.admit_now_country_rows_v1(p_courses uuid[], p_reason text, p_preview boolean default true)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- writes the verified rows of security.admit_now_country_rows_proofs_v1 (a preview writes nothing); each row has its exact quote and one receipt
declare
  item record; v_disp text; v_msg text; v_row jsonb; v_event bigint; v_counts jsonb := '{}'::jsonb; v_rows jsonb := '[]'::jsonb; v_done uuid[] := '{}'; v_pub jsonb; v_feed jsonb := '{}'::jsonb; c record; v3 jsonb;
  v_max int := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023'; end if;
  for item in select * from security.admit_now_country_rows_proofs_v1(p_courses) loop
    v_disp := item.reason; v_row := null; v_event := null; v_msg := null;
    if v_disp = 'ROW_VERIFIED' and not p_preview then
      begin
        insert into catalogue.provider_entry_matrix as t (provider_id, course_id, course_label, matrix_kind, level_label, study_level_id, country_id, country_code, qualification_name, min_grade, min_value,
                                                          grade_scale, conditions, audience, edition, intake_year, quote, source_url, evidence_id, content_hash, confidence, as_at, status, provenance)
        select item.provider_id, item.course_id, k.canonical_title, 'course_minimum', l.name, k.study_level_id, y.id, item.country_code, item.qualification, item.mark, item.mark_value,
               item.scale, jsonb_build_object('audience', 'international', 'reader', 'course_country_rows', 'unit_printed', item.unit_printed) || coalesce(item.detail -> 'more', '{}'::jsonb), 'international', item.intake_year::text, item.intake_year, item.quote, item.url,
               e.id, e.content_hash, 1, coalesce(e.captured_at::date, current_date), 'active',
               jsonb_build_object('route', 'security.admit_now_country_rows_v1', 'contract', 's2269', 'rule', 'aer.course_country_rows', 'reading', item.job_id, 'start', item.start_at, 'length', length(item.quote), 'signed_reading', item.detail -> 'signed_reading',
                                  'reason', btrim(p_reason))
          from catalogue.courses k left join ref.study_levels l on l.id = k.study_level_id join ref.countries y on y.iso_alpha2 = item.country_code
          join pipeline.evidence_artifacts e on e.id = item.evidence_id where k.id = item.course_id
        returning to_jsonb(t) into v_row;
        if v_row is null then v_disp := 'HELD_FENCED';  -- the write fence holds the university's entry rows for another owner
        else
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'course_country_row_insert', v_row ->> 'id',
                  jsonb_build_object('contract', 'admit_now_country_rows_v1', 'table', 'catalogue.provider_entry_matrix', 'field', 'aer', 'write', 'insert', 'row_id', v_row ->> 'id', 'course_id', item.course_id,
                                     'provider_id', item.provider_id, 'before', null, 'after', v_row, 'reading', item.job_id, 'reason', btrim(p_reason),
                                     'evidence', jsonb_build_object('id', item.evidence_id, 'sha256', v_row ->> 'content_hash', 'url', item.url), 'reversible', true,
                                     'reverse', 'security.entry_matrix_row_withdraw_v1(array[<row id>], <reason>, <actor>, <approved ref>, <evidence id>)',
                                     'decision', 'COORD-S1 release 439 section 4 (Entry-CountryRowsOnCoursePage)'), auth.uid())
          returning id into v_event;
          v_disp := 'ADMITTED'; if not item.course_id = any (v_done) then v_done := v_done || item.course_id; end if;
        end if;
      exception when others then
        get stacked diagnostics v_msg = message_text; v_disp := 'WRITE_REFUSED'; v_event := null; v_row := null;
      end;
    end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts ->> v_disp)::int, 0) + 1));
    v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('course_id', item.course_id, 'outcome', v_disp, 'country', item.country_code, 'qualification', item.qualification,
                'mark', item.mark, 'scale', item.scale, 'year', item.intake_year, 'quote', item.quote, 'evidence_id', item.evidence_id, 'reading', item.job_id, 'row_id', v_row ->> 'id', 'receipt_id', v_event,
                'detail', case when v_msg is not null then to_jsonb(left(v_msg, 300)) else item.detail end)));  -- fixed: display width of a refusal message
  end loop;
  if cardinality(v_done) > 0 then
    v_pub := security.gdam_publish_v1(v_done, 'courses', 'entry');
    -- both feeds, read back (read only): each written mark under its own country, with its qualification and scale in one row; anything else stops the call,
    -- so nothing is kept. A course a feed does not carry is counted, not refused
    for c in select p.course_id, k.stable_key, p.country_code, p.qualification_name, p.min_grade, p.grade_scale from catalogue.provider_entry_matrix p join catalogue.courses k on k.id = p.course_id
              where p.course_id = any (v_done) and p.status = 'active' and p.provenance ->> 'contract' = 's2269' loop
      if not exists (select 1 from jsonb_array_elements(security.entry_resolve_v3(c.course_id, c.country_code) -> 'rows') z where z ->> 'qualification' = c.qualification_name and z ->> 'min_grade' = c.min_grade) then
        raise exception 'aer:CONSUMER_MISMATCH: the entry answer for course % and country % does not give the written mark; nothing was kept', c.course_id, c.country_code; end if;
      foreach v_msg in array array['website', 'zoho'] loop
        begin
          v3 := case v_msg when 'website' then public.website_v3_course(c.stable_key, c.country_code) else public.zoho_v3_course(c.stable_key, c.country_code) end;
        exception when others then v3 := null; end;
        v_disp := case when v3 is null then 'error' when v3 ? 'error' then 'not_in_feed'
          when jsonb_path_exists(v3, 'strict $.** ? (@.type() == "object" && @.qualification == $q && @.min_grade == $m && @.scale == $s)',
                                 jsonb_build_object('q', c.qualification_name, 'm', c.min_grade, 's', c.grade_scale), true) then 'showing' else 'other' end;
        if v_disp = 'other' then raise exception 'aer:CONSUMER_MISMATCH: the % answer for course % and country % does not give the written mark; nothing was kept', v_msg, c.course_id, c.country_code; end if;
        v_feed := jsonb_set(v_feed, array[v_msg], coalesce(v_feed -> v_msg, '{}'::jsonb) || jsonb_build_object(v_disp, coalesce((v_feed #>> array[v_msg, v_disp])::int, 0) + 1));
      end loop;
    end loop;
  end if;
  return jsonb_build_object('route', 'security.admit_now_country_rows_v1', 'preview', p_preview, 'counts', v_counts, 'admitted', coalesce((v_counts ->> 'ADMITTED')::int, 0), 'courses', cardinality(v_done),
                            'rows', v_rows, 'publish', v_pub, 'feeds', v_feed);
end $function$;
comment on function security.admit_now_country_rows_v1(uuid[], text, boolean) is 'CF-247 s2269: writes the entry marks by country a course''s own page prints, for the courses named, each with its quote and a reversible receipt; a preview (the default) writes nothing. Service role only.';

CREATE OR REPLACE FUNCTION security.reader_rule_check_v1(p_field text, p_key text, p_value jsonb, p_provider uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1801: refuse a value that does not fit its key (kind, accepted choices, at least min_items, regular expressions that compile, campus ids of the provider)
declare k pipeline.reader_rule_keys%rowtype; x text; n int;
begin
  select * into k from pipeline.reader_rule_keys where field = p_field and rule_key = p_key;
  if k.rule_key is null then raise exception 'unknown reader rule %.%', p_field, p_key using errcode = '22023'; end if;
  if p_value is null then raise exception 'a value is needed for %.%', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum' then
    if jsonb_typeof(p_value) <> 'string' or not (k.allowed ? (p_value #>> '{}')) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if k.value_kind = 'campus_map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of printed name to campus id', p_field, p_key using errcode = '22023'; end if;
    if p_provider is null and p_value <> '{}'::jsonb then raise exception '%.% is set per provider', p_field, p_key using errcode = '22023'; end if;
    for x in select v from jsonb_each_text(p_value) e(nm, v) loop
      if not pg_input_is_valid(x, 'uuid') or not exists (select 1 from catalogue.campuses c where c.id = x::uuid and c.provider_id = p_provider and c.status = 'active') then
        raise exception '%.%: % is not an active campus of this provider', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    if exists (select 1 from jsonb_object_keys(p_value) nm where nm <> lower(btrim(nm)) or nm = '') then
      raise exception '%.%: printed names are written in lower case, trimmed', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  -- CF-247 s2075 (release 57): a map is an object of pattern to text (for example a header pattern to a column role)
  if k.value_kind = 'map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of pattern to value', p_field, p_key using errcode = '22023'; end if;
    for x in select e.key from jsonb_each(p_value) e loop
      if btrim(x) = '' then raise exception '%.%: a pattern is empty', p_field, p_key using errcode = '22023'; end if;
      begin perform '' ~* x; exception when others then raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023'; end;
    end loop;
    if exists (select 1 from jsonb_each(p_value) e where jsonb_typeof(e.value) <> 'string' or btrim(e.value #>> '{}') = '') then
      raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
    if k.allowed is not null and exists (select 1 from jsonb_each_text(p_value) e where not (k.allowed ? e.value)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if jsonb_typeof(p_value) <> 'array' then raise exception '%.% needs a list', p_field, p_key using errcode = '22023'; end if;
  n := jsonb_array_length(p_value);
  if n < k.min_items then raise exception '%.% needs at least % value(s)', p_field, p_key, k.min_items using errcode = '22023'; end if;
  if k.value_kind = 'number_pair' then
    if n <> 2 or jsonb_typeof(p_value -> 0) <> 'number' or jsonb_typeof(p_value -> 1) <> 'number' or (p_value ->> 0)::numeric > (p_value ->> 1)::numeric then
      raise exception '%.% needs two numbers, lowest first', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  if exists (select 1 from jsonb_array_elements(p_value) e where jsonb_typeof(e) <> 'string' or btrim(e #>> '{}') = '') then
    raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
  if (select count(distinct e) from jsonb_array_elements_text(p_value) e) <> n then raise exception '%.%: a value is repeated', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum_list' then
    if exists (select 1 from jsonb_array_elements_text(p_value) e where not (k.allowed ? e)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
  elsif k.value_kind in ('regex_list', 'pattern_list') then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if k.value_kind = 'pattern_list' and strpos(x, '{n}') = 0 then raise exception '%.%: each form names {n}', p_field, p_key using errcode = '22023'; end if;
      begin
        perform '' ~ replace(x, '{n}', '6');
      exception when others then
        raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023';
      end;
    end loop;
    -- v7.2 close item 1: a calendar year heading line names {year}
    if p_field = 'intakes' and p_key = 'calendar_year_heading_patterns' and exists (select 1 from jsonb_array_elements_text(p_value) e where strpos(e, '{year}') = 0) then
      raise exception '%.%: each pattern names {year}', p_field, p_key using errcode = '22023';
    end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'heading_sections' then  -- v7.2 PR-A A1
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, '=') = 0 or btrim(substr(x, strpos(x, '=') + 1)) = ''
         or lower(btrim(split_part(x, '=', 1))) !~ '^(start|start_prefix|stop|or|and|skip|audience|max_lines|international_marker|domestic_marker|edition|boundaries|marker_lines|kind:[a-z_]+)$' then
        raise exception '%.%: % must be written "role=phrase" (start, start_prefix, stop, kind:<kind>, or, and, skip, audience, max_lines, international_marker, domestic_marker, edition, boundaries, marker_lines)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(p_value));
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'period_aliases' then  -- s1841
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if array_length(string_to_array(x, '='), 1) <> 2 or btrim(split_part(x, '=', 1)) = '' or btrim(split_part(x, '=', 2)) = '' then
        raise exception '%.%: % must be written "page phrase=calendar label"', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'date_formats' then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, 'YYYY') = 0 or (strpos(x, 'DD') = 0) or (strpos(x, 'Mon') = 0 and strpos(x, 'MM') = 0) then  /* CF-247 s2023: a numeric month (MM) too */
        raise exception '%.%: % must print the day (DD), the month (Month, Mon or MM) and the year (YYYY)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'term_row_layout' then  -- CF-247 s2023
    x := security.term_row_layout_problem_v1(p_value);
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'course_country_rows' then  -- CF-247 s2269
    x := security.entry_country_rows_rule_v1(p_value) ->> 'problem';
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  end if;
end $function$;

-- one line in each list by operation; each place is found exactly once, whatever other families were added
do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_country_rows' then 1 when $b$),
    ('security.untether_op_field_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_country_rows' then 'aer' when $b$),
    ('security.untether_op_cases_v1(text,uuid)', $a$  case p_operation
$a$, $b$  case p_operation
    when 'course_country_rows' then return query select * from security.untether_course_country_rows_requests_v1(p_provider);
$b$),
    ('security.untether_op_shape_v1(text,jsonb)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_country_rows' then security.untether_course_country_rows_shape_v1(p_answer)
                          when $b$),
    ('security.untether_op_reads_rows_v1(text,jsonb)', $a$select coalesce(case p_operation when $a$, $b$select coalesce(case p_operation when 'course_country_rows' then jsonb_typeof(p_reading -> 'rows') = 'array'
                                   when $b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2269: % does not hold the place to change exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $lists$;

revoke all on function security.entry_country_rows_rule_v1(jsonb), security.untether_course_country_rows_keys_v1(uuid), security.untether_course_country_rows_ref_v1(jsonb, text, jsonb),
  security.untether_course_country_rows_shape_v1(jsonb), security.course_country_rows_page_v1(uuid, uuid, jsonb), security.untether_course_country_rows_requests_v1(uuid), security.admit_now_country_rows_proofs_v1(uuid[]),
  security.admit_now_country_rows_v1(uuid[], text, boolean) from public, anon, authenticated;
grant execute on function security.admit_now_country_rows_proofs_v1(uuid[]), security.admit_now_country_rows_v1(uuid[], text, boolean) to service_role;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure) is distinct from '7d61bfbb26c2102dfa62b46a02d79d74' then
    raise exception 's2269 read-back: security.reader_rule_check_v1 is not the definition of this change'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'course_country_rows') then raise exception 's2269 read-back: the rule key is not registered'; end if;
  if security.untether_op_version_v1('course_country_rows') is distinct from 1 or security.untether_op_field_v1('course_country_rows') is distinct from 'aer' or security.untether_op_version_v1('term_date_join') is distinct from 1 then
    raise exception 's2269 read-back: the lists do not name this operation beside the others'; end if;
end $post$;
