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
-- Replaces: security.reader_rule_check_v1 (one branch: the new key's format), security.entry_matrix_review_apply_v1, security.aer_partial_admit_v1 and
--   security.aer_matrix_machine_exclusions_v1 (one place each: a course's rows for a country are written by one route), security.untether_op_version_v1, security.untether_op_field_v1, security.untether_op_cases_v1,
--   security.untether_op_shape_v1, security.untether_op_reads_rows_v1 (one line each: this operation)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2269-entry-country-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2269_entry_country_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure) is distinct from 'd3f7b6e18a3281c87649e6d73c72c384' then
    raise exception 's2269 pre-flight: security.entry_matrix_review_apply_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_partial_admit_v1()'::regprocedure) is distinct from 'babe1c47e44b8be4c46326d61faad6fe' then
    raise exception 's2269 pre-flight: security.aer_partial_admit_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_matrix_machine_exclusions_v1(uuid)'::regprocedure) is distinct from '6e0774b3ba5b8a64fb019704757b7410' then
    raise exception 's2269 pre-flight: security.aer_matrix_machine_exclusions_v1 is not the live definition this change edits'; end if;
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
                        and lower(btrim(w.qualification_name)) = lower(x ->> 'qualification')
                        and (w.evidence_id = r.ev or w.min_value = mark_value and w.grade_scale = scale)) then 'WITHDRAWN_BEFORE'  -- on this copy, or the same mark on any copy: a new capture never brings it back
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
  item record; v_disp text; v_msg text; v_row jsonb; v_event bigint; v_counts jsonb := '{}'::jsonb; v_rows jsonb := '[]'::jsonb; v_done uuid[] := '{}'; v_pub jsonb; v_feed jsonb := '{}'::jsonb; c record; v3 jsonb; v_course uuid; v_carried boolean; v_wrote boolean; v_kept jsonb; v_n int;
  v_max int := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023'; end if;
  for v_course in select distinct z from unnest(p_courses) z where z is not null order by z loop
  -- one writer a course: every proof (lock, copy, identity, audience, signed reading, live and withdrawn rows) is made behind the course's lock, never before it
  if not p_preview then perform pg_advisory_xact_lock(hashtextextended('course_country_rows:' || v_course::text, 0)); end if;
  v_carried := null; v_wrote := false; v_kept := jsonb_build_object('counts', v_counts, 'rows', v_rows, 'feeds', v_feed, 'pub', v_pub);
  begin  -- each course stands alone: what fails here undoes this course only
  for item in select * from security.admit_now_country_rows_proofs_v1(array[v_course]) loop
    v_disp := item.reason; v_row := null; v_event := null; v_msg := null;
    if v_disp = 'ROW_VERIFIED' and not p_preview then
      -- a course a feed does not carry, or a feed that gives no answer, is held before anything is written
      if v_carried is null then
        begin
          select coalesce(bool_and(z.a is not null and not z.a ? 'error'), false) into v_carried from catalogue.courses k
            cross join lateral (values (public.website_v3_course(k.stable_key, item.country_code)), (public.zoho_v3_course(k.stable_key, item.country_code))) z(a) where k.id = v_course;
        exception when others then v_carried := false; end;
      end if;
      if not v_carried then v_disp := 'NOT_IN_BOTH_FEEDS'; end if;
    end if;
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
          v_disp := 'ADMITTED'; v_wrote := true;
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
  if v_wrote then
    v_pub := coalesce(v_pub, '[]'::jsonb) || jsonb_build_array(security.gdam_publish_v1(array[v_course], 'courses', 'entry'));
    -- both feeds, read back (read only): each written mark under its own country, with its qualification and scale in one row; anything else undoes this
    -- course's rows and receipts and no other's: another mark, no answer or an error of a feed
    for c in select p.course_id, k.stable_key, p.country_code, p.qualification_name, p.min_grade, p.grade_scale from catalogue.provider_entry_matrix p join catalogue.courses k on k.id = p.course_id
              where p.course_id = v_course and p.status = 'active' and p.provenance ->> 'contract' = 's2269' loop
      if not exists (select 1 from jsonb_array_elements(security.entry_resolve_v3(c.course_id, c.country_code) -> 'rows') z where z ->> 'qualification' = c.qualification_name and z ->> 'min_grade' = c.min_grade) then
        raise exception 'aer:CONSUMER_MISMATCH: the entry answer for country % does not give the written mark', c.country_code; end if;
      foreach v_msg in array array['website', 'zoho'] loop
        begin
          v3 := case v_msg when 'website' then public.website_v3_course(c.stable_key, c.country_code) else public.zoho_v3_course(c.stable_key, c.country_code) end;
        exception when others then v3 := null; end;
        v_disp := case when v3 is null or v3 ? 'error' then 'no_answer'
          when jsonb_path_exists(v3, 'strict $.** ? (@.type() == "object" && @.qualification == $q && @.min_grade == $m && @.scale == $s)',
                                 jsonb_build_object('q', c.qualification_name, 'm', c.min_grade, 's', c.grade_scale), true) then 'showing' else 'other' end;
        if v_disp <> 'showing' then raise exception 'aer:CONSUMER_MISMATCH: the % feed for country % does not show the written mark (%)', v_msg, c.country_code, v_disp; end if;
        v_feed := jsonb_set(v_feed, array[v_msg], coalesce(v_feed -> v_msg, '{}'::jsonb) || jsonb_build_object(v_disp, coalesce((v_feed #>> array[v_msg, v_disp])::int, 0) + 1));
      end loop;
    end loop;
    v_done := v_done || v_course;
  end if;
  exception when raise_exception then
    get stacked diagnostics v_msg = message_text;
    if v_msg not like 'aer:CONSUMER_MISMATCH%' then raise; end if;
    -- the course's writes are undone by this block; what was counted for it is taken back and one line says why
    v_n := (v_counts ->> 'ADMITTED')::int - coalesce((v_kept #>> '{counts,ADMITTED}')::int, 0);
    v_counts := jsonb_set(v_kept -> 'counts', '{FEED_DOES_NOT_SHOW}', to_jsonb(coalesce((v_kept #>> '{counts,FEED_DOES_NOT_SHOW}')::int, 0) + v_n));
    v_feed := v_kept -> 'feeds'; v_pub := nullif(v_kept -> 'pub', 'null'::jsonb);
    v_rows := (v_kept -> 'rows') || jsonb_build_array(jsonb_build_object('course_id', v_course, 'outcome', 'FEED_DOES_NOT_SHOW', 'marks', v_n, 'detail', v_msg));
  end;
  end loop;
  return jsonb_build_object('route', 'security.admit_now_country_rows_v1', 'preview', p_preview, 'counts', v_counts, 'admitted', coalesce((v_counts ->> 'ADMITTED')::int, 0), 'courses', cardinality(v_done),
                            'rows', v_rows, 'publish', v_pub, 'feeds', v_feed);
end $function$;
comment on function security.admit_now_country_rows_v1(uuid[], text, boolean) is 'CF-247 s2269: writes the entry marks by country a course''s own page prints, for the courses named, each with its quote and a reversible receipt; a preview (the default) writes nothing. Service role only.';

-- one route writes a course's rows for a country (COORD-S1 release 455 section 3). The live text of two functions of the older route with one place added in each: the rows the
-- machine leaves out, and the approval. The third (partial admission) takes the course locks, below
CREATE OR REPLACE FUNCTION security.aer_matrix_machine_exclusions_v1(p_run uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- the proposed rows of one read that fail a row rule of the machine check, each with its rule (the same rules, in the same order); S671 (18 Nov 2026): the level printed
  -- over the table, "Year N equivalent" labels and completion-only rows
  with cfg as materialized (select security.pipeline_num_v1('aer.matrix_machine_min_confidence', 0.9) conf, security.pipeline_num_v1('aer.machine_min_quote_chars', 8)::int qmin,
                                   security.pipeline_num_v1('aer.course_link_on', 1) >= 1 link_on,
                                   security.pipeline_num_v1('aer.matrix_level_inherit_on', 0) >= 1 inh_on,
                                   security.pipeline_num_v1('aer.matrix_completion_only_on', 0) >= 1 cmp_on,
                                   security.pipeline_num_v1('aer.matrix_completion_clauses_on', 0) >= 1 cl_on,
                                   security.pipeline_num_v1('aer.matrix_course_link_rules_on', 0) >= 1 clk_on,
                                   coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'aer.matrix_course_link_awards'
                                              and jsonb_typeof(s.value) = 'array'), '[]'::jsonb) awards,
                                   coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'aer.matrix_level_inherit_codes'
                                              and jsonb_typeof(s.value) = 'array'), '[]'::jsonb) inh_codes),
  run as materialized (select r.id, r.source_id, coalesce(r.result->'completeness'->>'heading', '') heading,
                              regexp_replace(regexp_replace(rtrim(regexp_replace(coalesce(f.url, ''), '[?#].*$', ''), '/'), '^.*/', ''), '\.[A-Za-z0-9]{2,5}$', '') slug
                         from pipeline.entry_matrix_runs r left join pipeline.entry_matrix_sources f on f.id = r.source_id where r.id = p_run),
  words as materialized (select distinct l.id, l.code from run, regexp_split_to_table(lower(run.heading || ' ' || run.slug), '[^a-z]+') w
                           join ref.study_levels l on l.id = security.entry_level_map_v1(w) where w <> ''),
  m0 as materialized (select m.*, m.level_label is not null and m.level_label ~* '^\s*(australian\s+)?year\s*1[0-2]\s+equivalent\s*$' eqv
                        from catalogue.provider_entry_matrix m join run on m.run_id = run.id where m.status = 'proposed'),
  q0 as materialized (select q.*, q.level_label is not null and q.level_label ~* '^\s*(australian\s+)?year\s*1[0-2]\s+equivalent\s*$' eqv
                        from catalogue.provider_qualification_requirements q join run on q.run_id = run.id where q.status = 'proposed'),
  lvl as materialized (select case when cfg.inh_on and (select count(*) from words) = 1 and cfg.inh_codes ? (select min(w.code) from words w)
                                    and not exists (select 1 from m0 where m0.level_label is not null and not m0.eqv)
                                    and not exists (select 1 from q0 where q0.level_label is not null and not q0.eqv)
                               then (select (array_agg(w.id))[1] from words w) end id,
                              (select min(w.code) from words w) code, (select run.heading from run) heading, (select run.slug from run) slug
                         from cfg),
  -- S741 (19 Nov 2026, aer.matrix_course_link_rules_on): a course row the insert-time linker left unlinked links to exactly one active course of the provider when
  --   (a) its label, less a leading national training package code ("CPC30220 – "), is that course's exact title, or
  --   (b) the level printed for it names one award of aer.matrix_course_link_awards and "<award> of|in <label>" is that course's exact title, the label naming no stream ([...] or (...));
  -- never where a person recorded "no catalogue course" for the label, and never where a twin of the course is active ("<title> (...)", "<title> - ...", "<title> [...]"), so
  -- variant twins stay apart (Decision 276). The title key is the insert-time linker's own (security.entry_course_title_key_v1).
  lk0 as materialized (select m0.id, c.id course_id, b.basis
                         from m0 cross join cfg
                         cross join lateral (select 'title' basis, security.entry_course_title_key_v1(regexp_replace(m0.course_label, '^\s*[A-Za-z]{3}[0-9]{5}\s*[–-]\s*', '')) k
                                             union all
                                             select 'award_field', security.entry_course_title_key_v1(a.aw || ' ' || p.pre || ' ' || m0.course_label)
                                               from jsonb_array_elements_text(cfg.awards) a(aw) cross join (values ('of'), ('in')) p(pre)
                                              where m0.level_label ~* ('^\s*' || a.aw || '(\s+(program(me)?s?|courses?))?\s*$') and m0.course_label !~ '[\[\]()]') b
                         join catalogue.courses c on c.provider_id = m0.provider_id and c.lifecycle_status = 'active'
                                                 and (security.entry_course_title_key_v1(c.canonical_title) = b.k or security.entry_course_title_key_v1(c.display_title) = b.k)
                        where cfg.clk_on and cfg.link_on and m0.course_id is null and nullif(btrim(m0.course_label), '') is not null and b.k is not null
                          and not exists (select 1 from catalogue.entry_course_links x where x.provider_id = m0.provider_id
                                             and x.label_key = security.entry_course_title_key_v1(m0.course_label) and x.state = 'rejected')
                          and not exists (select 1 from catalogue.courses t where t.provider_id = m0.provider_id and t.lifecycle_status = 'active' and t.id <> c.id
                                             and (lower(t.canonical_title) like lower(c.canonical_title) || ' (%' or lower(t.canonical_title) like lower(c.canonical_title) || ' - %'
                                                  or lower(t.canonical_title) like lower(c.canonical_title) || ' [%'))),
  lnk as materialized (select id, min(course_id::text)::uuid course_id, min(basis) basis from lk0 group by id having count(distinct course_id) = 1),
  -- a completion requirement with no score: completion words, no percentage, no number but a schooling year/grade/form/level or a duration, no score words
  m as materialized (select m0.*, (m0.study_level_id is null and (m0.level_label is null or m0.eqv) and lvl.id is not null) inh,
                            -- S741 (19 Nov 2026, aer.matrix_completion_clauses_on): the academic part is read without the English-language clause the reader carried into the quote; an age,
                            -- a CRICOS code or a training package code is not a score; the English clause itself may hold no percentage or academic score word
                            coalesce(cfg.cmp_on and m0.min_value is null and (nullif(btrim(coalesce(m0.min_grade, '')), '') is null or m0.min_grade ~* '^\s*(successful(ly)?\s+)?complet')
                             and (case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end) ~* '\m(successful(ly)?\s+)?complet(e|ed|ion)\M' and (case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end) !~ '%'
                             and regexp_replace(lower((case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end)), case when cfg.cl_on then '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+[\s-]*(years?|semesters?|months?|terms?|sessions?|weeks?)|\m(19|20)\d\d\M|cricos(\s+course)?\s+code\s*:?\s*\d{5,6}[a-z]?|\m[a-z]{3}\d{5}\M' else '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+\s*(years?|semesters?|months?|terms?|sessions?)|\m(19|20)\d\d\M' end, ' ', 'g') !~ '\d'
                             and (case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end) !~* '\m(gpa|cgpa|average|aggregate|marks?|scores?|points?|pass(es)?|credits?|distinctions?|division|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|\m[a-e]\s+grade|''[a-e]'''
                             and (not cfg.cl_on or ((case when cfg.cl_on then coalesce(substring(m0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~ '%' and (case when cfg.cl_on then coalesce(substring(m0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~* '\m(gpa|cgpa|average|aggregate|marks?|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|''[a-e]''')), false) cmp,
                            -- S741: a linked row's identity is the one the identity trigger will give it with its course (same keys as security.entry_matrix_identity_tg)
                            case when lnk.course_id is not null
                                 then security.entry_matrix_row_hash_v1(m0.provider_id, lnk.course_id, m0.country_code,
                                        coalesce(m0.study_level_id, case when (m0.level_label is null or m0.eqv) then lvl.id end), m0.benchmark_band, m0.qualification_name,
                                        (case when jsonb_typeof(m0.conditions) = 'array' then m0.conditions else '[]'::jsonb end)
                                        || case when nullif(btrim(m0.level_label), '') is not null then jsonb_build_array(jsonb_build_object('key', 'level: ' || btrim(m0.level_label))) else '[]'::jsonb end
                                        || case when nullif(btrim(m0.course_label), '') is not null then jsonb_build_array(jsonb_build_object('key', 'course: ' || btrim(m0.course_label))) else '[]'::jsonb end)
                                 when m0.study_level_id is null and (m0.level_label is null or m0.eqv) and lvl.id is not null
                                 then security.entry_matrix_row_hash_v1(m0.provider_id, m0.course_id, m0.country_code, lvl.id, m0.benchmark_band, m0.qualification_name, m0.conditions)
                                 else m0.row_hash end h2,
                            lnk.course_id link, lnk.basis link_basis
                       from m0 cross join lvl cross join cfg left join lnk on lnk.id = m0.id),
  q as materialized (select q0.*, (q0.study_level_id is null and (q0.level_label is null or q0.eqv) and lvl.id is not null) inh,
                            -- S741 (19 Nov 2026, aer.matrix_completion_clauses_on): the academic part is read without the English-language clause the reader carried into the quote; an age,
                            -- a CRICOS code or a training package code is not a score; the English clause itself may hold no percentage or academic score word
                            coalesce(cfg.cmp_on and q0.min_value is null and (nullif(btrim(coalesce(q0.min_grade, '')), '') is null or q0.min_grade ~* '^\s*(successful(ly)?\s+)?complet')
                             and (case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end) ~* '\m(successful(ly)?\s+)?complet(e|ed|ion)\M' and (case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end) !~ '%'
                             and regexp_replace(lower((case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end)), case when cfg.cl_on then '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+[\s-]*(years?|semesters?|months?|terms?|sessions?|weeks?)|\m(19|20)\d\d\M|cricos(\s+course)?\s+code\s*:?\s*\d{5,6}[a-z]?|\m[a-z]{3}\d{5}\M' else '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+\s*(years?|semesters?|months?|terms?|sessions?)|\m(19|20)\d\d\M' end, ' ', 'g') !~ '\d'
                             and (case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end) !~* '\m(gpa|cgpa|average|aggregate|marks?|scores?|points?|pass(es)?|credits?|distinctions?|division|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|\m[a-e]\s+grade|''[a-e]'''
                             and (not cfg.cl_on or ((case when cfg.cl_on then coalesce(substring(q0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~ '%' and (case when cfg.cl_on then coalesce(substring(q0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~* '\m(gpa|cgpa|average|aggregate|marks?|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|''[a-e]''')), false) cmp
                       from q0, lvl, cfg),
  why as (
    select m.id, case when coalesce(m.confidence, 0) < cfg.conf then 'low_confidence' when length(btrim(coalesce(m.quote, ''))) < cfg.qmin then 'short_quote'
                      when m.study_level_id is null and not m.inh and m.eqv then 'level_equivalence_only'
                      when m.study_level_id is null and not m.inh then 'level_unmapped'
                      when not m.cmp and not ((m.min_value is not null and coalesce(m.grade_scale, 'none') <> 'none') or nullif(btrim(coalesce(m.min_grade, '')), '') is not null) then 'no_minimum'
                      when not m.cmp and not security.aer_quote_has_value_v1(m.quote, m.min_grade, m.min_value) then 'minimum_not_in_quote'
                      -- s2185 T08: a number above the highest value its scale can have (setting entry.scale_max) is left to a person
                      when exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.scale_max'), '[]'::jsonb)) x
                                    where split_part(x, '=', 1) = m.grade_scale
                                      and m.min_value > case when split_part(x, '=', 2) ~ '^[0-9]+(\.[0-9]+)?$' then split_part(x, '=', 2)::numeric end) then 'scale_out_of_range'
                      when cfg.link_on and m.course_label is not null and m.course_id is null and m.link is null then 'course_unlinked'
                      when exists (select 1 from m m2 where m2.h2 = m.h2 and m2.id <> m.id) then 'duplicate_identity'
                      -- CF-247 s2269: the marks printed on the course's own page are live for this country: that route writes the course's rows, this one leaves them
                      when exists (select 1 from catalogue.provider_entry_matrix a where a.course_id = coalesce(m.course_id, m.link) and a.country_code = m.country_code and a.status = 'active'
                                      and a.provenance ->> 'contract' = 's2269') then 'course_own_row_live'
                      when exists (select 1 from catalogue.provider_entry_matrix a, run where a.row_hash = m.h2 and a.status = 'active' and a.id <> m.id
                                      and a.source_id is distinct from run.source_id) then 'conflicting_active' end w
      from m, cfg
    union all
    select q.id, case when q.applicability = 'unresolved' then 'applicability_unresolved' when coalesce(q.confidence, 0) < cfg.conf then 'low_confidence'
                      when length(btrim(coalesce(q.quote, ''))) < cfg.qmin then 'short_quote'
                      when q.study_level_id is null and not q.inh and q.eqv then 'level_equivalence_only'
                      when q.study_level_id is null and not q.inh then 'level_unmapped'
                      when not q.cmp and not ((q.min_value is not null and coalesce(q.grade_scale, 'none') <> 'none') or nullif(btrim(coalesce(q.min_grade, '')), '') is not null) then 'no_minimum'
                      when not q.cmp and not security.aer_quote_has_value_v1(q.quote, q.min_grade, q.min_value) then 'minimum_not_in_quote'
                      -- s2185 T08: a number above the highest value its scale can have (setting entry.scale_max) is left to a person
                      when exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.scale_max'), '[]'::jsonb)) x
                                    where split_part(x, '=', 1) = q.grade_scale
                                      and q.min_value > case when split_part(x, '=', 2) ~ '^[0-9]+(\.[0-9]+)?$' then split_part(x, '=', 2)::numeric end) then 'scale_out_of_range'
                      when cfg.link_on and q.course_label is not null and q.course_id is null then 'course_unlinked'
                      when exists (select 1 from q q2 where q2.qualification_code = q.qualification_code and q2.level_label is not distinct from q.level_label
                                      and q2.course_label is not distinct from q.course_label and q2.id <> q.id) then 'duplicate_identity'
                      when exists (select 1 from catalogue.provider_qualification_requirements a, run where a.provider_id = q.provider_id and a.qualification_code = q.qualification_code
                                      and a.level_label is not distinct from q.level_label and a.course_label is not distinct from q.course_label and a.status = 'active'
                                      and a.source_id is distinct from run.source_id) then 'conflicting_active' end
      from q, cfg)
  select jsonb_build_object('ids', coalesce(jsonb_agg(why.id order by why.id) filter (where why.w is not null), '[]'::jsonb),
                            'by_rule', coalesce((select jsonb_object_agg(z.w, z.n) from (select w, count(*) n from why where w is not null group by w) z), '{}'::jsonb),
                            'level_inherit_ids', coalesce((select jsonb_agg(x.id order by x.id) from (select id from m where inh union all select id from q where inh) x
                                                          where not exists (select 1 from why where why.id = x.id and why.w is not null)), '[]'::jsonb),
                            'completion_only_ids', coalesce((select jsonb_agg(x.id order by x.id) from (select id from m where cmp union all select id from q where cmp) x
                                                            where not exists (select 1 from why where why.id = x.id and why.w is not null)), '[]'::jsonb),
                            'course_links', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'course_id', m.link, 'basis', m.link_basis, 'rule', 'S741') order by m.id) from m
                                                       where m.link is not null and not exists (select 1 from why where why.id = m.id and why.w is not null)), '[]'::jsonb),
                            'inherit', (select case when lvl.id is not null then jsonb_build_object('study_level_id', lvl.id, 'code', lvl.code, 'rule', 'S671 level printed over the table',
                                                       'heading', nullif(lvl.heading, ''), 'file_title', nullif(lvl.slug, '')) end from lvl))
    from why
$function$;

CREATE OR REPLACE FUNCTION security.entry_matrix_review_apply_v1(p_item uuid, p_action text, p_final jsonb, p_reason text, p_run uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.entry_matrix_runs%rowtype; v_ex uuid[]; v_on int := 0; v_off int := 0; v_sup int := 0; v_map jsonb; v_ret int := 0; v_gate jsonb;
        v_qon int := 0; v_qoff int := 0; v_qsup int := 0;  -- 12 Nov 2026 (F-AER.03): qualification rows of the read
begin
  if p_item is not null then select * into r from pipeline.entry_matrix_runs where review_item_id = p_item;
  else select * into r from pipeline.entry_matrix_runs where id = p_run; end if;
  if r.id is null then raise exception 'no entry matrix run for this review item'; end if;
  -- D-R3 (Platform Admin 2 Nov 2026 23:24): a person's approval (Approve, Approve except, or confirming "no matrix published here") is refused,
  -- with nothing changed, while the whole read cannot be shown complete (security.entry_matrix_gate_v1); Reject and the automatic path are unchanged
  if p_action = 'approve' and p_item is not null then
    v_gate := security.entry_matrix_gate_v1(r.id, coalesce(array(select jsonb_array_elements_text(coalesce(p_final->'exclude_row_ids', '[]'::jsonb))::uuid), '{}'));
    if v_gate is not null and not coalesce((v_gate->>'complete')::boolean, true) then
      raise exception 'Held (D-R3, incomplete read): %. Nothing was changed',
        (select string_agg(w, '; ') from jsonb_array_elements_text(v_gate->'reasons') w) using errcode = '55000';
    end if;
  end if;
  -- Step C (29 Oct 2026): a rendered page with no requirements table; approval confirms "no matrix published here" and changes no row
  if r.rows_admitted = 0 and r.result->>'outcome' = 'no_requirements_table' then
    return jsonb_build_object('entry_matrix_run', r.id, 'admitted', 0, 'quarantined', 0, 'superseded', 0, 'outcome', 'no_requirements_table', 'decision', p_action);
  end if;
  if p_action = 'approve' then
    v_ex := coalesce(array(select jsonb_array_elements_text(coalesce(p_final->'exclude_row_ids', '[]'::jsonb))::uuid), '{}');
    -- RMIT band fix (26 Oct 2026): rows of one run that share an identity (a lost band or level) are never admitted
    if exists (select 1 from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed' and not (m.id = any(v_ex))
                group by m.row_hash having count(*) > 1) then
      -- D4 C1 (Platform Admin 30 Oct 2026 08:45): conflicting approved replacements hold the whole decision
      raise exception 'Held (decision D4): entry matrix run %: approved rows % share one identity, so it is not clear which replaces the active value; nothing was changed. Leave out all but one of them, or Reject the read', r.id,
        (select string_agg(g.ids, '; ') from (select '[' || string_agg(m.id::text, ', ' order by m.id) || ']' ids from catalogue.provider_entry_matrix m
                                                where m.run_id = r.id and m.status = 'proposed' and not (m.id = any(v_ex)) group by m.row_hash having count(*) > 1) g)
        using errcode = '23505';
    end if;
    -- completeness guard (26 Oct 2026): a read that has not passed it is never admitted
    if coalesce(r.result->'completeness'->>'status', 'missing') in ('incomplete', 'unparsed')
       or (security.entry_completeness_required_v1(r.provider_id) and coalesce(r.result->'completeness'->>'status', 'missing') <> 'complete') then
      raise exception 'entry matrix run %: the read has not passed the completeness guard (%); nothing admitted', r.id,
        coalesce(r.result->'completeness'->>'status', 'no verdict') using errcode = '23514';
    end if;
    -- complete admission (26 Oct 2026), with A1 (Platform Admin 30 Oct 2026 06:53): under the guard the whole complete read is accounted for;
    -- every row it matched still waits, and is admitted or explicitly excluded by the reviewer (Approve except), never silently lost
    if security.entry_completeness_required_v1(r.provider_id)
       and (select count(*) from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed' and not coalesce(m.provenance ? 'reread_missing_country', false))
           is distinct from nullif(r.result->'completeness'->>'matched', '')::int then
      raise exception 'entry matrix run %: % rows wait but the complete read matched %; every row of a complete read is admitted or explicitly excluded', r.id,
        (select count(*) from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed' and not coalesce(m.provenance ? 'reread_missing_country', false)),
        coalesce(r.result->'completeness'->>'matched', '?') using errcode = '23514';
    end if;
    -- D4 C2: an approved row whose identity is already active on a row this decision does not replace holds the whole decision
    -- CF-247 s2269 (COORD-S1 release 455 section 3): one route writes a course's rows for a country. Where the marks printed on the course's own page are live, this read's row for the
    -- same course and country is never made active beside them, however its qualification is worded
    perform pg_advisory_xact_lock(hashtextextended('course_country_rows:' || z.course_id::text, 0))  -- the writer's own course locks, in its order
       from (select distinct m.course_id from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed' and m.course_id is not null order by m.course_id) z;
    if exists (select 1 from catalogue.provider_entry_matrix p join catalogue.provider_entry_matrix a on a.course_id = p.course_id and a.country_code = p.country_code and a.status = 'active'
                 and a.provenance ->> 'contract' = 's2269' where p.run_id = r.id and p.status = 'proposed' and not (p.id = any(v_ex))) then
      raise exception 'Held (COURSE_OWN_ROW_LIVE): entry matrix run %: approved row(s) are for a course and country whose own page''s marks are live (%); nothing was changed. Leave the row(s) out, or Reject the read', r.id,
        (select string_agg(distinct p.id::text, ', ') from catalogue.provider_entry_matrix p join catalogue.provider_entry_matrix a on a.course_id = p.course_id and a.country_code = p.country_code
            and a.status = 'active' and a.provenance ->> 'contract' = 's2269' where p.run_id = r.id and p.status = 'proposed' and not (p.id = any(v_ex)))
        using errcode = '23505';
    end if;
    if exists (select 1 from catalogue.provider_entry_matrix p join catalogue.provider_entry_matrix a on a.row_hash = p.row_hash and a.status = 'active' and a.id <> p.id
                where p.run_id = r.id and p.status = 'proposed' and not (p.id = any(v_ex))
                  and not coalesce(a.provider_id = r.provider_id and a.source_id = r.source_id and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false)), false)) then
      raise exception 'Held (decision D4): entry matrix run %: approved row(s) have the identity of an active row this decision does not replace (%); nothing was changed. Leave the row(s) out, or Reject the read and escalate', r.id,
        (select string_agg('approved ' || p.id || ' = active ' || a.id || ' (source ' || coalesce(a.source_id::text, 'none') || ')', '; ' order by p.id)
           from catalogue.provider_entry_matrix p join catalogue.provider_entry_matrix a on a.row_hash = p.row_hash and a.status = 'active' and a.id <> p.id
          where p.run_id = r.id and p.status = 'proposed' and not (p.id = any(v_ex))
            and not coalesce(a.provider_id = r.provider_id and a.source_id = r.source_id and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false)), false))
        using errcode = '23505';
    end if;
    if cardinality(v_ex) = 0 then
    update catalogue.provider_entry_matrix m set status = 'superseded', status_reason = 'replaced by run ' || r.id, updated_at = now()
     where m.provider_id = r.provider_id and m.source_id = r.source_id and m.status = 'active' and (m.run_id is distinct from r.id or coalesce(m.provenance ? 'reread_earlier', false));
    get diagnostics v_sup = row_count;
    else
      -- D4 (Platform Admin 30 Oct 2026 08:45): under Approve except an earlier active row of this source is superseded only when an approved
      -- waiting row has its identity (row_hash); an active row whose replacement was excluded, or that the new read does not carry, stays
      -- active and is not written to. The map is taken before anything changes and is returned for the decision's event.
      v_map := jsonb_build_object(
        'replaced', (select coalesce(jsonb_agg(jsonb_build_object('active_row_id', a.id, 'replaced_by_row_id', p.id) order by a.id), '[]'::jsonb)
                       from catalogue.provider_entry_matrix a join catalogue.provider_entry_matrix p
                         on p.run_id = r.id and p.status = 'proposed' and not (p.id = any(v_ex)) and p.row_hash = a.row_hash
                      where a.provider_id = r.provider_id and a.source_id = r.source_id and a.status = 'active' and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false))),
        'retained_excluded', (select coalesce(jsonb_agg(jsonb_build_object('active_row_id', a.id, 'excluded_row_id', x.id) order by a.id, x.id), '[]'::jsonb)
                       from catalogue.provider_entry_matrix a join catalogue.provider_entry_matrix x
                         on x.run_id = r.id and x.status = 'proposed' and x.id = any(v_ex) and x.row_hash = a.row_hash
                      where a.provider_id = r.provider_id and a.source_id = r.source_id and a.status = 'active' and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false))
                        and not exists (select 1 from catalogue.provider_entry_matrix p where p.run_id = r.id and p.status = 'proposed'
                                          and not (p.id = any(v_ex)) and p.row_hash = a.row_hash)),
        'retained_not_in_read', (select coalesce(jsonb_agg(a.id order by a.id), '[]'::jsonb)
                       from catalogue.provider_entry_matrix a
                      where a.provider_id = r.provider_id and a.source_id = r.source_id and a.status = 'active' and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false))
                        and not exists (select 1 from catalogue.provider_entry_matrix p where p.run_id = r.id and p.status = 'proposed' and p.row_hash = a.row_hash)));
      v_ret := (select count(distinct v->>'active_row_id') from jsonb_array_elements(v_map->'retained_excluded') v)
             + jsonb_array_length(v_map->'retained_not_in_read');
      update catalogue.provider_entry_matrix m set status = 'superseded', status_reason = 'replaced by run ' || r.id,
             provenance = coalesce(m.provenance, '{}'::jsonb) || jsonb_build_object('aer_supersede', jsonb_build_object('review_item_id', coalesce(p_item, r.review_item_id),
               'run_id', r.id, 'replaced_by_row_id', p.id, 'decision', 'approve_except (D4)', 'at', now())),
             updated_at = now()
        from catalogue.provider_entry_matrix p
       where p.run_id = r.id and p.status = 'proposed' and not (p.id = any(v_ex)) and p.row_hash = m.row_hash
         and m.provider_id = r.provider_id and m.source_id = r.source_id and m.status = 'active' and (m.run_id is distinct from r.id or coalesce(m.provenance ? 'reread_earlier', false));
      get diagnostics v_sup = row_count;
    end if;
    -- A1: an excluded row stays unadmitted and identifiable: inactive, its reason names the item and the reviewer, provenance keeps the record
    update catalogue.provider_entry_matrix m set status = 'inactive',
           status_reason = 'excluded by approve except (Layer 4 item ' || coalesce(p_item, r.review_item_id)::text || ', reviewer ' || coalesce(p_final->>'reviewer', 'unknown') || '): ' || coalesce(p_reason, ''),
           provenance = coalesce(m.provenance, '{}'::jsonb) || jsonb_build_object('aer_exclusion', jsonb_build_object('review_item_id', coalesce(p_item, r.review_item_id),
             'run_id', r.id, 'content_hash', m.content_hash, 'reviewer', p_final->>'reviewer', 'reason', p_reason, 'at', now(), 'decision', 'approve_except (A1)',
             -- D4: the active row this excluded proposal would have replaced, kept active and unchanged (null when an approved row replaced it)
             'retains_active_row_id', (select a.id from catalogue.provider_entry_matrix a where a.row_hash = m.row_hash and a.status = 'active'
                                         and a.provider_id = r.provider_id and a.source_id = r.source_id and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false))),
             'retains_active_row_hash', (select a.row_hash from catalogue.provider_entry_matrix a where a.row_hash = m.row_hash and a.status = 'active'
                                         and a.provider_id = r.provider_id and a.source_id = r.source_id and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false))))),
           updated_at = now()
     where m.run_id = r.id and m.status = 'proposed' and m.id = any(v_ex);
    get diagnostics v_off = row_count;
    update catalogue.provider_entry_matrix m set status = 'active', status_reason = null, updated_at = now()
     where m.run_id = r.id and m.status = 'proposed';
    get diagnostics v_on = row_count;
    -- 12 Nov 2026 (F-AER.03): the read's qualification rows follow the same decision: a row left out stays out; an earlier active row of this source for the same
    -- qualification is replaced by the approved one; the rest become active
    update catalogue.provider_qualification_requirements q set status = 'inactive',
           status_reason = 'excluded by approve except (Layer 4 item ' || coalesce(p_item, r.review_item_id)::text || '): ' || coalesce(p_reason, ''), updated_at = now()
     where q.run_id = r.id and q.status = 'proposed' and q.id = any(v_ex);
    update catalogue.provider_qualification_requirements a set status = 'superseded', status_reason = 'replaced by run ' || r.id, updated_at = now()
     where a.provider_id = r.provider_id and a.source_id = r.source_id and a.status = 'active' and (a.run_id is distinct from r.id or coalesce(a.provenance ? 'reread_earlier', false))
       and exists (select 1 from catalogue.provider_qualification_requirements p where p.run_id = r.id and p.status = 'proposed' and p.qualification_code = a.qualification_code
                    and coalesce(p.applicable_countries, '{}'::text[]) = coalesce(a.applicable_countries, '{}'::text[]));  -- s1803: the same countries only
    get diagnostics v_qsup = row_count;
    update catalogue.provider_qualification_requirements q set status = 'active', status_reason = null, updated_at = now() where q.run_id = r.id and q.status = 'proposed';
    get diagnostics v_qon = row_count;
  else
    update catalogue.provider_entry_matrix m set status = 'inactive', status_reason = 'quarantined (' || p_action || '): ' || coalesce(p_reason, ''), updated_at = now()
     where m.run_id = r.id and m.status = 'proposed';
    get diagnostics v_off = row_count;
    update catalogue.provider_qualification_requirements q set status = 'inactive', status_reason = 'quarantined (' || p_action || '): ' || coalesce(p_reason, ''), updated_at = now()
     where q.run_id = r.id and q.status = 'proposed';
    get diagnostics v_qoff = row_count;
  end if;
  return jsonb_build_object('entry_matrix_run', r.id, 'admitted', v_on, 'quarantined', v_off, 'superseded', v_sup)
         || jsonb_build_object('qualification_admitted', v_qon, 'qualification_quarantined', v_qoff, 'qualification_superseded', v_qsup)
         || case when v_map is not null then jsonb_build_object('retained', v_ret, 'supersede_map', v_map) else '{}'::jsonb end;  -- D4 audit
end $function$;

-- the new key's format in the rule check, the older route's three places, and one line in each list by operation; each place is found exactly once, whatever other families were added
do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.reader_rule_check_v1(text,text,jsonb,uuid)', $a$    x := security.term_row_layout_problem_v1(p_value);
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
$a$, $b$    x := security.term_row_layout_problem_v1(p_value);
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'course_country_rows' then  -- CF-247 s2269
    x := security.entry_country_rows_rule_v1(p_value) ->> 'problem';
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
$b$),
    ('security.aer_partial_admit_v1()', $a$      v_ex := security.aer_matrix_machine_exclusions_v1(v_run.id);
$a$, $b$      -- CF-247 s2269: one writer a course
      perform pg_advisory_xact_lock(hashtextextended('course_country_rows:' || z.course_id::text, 0))  -- the writer's own course locks, in its order
         from (select distinct m.course_id from catalogue.provider_entry_matrix m where m.run_id = v_run.id and m.status = 'proposed' and m.course_id is not null order by m.course_id) z;
      v_ex := security.aer_matrix_machine_exclusions_v1(v_run.id);
$b$),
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
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_matrix_review_apply_v1(uuid,text,jsonb,text,uuid)'::regprocedure) is distinct from 'a7ae6d9f707a7ab5371886e43002b046' then
    raise exception 's2269 read-back: security.entry_matrix_review_apply_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_partial_admit_v1()'::regprocedure) is distinct from 'fc07ec28113c162d8dd49f67b1d59ef5' then
    raise exception 's2269 read-back: security.aer_partial_admit_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_matrix_machine_exclusions_v1(uuid)'::regprocedure) is distinct from 'ed77af51703ab8877fc101c8d626192e' then
    raise exception 's2269 read-back: security.aer_matrix_machine_exclusions_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure) is distinct from '7d61bfbb26c2102dfa62b46a02d79d74' then
    raise exception 's2269 read-back: security.reader_rule_check_v1 is not the definition of this change'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'course_country_rows') then raise exception 's2269 read-back: the rule key is not registered'; end if;
  if security.untether_op_version_v1('course_country_rows') is distinct from 1 or security.untether_op_field_v1('course_country_rows') is distinct from 'aer' or security.untether_op_version_v1('term_date_join') is distinct from 1 then
    raise exception 's2269 read-back: the lists do not name this operation beside the others'; end if;
end $post$;
