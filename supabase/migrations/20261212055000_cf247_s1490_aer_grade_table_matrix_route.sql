-- CF-247 s1490 (2 Dec 2026, S2-Build; Platform Admin prompt 20:30 AEDT "Reader, Parser & Row-Rule Fixes (Post-#1867 / v1.0.86)", deliverable 2: route the
-- grade-table courses onto the entry-matrix route rather than raising row limits). Live at 2 Dec 2026 20:40 AEDT, the latest refused corrected course read of
-- 134 courses (read since 13 Nov) was cut at the row limit; after s1489 (#1869) 86 still exceed it. They are not one kind:
--   * 31 (Adelaide, Monash, Murdoch, QUT, UWA, UQ College) are qualification tables: at least half their rows are minimum grades by qualification or country.
--     The matrix route is the right home for these (the 8 Nov 2026 route for QUT's country tables).
--   * 15 are long pages of general notes and 40 mix kinds (UNE, ACU, Griffith, UTas and others). They are not tables; the matrix reader is not the fix for them
--     and they are NOT routed here (reported to the Platform Admin).
-- The 8 Nov route (security.aer_matrix_route_candidates_v1) finds a course only by its first read's cut of aer.row_limit_matrix_rows (30) rows; it finds none
-- of the 31, whose corrected reads overflow by fewer rows. This change adds a second candidate rule beside it, and the same Platform Admin attach step:
--   1. Setting aer.matrix_route_grade_share (0.5): the share of a corrected read's rows that are minimum grades for its page to count as a qualification table.
--   2. security.aer_matrix_route_candidates_v2(provider): the latest refused corrected read of each course at the provider that keeps more rows than
--      security.course_entry_max_rows_v1 allows and whose minimum-grade share is at least that setting; its first read still pending in Layer 4; the stored
--      HTML copy the corrected read used; no hand lock on the course page; not routed yet. Read only.
--   3. security.aer_matrix_route_attach_v2(provider, expected, md5, reason): the attach step of v1 (postgres only, count and md5 guarded, one audit event)
--      over the v2 candidates. Each page becomes an entry_matrix_sources row with status inactive (it starts nothing) and a pipeline.aer_matrix_route row
--      (held). No fetch, no AI call, no spend. The waiting course reads are not touched.
--   4. Applied here once for each provider with candidates, with the count and md5 measured in this transaction (bounded: at most 60 pages in all).
-- Reading a held page stays a separate, capped Platform Admin step (security.aer_matrix_route_activate_v1, aer.matrix_route_activate_max); every matrix
-- result goes to Layer 4 for a person. Nothing is admitted, replaced or withdrawn; locks, cron and admitted rows are asserted unchanged.
-- G1: no job. G2: the share is a setting. G3: no frozen object. Spend: none.
-- Replaces: nothing (security.aer_matrix_route_candidates_v1 and attach_v1 stay for the 30-row rule)
-- Retires: nothing

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'CF-247 s1490: consumer API is not 75/48 with no drift: %', v; end if;
  if md5(pg_get_functiondef('security.aer_matrix_route_attach_v1(uuid,integer,text,text,uuid[])'::regprocedure)) <> '90e26807e0118a35fd429495fb39e264' then
    raise exception 'CF-247 s1490: aer_matrix_route_attach_v1 is not the definition this change mirrors';
  end if;
end $pre$;

create temp table s1490_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
         (select count(*) from catalogue.course_entry_requirements where status = 'active') active_rows,
         (select count(*) from pipeline.layer4_review_items where status = 'pending') l4_pending,
         (select count(*) from pipeline.entry_matrix_sources where status <> 'inactive') live_sources;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'aer.matrix_route_grade_share', 'Entry requirements: grade share that makes a cut course page a qualification table',
   'A refused corrected course read that keeps more rows than the row limit is a qualification table, and may be mapped as a held entry matrix source, when at least this share of its rows are minimum grades.',
   'number', to_jsonb(0.5), 0.3, 1, 'share', 1473, 'Entry requirements', 'security.aer_matrix_route_candidates_v2',
   'CF-247 s1490 (prompt 2 Dec 2026 20:30 AEDT, deliverable 2): grade tables to the entry-matrix route, not higher row limits')
on conflict (toolset_key, key) do nothing;

create or replace function security.aer_matrix_route_candidates_v2(p_provider uuid)
 returns table(item_id uuid, course_id uuid, course_title text, url text, evidence_id uuid, content_hash text, rows_cut int, locked boolean)
 language sql
 stable security definer
 set search_path to ''
as $function$
  with r as (
    select distinct on (s.course_id) s.course_id, s.old_item_id, i.value, i.evidence_id
      from pipeline.aer_read_supersessions s
      join pipeline.field_enrich_items i on i.id = s.enrich_item_id
      join catalogue.courses k on k.id = s.course_id and k.provider_id = p_provider
     where s.state = 'refused' and s.old_item_id is not null
     order by s.course_id, s.requested_at desc),
  x as (
    select r.*, jsonb_array_length(coalesce(r.value->'rows_read', '[]'::jsonb)) n,
           (select count(*) from jsonb_array_elements(coalesce(r.value->'rows_read', '[]'::jsonb)) k where k->>'kind' = 'minimum_grade') g
      from r)
  select x.old_item_id, x.course_id, k.canonical_title, a.source_url, a.id, a.content_hash, (x.n - security.course_entry_max_rows_v1(p_provider))::int, false
    from x
    join catalogue.courses k on k.id = x.course_id
    join pipeline.layer4_review_items l on l.id = x.old_item_id and l.status = 'pending'
    join pipeline.evidence_artifacts a on a.id = x.evidence_id and a.storage_path is not null and a.content_hash is not null and a.mime_type like 'text/html%' and a.source_url ~ '^https?://'
   where x.n > security.course_entry_max_rows_v1(p_provider)
     and x.g::numeric / x.n >= security.pipeline_num_v1('aer.matrix_route_grade_share', 0.5)
     and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = x.course_id and m.field in ('official_url', 'course_url'))
     and not exists (select 1 from pipeline.aer_matrix_route m where m.course_id = x.course_id or m.old_item_id = x.old_item_id)
     and not exists (select 1 from pipeline.entry_matrix_sources e where e.provider_id = p_provider and e.url = a.source_url)
$function$;
comment on function security.aer_matrix_route_candidates_v2(uuid) is 'CF-247 s1490: refused corrected course reads over the row limit whose rows are mostly minimum grades (aer.matrix_route_grade_share): qualification-table pages for the entry matrix route (read only)';

create or replace function security.aer_matrix_route_attach_v2(p_provider uuid, p_expected integer, p_md5 text, p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_n int; v_md5 text; v_added int := 0; r record; v_src uuid;
begin
  if current_user <> 'postgres' then raise exception 'mapping a course page as a matrix source is a Platform Admin step'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'a reason is required'; end if;
  select count(*), md5(string_agg(c.item_id::text || ':' || c.content_hash, ',' order by c.item_id)) into v_n, v_md5 from security.aer_matrix_route_candidates_v2(p_provider) c;
  if v_n <> p_expected or v_md5 is distinct from p_md5 then
    raise exception 'count and md5 guard: % candidates (md5 %), expected % (md5 %); nothing changed', v_n, v_md5, p_expected, p_md5;
  end if;
  for r in select * from security.aer_matrix_route_candidates_v2(p_provider) order by item_id loop
    insert into pipeline.entry_matrix_sources(provider_id, url, title, rank, found_via, status, read_via, evidence_id, content_hash, read_at, error)
    values (p_provider, r.url, left(r.course_title, 200), 1, 'manual', 'inactive', 'stored', r.evidence_id, r.content_hash, now(),
            'held: course page mapped as a matrix source (aer_matrix_route, s1490 grade table), waiting for a Platform Admin activation')
    on conflict (provider_id, url) do nothing
    returning id into v_src;
    if v_src is null then continue; end if;
    insert into pipeline.aer_matrix_route(provider_id, course_id, old_item_id, source_id, url, evidence_id, content_hash, rows_cut, reason)
    values (p_provider, r.course_id, r.item_id, v_src, r.url, r.evidence_id, r.content_hash, r.rows_cut, btrim(p_reason));
    v_added := v_added + 1;
  end loop;
  if v_added <> p_expected then raise exception 'count guard after change: % mapped, % expected', v_added, p_expected; end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('entry_matrix', 'route_attach', 'provider: ' || p_provider,
          jsonb_build_object('mapped', v_added, 'expected', p_expected, 'md5', v_md5, 'reason', btrim(p_reason), 'status', 'inactive (held)', 'fetch', false, 'ai', false,
                             'rule', 'grade table (s1490)', 'old_items_changed', 0), null);
  return jsonb_build_object('ok', true, 'mapped', v_added, 'md5', v_md5);
end $function$;
comment on function security.aer_matrix_route_attach_v2(uuid, integer, text, text) is 'CF-247 s1490: the Platform Admin attach step of aer_matrix_route_attach_v1 over the grade-table candidates (held, inactive; no fetch, no AI)';
revoke all on function security.aer_matrix_route_candidates_v2(uuid) from public, anon, authenticated;
revoke all on function security.aer_matrix_route_attach_v2(uuid, integer, text, text) from public, anon, authenticated;

create temp table s1490_applied (provider_id uuid, mapped int) on commit drop;
do $apply$
declare p record; v_n int; v_md5 text; v_all int;
begin
  select count(*) into v_all from catalogue.providers pr, lateral security.aer_matrix_route_candidates_v2(pr.id) c
   where pr.id in (select distinct k.provider_id from pipeline.aer_read_supersessions s join catalogue.courses k on k.id = s.course_id where s.state = 'refused');
  if v_all > 60 then raise exception 'CF-247 s1490: % grade-table candidates, more than the 60 this change was sized for; nothing changed', v_all; end if;  -- fixed: one-off application bound
  for p in select distinct k.provider_id from pipeline.aer_read_supersessions s join catalogue.courses k on k.id = s.course_id where s.state = 'refused' loop
    select count(*), md5(string_agg(c.item_id::text || ':' || c.content_hash, ',' order by c.item_id)) into v_n, v_md5 from security.aer_matrix_route_candidates_v2(p.provider_id) c;
    if v_n > 0 then
      perform security.aer_matrix_route_attach_v2(p.provider_id, v_n, v_md5, 'CF-247 s1490 (prompt 2 Dec 2026 20:30 AEDT): qualification-table course page from its refused corrected read (rows over the limit, mostly minimum grades), held for a Platform Admin activation');
      insert into s1490_applied values (p.provider_id, v_n);
    end if;
  end loop;
  raise notice 'CF-247 s1490: % grade-table pages mapped as held matrix sources at % providers', (select coalesce(sum(mapped), 0) from s1490_applied), (select count(*) from s1490_applied);
end $apply$;

do $p$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1490_before;
  if (select coalesce(sum(mapped), 0) from s1490_applied) = 0 then raise exception 'post-check: no grade-table page was mapped'; end if;
  if exists (select 1 from pipeline.aer_matrix_route m join pipeline.entry_matrix_sources e on e.id = m.source_id
              where m.reason like 'CF-247 s1490%' and (m.state <> 'held' or e.status <> 'inactive')) then raise exception 'post-check: a mapped page is not held and inactive'; end if;
  if (select count(*) from pipeline.entry_matrix_sources where status <> 'inactive') <> b.live_sources then raise exception 'post-check: a live matrix source changed'; end if;
  if (select count(*) from pipeline.layer4_review_items where status = 'pending') <> b.l4_pending then raise exception 'post-check: a Layer 4 item changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron
     or (select count(*) from catalogue.course_entry_requirements where status = 'active') <> b.active_rows then raise exception 'post-check: locks, cron or admitted rows changed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
end $p$;
