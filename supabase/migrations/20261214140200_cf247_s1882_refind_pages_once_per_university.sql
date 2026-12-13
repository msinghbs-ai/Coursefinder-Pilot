-- CF-247 s1882, PR E "Re-find speed with page preference" (S2-Dev-B).
-- Approval (RULE 0.1): approved by name, in writing, by the Platform Admin on 10 Dec 2026 10:42 AEDT (COORD-20261210-1045-DEVB).
-- Design: admin docs/platform/2026-12-10-devb-engine-prs-c-d-e.md, section E.
-- Problem: since v7.2 close (#2169) security.course_page_refind_v1 checks all.course_page_preference before a proven binding stands, and for each
--   course it rebuilds the university's whole set of own stored pages with their latest page_text read (measured 10 Dec: 1.4 to 1.8 s a proven
--   course at one university with a preference rule, 2.2 to 3.7 s at another; up to 6 to 9 s reported).
-- Change: the university-wide part of that work is done once per university and transaction by security.course_page_refind_pages_v1 into a
--   transaction-local cache (pg_temp, dropped at commit): the stored copies of the university and its courses, each with its latest page_text read,
--   the own-host and domestic-view tests, the CRICOS codes the page prints, the courses those codes name and the code in the address. The cache is
--   keyed by the university and a fingerprint of its stored copies, hosts, domestic-view rule, code patterns and CRICOS registrations, so a page
--   stored in the same transaction refills it. Per course only the course's own tests run: its refusals and blocks (read once), the pages tied to it
--   by metadata.course_id (judged as before) and the proofs. A run looping over a university's courses in one transaction pays for the university
--   once. The re-find writes only bindings and links, which the cache does not hold. Results are unchanged: checked old against new on proven
--   courses of universities with a preference rule before this file was written (see the release record).
-- Guards: the live definition is md5-checked first; the replaced section is found by its two markers exactly once; the result is checked after.
-- G1: no job. G2: no operational value. G3 checked before and after; manual locks and active cron unchanged. No spend. Live on deploy.
-- Parity: main head 20261214131000 read 10 Dec 2026 12:10 AEDT;
--   this file is numbered above it.
-- live md5 before (pg_get_functiondef, read 10 Dec 2026 11:15 AEDT): security.course_page_refind_v1(uuid,text,boolean,text) ece9153fe97a3382d2cc359a28304ae9
-- Replaces: security.course_page_refind_v1 (rebuilt the university's page set for every course).
-- Retires: nothing. Nothing dropped, deleted or renamed.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'guard: the consumer API is not at its baseline before this change: %', v;
  end if;
  if md5(pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure)) <> 'ece9153fe97a3382d2cc359a28304ae9' then
    raise exception 's1882: security.course_page_refind_v1 is not the expected live body';
  end if;
end $g$;
create temp table s1882_locks on commit drop as select count(*) n from pipeline.manual_locks;
create temp table s1882_cron on commit drop as select count(*) n from cron.job where active;

-- the university's own stored pages and their reads, judged once per university and transaction (a cache in pg_temp, dropped at commit)
create or replace function security.course_page_refind_pages_v1(p_provider uuid, p_hosts text[], p_dom jsonb, p_code_pats text[], p_with_text boolean)
returns void language plpgsql security definer set search_path to '' as $function$
declare v_fp text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  -- the fingerprint: the stored copies of the university and its courses, the inputs given, and the university's CRICOS registrations
  select md5(concat_ws('|', count(*), max(e.created_at), max(e.captured_at), p_hosts::text, p_dom::text, p_code_pats::text, p_with_text::text,
           (select md5(coalesce(string_agg(upper(btrim(cr.registration_code)) || ':' || cr.course_id::text, ',' order by cr.course_id, cr.registration_code), ''))
              from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
             where c2.provider_id = p_provider and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos')))
    into v_fp
    from pipeline.evidence_artifacts e
   where e.entity_id in (select c.id from catalogue.courses c where c.provider_id = p_provider union all select p_provider) and e.storage_path is not null;
  create temp table if not exists s1882_refind_cache (provider_id uuid primary key, fp text not null) on commit drop;
  create temp table if not exists s1882_refind_pages (provider_id uuid not null, evidence_id uuid not null, raw_url text, url text, captured_at timestamptz,
    output jsonb, codes text[], addr_code text, named uuid[]) on commit drop;
  if exists (select 1 from pg_temp.s1882_refind_cache k where k.provider_id = p_provider and k.fp = v_fp) then return; end if;
  delete from pg_temp.s1882_refind_pages k where k.provider_id = p_provider;  -- the transaction's own cache rows (pg_temp), never a stored table
  insert into pg_temp.s1882_refind_pages (provider_id, evidence_id, raw_url, url, captured_at, output, codes, addr_code, named)
  with ents as (select c2.id from catalogue.courses c2 where c2.provider_id = p_provider union all select p_provider),
  reg as materialized (
    select upper(btrim(cr.registration_code)) code, cr.course_id from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
     where c2.provider_id = p_provider and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos'),
  stored as (
    select e.id, e.source_url, e.captured_at, e.content_hash from pipeline.evidence_artifacts e
     where e.entity_id in (select id from ents) and e.storage_path is not null),
  pages as (
    select e.id evidence_id, e.source_url raw_url, btrim(e.source_url) url, e.captured_at,
           case when p_with_text then jsonb_build_object('text', r.output->'text') else '{}'::jsonb end output,
           array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                  where coalesce(x->>'kind', 'cricos') = 'cricos') codes
      from stored e
      join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                      and x.evidence_sha256 is not distinct from e.content_hash order by x.recorded_at desc limit 1) r on true
     -- the same tests as security.provider_page_host_v1 (own) and security.d74_domestic_course_url_v2, with the university's hosts and rule
     where exists (select from unnest(p_hosts) h, lateral (select regexp_replace(lower(coalesce(substring(e.source_url from '^https?://([^/?#:]+)'), '')), '^www\.', '') ph) hx
                    where h <> '' and hx.ph <> '' and (hx.ph = h or hx.ph like '%.' || h))
       and not coalesce(exists (select from jsonb_array_elements_text(case when jsonb_typeof(p_dom) = 'array' then p_dom else '[]'::jsonb end) dx
                                 where btrim(dx) <> '' and split_part(e.source_url, '#', 1) ~* dx), false))
  select p_provider, p.evidence_id, p.raw_url, p.url, p.captured_at, p.output, p.codes, security.course_code_in_url_v1(p.url, p_code_pats),
         (select array_agg(distinct rg.course_id) from reg rg where rg.code = any (p.codes))
    from pages p;
  insert into pg_temp.s1882_refind_cache (provider_id, fp) values (p_provider, v_fp)
  on conflict (provider_id) do update set fp = excluded.fp;
end $function$;
comment on function security.course_page_refind_pages_v1(uuid, text[], jsonb, text[], boolean) is
  'CF-247 s1882 (PR E): the university''s own stored pages, their latest page_text read and the per-university tests, judged once per university and transaction into a pg_temp cache for security.course_page_refind_v1.';
revoke all on function security.course_page_refind_pages_v1(uuid, text[], jsonb, text[], boolean) from public, anon, authenticated;

do $e$
declare
  v_def text := pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure);
  v_start text := $s$  -- the course's own stored pages, each with its proof (or its conflict)
  with own as ($s$;
  v_end text := $s$  proofs as ($s$;
  v_decl_old text := $s$  v_proven boolean := false;$s$;
  v_decl_new text := $s$  v_refused text[];  -- s1882 (PR E): this course's refused and blocked addresses, read once
  v_proven boolean := false;$s$;
  v_new_seg text := $s$  -- s1882 (PR E): the university's own stored pages, their latest page_text read, the own-host and domestic-view tests, the CRICOS codes they
  -- print, the courses those codes name and the code in the address are judged once per university and transaction (security.course_page_refind_pages_v1,
  -- a pg_temp cache keyed by the university and its stored copies); only this course's own tests run per course
  v_refused := array(select r.url from pipeline.page_rejections r where r.course_id = p_course
                     union select b.url from pipeline.course_page_blocks b where b.course_id = p_course);
  perform security.course_page_refind_pages_v1(v_pid, v_hosts, v_dom, v_code_pats, 'adapter_code' = any (v_bases));
  -- the course's own stored pages, each with its proof (or its conflict)
  with own as (
    select ci.identifier code from catalogue.course_identifiers ci
     where ci.course_id = p_course and ci.scheme = 'provider_course_code'
       and not exists (select 1 from catalogue.course_identifiers o join catalogue.courses c3 on c3.id = o.course_id and c3.lifecycle_status = 'active'
                        where o.provider_id = v_pid and o.scheme = 'provider_course_code' and o.identifier = ci.identifier and o.course_id <> p_course)),
  ents as (select c2.id from catalogue.courses c2 where c2.provider_id = v_pid union all select v_pid),
  reg as materialized (
    select upper(btrim(cr.registration_code)) code, cr.course_id from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
     where c2.provider_id = v_pid and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos'),
  -- s1882 (PR E): the pages tied to this course by metadata.course_id that are not stored for the university or its courses, judged here as before
  extra as (
    select e.id, e.source_url, e.captured_at, e.content_hash from pipeline.evidence_artifacts e
     where e.metadata->>'course_id' = p_course::text and e.storage_path is not null
       and (e.entity_id is null or e.entity_id not in (select id from ents))),
  judged as (
    select k.evidence_id, k.url, k.captured_at, k.output, k.codes, k.addr_code, k.named
      from pg_temp.s1882_refind_pages k
     where k.provider_id = v_pid and k.raw_url <> all (v_refused)
    union all
    select p.*, security.course_code_in_url_v1(p.url, v_code_pats) addr_code,
           (select array_agg(distinct rg.course_id) from reg rg where rg.code = any (p.codes)) named
      from (select e.id evidence_id, btrim(e.source_url) url, e.captured_at, r.output,
                   array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                          where coalesce(x->>'kind', 'cricos') = 'cricos') codes
              from extra e
              join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                              and x.evidence_sha256 is not distinct from e.content_hash order by x.recorded_at desc limit 1) r on true
             where exists (select from unnest(v_hosts) h, lateral (select regexp_replace(lower(coalesce(substring(e.source_url from '^https?://([^/?#:]+)'), '')), '^www\.', '') ph) hx
                            where h <> '' and hx.ph <> '' and (hx.ph = h or hx.ph like '%.' || h))
               and not coalesce(exists (select from jsonb_array_elements_text(case when jsonb_typeof(v_dom) = 'array' then v_dom else '[]'::jsonb end) dx
                                         where btrim(dx) <> '' and split_part(e.source_url, '#', 1) ~* dx), false)
               and not security.page_refused_v1(p_course, e.source_url)) p),
$s$;
  a int; b int;
begin
  if (length(v_def) - length(replace(v_def, v_start, ''))) / length(v_start) <> 1 or (length(v_def) - length(replace(v_def, v_end, ''))) / length(v_end) <> 1
     or (length(v_def) - length(replace(v_def, v_decl_old, ''))) / length(v_decl_old) <> 1 then
    raise exception 's1882: an edit marker of security.course_page_refind_v1 is not found exactly once';
  end if;
  a := position(v_start in v_def); b := position(v_end in v_def);
  if b <= a then raise exception 's1882: the markers of security.course_page_refind_v1 are out of order'; end if;
  v_def := substring(v_def from 1 for a - 1) || v_new_seg || substring(v_def from b);
  v_def := replace(v_def, v_decl_old, v_decl_new);
  execute v_def;
end $e$;

do $c$
declare
  v_api jsonb := security.consumer_api_check_v1();
  v_new text := pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure);
begin
  if position('perform security.course_page_refind_pages_v1(v_pid, v_hosts, v_dom, v_code_pats, ''adapter_code'' = any (v_bases));' in v_new) = 0
     or position('from pg_temp.s1882_refind_pages k' in v_new) = 0 or position('k.raw_url <> all (v_refused)' in v_new) = 0 then
    raise exception 'post-check: security.course_page_refind_v1 does not read the per-university cache';
  end if;
  -- the course's own proofs and the preference choice are unchanged
  if position('then ''own_code_printed''' in v_new) = 0 or position('security.reader_rule_v1(v_pid, ''all'', ''course_page_preference''' in v_new) = 0 then
    raise exception 'post-check: the proofs or the preference choice changed';
  end if;
  if (select count(*) from cron.job where active) <> (select n from s1882_cron) then raise exception 'post-check: the number of active cron jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> (select n from s1882_locks) then raise exception 'post-check: the manual locks changed'; end if;
  if jsonb_array_length(coalesce(v_api->'drift', '[]'::jsonb)) <> 0 or (v_api->>'functions')::int <> 75 or (v_api->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v_api;
  end if;
end $c$;
