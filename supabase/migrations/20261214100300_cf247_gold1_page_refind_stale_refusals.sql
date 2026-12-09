-- CF-247 gold1-fix items 6 and 7 (Platform Admin approval by name, 9 Dec 2026 about 22:00 AEDT, in chat: "gold1-fix engine: stop loops and silent
-- stalls"). Generic engine work: no university, host, course, amount or year is written here (Rule 0).
--
-- Item 6, page re-find (security.course_page_refind_v1, PR-A A2):
--   - It exited 'already_proven' for a proven binding without checking that the active official link is the page the readers store. Now that exit
--     also needs security.course_page_link_matches_store_v1: an active official link that is the same course page (security.d74_same_course_page_v1)
--     as the newest stored own page of the course. A person's binding (basis or identity 'manual') still exits as before. With no stored own page,
--     nothing contradicts the link and the exit stands.
--   - The 'current_page_proven' branch now also needs the active official link to be that page (otherwise the rebind sets the link), and, when
--     applying, stamps the proof (identity_basis) and its evidence_id on the binding so the next run exits early.
--   - The page scope also sees stored pages tied to the course by metadata.course_id.
--   - It timed out on large universities (over 60 s for one course): each stored page called the address-code, domestic-view, host and CRICOS
--     look-ups again. The university's hosts, domestic-view rule, course-code patterns and CRICOS registrations are now read once per call
--     (3.4 s measured for the largest university's 2,007 stored pages).
-- Item 7, stale refusals (security.gap_decide_v1, PR-A A10): the gap controller used a course's latest D74 reason even when it was judged on a
--   different page than the active official link. The reason now counts only when its evidence address is the same course page as the link.
--
-- Guards: each live body is md5-checked first, each edit point must be found exactly once, and each result is read back by md5. G1: no new job.
-- G2: no operational value. G3: no consumer object. No spend. Nothing is dropped or deleted.
-- live md5 before (read 9 Dec 2026 22:45 AEDT): security.course_page_refind_v1(uuid,text,boolean,text) prosrc c539a5954ed0b76e0294ab849f4c5a44;
--   security.gap_decide_v1(uuid,text,integer,jsonb) prosrc 2d9e81f964f483cc49fa99f18c440168 (both as written by their PR-A migrations).
-- Replaces: security.course_page_refind_v1 (link check before already_proven, stamp on current_page_proven, metadata.course_id scope, values read once);
--   security.gap_decide_v1 (a D74 reason from another page is not used)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure) <> 'c539a5954ed0b76e0294ab849f4c5a44' then
    raise exception 'gold1-fix: security.course_page_refind_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure) <> '2d9e81f964f483cc49fa99f18c440168' then
    raise exception 'gold1-fix: security.gap_decide_v1 is not the expected live body';
  end if;
end
$do$;

-- the university's course-code address patterns, in the order security.course_code_from_url_v1 tries them, read once
create or replace function security.course_code_patterns_v1(p_provider uuid) returns text[]
language sql stable security definer set search_path to '' as $fn$
  select coalesce(array_agg(p.pat order by p.o, p.k), '{}'::text[]) from (
    select nullif(btrim(security.d74_active_mapping_v1(p_provider, 'fees') #>> '{identity,course_code_pattern}'), '') pat, 0 o, 0::bigint k
    union all select nullif(btrim(security.d74_active_mapping_v1(p_provider, 'intakes') #>> '{identity,course_code_pattern}'), ''), 1, 0::bigint
    union all select t.e, 1, t.k from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'all', 'course_code_patterns', '[]'::jsonb), '[]'::jsonb)) with ordinality t(e, k)) p
   where p.pat is not null
$fn$;
revoke all on function security.course_code_patterns_v1(uuid) from public, anon, authenticated, service_role;

-- the course code in an address, by the first pattern that finds one (as security.course_code_from_url_v1, with the patterns given)
create or replace function security.course_code_in_url_v1(p_url text, p_pats text[]) returns text
language sql immutable set search_path to '' as $fn$
  select upper(x.c) from (select substring(coalesce(p_url, '') from q.pat) c, q.o from unnest(p_pats) with ordinality q(pat, o)) x
   where x.c is not null and x.c <> '' order by x.o limit 1
$fn$;
revoke all on function security.course_code_in_url_v1(text,text[]) from public, anon, authenticated, service_role;

-- true when the course's active official link is the page the readers store (the newest stored own page of the course), or no own page is stored
create or replace function security.course_page_link_matches_store_v1(p_provider uuid, p_course uuid) returns boolean
language sql stable security definer set search_path to '' as $fn$
  with newest as (
    select e.source_url from pipeline.evidence_artifacts e
     where (e.entity_id = p_course or e.metadata->>'course_id' = p_course::text) and e.storage_path is not null
       and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
     order by e.captured_at desc nulls last, e.id limit 1)
  select exists (select 1 from catalogue.course_links l where l.course_id = p_course and l.link_type in ('official_course', 'official') and l.status = 'active')
     and (not exists (select 1 from newest)
          or exists (select 1 from catalogue.course_links l, newest n where l.course_id = p_course and l.link_type in ('official_course', 'official')
                       and l.status = 'active' and security.d74_same_course_page_v1(p_provider, l.url, n.source_url)))
$fn$;
revoke all on function security.course_page_link_matches_store_v1(uuid,uuid) from public, anon, authenticated, service_role;

do $do$
declare
  v_def text := pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure);
  v_old text[] := array[$a$v_pick jsonb; v_pref text;
$a$,
$a$  if g.status = 'bound' and (coalesce(g.identity_basis, '') in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual') or coalesce(g.basis, '') = 'manual') then
$a$,
$a$  v_bases := security.official_link_bases_v1(v_pid);
$a$,
$a$  ents as (select c2.id from catalogue.courses c2 where c2.provider_id = v_pid union all select v_pid),
  pages as (
    select e.id evidence_id, btrim(e.source_url) url, e.captured_at, r.output,
           array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                  where coalesce(x->>'kind', 'cricos') = 'cricos') codes
      from pipeline.evidence_artifacts e
      join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                      and x.evidence_sha256 is not distinct from e.content_hash order by x.recorded_at desc limit 1) r on true
     where e.entity_id in (select id from ents) and e.storage_path is not null
       and security.provider_page_host_v1(v_pid, e.source_url) = 'own'
       and not security.d74_domestic_course_url_v2(v_pid, e.source_url)
       and not security.page_refused_v1(p_course, e.source_url)),
  judged as (
    select p.*, security.course_code_from_url_v1(v_pid, p.url) addr_code,
           (select array_agg(distinct cr.course_id) from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
             where c2.provider_id = v_pid and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = any (p.codes)) named
      from pages p),
$a$,
$a$  if v_best is not null and g.status = 'bound' and g.url is not null and security.d74_same_course_page_v1(v_pid, g.url, v_best->>'url') then
    return jsonb_build_object('course_id', p_course, 'outcome', 'current_page_proven', 'url', g.url, 'proof', v_best->>'proof', 'candidates', v_cands); end if;
$a$];
  v_new text[] := array[$b$v_pick jsonb; v_pref text;
  v_hosts text[]; v_dom jsonb; v_code_pats text[];  -- gold1-fix item 6: read once per call
$b$,
$b$  if g.status = 'bound' and (coalesce(g.identity_basis, '') in ('cricos_code', 'adapter_code', 'nzqa_code', 'manual') or coalesce(g.basis, '') = 'manual')
     -- gold1-fix item 6: a proven binding exits early only when the active official link is the page the readers store (a person's binding stands)
     and (coalesce(g.identity_basis, '') = 'manual' or coalesce(g.basis, '') = 'manual' or security.course_page_link_matches_store_v1(v_pid, p_course)) then
$b$,
$b$  v_bases := security.official_link_bases_v1(v_pid);
  v_hosts := security.provider_hosts_v1(v_pid);
  v_dom := security.reader_rule_v1(v_pid, 'all', 'domestic_view_patterns', null);
  v_code_pats := security.course_code_patterns_v1(v_pid);
$b$,
$b$  ents as (select c2.id from catalogue.courses c2 where c2.provider_id = v_pid union all select v_pid),
  -- gold1-fix item 6: the university's CRICOS registrations read once, not once per stored page
  reg as materialized (
    select upper(btrim(cr.registration_code)) code, cr.course_id from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
     where c2.provider_id = v_pid and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos'),
  -- gold1-fix item 6: the stored pages of the university and its courses, and the pages tied to this course by metadata.course_id
  stored as (
    select e.id, e.source_url, e.captured_at, e.content_hash from pipeline.evidence_artifacts e
     where e.entity_id in (select id from ents) and e.storage_path is not null
    union
    select e.id, e.source_url, e.captured_at, e.content_hash from pipeline.evidence_artifacts e
     where e.metadata->>'course_id' = p_course::text and e.storage_path is not null),
  pages as (
    select e.id evidence_id, btrim(e.source_url) url, e.captured_at, r.output,
           array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                  where coalesce(x->>'kind', 'cricos') = 'cricos') codes
      from stored e
      join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                      and x.evidence_sha256 is not distinct from e.content_hash order by x.recorded_at desc limit 1) r on true
     -- the same tests as security.provider_page_host_v1 (own) and security.d74_domestic_course_url_v2, with the university's hosts and rule read once
     where exists (select from unnest(v_hosts) h, lateral (select regexp_replace(lower(coalesce(substring(e.source_url from '^https?://([^/?#:]+)'), '')), '^www\.', '') ph) hx
                    where h <> '' and hx.ph <> '' and (hx.ph = h or hx.ph like '%.' || h))
       and not coalesce(exists (select from jsonb_array_elements_text(case when jsonb_typeof(v_dom) = 'array' then v_dom else '[]'::jsonb end) dx
                                 where btrim(dx) <> '' and split_part(e.source_url, '#', 1) ~* dx), false)
       and not security.page_refused_v1(p_course, e.source_url)),
  judged as (
    select p.*, security.course_code_in_url_v1(p.url, v_code_pats) addr_code,
           (select array_agg(distinct rg.course_id) from reg rg where rg.code = any (p.codes)) named
      from pages p),
$b$,
$b$  if v_best is not null and g.status = 'bound' and g.url is not null and security.d74_same_course_page_v1(v_pid, g.url, v_best->>'url')
     -- gold1-fix item 6: and the active official link is that page too (otherwise the rebind below sets the link)
     and exists (select 1 from catalogue.course_links l where l.course_id = p_course and l.link_type in ('official_course', 'official') and l.status = 'active'
                   and security.d74_same_course_page_v1(v_pid, l.url, v_best->>'url')) then
    -- gold1-fix item 6: the proof is stamped on the binding, so the next run exits at already_proven
    if p_apply then
      update pipeline.coverage_course_pages
         set identity_basis = case v_best->>'proof' when 'cricos_code' then 'cricos_code' else 'adapter_code' end, evidence_id = (v_best->>'evidence_id')::uuid
       where course_id = p_course
         and (identity_basis is distinct from case v_best->>'proof' when 'cricos_code' then 'cricos_code' else 'adapter_code' end
              or evidence_id is distinct from (v_best->>'evidence_id')::uuid);
    end if;
    return jsonb_build_object('course_id', p_course, 'outcome', 'current_page_proven', 'url', g.url, 'proof', v_best->>'proof', 'candidates', v_cands,
                              'stamped', p_apply, 'evidence_id', v_best->>'evidence_id'); end if;
$b$];
  i integer;
begin
  for i in 1 .. cardinality(v_old) loop
    if (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]) <> 1 then
      raise exception 'gold1-fix item 6: edit point % of security.course_page_refind_v1(uuid,text,boolean,text) is not found exactly once', i;
    end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
end
$do$;

do $do$
declare
  v_def text := pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure);
  v_old text[] := array[$a$  select d.reason, b.created_at into v_d74 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
   where f.d74_field is not null and d.course_id = p_course and b.field = f.d74_field and b.reporting_year = p_year
   order by b.created_at desc, d.row_number limit 1;
$a$];
  v_new text[] := array[$b$  -- gold1-fix item 7: a D74 reason counts only when it was judged on the page the active official link names
  select d.reason, b.created_at into v_d74 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
    join pipeline.evidence_artifacts de on de.id = d.evidence_id
   where f.d74_field is not null and v_link.url is not null and d.course_id = p_course and b.field = f.d74_field and b.reporting_year = p_year
     and security.d74_same_course_page_v1(v_provider, v_link.url, de.source_url)
   order by b.created_at desc, d.row_number limit 1;
$b$];
  i integer;
begin
  for i in 1 .. cardinality(v_old) loop
    if (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]) <> 1 then
      raise exception 'gold1-fix item 7: edit point % of security.gap_decide_v1(uuid,text,integer,jsonb) is not found exactly once', i;
    end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
end
$do$;

do $do$
begin
  if md5((select prosrc from pg_proc where oid = 'security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure)) <> 'eb7a1ac89060442d9cd47e59d9308da0' then
    raise exception 'gold1-fix item 6: security.course_page_refind_v1 read-back is not the intended body';
  end if;
  if md5((select prosrc from pg_proc where oid = 'security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure)) <> 'd30d035ab86642400828a6abf62e0036' then
    raise exception 'gold1-fix item 7: security.gap_decide_v1 read-back is not the intended body';
  end if;
end
$do$;
