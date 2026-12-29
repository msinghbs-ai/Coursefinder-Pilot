-- CF-247 reader_build_20261230: 13 approved parts in one file, in order, each byte for byte as reviewed (copies in tests/fixtures/migration-parts/reader_build_20261230).
-- Replaces: what each part names below.
-- Retires: what each part names below.

-- part: 20261217230601_cf247_s2264_untether_step3_term_date_join.sql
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

-- part: 20261217230602_cf247_s2267_untether_step3_term_row_deadline.sql
-- CF-247 s2267 Untether-Cutover step 3, reading family term_row_deadline (COORD-S1 releases 320 section 3, 430 section 3 and 433; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). It goes after s2264, whose store of signed answers it uses. Generic engine: no country, university, address,
-- course code, word, amount or date is written here.
--   Today a course page's term rows are read by two database functions, security.term_rows_read_v1 (once per page) and security.term_rows_select_v1
--   (once per start), called together by security.d74_deadline_term_row_proofs_v1. The container's operation answers both steps at once, so the route
--   stands in that caller, at the one place where the two results meet:
--   (1) security.d74_deadline_term_row_proofs_v1: takes the stored signed answer where the pointer says core for exactly this text, terms, year, start
--       and layout; in every other case today's two functions run as before. Every check after the reading (hash, view, binding, date order, lock,
--       authorised scope) is unchanged and judges both routes alike.
--   (2) security.untether_term_row_deadline_ref_v1, _shape_v1, _requests_v1: what one reading is proved on, the answer in today's shape one to one from
--       its spans, and every reading of a university as the caller asks for it. The pointer key holds the text's digest too, because many pages ask for
--       the same terms, year and start.
--   (3) The four functions of s2264 that named one operation now ask three small lists by operation (security.untether_op_cases_v1, _shape_v1,
--       _reads_rows_v1, with untether_op_version_v1), so the next family adds its own three functions and one line in each list.
--   This migration switches nothing: the pointer table is empty for this operation. The switch is security.untether_cutover_switch_v1, run by S1-Build on
--   S1-Acceptance's PASS; security.untether_cutover_rollback_v1 is the way back.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting or schedule. No temporary objects.
-- Replaces: security.d74_deadline_term_row_proofs_v1 (route in front of the same reading); public.svc_untether_op_requests_v1, public.svc_untether_op_answer_store_v1, security.untether_op_compare_v1 (by operation)
-- Retires: nothing (today's reading stays as the old route)
-- Guards: tests/uat/cf-247-s2267-untether-step3-term-row-deadline-contract.spec.mjs; rolled-back database test supabase/tests/s2267_untether_step3_term_row_deadline.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare v_f text; v_md5 text;
begin
  if to_regclass('pipeline.untether_op_answers') is null or to_regprocedure('security.untether_op_answer_v1(text,jsonb)') is null then
    raise exception 's2267 pre-flight: the store of signed answers of s2264 is not in place'; end if;
  for v_f, v_md5 in select * from (values
    ('security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)', '59219b9c541bb22ee84e6d5d3bcfa751'),
    ('public.svc_untether_op_requests_v1(text,uuid,integer)', 'c7121449d77e08b91a854aa8a31a012d'),
    ('public.svc_untether_op_answer_store_v1(text,uuid,jsonb,jsonb,text)', 'fe67ca64f16b6755c51ee8b1750b2ddc'),
    ('security.untether_op_compare_v1(text,uuid)', '7f499c424c2da224a5d85a76f2589386')) x(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = v_f::regprocedure) is distinct from v_md5 then
      raise exception 's2267 pre-flight: % is not the definition this change replaces', v_f; end if;
  end loop;
end $pre$;

create or replace function security.untether_term_row_deadline_ref_v1(p_text text, p_layout jsonb, p_terms text[], p_year integer, p_start date)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the text, what was asked (terms, intake year, start) and the layout with its date formats
  select jsonb_build_object('kind', 'course_page_term_row', 'key', encode(sha256(convert_to(q.copy || ':' || q.reg, 'UTF8')), 'hex'), 'registration', q.reg, 'copy', q.copy,
                            'rules', encode(sha256(convert_to(p_layout::text, 'UTF8')), 'hex'))
    from (select encode(sha256(convert_to(p_text, 'UTF8')), 'hex') copy,
                 encode(sha256(convert_to(jsonb_build_object('terms', to_jsonb(p_terms), 'year', p_year, 'start', p_start)::text, 'UTF8')), 'hex') reg) q
   where p_text is not null and p_layout is not null
$function$;
comment on function security.untether_term_row_deadline_ref_v1(text, jsonb, text[], integer, date) is 'CF-247 s2267: the pointer subject and the digests one term_row_deadline reading is proved on.';

create or replace function security.untether_term_row_deadline_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer in the shape of security.term_rows_select_v1, one to one from its own spans; an answer with a span missing gives null (today's reading)
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then
      jsonb_build_object('hold', p_answer #> '{result,hold}') || case when p_answer -> 'result' ? 'quote' then jsonb_build_object('quote', p_answer #> '{result,quote}') else '{}'::jsonb end
    else (select case when r.n = 0 or r.n <> r.spans or p_answer #>> '{result,deadline}' is null then null
                      else jsonb_build_object('hold', null, 'deadline', p_answer #> '{result,deadline}', 'start_source', p_answer #> '{result,start_source}', 'rows', r.rows) end
            from (select count(*) n, count(sp.x) spans,
                         jsonb_agg((w.v - 'span') || jsonb_build_object('line', (sp.x ->> 'row')::int + 1, 'quote', regexp_replace(sp.x ->> 'text', '\s+', ' ', 'g')) order by w.o) rows
                    from jsonb_array_elements(p_answer #> '{result,rows}') with ordinality w(v, o)
                    left join lateral (select x from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = w.v ->> 'span' limit 1) sp on true) r) end
$function$;
comment on function security.untether_term_row_deadline_shape_v1(jsonb) is 'CF-247 s2267: a term_row_deadline answer in the shape of security.term_rows_select_v1; it parses and fills nothing.';

create or replace function security.untether_term_row_deadline_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every term row reading security.d74_deadline_term_row_proofs_v1 would ask for: the newest page text of the course's bound copy, the start's own terms
  -- (aliases and label split as that function applies them; a term the layout does not name is not asked) and the university's layout; today = today's
  -- reading of it, always by today's two functions
  with k as materialized (
    select f.fmt, security.term_row_layout_v1(l.raw) || jsonb_build_object('date_formats', f.fmt, 'source', l.raw) lay,
           (select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb)
              from jsonb_array_elements_text(case when jsonb_typeof(a.al) = 'array' then a.al else '[]'::jsonb end) x where strpos(x, '=') > 1) alias,
           jsonb_strip_nulls(jsonb_build_object('intakes.term_row_layout', l.raw, 'intakes.date_formats', f.fmt,
             'all.month_names', security.reader_rule_v1(p_provider, 'all', 'month_names', null), 'all.month_abbreviations', security.reader_rule_v1(p_provider, 'all', 'month_abbreviations', null),
             'all.day_ordinal_suffixes', security.reader_rule_v1(p_provider, 'all', 'day_ordinal_suffixes', null))) keys
      from (select security.reader_rule_v1(p_provider, 'intakes', 'term_row_layout', '[]'::jsonb) raw) l
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) fmt) f
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) al) a
     where security.term_row_layout_v1(l.raw) <> '{}'::jsonb and jsonb_typeof(f.fmt) = 'array'
       -- one route per university and field: the central join is the route where it is configured
       and security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb)) = '{}'::jsonb),
  pages as materialized (
    select g.course_id, g.evidence_id, t.printed from k join catalogue.courses c on c.provider_id = p_provider and c.lifecycle_status = 'active'
      join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
      join pipeline.evidence_artifacts e on e.id = g.evidence_id
      cross join lateral (select r.output ->> 'text' printed from pipeline.reader_job_results r
                           where r.evidence_id = e.id and r.evidence_sha256 = e.content_hash and r.route = 'page_text_v1' and r.status = 'ok'
                             and nullif(r.output ->> 'text', '') is not null order by r.recorded_at desc limit 1) t),
  q as materialized (
    select pg.evidence_id, i.id iid, i.intake_year, i.start_date, pg.printed, k.keys, k.lay,
               array(select coalesce(k.alias ->> btrim(x), btrim(x))
                       from unnest(case when coalesce(k.lay ->> 'label_split', '') = '' then array[i.intake_label] else string_to_array(i.intake_label, k.lay ->> 'label_split') end) x) terms
          from pages pg cross join k
          join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null and i.intake_year is not null),
  rd as materialized (select o.evidence_id, o.intake_year, security.term_rows_read_v1(o.printed, o.lay, o.intake_year) r  -- each page is read once per year
                        from (select distinct on (q.evidence_id, q.intake_year) q.* from q order by q.evidence_id, q.intake_year) o)
  select q.evidence_id, q.iid, q.printed, q.keys, jsonb_build_object('offering', q.iid, 'terms', to_jsonb(q.terms), 'year', q.intake_year, 'start', q.start_date),
         security.untether_term_row_deadline_ref_v1(q.printed, q.lay, q.terms, q.intake_year, q.start_date),
         security.term_rows_select_v1(rd.r, q.lay, q.terms, q.start_date)
    from q join rd on rd.evidence_id = q.evidence_id and rd.intake_year = q.intake_year
   where not exists (select from unnest(q.terms) pt where not ((q.lay -> 'terms') ? pt) or coalesce(q.lay -> 'nonTarget', '[]'::jsonb) ? pt)
$function$;
comment on function security.untether_term_row_deadline_requests_v1(uuid) is 'CF-247 s2267: every term_row_deadline reading of one university as the closing-date proof asks for it, with today''s reading of the same text. Reads only.';

create or replace function security.untether_op_version_v1(p_operation text)
returns integer language sql immutable set search_path to ''
as $function$
  -- the reading operations whose old reader is a database function and whose signed answers are stored, with the version asked for; null for any other
  select case p_operation when 'term_date_join' then 1 when 'term_row_deadline' then 1 end
$function$;
comment on function security.untether_op_version_v1(text) is 'CF-247 s2267: the operation version asked for, for each operation with stored answers; null when an operation has none.';

create or replace function security.untether_op_cases_v1(p_operation text, p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language plpgsql stable security definer set search_path to ''
as $function$
begin
  case p_operation
    when 'term_date_join' then return query select * from security.untether_term_date_join_requests_v1(p_provider);
    when 'term_row_deadline' then return query select * from security.untether_term_row_deadline_requests_v1(p_provider);
    else raise exception 'INVALID_INPUT: no request builder for this operation' using errcode = '22023';
  end case;
end $function$;
comment on function security.untether_op_cases_v1(text, uuid) is 'CF-247 s2267: every current reading of one operation and university, as its caller asks for it, with today''s reading of the same text. Reads only.';

create or replace function security.untether_op_shape_v1(p_operation text, p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  select case p_operation when 'term_date_join' then security.untether_term_date_join_shape_v1(p_answer)
                          when 'term_row_deadline' then security.untether_term_row_deadline_shape_v1(p_answer) end
$function$;
comment on function security.untether_op_shape_v1(text, jsonb) is 'CF-247 s2267: an operation''s answer in the shape its caller already reads.';

create or replace function security.untether_op_reads_rows_v1(p_operation text, p_reading jsonb)
returns boolean language sql immutable set search_path to ''
as $function$
  -- release 321 section 2: only a reading that read its rows may be switched; a hold stays on today's reader
  select coalesce(case p_operation when 'term_date_join' then jsonb_typeof(p_reading -> 'proof') = 'object'
                                   when 'term_row_deadline' then jsonb_typeof(p_reading -> 'hold') = 'null' and jsonb_typeof(p_reading -> 'rows') = 'array' end, false)
$function$;
comment on function security.untether_op_reads_rows_v1(text, jsonb) is 'CF-247 s2267: true when a reading read its rows, false for a hold.';

create or replace function security.untether_op_reading_v1(p_operation text, p_ref jsonb)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  select security.untether_op_shape_v1(p_operation, security.untether_op_answer_v1(p_operation, p_ref))
$function$;
comment on function security.untether_op_reading_v1(text, jsonb) is 'CF-247 s2267: the stored signed answer in its caller''s own shape, only where the read pointer says core for the same values; otherwise null, and the caller uses today''s reading.';

create or replace function public.svc_untether_op_requests_v1(p_operation text, p_provider uuid, p_limit integer)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_rows jsonb; v_left bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if v_build is null then return jsonb_build_object('held', 'NO_CONFIRMED_READER_BUILD'); end if;
  if security.untether_op_version_v1(p_operation) is null then raise exception 'INVALID_INPUT: no request builder for this operation' using errcode = '22023'; end if;
  with due as materialized (
    select r.evidence_id, r.printed, r.keys, r.input, r.ref from security.untether_op_cases_v1(p_operation, p_provider) r
     where not exists (select 1 from pipeline.untether_op_answers a where a.operation = p_operation and a.copy_digest = r.ref ->> 'copy'
                         and a.registration = r.ref ->> 'registration' and a.rule_set_version = r.ref ->> 'rules' and a.reader_build = v_build)),
  one as (select distinct on (d.ref ->> 'copy', d.ref ->> 'registration', d.ref ->> 'rules') d.* from due d order by d.ref ->> 'copy', d.ref ->> 'registration', d.ref ->> 'rules', d.input ->> 'offering')
  select (select count(*) from one), coalesce(jsonb_agg(jsonb_build_object('evidence_id', z.evidence_id, 'text', z.printed, 'field', 'intakes', 'op_version', security.untether_op_version_v1(p_operation), 'keys', z.keys,
                                                                           'input', z.input, 'ref', z.ref)), '[]'::jsonb)
    into v_left, v_rows from (select * from one order by ref ->> 'copy', ref ->> 'registration' limit greatest(1, least(coalesce(p_limit, 1), 100))) z;  -- fixed: one call's ceiling
  return jsonb_build_object('operation', p_operation, 'build', v_build, 'due', v_left, 'requests', v_rows);
end $function$;

create or replace function public.svc_untether_op_answer_store_v1(p_operation text, p_evidence uuid, p_ref jsonb, p_answer jsonb, p_by text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.untether_op_version_v1(p_operation) is null then raise exception 'INVALID_INPUT: this operation has no stored answers' using errcode = '22023'; end if;
  if v_build is null or p_answer ->> 'build' is distinct from v_build then return jsonb_build_object('stored', false, 'reason', 'BUILD_NOT_CONFIRMED'); end if;
  if p_answer ->> 'op' is distinct from p_operation or p_answer -> 'ok' is distinct from 'true'::jsonb then return jsonb_build_object('stored', false, 'reason', 'NOT_AN_ANSWER'); end if;
  if coalesce(p_answer ->> 'signature', '') !~ '^[0-9a-f]{64}$' then return jsonb_build_object('stored', false, 'reason', 'UNSIGNED'); end if;
  if p_answer -> 'unbacked_values' is distinct from '[]'::jsonb then return jsonb_build_object('stored', false, 'reason', 'UNBACKED_VALUE'); end if;
  if p_answer ->> 'evidence_sha256' is distinct from p_ref ->> 'copy' or p_answer #>> '{request,evidence_id}' is distinct from p_evidence::text then
    return jsonb_build_object('stored', false, 'reason', 'ANOTHER_COPY'); end if;
  if security.untether_op_shape_v1(p_operation, p_answer) is null then return jsonb_build_object('stored', false, 'reason', 'SPAN_MISSING'); end if;
  insert into pipeline.untether_op_answers (operation, copy_digest, registration, rule_set_version, reader_build, evidence_id, answer, recorded_by)
  values (p_operation, p_ref ->> 'copy', p_ref ->> 'registration', p_ref ->> 'rules', v_build, p_evidence, p_answer, left(coalesce(p_by, ''), 120))
  on conflict do nothing;
  get diagnostics v_n = row_count;
  return jsonb_build_object('stored', v_n = 1, 'reason', case when v_n = 0 then 'ALREADY_STORED' end);
end $function$;

create or replace function security.untether_op_compare_v1(p_operation text, p_provider uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_out jsonb;
begin
  if security.untether_op_version_v1(p_operation) is null then raise exception 'INVALID_INPUT: no comparison for this operation' using errcode = '22023'; end if;
  with c as materialized (
    select r.evidence_id, r.input, r.ref, r.today, a.recorded_at, security.untether_op_shape_v1(p_operation, a.answer) core
      from security.untether_op_cases_v1(p_operation, p_provider) r
      left join pipeline.untether_op_answers a on a.operation = p_operation and a.copy_digest = r.ref ->> 'copy' and a.registration = r.ref ->> 'registration'
       and a.rule_set_version = r.ref ->> 'rules' and a.reader_build = v_build),
  sw as (select distinct on (c.ref ->> 'key') c.* from c
          where c.core is not null and c.core = c.today and security.untether_op_reads_rows_v1(p_operation, c.core)  -- release 321 section 2: read rows and equal; a hold stays on today's reader
            and not exists (select 1 from c o where o.ref ->> 'key' = c.ref ->> 'key' and o.ref ->> 'copy' <> c.ref ->> 'copy')
          order by c.ref ->> 'key')
  select jsonb_build_object('operation', p_operation, 'build', v_build, 'cases', count(*), 'answered', count(c.core), 'equal', count(*) filter (where c.core = c.today),
           'equal_with_rows', count(*) filter (where c.core = c.today and security.untether_op_reads_rows_v1(p_operation, c.core)),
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

CREATE OR REPLACE FUNCTION security.d74_deadline_term_row_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2023 Engine-ConfiguredTermBinding: interpretation is configuration; only keys in the active authorised scope are verified
declare v_src jsonb := security.reader_rule_v1(p_provider, 'intakes', 'term_row_layout', '[]'::jsonb);
  v_lay jsonb := security.term_row_layout_v1(v_src);
  v_fmt jsonb := security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null);
  v_alias jsonb; v_today date := (now() at time zone 'Australia/Melbourne')::date;
  v_scope uuid[]; v_has_scope boolean; v_scope_tag text;
  v_core boolean := exists (select from pipeline.untether_read_pointers p where p.operation = 'term_row_deadline' and p.route = 'core');  -- CF-247 s2267
begin
  if v_lay = '{}'::jsonb or jsonb_typeof(v_fmt) is distinct from 'array' then return; end if;
  -- the central join (s2014) is the university's configured route when it has one; one route per university and field
  if security.reader_layout_v1(security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb)) <> '{}'::jsonb then return; end if;
  v_lay := v_lay || jsonb_build_object('date_formats', v_fmt, 'source', v_src);
  select coalesce(jsonb_object_agg(btrim(split_part(x, '=', 2)), btrim(split_part(x, '=', 1))), '{}'::jsonb) into v_alias
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null)) = 'array'
                                        then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', null) else '[]'::jsonb end) x
   where strpos(x, '=') > 1;
  select a.keys, ' [scope ' || a.scope_id || ' ' || a.digest || ' ' || a.authority || ']' into v_scope, v_scope_tag from security.d74_authorised_scope_v1(p_provider, 'deadline') a;  -- CF-247 s2024
  v_has_scope := v_scope is not null;
  return query
  with pages as materialized (select p.evidence_id, p.course_id, p.content_hash, p.evidence_sha256, p.bound, p.storage_path, p.source_url, p.printed,
                          security.term_rows_read_v1(p.printed, v_lay, p_year) rd  -- each page is read once
                   from security.d74_course_pages_v1(p_provider, p_job) p where p.course_id is not null),
  r as (select pg.*, i.id iid, i.start_date, i.intake_label,
               array(select coalesce(v_alias->>btrim(x), btrim(x))
                       from unnest(case when coalesce(v_lay->>'label_split', '') = '' then array[i.intake_label]
                                        else string_to_array(i.intake_label, v_lay->>'label_split') end) x) parts
          from pages pg join catalogue.course_intakes i on i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date is not null),
  j as (select r.*,
          case when exists (select from unnest(r.parts) pt where not ((v_lay->'terms') ? pt) or coalesce(v_lay->'nonTarget', '[]'::jsonb) ? pt) then null
               -- CF-247 s2267 Untether-Cutover step 3: where the pointer for exactly this text, terms, year, start and layout says core, the reader
               -- container's signed answer is the reading; in every other case, and with no core pointer at all, today's reading, unchanged
               else coalesce(case when v_core then security.untether_op_reading_v1('term_row_deadline',
                                    security.untether_term_row_deadline_ref_v1(r.printed, v_lay, r.parts, p_year, r.start_date)) end,
                             security.term_rows_select_v1(r.rd, v_lay, r.parts, r.start_date)) end tp,
          (select count(*) from catalogue.course_intakes o where o.course_id = r.course_id and o.status = 'active' and o.intake_year = p_year
                                                             and o.intake_label = r.intake_label and o.start_date is distinct from r.start_date) other_starts
        from r)
  select j.evidence_id, (800000000 + mod(abs(hashtext(j.iid::text))::bigint, 100000000))::bigint, j.course_id, j.iid, (j.tp->>'deadline')::date,
         left(coalesce((select string_agg(x->>'quote', ' | ') from jsonb_array_elements(j.tp->'rows') x), '') || ' [term row ' || coalesce(j.tp->>'start_source', '') || ']' || coalesce(v_scope_tag, ''), 1500),
         j.content_hash,
         case
           when j.storage_path is null or j.content_hash is null or j.evidence_sha256 is distinct from j.content_hash then 'RETAINED_HASH_MISMATCH'
           when security.d74_domestic_course_url_v2(p_provider, j.source_url) then 'DOMESTIC_VIEW_SELECTED'
           when j.bound is distinct from true then coalesce(case when j.course_id is null then security.d74_inactive_course_reason_v1(p_provider, j.evidence_id, null) end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
           when j.tp is null then 'TERM_LABEL_UNSUPPORTED'
           when j.tp->>'hold' is not null then 'TERM_ROW_' || upper(j.tp->>'hold')
           when j.other_starts > 0 then 'TERM_ROW_AMBIGUOUS_OFFERING'
           when (j.tp->>'deadline')::date >= j.start_date then 'DEADLINE_DATE_INVALID'
           when (j.tp->>'deadline')::date < v_today then 'DEADLINE_PAST_DISPLAY_UNVERIFIED'
           when exists (select from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = j.course_id and k.field in ('intakes', 'intake')) then 'MANUAL_LOCK'
           when not v_has_scope then 'AUTHORISED_SCOPE_MISSING'
           when not (j.iid = any (v_scope)) then 'OUT_OF_AUTHORISED_SCOPE'
           else 'ROW_VERIFIED' end
    from j;
end $function$;

revoke all on function security.untether_term_row_deadline_ref_v1(text, jsonb, text[], integer, date), security.untether_term_row_deadline_shape_v1(jsonb),
  security.untether_term_row_deadline_requests_v1(uuid), security.untether_op_version_v1(text), security.untether_op_cases_v1(text, uuid), security.untether_op_shape_v1(text, jsonb),
  security.untether_op_reads_rows_v1(text, jsonb), security.untether_op_reading_v1(text, jsonb) from public, anon, authenticated;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_deadline_term_row_proofs_v1(uuid,uuid,integer)'::regprocedure) is distinct from 'a40f76e33b639b89e71b2380e813a16f' then
    raise exception 's2267 read-back: security.d74_deadline_term_row_proofs_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.untether_read_pointers p where p.operation = 'term_row_deadline') then
    raise exception 's2267 read-back: a pointer for this operation exists before its switch'; end if;
end $post$;

-- part: 20261217230603_cf247_s2268_untether_step3_central_deadline_join.sql
-- CF-247 s2268 Untether-Cutover step 3, reading family central_deadline_join (COORD-S1 releases 320 section 3, 430 section 3 and 436; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). It goes after s2267 (the store and its lists by operation) and after s2265 (the same reading function). Generic
-- engine: no country, university, address, course code, word, amount or date is written here.
--   A university's central key dates page is read by one database function of its text, security.central_term_dates_v1 (both layouts: the labelled block and
--   the relative one). The route stands at its head, so its caller security.d74_deadline_central_proofs_v1, with every check it makes, is not touched:
--   (1) security.central_term_dates_v1: takes the stored signed answer where the pointer says core for exactly this text, year and layout; in every other case
--       today's reading runs as before. It reads two tables now, so it is stable, no longer immutable (no index or generated column uses it).
--   (2) security.untether_central_deadline_join_ref_v1, _shape_v1, _requests_v1: what one reading is proved on, the answer's dated terms, and the reading of
--       the newest stored copy of the university's configured central page for each year its starts have.
--   (3) one line for this operation in each of the four lists of s2267.
--   The join of the dated terms to a course's start stays where it is, in the caller. This migration switches nothing: the pointer table is empty for this
--   operation. The switch is security.untether_cutover_switch_v1, run by S1-Build on S1-Acceptance's PASS, and only for answers of the reader build that
--   carries the operation change of s2265; security.untether_cutover_rollback_v1 is the way back.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting or schedule. No temporary objects.
-- Replaces: security.central_term_dates_v1 (route in front of the same reading); security.untether_op_version_v1, _cases_v1, _shape_v1, _reads_rows_v1 (one line each)
-- Retires: nothing (today's reading stays as the old route)
-- Guards: tests/uat/cf-247-s2268-untether-step3-central-deadline-join-contract.spec.mjs; rolled-back database test supabase/tests/s2268_untether_step3_central_deadline_join.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare v_f text; v_md5 text;
begin
  if to_regprocedure('security.untether_op_reading_v1(text,jsonb)') is null then raise exception 's2268 pre-flight: the reading by operation of s2267 is not in place'; end if;
  for v_f, v_md5 in select * from (values
    ('security.central_term_dates_v1(text,jsonb,integer)', 'b023a93ce0e1abbbbb156ff7ab7d27b8'),
    ('security.untether_op_version_v1(text)', '80941200c17335ca122faeaac0034fa9'),
    ('security.untether_op_cases_v1(text,uuid)', 'f3d36fe8f5cadcb86b7d3a4f8b1a9675'),
    ('security.untether_op_shape_v1(text,jsonb)', 'c17d6336caaf6a7c7ca9ffffcc7b78bf'),
    ('security.untether_op_reads_rows_v1(text,jsonb)', 'd33121aad49fdc1db289559bbd9ac09e')) x(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = v_f::regprocedure) is distinct from v_md5 then
      raise exception 's2268 pre-flight: % is not the definition this change replaces', v_f; end if;
  end loop;
end $pre$;

create or replace function security.untether_central_deadline_join_ref_v1(p_text text, p_layout jsonb, p_year integer)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the central page's text, the intake year asked for and the layout with its date formats
  select jsonb_build_object('kind', 'central_page_year', 'key', encode(sha256(convert_to(q.copy || ':' || q.reg, 'UTF8')), 'hex'), 'registration', q.reg, 'copy', q.copy,
                            'rules', encode(sha256(convert_to(p_layout::text, 'UTF8')), 'hex'))
    from (select encode(sha256(convert_to(p_text, 'UTF8')), 'hex') copy, encode(sha256(convert_to(jsonb_build_object('year', p_year)::text, 'UTF8')), 'hex') reg) q
   where p_text is not null and p_layout is not null and p_year is not null
$function$;
comment on function security.untether_central_deadline_join_ref_v1(text, jsonb, integer) is 'CF-247 s2268: the pointer subject and the digests one central page reading is proved on.';

create or replace function security.untether_central_deadline_join_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the dated terms as security.central_term_dates_v1 returns them, in page order; an answer whose terms do not all point at printed lines gives null
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then jsonb_build_object('hold', p_answer #> '{result,hold}')
    else (select case when count(*) = 0 or bool_or(w.v ->> 'term' is null or w.v ->> 'start_date' is null or w.v ->> 'deadline' is null or w.v ->> 'quote' is null
                              or 3 <> (select count(*) from jsonb_each_text(w.v -> 'spans') e where exists (select 1 from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = e.value))) then null  -- fixed: heading, closing date and start line
                      else jsonb_build_object('hold', null, 'dated', jsonb_agg(w.v - 'spans' order by w.o)) end
            from jsonb_array_elements(p_answer #> '{result,dated}') with ordinality w(v, o)) end
$function$;
comment on function security.untether_central_deadline_join_shape_v1(jsonb) is 'CF-247 s2268: a central_deadline_join answer as the dated terms its caller reads; it parses and fills nothing.';

create or replace function security.untether_central_deadline_join_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- the central page as security.d74_deadline_central_proofs_v1 chooses it (the newest stored own-host copy of a configured address, its own signed text),
  -- once for each intake year of the university's dated starts; today = today's reading of it
  with k as materialized (
    select f.fmt, security.reader_layout_v1(l.raw) || jsonb_build_object('date_formats', f.fmt) lay, pg.pages,
           jsonb_strip_nulls(jsonb_build_object('intakes.central_term_layout', l.raw, 'intakes.date_formats', f.fmt,
             'all.month_names', security.reader_rule_v1(p_provider, 'all', 'month_names', null), 'all.month_abbreviations', security.reader_rule_v1(p_provider, 'all', 'month_abbreviations', null),
             'all.day_ordinal_suffixes', security.reader_rule_v1(p_provider, 'all', 'day_ordinal_suffixes', null))) keys
      from (select security.reader_rule_v1(p_provider, 'intakes', 'central_term_layout', '[]'::jsonb) raw) l
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) fmt) f
      cross join (select security.reader_rule_v1(p_provider, 'intakes', 'central_term_pages', '[]'::jsonb) pages) pg
     where security.reader_layout_v1(l.raw) <> '{}'::jsonb and jsonb_typeof(f.fmt) = 'array' and jsonb_typeof(pg.pages) = 'array'),
  cand as materialized (
    select e.id, e.content_hash, e.source_url, e.captured_at from k join pipeline.evidence_artifacts e on e.entity_id = p_provider and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     where exists (select from jsonb_array_elements_text(k.pages) p where e.source_url ~ p)),
  page as materialized (
    select c.id, t.output ->> 'text' printed from cand c
      join pipeline.reader_job_results t on t.evidence_id = c.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = c.content_hash
     where security.provider_page_host_v1(p_provider, c.source_url) = 'own' and nullif(t.output ->> 'text', '') is not null
     order by c.captured_at desc nulls last, t.recorded_at desc limit 1),
  y as (select distinct i.intake_year yr from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id
         where c.provider_id = p_provider and c.lifecycle_status = 'active' and i.status = 'active' and i.start_date is not null and i.intake_year is not null)
  select page.id, null::uuid, page.printed, k.keys, jsonb_build_object('year', y.yr), security.untether_central_deadline_join_ref_v1(page.printed, k.lay, y.yr),
         (select case when count(*) = 0 then jsonb_build_object('hold', 'no_dated_terms') else jsonb_build_object('hold', null, 'dated', jsonb_agg(to_jsonb(d) - 'o' order by d.o)) end
            from security.central_term_dates_v1(page.printed, k.lay, y.yr) with ordinality d(term, start_date, deadline, quote, o))
    from page cross join k cross join y
$function$;
comment on function security.untether_central_deadline_join_requests_v1(uuid) is 'CF-247 s2268: the central page readings of one university as the closing-date join asks for them, with today''s reading of the same text. Reads only.';

create or replace function security.untether_op_version_v1(p_operation text)
returns integer language sql immutable set search_path to ''
as $function$
  -- the reading operations whose old reader is a database function and whose signed answers are stored, with the version asked for; null for any other
  select case p_operation when 'term_date_join' then 1 when 'term_row_deadline' then 1 when 'central_deadline_join' then 1 end
$function$;

create or replace function security.untether_op_cases_v1(p_operation text, p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language plpgsql stable security definer set search_path to ''
as $function$
begin
  case p_operation
    when 'term_date_join' then return query select * from security.untether_term_date_join_requests_v1(p_provider);
    when 'term_row_deadline' then return query select * from security.untether_term_row_deadline_requests_v1(p_provider);
    when 'central_deadline_join' then return query select * from security.untether_central_deadline_join_requests_v1(p_provider);
    else raise exception 'INVALID_INPUT: no request builder for this operation' using errcode = '22023';
  end case;
end $function$;

create or replace function security.untether_op_shape_v1(p_operation text, p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  select case p_operation when 'term_date_join' then security.untether_term_date_join_shape_v1(p_answer)
                          when 'term_row_deadline' then security.untether_term_row_deadline_shape_v1(p_answer)
                          when 'central_deadline_join' then security.untether_central_deadline_join_shape_v1(p_answer) end
$function$;

create or replace function security.untether_op_reads_rows_v1(p_operation text, p_reading jsonb)
returns boolean language sql immutable set search_path to ''
as $function$
  -- release 321 section 2: only a reading that read its rows may be switched; a hold stays on today's reader
  select coalesce(case p_operation when 'term_date_join' then jsonb_typeof(p_reading -> 'proof') = 'object'
                                   when 'term_row_deadline' then jsonb_typeof(p_reading -> 'hold') = 'null' and jsonb_typeof(p_reading -> 'rows') = 'array'
                                   when 'central_deadline_join' then jsonb_typeof(p_reading -> 'dated') = 'array' end, false)
$function$;

CREATE OR REPLACE FUNCTION security.central_term_dates_v1(p_text text, p_layout jsonb, p_year integer)
 RETURNS TABLE(term text, start_date date, deadline date, quote text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
-- CF-247 s2014/s2018: a central key dates page read with the configured layout: block_heading ({term}, {year}), line_order, separator, the deadline
-- and start labels, and the configured date formats (p_layout.date_formats)
declare ln text[]; i int; t text; sep text := coalesce(p_layout->>'separator', ''); dl text := lower(btrim(p_layout->>'deadline_label'));
  sl text := lower(btrim(p_layout->>'start_label')); bh text := p_layout->>'block_heading'; lo text := p_layout->>'line_order';
  d date; s date; q text; f text[]; v date; lab text; dconf boolean; sconf boolean;
  n int; al text := lower(btrim(coalesce(p_layout->>'audience_line', '')));  -- CF-247 s2265
  v_core jsonb;  -- CF-247 s2268
begin
  -- CF-247 s2268 Untether-Cutover step 3: where the pointer for exactly this text, year and layout says core (proved on the confirmed reader build), the
  -- reader container's signed answer is the reading, both layouts alike. In every other case, and with no core pointer at all, today's reading below runs
  if exists (select from pipeline.untether_read_pointers p where p.operation = 'central_deadline_join' and p.route = 'core') then
    v_core := security.untether_op_reading_v1('central_deadline_join', security.untether_central_deadline_join_ref_v1(p_text, p_layout, p_year));
    if jsonb_typeof(v_core -> 'dated') = 'array' then
      return query select w.v ->> 'term', (w.v ->> 'start_date')::date, (w.v ->> 'deadline')::date, w.v ->> 'quote' from jsonb_array_elements(v_core -> 'dated') with ordinality w(v, o) order by w.o;
      return;
    end if;
  end if;
  if p_layout ? 'relative_terms' then  /* CF-247 s2060 */
    return query select * from security.central_term_relative_dates_v1(p_text, p_layout, p_year); return;
  end if;
  if p_text is null or sep = '' or coalesce(dl, '') = '' or coalesce(sl, '') = '' or coalesce(bh, '') = '' or strpos(bh, '{term}') = 0
     or lo is null or lo not in ('date_label', 'label_date') or jsonb_typeof(p_layout->'date_formats') is distinct from 'array' then return; end if;
  ln := array(select btrim(x) from regexp_split_to_table(p_text, E'\r?\n') x);
  -- CF-247 s2265 Deadline-BlockRouteAudienceStop (release 434 s1): the block route keeps to the configured part of the page, as the relative route does: from the
  -- first audience_line (none printed: nothing is read) to the first stop line after it. With neither key configured the whole page is read, as before
  n := coalesce(cardinality(ln), 0); i := 1;
  if al <> '' then
    select min(k) + 1 into i from generate_series(1, n) k where lower(ln[k]) = al;
    if i is null then return; end if;
  end if;
  n := coalesce((select min(k) - 1 from generate_series(i, n) k join jsonb_array_elements_text(coalesce(p_layout->'stop', '[]'::jsonb)) x on btrim(x) <> '' and lower(ln[k]) = lower(btrim(x))), n);
  while i <= n loop
    t := null;
    select x into t from jsonb_array_elements_text(coalesce(p_layout->'terms', '[]'::jsonb)) x
     where ln[i] = replace(replace(bh, '{term}', x), '{year}', p_year::text) limit 1;
    if t is null then i := i + 1; continue; end if;
    d := null; s := null; dconf := false; sconf := false; q := ln[i]; i := i + 1;  -- s2020: a conflict is sticky
    while i <= n and position(sep in ln[i]) > 0 loop
      f := array(select btrim(x) from unnest(string_to_array(ln[i], sep)) x);
      if cardinality(f) = 2 then
        v := security.config_date_v1(case lo when 'date_label' then f[1] else f[2] end, p_layout->'date_formats');
        lab := lower(case lo when 'date_label' then f[2] else f[1] end);
        if v is not null and lab = dl then if d is not null or dconf then dconf := true; d := null; else d := v; end if; q := q || ' / ' || ln[i];
        elsif v is not null and lab = sl then if s is not null or sconf then sconf := true; s := null; else s := v; end if; q := q || ' / ' || ln[i]; end if;
      end if;
      i := i + 1;
    end loop;
    if d is not null and s is not null then term := t; start_date := s; deadline := d; quote := q; return next; end if;
  end loop;
end $function$;

revoke all on function security.untether_central_deadline_join_ref_v1(text, jsonb, integer), security.untether_central_deadline_join_shape_v1(jsonb),
  security.untether_central_deadline_join_requests_v1(uuid) from public, anon, authenticated;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.central_term_dates_v1(text,jsonb,integer)'::regprocedure) is distinct from 'ed50b17cac780d3f404b86925055f09d' then
    raise exception 's2268 read-back: security.central_term_dates_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.untether_read_pointers p where p.operation = 'central_deadline_join') then
    raise exception 's2268 read-back: a pointer for this operation exists before its switch'; end if;
end $post$;

-- part: 20261217230604_cf247_s2253_untether_step3_official_link_identity.sql
-- CF-247 s2253 Untether-Cutover step 3, reading family official_link_identity (COORD-S1 releases 320 section 3 and 436 section 1; author lane S1-Build-2;
-- S1-Build numbers, merges and deploys). It goes after s2264 and s2267, whose store of signed answers and lists by operation it uses, and after any other
-- family that replaces those lists whole. Generic engine: no country, university, address, course code, word, amount or date is written here.
--   Today a course's official page is proved inside security.d74_link_proofs_v1, on the stored page text. The container's operation proves the same on
--   the stored copy's own bytes. The change:
--   (1) security.d74_link_candidates_v1: the first half of d74_link_proofs_v1, moved out unchanged (which copy of which course, and today's reading of
--       it), so the proof and the list of readings to ask for can never differ. Two switches were added: every candidate (no retry window, no run limit),
--       and the facts the operation is asked with. The two halves joined are the live definition, byte for byte (spec and database test). Both are cut
--       from the live definition itself, so nothing it holds is written out again here.
--   (2) security.d74_link_proofs_v1: takes the basis, the page check and the quote from the stored signed answer where the pointer says core for exactly
--       this copy, these facts and these rule keys, and the answer names the same address; in every other case today's reading, as before. What is not
--       reading stays here and judges both routes alike: locks, a rejected page, Layer 4, a filled or held link, the page of record, the choice of copy.
--   (3) security.untether_official_link_identity_ref_v1, _keys_v1, _shape_v1, _requests_v1: what one reading is proved on, the rule keys, the answer in
--       today's shape, and every current reading of a university. The facts are the case's own only (the owners of the codes its copy prints, of its own
--       title, and of the code in its address), so another course's change does not undo a proof. A code the container prints and the stored text does
--       not, holds in the operation (OWNERSHIP_FACTS_INCOMPLETE): a difference, never a switch.
--   (4) One line in each of the four lists of s2267. public.svc_untether_op_requests_v1 also names the stored file and the rule field by operation, for an
--       operation that reads the copy's bytes and not its text; ondemand-reader-callback (v1.5.9) reads that file and checks its SHA-256.
--   This migration switches nothing: the pointer table is empty for this operation. The switch is security.untether_cutover_switch_v1, run by S1-Build on
--   S1-Acceptance's PASS; security.untether_cutover_rollback_v1 is the way back.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting or schedule. No temporary objects.
-- Replaces: security.d74_link_proofs_v1 (its first half moved out unchanged, a route in front of the same reading); security.untether_op_version_v1, _cases_v1, _shape_v1, _reads_rows_v1 (one line each); public.svc_untether_op_requests_v1 (the file and the field by operation)
-- Retires: nothing (today's reading stays as the old route)
-- Guards: tests/uat/cf-247-s2253-untether-step3-official-link-contract.spec.mjs; rolled-back database test supabase/tests/s2253_untether_step3_official_link.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.untether_op_reading_v1(text,jsonb)') is null then raise exception 's2253 pre-flight: the reading by operation of s2267 is not in place'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure) is distinct from '6489bd49614a1d7c5250e1fb8c535ec8' then
    raise exception 's2253 pre-flight: security.d74_link_proofs_v1 is not the live definition this change replaces'; end if;
  if to_regprocedure('security.d74_link_candidates_v1(uuid,integer,integer,boolean,boolean)') is not null then raise exception 's2253 pre-flight: security.d74_link_candidates_v1 already exists'; end if;
end $pre$;

-- the first half: the live text up to its judged rows, with the two switches (each place found exactly once) and the new last step
do $first$
declare v_body text := (select prosrc from pg_proc where oid = 'security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure); v_cut constant text := $c$on co.id = a.course_id),
  reasons as (
$c$; r record;
begin
  if (length(v_body) - length(replace(v_body, v_cut, ''))) / length(v_cut) <> 1 then raise exception 's2253: the place to cut is not found exactly once'; end if;
  v_body := left(v_body, strpos(v_body, v_cut) - 1) || 'on co.id = a.course_id)' || chr(10);
  for r in select * from (values
    (1, $a$     where not exists (select 1 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
$a$, $b$     where p_all or not exists (select 1 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id  -- CF-247 s2253: p_all
$b$),
    (2, $a$limit greatest(0, coalesce(p_limit, 0))),$a$, $b$limit case when p_all then null else greatest(0, coalesce(p_limit, 0)) end),  -- CF-247 s2253: p_all$b$)) x(o, a, b) order by o loop
    if (length(v_body) - length(replace(v_body, r.a, ''))) / length(r.a) <> 1 then raise exception 's2253: place % of the first half is not found exactly once', r.o; end if;
    v_body := replace(v_body, r.a, r.b);
  end loop;
  execute 'create function security.d74_link_candidates_v1(p_provider uuid, p_year integer, p_limit integer, p_all boolean, p_facts boolean) returns table('
    || 'kind text, src text, course_id uuid, evidence_id uuid, raw_evidence uuid, lurl text, source_url text, content_hash text, captured_at timestamptz, job_id uuid, o jsonb, evidence_sha256 text, storage_path text, pcodes text[], ptitles text[], title text, link_url text, ccodes text[], ct text, course_url text, has_link boolean, basis text, input jsonb'
    || ') language sql stable security definer set search_path to '''' as $function$' || v_body || $new$  -- CF-247 s2253: each candidate with, when asked, what the container's operation is asked for it (only this case's own facts)
  select j.kind, j.src, j.course_id, j.evidence_id, j.raw_evidence, j.lurl, j.source_url, j.content_hash, j.captured_at, j.job_id, j.o, j.evidence_sha256, j.storage_path,
         j.pcodes, j.ptitles, j.title, j.link_url, j.ccodes, j.ct, j.course_url, j.has_link, j.basis,
         case when p_facts then jsonb_strip_nulls(jsonb_build_object('fixed_url', case when j.kind in ('rebind', 'course_url') then j.link_url end)) || jsonb_build_object(
           'kind', j.kind, 'source_url', j.source_url, 'year', p_year,
           'course', jsonb_build_object('id', j.course_id, 'codes', to_jsonb(array(select x from unnest(j.ccodes) x order by x)), 'title', j.ct),
           'code_owners', (select coalesce(jsonb_object_agg(o.code, o.course_id), '{}'::jsonb) from code_owner o where o.code = any (j.pcodes || j.ccodes)),
           'title_owners', (select coalesce(jsonb_object_agg(o.t, o.course_id), '{}'::jsonb) from title_owner o where o.t = j.ct),
           'identifiers', (select coalesce(jsonb_object_agg(q.identifier, q.ids), '{}'::jsonb)
                             from (select ci.identifier, to_jsonb(array_agg(distinct ci.course_id::text order by ci.course_id::text)) ids
                                     from catalogue.course_identifiers ci join courses c2 on c2.id = ci.course_id
                                    where ci.provider_id = p_provider and ci.scheme = 'provider_course_code'
                                      and ci.identifier = upper(substring(coalesce(substring(split_part(j.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), '') from b.code_re))
                                    group by ci.identifier) q),
           'code_pattern', b.code_re, 'hosts', coalesce(b.rules->'hosts', '[]'::jsonb), 'views', coalesce(b.rules->'views', '[]'::jsonb), 'international_views', w.v,
           'max_codes', (b.rules->>'max_codes')::numeric::integer, 'head_chars', (b.rules->>'head_chars')::numeric::integer) end
    from judged j cross join bases b
    cross join (select coalesce(jsonb_agg(x), '[]'::jsonb) v from jsonb_array_elements(case when jsonb_typeof(security.toolset_setting('pipeline', 'course_link.international_views')) = 'array'
                  then security.toolset_setting('pipeline', 'course_link.international_views') else '[]'::jsonb end) x where jsonb_typeof(x) = 'string') w
$new$ || '$function$';
end $first$;
comment on function security.d74_link_candidates_v1(uuid, integer, integer, boolean, boolean) is 'CF-247 s2253: the first half of security.d74_link_proofs_v1, unchanged: each course, stored copy and kind the official link proof looks at, with today''s reading of it. p_all takes every candidate (no retry window, no limit); p_facts adds what the reader container''s operation official_link_identity is asked. Reads only.';

create or replace function security.untether_official_link_identity_keys_v1(p_provider uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the operation's rule keys (op-official-link.ts KEYS), each with the university's value; a key with no value is left out
  select jsonb_strip_nulls(jsonb_build_object(
    'all.official_link_bases', security.reader_rule_v1(p_provider, 'all', 'official_link_bases', null),
    'all.link_not_found_patterns', security.reader_rule_v1(p_provider, 'all', 'link_not_found_patterns', null),
    'all.link_refuse_url_patterns', security.reader_rule_v1(p_provider, 'all', 'link_refuse_url_patterns', null),
    'all.link_year_url_patterns', security.reader_rule_v1(p_provider, 'all', 'link_year_url_patterns', null),
    'all.link_query_allowed_patterns', security.reader_rule_v1(p_provider, 'all', 'link_query_allowed_patterns', null),
    'all.course_page_preference', security.reader_rule_v1(p_provider, 'all', 'course_page_preference', null),
    'all.domestic_view_patterns', security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null),
    'all.feed_page_template', security.reader_rule_v1(p_provider, 'all', 'feed_page_template', null)))
$function$;
comment on function security.untether_official_link_identity_keys_v1(uuid) is 'CF-247 s2253: the rule keys the operation official_link_identity is asked with, as the university holds them now.';

create or replace function security.untether_official_link_identity_ref_v1(p_keys jsonb, p_sha256 text, p_input jsonb)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the stored copy, the case's own facts and the rule keys; the subject is the course, the kind and the two addresses,
  -- so a newer copy of the same page takes the place of the older proof
  select jsonb_build_object('kind', 'official_link', 'copy', p_sha256,
           'key', encode(sha256(convert_to(jsonb_build_array(p_input #> '{course,id}', p_input -> 'kind', p_input -> 'source_url', p_input -> 'fixed_url')::text, 'UTF8')), 'hex'),
           'registration', encode(sha256(convert_to(p_input::text, 'UTF8')), 'hex'),
           'rules', encode(sha256(convert_to(p_keys::text, 'UTF8')), 'hex'))
   where p_sha256 is not null and p_input is not null and p_keys is not null
$function$;
comment on function security.untether_official_link_identity_ref_v1(jsonb, text, jsonb) is 'CF-247 s2253: the pointer subject and the digests one official_link_identity reading is proved on.';

create or replace function security.untether_official_link_identity_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer as today's reading gives it: a hold, or the address, the basis, the page check that refuses it and the quote; a basis whose proof is not
  -- among the answer's own spans gives null (today's reading)
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then jsonb_build_object('hold', p_answer #> '{result,hold}')
    when nullif(p_answer #>> '{result,link_url}', '') is null then null
    when p_answer #>> '{result,basis}' is not null and (case p_answer #>> '{result,basis}'
           when 'cricos_code' then p_answer #>> '{result,quote}' = (select string_agg(upper(x ->> 'text'), ' ' order by upper(x ->> 'text')) from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' like 'code%')
           when 'adapter_code' then exists (select 1 from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = 'address' and x ->> 'text' = p_answer #>> '{result,quote}')
           else exists (select 1 from jsonb_array_elements(p_answer -> 'spans') x where x ->> 'id' = 'title' and btrim(coalesce(x ->> 'text', '')) <> '') end) is not true then null
    else jsonb_build_object('hold', null, 'link_url', p_answer #> '{result,link_url}', 'basis', p_answer #> '{result,basis}', 'refusal', p_answer #> '{result,refusal}',
                            'quote', p_answer #> '{result,quote}') end
$function$;
comment on function security.untether_official_link_identity_shape_v1(jsonb) is 'CF-247 s2253: an official_link_identity answer in the shape of today''s reading; it parses and fills nothing.';

create or replace function security.untether_official_link_identity_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every current candidate of the official link proof that has a stored reading, once; intake_id holds the course (the lists' shared column), printed is
  -- null because this operation reads the copy's own bytes; today = today's reading of it
  with y as materialized (select security.d74_reporting_year_v1() y),
  b as materialized (select security.d74_link_rules_v1(p_provider, (select y from y)) rules, security.untether_official_link_identity_keys_v1(p_provider) keys),
  c as materialized (
    select distinct on (z.course_id, z.kind, z.evidence_id, z.link_url) z.*
      from security.d74_link_candidates_v1(p_provider, (select y from y), null, true, true) z
     where z.o is not null and z.content_hash is not null and z.storage_path is not null
     order by z.course_id, z.kind, z.evidence_id, z.link_url, z.src)
  select c.evidence_id, c.course_id, null::text, b.keys, c.input, security.untether_official_link_identity_ref_v1(b.keys, c.content_hash, c.input),
         case when c.link_url is null then jsonb_build_object('hold', 'LINK_DATA_COPY_NO_TEMPLATE')
              else jsonb_build_object('hold', null, 'link_url', c.link_url, 'basis', c.basis,
                     'refusal', security.d74_link_page_refusal_v1(p_provider, b.rules, c.link_url, coalesce(c.title, c.o->>'title', 'data copy'), c.o->>'text', cardinality(c.pcodes), (select y from y)),
                     'quote', case c.basis when 'cricos_code' then (select string_agg(p, ' ') from unnest(c.pcodes) p where p = any (c.ccodes))
                                           when 'adapter_code' then coalesce(substring(split_part(c.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), c.link_url)
                                           when 'exact_title' then coalesce(c.title, c.o->>'title')
                                           when 'partial_title' then coalesce(c.title, c.o->>'title') end) end
    from c cross join b
$function$;
comment on function security.untether_official_link_identity_requests_v1(uuid) is 'CF-247 s2253: every official_link_identity reading of one university as the link proof asks for it, with today''s reading of the same copy. Reads only.';

create or replace function security.untether_op_field_v1(p_operation text)
returns text language sql immutable set search_path to ''
as $function$
  -- the rule field an operation with stored answers is asked under
  select case p_operation when 'official_link_identity' then 'all' else 'intakes' end
$function$;
comment on function security.untether_op_field_v1(text) is 'CF-247 s2253: the rule field an operation with stored answers is asked under.';

create or replace function security.untether_op_copy_file_v1(p_operation text, p_evidence uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- an operation that reads the stored copy's own bytes: where the caller finds them; null for an operation that is asked with a text
  select jsonb_build_object('path', e.storage_path, 'content_type', e.mime_type)
    from pipeline.evidence_artifacts e where p_operation = 'official_link_identity' and e.id = p_evidence and e.storage_path is not null
$function$;
comment on function security.untether_op_copy_file_v1(text, uuid) is 'CF-247 s2253: the stored file of a copy, for an operation that reads the copy''s bytes and not its text.';

-- the second half: the live text from its reasons on, with the route in front (each place found exactly once)
do $second$
declare v_def text := pg_get_functiondef('security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure); v_body text; r record;
begin
  v_body := (select prosrc from pg_proc where oid = 'security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure);
  v_body := substr(v_body, strpos(v_body, $c$  reasons as (
$c$));
  for r in select * from (values
    (1, $a$        else coalesce(security.d74_link_page_refusal_v1(p_provider, (select rules from bases), j.link_url, coalesce(j.title, j.o->>'title', 'data copy'), j.o->>'text', cardinality(j.pcodes), p_year),
$a$, $b$        else coalesce(case when j.core is not null then j.core->>'refusal' else  -- CF-247 s2253
                      security.d74_link_page_refusal_v1(p_provider, (select rules from bases), j.link_url, coalesce(j.title, j.o->>'title', 'data copy'), j.o->>'text', cardinality(j.pcodes), p_year) end,
$b$),
    (2, $a$         case r.basis when 'cricos_code' then (select string_agg(c, ' ') from unnest(r.pcodes) c where c = any (r.ccodes))
                      when 'adapter_code' then coalesce(substring(split_part(r.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), r.link_url)
                      else coalesce(r.title, r.o->>'title') end,
$a$, $b$         case when r.core is not null and r.core->>'quote' is not null then r.core->>'quote' else  -- CF-247 s2253
         case r.basis when 'cricos_code' then (select string_agg(c, ' ') from unnest(r.pcodes) c where c = any (r.ccodes))
                      when 'adapter_code' then coalesce(substring(split_part(r.link_url, '#', 1) from '^https?://[^/?#]+(/[^?#]*)'), r.link_url)
                      else coalesce(r.title, r.o->>'title') end end,
$b$)) x(o, a, b) order by o loop
    if (length(v_body) - length(replace(v_body, r.a, ''))) / length(r.a) <> 1 then raise exception 's2253: place % of the second half is not found exactly once', r.o; end if;
    v_body := replace(v_body, r.a, r.b);
  end loop;
  execute split_part(v_def, 'AS $function$', 1) || 'AS $function$' || $new$
  -- CF-247 s2253 Untether-Cutover step 3: the candidates and today's reading of each come from security.d74_link_candidates_v1 (the first half of this
  -- function, moved there unchanged); where the read pointer says core for exactly the same copy, facts and rule keys, the stored signed answer is taken
  with sw as materialized (select exists (select 1 from pipeline.untether_read_pointers p where p.operation = 'official_link_identity' and p.route = 'core') core_on),
  ks as materialized (select case when (select core_on from sw) then security.untether_official_link_identity_keys_v1(p_provider) end keys),
  bases as materialized (select security.d74_link_rules_v1(p_provider, p_year) rules),
  judged as (
    select c.kind, c.src, c.course_id, c.evidence_id, c.raw_evidence, c.lurl, c.source_url, c.content_hash, c.captured_at, c.job_id, c.o, c.evidence_sha256, c.storage_path,
           c.pcodes, c.ptitles, c.title, c.link_url, c.ccodes, c.ct, c.course_url, c.has_link, case when k.core is null then c.basis else k.core->>'basis' end basis, k.core
      from security.d74_link_candidates_v1(p_provider, p_year, p_limit, false, (select core_on from sw)) c
      left join lateral (select s.core from (select security.untether_op_reading_v1('official_link_identity',
                                                      security.untether_official_link_identity_ref_v1((select keys from ks), c.content_hash, c.input)) core
                                              where (select core_on from sw) and c.o is not null) s
                          where s.core->>'hold' is null and s.core->>'link_url' = c.link_url) k on true),
$new$ || v_body || '$function$';
end $second$;

-- one line in each list by operation, and the file and field in the request; each replacement is found exactly once, whatever other families were added
do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'official_link_identity' then 1 when $b$),
    ('security.untether_op_cases_v1(text,uuid)', $a$  case p_operation
$a$, $b$  case p_operation
    when 'official_link_identity' then return query select * from security.untether_official_link_identity_requests_v1(p_provider);
$b$),
    ('security.untether_op_shape_v1(text,jsonb)', $a$select case p_operation when $a$, $b$select case p_operation when 'official_link_identity' then security.untether_official_link_identity_shape_v1(p_answer)
                          when $b$),
    ('security.untether_op_reads_rows_v1(text,jsonb)', $a$select coalesce(case p_operation when $a$, $b$select coalesce(case p_operation when 'official_link_identity' then jsonb_typeof(p_reading -> 'basis') = 'string'
                                   when $b$),
    ('public.svc_untether_op_requests_v1(text,uuid,integer)', $a$'text', z.printed, 'field', 'intakes',$a$,
      $b$'text', z.printed, 'copy_file', security.untether_op_copy_file_v1(p_operation, z.evidence_id), 'field', security.untether_op_field_v1(p_operation),$b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2253: % does not hold the place to change exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $lists$;
-- the list of readings of a large university takes longer than the API's own 8 seconds; the API reads this from the function
alter function public.svc_untether_op_requests_v1(text, uuid, integer) set statement_timeout = '60s';  -- fixed: API time-out of one list, inside the caller's 90 s

revoke all on function security.d74_link_candidates_v1(uuid, integer, integer, boolean, boolean), security.untether_official_link_identity_keys_v1(uuid),
  security.untether_official_link_identity_ref_v1(jsonb, text, jsonb), security.untether_official_link_identity_shape_v1(jsonb), security.untether_official_link_identity_requests_v1(uuid),
  security.untether_op_field_v1(text), security.untether_op_copy_file_v1(text, uuid) from public, anon, authenticated;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_link_candidates_v1(uuid,integer,integer,boolean,boolean)'::regprocedure) is distinct from '2665c81f64af109b77898d9f35416774' then
    raise exception 's2253 read-back: security.d74_link_candidates_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure) is distinct from 'f66a45387822eabb933606260879428d' then
    raise exception 's2253 read-back: security.d74_link_proofs_v1 is not the definition of this change'; end if;
  if security.untether_op_version_v1('official_link_identity') is distinct from 1 or security.untether_op_version_v1('term_date_join') is distinct from 1 then
    raise exception 's2253 read-back: the list of operations does not name this one beside the others'; end if;
  if exists (select 1 from pipeline.untether_read_pointers p where p.operation = 'official_link_identity') then
    raise exception 's2253 read-back: a pointer for this operation exists before its switch'; end if;
end $post$;

-- part: 20261217230605_cf247_s2241_entry_grid_on_demand.sql
-- CF-247 s2241 Reader-EntryGridOnDemand (approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list, release 352 §1, §2, §4,
-- on the Platform Admin's words of 28 Dec 2026 15:14; ordered by releases 419 §2 and 421 §4; general engine change, no screen, no frozen API).
-- The aligned grid reader pdf-grid-v1 (a course per row, a country, board or qualification per column) wrote UNSW, Sydney and UQ in November, but only
-- the edge job entry-matrix-read calls it, and that job is off. The container route entry_tables_v1, which Admit now aer uses, never received a stored
-- PDF unless the source had a pdf_rows mapping. This changes one function, security.aer_container_submit_v1 (live md5 eaf2117b, exact edits, each found once):
--   (1) a stored PDF source is submitted to entry_tables_v1 also while the existing setting reading.entry_grid_reader_on is 1 (G2; unchanged, the
--       same switch the edge job reads); the container proves the grid or holds the PDF (fail closed per page), so an unproven PDF is recorded
--       not_proven and writes nothing;
--   (2) the job's settings snapshot carries grid: the same switch and the existing governed heading list reading.entry_grid_headings, so the
--       container reads with the same settings as the edge job. The rows go through the same writer (public.svc_entry_matrix_record via
--       security.aer_container_admit_v1) and the same Layer 4 path (decision A3 unchanged).
-- The container code (pdf-grid.ts, entry-grid.ts copied into the image; server.ts entry-tables-v1) is in the same pull request and needs the one
-- reader build; until that build is live the deployed container answers a PDF with no pdf_rows mapping NOT_HTML (recorded container_failed), as today.
-- The two settings' used_by lines name the container route. No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job or schedule.
-- No temporary objects. Spend: none.
-- Replaces: the HTML-or-pdf_rows-only stored copy filter of security.aer_container_submit_v1 (a stored PDF is also read by the aligned grid reader while it is on)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2241-entry-grid-on-demand-contract.spec.mjs; rolled-back database test supabase/tests/s2241_entry_grid_on_demand.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure)) <> 'eaf2117bc5080610fb51e647cb602daf' then
    raise exception 's2241 pre-check: security.aer_container_submit_v1 is not the expected live body';
  end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('reading.entry_grid_reader_on', 'reading.entry_grid_headings')) <> 2 then
    raise exception 's2241 pre-check: the aligned grid settings are not both present';
  end if;
end $pre$;

do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    ('security.aer_container_submit_v1(uuid[],text,text)',
     $o$          -- s1775: a stored PDF is submitted when the source's current mapping (as chosen below) reads PDFs (pdf_rows)
$o$,
     $n$          -- s2241 Reader-EntryGridOnDemand: or any stored PDF while the aligned grid reader is on (the container proves the grid or holds the PDF)
          or security.pipeline_num_v1('reading.entry_grid_reader_on', 0) >= 1
          -- s1775: a stored PDF is submitted when the source's current mapping (as chosen below) reads PDFs (pdf_rows)
$n$),
    ('security.aer_container_submit_v1(uuid[],text,text)',
     $o$    'mappings_by_evidence', v_maps);$o$,
     $n$    -- s2241: the aligned grid reader's switch and governed heading list, the same settings the edge entry-matrix job reads
    'grid', jsonb_build_object('on', security.pipeline_num_v1('reading.entry_grid_reader_on', 0) >= 1,
                               'headings', coalesce(security.toolset_setting('pipeline', 'reading.entry_grid_headings'), '[]'::jsonb)),
    'mappings_by_evidence', v_maps);$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 's2241: an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 's2241: edit not applied to %', e.sig; end if;
  end loop;
end $edit$;

update pipeline.platform_toolset_settings
   set used_by = used_by || '; reader container entry_tables_v1 through security.aer_container_submit_v1 (s2241)'
 where toolset_key = 'pipeline' and key in ('reading.entry_grid_reader_on', 'reading.entry_grid_headings') and used_by not like '%(s2241)%';

-- read back (in this transaction): both edits present once, the settings snapshot names grid, the function still compiles
do $post$
declare v_def text := pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, 'reading.entry_grid_reader_on', ''))) / length('reading.entry_grid_reader_on') <> 2 then
    raise exception 's2241 read-back: the switch is not read in both places';
  end if;
  if position('''grid'', jsonb_build_object(' in v_def) = 0 then raise exception 's2241 read-back: the settings snapshot has no grid'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('reading.entry_grid_reader_on', 'reading.entry_grid_headings') and used_by like '%(s2241)%') <> 2 then
    raise exception 's2241 read-back: the settings do not name the container route';
  end if;
end $post$;

-- part: 20261217230606_cf247_s2269_entry_country_rows.sql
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

-- part: 20261217230607_cf247_s2272_reader_json_rows.sql
-- CF-247 s2272 Reader-JsonRows (approved by name by the Platform Admin on 26 Dec 2026; COORD-S1 release 441 section 1; author lane S1-Build-3; S1-Build numbers,
-- merges and deploys, with the reader build). Generic engine: no country, university, address, field name, qualification, word or mark.
--   Some universities print their entry marks by country in a data answer (JSON) or a spreadsheet beside the page, not in a table of the page. The reader
--   container's entry route (entry_tables_v1) reads such a stored copy by the source's own mapping, shape json_rows (container op-json-rows.ts); its rows go
--   through the same parser (entryMatrixParsed) and the same writer (svc_entry_matrix_record) as every other entry table.
--   This migration: security.aer_table_mapping_save_v1 accepts the shape (records, and one study level or a level list, whose level may be an entry band) and
--   refuses an incomplete one. No mapping
--   is saved here. Until the reader build that carries the shape is live, a json_rows mapping reads nothing (the container refuses an unknown shape).
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.aer_table_mapping_save_v1 (five places edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2272-reader-json-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2272_reader_json_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'a55cefb5d6f93b0c965aacd9c5f840f2' then
    raise exception 's2272 pre-flight: security.aer_table_mapping_save_v1 is not the live definition this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure); a text; b text;
begin
  a := $a$  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder, heading_panels or pdf_rows'; end if;$a$;
  b := $b$  if v_shape not in ('label_by_level', 'band_ladder', 'heading_panels', 'pdf_rows', 'json_rows') then raise exception 'INVALID_INPUT: shape is label_by_level, band_ladder, heading_panels, pdf_rows or json_rows'; end if;
  -- s2272 Reader-JsonRows: records says where things are (fields, marks, split, refused: lists of lines); the study level is one for all, or by the level printed.
  -- The lines themselves are read and checked by the reader (op-json-rows.ts jsonRowsProblem), which refuses a mapping it cannot use.
  if v_shape = 'json_rows' and (jsonb_typeof(p_mapping->'records') is distinct from 'object'
      or exists (select 1 from jsonb_each(case when jsonb_typeof(p_mapping->'records') = 'object' then p_mapping->'records' else '{}'::jsonb end) x
                  where x.key not in ('fields', 'marks', 'split', 'refused') or jsonb_typeof(x.value) is distinct from 'array'
                     or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(x.value) = 'array' then x.value else '[]'::jsonb end) y where jsonb_typeof(y) <> 'string' or btrim(y #>> '{}') = ''))
      or coalesce(jsonb_array_length(case when jsonb_typeof(p_mapping->'records'->'fields') = 'array' then p_mapping->'records'->'fields' end), 0) = 0
      or coalesce(jsonb_array_length(case when jsonb_typeof(p_mapping->'records'->'marks') = 'array' then p_mapping->'records'->'marks' end), 0) = 0
      or (p_mapping ? 'levels') = (p_mapping ? 'study_level')
      or (p_mapping ? 'levels' and (jsonb_typeof(p_mapping->'levels') is distinct from 'array'
          or coalesce(jsonb_array_length(case when jsonb_typeof(p_mapping->'levels') = 'array' then p_mapping->'levels' end), 0) = 0
          or exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_mapping->'levels') = 'array' then p_mapping->'levels' else '[]'::jsonb end) x
                      where coalesce(btrim(x->>'header_contains'), '') = '' or coalesce(btrim(x->>'study_level'), '') = '')))) then
    raise exception 'INVALID_INPUT: json_rows needs records (fields and marks, optional split and refused: lists of lines) and either study_level or levels (header_contains, study_level)';
  end if;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  if p_mapping ? 'study_level' and (v_shape is distinct from 'band_ladder' or$a$;
  b := $b$  if p_mapping ? 'study_level' and (v_shape not in ('band_ladder', 'json_rows') or$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$        (x ? 'band' and (v_shape is distinct from 'label_by_level' or jsonb$a$;
  b := $b$        (x ? 'band' and (v_shape not in ('label_by_level', 'json_rows') or jsonb$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$a label_by_level level''s band is 1 to 40 characters;$a$;
  b := $b$a label_by_level or json_rows level''s band is 1 to 40 characters;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'INVALID_INPUT: study_level is a band_ladder level of 1 to 40 characters'$a$;
  b := $b$'INVALID_INPUT: study_level is a band_ladder or json_rows level of 1 to 40 characters'$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2272: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure) is distinct from 'bca88507094264262b3a529bca0abc43' then
    raise exception 's2272 read-back: security.aer_table_mapping_save_v1 is not the definition of this change'; end if;
end $post$;

-- part: 20261217230608_cf247_s2273_capture_spreadsheet.sql
-- CF-247 s2273 Capture-Spreadsheet (part (a) of Capture-SpreadsheetAndChoice, named and approved by COORD-S1 under item 2 of 26 Dec 2026, release 441 section 2;
-- part (b), a list box step, was taken out by release 447 section 4; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). Generic engine: no country, university, address or file name.
--   A capture with read original_file stored a PDF or a web page and refused a spreadsheet, although the file had been read. The edge function ondemand-crawl
--   (v1.15.0) now stores a spreadsheet as the file itself, known by its own bytes, under the same size limit (entry.pdf_max_bytes), own-site and robots checks.
--   This migration: public.svc_ondemand_crawl_page_v1 records such a file with its own type, and queues no page text read for it (it is read by its source's
--   mapping, shape json_rows, s2272). Pages and PDFs are recorded as before.
-- Consumer API: untouched (G3): the function is a service-role writer. No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects.
-- Replaces: public.svc_ondemand_crawl_page_v1 (two places, edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2273-capture-spreadsheet-contract.spec.mjs; rolled-back database test supabase/tests/s2273_capture_spreadsheet.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure) is distinct from 'cb277b97be1169fe702d1de9a8e91c39' then
    raise exception 's2273 pre-flight: public.svc_ondemand_crawl_page_v1 is not the live definition this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure); a text; b text;
begin
  a := $a$||'/'||lower(p_sha256)||'.pdf.gz'
       then 'application/pdf' else 'text/html' end,$a$;
  b := $b$||'/'||lower(p_sha256)||'.pdf.gz'
       then 'application/pdf'
       -- s2273: a spreadsheet stored by an original_file capture, at exactly the path the capture writes
       when r.page_format = 'original_file' and p_storage_path = 'layer2/AU/ondemand-crawl/' || r.provider_id || '/' || r.id || '/' || lower(p_sha256) || '.xlsx.gz'
       then 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' else 'text/html' end,$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2273: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    if r.page_format = 'original_file' and v_ev is not null then$a$;
  b := $b$    if r.page_format = 'original_file' and v_ev is not null and p_storage_path not like '%.xlsx.gz' then  -- s2273: a spreadsheet has no page text; its source's mapping reads it$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2273: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure) is distinct from 'cf65ebab1aa4c8a8e0bfc2bca48c064d' then
    raise exception 's2273 read-back: public.svc_ondemand_crawl_page_v1 is not the definition of this change'; end if;
end $post$;

-- part: 20261217230609_cf247_s2274_entry_page_data_rows.sql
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

-- part: 20261217230610_cf247_s2276_pdf_page_scope.sql
-- CF-247 s2276 Page scope by configuration on the live entry PDF route (size taken by COORD-S1, release 443 section 5; author lane S1-Build-3; S1-Build numbers,
-- merges and deploys). Generic engine: no university, address, title or page is written here. Goes after s2241.
--   Most stored entry PDFs are held at a page before their tables: the reader proves every page it is given. Today's page selection is one English title written
--   in code. The pattern-based selection (C1 operation pdf_cell_grid, key all.pdf_page_scope_patterns) was built and reaches no live route.
--   (1) the rule key all.pdf_page_scope_patterns is registered, with no value: words in a page's top lines that start the pages with the tables.
--   (2) security.aer_container_submit_v1 carries each university's value in the job's settings snapshot, one job set for each rule set, as the minimum patterns.
--   The container (server.ts, entry-tables-v1) uses it only when the whole document and the titled scope are both held, reads the pages with the same proven
--   reader, and names them in the reason. With no value every read is as before. It selects pages that draw a ruled table; the aligned grid reader is unchanged.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. No value is written.
-- Replaces: security.aer_container_submit_v1 (four places, edited in place; every other line is the live definition with s2241's two edits)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2276-pdf-page-scope-contract.spec.mjs
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_container_submit_v1(uuid[],text,text)'::regprocedure) is distinct from '28df6a885d7698db95431c9365abf3f7' then
    raise exception 's2276 pre-flight: security.aer_container_submit_v1 is not the definition of s2241 this change edits'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'pdf_page_scope_patterns', 'PDF pages that hold the tables',
        'Regular expressions (case ignored) for words printed in the top lines of the page where the tables start. Used only when a stored PDF cannot be read whole: the reader then takes that page, if it draws a ruled table, and each next page that draws one. Set per university; with no value only the standard entry table title is known.',
        'regex_list', null, 1, 'patterns', 'reader container entry_tables_v1 through security.aer_container_submit_v1; container operation pdf_cell_grid (s2276)', true, 641, 'CF-247 s2276 (COORD-S1 release 443 section 5)')
on conflict (field, rule_key) do nothing;

do $edit$
declare d text := pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure); a text; b text;
begin
  a := $a$select x.mp, x.gp, array_agg($a$;
  b := $b$select x.mp, x.gp, x.sp, array_agg($b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$coalesce(security.reader_rule_v1(s.pid, 'aer', 'grade_scale_patterns', null), '[]'::jsonb) gp
$a$;
  b := $b$coalesce(security.reader_rule_v1(s.pid, 'aer', 'grade_scale_patterns', null), '[]'::jsonb) gp,
                   coalesce(security.reader_rule_v1(s.pid, 'all', 'pdf_page_scope_patterns', null), '[]'::jsonb) sp  -- s2276
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$     group by x.mp, x.gp
$a$;
  b := $b$     group by x.mp, x.gp, x.sp
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$'grade_scale_patterns', g.gp);$a$;
  b := $b$'grade_scale_patterns', g.gp, 'page_scope_patterns', g.sp);$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2276: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_container_submit_v1(uuid[],text,text)'::regprocedure) is distinct from 'daad39479164daa3ba70ec1cfafd6012' then
    raise exception 's2276 read-back: security.aer_container_submit_v1 is not the definition of this change'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'all' and k.rule_key = 'pdf_page_scope_patterns')
     or exists (select 1 from pipeline.reader_rules r where r.field = 'all' and r.rule_key = 'pdf_page_scope_patterns') then raise exception 's2276 read-back: the key is not registered as written, or it holds a value'; end if;
end $post$;

-- part: 20261217230611_cf247_s2277_labelled_own_code.sql
-- CF-247 s2277 Identity-LabelledOwnCode (named and approved by COORD-S1, release 450 section 3; design in release 448 section 3, both sides in 451 section 3; author lane
-- S1-Build-3; S1-Build numbers, merges and deploys). Generic engine: no university, country, label, code or code form is written here.
--   A page can print the register codes of related courses beside its own; today every printed code counts, so the page is held. A page can also carry a matching name
--   and label another code; today the name proves it. Where a university labels its own code, the label decides, both ways.
--   (1) the rule key all.own_code_labels is registered, with no value: patterns with one group, the code, as a page prints its own label.
--   (2) svc_ondemand_submit_v1 carries each university's value in a fields_v1 job; it counts in a page's reuse key only where the university has the rule.
--   (3) course_identity_outcome_v2 takes the labelled codes as the page's codes when the signed read was made with exactly the live rule. Where the rule is set, no
--       step proves a course on a copy whose label was not read with it (own_code_label_unread). Set the rule, then read that university's pages again at once.
--   The reading is the container's (op-own-code-label.ts, route fields_v1, output own_label); the database reads no page text for it. Needs a reader image build.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. No value is written.
-- Replaces: security.course_identity_outcome_v2 (three places, edited in place), public.svc_ondemand_submit_v1 (three places, edited in place)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2277-labelled-own-code-contract.spec.mjs; rolled-back database test supabase/tests/s2277_labelled_own_code.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_identity_outcome_v2(uuid,uuid)'::regprocedure) is distinct from '8a4f3ef9154335dc526f44bcb7cb148a'
     or (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '15765756dd34a57cf03343b393ed4e85' then
    raise exception 's2277 pre-flight: a function to edit is not the live definition this change was written for'; end if;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'own_code_labels', 'How a page labels its own register code',
        'Regular expressions (case kept) with exactly one group, the register code, for the words this university prints beside a course page''s own code. The labelled code then decides which course the page is: codes of related courses no longer hold it, and a page that labels another code is held even when its name matches. After a change, read the pages again at once; until then no page here proves its course. Set per university; with no value every printed code counts, as before.',
        'regex_list', null, 1, 'patterns', 'reader container fields_v1 through public.svc_ondemand_submit_v1; security.course_identity_outcome_v2 (s2277)', true, 642, 'CF-247 s2277 (COORD-S1 release 450 section 3)')
on conflict (field, rule_key) do nothing;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    ('security.course_identity_outcome_v2(uuid,uuid)', $a$v_tkeys text[]; v_ncand int := 0;
$a$,
 $b$v_tkeys text[]; v_ncand int := 0; v_label jsonb;
$b$),
    ('security.course_identity_outcome_v2(uuid,uuid)', $a$  -- step 1: the provider country's register schemes, from configuration
$a$,
 $b$  -- CF-247 s2277: where the university's rule all.own_code_labels is set, its label decides before any step. A copy whose label was not read with exactly the live rule proves
  -- nothing yet, by code or by name: a related course's code may be all an older read lists
  v_label := security.reader_rule_v1(p_provider, 'all', 'own_code_labels', null);
  if v_label is not null then
    if v_f->'own_label'->'rule' is distinct from v_label then
      return query select 'hold'::text, 'own_code_label_unread'::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
    if v_f->'own_label' ? 'problem' then
      return query select 'hold'::text, 'own_code_label_not_read'::text, null::uuid, null::text, null::integer, null::text; return;
    end if;
  end if;

  -- step 1: the provider country's register schemes, from configuration
$b$),
    ('security.course_identity_outcome_v2(uuid,uuid)', $a$  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
$a$,
 $b$  -- CF-247 s2277 Identity-LabelledOwnCode: the labelled codes are the page's codes and every other printed code is a related one. A labelled code that is no active course
  -- here holds, so a matching name never proves the course against it. No rule, or no label on the page: as before
  if v_label is not null and jsonb_array_length(v_f->'own_label'->'codes') > 0 then
    v_codes := array(select distinct upper(btrim(x->>'code')) from jsonb_array_elements(v_f->'own_label'->'codes') x);
  end if;
  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = any (v_schemes) and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
$b$),
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', $a$  if p_route = 'fields_v1' then
$a$,
 $b$  if p_route = 'fields_v1' then
    -- CF-247 s2277: the own-code label rule of each university in the job that has one (all.own_code_labels); with none, the settings are exactly as before
    v_settings := v_settings || coalesce((select jsonb_build_object('own_code_labels', jsonb_object_agg(y.pid::text, y.lab))
      from (select x.pid, security.reader_rule_v1(x.pid, 'all', 'own_code_labels', null) lab
              from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids)) x where x.pid is not null) y
     where jsonb_typeof(y.lab) = 'array' having count(*) > 0), '{}'::jsonb);
$b$),
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', $a$- 'summary_by_evidence' - 'proof' - 'proof_page_text')$a$,
 $b$- 'summary_by_evidence' - 'proof' - 'proof_page_text' - 'own_code_labels')$b$),
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', $a$'a12_summary', v_settings->'summary_by_evidence'->(e.id::text)))::text$a$,
 $b$'a12_summary', v_settings->'summary_by_evidence'->(e.id::text))
             -- s2277: part of a page's own inputs only where its university has the rule, so no other page is read again
             || case when v_settings->'own_code_labels' ? (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)
                     then jsonb_build_object('a12_own_code_labels', v_settings->'own_code_labels'->(pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id)::text)) else '{}'::jsonb end)::text$b$)) x(f, a, b) loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) <> length(r.a) then raise exception 's2277: a statement to change in % is not found exactly once', r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_identity_outcome_v2(uuid,uuid)'::regprocedure) is distinct from 'fbba0c62c625180951b345d27d76900c'
     or (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) is distinct from '9b6d2997e3e504806feb82c202bb8a41' then
    raise exception 's2277 read-back: a function is not the definition of this change'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'all' and k.rule_key = 'own_code_labels' and k.value_kind = 'regex_list')
     or exists (select 1 from pipeline.reader_rules r where r.field = 'all' and r.rule_key = 'own_code_labels') then
    raise exception 's2277 read-back: the key is not registered as written, or it holds a value'; end if;
end $post$;

-- part: 20261217230612_cf247_s2255_entry_course_own_rank.sql
-- CF-247 s2255 Entry-CourseOwnAtar (approved by name by COORD-S1: release 365 §6 of 28 Dec 2026 and release 443 §1 of 29 Dec 2026; the database and
-- one reader container operation; no screen, no frozen API, no job, no setting). Author lane S1-Build-2.
--   A university's own table answers a student's school result by the entry rank a course asks for (security.entry_resolve_v1, step 3). The rank a
--   course's own page prints as its entry minimum was never stored, so those tables never answered. This change stores it, as the course's
--   benchmark_band, with the words that print it, and only where the page proves it:
--   1. four reader rule keys, registered here with no value: the wording that prints the entry rank, the wording that refuses it (past offers,
--      guaranteed entry, one audience only) the wording that names the page's year and the audience the wording speaks to. Without
--      the first, the second and the last the university is held by name (a gap, never a pass).
--   2. the reading is the reader container's (MANDATE-V743 section 2 rule 3): operation course_entry_rank reads the page text the shared reader stored,
--      by those rows, on the route of s2264 (ondemand-reader-callback, action ops_read; the signed answer is stored once). It holds a rank not printed
--      whole, one with a mark after it, two different ranks on one page and refused wording beside it, and returns the years printed. The database reads no
--      page: it takes the stored answer of the confirmed reader build for exactly this text, course and rule rows, and checks that its quote stands at its
--      place. No signed answer: held by name. No pointer is needed, because no database reading existed before.
--   3. security.admit_now_course_rank_proofs_v1 (read only) and security.admit_now_course_rank_v1 (the writer): the course's bound copy on the
--      university's own site, the identity rule, a complete page text, its signed rank for the year asked,
--      and a row of the same university's own table for this level at exactly that rank. One row a course, kind 'other' (it is shown as no requirement of its own), one receipt, the resolver read back. Unproved: held by name.
--   4. security.entry_resolve_v1 and v3, step 3: a table filed as rank_band is read as one filed as band_ladder is. Nothing else in them changes.
--   5. the entry clause writer (s2226, s2254) does not take such a row for the course's entry requirements.
-- Consumer API: no frozen object changes (neither resolver is in the baseline; the answer's shape is unchanged). No answer changes until a course
-- holds a band. No catalogue value. Nothing dropped or deleted, no table, no temporary object. Reverse of a row: security.course_entry_row_withdraw_v1.
-- Spend: none.
-- Replaces: security.entry_resolve_v1 (md5 bb543932) and security.entry_resolve_v3 (2a954a6d), one place each; security.admit_now_entry_clause_proofs_v1
--   (42f99268) and security.course_entry_clause_submit_v1 (b0d69db6), one place each
--   security.untether_op_version_v1, _cases_v1, _shape_v1, _reads_rows_v1, _field_v1 (one line each, whatever other families they hold)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2255-entry-course-own-rank-contract.spec.mjs
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.entry_resolve_v1(uuid,text)', 'bb5439321fa2f9c915ffdc59336f4255'),
      ('security.entry_resolve_v3(uuid,text)', '2a954a6d04182ef7235f9b408eafbc4d'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', '42f99268c23b7abb791f61d74977a1a9'),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'b0d69db6d5d14b296792c87dda8aefc8')) x(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.f::regprocedure) is distinct from r.m then
      raise exception 's2255 pre-flight: % is not the definition this change edits', r.f; end if;
  end loop;
  if to_regprocedure('security.untether_op_field_v1(text)') is null or to_regclass('pipeline.untether_op_answers') is null then
    raise exception 's2255 pre-flight: the store of signed answers (s2264, s2253) is not in place'; end if;
  if exists (select 1 from pipeline.reader_rule_keys where field = 'aer' and rule_key like 'course\_rank\_%') then
    raise exception 's2255 pre-flight: a course rank key is already registered'; end if;
  perform set_config('s2255.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'course_rank_patterns', 'Entry rank on course pages',
   'Regular expressions (case ignored) that match the words with which the university''s course page prints the minimum entry rank for the audience named in "Entry rank: audience". The first capture group is the rank itself. Write the words around the number, so that no other rank on the page can match. The whole match is kept as the quote. Set per university; with no value no rank is read.',
   'regex_list', null, 0, 'patterns', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 97, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_refuse_patterns', 'Entry rank: wording that refuses it',
   'Regular expressions (case ignored) that, close to a printed rank, show it is not the entry minimum: ranks of past offers, guaranteed entry, a guide only, one audience only. A course whose rank stands beside such wording is held. Set per university; with no value every course of the university is held.',
   'regex_list', null, 1, 'patterns', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 98, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_year_patterns', 'Entry rank: the page''s year',
   'Regular expressions (case ignored) that match the words with which a course page names the year it is for; the first capture group is the year. Where a value is set, the page must print the year asked for and no other in these words. Leave it unset where the pages name no year.',
   'regex_list', null, 0, 'patterns', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 99, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_audience', 'Entry rank: audience',
   'Who the entry rank wording speaks to: all (every applicant) or international. A rank printed for domestic applicants only is never used. Set per university; with no value every course of the university is held.',
   'enum', jsonb_build_array('all', 'international'), 0, 'choice', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 100, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)');

create or replace function security.untether_course_entry_rank_keys_v1(p_provider uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the operation's rule keys (op-course-entry-rank.ts KEYS) as the university holds them; null while one it needs has no value
  select jsonb_strip_nulls(jsonb_build_object('aer.course_rank_patterns', k.p, 'aer.course_rank_refuse_patterns', k.r, 'aer.course_rank_year_patterns', k.y,
                                              'aer.course_rank_audience', jsonb_build_array(k.a)))
    from (select security.reader_rule_v1(p_provider, 'aer', 'course_rank_patterns', null) p, security.reader_rule_v1(p_provider, 'aer', 'course_rank_refuse_patterns', null) r,
                 nullif(security.reader_rule_v1(p_provider, 'aer', 'course_rank_year_patterns', null), '[]'::jsonb) y, security.reader_rule_v1(p_provider, 'aer', 'course_rank_audience', null) a) k
   where jsonb_typeof(k.p) = 'array' and k.p <> '[]'::jsonb and jsonb_typeof(k.r) = 'array' and k.r <> '[]'::jsonb and k.a #>> '{}' in ('all', 'international')
$function$;
comment on function security.untether_course_entry_rank_keys_v1(uuid) is 'CF-247 s2255: the rule keys the operation course_entry_rank is asked with; null while one it needs has no value.';

create or replace function security.untether_course_entry_rank_ref_v1(p_keys jsonb, p_text text, p_input jsonb)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the stored page text, the course asked for and the rule keys
  select jsonb_build_object('kind', 'course_entry_rank', 'copy', encode(sha256(convert_to(p_text, 'UTF8')), 'hex'),
           'key', encode(sha256(convert_to(p_input ->> 'course', 'UTF8')), 'hex'), 'registration', encode(sha256(convert_to(p_input::text, 'UTF8')), 'hex'),
           'rules', encode(sha256(convert_to(p_keys::text, 'UTF8')), 'hex'))
   where p_text is not null and p_input is not null and p_keys is not null
$function$;
comment on function security.untether_course_entry_rank_ref_v1(jsonb, text, jsonb) is 'CF-247 s2255: the digests one course_entry_rank reading is proved on.';

create or replace function security.untether_course_entry_rank_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer as the proofs read it: a hold, or the rank with the place and words of its own span; an answer without that span gives null. It parses nothing
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then jsonb_build_object('hold', p_answer #> '{result,hold}') || jsonb_strip_nulls(jsonb_build_object('detail', p_answer #> '{result,detail}'))
    else (select jsonb_build_object('hold', null, 'rank', p_answer #> '{result,rank}', 'audience', p_answer #> '{result,audience}', 'start', (x ->> 'start')::int + 1,
                                    'length', (x ->> 'end')::int - (x ->> 'start')::int, 'quote', x -> 'text', 'places', p_answer #> '{result,places}',
                                    'page_years', p_answer #> '{result,page_years}', 'near_years', p_answer #> '{result,near_years}')
            from jsonb_array_elements(p_answer -> 'spans') x
           where x ->> 'id' = p_answer #>> '{result,span}' and strpos(x ->> 'text', p_answer #>> '{result,rank}') > 0 and (x ->> 'end')::int > (x ->> 'start')::int
             and jsonb_typeof(p_answer #> '{result,page_years}') = 'array' and jsonb_typeof(p_answer #> '{result,near_years}') = 'array') end
$function$;
comment on function security.untether_course_entry_rank_shape_v1(jsonb) is 'CF-247 s2255: a course_entry_rank answer with the place and words of its span; it parses and fills nothing.';

create or replace function security.course_rank_table_v1(p_course uuid)
returns table(band text, country_code text) language sql stable security definer set search_path to ''
as $function$
  -- the same university's own table for this course's level, as the resolver reads the level: each plain rank that keys it, with the country it answers;
  -- no row when it has no such table
  -- (each level label of the table is read once, not once a row)
  with c as materialized (select x.provider_id, array_remove(array[x.study_level_id] || array(
                            select l2.id from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.level_equivalents'), '[]'::jsonb)) p
                              join ref.study_levels l2 on l2.short_code = split_part(p, '=', 2) where split_part(p, '=', 1) = l.short_code), null) ids
                            from catalogue.courses x left join ref.study_levels l on l.id = x.study_level_id where x.id = p_course),
  m as materialized (select distinct t.study_level_id, t.level_label, t.benchmark_band, t.country_code from c join catalogue.provider_entry_matrix t on t.provider_id = c.provider_id and t.status = 'active' and t.course_id is null
                      where t.matrix_kind in ('band_ladder', 'rank_band') and coalesce(t.audience, 'international') in ('international', 'all') and t.benchmark_band ~ '^[0-9]{1,2}(\.[0-9]{1,2})?$'),
  lv as materialized (select z.level_label, security.entry_label_levels_v1(z.level_label) ids from (select distinct m.level_label from m) z)
  select distinct m.benchmark_band, m.country_code from c cross join m join lv on lv.level_label is not distinct from m.level_label where m.study_level_id = any (c.ids) or lv.ids && c.ids
$function$;
comment on function security.course_rank_table_v1(uuid) is 'CF-247 s2255: the ranks that key the same university''s own entry table for a course''s level, with the countries they answer.';

create or replace function security.course_rank_page_v1(p_provider uuid, p_course uuid, p_keys jsonb)
returns table(evidence_id uuid, source_url text, content_hash text, storage_path text, valid_to timestamptz, job_id uuid, printed text, input jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- one course's bound copy, the newest complete page text read on its bytes, and what the container is asked about it. Used by the list of readings to ask
  -- for and by the proofs, so the two can never differ
  select g.evidence_id, e.source_url, e.content_hash, e.storage_path, e.valid_to::timestamptz, t.job_id, t.printed, q.input, security.untether_course_entry_rank_ref_v1(p_keys, t.printed, q.input)
    from (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = p_course and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
    join pipeline.evidence_artifacts e on e.id = g.evidence_id
    left join lateral (select r.job_id, r.output ->> 'text' printed from pipeline.reader_job_results r
                        where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                          and security.page_text_complete_v1(e.id, e.content_hash)
                        order by r.recorded_at desc, r.job_id limit 1) t on nullif(t.printed, '') is not null
    cross join (select jsonb_build_object('course', p_course, 'width', coalesce((regexp_match(pg_get_constraintdef(k.oid), 'length\(quote\) <= ([0-9]+)'))[1]::int, 0)) input
                  from pg_constraint k where k.conrelid = 'catalogue.course_entry_requirements'::regclass and k.conname = 'course_entry_requirements_quote_check') q
$function$;
comment on function security.course_rank_page_v1(uuid, uuid, jsonb) is 'CF-247 s2255: one course''s bound copy with its complete page text and the question the reader container is asked about it.';

create or replace function security.untether_course_entry_rank_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every active course of the university that has a page text, and for whose level its own table is keyed by a rank; intake_id holds the course (the
  -- lists' shared column). today is null: the database has no reading of its own
  with k as materialized (select security.untether_course_entry_rank_keys_v1(p_provider) keys)
  select pg.evidence_id, c.id, pg.printed, k.keys, pg.input, pg.ref, null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active' and exists (select 1 from security.course_rank_table_v1(c.id))
    cross join lateral security.course_rank_page_v1(p_provider, c.id, k.keys) pg
   where pg.printed is not null and security.provider_page_host_v1(p_provider, pg.source_url) = 'own'
$function$;
comment on function security.untether_course_entry_rank_requests_v1(uuid) is 'CF-247 s2255: every course_entry_rank reading of one university. Reads only.';

create or replace function security.admit_now_course_rank_proofs_v1(p_courses uuid[], p_year integer)
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, quote_length integer, quote text, printed_rank text, band text, audience text, reason text, detail jsonb)
language plpgsql
stable
set search_path = ''
as $p$
declare r record; pg record; v_ident jsonb; v_loc jsonb; v_reason text; v_keys jsonb; v_bands text[]; v_live text[]; v_back jsonb; v_aud jsonb; v_build text := security.reader_build_intended_v1() ->> 'build';
begin
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses c on c.id = x.id
     order by c.provider_id, x.id
  loop
    v_loc := null; v_ident := null; v_bands := null; v_live := null; v_back := null; v_aud := null; pg := null;
    v_keys := security.untether_course_entry_rank_keys_v1(r.pid);
    select z.* into pg from security.course_rank_page_v1(r.pid, r.id, v_keys) z;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when v_keys is null then 'RANK_RULES_NOT_SET'
      when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = r.id or m.entity = 'provider' and m.entity_id = r.pid) and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when pg.evidence_id is null then 'NO_BOUND_PAGE'
      when pg.storage_path is null or coalesce(pg.content_hash, '') !~ '^[0-9a-f]{64}$' or (pg.valid_to is not null and pg.valid_to <= now()) then 'COPY_NOT_OPEN'
      when security.provider_page_host_v1(r.pid, pg.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
      when security.d74_domestic_course_url_v2(r.pid, pg.source_url) then 'DOMESTIC_VIEW_SELECTED'
      -- a year in the page's own address, as a whole part of it, is the year the page is for
      when exists (select 1 from regexp_split_to_table(split_part(split_part(pg.source_url, '#', 1), '?', 1), '/') s where s ~ '^(19|20)[0-9]{2}$' and s::int is distinct from p_year) then 'ADDRESS_OF_ANOTHER_YEAR'
      when pg.printed is null then 'PAGE_TEXT_NOT_READ'
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, pg.evidence_id) i;
      if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; end if;
    end if;
    if v_reason is null then
      -- the rank answers international students, so the page must be theirs: the newest fields reading of this copy's own bytes says so, and the page does
      -- not say that the course is closed to them (the university's own not_offered wording, all.audience_patterns); a page that cannot be checked is held
      if (select x.output->'international_view' from pipeline.reader_job_results x where x.evidence_id = pg.evidence_id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = pg.content_hash
           order by x.recorded_at desc limit 1) is distinct from 'true'::jsonb then v_reason := 'INTERNATIONAL_VIEW_NOT_PROVED';
      else
        v_aud := security.page_audience_outcome_v1(r.pid, pg.evidence_id);
        if v_aud is not null then v_reason := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); end if;
      end if;
    end if;
    if v_reason is null then
      -- the container's signed reading of exactly this text, course and rule keys, on the confirmed reader build. There is no other reading
      select security.untether_course_entry_rank_shape_v1(a.answer) into v_loc from pipeline.untether_op_answers a
       where a.operation = 'course_entry_rank' and a.copy_digest = pg.ref ->> 'copy' and a.registration = pg.ref ->> 'registration' and a.rule_set_version = pg.ref ->> 'rules' and a.reader_build = v_build;
      v_reason := case
        when v_loc is null then 'NO_SIGNED_READING'
        when v_loc->>'hold' is not null then v_loc->>'hold'
        when substr(pg.printed, (v_loc->>'start')::int, (v_loc->>'length')::int) is distinct from v_loc->>'quote' or length(v_loc->>'quote') > (pg.input->>'width')::int
             or coalesce(v_loc->>'rank', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' or v_loc->'audience' is distinct from v_keys #> '{aer.course_rank_audience,0}' then 'SIGNED_READING_NOT_ON_COPY'
        when v_loc->'page_years' <> '[]'::jsonb and v_loc->'page_years' is distinct from jsonb_build_array(p_year) then 'PAGE_OF_ANOTHER_YEAR'
        when exists (select 1 from jsonb_array_elements(v_loc->'near_years') y where y is distinct from to_jsonb(p_year)) then 'RANK_OF_ANOTHER_YEAR' end;
    end if;
    if v_reason is null then
      -- the same university's own table at exactly this rank; the band is kept as the table writes it
      select array_agg(distinct b.band) into v_bands from security.course_rank_table_v1(r.id) b where b.band::numeric = (v_loc->>'rank')::numeric;
      if coalesce(cardinality(v_bands), 0) <> 1 then v_reason := 'RANK_NOT_ON_OWN_TABLE';
      else
        select array_agg(distinct q.benchmark_band) into v_live from catalogue.course_entry_requirements q
         where q.course_id = r.id and q.status = 'active' and q.benchmark_band is not null and q.audience in ('international', 'all');
        -- a rank taken back stays out, on this copy and on any other: it comes back only by the restore route, which is a decision with its own receipt.
        -- Another rank printed later is another reading and is judged on its own
        select jsonb_agg(q.id order by q.updated_at desc) into v_back from catalogue.course_entry_requirements q
         where q.course_id = r.id and q.status <> 'active' and q.provenance->>'contract' = 's2255' and q.benchmark_band = v_bands[1];
        v_reason := case when v_live = v_bands then 'BAND_ALREADY_LIVE' when v_live is not null then 'ANOTHER_BAND_LIVE' when v_back is not null then 'RANK_WITHDRAWN_BEFORE' else 'ROW_VERIFIED' end;
      end if;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := pg.evidence_id; job_id := pg.job_id; url := pg.source_url;
    start_at := (v_loc->>'start')::int; quote_length := (v_loc->>'length')::int; quote := v_loc->>'quote'; printed_rank := v_loc->>'rank'; band := case when cardinality(v_bands) = 1 then v_bands[1] end;
    audience := v_loc->>'audience'; reason := v_reason;
    detail := case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident when v_aud is not null then v_aud when v_reason = 'ANOTHER_BAND_LIVE' then jsonb_build_object('live', to_jsonb(v_live)) when v_reason = 'RANK_WITHDRAWN_BEFORE' then jsonb_build_object('withdrawn_rows', v_back)
                   when v_loc is not null then (v_loc - 'quote') || jsonb_build_object('answer', pg.ref || jsonb_build_object('operation', 'course_entry_rank', 'reader_build', v_build)) end;
    return next;
  end loop;
end $p$;

create or replace function security.admit_now_course_rank_v1(p_courses uuid[], p_year integer, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $w$
-- CF-247 s2255: the entry rank of each named course's own page, one row a course, live when proven; every other course is answered with its reason
declare
  item record; again record; v_feed jsonb; v_seen jsonb; v_name text; v_row jsonb; v_event bigint; v_disp text; v_msg text; v_id uuid; v_rows jsonb := '[]'; v_counts jsonb := '{}'; v_done uuid[] := '{}'; v_pub jsonb; v_cc text; v_ans jsonb;
  v_max int := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int); v_t0 timestamptz := clock_timestamp();
  v_now int := extract(year from now() at time zone 'Australia/Melbourne')::int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then
    raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023';
  end if;
  if p_year is null or p_year < v_now or p_year > v_now + greatest(0, security.pipeline_num_v1('lookups.intake_years_ahead', 0)::int) then
    raise exception 'INVALID_INPUT: name the intake year the pages are read for, from this year to lookups.intake_years_ahead' using errcode = '22023';
  end if;
  for item in select * from security.admit_now_course_rank_proofs_v1(p_courses, p_year) loop
    v_disp := item.reason; v_msg := null; v_id := null; v_event := null;
    -- reading both feeds back for every country takes seconds a course: a call takes no new course after this time; the rest are named for the next call
    if v_disp = 'ROW_VERIFIED' and clock_timestamp() - v_t0 > interval '60 seconds' then v_disp := 'NOT_REACHED'; end if;  -- fixed: inside the callers' own time-out
    if v_disp = 'ROW_VERIFIED' then
      begin
        -- one writer a course: every check is made again behind the lock (locks, copy, signed reading, table, live and withdrawn rows)
        perform pg_advisory_xact_lock(hashtextextended('course_rank:' || item.course_id::text, 0));
        select * into again from security.admit_now_course_rank_proofs_v1(array[item.course_id], p_year);
        if again is distinct from item then v_disp := case when again.reason = 'ROW_VERIFIED' then 'CHANGED_WHILE_WRITING' else again.reason end; end if;
        if v_disp = 'ROW_VERIFIED' then
        insert into catalogue.course_entry_requirements as x (course_id, kind, audience, country_id, description, benchmark_band, quote, source_url, evidence_id, as_at, status, provenance)
        select item.course_id, 'other', item.audience, null, item.quote, item.band, item.quote, item.url, item.evidence_id, coalesce(e.captured_at::date, current_date), 'active',
               jsonb_build_object('route', 'security.admit_now_course_rank_v1', 'contract', 's2255', 'field', 'entry_requirements', 'basis', 'bound_copy', 'reading', item.job_id,
                                  'start', item.start_at, 'length', item.quote_length, 'printed_rank', item.printed_rank, 'year', p_year, 'signed_reading', item.detail->'answer', 'reason', btrim(p_reason))
          from pipeline.evidence_artifacts e
         where e.id = item.evidence_id
           and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = item.course_id and q.status = 'active' and q.benchmark_band is not null
                              and q.audience in ('international', 'all'))
        returning to_jsonb(x) into v_row;
        end if;
        if v_disp <> 'ROW_VERIFIED' then null;  -- held behind the lock, by its reason
        elsif v_row is null then v_disp := 'NOT_WRITTEN';  -- the write fence holds the course for another owner, or a band went live meanwhile
        else
          v_id := (v_row->>'id')::uuid;
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'course_rank_admit', v_id::text,
                  jsonb_build_object('contract', 'admit_now_course_rank_v1', 'table', 'catalogue.course_entry_requirements', 'row_id', v_id, 'course_id', item.course_id,
                                     'after', v_row, 'reason', btrim(p_reason), 'evidence_id', item.evidence_id, 'basis', 'bound_copy', 'reading', item.job_id, 'year', p_year,
                                     'reverse', 'security.course_entry_row_withdraw_v1(array[<row id>], <reason>, <actor>, <evidence id>, <approved ref>)',
                                     'decision', 'COORD-S1 releases 365 §6 and 443 §1 (Entry-CourseOwnAtar)'),
                  auth.uid())
          returning id into v_event;
          -- read back inside this course's own write, for every country its table answers at this rank: the resolver, then what the website and the Zoho feed
          -- serve that country's student, row by row (qualification, mark, band). No answer, an error, or another answer undoes this course's row and receipt
          v_seen := '{}';
          for v_cc in select t.country_code from security.course_rank_table_v1(item.course_id) t where t.band = item.band and t.country_code is not null order by 1 loop
            v_ans := security.entry_resolve_v3(item.course_id, v_cc);
            -- the table answers at this band, or an earlier step already did (the course's own override, or its own row for the country)
            if not (v_ans->>'rule' = 'band_ladder' and v_ans->>'band' = item.band or v_ans->>'rule' = 'course_country_row'
                    or v_ans->>'rule' = 'course_override' and security.entry_resolve_v1(item.course_id, v_cc)->>'step' = '1') then
              raise exception 'arank:NOT_ANSWERED_FROM_TABLE: country %, the resolver says % %', v_cc, v_ans->>'rule', v_ans->>'band';
            end if;
            foreach v_name in array array['website', 'zoho'] loop
              begin
                select case v_name when 'website' then public.website_v3_course(c.stable_key, v_cc) else public.zoho_v3_course(c.stable_key, v_cc) end into v_feed from catalogue.courses c where c.id = item.course_id;
              exception when others then v_feed := null;
              end;
              if v_feed is null or v_feed ? 'error' or jsonb_typeof(v_feed #> '{item,entry,resolution,rows}') is distinct from 'array' then
                raise exception 'arank:FEED_NO_ANSWER: the % feed, country %', v_name, v_cc;
              elsif (v_feed #>> '{item,entry,resolution,rule}', v_feed #>> '{item,entry,resolution,band}') is distinct from (v_ans->>'rule', v_ans->>'band')
                 or (select jsonb_agg(jsonb_build_array(z->'qualification', z->'min_grade', z->'band') order by o) from jsonb_array_elements(v_feed #> '{item,entry,resolution,rows}') with ordinality t(z, o))
                    is distinct from (select jsonb_agg(jsonb_build_array(z->'qualification', z->'min_grade', z->'band') order by o) from jsonb_array_elements(v_ans->'rows') with ordinality t(z, o)) then
                raise exception 'arank:FEED_ANSWERS_OTHERWISE: the % feed, country %', v_name, v_cc;
              end if;
            end loop;
            v_seen := v_seen || jsonb_build_object(v_cc, v_ans->>'rule');
          end loop;
          if v_seen = '{}'::jsonb then raise exception 'arank:NOT_ANSWERED_FROM_TABLE: no country'; end if;
          v_disp := 'ADMITTED'; v_done := v_done || item.course_id;
        end if;
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := case when v_msg like 'arank:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_id := null; v_event := null;  -- this course's row and receipt are undone
      end;
      v_row := null;
    end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    v_rows := v_rows || jsonb_build_object('course_id', item.course_id, 'provider_id', item.provider_id, 'outcome', v_disp, 'evidence_id', item.evidence_id, 'reading', item.job_id,
                                           'printed_rank', item.printed_rank, 'band', item.band, 'audience', item.audience, 'row_id', v_id, 'receipt_id', v_event,
                                           'answers', case when v_disp = 'ADMITTED' then v_seen end,
                                           'detail', case when v_msg is not null then to_jsonb(left(v_msg, 300)) else item.detail end);  -- fixed: display width of a refusal message
  end loop;
  if cardinality(v_done) > 0 then v_pub := security.gdam_publish_v1(v_done, 'courses', 'entry'); end if;
  return jsonb_build_object('route', 'security.admit_now_course_rank_v1', 'year', p_year, 'counts', v_counts, 'admitted', cardinality(v_done), 'rows', v_rows, 'publish', v_pub);
end $w$;

-- the live definitions, one exact place each
do $edit$
declare r record; v_def text;
begin
  for r in select * from (values
      ('security.entry_resolve_v1(uuid,text)', $a$m.matrix_kind = 'band_ladder' and m.benchmark_band = v_band$a$, $b$m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = v_band$b$),
      ('security.entry_resolve_v3(uuid,text)', $a$m.matrix_kind = 'band_ladder' and m.benchmark_band = v_band$a$, $b$m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = v_band$b$),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', $a$where q.course_id = r.id and q.status = 'active'
                      and security.entry_audience_meets_v1(q.audience, v_aud)$a$, $b$where q.course_id = r.id and q.status = 'active'
                      and security.entry_audience_meets_v1(q.audience, v_aud) and q.provenance->>'contract' is distinct from 's2255'$b$),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$v_aud) meets) m
   where q.course_id = c.id and q.status = 'active';$a$, $b$v_aud) meets) m
   where q.course_id = c.id and q.status = 'active' and q.provenance->>'contract' is distinct from 's2255';  -- CF-247 s2255: a stored entry rank is no requirement of its own$b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2255: the place in % is not found exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $edit$;

-- one line in each list by operation; each place is found exactly once, whatever other families were added
do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_entry_rank' then 1 when $b$),
    ('security.untether_op_field_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_entry_rank' then 'aer' when $b$),
    ('security.untether_op_cases_v1(text,uuid)', $a$  case p_operation
$a$, $b$  case p_operation
    when 'course_entry_rank' then return query select * from security.untether_course_entry_rank_requests_v1(p_provider);
$b$),
    ('security.untether_op_shape_v1(text,jsonb)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_entry_rank' then security.untether_course_entry_rank_shape_v1(p_answer)
                          when $b$),
    ('security.untether_op_reads_rows_v1(text,jsonb)', $a$select coalesce(case p_operation when $a$, $b$select coalesce(case p_operation when 'course_entry_rank' then p_reading ->> 'rank' is not null
                                   when $b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2255: % does not hold the place to change exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $lists$;

revoke all on function security.untether_course_entry_rank_keys_v1(uuid) from public, anon, authenticated;
revoke all on function security.untether_course_entry_rank_ref_v1(jsonb, text, jsonb) from public, anon, authenticated;
revoke all on function security.untether_course_entry_rank_shape_v1(jsonb) from public, anon, authenticated;
revoke all on function security.untether_course_entry_rank_requests_v1(uuid) from public, anon, authenticated;
revoke all on function security.course_rank_page_v1(uuid, uuid, jsonb) from public, anon, authenticated;
revoke all on function security.course_rank_table_v1(uuid) from public, anon, authenticated;
revoke all on function security.admit_now_course_rank_proofs_v1(uuid[], integer) from public, anon, authenticated;
revoke all on function security.admit_now_course_rank_v1(uuid[], integer, text) from public, anon, authenticated;
grant execute on function security.admit_now_course_rank_v1(uuid[], integer, text) to service_role;
comment on function security.admit_now_course_rank_v1(uuid[], integer, text) is 'CF-247 s2255 Entry-CourseOwnAtar: stores the entry rank a course''s own page prints as its benchmark band, so that the same university''s own table can answer; held by name when not proven.';

do $post$
declare r record;
begin
  for r in select * from (values
      ('security.entry_resolve_v1(uuid,text)', 'e3af7ad995d5865a4f753ff9f0f38488'),
      ('security.entry_resolve_v3(uuid,text)', '3b36503f2534becdeeabec01465bc7d3'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', '6322ea6e8bccbe4676c7f97516b2e8b1'),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'f32e524c07bf0b067875cfe485d3e81d')) x(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.f::regprocedure) is distinct from r.m then raise exception 's2255 read-back: % is not the definition written', r.f; end if;
  end loop;
  if (select count(*) from pipeline.reader_rule_keys where field = 'aer' and rule_key like 'course\_rank\_%' and shown) <> 4
     or exists (select 1 from pipeline.reader_rules where field = 'aer' and rule_key like 'course\_rank\_%') then
    raise exception 's2255 read-back: the four keys are not registered as written, or one holds a value'; end if;
  if security.untether_op_version_v1('course_entry_rank') is distinct from 1 or security.untether_op_field_v1('course_entry_rank') is distinct from 'aer' or security.untether_op_version_v1('term_date_join') is distinct from 1 then
    raise exception 's2255 read-back: the lists do not name this operation beside the others'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2255.cron') then raise exception 's2255 read-back: the active jobs changed'; end if;
end $post$;

-- part: 20261217230613_cf247_s2256_entry_clause_in_container.sql
-- CF-247 s2256 EntryClause-ReadInContainer (COORD-S1 release 447 §1 of 29 Dec 2026, under MANDATE-V743 section 2 rule 3; author lane S1-Build-2; the
-- database and one reader container operation; no screen, no frozen API, no job, no setting).
--   The entry clause route (s2226, live; no value was written by it) found the clause of a course page inside the database, by
--   security.entry_clause_locate_v1. Pages are read in the reader container. The change:
--   1. the container operation entry_clause reads the page text, headings and links the shared reader stored, by the same three rule keys, on the route of
--      s2264 (ondemand-reader-callback, action ops_read; the signed answer is stored once). It is that function line for line: the same holds, place and words.
--   2. security.admit_now_entry_clause_proofs_v1 takes the stored signed answer of the confirmed reader build for exactly this text, course and rule rows and
--      checks that its clause stands at its place. No signed answer: NO_SIGNED_READING. There is no database reading to fall back on, and no pointer.
--      Every other check, its order, the writer, the receipt and the reverse are unchanged.
--   3. one line in each list of operations of s2267, and the rule field of s2253.
-- No catalogue value. Nothing dropped or deleted, no table, no temporary object. Consumer API: untouched (G3). Spend: none.
-- Replaces: security.admit_now_entry_clause_proofs_v1 (md5 6322ea6e), by exact replacements, each found once; security.untether_op_version_v1, _field_v1, _cases_v1,
--   _shape_v1, _reads_rows_v1 (one line each)
-- Retires: security.entry_clause_locate_v1 (no caller is left; it stays in place, and the rolled-back test compares with it)
-- Guards: tests/uat/cf-247-s2256-entry-clause-in-container-contract.spec.mjs
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from '6322ea6e8bccbe4676c7f97516b2e8b1' then
    raise exception 's2256 pre-flight: security.admit_now_entry_clause_proofs_v1 is not the definition this change edits (s2255)'; end if;
  if security.untether_op_version_v1('course_entry_rank') is distinct from 1 then raise exception 's2256 pre-flight: the lists of s2255 are not in place'; end if;
end $pre$;

create or replace function security.untether_entry_clause_keys_v1(p_provider uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the operation's rule keys (op-entry-clause.ts KEYS) as the university holds them; null while one has no value (a gap, never a pass)
  select jsonb_build_object('aer.heading_sections', k.s, 'aer.clause_fee_line_patterns', k.f, 'aer.clause_footnote_mark_patterns', k.m)
    from (select security.reader_rule_v1(p_provider, 'aer', 'heading_sections', null) s, security.reader_rule_v1(p_provider, 'aer', 'clause_fee_line_patterns', null) f,
                 security.reader_rule_v1(p_provider, 'aer', 'clause_footnote_mark_patterns', null) m) k
   where jsonb_typeof(k.s) = 'array' and jsonb_typeof(k.f) = 'array' and jsonb_typeof(k.m) = 'array'
     and exists (select 1 from jsonb_array_elements_text(k.f) x where btrim(x) <> '') and exists (select 1 from jsonb_array_elements_text(k.m) x where btrim(x) <> '')
$function$;
comment on function security.untether_entry_clause_keys_v1(uuid) is 'CF-247 s2256: the rule keys the operation entry_clause is asked with; null while one has no value.';

create or replace function security.untether_entry_clause_input_v1(p_course uuid, p_output jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- what the container is asked: the course, and the headings and link texts its own page text reading stored beside the text, as they stand
  select jsonb_build_object('course', p_course,
           'headings', (select coalesce(jsonb_agg(x -> 'text' order by o), '[]'::jsonb) from jsonb_array_elements(case when jsonb_typeof(p_output -> 'headings') = 'array' then p_output -> 'headings' else '[]'::jsonb end) with ordinality t(x, o)
                         where jsonb_typeof(x -> 'text') = 'string'),
           'links', (select coalesce(jsonb_agg(x -> 'text' order by o), '[]'::jsonb) from jsonb_array_elements(case when jsonb_typeof(p_output -> 'links') = 'array' then p_output -> 'links' else '[]'::jsonb end) with ordinality t(x, o)
                      where jsonb_typeof(x -> 'text') = 'string'))
$function$;
comment on function security.untether_entry_clause_input_v1(uuid, jsonb) is 'CF-247 s2256: the question of one entry_clause reading, from a stored page text reading.';

create or replace function security.untether_entry_clause_ref_v1(p_keys jsonb, p_text text, p_input jsonb)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the stored page text, the course with the page's headings and links, and the rule keys
  select jsonb_build_object('kind', 'entry_clause', 'copy', encode(sha256(convert_to(p_text, 'UTF8')), 'hex'),
           'key', encode(sha256(convert_to(p_input ->> 'course', 'UTF8')), 'hex'), 'registration', encode(sha256(convert_to(p_input::text, 'UTF8')), 'hex'),
           'rules', encode(sha256(convert_to(p_keys::text, 'UTF8')), 'hex'))
   where p_text is not null and p_input is not null and p_keys is not null
$function$;
comment on function security.untether_entry_clause_ref_v1(jsonb, text, jsonb) is 'CF-247 s2256: the digests one entry_clause reading is proved on.';

create or replace function security.untether_entry_clause_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer in the shape the proofs read before: the reason to hold with its detail, or the clause with its place; an answer without its span gives null
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then
      jsonb_build_object('reason', p_answer #> '{result,hold}') || case when jsonb_typeof(p_answer #> '{result,detail}') = 'object' then p_answer #> '{result,detail}' else '{}'::jsonb end
    else (select jsonb_build_object('reason', 'CLAUSE_FOUND', 'start', (x ->> 'start')::int + 1, 'length', (x ->> 'end')::int - (x ->> 'start')::int, 'clause', x -> 'text',
                                    'lines', p_answer #> '{result,lines}', 'closed_by', p_answer #> '{result,closed_by}', 'start_line', p_answer #> '{result,start_line}', 'starts', p_answer #> '{result,starts}')
            from jsonb_array_elements(p_answer -> 'spans') x
           where x ->> 'id' = p_answer #>> '{result,span}' and btrim(coalesce(x ->> 'text', '')) <> '' and (x ->> 'end')::int > (x ->> 'start')::int) end
$function$;
comment on function security.untether_entry_clause_shape_v1(jsonb) is 'CF-247 s2256: an entry_clause answer in the shape the proofs read; it parses and fills nothing.';

create or replace function security.untether_entry_clause_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every active course of the university whose entry requirements are still open to the clause writer and whose bound copy has a complete page text;
  -- intake_id holds the course (the lists' shared column). today is null: the database has no reading of its own
  with k as materialized (select security.untether_entry_clause_keys_v1(p_provider) keys)
  select g.evidence_id, c.id, t.output ->> 'text', k.keys, q.input, security.untether_entry_clause_ref_v1(k.keys, t.output ->> 'text', q.input), null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active'
    cross join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = c.id and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
    join pipeline.evidence_artifacts e on e.id = g.evidence_id
    cross join lateral (select r.output from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                         order by r.recorded_at desc, r.job_id limit 1) t
    cross join lateral (select security.untether_entry_clause_input_v1(c.id, t.output) input) q
   where coalesce(t.output ->> 'text', '') <> '' and security.page_text_complete_v1(e.id, e.content_hash) and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
     and not exists (select 1 from catalogue.course_entry_requirements q2 where q2.course_id = c.id and q2.status = 'active' and security.entry_audience_meets_v1(q2.audience, 'international')
                        and q2.provenance ->> 'contract' is distinct from 's2255')
$function$;
comment on function security.untether_entry_clause_requests_v1(uuid) is 'CF-247 s2256: every entry_clause reading of one university the clause writer can still use. Reads only.';

-- the proofs, each place found exactly once
do $edit$
declare v_def text := pg_get_functiondef('security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure); r record;
begin
  for r in select * from (values
    (1, $a$        v_fee jsonb;  -- CF-247 s2237
$a$, $b$        v_fee jsonb;  -- CF-247 s2237
        v_keys jsonb; v_ref jsonb; v_build text := security.reader_build_intended_v1() ->> 'build';  -- CF-247 s2256
$b$),
    (2, $a$      else
        -- the locator takes "label=pattern" entries (the fee reader's form); each pattern of this key is passed under one label
        v_fee := (select jsonb_agg('fee_line=' || x) from jsonb_array_elements_text(v_fee) x where btrim(x) <> '');
$a$, $b$$b$),
    (3, $a$      v_loc := security.entry_clause_locate_v1(v_out->>'text', v_out->'headings', v_out->'links',
                                               security.aer_heading_section_mapping_v1(security.reader_rule_v1(r.pid, 'aer', 'heading_sections', null)),
                                               v_fee,
                                               security.reader_rule_v1(r.pid, 'aer', 'clause_footnote_mark_patterns', null));
      v_reason := case when v_loc->>'reason' = 'CLAUSE_FOUND' then 'ROW_VERIFIED' else v_loc->>'reason' end;
$a$, $b$      -- CF-247 s2256 (release 447 §1): the container's signed reading of exactly this text, course and rule rows, on the confirmed reader build; the
      -- database reads no page and has no other reading. Its clause must stand at its place in the stored text
      v_keys := security.untether_entry_clause_keys_v1(r.pid);
      v_ref := security.untether_entry_clause_ref_v1(v_keys, v_out->>'text', security.untether_entry_clause_input_v1(r.rid, v_out));
      select security.untether_entry_clause_shape_v1(a.answer) into v_loc from pipeline.untether_op_answers a
       where a.operation = 'entry_clause' and a.copy_digest = v_ref->>'copy' and a.registration = v_ref->>'registration' and a.rule_set_version = v_ref->>'rules' and a.reader_build = v_build;
      v_reason := case
        when jsonb_typeof(security.reader_rule_v1(r.pid, 'aer', 'heading_sections', null)) is distinct from 'array' then 'NO_ENTRY_SECTION_RULE'
        when v_keys is null then 'FOOTNOTE_RULE_NOT_SET'
        when v_loc is null then 'NO_SIGNED_READING'
        when v_loc->>'reason' is distinct from 'CLAUSE_FOUND' then v_loc->>'reason'
        when substr(v_out->>'text', (v_loc->>'start')::int, (v_loc->>'length')::int) is distinct from v_loc->>'clause' then 'SIGNED_READING_NOT_ON_COPY'
        else 'ROW_VERIFIED' end;
$b$)) x(o, a, b) order by o loop
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2256: place % is not found exactly once', r.o; end if;
    v_def := replace(v_def, r.a, r.b);
  end loop;
  execute v_def;
end $edit$;

do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'entry_clause' then 1 when $b$),
    ('security.untether_op_field_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'entry_clause' then 'aer' when $b$),
    ('security.untether_op_cases_v1(text,uuid)', $a$  case p_operation
$a$, $b$  case p_operation
    when 'entry_clause' then return query select * from security.untether_entry_clause_requests_v1(p_provider);
$b$),
    ('security.untether_op_shape_v1(text,jsonb)', $a$select case p_operation when $a$, $b$select case p_operation when 'entry_clause' then security.untether_entry_clause_shape_v1(p_answer)
                          when $b$),
    ('security.untether_op_reads_rows_v1(text,jsonb)', $a$select coalesce(case p_operation when $a$, $b$select coalesce(case p_operation when 'entry_clause' then p_reading ->> 'clause' is not null
                                   when $b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2256: % does not hold the place to change exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $lists$;

revoke all on function security.untether_entry_clause_keys_v1(uuid) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_input_v1(uuid, jsonb) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_ref_v1(jsonb, text, jsonb) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_shape_v1(jsonb) from public, anon, authenticated;
revoke all on function security.untether_entry_clause_requests_v1(uuid) from public, anon, authenticated;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from 'dbee42b9c950b533a09e102dc5c45b1b' then
    raise exception 's2256 read-back: security.admit_now_entry_clause_proofs_v1 is not the definition of this change'; end if;
  if security.untether_op_version_v1('entry_clause') is distinct from 1 or security.untether_op_field_v1('entry_clause') is distinct from 'aer' or security.untether_op_version_v1('course_entry_rank') is distinct from 1 then
    raise exception 's2256 read-back: the lists do not name this operation beside the others'; end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.proname <> 'entry_clause_locate_v1' and p.prosrc ~ 'entry_clause_locate_v1\s*\(' and n.nspname in ('security', 'public', 'pipeline')) then
    raise exception 's2256 read-back: a function still reads a page clause in the database'; end if;
end $post$;
