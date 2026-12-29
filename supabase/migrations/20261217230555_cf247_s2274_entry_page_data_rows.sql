-- CF-247 s2274 Entry-CountryRowsFromPageData (COORD-S1 release 444 section 1, "bound to the course"; author lane S1-Build-3; S1-Build numbers, merges and
-- deploys). Generic engine: no country, university, address, script name, field name, mark or scale is written here. Stacked on s2269.
--   Some course pages state their entry marks by country only in the page's own data, not in its text. The reader (s2272, mapping shape json_rows) turns such
--   data into signed rows, but the entry route files rows under a university, never under the course whose page it is.
--   (1) aer.course_country_rows takes one more line, data=json_rows: this university's course pages state marks in their own data. No value is written here.
--   (2) security.entry_page_data_rows_v1: read only. The rows of the newest signed entry_tables_v1 reading of the bound copy's own bytes, read with the
--       university's present json_rows mapping. Each gives its country, qualification, mark and quote; two marks for one qualification, a mark outside its
--       quote, a band's row or a row of no country is held by name; no such reading is one hold.
--       Where the marks stand in an answer of their own (one address a course), two more lines say which one is the course's: code= (how the course's own page
--       prints the university's own code for it) and address= (how the answer's address holds that code). security.entry_page_data_codes_v1 takes the codes
--       from the container's signed answers (operation course_country_rows, s2269), never from the page. security.entry_page_data_source_v1 finds the stored
--       answer: the page prints exactly one code (with this course's own register code beside it, where the wording names one), it is no other course's (every
--       page of the university asked about has been read), and exactly one stored address holds it. Otherwise nothing is read.
--   (3) security.admit_now_country_rows_proofs_v1 adds those rows to the text's own, behind the same checks: bound page on the own site, identity exactly this
--       course, open copy, international view, audience, year, locks, overrides, other live rows. The writer of s2269 keeps what the reading says about a
--       row (reader, mapping version, further marks) beside it.
--   (4) security.entry_page_data_submit_v1: sends those copies of the named courses to the container route entry_tables_v1. Stored copies only: nothing is
--       fetched. Nothing runs by itself: no job, schedule or setting.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No table. No temporary objects. Spend: none.
-- Replaces: security.entry_country_rows_rule_v1, security.admit_now_country_rows_proofs_v1 (edited in place; every other line is s2269's)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2274-entry-page-data-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2274_entry_page_data_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_country_rows_rule_v1(jsonb)'::regprocedure) is distinct from 'c034cb55db9fa4ef69592c5e29e0aaf5' then
    raise exception 's2274 pre-flight: security.entry_country_rows_rule_v1 is not the definition of s2269 this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_country_rows_proofs_v1(uuid[])'::regprocedure) is distinct from 'f56f4e9e2cc98a0a672df314fc1e5642' then
    raise exception 's2274 pre-flight: security.admit_now_country_rows_proofs_v1 is not the definition of s2269 this change edits'; end if;
end $pre$;

update pipeline.reader_rule_keys set help = help || ' "data=json_rows": the marks stand in the page''s own data; they are read by the university''s table mapping of shape json_rows, and no row line is given. "code=<regular expression>" (its capture group is the code the course page prints; a second group is the register code printed beside it, which must be the course''''s own) and "address=<regular expression with {code}>" name the stored answer whose address holds that code; without them the marks stand in the course page itself.'
 where field = 'aer' and rule_key = 'course_country_rows' and strpos(help, 'data=json_rows') = 0;

create or replace function security.entry_page_data_rows_v1(p_provider uuid, p_evidence uuid, p_url text, p_sha text)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- the signed rows one stored copy's own data gives, in the shape of security.entry_country_rows_locate_v1's rows; one hold when there is no usable reading
declare v_map text; v_job uuid; o jsonb; v_out jsonb;
begin
  select m.provider_id::text || ':v' || m.version into v_map from pipeline.aer_table_mappings m
   where m.provider_id = p_provider and m.state <> 'retired' and m.source_id is null and p_url like m.url_like and m.mapping ->> 'shape' = 'json_rows' order by m.version desc limit 1;
  if v_map is null then return jsonb_build_array(jsonb_build_object('hold', 'PAGE_DATA_NO_MAPPING')); end if;
  select x.job_id, x.output into v_job, o from pipeline.reader_job_results x
   where x.evidence_id = p_evidence and x.route = 'entry_tables_v1' and x.status = 'ok' and x.evidence_sha256 = p_sha
     and split_part(x.reader_version, '#', 2) = security.reader_build_intended_v1() ->> 'build'  -- only a reading of the confirmed reader build
   order by x.recorded_at desc, x.job_id limit 1;
  if v_job is null then return jsonb_build_array(jsonb_build_object('hold', 'PAGE_DATA_NOT_READ')); end if;
  if not coalesce((o ->> 'proven')::boolean, false) then return jsonb_build_array(jsonb_build_object('hold', 'PAGE_DATA_NOT_PROVEN', 'why', o -> 'reason')); end if;
  if o #>> '{result,mapping_version}' is distinct from v_map then return jsonb_build_array(jsonb_build_object('hold', 'PAGE_DATA_NOT_READ', 'why', 'read with another mapping')); end if;
  with w as (
    select n, e ->> 'country_code' country, btrim(e ->> 'qualification_name') qualification, e ->> 'grade_scale' scale, e ->> 'min_grade' mark,
           case when jsonb_typeof(e -> 'min_value') = 'number' then (e ->> 'min_value')::numeric end val, e ->> 'quote' quote, e ->> 'benchmark_band' band, e -> 'conditions' c
      from jsonb_array_elements(case when jsonb_typeof(o #> '{result,rows}') = 'array' then o #> '{result,rows}' else '[]'::jsonb end) with ordinality z(e, n)),
  h as (select w.*, count(*) over (partition by country, lower(qualification)) times from w)
  select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('country', h.country, 'scale', h.scale, 'qualification', h.qualification, 'mark', h.mark, 'value', h.val, 'unit_printed', strpos(h.mark, '%') > 0,
                     'quote', h.quote, 'job', v_job, 'hold', case
                       when coalesce(h.country, '') !~ '^[A-Z]{2}$' then 'NO_COUNTRY'
                       when coalesce(h.qualification, '') = '' then 'NO_QUALIFICATION'
                       when h.band is not null then 'BAND_ROW'  -- a row of an entry band is no course's own mark
                       when h.times > 1 then 'TWO_MARKS_FOR_ONE_LABEL'
                       when h.scale is null or h.scale not in ('percentage', 'points', 'aggregate', 'gpa', 'rank') then 'SCALE_DIFFERS'
                       when h.val is null or h.val <= 0 or (h.scale = 'percentage' and h.val > 100) then 'MARK_OUT_OF_RANGE'  -- fixed: a percentage
                       when coalesce(h.mark, '') = '' or strpos(coalesce(h.quote, ''), h.mark) = 0 then 'MARK_NOT_IN_QUOTE'
                       when length(h.quote) > 300 then 'QUOTE_TOO_LONG' end,  -- fixed: the quote column's own width
                     'more', jsonb_strip_nulls(jsonb_build_object('reader', 'entry_tables_v1', 'shape', o -> 'reader', 'mapping_version', v_map, 'further', h.c -> 'further', 'note', h.c -> 'note',
                                                                  'alternative', h.c -> 'alternative', 'of', h.c -> 'of', 'level_label', h.c -> 'level_label', 'line', h.c -> 'line', 'own_column', h.c -> 'own_column')))) order by h.n)
    into v_out from h;
  return coalesce(v_out, jsonb_build_array(jsonb_build_object('hold', 'PAGE_DATA_NO_ROW')));
end $function$;
comment on function security.entry_page_data_rows_v1(uuid, uuid, text, text) is 'CF-247 s2274: the entry marks by country one stored course page states in its own data, from the newest signed reading of its bytes with the university''s present json_rows mapping, or the hold. Reads only.';

create or replace function security.entry_page_data_codes_v1(p_provider uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the university's own codes its bound course pages print (rule line code=), from the container's signed answers: each course's, and each code with the
  -- register code printed beside it, else the register codes of the courses whose page prints it. unread: the active courses nothing is known about yet (no
  -- bound page, a page that is not the university's own, no complete text, or no signed answer); while there is one, nothing says that a code is no other course's
  with k as materialized (select security.untether_course_country_rows_keys_v1(p_provider) keys, security.reader_build_intended_v1() ->> 'build' build),
  t as materialized (select c.id, upper(c.course_code) own, security.untether_course_country_rows_shape_v1(a.answer) said, pg.printed, pg.source_url
          from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active'
          left join lateral security.course_country_rows_page_v1(p_provider, c.id, k.keys) pg on true
          left join pipeline.untether_op_answers a on a.operation = 'course_country_rows' and a.copy_digest = pg.ref ->> 'copy' and a.registration = pg.ref ->> 'registration'
                and a.rule_set_version = pg.ref ->> 'rules' and a.reader_build = k.build and pg.printed is not null
                and security.provider_page_host_v1(p_provider, pg.source_url) = 'own'),
  w as (select t.id, t.own, x ->> 'own' code, x ->> 'beside' beside from t, jsonb_array_elements(coalesce(t.said -> 'codes', '[]'::jsonb)) x)
  select jsonb_build_object('unread', (select count(*) from t where t.said is null),
           'courses', coalesce((select jsonb_object_agg(z.id, z.codes) from (select w.id, jsonb_agg(jsonb_build_object('own', w.code, 'beside', w.beside)) codes from w group by 1) z), '{}'::jsonb),
           'owners', coalesce((select jsonb_object_agg(z.code, z.owns) from (select w.code, jsonb_agg(distinct coalesce(w.beside, w.own)) owns from w group by 1) z), '{}'::jsonb))
$function$;
comment on function security.entry_page_data_codes_v1(uuid) is 'CF-247 s2274: the codes of its own a university''s bound course pages print, from the signed answers, with whose they are and how many pages are still unread. Reads only.';

create or replace function security.entry_page_data_source_v1(p_course uuid, p_provider uuid, p_page uuid, p_codes jsonb)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
-- the stored copy that states one course page's marks: the page itself, or (rule lines code and address) the one stored answer whose address holds the page's own code
declare v_rule jsonb := security.entry_country_rows_rule_v1(security.reader_rule_v1(p_provider, 'aer', 'course_country_rows', null)); e record; v_said jsonb := coalesce(p_codes -> 'courses' -> p_course::text, '[]'::jsonb); v_code text[]; v_beside text[]; v_own text; v_rx text; v_n int;
begin
  select a.id, a.source_url, a.content_hash into e from pipeline.evidence_artifacts a where a.id = p_page;
  if v_rule ->> 'address' is null then return jsonb_build_object('ev', e.id, 'url', e.source_url, 'sha', e.content_hash, 'more', '{}'::jsonb); end if;
  v_code := array(select distinct z ->> 'own' from jsonb_array_elements(v_said) z);
  v_beside := array(select distinct z ->> 'beside' from jsonb_array_elements(v_said) z where z ->> 'beside' is not null);
  -- a page that prints its register code beside its own code says itself whose the code is. Without that, only the pages of every active course together say it
  if cardinality(v_beside) = 0 and coalesce((p_codes ->> 'unread')::int, 1) > 0 then return jsonb_build_object('hold', 'OWN_CODES_NOT_ALL_READ', 'unread', p_codes -> 'unread'); end if;
  if cardinality(v_code) = 0 then return jsonb_build_object('hold', 'OWN_CODE_NOT_PRINTED'); end if;
  if cardinality(v_code) > 1 then return jsonb_build_object('hold', 'OWN_CODE_AMBIGUOUS', 'codes', to_jsonb(v_code)); end if;
  -- where the wording also names the register code printed beside it (a second capture group), that code is this course's own and no other
  if cardinality(v_beside) > 0 then
    select upper(c.course_code) into v_own from catalogue.courses c where c.id = p_course;
    if cardinality(v_beside) > 1 or v_beside[1] is distinct from v_own then return jsonb_build_object('hold', 'OWN_CODE_OF_ANOTHER_COURSE', 'codes', to_jsonb(v_beside)); end if;
  end if;
  if jsonb_array_length(coalesce(p_codes -> 'owners' -> v_code[1], '[]'::jsonb)) <> 1 then return jsonb_build_object('hold', 'OWN_CODE_ON_TWO_COURSES', 'codes', p_codes -> 'owners' -> v_code[1]); end if;
  v_rx := replace(v_rule ->> 'address', '{code}', regexp_replace(v_code[1], '([^A-Za-z0-9])', '\\\1', 'g'));
  select count(distinct a.source_url) into v_n from pipeline.evidence_artifacts a
   where a.entity_id = p_provider and a.source_url ~* v_rx and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and (a.valid_to is null or a.valid_to > now());
  if v_n = 0 then return jsonb_build_object('hold', 'PAGE_DATA_NOT_STORED', 'code', v_code[1]); end if;
  if v_n > 1 then return jsonb_build_object('hold', 'DATA_ADDRESS_AMBIGUOUS', 'code', v_code[1]); end if;
  select a.id, a.source_url, a.content_hash into e from pipeline.evidence_artifacts a
   where a.entity_id = p_provider and a.source_url ~* v_rx and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and (a.valid_to is null or a.valid_to > now())
   order by coalesce(a.captured_at, a.created_at) desc, a.created_at desc, a.id limit 1;
  if security.provider_page_host_v1(p_provider, e.source_url) is distinct from 'own' then return jsonb_build_object('hold', 'COPY_NOT_OWN_HOST'); end if;
  return jsonb_build_object('ev', e.id, 'url', e.source_url, 'sha', e.content_hash, 'more', jsonb_build_object('course_page', p_page, 'own_code', v_code[1], 'register_code_beside', v_beside[1]));
end $function$;
comment on function security.entry_page_data_source_v1(uuid, uuid, uuid, jsonb) is 'CF-247 s2274: the stored copy that states one course page''s marks: the page itself, or the one stored answer whose address holds the code only that page prints; or the hold. Reads only.';

create or replace function security.entry_page_data_submit_v1(p_courses uuid[], p_reason text, p_by text default null)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- sends the stored copies that state the named courses' marks to entry_tables_v1 with their university's json_rows mapping; a copy already read with it is not sent again
declare g record; v_max int := least(security.pipeline_num_v1('aer_container.job_items_max', 500), security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000))::int;
  v_quals jsonb; v_set jsonb; v_maps jsonb; v_ver text; v_job uuid; v_chunk uuid[]; i int; v_jobs jsonb := '[]'::jsonb; v_items int := 0; v_held jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call', cardinality(p_courses), v_max using errcode = '22023'; end if;
  v_quals := public.svc_aer_qualifications_v1();
  for g in
    with u as (
      select z.id, k.id kid, k.provider_id pid, k.lifecycle_status, b.ev page, e.storage_path, e.content_hash, e.valid_to, e.source_url, y.iso_alpha2 home,
             coalesce((security.entry_country_rows_rule_v1(security.reader_rule_v1(k.provider_id, 'aer', 'course_country_rows', null)) ->> 'data')::boolean, false) ruled
        from (select distinct q id from unnest(p_courses) q where q is not null) z
        left join catalogue.courses k on k.id = z.id
        left join catalogue.providers p on p.id = k.provider_id left join ref.countries y on y.id = p.country_id
        left join lateral (select gg.evidence_id ev from pipeline.coverage_course_pages gg where gg.course_id = z.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) b on true
        left join pipeline.evidence_artifacts e on e.id = b.ev),
    w as (
      select u.*, case when u.kid is null then 'COURSE_UNKNOWN' when u.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE' when not u.ruled then 'RULE_NOT_SET'
                       when u.page is null then 'NO_BOUND_PAGE'
                       when u.storage_path is null or coalesce(u.content_hash, '') !~ '^[0-9a-f]{64}$' or u.valid_to <= now() then 'COPY_NOT_OPEN'
                       when security.provider_page_host_v1(u.pid, u.source_url) is distinct from 'own' then 'COPY_NOT_OWN_HOST' end page_hold from u),
    pc as materialized (select d.pid, security.entry_page_data_codes_v1(d.pid) codes from (select distinct w.pid from w where w.page_hold is null) d),
    s as materialized (select w.id, w.pid, w.home, w.page_hold, case when w.page_hold is null then security.entry_page_data_source_v1(w.id, w.pid, w.page, pc.codes) end src from w left join pc on pc.pid = w.pid),
    c as (
      select s.id, s.pid, s.home, (s.src ->> 'ev')::uuid ev, m.mapping, m.version,
             case when s.page_hold is not null then s.page_hold when s.src ? 'hold' then s.src ->> 'hold' when m.id is null then 'PAGE_DATA_NO_MAPPING'
                  when security.entry_page_data_rows_v1(s.pid, (s.src ->> 'ev')::uuid, s.src ->> 'url', s.src ->> 'sha') #>> '{0,hold}' is distinct from 'PAGE_DATA_NOT_READ' then 'ALREADY_READ' end hold
        from s left join lateral (select m0.id, m0.mapping, m0.version from pipeline.aer_table_mappings m0
                                   where m0.provider_id = s.pid and m0.state <> 'retired' and m0.source_id is null and s.src ->> 'url' like m0.url_like and m0.mapping ->> 'shape' = 'json_rows'
                                   order by m0.version desc limit 1) m on true)
    select c.pid, c.hold, count(*)::int n, array_agg(distinct c.ev order by c.ev) evs,
           jsonb_object_agg(c.ev::text, jsonb_build_object('mapping', c.mapping, 'version', c.pid::text || ':v' || c.version, 'provider_country', c.home)) filter (where c.hold is null) maps
      from c group by c.pid, c.hold
  loop
    if g.hold is not null then v_held := jsonb_set(coalesce(v_held, '{}'::jsonb), array[g.hold], to_jsonb(coalesce((v_held ->> g.hold)::int, 0) + g.n)); continue; end if;
    i := 1;
    while i <= cardinality(g.evs) loop
      v_chunk := g.evs[i : i + v_max - 1]; v_job := gen_random_uuid();
      select jsonb_object_agg(k, v) into v_maps from jsonb_each(g.maps) q(k, v) where k::uuid = any (v_chunk);
      v_ver := 'entry-tables-v1@' || left(md5(v_maps::text), 8);  -- the mapping set is part of the result identity, as security.aer_container_submit_v1
      v_set := jsonb_build_object('refs', public.svc_entry_country_refs_v1(),
        'quals', case when coalesce((v_quals ->> 'on')::boolean, false) then coalesce(v_quals -> 'qualifications', '[]'::jsonb) else '[]'::jsonb end,
        'aliases', case when security.pipeline_num_v1('reading.entry_country_aliases_on', 0) >= 1 then coalesce(security.toolset_setting('pipeline', 'reading.entry_country_aliases'), '{}'::jsonb) else '{}'::jsonb end,
        'opts', jsonb_build_object('minRows', security.pipeline_num_v1('reading.entry_html_table_min_rows', 5)),
        'minimum_patterns', coalesce(security.reader_rule_v1(g.pid, 'aer', 'minimum_patterns', null), '[]'::jsonb),
        'grade_scale_patterns', coalesce(security.reader_rule_v1(g.pid, 'aer', 'grade_scale_patterns', null), '[]'::jsonb), 'mappings_by_evidence', v_maps);
      insert into pipeline.reader_submissions (job_id, provider_ids, route, pilot_tag, items, reader_version, requested_by, reason)
      values (v_job, array[g.pid], 'entry_tables_v1', 'aer-page-data', cardinality(v_chunk), v_ver, coalesce(p_by, current_user), btrim(p_reason));
      perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', 'entry_tables_v1', 'evidence_ids', to_jsonb(v_chunk),
        'settings', v_set, 'reader_version', v_ver, 'requested_by', coalesce(p_by, 'aer-page-data'), 'reason', btrim(p_reason)));
      v_jobs := v_jobs || to_jsonb(v_job); v_items := v_items + cardinality(v_chunk); i := i + v_max;
    end loop;
  end loop;
  return jsonb_build_object('route', 'security.entry_page_data_submit_v1', 'jobs', v_jobs, 'items', v_items, 'held', coalesce(v_held, '{}'::jsonb), 'next', 'security.admit_now_country_rows_v1 when the jobs are answered');
end $function$;
comment on function security.entry_page_data_submit_v1(uuid[], text, text) is 'CF-247 s2274: sends the stored copies that state the named courses'' marks to the container route entry_tables_v1 with their university''s json_rows mapping. Fetches nothing and writes no catalogue value. Service role only.';

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('security.entry_country_rows_rule_v1(jsonb)'::regprocedure);
  a := $a$v_notes jsonb := '[]'::jsonb; v_bad text;$a$;
  b := $b$v_notes jsonb := '[]'::jsonb; v_bad text; v_data boolean := false; v_code text; v_addr text;  -- s2274: marks a page's own data states$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    elsif v_bad is null and v_role = 'note' then$a$;
  b := $b$    elsif v_bad is null and v_role = 'data' then
      if v_re <> 'json_rows' then v_bad := 'the data shape is json_rows'; else v_data := true; end if;  -- s2274
    elsif v_bad is null and v_role = 'code' then
      if v_code is not null or v_re !~ '\((?!\?)' then v_bad := 'one code line, with a capture group'; else v_code := v_re; end if;
    elsif v_bad is null and v_role = 'address' then
      if v_addr is not null or strpos(v_re, '{code}') = 0 then v_bad := 'one address line, naming {code}'; else v_addr := v_re; end if;
    elsif v_bad is null and v_role = 'note' then$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'the role is row:..., year or note'$a$;
  b := $b$'the role is row:..., data, code, address, year or note'$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$if jsonb_array_length(v_rows) = 0 then return jsonb_build_object('problem', 'at least one row line is needed');$a$;
  b := $b$if jsonb_array_length(v_rows) = 0 and not v_data then return jsonb_build_object('problem', 'at least one row line, or data=json_rows, is needed');
  elsif jsonb_array_length(v_rows) > 0 and v_data then return jsonb_build_object('problem', 'marks are read from row lines or from data=json_rows, not both');
  elsif (v_code is null) <> (v_addr is null) or v_code is not null and not v_data then return jsonb_build_object('problem', 'code and address are given together, with data=json_rows');$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'notes', v_notes);
end$a$;
  b := $b$'notes', v_notes) || case when v_data then jsonb_strip_nulls(jsonb_build_object('data', true, 'code', v_code, 'address', v_addr)) else '{}'::jsonb end;
end$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.admit_now_country_rows_proofs_v1(uuid[])'::regprocedure);
  a := $a$v_live jsonb; v_cc uuid;$a$;
  b := $b$v_live jsonb; v_cc uuid; v_src jsonb; v_codes jsonb; v_codes_of uuid;  -- s2274$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    course_id := r.rid; provider_id := r.pid;$a$;
  b := $b$    -- s2274: the marks the page states in its own data, from the container's signed reading of these very bytes; every check above and below is the same
    if v_reason is null and coalesce((security.entry_country_rows_rule_v1(v_keys -> 'aer.course_country_rows') ->> 'data')::boolean, false) then
      if v_codes_of is distinct from r.pid then v_codes := security.entry_page_data_codes_v1(r.pid); v_codes_of := r.pid; end if;
      v_src := security.entry_page_data_source_v1(r.id, r.pid, r.ev, v_codes);
      v_loc := jsonb_set(v_loc, '{rows}', (v_loc -> 'rows') || case when v_src ? 'hold' then jsonb_build_array(v_src) else (
        select jsonb_agg(z || jsonb_build_object('ev', v_src -> 'ev', 'url', v_src -> 'url') || case when z ? 'more' then jsonb_build_object('more', (z -> 'more') || jsonb_strip_nulls(v_src -> 'more')) else '{}'::jsonb end order by o)
          from jsonb_array_elements(security.entry_page_data_rows_v1(r.pid, (v_src ->> 'ev')::uuid, v_src ->> 'url', v_src ->> 'sha')) with ordinality y(z, o)) end);
    end if;
    course_id := r.rid; provider_id := r.pid;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$detail := null; reason := x ->> 'hold';$a$;
  b := $b$detail := null; reason := x ->> 'hold'; job_id := coalesce((x ->> 'job')::uuid, v_job);
      evidence_id := coalesce((x ->> 'ev')::uuid, r.ev); url := coalesce(x ->> 'url', r.source_url);$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$and (w.evidence_id = r.ev or$a$;
  b := $b$and (w.evidence_id = coalesce((x ->> 'ev')::uuid, r.ev) or$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$jsonb_build_object('line', x -> 'line')$a$;
  b := $b$coalesce(x -> 'more', jsonb_build_object('line', x -> 'line'))$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

revoke all on function security.entry_page_data_rows_v1(uuid, uuid, text, text), security.entry_page_data_codes_v1(uuid), security.entry_page_data_source_v1(uuid, uuid, uuid, jsonb), security.entry_page_data_submit_v1(uuid[], text, text) from public, anon, authenticated;
grant execute on function security.entry_page_data_rows_v1(uuid, uuid, text, text), security.entry_page_data_codes_v1(uuid), security.entry_page_data_source_v1(uuid, uuid, uuid, jsonb), security.entry_page_data_submit_v1(uuid[], text, text) to service_role;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_country_rows_rule_v1(jsonb)'::regprocedure) is distinct from '3059839ddae286db64483c7f1442f70a' then
    raise exception 's2274 read-back: security.entry_country_rows_rule_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_country_rows_proofs_v1(uuid[])'::regprocedure) is distinct from '38888db2312881ebf856b3a0511f2e67' then
    raise exception 's2274 read-back: security.admit_now_country_rows_proofs_v1 is not the definition of this change'; end if;
  if has_function_privilege('anon', 'security.entry_page_data_submit_v1(uuid[], text, text)', 'execute') or has_function_privilege('authenticated', 'security.entry_page_data_submit_v1(uuid[], text, text)', 'execute') then
    raise exception 's2274 read-back: the submit function is open to more than the service'; end if;
end $post$;
