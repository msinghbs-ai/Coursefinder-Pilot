-- CF-247 s2264 Untether-Cutover step 3, reading family term_date_join (COORD-S1 releases 320 section 3, 430 section 3 and 433; author lane S1-Build-3; S1-Build
-- numbers, merges and deploys). It goes after s2197 (Untether-Cutover), whose pointer and route it uses. Generic engine: no country, university,
-- address, course code, word, amount or date is written here.
--   Today's reading of a course section's term dates is a database function. SQL cannot call the reader container and wait, so (release 320 section 3)
--   the container's signed answers are stored once, and the database reading takes one when the pointer says core:
--   (1) pipeline.untether_op_answers: one row per operation, text read, thing asked (the registration digest), rule set and reader build, holding the
--       container's signed answer. Shared by every reading family whose old reader is a database function. Written only through
--       public.svc_untether_op_answer_store_v1, which takes only a complete answer of the confirmed intended build with nothing unbacked; the caller
--       (ondemand-reader-callback, action ops_read) has verified the gateway's signature first. A stored answer is never changed.
--   (2) security.untether_op_answer_v1: the stored answer when security.untether_read_route_v1 says core for exactly those values, else nothing.
--   (3) security.course_section_term_proof_v1 (its one caller, security.d74_deadline_central_proofs_v1, is not touched): takes that answer in its own
--       shape, one to one from the answer's spans. With no core pointer, or any value changed, today's reading runs as before, line for line.
--       It reads two tables now, so it is stable, no longer immutable (no index or generated column uses it).
--   (4) security.untether_term_date_join_requests_v1, public.svc_untether_op_requests_v1: what the container is asked, built as the caller builds it.
--   (5) security.untether_op_compare_v1: each stored answer against today's reading, and the pointers a switch manifest may name: only cases that read
--       rows and are equal (release 321 section 2), each with the state it expects. It writes nothing.
--   This migration switches nothing: the pointer table is empty for this operation, so every reading stays on today's reader. The switch is
--   security.untether_cutover_switch_v1, run by S1-Build on S1-Acceptance's PASS; security.untether_cutover_rollback_v1 is the way back.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting or schedule. No temporary objects.
-- Replaces: security.course_section_term_proof_v1 (route in front of the same reading)
-- Retires: nothing (today's reading stays as the old route)
-- Guards: tests/uat/cf-247-s2264-untether-step3-term-date-join-contract.spec.mjs; rolled-back database test supabase/tests/s2264_untether_step3_term_date_join.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.untether_read_route_v1(text,text,text,text,text,text,text)') is null or to_regclass('pipeline.untether_read_pointers') is null then
    raise exception 's2264 pre-flight: the read pointer of s2197 is not in place'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.course_section_term_proof_v1(text,jsonb,text,text[],date)'::regprocedure) is distinct from 'b128272c7108e23deb77e4fd9e733989' then
    raise exception 's2264 pre-flight: security.course_section_term_proof_v1 is not the live definition this change replaces'; end if;
end $pre$;

create table if not exists pipeline.untether_op_answers (
  operation        text not null,
  copy_digest      text not null check (copy_digest ~ '^[0-9a-f]{64}$'),
  registration     text not null check (registration ~ '^[0-9a-f]{64}$'),
  rule_set_version text not null check (rule_set_version ~ '^[0-9a-f]{64}$'),
  reader_build     text not null check (btrim(reader_build) <> ''),
  evidence_id      uuid not null references pipeline.evidence_artifacts(id),
  answer           jsonb not null check (jsonb_typeof(answer) = 'object'),
  recorded_by      text not null default '',
  recorded_at      timestamptz not null default now(),
  primary key (operation, copy_digest, registration, rule_set_version, reader_build)
);
comment on table pipeline.untether_op_answers is 'CF-247 s2264 Untether-Cutover step 3 (COORD-S1 release 320 section 3): the reader container''s signed answers for reading families whose old reader is a database function. One row per operation, SHA-256 of the text read, digest of what was asked, digest of the rule set and reader build. Written once, only by public.svc_untether_op_answer_store_v1; read only through security.untether_op_answer_v1 when the read pointer says core.';
create index if not exists untether_op_answers_evidence_idx on pipeline.untether_op_answers (evidence_id);
alter table pipeline.untether_op_answers enable row level security;
revoke all on table pipeline.untether_op_answers from public, anon, authenticated;

create or replace function security.untether_op_answer_v1(p_operation text, p_ref jsonb)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the stored answer for exactly these values on the confirmed intended build, and only where the read pointer says core for them
  select a.answer
    from (select security.reader_build_intended_v1() ->> 'build' build) b
    join pipeline.untether_op_answers a on a.operation = p_operation and a.copy_digest = p_ref ->> 'copy' and a.registration = p_ref ->> 'registration'
     and a.rule_set_version = p_ref ->> 'rules' and a.reader_build = b.build
   where security.untether_read_route_v1(p_operation, p_ref ->> 'kind', p_ref ->> 'key', p_ref ->> 'copy', p_ref ->> 'registration', p_ref ->> 'rules', b.build) = 'core'
$function$;
comment on function security.untether_op_answer_v1(text, jsonb) is 'CF-247 s2264: the container''s stored signed answer of one read operation, returned only when the read pointer says core for the same text, question, rule set and the confirmed reader build; otherwise null, and the caller uses today''s reading.';

create or replace function security.untether_term_date_join_ref_v1(p_text text, p_layout jsonb, p_code text, p_terms text[], p_start date)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the text, what was asked (course code, terms, start) and the layout with its date formats
  select jsonb_build_object('kind', 'course_section_term', 'key', q.reg, 'registration', q.reg, 'copy', encode(sha256(convert_to(p_text, 'UTF8')), 'hex'),
                            'rules', encode(sha256(convert_to(p_layout::text, 'UTF8')), 'hex'))
    from (select encode(sha256(convert_to(jsonb_build_object('code', p_code, 'terms', to_jsonb(p_terms), 'start', p_start)::text, 'UTF8')), 'hex') reg) q
   where p_text is not null and p_layout is not null
$function$;
comment on function security.untether_term_date_join_ref_v1(text, jsonb, text, text[], date) is 'CF-247 s2264: the pointer subject and the digests one term_date_join reading is proved on.';

create or replace function security.untether_term_date_join_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer in the shape of security.course_section_term_proof_v1, one to one from its own spans; an answer with a span missing gives null (today's reading)
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then jsonb_build_object('hold', p_answer #> '{result,hold}')
    else (select case when s.section is null or r.n = 0 or r.n <> r.spans then null
                      else jsonb_build_object('hold', null, 'proof', jsonb_build_object('section', s.section, 'code', p_answer #> '{result,code}', 'rows', r.rows)) end
            from (select max(x ->> 'text') section from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = 'section') s
            cross join (select count(*) n, count(sp.x) spans,
                               jsonb_agg(jsonb_build_object('term', w.v -> 'term', 'line', (sp.x ->> 'row')::int + 1, 'quote', sp.x -> 'text')
                                         || case when w.v -> 'month_only' = 'true'::jsonb then jsonb_build_object('month_only', true) else '{}'::jsonb end order by w.o) rows
                          from jsonb_array_elements(p_answer #> '{result,rows}') with ordinality w(v, o)
                          left join lateral (select x from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = w.v ->> 'span' limit 1) sp on true) r) end
$function$;
comment on function security.untether_term_date_join_shape_v1(jsonb) is 'CF-247 s2264: a term_date_join answer in the shape of security.course_section_term_proof_v1; it parses and fills nothing.';

create or replace function security.untether_term_date_join_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every course section reading the closing-date join would ask for: the newest page text of the course's bound copy, the start's own terms
  -- (aliases and label split as security.d74_deadline_central_proofs_v1 applies them) and the university's layout; today = today's reading of it
  with k as materialized (
    select l.raw, f.fmt, security.reader_layout_v1(l.raw) || jsonb_build_object('date_formats', f.fmt) lay,
           security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb)) ->> 'label_split' split,
           (select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb)
              from jsonb_array_elements_text(case when jsonb_typeof(a.al) = 'array' then a.al else '[]'::jsonb end) x where strpos(x, '=') > 1) alias,
           jsonb_strip_nulls(jsonb_build_object('intakes.course_section_layout', l.raw, 'intakes.date_formats', f.fmt,
             'all.month_names', security.reader_rule_v1(p_provider, 'all', 'month_names', null), 'all.month_abbreviations', security.reader_rule_v1(p_provider, 'all', 'month_abbreviations', null),
             'all.day_ordinal_suffixes', security.reader_rule_v1(p_provider, 'all', 'day_ordinal_suffixes', null))) keys
      from (select security.reader_rule_v1(p_provider, 'intakes', 'course_section_layout', '[]'::jsonb) raw) l
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) fmt) f
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) al) a
     where security.reader_layout_v1(l.raw) <> '{}'::jsonb and jsonb_typeof(f.fmt) = 'array'),
  pages as materialized (
    select g.course_id, g.evidence_id, t.printed from k join catalogue.courses c on c.provider_id = p_provider and c.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
      join pipeline.evidence_artifacts e on e.id = g.evidence_id
      cross join lateral (select r.output ->> 'text' printed from pipeline.reader_job_results r
                           where r.evidence_id = e.id and r.evidence_sha256 = e.content_hash and r.route = 'page_text_v1' and r.status = 'ok'
                             and nullif(r.output ->> 'text', '') is not null order by r.recorded_at desc limit 1) t),
  q as (select pg.evidence_id, i.id iid, pg.printed, k.keys, k.lay, c.course_code, i.start_date,
               array(select coalesce(k.alias ->> btrim(x), btrim(x))
                       from unnest(case when coalesce(k.split, '') = '' then array[i.intake_label] else string_to_array(i.intake_label, k.split) end) x) terms
          from pages pg cross join k join catalogue.courses c on c.id = pg.course_id
          join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null and coalesce(btrim(c.course_code), '') <> '')
  select q.evidence_id, q.iid, q.printed, q.keys, jsonb_build_object('offering', q.iid, 'code', q.course_code, 'terms', to_jsonb(q.terms), 'start', q.start_date),
         security.untether_term_date_join_ref_v1(q.printed, q.lay, q.course_code, q.terms, q.start_date),
         security.course_section_term_proof_v1(q.printed, q.lay, q.course_code, q.terms, q.start_date)
    from q
$function$;
comment on function security.untether_term_date_join_requests_v1(uuid) is 'CF-247 s2264: every term_date_join reading of one university as the closing-date join asks for it, with today''s reading of the same text. Reads only.';

create or replace function public.svc_untether_op_requests_v1(p_operation text, p_provider uuid, p_limit integer)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_rows jsonb; v_left bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if v_build is null then return jsonb_build_object('held', 'NO_CONFIRMED_READER_BUILD'); end if;
  if p_operation is distinct from 'term_date_join' then raise exception 'INVALID_INPUT: no request builder for this operation' using errcode = '22023'; end if;
  with due as materialized (
    select r.evidence_id, r.printed, r.keys, r.input, r.ref from security.untether_term_date_join_requests_v1(p_provider) r
     where not exists (select 1 from pipeline.untether_op_answers a where a.operation = p_operation and a.copy_digest = r.ref ->> 'copy'
                         and a.registration = r.ref ->> 'registration' and a.rule_set_version = r.ref ->> 'rules' and a.reader_build = v_build)),
  one as (select distinct on (d.ref ->> 'copy', d.ref ->> 'registration', d.ref ->> 'rules') d.* from due d order by d.ref ->> 'copy', d.ref ->> 'registration', d.ref ->> 'rules', d.input ->> 'offering')
  select (select count(*) from one), coalesce(jsonb_agg(jsonb_build_object('evidence_id', z.evidence_id, 'text', z.printed, 'field', 'intakes', 'op_version', 1, 'keys', z.keys,
                                                                           'input', z.input, 'ref', z.ref)), '[]'::jsonb)
    into v_left, v_rows from (select * from one order by ref ->> 'copy', ref ->> 'registration' limit greatest(1, least(coalesce(p_limit, 1), 100))) z;  -- fixed: one call's ceiling
  return jsonb_build_object('operation', p_operation, 'build', v_build, 'due', v_left, 'requests', v_rows);
end $function$;
comment on function public.svc_untether_op_requests_v1(text, uuid, integer) is 'CF-247 s2264: the readings of one operation and university that have no stored answer on the confirmed reader build yet, for ondemand-reader-callback (action ops_read). Service role only; writes nothing.';

create or replace function public.svc_untether_op_answer_store_v1(p_operation text, p_evidence uuid, p_ref jsonb, p_answer jsonb, p_by text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_operation is distinct from 'term_date_join' then raise exception 'INVALID_INPUT: this operation has no stored answers' using errcode = '22023'; end if;
  if v_build is null or p_answer ->> 'build' is distinct from v_build then return jsonb_build_object('stored', false, 'reason', 'BUILD_NOT_CONFIRMED'); end if;
  if p_answer ->> 'op' is distinct from p_operation or p_answer -> 'ok' is distinct from 'true'::jsonb then return jsonb_build_object('stored', false, 'reason', 'NOT_AN_ANSWER'); end if;
  if coalesce(p_answer ->> 'signature', '') !~ '^[0-9a-f]{64}$' then return jsonb_build_object('stored', false, 'reason', 'UNSIGNED'); end if;
  if p_answer -> 'unbacked_values' is distinct from '[]'::jsonb then return jsonb_build_object('stored', false, 'reason', 'UNBACKED_VALUE'); end if;
  if p_answer ->> 'evidence_sha256' is distinct from p_ref ->> 'copy' or p_answer #>> '{request,evidence_id}' is distinct from p_evidence::text then
    return jsonb_build_object('stored', false, 'reason', 'ANOTHER_COPY'); end if;
  if security.untether_term_date_join_shape_v1(p_answer) is null then return jsonb_build_object('stored', false, 'reason', 'SPAN_MISSING'); end if;
  insert into pipeline.untether_op_answers (operation, copy_digest, registration, rule_set_version, reader_build, evidence_id, answer, recorded_by)
  values (p_operation, p_ref ->> 'copy', p_ref ->> 'registration', p_ref ->> 'rules', v_build, p_evidence, p_answer, left(coalesce(p_by, ''), 120))
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return jsonb_build_object('stored', v_n = 1, 'reason', case when v_n = 0 then 'ALREADY_STORED' end);
end $function$;
comment on function public.svc_untether_op_answer_store_v1(text, uuid, jsonb, jsonb, text) is 'CF-247 s2264: stores one verified answer of the confirmed reader build, once; refuses by name an answer that is unsigned, of another build or copy, refused, or holds an unbacked value. Service role only.';

create or replace function security.untether_op_compare_v1(p_operation text, p_provider uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_out jsonb;
begin
  if p_operation is distinct from 'term_date_join' then raise exception 'INVALID_INPUT: no comparison for this operation' using errcode = '22023'; end if;
  with c as materialized (
    select r.evidence_id, r.input, r.ref, r.today, a.recorded_at, security.untether_term_date_join_shape_v1(a.answer) core
      from security.untether_term_date_join_requests_v1(p_provider) r
      left join pipeline.untether_op_answers a on a.operation = p_operation and a.copy_digest = r.ref ->> 'copy' and a.registration = r.ref ->> 'registration'
       and a.rule_set_version = r.ref ->> 'rules' and a.reader_build = v_build),
  sw as (select distinct on (c.ref ->> 'key') c.* from c
          where c.core is not null and c.core = c.today and jsonb_typeof(c.core -> 'proof') = 'object'  -- release 321 section 2: read rows and equal; a hold stays on today's reader
            and not exists (select 1 from c o where o.ref ->> 'key' = c.ref ->> 'key' and o.ref ->> 'copy' <> c.ref ->> 'copy')
          order by c.ref ->> 'key')
  select jsonb_build_object('operation', p_operation, 'build', v_build, 'cases', count(*), 'answered', count(c.core), 'equal', count(*) filter (where c.core = c.today),
           'equal_with_rows', count(*) filter (where c.core = c.today and jsonb_typeof(c.core -> 'proof') = 'object'),
           'differs', coalesce(jsonb_agg(jsonb_build_object('evidence_id', c.evidence_id, 'input', c.input, 'today', c.today, 'core', c.core)) filter (where c.core is not null and c.core <> c.today), '[]'::jsonb),
           'pointers', (select coalesce(jsonb_agg(jsonb_build_object('operation', p_operation, 'subject_kind', sw.ref ->> 'kind', 'subject_key', sw.ref ->> 'key', 'route', 'core',
                                 'copy_digest', sw.ref ->> 'copy', 'registration', sw.ref ->> 'registration', 'rule_set_version', sw.ref ->> 'rules', 'reader_build', v_build,
                                 'proof', jsonb_build_object('evidence_id', sw.evidence_id, 'answer_recorded_at', sw.recorded_at),
                                 'expect', (select jsonb_build_object('route', p.route, 'copy_digest', p.copy_digest, 'registration', p.registration, 'rule_set_version', p.rule_set_version, 'reader_build', p.reader_build)
                                              from pipeline.untether_read_pointers p where p.operation = p_operation and p.subject_kind = sw.ref ->> 'kind' and p.subject_key = sw.ref ->> 'key'))
                               order by sw.ref ->> 'key'), '[]'::jsonb) from sw))
    into v_out from c;
  return v_out;
end $function$;
comment on function security.untether_op_compare_v1(text, uuid) is 'CF-247 s2264: each stored answer of one operation and university against today''s reading of the same text, every difference listed, and the pointers a cutover manifest may name (equal readings that read rows). Taken before a switch: after one, today''s reading of a switched case is the core answer. Writes nothing.';

CREATE OR REPLACE FUNCTION security.course_section_term_proof_v1(p_text text, p_layout jsonb, p_code text, p_terms text[], p_start date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
-- CF-247 s2014 (section-proof.mjs, Admin #3556), s2018: row order and dates from configuration (p_layout.row_order, p_layout.date_formats)
declare
  ln text[]; cl text[]; n int; starts int[]; k int; st int; nx int; en int; card text[]; ccl text[]; ids int[]; tabs int[];
  i int; line text; sep text; f text[]; term text; dtxt text; iso date; hits jsonb; proofs jsonb := '[]'::jsonb;
  c_open text; c_close text; c_id text; c_tab text; v_order text := p_layout->>'row_order';
  v_month_only boolean := false;  -- CF-247 s2069
  v_core jsonb;  -- CF-247 s2264
begin
  -- CF-247 s2264 Untether-Cutover step 3: where the pointer for exactly this text, course code, terms, start and layout says core (proved on the
  -- confirmed reader build), the reader container's signed answer is the reading, in this function's own shape. In every other case, and with no
  -- core pointer at all, today's reading below is the route, unchanged
  if exists (select from pipeline.untether_read_pointers p where p.operation = 'term_date_join' and p.route = 'core') then
    v_core := security.untether_term_date_join_shape_v1(security.untether_op_answer_v1('term_date_join',
                security.untether_term_date_join_ref_v1(p_text, p_layout, p_code, p_terms, p_start)));
    if v_core is not null then return v_core; end if;
  end if;
  if p_text is null or p_layout is null or coalesce(btrim(p_code), '') = '' or p_start is null or coalesce(cardinality(p_terms), 0) = 0
     or v_order is null or v_order not in ('term_date', 'date_term') or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then
    return jsonb_build_object('hold', 'invalid_scope'); end if;
  if exists (select from unnest(p_terms) t where not ((p_layout->'terms') ? t) or coalesce(p_layout->'nonTarget', '[]'::jsonb) ? t)
     or (select count(distinct t) from unnest(p_terms) t) <> cardinality(p_terms) then
    return jsonb_build_object('hold', 'invalid_scope'); end if;
  c_open := lower(regexp_replace(btrim(p_layout->>'open'), '\s+', ' ', 'g'));
  c_close := lower(regexp_replace(btrim(p_layout->>'close'), '\s+', ' ', 'g'));
  c_id := lower(regexp_replace(btrim(p_layout->>'identity'), '\s+', ' ', 'g'));
  c_tab := lower(regexp_replace(btrim(p_layout->>'table'), '\s+', ' ', 'g'));
  if coalesce(c_open, '') = '' or coalesce(c_close, '') = '' or coalesce(c_id, '') = '' or coalesce(c_tab, '') = '' then return jsonb_build_object('hold', 'invalid_scope'); end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  cl := array(select lower(regexp_replace(x, '\s+', ' ', 'g')) from unnest(ln) x);
  n := cardinality(ln);
  starts := array(select i2 from generate_subscripts(cl, 1) i2 where left(cl[i2], length(c_open)) = c_open order by i2);
  if coalesce(cardinality(starts), 0) = 0 then return jsonb_build_object('hold', 'no_section'); end if;
  for k in 1 .. cardinality(starts) loop
    st := starts[k]; nx := coalesce(starts[k + 1], n + 1);
    select min(i2) into en from generate_subscripts(cl, 1) i2 where i2 > st and i2 < nx and left(cl[i2], length(c_close)) = c_close;
    if en is null then
      if k > 1 and not exists (select from generate_subscripts(cl, 1) i2 where i2 > st and (left(cl[i2], length(c_id)) = c_id or left(cl[i2], length(c_tab)) = c_tab)) then
        continue; end if;
      return jsonb_build_object('hold', 'missing_boundary');
    end if;
    card := ln[st:en - 1]; ccl := cl[st:en - 1];
    if exists (select from unnest(ccl) l, jsonb_array_elements_text(coalesce(p_layout->'deny', '[]'::jsonb)) d
               where position(lower(regexp_replace(btrim(d), '\s+', ' ', 'g')) in l) > 0) then return jsonb_build_object('hold', 'contradiction'); end if;
    ids := array(select i2 from generate_subscripts(ccl, 1) i2 where ccl[i2] = c_id);
    tabs := array(select i2 from generate_subscripts(ccl, 1) i2 where left(ccl[i2], length(c_tab)) = c_tab);
    if cardinality(ids) <> 1 or cardinality(tabs) <> 1 or card[ids[1] + 1] is distinct from p_code or tabs[1] >= ids[1] then
      return jsonb_build_object('hold', 'identity_or_table'); end if;
    hits := '{}'::jsonb;
    for i in tabs[1] + 1 .. ids[1] - 1 loop
      line := card[i];
      exit when exists (select from jsonb_array_elements_text(coalesce(p_layout->'stop', '[]'::jsonb)) s where lower(regexp_replace(btrim(s), '\s+', ' ', 'g')) = ccl[i]);
      continue when line = '';
      sep := null;
      select s into sep from jsonb_array_elements_text(coalesce(p_layout->'separators', '[]'::jsonb)) s where position(s in line) > 0 limit 1;
      if sep is null then return jsonb_build_object('hold', 'unknown_row'); end if;
      f := array(select btrim(x) from unnest(string_to_array(line, sep)) x);
      if cardinality(f) <> 2 then return jsonb_build_object('hold', 'unknown_row'); end if;
      term := case v_order when 'term_date' then f[1] else f[2] end;
      dtxt := case v_order when 'term_date' then f[2] else f[1] end;
      if not ((p_layout->'terms') ? term) then return jsonb_build_object('hold', 'unknown_row'); end if;
      continue when not (term = any (p_terms));
      iso := security.config_date_v1(dtxt, p_layout->'date_formats');
      v_month_only := false;
      -- CF-247 s2069 Engine-CentralTermMonthOnlyProof: a term and month only, when the layout configures month_formats (to_char month patterns)
      if iso is null and jsonb_typeof(p_layout->'month_formats') = 'array' then
        if exists (select from jsonb_array_elements_text(p_layout->'month_formats') mf where mf !~ '^(FM)?(Month|MONTH|month|Mon|MON|mon)$') then
          return jsonb_build_object('hold', 'invalid_scope'); end if;
        if exists (select from jsonb_array_elements_text(p_layout->'month_formats') mf where lower(btrim(dtxt)) = lower(btrim(to_char(p_start, mf)))) then
          iso := p_start; v_month_only := true;
        elsif exists (select from jsonb_array_elements_text(p_layout->'month_formats') mf, generate_series(1, 12) mo  -- fixed: the months of a year
                       where lower(btrim(dtxt)) = lower(btrim(to_char(make_date(2000, mo, 1), mf)))) then
          return jsonb_build_object('hold', 'different_start');
        end if;
      end if;
      if iso is null then return jsonb_build_object('hold', 'unproved_date'); end if;
      if iso <> p_start then return jsonb_build_object('hold', 'different_start'); end if;
      if not hits ? term then hits := hits || jsonb_build_object(term, jsonb_build_object('term', term, 'line', st + i - 1, 'quote', line)
                                                     || case when v_month_only then jsonb_build_object('month_only', true) else '{}'::jsonb end); end if;  -- CF-247 s2069
    end loop;
    if (select count(*) from jsonb_object_keys(hits)) <> cardinality(p_terms) then return jsonb_build_object('hold', 'missing_term'); end if;
    proofs := proofs || jsonb_build_array(jsonb_build_object('section', ln[st], 'code', p_code,
      'rows', (select jsonb_agg(v order by (v->>'line')::int) from jsonb_each(hits) x(k2, v))));
  end loop;
  if jsonb_array_length(proofs) = 1 then return jsonb_build_object('hold', null, 'proof', proofs->0); end if;
  return jsonb_build_object('hold', 'ambiguous_section');
end $function$
;

revoke all on function security.untether_op_answer_v1(text, jsonb), security.untether_term_date_join_ref_v1(text, jsonb, text, text[], date), security.untether_term_date_join_shape_v1(jsonb),
  security.untether_term_date_join_requests_v1(uuid), security.untether_op_compare_v1(text, uuid) from public, anon, authenticated;
revoke all on function public.svc_untether_op_requests_v1(text, uuid, integer), public.svc_untether_op_answer_store_v1(text, uuid, jsonb, jsonb, text) from public, anon, authenticated;
grant execute on function public.svc_untether_op_requests_v1(text, uuid, integer), public.svc_untether_op_answer_store_v1(text, uuid, jsonb, jsonb, text) to service_role;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_section_term_proof_v1(text,jsonb,text,text[],date)'::regprocedure) is distinct from '201bbe06473d47f7d9210d79de754ea9' then
    raise exception 's2264 read-back: security.course_section_term_proof_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.untether_read_pointers p where p.operation = 'term_date_join') then
    raise exception 's2264 read-back: a pointer for this operation exists before its switch'; end if;
end $post$;
