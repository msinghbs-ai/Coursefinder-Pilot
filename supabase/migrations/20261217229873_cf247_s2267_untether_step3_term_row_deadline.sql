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
