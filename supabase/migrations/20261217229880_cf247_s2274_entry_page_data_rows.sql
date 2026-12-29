-- CF-247 s2274 Entry-CountryRowsFromPageData (COORD-S1 release 444 section 1, "bound to the course"; author lane S1-Build-3; S1-Build numbers, merges and
-- deploys). Generic engine: no country, university, address, script name, field name, mark or scale is written here. Stacked on s2269.
--   Some course pages state their entry marks by country only in the page's own data, not in its text. The reader (s2272, mapping shape json_rows) turns such
--   data into signed rows, but the entry route files rows under a university, never under the course whose page it is.
--   (1) aer.course_country_rows takes one more line, data=json_rows: this university's course pages state marks in their own data. No value is written here.
--   (2) security.entry_page_data_rows_v1: read only. The rows of the newest signed entry_tables_v1 reading of the bound copy's own bytes, read with the
--       university's present json_rows mapping. Each gives its country, qualification, mark and quote; two marks for one qualification, a mark outside its
--       quote, a band's row or a row of no country is held by name; no such reading is one hold.
--   (3) security.admit_now_country_rows_proofs_v1 adds those rows to the text's own, behind the same checks: bound page on the own site, identity exactly this
--       course, open copy, international view, audience, year, locks, overrides, other live rows. security.admit_now_country_rows_v1 keeps what the reading
--       says about a row (reader, mapping version, further marks) beside it.
--   (4) security.entry_page_data_submit_v1: sends the bound copies of the named courses to the container route entry_tables_v1. Stored copies only: nothing is
--       fetched. Nothing runs by itself: no job, schedule or setting.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No table. No temporary objects. Spend: none.
-- Replaces: security.entry_country_rows_rule_v1, security.admit_now_country_rows_proofs_v1, security.admit_now_country_rows_v1 (edited in place; every other line is s2269's)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2274-entry-page-data-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2274_entry_page_data_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_country_rows_rule_v1(jsonb)'::regprocedure) is distinct from 'c034cb55db9fa4ef69592c5e29e0aaf5' then
    raise exception 's2274 pre-flight: security.entry_country_rows_rule_v1 is not the definition of s2269 this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_country_rows_proofs_v1(uuid[])'::regprocedure) is distinct from '186f00c3b181ed740eafd25eac9c8e7b' then
    raise exception 's2274 pre-flight: security.admit_now_country_rows_proofs_v1 is not the definition of s2269 this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_country_rows_v1(uuid[],text,boolean)'::regprocedure) is distinct from '4900e1f032da169db04bec5349cc92fb' then
    raise exception 's2274 pre-flight: security.admit_now_country_rows_v1 is not the definition of s2269 this change edits'; end if;
end $pre$;

update pipeline.reader_rule_keys set help = help || ' "data=json_rows": the marks stand in the page''s own data; they are read by the university''s table mapping of shape json_rows, and no row line is given.'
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
   where x.evidence_id = p_evidence and x.route = 'entry_tables_v1' and x.status = 'ok' and x.evidence_sha256 = p_sha order by x.recorded_at desc, x.job_id limit 1;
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
                                                                  'alternative', h.c -> 'alternative', 'of', h.c -> 'of', 'level_label', h.c -> 'level_label')))) order by h.n)
    into v_out from h;
  return coalesce(v_out, jsonb_build_array(jsonb_build_object('hold', 'PAGE_DATA_NO_ROW')));
end $function$;
comment on function security.entry_page_data_rows_v1(uuid, uuid, text, text) is 'CF-247 s2274: the entry marks by country one stored course page states in its own data, from the newest signed reading of its bytes with the university''s present json_rows mapping, or the hold. Reads only.';

create or replace function security.entry_page_data_submit_v1(p_courses uuid[], p_reason text, p_by text default null)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- sends the bound stored copies of the named courses to entry_tables_v1 with their university's json_rows mapping; a copy already read with it is not sent again
declare g record; v_max int := least(security.pipeline_num_v1('aer_container.job_items_max', 500), security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000))::int;
  v_quals jsonb; v_set jsonb; v_maps jsonb; v_ver text; v_job uuid; v_chunk uuid[]; i int; v_jobs jsonb := '[]'::jsonb; v_items int := 0; v_held jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then raise exception 'INVALID_INPUT: % courses named; at most % in one call', cardinality(p_courses), v_max using errcode = '22023'; end if;
  v_quals := public.svc_aer_qualifications_v1();
  for g in
    with c as (
      select u.id, k.provider_id pid, b.ev, e.source_url, m.mapping, m.version, y.iso_alpha2 home,
             case when k.id is null then 'COURSE_UNKNOWN' when k.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
                  when not coalesce((security.entry_country_rows_rule_v1(security.reader_rule_v1(k.provider_id, 'aer', 'course_country_rows', null)) ->> 'data')::boolean, false) then 'RULE_NOT_SET'
                  when b.ev is null then 'NO_BOUND_PAGE'
                  when e.storage_path is null or coalesce(e.content_hash, '') !~ '^[0-9a-f]{64}$' or e.valid_to <= now() then 'COPY_NOT_OPEN'
                  when security.provider_page_host_v1(k.provider_id, e.source_url) is distinct from 'own' then 'COPY_NOT_OWN_HOST'
                  when m.id is null then 'PAGE_DATA_NO_MAPPING'
                  when security.entry_page_data_rows_v1(k.provider_id, b.ev, e.source_url, e.content_hash) #>> '{0,hold}' is distinct from 'PAGE_DATA_NOT_READ' then 'ALREADY_READ' end hold
        from (select distinct z id from unnest(p_courses) z where z is not null) u
        left join catalogue.courses k on k.id = u.id
        left join catalogue.providers p on p.id = k.provider_id left join ref.countries y on y.id = p.country_id
        left join lateral (select gg.evidence_id ev from pipeline.coverage_course_pages gg where gg.course_id = u.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) b on true
        left join pipeline.evidence_artifacts e on e.id = b.ev
        left join lateral (select m0.id, m0.mapping, m0.version from pipeline.aer_table_mappings m0
                            where m0.provider_id = k.provider_id and m0.state <> 'retired' and m0.source_id is null and e.source_url like m0.url_like and m0.mapping ->> 'shape' = 'json_rows'
                            order by m0.version desc limit 1) m on true)
    select c.pid, c.hold, count(*)::int n, array_agg(distinct c.ev order by c.ev) evs,
           case when c.hold is null then jsonb_object_agg(c.ev::text, jsonb_build_object('mapping', c.mapping, 'version', c.pid::text || ':v' || c.version, 'provider_country', c.home)) end maps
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
comment on function security.entry_page_data_submit_v1(uuid[], text, text) is 'CF-247 s2274: sends the bound stored copies of the named courses to the container route entry_tables_v1 with their university''s json_rows mapping. Fetches nothing and writes no catalogue value. Service role only.';

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('security.entry_country_rows_rule_v1(jsonb)'::regprocedure);
  a := $a$v_notes jsonb := '[]'::jsonb; v_bad text;$a$;
  b := $b$v_notes jsonb := '[]'::jsonb; v_bad text; v_data boolean := false;  -- s2274: marks a page's own data states$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    elsif v_bad is null and v_role = 'note' then$a$;
  b := $b$    elsif v_bad is null and v_role = 'data' then
      if v_re <> 'json_rows' then v_bad := 'the data shape is json_rows'; else v_data := true; end if;  -- s2274
    elsif v_bad is null and v_role = 'note' then$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'the role is row:..., year or note'$a$;
  b := $b$'the role is row:..., data, year or note'$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$if jsonb_array_length(v_rows) = 0 then return jsonb_build_object('problem', 'at least one row line is needed');$a$;
  b := $b$if jsonb_array_length(v_rows) = 0 and not v_data then return jsonb_build_object('problem', 'at least one row line, or data=json_rows, is needed');
  elsif jsonb_array_length(v_rows) > 0 and v_data then return jsonb_build_object('problem', 'marks are read from row lines or from data=json_rows, not both');$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'notes', v_notes);
end$a$;
  b := $b$'notes', v_notes) || case when v_data then jsonb_build_object('data', true) else '{}'::jsonb end;
end$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.admit_now_country_rows_proofs_v1(uuid[])'::regprocedure);
  a := $a$    course_id := r.rid; provider_id := r.pid;$a$;
  b := $b$    -- s2274: the marks the page states in its own data, from the container's signed reading of these very bytes; every check above and below is the same
    if v_reason is null and coalesce((security.entry_country_rows_rule_v1(v_rule) ->> 'data')::boolean, false) then
      v_loc := jsonb_set(v_loc, '{rows}', (v_loc -> 'rows') || security.entry_page_data_rows_v1(r.pid, r.ev, r.source_url, r.content_hash));
    end if;
    course_id := r.rid; provider_id := r.pid;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$detail := null; reason := x ->> 'hold';$a$;
  b := $b$detail := null; reason := x ->> 'hold'; job_id := coalesce((x ->> 'job')::uuid, v_job);$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$then v_live end;
      return next;$a$;
  b := $b$then v_live when reason = 'ROW_VERIFIED' then x -> 'more' end;
      return next;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.admit_now_country_rows_v1(uuid[],text,boolean)'::regprocedure);
  a := $a$'unit_printed', item.unit_printed), 'international'$a$;
  b := $b$'unit_printed', item.unit_printed) || coalesce(item.detail, '{}'::jsonb), 'international'$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2274: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

revoke all on function security.entry_page_data_rows_v1(uuid, uuid, text, text), security.entry_page_data_submit_v1(uuid[], text, text) from public, anon, authenticated;
grant execute on function security.entry_page_data_rows_v1(uuid, uuid, text, text), security.entry_page_data_submit_v1(uuid[], text, text) to service_role;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_country_rows_rule_v1(jsonb)'::regprocedure) is distinct from '488f81f492faa5c2e3bf061f66e1d76e' then
    raise exception 's2274 read-back: security.entry_country_rows_rule_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_country_rows_proofs_v1(uuid[])'::regprocedure) is distinct from '98b511a9f3fab22ec9465ed01ad775b8' then
    raise exception 's2274 read-back: security.admit_now_country_rows_proofs_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_country_rows_v1(uuid[],text,boolean)'::regprocedure) is distinct from 'e94e561b0ab1715998141a01462c0c0b' then
    raise exception 's2274 read-back: security.admit_now_country_rows_v1 is not the definition of this change'; end if;
  if has_function_privilege('anon', 'security.entry_page_data_submit_v1(uuid[], text, text)', 'execute') or has_function_privilege('authenticated', 'security.entry_page_data_submit_v1(uuid[], text, text)', 'execute') then
    raise exception 's2274 read-back: the submit function is open to more than the service'; end if;
end $post$;
