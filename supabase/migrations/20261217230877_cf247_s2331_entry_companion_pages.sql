-- CF-247 s2331 Entry-CompanionPages (COORD-S1 release 546; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, address, course or phrase is written
-- here; which pages are companions is the university's own rule aer.companion_pages, the same meaning as fees, intakes and english companion_pages.
--   Some universities print a course's entry requirement on a second page of the course, not on the page the course is bound to. Today the entry clause is looked for on the bound copy and on copies
--   filed under the course only, so such a clause is never found; binding the second page instead would lose the fee and the starts.
--   (1) rule key aer.companion_pages: address patterns, set for each university through the governed route. No row: everything answers as before.
--   (2) security.entry_companion_basis_v1(university, course, copy): a companion page is proved by its heading, never by a register code printed on it: such pages list the codes of related programmes. The
--       page's own heading is the exact course name; every programme code in its title line stands on the course's bound page; and the name is that of one active course, or such a code is there.
--   (3) security.entry_companion_copies_v1(university, course): the newest open copy of each address the patterns match, filed under the university, whose heading names the course. The list of a university is
--       worked out once in a transaction and kept there; it only names copies to look at.
--   (4) security.entry_clause_copies_v1 offers them after the copies it offers today, so the reader's queue, the proofs and the writer see them with no change of their own. Each copy is still judged by
--       security.entry_clause_copy_outcome_v1: own host, not a domestic view, not closed to international students, the international view proved, a signed clause on the confirmed build; for a companion page
--       (2) takes the place of the identity by printed codes. The bound page must still be readable and its own; another clause on another copy still holds the course. No page is bound or rebound.
--   (5) security.course_entry_clause_submit_v1 proves a companion page by (2) as well, and by nothing else; the row says so (basis companion_<basis>).
-- Course entry ranks (security.course_rank_copies_v1), fees, starts and English are untouched. Consumer API: untouched (G3). Nothing dropped or deleted. No job. No rule row, only the key. No temporary objects.
-- Spend: none.
-- Replaces: security.entry_clause_copies_v1 (md5 e89135bc); security.entry_clause_copy_outcome_v1 and security.course_entry_clause_submit_v1 (one exact replacement each, found once in the live definition;
--   the first is also changed by s2328, so its text is checked at the place and not as a whole)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2331-entry-companion-pages-contract.spec.mjs; rolled-back database test supabase/tests/s2331_entry_companion_pages.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.entry_clause_copies_v1(uuid,uuid,jsonb)', 'e89135bc30f469dd9cb6b6ec8895b9bd'),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'ac34e51079c9571df2bd36523640846a'),
      ('security.course_rank_copies_v1(uuid,uuid,jsonb)', '85b9c5a34f5f47c82f02c1f9e709c5ca')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2331 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'companion_pages') then raise exception 's2331 pre-flight: the rule key already exists'; end if;
  perform set_config('s2331.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'companion_pages', 'Companion pages that may carry a course''s entry requirement',
   'Per university: patterns for the addresses of its own companion pages (for example the international entry requirements page of a course) whose stored copy may carry the course''s entry requirement, when the copy proves that one course, shows the international view, and the course keeps its bound page and its active official link. No row: only the bound course page and the copies filed under the course.',
   'regex_list', null, 1, 'patterns', 'security.entry_companion_copies_v1 (entry clause, s2331)', true, 94, 'CF-247 s2331 (COORD-S1 release 546)');

create function security.entry_companion_names_v1(p_output jsonb)
returns text[]
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2331: the names a page gives itself: its level-1 headings, as the comparison keys of course names
  select coalesce(array_agg(distinct k.key), '{}') from jsonb_array_elements(case when jsonb_typeof(p_output->'headings') = 'array' then p_output->'headings' else '[]'::jsonb end) h
    cross join lateral (select security.course_identity_title_key_v1(h->>'text') key) k
   where (h->>'level')::integer = 1 and length(k.key) >= 6  -- fixed: the shortest name the identity steps compare
$function$;
comment on function security.entry_companion_names_v1(jsonb) is 'CF-247 s2331: the comparison keys of a page''s own level-1 headings.';

create function security.entry_companion_basis_v1(p_provider uuid, p_course uuid, p_evidence uuid)
returns text
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2331 (S1-Acceptance 31 Dec 2026 00:37): how a companion page is proved to be this course's, or null. A register code printed on it never counts: it may be a related programme's
declare e record; v_out jsonb; v_bound text; v_key text; v_title text; v_codes text[]; v_same integer;
begin
  select a.id, a.content_hash, a.source_url into e from pipeline.evidence_artifacts a where a.id = p_evidence and a.entity_id = p_provider and a.storage_path is not null and a.content_hash is not null;
  if e.id is null then return null; end if;
  select security.course_identity_title_key_v1(c.canonical_title) into v_key from catalogue.courses c where c.id = p_course and c.provider_id = p_provider and c.lifecycle_status = 'active';
  -- the signed page text of the copy's own bytes
  select r.output into v_out from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  -- one heading, and it is the exact name
  if v_key is null or v_out is null or security.entry_companion_names_v1(v_out) is distinct from array[v_key] then return null; end if;
  -- the programme codes of its title line: words with a digit, a year aside
  v_title := coalesce(v_out->>'title', '');
  v_codes := array(select distinct w from regexp_split_to_table(v_title, '[^[:alnum:]-]+') w where length(w) >= 4 and w ~ '[0-9]' and w !~ '^(19|20)[0-9]{2}$');  -- fixed: the token floor of the identity steps
  if cardinality(v_codes) > 0 then
    select r.output->>'text' into v_bound from pipeline.coverage_course_pages g join pipeline.evidence_artifacts b on b.id = g.evidence_id
      join pipeline.reader_job_results r on r.evidence_id = b.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = b.content_hash
     where g.course_id = p_course and g.status = 'bound' order by r.recorded_at desc limit 1;
    if v_bound is null or exists (select 1 from unnest(v_codes) w where v_bound !~ ('(^|[^[:alnum:]-])' || w || '([^[:alnum:]-]|$)')) then return null; end if;
    return 'name_and_own_code';
  end if;
  select count(*) into v_same from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active' and security.course_identity_title_key_v1(c.canonical_title) = v_key;
  return case when v_same = 1 then 'exact_name' end;
end $function$;
comment on function security.entry_companion_basis_v1(uuid, uuid, uuid) is 'CF-247 s2331: how a companion page is proved to be one course''s: its heading is the exact name, and its title line''s programme codes stand on the bound page, or the name is unique; null when not proved. Printed register codes never count.';

create function security.entry_companion_copies_v1(p_provider uuid, p_course uuid)
returns setof uuid
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2331: the companion copies whose heading names this course. One reading of the university's list in a transaction (kept in cf.entry_companions): the entry clause functions ask once for each course.
-- The list only names copies; each is proved by security.entry_companion_basis_v1 where it is used
declare v_rule jsonb := security.reader_rule_v1(p_provider, 'aer', 'companion_pages', null); v_key text; v_memo jsonb; v_pat text[];
begin
  if jsonb_typeof(v_rule) is distinct from 'array' then return; end if;
  v_pat := array(select btrim(x) from jsonb_array_elements_text(v_rule) x where btrim(x) <> '');
  if cardinality(v_pat) = 0 then return; end if;
  v_key := p_provider || ':' || md5(v_rule::text);
  v_memo := nullif(current_setting('cf.entry_companions', true), '')::jsonb;
  if v_memo->>'key' is distinct from v_key then
    with e as materialized (
      select distinct on (lower(split_part(a.source_url, '#', 1))) a.id, a.content_hash from pipeline.evidence_artifacts a
       where a.entity_id = p_provider and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and (a.valid_to is null or a.valid_to > now())
         and a.evidence_type is distinct from 'provider_course_page_text'  -- a text derived from a page, not the page
         and a.source_url ~ any (v_pat)
       order by lower(split_part(a.source_url, '#', 1)), a.captured_at desc nulls last, a.id),
    n as materialized (select e.id, unnest(security.entry_companion_names_v1(t.output)) name from e
       join lateral (select jsonb_build_object('headings', r.output->'headings') output from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                      order by r.recorded_at desc limit 1) t on true),
    c as materialized (select k.id, security.course_identity_title_key_v1(k.canonical_title) name from catalogue.courses k where k.provider_id = p_provider and k.lifecycle_status = 'active')
    select jsonb_build_object('key', v_key, 'courses', coalesce(jsonb_object_agg(z.id, z.ids), '{}'::jsonb)) into v_memo
      from (select c.id, jsonb_agg(distinct n.id) ids from c join n on n.name = c.name group by c.id) z;
    perform set_config('cf.entry_companions', v_memo::text, true);
  end if;
  return query select x::uuid from jsonb_array_elements_text(coalesce(v_memo->'courses'->p_course::text, '[]'::jsonb)) x;
end $function$;
comment on function security.entry_companion_copies_v1(uuid, uuid) is 'CF-247 s2331: the stored copies of a university''s companion pages (rule aer.companion_pages) whose heading names one course; names copies to look at, proves nothing by itself; service only.';
revoke all on function security.entry_companion_names_v1(jsonb), security.entry_companion_basis_v1(uuid, uuid, uuid), security.entry_companion_copies_v1(uuid, uuid) from public, anon, authenticated;

create or replace function security.entry_clause_copies_v1(p_provider uuid, p_course uuid, p_keys jsonb)
returns table(evidence_id uuid, is_bound boolean, captured_at timestamp with time zone, source_url text, content_hash text, storage_path text, valid_to timestamp with time zone, job_id uuid, printed text, input jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- the copies of s2281, with the question of an entry clause reading: the course, and the page's own headings and links
  -- CF-247 s2331: then the course's companion copies, an address not offered yet and not refused for the course, while the course keeps its active official link
  with s as materialized (select y.evidence_id, y.is_bound, y.captured_at, y.source_url, y.content_hash, y.storage_path, y.valid_to, y.job_id, y.printed from security.course_rank_copies_v1(p_provider, p_course, null) y),
  m as materialized (
    select e.id, e.captured_at::timestamptz captured_at, e.source_url, e.content_hash, e.storage_path, e.valid_to::timestamptz valid_to
      from security.entry_companion_copies_v1(p_provider, p_course) k(id) join pipeline.evidence_artifacts e on e.id = k.id
     where exists (select 1 from s where s.is_bound) and not exists (select 1 from s where lower(split_part(s.source_url, '#', 1)) = lower(split_part(e.source_url, '#', 1)))
       and exists (select 1 from catalogue.course_links l where l.course_id = p_course and l.status = 'active' and l.link_type in ('official_course', 'official'))
       and not security.page_refused_v1(p_course, e.source_url) and not security.page_refused_v1(p_course, split_part(e.source_url, '#', 1))),
  z as (
    select s.* from s
    union all
    select m.id, false, m.captured_at, m.source_url, m.content_hash, m.storage_path, m.valid_to, t.job_id, t.printed
      from m left join lateral (select r.job_id, r.output ->> 'text' printed from pipeline.reader_job_results r
                                 where r.evidence_id = m.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from m.content_hash and security.page_text_complete_v1(m.id, m.content_hash)
                                 order by r.recorded_at desc, r.job_id limit 1) t on nullif(t.printed, '') is not null)
  select z.evidence_id, z.is_bound, z.captured_at, z.source_url, z.content_hash, z.storage_path, z.valid_to, z.job_id, z.printed, q.input, security.untether_entry_clause_ref_v1(p_keys, z.printed, q.input)
    from z
    left join lateral (select r.output from pipeline.reader_job_results r where r.job_id = z.job_id and r.evidence_id = z.evidence_id and r.route = 'page_text_v1' and r.status = 'ok'
                          and r.output ->> 'text' = z.printed order by r.recorded_at desc limit 1) t on z.job_id is not null
    left join lateral (select security.untether_entry_clause_input_v1(p_course, t.output) input) q on t.output is not null
$function$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    ('security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', $a$  select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = p_course)) into v_ident from security.course_identity_v2(p_provider, v_ev) i;
  if coalesce(($a$, $b$  -- CF-247 s2331: a companion page (rule aer.companion_pages) is proved by its heading; the codes it prints may be related programmes'
  if not v_bound and v_ev in (select security.entry_companion_copies_v1(p_provider, p_course)) then
    if security.entry_companion_basis_v1(p_provider, p_course, v_ev) is null then reason := 'COMPANION_NOT_THIS_COURSE'; return next; return; end if;
    v_ident := '{"n": 1, "this": true}'::jsonb;
  else
    select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = p_course)) into v_ident from security.course_identity_v2(p_provider, v_ev) i;
  end if;
  if coalesce(($b$),
    ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$  if v_bound_ev = e.id then v_basis := 'bound_copy';
$a$, $b$  if e.id is distinct from v_bound_ev and e.id in (select security.entry_companion_copies_v1(c.provider_id, c.id)) then
    v_basis := 'companion_' || security.entry_companion_basis_v1(c.provider_id, c.id, e.id);  -- CF-247 s2331: a companion page is proved by its heading and by nothing else; not proved: a person
  elsif v_bound_ev = e.id then v_basis := 'bound_copy';
$b$)) v(f, a, b) loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2331: the place in % is not found exactly once', r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.entry_companion_names_v1', 'L2 bind', 'Entry requirements', 'The names a page gives itself in its level-1 headings', 'active', '{}'::text[], 's2331', 'COORD-S1 release 546'),
  ('function', 'security.entry_companion_basis_v1', 'L2 bind', 'Entry requirements', 'How a companion page is proved to be one course''s: heading, programme code on the bound page, or unique name', 'active', '{}'::text[], 's2331', 'COORD-S1 release 546'),
  ('function', 'security.entry_companion_copies_v1', 'L2 bind', 'Entry requirements', 'The stored copies of a university''s companion pages whose heading names one course', 'active', '{}'::text[], 's2331', 'COORD-S1 release 546')
on conflict do nothing;

do $post$
begin
  if has_function_privilege('authenticated', 'security.entry_companion_copies_v1(uuid,uuid)', 'execute') or has_function_privilege('anon', 'security.entry_companion_copies_v1(uuid,uuid)', 'execute') then raise exception 's2331 read-back: the companion list is open'; end if;
  if pg_get_functiondef('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure) not like '%security.entry_companion_basis_v1(c.provider_id, c.id, e.id)%' then raise exception 's2331 read-back: the writer'; end if;
  if pg_get_functiondef('security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)'::regprocedure) not like '%COMPANION_NOT_THIS_COURSE%' then raise exception 's2331 read-back: the copy check'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'aer' and r.rule_key = 'companion_pages') then raise exception 's2331 read-back: a rule row was set'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2331.cron') then raise exception 's2331 read-back: the active jobs changed'; end if;
end $post$;
