-- CF-247 s2292 Outcome-NotForInternationalStatement (approved by COORD-S1 under decision item 2, release 241 §5; with a country, release 353 §2 (a);
-- queue place release 468 §1). RULE 0 §8: a course the university itself says is not for international students gets one recorded outcome, through a person.
--   * Configuration: one generic reader rule key, all.not_international_statements: a list of "<scope>=<regular expression>". Scopes:
--       international=...          the course is not open to international students
--       student_visa=...           the course is not open on a student visa
--       country/<level codes>=...  a country row of the university's own entry document closes those study levels to that country's students
--     The words are set by the lanes. No phrase, university, country, course or level is in code. A wrong entry stops the reading and says which.
--   * security.course_not_international_read_v1 (reads only): the signed text of the course's own copies (security.course_rank_copies_v1: the bound copy, then
--     the newest open copy of each other address filed under it that is not refused), and the signed table reading (entry_tables_v1) of the university's
--     registered entry documents, whose rows without a minimum already carry the printed country and the row's own words. Nothing is parsed out of a page
--     here. The words are looked for before any view flag is asked, because such a page often shows no international view at all; the flag is shown on the item.
--     A copy at a domestic address, for another year, off the university's own site or of another course is named as not taken. A printed country must be
--     exactly one row of ref.countries, by its name; any other is named, never guessed.
--   * security.course_not_international_open_v1 (COORD-S1 in a direct session, or the service role): opens one Layer 4 item for each named course.
--     It writes no value and withdraws none.
--   * Layer 4 Inbox kind course_not_international, on the existing hooks: no screen change. A signed-in person of rank 4 or above accepts or rejects. The item
--     shows the live values that the words contradict, with their copies; taking those down stays with the governed withdrawal routes.
--   * security.course_not_international_release_v1: the reverse of an accept.
--   * For Zoho, the Portal and the website later (no consumer change now; nothing in G3): the rows of pipeline.course_not_international_statements whose item is
--     accepted: scope, country_id, level_codes, quote, evidence_id.
-- Nothing live is replaced. No job, schedule, setting or temporary object.
-- Replaces: nothing (new functions and tables)
-- Retires: nothing (there was no route for this outcome)
-- Guards: tests/uat/cf-247-s2292-not-for-international-statement-contract.spec.mjs; rolled-back database test supabase/tests/s2292_not_for_international_statement.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new tables and their foreign keys

do $pre$
begin
  if to_regclass('pipeline.course_not_international_items') is not null or to_regprocedure('security.course_not_international_read_v1(uuid,uuid[])') is not null then
    raise exception 's2292 pre-flight: the outcome already exists'; end if;
  if exists (select 1 from pipeline.layer4_inbox_kind_hooks where kind = 'course_not_international') then
    raise exception 's2292 pre-flight: the Inbox kind course_not_international already exists'; end if;
  if to_regprocedure('security.course_rank_copies_v1(uuid,uuid,jsonb)') is null or to_regprocedure('security.course_identity_outcome_v2(uuid,uuid)') is null
     or to_regprocedure('security.provider_page_host_v1(uuid,text)') is null or to_regprocedure('security.d74_domestic_course_url_v2(uuid,text)') is null then
    raise exception 's2292 pre-flight: a function it reads with is missing'; end if;
end $pre$;

-- 1. The configuration key
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'not_international_statements', 'Words that say a course is not for international students',
   'One entry per line: a scope, an equals sign and a regular expression (case ignored, from a word edge). Scopes: international (not open to international students), student_visa (not open on a student visa), country/<study level codes, comma between> (a country row of the university''s own entry document that closes those levels to that country; include the column heading in the words). A match opens a Layer 4 item for the course; it writes and withdraws nothing. Set per university.',
   'regex_list', null, 0, 'entries', 'security.course_not_international_read_v1 (s2292)', true, 59, 'CF-247 s2292 (release 241 §5)')
on conflict (field, rule_key) do nothing;

-- 2. The item and its statements
create table pipeline.course_not_international_items (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid not null references catalogue.courses(id),
  statement_digest text not null,
  bound_copy_silent boolean not null,
  status text not null default 'open' check (status in ('open', 'accepted', 'rejected', 'released', 'superseded')),
  opened_at timestamptz not null default now(),
  opened_by text not null,
  opened_reason text not null,
  decided_by uuid,
  decided_at timestamptz,
  reason text,
  event_id bigint
);
comment on table pipeline.course_not_international_items is 'CF-247 s2292 (release 241 §5): one Layer 4 item per course whose university prints that it is not for international students (all, on a student visa, or from a country). A person accepts or rejects; release reverses an accept. It writes and withdraws no value. Kept; never deleted.';
create unique index course_not_international_items_one_open on pipeline.course_not_international_items (course_id) where status = 'open';
create unique index course_not_international_items_one_accepted on pipeline.course_not_international_items (course_id) where status = 'accepted';
create index course_not_international_items_course on pipeline.course_not_international_items (course_id, id desc);
create index course_not_international_items_open on pipeline.course_not_international_items (provider_id, opened_at) where status = 'open';

create table pipeline.course_not_international_statements (
  id bigint generated always as identity primary key,
  item_id bigint not null references pipeline.course_not_international_items(id),
  course_id uuid not null references catalogue.courses(id),
  scope text not null check (scope in ('international', 'student_visa', 'country')),
  country_id uuid references ref.countries(id),
  level_codes text[],
  words text not null,
  quote text not null,
  evidence_id uuid not null references pipeline.evidence_artifacts(id),
  content_hash text not null,
  source_url text not null,
  captured_at timestamptz,
  basis jsonb not null,
  check ((scope = 'country') = (country_id is not null)),
  unique nulls not distinct (item_id, scope, country_id)
);
comment on table pipeline.course_not_international_statements is 'CF-247 s2292: the university''s own words of an item, one row per scope (and country), with the stored copy and its hash. The rows of an accepted item are the stored outcome that a consumer could read later.';
create index course_not_international_statements_course on pipeline.course_not_international_statements (course_id);
create index course_not_international_statements_country on pipeline.course_not_international_statements (country_id) where country_id is not null;
create index course_not_international_statements_evidence on pipeline.course_not_international_statements (evidence_id);
alter table pipeline.course_not_international_items enable row level security;
alter table pipeline.course_not_international_statements enable row level security;
revoke all on pipeline.course_not_international_items, pipeline.course_not_international_statements from public, anon, authenticated;

-- 3. The entries of the rule key, checked
create or replace function security.course_not_international_rules_v1(p_provider uuid)
returns table(ord integer, scope text, levels text[], re text, fault text)
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v jsonb := security.reader_rule_v1(p_provider, 'all', 'not_international_statements', '[]'::jsonb); x text; v_label text; v_n integer := 0;
begin
  if jsonb_typeof(v) is distinct from 'array' then ord := 0; fault := 'the value is not a list'; return next; return; end if;
  for x in select e from jsonb_array_elements_text(v) e loop
    v_n := v_n + 1; ord := v_n; fault := null; levels := null;
    v_label := lower(btrim(split_part(x, '=', 1)));
    re := btrim(substr(x, strpos(x, '=') + 1));
    scope := split_part(v_label, '/', 1);
    if strpos(x, '=') = 0 or re = '' then fault := 'no words after the scope';
    elsif scope = 'country' then
      select array_agg(distinct upper(btrim(l)) order by upper(btrim(l))) into levels from unnest(string_to_array(substr(v_label, 9), ',')) l where btrim(l) <> '';  -- fixed: after "country/"
      if levels is null then fault := 'a country entry names its study levels';
      elsif exists (select 1 from unnest(levels) l where not exists (select 1 from ref.study_levels s where upper(s.short_code) = l)) then fault := 'a study level code is not known'; end if;
    elsif v_label <> 'international' and v_label <> 'student_visa' then fault := 'the scope is not known';
    end if;
    if fault is null then
      begin
        perform regexp_match('', '\y(?:' || re || ')', 'i');
        if '' ~* ('^(?:' || re || ')$') then fault := 'the words match nothing at all'; end if;
      exception when others then fault := 'not a regular expression'; end;
    end if;
    return next;
  end loop;
end $function$;

-- 4. The reading: no write
create or replace function security.course_not_international_read_v1(p_provider_id uuid, p_course_ids uuid[] default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_faults jsonb; v_page boolean; v_country boolean; v_courses jsonb; v_docs jsonb := '[]'::jsonb; v_rows jsonb := '[]'::jsonb; v_unknown jsonb := '[]'::jsonb;
begin
  if p_provider_id is null or not exists (select 1 from catalogue.providers p where p.id = p_provider_id) then raise exception 'INVALID_INPUT: name the university' using errcode = '22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('entry', r.ord, 'fault', r.fault)) filter (where r.fault is not null), '[]'::jsonb),
         coalesce(bool_or(r.scope <> 'country'), false), coalesce(bool_or(r.scope = 'country'), false)
    into v_faults, v_page, v_country from security.course_not_international_rules_v1(p_provider_id) r;
  if v_faults <> '[]'::jsonb then return jsonb_build_object('ok', false, 'state', 'rule_invalid', 'faults', v_faults, 'courses', '[]'::jsonb); end if;
  if not (v_page or v_country) then return jsonb_build_object('ok', true, 'state', 'no_rule', 'courses', '[]'::jsonb); end if;

  -- the university's registered entry documents: the open stored copy, and the container's newest table reading of exactly those bytes
  if v_country then
    with d as materialized (
      select e.id, e.source_url, e.content_hash, e.captured_at, t.output, t.reader_version,
             case when security.provider_page_host_v1(p_provider_id, e.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
                  when t.output is null then 'DOCUMENT_NOT_READ'
                  when t.output->'proven' is distinct from 'true'::jsonb then 'DOCUMENT_READING_NOT_PROVEN' end fault
        from pipeline.entry_matrix_sources s
        join pipeline.evidence_artifacts e on e.id = s.evidence_id and e.content_hash = s.content_hash and e.storage_path is not null and (e.valid_to is null or e.valid_to > now())
        left join lateral (select r.output, r.reader_version from pipeline.reader_job_results r
                            where r.evidence_id = e.id and r.route = 'entry_tables_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                              and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
                            order by r.recorded_at desc, r.reader_version desc limit 1) t on true
       where s.provider_id = p_provider_id and s.status = 'read'),
    x as materialized (  -- the rows the reader kept no minimum for, each with its printed country and its own words
      select d.id, d.source_url, d.content_hash, d.captured_at, d.reader_version, k.v->>'quote' quote, regexp_replace(btrim(coalesce(k.v->>'country', '')), '\s+', ' ', 'g') country, r.ord, r.levels,
             regexp_substr(k.v->>'quote', '\y(?:' || r.re || ')', 1, 1, 'i') words
        from d cross join lateral jsonb_array_elements(case when jsonb_typeof(d.output->'result'->'dropped') = 'array' then d.output->'result'->'dropped' else '[]'::jsonb end) k(v)
        join security.course_not_international_rules_v1(p_provider_id) r on r.scope = 'country' and k.v->>'quote' ~* ('\y(?:' || r.re || ')')
       where d.fault is null),
    m as (select x.*, c.ids from x cross join lateral (select array_agg(n.id) ids from ref.countries n where x.country <> '' and (lower(n.name) = lower(x.country) or lower(n.official_name) = lower(x.country))) c)
    select (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', d.id, 'source_url', d.source_url, 'fault', d.fault) order by d.id), '[]'::jsonb) from d),
           (select coalesce(jsonb_agg(distinct m.country), '[]'::jsonb) from m where coalesce(cardinality(m.ids), 0) <> 1),
           (select coalesce(jsonb_agg(jsonb_build_object('country_id', m.ids[1], 'levels', to_jsonb(m.levels), 'words', m.words, 'quote', m.quote, 'evidence_id', m.id, 'source_url', m.source_url,
                     'content_hash', m.content_hash, 'captured_at', m.captured_at, 'reader_version', m.reader_version, 'entry', m.ord)), '[]'::jsonb) from m where cardinality(m.ids) = 1)
      into v_docs, v_unknown, v_rows;
  end if;

  with co as materialized (
    select c.id, l.short_code from catalogue.courses c left join ref.study_levels l on l.id = c.study_level_id
     where c.provider_id = p_provider_id and c.lifecycle_status = 'active' and (p_course_ids is null or c.id = any (p_course_ids))),
  k as materialized (select co.id course_id, z.evidence_id, z.is_bound, z.captured_at, z.source_url, z.content_hash, z.storage_path, z.valid_to, z.job_id, z.printed
                       from co cross join lateral security.course_rank_copies_v1(p_provider_id, co.id, null) z where v_page),
  h as materialized (  -- per copy and scope, the first entry whose words the signed text prints
    select distinct on (k.course_id, k.evidence_id, r.scope) k.*, r.scope, r.ord, regexp_instr(k.printed, '\y(?:' || r.re || ')', 1, 1, 0, 'i') at,
           regexp_substr(k.printed, '\y(?:' || r.re || ')', 1, 1, 'i') words
      from k join security.course_not_international_rules_v1(p_provider_id) r on r.scope <> 'country' and k.printed ~* ('\y(?:' || r.re || ')')
     order by k.course_id, k.evidence_id, r.scope, r.ord),
  j as materialized (
    select h.*, i.basis named_by, i.why, case
        when h.storage_path is null or coalesce(h.content_hash, '') !~ '^[0-9a-f]{64}$' or h.valid_to <= now() then 'COPY_NOT_OPEN'
        when security.provider_page_host_v1(p_provider_id, h.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
        when security.d74_domestic_course_url_v2(p_provider_id, h.source_url) then 'DOMESTIC_VIEW_SELECTED'
        when exists (select 1 from regexp_split_to_table(split_part(split_part(h.source_url, '#', 1), '?', 1), '/') s where s ~ '^(19|20)[0-9]{2}$' and s::int <> v_year) then 'ADDRESS_OF_ANOTHER_YEAR'
        when i.course_id is distinct from h.course_id then 'IDENTITY_NOT_THIS_COURSE' end fault  -- GOLD2: the copy itself proves this one course
      from h left join lateral (select y.course_id, y.basis, y.reason why from security.course_identity_outcome_v2(p_provider_id, h.evidence_id) y) i on true),
  p as (  -- one statement per scope: the bound copy first, then the newest
    select distinct on (j.course_id, j.scope) j.course_id, jsonb_build_object('scope', j.scope, 'words', left(j.words, 400), 'quote', btrim(substr(j.printed, greatest(1, j.at - 120), length(j.words) + 240)),  -- fixed: some text on each side, for the reader of the item
             'evidence_id', j.evidence_id, 'source_url', j.source_url, 'content_hash', j.content_hash, 'captured_at', j.captured_at,
             'basis', jsonb_build_object('is_bound', j.is_bound, 'identity', j.named_by, 'text_job', j.job_id, 'entry', j.ord,
                        'international_view', (select f.output->'international_view' from pipeline.reader_job_results f where f.evidence_id = j.evidence_id and f.route = 'fields_v1' and f.status = 'ok'
                                                  and f.evidence_sha256 = j.content_hash order by f.recorded_at desc limit 1))) s
      from j where j.fault is null order by j.course_id, j.scope, j.is_bound desc, j.captured_at desc nulls last, j.evidence_id),
  n as (  -- one statement per country of the course's study level: the newest document first
    select distinct on (co.id, w.v->>'country_id') co.id course_id, jsonb_build_object('scope', 'country', 'country_id', w.v->'country_id', 'levels', w.v->'levels', 'words', left(w.v->>'words', 400), 'quote', left(w.v->>'quote', 1000),  -- fixed: a bound on a stored quote
             'evidence_id', w.v->'evidence_id', 'source_url', w.v->'source_url', 'content_hash', w.v->'content_hash', 'captured_at', w.v->'captured_at',
             'basis', jsonb_build_object('reader_version', w.v->'reader_version', 'entry', w.v->'entry')) s
      from co cross join lateral jsonb_array_elements(v_rows) w(v) where w.v->'levels' ? upper(co.short_code)
     order by co.id, w.v->>'country_id', (w.v->>'captured_at')::timestamptz desc nulls last, w.v->>'evidence_id', (w.v->>'entry')::int),
  a as (select u.course_id, jsonb_agg(u.s order by u.s->>'scope', u.s->>'country_id') statements from (select * from p union all select * from n) u group by u.course_id)
  select coalesce(jsonb_agg(jsonb_build_object('course_id', co.id, 'statements', coalesce(a.statements, '[]'::jsonb),
           'not_taken', coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('evidence_id', j.evidence_id, 'scope', j.scope, 'why', j.fault, 'identity', case when j.fault = 'IDENTITY_NOT_THIS_COURSE' then coalesce(j.why, 'another course') end))) from j where j.course_id = co.id and j.fault is not null), '[]'::jsonb),
           -- the bound copy was read and does not print the words that another copy prints
           'bound_copy_silent', exists (select 1 from p where p.course_id = co.id) and not exists (select 1 from j where j.course_id = co.id and j.is_bound),
           -- every copy and document asked for was read, so words that are gone are really gone
           'complete', (not v_page or (exists (select 1 from k where k.course_id = co.id) and not exists (select 1 from k where k.course_id = co.id and k.printed is null)))
                       and not exists (select 1 from jsonb_array_elements(v_docs) q where q.value->>'fault' is not null)) order by co.id), '[]'::jsonb)
    into v_courses from co left join a on a.course_id = co.id;
  return jsonb_build_object('ok', true, 'state', 'read', 'provider_id', p_provider_id, 'courses', v_courses, 'documents', v_docs, 'countries_not_known', v_unknown);
end $function$;
comment on function security.course_not_international_read_v1(uuid, uuid[]) is
  'CF-247 s2292 (release 241 §5): what the university''s own signed copies print about a course not being for international students, by the rule key all.not_international_statements. Reads only.';

-- 5. One item per named course
create or replace function security.course_not_international_open_v1(p_provider_id uuid, p_course_ids uuid[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := left(btrim(coalesce(p_reason, '')), 500); v_ids uuid[]; v_max integer := greatest(1, security.pipeline_num_v1('courses.offering_hold_max', 100)::integer);
  v_read jsonb; c record; i pipeline.course_not_international_items; v_digest text; v_new bigint; v_out text; v_res jsonb := '[]'::jsonb; v_ev bigint;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if coalesce(auth.role(), '') <> 'service_role' then raise exception 'COORD-S1 or the service role required' using errcode = '42501'; end if;
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  select array_agg(distinct x) into v_ids from unnest(coalesce(p_course_ids, '{}'::uuid[])) x where x is not null;
  if v_ids is null then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(v_ids) > v_max then raise exception 'INVALID_INPUT: % courses is more than courses.offering_hold_max (%)', cardinality(v_ids), v_max using errcode = '22023'; end if;
  v_read := security.course_not_international_read_v1(p_provider_id, v_ids);
  if v_read->>'state' <> 'read' then return v_read; end if;

  for c in select x.id, r.v from unnest(v_ids) x(id) left join lateral (select e.value v from jsonb_array_elements(v_read->'courses') e where e.value->>'course_id' = x.id::text) r on true order by x.id loop
    v_new := null; i := null; v_digest := null;
    if c.v is null then v_out := 'not an active course of this university';
    else
      perform pg_advisory_xact_lock(hashtextextended('course_not_international:' || c.id, 0));
      select encode(sha256(convert_to(string_agg(concat_ws('|', s.value->>'scope', s.value->>'country_id', lower(regexp_replace(s.value->>'words', '\s+', ' ', 'g'))), E'\n'
                                                 order by s.value->>'scope', s.value->>'country_id'), 'UTF8')), 'hex') into v_digest from jsonb_array_elements(c.v->'statements') s;
      select * into i from pipeline.course_not_international_items o where o.course_id = c.id and o.status = 'open';
      if v_digest is null then
        v_out := 'the words are not printed';
        if i.id is not null and (c.v->>'complete')::boolean then
          update pipeline.course_not_international_items set status = 'superseded', decided_at = now(), reason = 'the words are no longer printed' where id = i.id;
          v_out := 'closed: the words are no longer printed';
        elsif i.id is not null then v_out := 'left open: a copy or document is not read'; end if;
      elsif i.statement_digest = v_digest then v_out := 'already open';
      elsif exists (select 1 from (select o.status, o.statement_digest from pipeline.course_not_international_items o where o.course_id = c.id and o.status in ('accepted', 'rejected') order by o.decided_at desc, o.id desc limit 1) l
                     where l.statement_digest = v_digest) then
        v_out := 'already decided on the same words';
        if i.id is not null then update pipeline.course_not_international_items set status = 'superseded', decided_at = now(), reason = 'the words are again those already decided' where id = i.id; end if;
      else
        if i.id is not null then update pipeline.course_not_international_items set status = 'superseded', decided_at = now(), reason = 'the words changed' where id = i.id; end if;
        insert into pipeline.course_not_international_items (provider_id, course_id, statement_digest, bound_copy_silent, opened_by, opened_reason)
        values (p_provider_id, c.id, v_digest, (c.v->>'bound_copy_silent')::boolean, security.session_actor_v1(), v_reason) returning id into v_new;
        insert into pipeline.course_not_international_statements (item_id, course_id, scope, country_id, level_codes, words, quote, evidence_id, content_hash, source_url, captured_at, basis)
        select v_new, c.id, s.value->>'scope', (s.value->>'country_id')::uuid, case when jsonb_typeof(s.value->'levels') = 'array' then array(select jsonb_array_elements_text(s.value->'levels')) end,
               s.value->>'words', s.value->>'quote', (s.value->>'evidence_id')::uuid, s.value->>'content_hash', s.value->>'source_url', (s.value->>'captured_at')::timestamptz, s.value->'basis'
          from jsonb_array_elements(c.v->'statements') s;
        v_out := 'opened';
      end if;
    end if;
    v_res := v_res || jsonb_build_array(jsonb_build_object('course_id', c.id, 'outcome', v_out, 'item_id', coalesce(v_new, i.id), 'statements', jsonb_array_length(coalesce(c.v->'statements', '[]'::jsonb)),
                                                           'not_taken', coalesce(c.v->'not_taken', '[]'::jsonb)));
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('courses', 'course_not_international_open', p_provider_id::text,
          jsonb_build_object('decision', 'COORD-S1 release 241 §5, 353 §2 (a)', 'provider_id', p_provider_id, 'reason', v_reason, 'courses', v_res, 'documents', v_read->'documents',
                             'countries_not_known', v_read->'countries_not_known', 'actor', security.session_actor_v1()), null) returning id into v_ev;
  return jsonb_build_object('ok', true, 'state', 'read', 'asked', cardinality(v_ids), 'opened', (select count(*) from jsonb_array_elements(v_res) z where z.value->>'outcome' = 'opened'),
                            'courses', v_res, 'countries_not_known', v_read->'countries_not_known', 'event_id', v_ev);
end $function$;
comment on function security.course_not_international_open_v1(uuid, uuid[], text) is
  'CF-247 s2292 (release 241 §5): opens one Layer 4 item for each named course whose university prints that it is not for international students. Writes and withdraws no value.';

-- 6. The live values the words contradict (reads only)
create or replace function security.course_not_international_conflicts_v1(p_item_id bigint)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with i as (select x.* from pipeline.course_not_international_items x where x.id = p_item_id),
  s as (select t.scope, t.country_id from pipeline.course_not_international_statements t where t.item_id = p_item_id),
  v as (
    select 'Fee' field, f.fee_year || ' ' || f.currency_code || ' ' || f.amount val, f.evidence_id from i join catalogue.course_fees f on f.course_id = i.course_id and f.status = 'active' and f.audience = 'international'
     where exists (select 1 from s where s.scope <> 'country')
    union all
    select 'English', coalesce(q.overall_score::text, q.score_grade, 'score'), q.evidence_id from i join catalogue.course_english_requirements q on q.course_id = i.course_id and q.status = 'active'
     where exists (select 1 from s where s.scope <> 'country')
    union all
    select 'Start', coalesce(n.start_date::text, n.intake_year || ' ' || n.intake_label), n.evidence_id from i join catalogue.course_intakes n on n.course_id = i.course_id and coalesce(n.status, 'active') = 'active'
     where exists (select 1 from s where s.scope <> 'country')
    union all
    select 'Academic entry', coalesce((select k.name from ref.countries k where k.id = r.country_id) || ': ', '') || left(coalesce(r.min_grade, r.description, r.quote), 120), r.evidence_id  -- fixed: a short label for the item
      from i join catalogue.course_entry_requirements r on r.course_id = i.course_id and r.status = 'active' and r.audience is distinct from 'domestic'
     where exists (select 1 from s where s.scope <> 'country' or s.country_id = r.country_id)
    union all
    select 'Academic entry', k.name || ': ' || left(concat_ws(' ', m.qualification_name, m.min_grade), 120), m.evidence_id  -- fixed: a short label for the item
      from i join catalogue.courses c on c.id = i.course_id
      join catalogue.provider_entry_matrix m on m.provider_id = i.provider_id and m.status = 'active' and (m.course_id = i.course_id or (m.course_id is null and m.study_level_id = c.study_level_id))
      join s on s.scope = 'country' join ref.countries k on k.id = s.country_id and (m.country_id = k.id or m.country_code = k.iso_alpha2::text))
  select coalesce(jsonb_agg(jsonb_build_object('Field', g.field, 'Live values', g.n, 'Values', g.vals, 'Stored copies', g.copies) order by g.field), '[]'::jsonb)
    from (select v.field, count(*) n, (array_agg(distinct v.val))[1:8] vals, array_remove((array_agg(distinct v.evidence_id))[1:8], null) copies from v group by v.field) g  -- fixed: eight examples a field, for the item
$function$;

-- 7. The Inbox kind
create or replace function security.layer4_course_not_international_kind_v1()
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select '{"label": "Course not for international students, in the university''s own words", "order": 40, "choices": [
     {"key": "accept", "label": "The words apply to this course", "rank": 4, "returns": "Recorded as the outcome of the course, with its words and stored copy; no value is written or withdrawn"},
     {"key": "reject", "label": "The words do not apply", "rank": 4, "returns": "The item closes; the same words do not open it again"}]}'::jsonb
$function$;

create or replace function security.course_not_international_line_v1(p_item_id bigint)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  select string_agg(z.line, '; ' order by z.o) from (
    select case t.scope when 'country' then 3 when 'student_visa' then 2 else 1 end o,
           case t.scope when 'country' then 'not open to students from ' || string_agg(k.name, ', ' order by k.name) when 'student_visa' then 'not open on a student visa' else 'not open to international students' end line
      from pipeline.course_not_international_statements t left join ref.countries k on k.id = t.country_id where t.item_id = p_item_id group by t.scope) z
$function$;

create or replace function security.layer4_course_not_international_inbox_counts_v1()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with o as (select * from pipeline.course_not_international_items where status = 'open')
  select jsonb_build_object('kind', 'course_not_international', 'n', (select count(*) from o), 'oldest', (select min(o.opened_at) from o),
    'late', (select count(*) from o where o.opened_at < now() - make_interval(days => security.pipeline_num_v1('layer4.target_days', 7)::int)),
    'by_provider', coalesce((select jsonb_agg(jsonb_build_object('provider_id', z.provider_id, 'n', z.n, 'oldest', z.oldest) order by z.oldest)
                               from (select o.provider_id, count(*) n, min(o.opened_at) oldest from o group by 1) z), '[]'::jsonb))
$function$;

create or replace function security.layer4_course_not_international_inbox_page_v1(p_args jsonb)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with o as (select i.* from pipeline.course_not_international_items i
              where i.status = 'open' and (nullif(p_args->>'provider_id', '') is null or i.provider_id = (p_args->>'provider_id')::uuid)),
  x as (select o.* from o
         where nullif(p_args->>'after_ref', '') is null or (o.opened_at, o.id::text) > ((p_args->>'after_at')::timestamptz, p_args->>'after_ref')
         order by o.opened_at, o.id::text
         limit least(greatest(coalesce((p_args->>'limit')::int, 50), 1), 200))  -- fixed: page size bounds, as the Inbox's own
  select jsonb_build_object('kind', 'course_not_international',
    'before', case when nullif(p_args->>'after_ref', '') is not null then
                (select count(*) from o where (o.opened_at, o.id::text) <= ((p_args->>'after_at')::timestamptz, p_args->>'after_ref')) end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('kind', 'course_not_international', 'ref', x.id::text, 'provider_id', x.provider_id,
           'provider', (select coalesce(p.display_name, p.canonical_name) from catalogue.providers p where p.id = x.provider_id),
           'subject', (select coalesce(nullif(c.display_title, ''), c.canonical_title) from catalogue.courses c where c.id = x.course_id)
                      || coalesce(' · ' || (select string_agg(distinct g.registration_code, ', ') from catalogue.course_registrations g where g.course_id = x.course_id and g.status = 'active'), ''),
           'why', 'The university prints: ' || security.course_not_international_line_v1(x.id),
           'suggestion', case when z.n > 0 then 'Conflict: live values of the course stand against these words; read both copies first' else 'Accept if the words are about this course' end,
           'created_at', x.opened_at,
           'late', x.opened_at < now() - make_interval(days => security.pipeline_num_v1('layer4.target_days', 7)::int)) order by x.opened_at, x.id::text)
         from x cross join lateral (select jsonb_array_length(security.course_not_international_conflicts_v1(x.id)) n) z), '[]'::jsonb))
$function$;

create or replace function security.layer4_course_not_international_inbox_detail_v1(p_ref text)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select jsonb_build_object(
    'sections', jsonb_build_array(
      jsonb_build_object('key', 'course', 'title', 'Course', 'body', jsonb_build_object(
        'Course', coalesce(nullif(c.display_title, ''), c.canonical_title), 'Provider', (select coalesce(p.display_name, p.canonical_name) from catalogue.providers p where p.id = i.provider_id),
        'Outcome proposed', security.course_not_international_line_v1(i.id))),
      jsonb_build_object('key', 'statements', 'title', 'The university''s own words', 'body',
        (select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('Country', k.name, 'Study levels', to_jsonb(t.level_codes), 'Words', t.words, 'On the page', t.quote, 'Address', t.source_url,
                  'Stored copy (evidence)', t.evidence_id, 'Captured', t.captured_at, 'The course''s bound page', t.basis->'is_bound', 'The page is proved by', t.basis->'identity',
                  'International view on the page', t.basis->'international_view')) order by t.scope, k.name)
           from pipeline.course_not_international_statements t left join ref.countries k on k.id = t.country_id where t.item_id = i.id)),
      jsonb_build_object('key', 'conflict', 'title', 'Live values against these words', 'body',
        case when x.v = '[]'::jsonb then to_jsonb('None.'::text) else x.v end),
      jsonb_build_object('key', 'rule', 'title', 'The rule', 'body',
        case when i.bound_copy_silent then 'The course''s bound page does not print these words; another stored page of the course does. ' else '' end
        || 'A person decides. Accept records the outcome with its words and copy; it takes no live value down, that stays with the withdrawal routes. Reject closes the item. An accept can be released.')),
    'actions', jsonb_build_array(jsonb_build_object('key', 'accept', 'allowed', true), jsonb_build_object('key', 'reject', 'allowed', true)))
    from pipeline.course_not_international_items i
    left join catalogue.courses c on c.id = i.course_id
    cross join lateral (select security.course_not_international_conflicts_v1(i.id) v) x
   where i.id::text = p_ref and i.status = 'open'
$function$;

create or replace function security.layer4_course_not_international_inbox_decide_v1(p_ref text, p_choice text, p_value text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare i pipeline.course_not_international_items; v_ev bigint; v_conflicts jsonb; v_reason text := coalesce(nullif(btrim(coalesce(p_reason, '')), ''), 'Layer 4 Inbox: ' || p_choice);
begin
  -- Layer 4 decisions are made by people: a signed-in user of rank 4 or above
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 4 then raise exception 'a signed-in reviewer is required' using errcode = '42501'; end if;
  if p_choice is null or p_choice not in ('accept', 'reject') then raise exception 'unknown choice %', p_choice using errcode = '22023'; end if;
  select * into i from pipeline.course_not_international_items where id::text = p_ref and status = 'open' for update;
  if not found then
    return jsonb_build_object('ok', false, 'kind', 'course_not_international', 'choice', p_choice, 'ref', p_ref, 'request', 'This item has already been settled; refresh the Inbox.');
  end if;
  v_conflicts := security.course_not_international_conflicts_v1(i.id);
  if p_choice = 'accept' then  -- an earlier accepted outcome on other words gives way to this one
    update pipeline.course_not_international_items set status = 'superseded', reason = 'replaced by item ' || i.id where course_id = i.course_id and status = 'accepted';
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('layer4', 'inbox_decide', 'course_not_international:' || p_ref,
          jsonb_build_object('kind', 'course_not_international', 'ref', p_ref, 'choice', p_choice, 'reason', v_reason, 'course_id', i.course_id, 'provider_id', i.provider_id,
                             'outcome', case when p_choice = 'accept' then security.course_not_international_line_v1(i.id) else 'the words do not apply' end, 'live_values_against', v_conflicts,
                             'reverse', case when p_choice = 'accept' then format('select security.course_not_international_release_v1(array[%s]::bigint[], <reason>)', i.id) end),
          auth.uid()) returning id into v_ev;
  update pipeline.course_not_international_items set status = case p_choice when 'accept' then 'accepted' else 'rejected' end, decided_by = auth.uid(), decided_at = now(), reason = v_reason, event_id = v_ev
   where id = i.id;
  return jsonb_build_object('ok', true, 'kind', 'course_not_international', 'choice', p_choice, 'ref', p_ref, 'event_id', v_ev, 'returns',
    case when p_choice = 'reject' then 'Recorded: the words do not apply to this course.'
         when v_conflicts <> '[]'::jsonb then 'Recorded. The live values listed on the item stay until they are withdrawn through their own routes.'
         else 'Recorded as the outcome of the course.' end);
end $function$;

insert into pipeline.layer4_inbox_kind_hooks (kind, mode, kind_fn, counts_fn, page_fn, detail_fn, decide_fn, enabled, owner, note) values
  ('course_not_international', 'kind', 'security.layer4_course_not_international_kind_v1()', 'security.layer4_course_not_international_inbox_counts_v1()',
   'security.layer4_course_not_international_inbox_page_v1(jsonb)', 'security.layer4_course_not_international_inbox_detail_v1(text)',
   'security.layer4_course_not_international_inbox_decide_v1(text,text,text,text)', true, 'Outcome-NotForInternationalStatement (CF-247 s2292)',
   'Courses whose university prints that they are not for international students, on a student visa, or from a country (COORD-S1 release 241 §5, 353 §2 (a))');

-- 8. The reverse of an accept
create or replace function security.course_not_international_release_v1(p_item_ids bigint[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_res jsonb := '[]'::jsonb; x bigint; i pipeline.course_not_international_items; v_ev bigint; v_reason text := left(btrim(coalesce(p_reason, '')), 500);
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if coalesce(auth.role(), '') <> 'service_role' and (auth.uid() is null or coalesce(security.current_role_rank(), 0) < 4) then
      raise exception 'a reviewer, COORD-S1 or the service role is required' using errcode = '42501'; end if;
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the release' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  foreach x in array coalesce(p_item_ids, '{}'::bigint[]) loop
    select * into i from pipeline.course_not_international_items where id = x for update;
    if i.id is null or i.status <> 'accepted' then
      v_res := v_res || jsonb_build_array(jsonb_build_object('item_id', x, 'released', false, 'why', coalesce('not accepted (' || i.status || ')', 'unknown')));
    else
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('courses', 'course_not_international_release', i.course_id::text, jsonb_build_object('item_id', i.id, 'course_id', i.course_id, 'provider_id', i.provider_id, 'before', 'accepted', 'after', 'released',
                'reason', v_reason, 'actor', security.session_actor_v1()), auth.uid()) returning id into v_ev;
      update pipeline.course_not_international_items set status = 'released', reason = v_reason, event_id = v_ev, decided_at = now() where id = i.id;
      v_res := v_res || jsonb_build_array(jsonb_build_object('item_id', x, 'released', true, 'event_id', v_ev));
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'items', v_res);
end $function$;

-- 9. Rights and register
revoke all on function security.course_not_international_rules_v1(uuid), security.course_not_international_read_v1(uuid, uuid[]), security.course_not_international_open_v1(uuid, uuid[], text),
  security.course_not_international_conflicts_v1(bigint), security.course_not_international_line_v1(bigint), security.course_not_international_release_v1(bigint[], text),
  security.layer4_course_not_international_kind_v1(), security.layer4_course_not_international_inbox_counts_v1(), security.layer4_course_not_international_inbox_page_v1(jsonb),
  security.layer4_course_not_international_inbox_detail_v1(text), security.layer4_course_not_international_inbox_decide_v1(text, text, text, text) from public, anon, authenticated;
grant execute on function security.course_not_international_read_v1(uuid, uuid[]), security.course_not_international_open_v1(uuid, uuid[], text), security.course_not_international_release_v1(bigint[], text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.course_not_international_items', 'L4 admit', 'Admission', 'Layer 4 items: courses whose university prints that they are not for international students', 'active', '{}'::text[], 's2292', 'COORD-S1 release 241 §5'),
  ('table', 'pipeline.course_not_international_statements', 'L4 admit', 'Admission', 'The university''s words of each item, per scope and country; the stored outcome once accepted', 'active', '{}'::text[], 's2292', 'COORD-S1 release 353 §2 (a)'),
  ('function', 'security.course_not_international_read_v1', 'L4 admit', 'Admission', 'Reads the signed copies for the words of the rule key all.not_international_statements; no write', 'active', '{}'::text[], 's2292', 'COORD-S1 release 241 §5'),
  ('function', 'security.course_not_international_open_v1', 'L4 admit', 'Admission', 'Opens one Layer 4 item per named course; writes and withdraws no value', 'active', '{}'::text[], 's2292', 'COORD-S1 release 241 §5'),
  ('function', 'security.course_not_international_release_v1', 'L4 admit', 'Admission', 'The reverse of an accepted item', 'active', '{}'::text[], 's2292', 'COORD-S1 release 241 §5'),
  ('function', 'security.layer4_course_not_international_inbox_decide_v1', 'L4 admit', 'Admission', 'Layer 4 Inbox kind course_not_international: accept or reject, by a person', 'active', '{}'::text[], 's2292', 'COORD-S1 release 241 §5')
on conflict do nothing;

-- read-back
do $rb$
begin
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'not_international_statements') then raise exception 's2292 read-back: the reader rule key'; end if;
  if not exists (select 1 from pipeline.layer4_inbox_kind_hooks where kind = 'course_not_international' and enabled) then raise exception 's2292 read-back: the Inbox kind'; end if;
  if (security.layer4_course_not_international_inbox_counts_v1()->>'n')::int <> 0 then raise exception 's2292 read-back: an item is open'; end if;
  if exists (select 1 from pipeline.reader_rules where rule_key = 'not_international_statements') then raise exception 's2292 read-back: the key is set'; end if;
end $rb$;
