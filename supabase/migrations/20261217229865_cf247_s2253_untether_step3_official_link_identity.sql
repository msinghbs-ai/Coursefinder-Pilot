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
