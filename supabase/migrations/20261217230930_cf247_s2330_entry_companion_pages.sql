-- CF-247 s2330 Entry-CompanionPages (COORD-S1 release 546; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, address, course or phrase is written
-- here; which pages are companions is the university's own rule aer.companion_pages, the same meaning as fees, intakes and english companion_pages.
--   Some universities print a course's entry requirement on a second page of the course, not on the page the course is bound to. Today the entry clause is looked for on the bound copy and on copies
--   filed under the course only, so such a clause is never found; binding the second page instead would lose the fee and the starts.
--   (1) rule key aer.companion_pages: address patterns, set for each university through the governed route. No row: everything answers as before.
--   (2) security.entry_companion_copies_v1(university, course): the newest open copy of each address the patterns match, filed under the university, whose signed readings prove this one course. The list of a
--       university is worked out once in a transaction and kept there; it only names copies to look at.
--   (3) security.entry_clause_copies_v1 offers them after the copies it offers today, so the reader's queue, the proofs and the writer see them with no change of their own. Each copy is still judged by
--       security.entry_clause_copy_outcome_v1: own host, not a domestic view, this one course, not closed to international students, the international view proved, a signed clause on the confirmed build. The
--       bound page must still be readable and its own; another clause on another copy still holds the course. No page is bound or rebound.
--   (4) security.course_entry_clause_submit_v1: a companion copy that proves the course by its exact unique title is a basis of its own (companion_<basis>); it was sent to a person before.
-- Course entry ranks (security.course_rank_copies_v1), fees, starts and English are untouched. Consumer API: untouched (G3). Nothing dropped or deleted. No job. No rule row, only the key. No temporary objects.
-- Spend: none.
-- Replaces: security.entry_clause_copies_v1 (md5 e89135bc) and security.course_entry_clause_submit_v1 (ac34e510; one exact replacement, found once in the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2330-entry-companion-pages-contract.spec.mjs; rolled-back database test supabase/tests/s2330_entry_companion_pages.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.entry_clause_copies_v1(uuid,uuid,jsonb)', 'e89135bc30f469dd9cb6b6ec8895b9bd'),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'ac34e51079c9571df2bd36523640846a'),
      ('security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', 'bd96eed03ceed5d1ade1aefff4d06134'),
      ('security.course_rank_copies_v1(uuid,uuid,jsonb)', '85b9c5a34f5f47c82f02c1f9e709c5ca')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2330 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'companion_pages') then raise exception 's2330 pre-flight: the rule key already exists'; end if;
  perform set_config('s2330.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'companion_pages', 'Companion pages that may carry a course''s entry requirement',
   'Per university: patterns for the addresses of its own companion pages (for example the international entry requirements page of a course) whose stored copy may carry the course''s entry requirement, when the copy proves that one course, shows the international view, and the course keeps its bound page and its active official link. No row: only the bound course page and the copies filed under the course.',
   'regex_list', null, 1, 'patterns', 'security.entry_companion_copies_v1 (entry clause, s2330)', true, 94, 'CF-247 s2330 (COORD-S1 release 546)');

create function security.entry_companion_copies_v1(p_provider uuid, p_course uuid)
returns setof uuid
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2330: the companion copies that prove this course. One reading of the university's list in a transaction (kept in cf.entry_companions): the entry clause functions ask once for each course. The list
-- only names copies; the course is proved again on each of them by security.entry_clause_copy_outcome_v1
declare v_rule jsonb := security.reader_rule_v1(p_provider, 'aer', 'companion_pages', null); v_key text; v_memo jsonb; v_pat text[];
begin
  if jsonb_typeof(v_rule) is distinct from 'array' then return; end if;
  v_pat := array(select btrim(x) from jsonb_array_elements_text(v_rule) x where btrim(x) <> '');
  if cardinality(v_pat) = 0 then return; end if;
  v_key := p_provider || ':' || md5(v_rule::text);
  v_memo := nullif(current_setting('cf.entry_companions', true), '')::jsonb;
  if v_memo->>'key' is distinct from v_key then
    with e as materialized (
      select distinct on (lower(split_part(a.source_url, '#', 1))) a.id from pipeline.evidence_artifacts a
       where a.entity_id = p_provider and a.storage_path is not null and a.content_hash ~ '^[0-9a-f]{64}$' and (a.valid_to is null or a.valid_to > now())
         and a.evidence_type is distinct from 'provider_course_page_text'  -- a text derived from a page, not the page
         and a.source_url ~ any (v_pat)
       order by lower(split_part(a.source_url, '#', 1)), a.captured_at desc nulls last, a.id),
    i as (select e.id, s.course_id from e cross join lateral security.course_identity_v2(p_provider, e.id) s)
    select jsonb_build_object('key', v_key, 'courses', coalesce(jsonb_object_agg(z.course_id, z.ids), '{}'::jsonb)) into v_memo
      from (select i.course_id, jsonb_agg(i.id order by i.id) ids from i where i.course_id is not null group by i.course_id) z;
    perform set_config('cf.entry_companions', v_memo::text, true);
  end if;
  return query select x::uuid from jsonb_array_elements_text(coalesce(v_memo->'courses'->p_course::text, '[]'::jsonb)) x;
end $function$;
comment on function security.entry_companion_copies_v1(uuid, uuid) is 'CF-247 s2330: the stored copies of a university''s companion pages (rule aer.companion_pages) that prove one course; names copies to look at, proves nothing by itself; service only.';
revoke all on function security.entry_companion_copies_v1(uuid, uuid) from public, anon, authenticated;

create or replace function security.entry_clause_copies_v1(p_provider uuid, p_course uuid, p_keys jsonb)
returns table(evidence_id uuid, is_bound boolean, captured_at timestamp with time zone, source_url text, content_hash text, storage_path text, valid_to timestamp with time zone, job_id uuid, printed text, input jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- the copies of s2281, with the question of an entry clause reading: the course, and the page's own headings and links
  -- CF-247 s2330: then the course's companion copies, an address not offered yet and not refused for the course, while the course keeps its active official link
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
declare d text := pg_get_functiondef('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure);
  a constant text := $a$      if v_code is not null then v_basis := 'printed_own_code'; end if;
$a$;
  b constant text := $b$      if v_code is not null then v_basis := 'printed_own_code'; end if;
      -- CF-247 s2330: the university's companion page of this course (rule aer.companion_pages), proving this one course by the steps of GOLD2 (its code, else its exact unique title)
      if v_basis is null and e.id in (select security.entry_companion_copies_v1(c.provider_id, c.id)) then
        select 'companion_' || i.basis into v_basis from security.course_identity_v2(c.provider_id, e.id) i where i.course_id = c.id;
      end if;
$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2330: the place in the entry clause writer is not found exactly once'; end if;
  execute replace(d, a, b);
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.entry_companion_copies_v1', 'L2 bind', 'Entry requirements', 'The stored copies of a university''s companion pages that prove one course, for the entry clause', 'active', '{}'::text[], 's2330', 'COORD-S1 release 546')
on conflict do nothing;

do $post$
begin
  if has_function_privilege('authenticated', 'security.entry_companion_copies_v1(uuid,uuid)', 'execute') or has_function_privilege('anon', 'security.entry_companion_copies_v1(uuid,uuid)', 'execute') then raise exception 's2330 read-back: the companion list is open'; end if;
  if pg_get_functiondef('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure) not like '%security.entry_companion_copies_v1(c.provider_id, c.id)%' then raise exception 's2330 read-back: the writer'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'aer' and r.rule_key = 'companion_pages') then raise exception 's2330 read-back: a rule row was set'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2330.cron') then raise exception 's2330 read-back: the active jobs changed'; end if;
end $post$;
