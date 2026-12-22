-- CF-247 s2161 Engine-Writers (intakes): the intake writers accept a signed read of the switched-on intakes module's declared view of the course's
-- bound page as they accept the bound page itself (COORD-S1 release 142, P0, 22 Dec 2026 18:54 AEDT).
--   * Fault (live, 22 Dec 2026 18:52 AEDT). A university's intakes module may declare a view of the course page (page_view, type data_path or
--     query: for example the course's own application tab, read with the international audience). Its signed fields_v1 reads of those stored
--     copies print the course's own code and dated rows on the calendar, but every intake writer takes only evidence that is the course's bound
--     page (pipeline.coverage_course_pages.status = 'bound'):
--       - security.reader_job_admit_intakes_v1 (the cycle writer, also run by Admit now's insert path) joins the read to a bound page by evidence id;
--       - security.reader_job_admit_intakes_governed_v2 finds no course and answers "no intake readings";
--       - security.admit_now_intakes_v1 (insert path) looks only at reads of the bound page's own bytes.
--     The bound page stays the overview (the official link and the fee page), so rebinding is not the fix, and no configuration key routes a read
--     of the view to the course (RULE 0 §4): the module's proved values write nothing.
--   * Fix:
--       - security.intake_view_bound_course_v1(job, evidence, output) names the one course whose bound page's declared view this stored copy is,
--         or null. Every condition must hold:
--           * the copy is not itself a bound page (that is the unchanged route);
--           * the read is a successful, fenced (signed) read of these exact bytes in that job (result sha = the stored copy's content hash);
--           * the job ran under the university's switched-on intakes version (its number, or the same full mapping digest);
--           * that version declares a page_view of type data_path or query; the copy's address is the university's own host;
--           * the read reports the international view as JSON true (for a data_path view the reader sets it only when the view's marker is
--             printed);
--           * the copy's address is that view of the bound page: security.d74_same_course_page_v2 (the same own host as the bound link, the path
--             never loosened), and for data_path its path matches the switched-on version's template built from the bound link's last path segment
--             (security.page_view_data_path_rx_v1, the year segment rule all.path_year_segment applied as in d74), for query
--             security.page_view_declared_v1;
--           * the read names the course (security.intake_read_names_course_v1 with the bound link: its own code, or its signed cricos_codes under
--             the page identity check);
--           * exactly one bound course passes (two or more: none, a gap rather than a guess).
--       - security.intake_view_reads_v1(course): the newest such signed read of the course's declared-view copies (one row or none).
--       - security.reader_job_admit_intakes_v1 and security.reader_job_admit_intakes_governed_v2 take a read for the bound page's course, or for
--         the course intake_view_bound_course_v1 names. The row keeps the view copy as its evidence. Every other gate is unchanged: write scope,
--         typed gate, audience, year, calendar scope, Rule B, module switch, fence.
--       - security.admit_now_intakes_v1 (insert path, a course with no active intake row): the course's newest view read is taken when it read
--         intakes; otherwise the newest read of the bound page as before (a view read that read no intakes never displaces the bound page's
--         read). The same signed, read-status, own-code, international and read_due_v1 gates apply to both.
--   * Live definitions edited (read 22 Dec 2026 19:20 AEDT; the migration stops if any differs):
--       security.reader_job_admit_intakes_v1(uuid,jsonb)                 definition md5 693686c77b54470ec58f8881a2943e87
--       security.reader_job_admit_intakes_governed_v2(uuid,text,uuid[])  definition md5 9562c4e44b6f584a70b68f7759960624
--       security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)            definition md5 5bdb7fa678758ff26edb52bafca398ab
-- No catalogue value: no university, address, template, marker, course code, date or period phrase in this file. No value is written by this
-- migration. G3 untouched (no writer is on the consumer surface). Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the bound-page-only evidence join in security.reader_job_admit_intakes_v1, security.reader_job_admit_intakes_governed_v2 and the
--   insert path of security.admit_now_intakes_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2161-intake-writers-declared-view-reads-contract.spec.mjs; rolled-back database test
-- supabase/tests/s2161_intake_writers_declared_view_reads.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.intake_view_bound_course_v1(p_job uuid, p_evidence uuid, p_output jsonb)
returns uuid
language plpgsql
stable
security definer
set search_path to ''
as $fn$
declare a pipeline.evidence_artifacts; v_prov uuid; v_act int; v_act_sha text; v_pv jsonb; v_mp jsonb; v_yr text; v_path text; v_hits uuid[];
begin
  if p_job is null or p_evidence is null or p_output is null then return null; end if;
  -- the view's marker: the read reports the international view
  if p_output -> 'international_view' is distinct from 'true'::jsonb then return null; end if;
  -- a copy that is itself a bound page takes the unchanged route
  if exists (select 1 from pipeline.coverage_course_pages b where b.evidence_id = p_evidence and b.status = 'bound') then return null; end if;
  select * into a from pipeline.evidence_artifacts e where e.id = p_evidence;
  if a.id is null or a.content_hash is null or nullif(btrim(coalesce(a.source_url, '')), '') is null then return null; end if;
  -- a successful, fenced read of these exact stored bytes in this job
  if not exists (select 1 from pipeline.reader_job_results r
                   join pipeline.reader_job_items it on it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                                                    and it.result_reader_version = r.reader_version and it.fenced
                  where r.job_id = p_job and r.evidence_id = p_evidence and r.status = 'ok' and r.evidence_sha256 = a.content_hash) then
    return null;
  end if;
  -- the university: the copy's own entity (a university, or a course of it)
  v_prov := coalesce((select p.id from catalogue.providers p where p.id = a.entity_id),
                     (select c.provider_id from catalogue.courses c where c.id = a.entity_id));
  if v_prov is null then return null; end if;
  -- the switched-on intakes version, its declared view, and the job's manifest under it (number or the same full digest)
  select s.active_version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex'), v.mapping -> 'page_view' into v_act, v_act_sha, v_pv
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
   where s.provider_id = v_prov and s.module = 'intakes' and s.active_version is not null;
  if v_act is null or jsonb_typeof(v_pv) is distinct from 'object' or coalesce(v_pv ->> 'type', '') not in ('data_path', 'query') then return null; end if;
  select x into v_mp from pipeline.reader_job_manifests m,
         jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) x
   where m.job_id = p_job and x ->> 'provider_id' = v_prov::text limit 1;
  if v_mp is null or not (v_mp ->> 'mapping_version' = v_act::text or v_mp ->> 'mapping_sha256' = v_act_sha) then return null; end if;
  if security.provider_page_host_v1(v_prov, a.source_url) is distinct from 'own' then return null; end if;
  if v_pv ->> 'type' = 'query' and not security.page_view_declared_v1(v_prov, a.source_url) then return null; end if;
  v_yr := coalesce(security.reader_rule_v1(v_prov, 'all', 'path_year_segment', to_jsonb('exact'::text)) #>> '{}', 'exact');
  v_path := regexp_replace(lower(coalesce(substring(split_part(split_part(a.source_url, '#', 1), '?', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '');
  select array_agg(distinct g.course_id) into v_hits
    from pipeline.coverage_course_pages g
    join catalogue.courses c on c.id = g.course_id
    cross join lateral (select substring(case when v_yr = 'ignored' then regexp_replace(b.p, '/20[0-9]{2}$', '') else b.p end  -- fixed: a year path segment is four digits
                                         from '/([^/]+)$') s
                          from (select regexp_replace(lower(coalesce(substring(split_part(split_part(g.url, '#', 1), '?', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '') p) b) sl
   where g.provider_id = v_prov and g.status = 'bound' and g.evidence_id is distinct from p_evidence
     and sl.s is not null and position('/' || sl.s || '/' in v_path || '/') > 0
     and security.d74_same_course_page_v2(v_prov, g.url, a.source_url)
     and (v_pv ->> 'type' <> 'data_path' or v_path ~ coalesce(security.page_view_data_path_rx_v1(v_pv ->> 'template', sl.s), '^$.'))
     and security.intake_read_names_course_v1(g.course_id, c.course_code, p_output, g.url);
  if coalesce(cardinality(v_hits), 0) <> 1 then return null; end if;
  return v_hits[1];
end $fn$;
revoke all on function security.intake_view_bound_course_v1(uuid, uuid, jsonb) from public, anon, authenticated;
comment on function security.intake_view_bound_course_v1(uuid, uuid, jsonb) is 'CF-247 s2161 (release 142): the one course whose bound page''s declared view (switched-on intakes module, page_view data_path or query) this stored copy is, read signed and fenced in the job under that version, international view, own host, own code printed; else null.';

create or replace function security.intake_view_reads_v1(p_course uuid)
returns table (job_id uuid, evidence_id uuid, output jsonb, recorded_at timestamptz)
language plpgsql
stable
security definer
set search_path to ''
as $fn$
declare g pipeline.coverage_course_pages; v_pv jsonb; v_pre text; v_yr text; v_slug text; x record;
begin
  select * into g from pipeline.coverage_course_pages b where b.course_id = p_course and b.status = 'bound' and b.evidence_id is not null
   order by b.bound_at desc nulls last limit 1;
  if g.course_id is null or nullif(btrim(coalesce(g.url, '')), '') is null then return; end if;
  select v.mapping -> 'page_view' into v_pv
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
   where s.provider_id = g.provider_id and s.module = 'intakes' and s.active_version is not null;
  if jsonb_typeof(v_pv) is distinct from 'object' or coalesce(v_pv ->> 'type', '') not in ('data_path', 'query') then return; end if;
  -- the copies' common address prefix: the bound link's host and the template's literal start (data_path), or the bound link's own path (query)
  v_pre := case when v_pv ->> 'type' = 'data_path'
                then 'https://' || lower(coalesce(substring(g.url from '^https?://([^/?#]+)'), '')) || lower(coalesce(substring(v_pv ->> 'template' from '^([^{]*)'), ''))
                else regexp_replace(lower(split_part(split_part(g.url, '#', 1), '?', 1)), '^http://', 'https://') end;
  if v_pre !~ '^https://[^/]+/' then return; end if;
  -- the bound link's last path segment (the year segment rule applied as in security.d74_same_course_page_v2): every view copy's path holds it
  v_yr := coalesce(security.reader_rule_v1(g.provider_id, 'all', 'path_year_segment', to_jsonb('exact'::text)) #>> '{}', 'exact');
  v_slug := substring((select case when v_yr = 'ignored' then regexp_replace(b.p, '/20[0-9]{2}$', '') else b.p end  -- fixed: a year path segment is four digits
                         from (select regexp_replace(lower(coalesce(substring(split_part(split_part(g.url, '#', 1), '?', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '') p) b)
                      from '/([^/]+)$');
  if v_slug is null then return; end if;
  -- newest first; the first read that security.intake_view_bound_course_v1 names for this course is returned
  for x in
    select r.job_id, r.evidence_id, r.output, r.recorded_at
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     where lower(e.source_url) ~>=~ v_pre and lower(e.source_url) ~<~ (v_pre || chr(1114111))  -- fixed: the highest code point closes the prefix range
       and position('/' || v_slug || '/' in regexp_replace(lower(split_part(split_part(e.source_url, '#', 1), '?', 1)), '/+$', '') || '/') > 0
       and e.id is distinct from g.evidence_id
     order by r.recorded_at desc
  loop
    if security.intake_view_bound_course_v1(x.job_id, x.evidence_id, x.output) = p_course then
      job_id := x.job_id; evidence_id := x.evidence_id; output := x.output; recorded_at := x.recorded_at;
      return next; return;
    end if;
  end loop;
end $fn$;
revoke all on function security.intake_view_reads_v1(uuid) from public, anon, authenticated;
comment on function security.intake_view_reads_v1(uuid) is 'CF-247 s2161 (release 142): the newest signed fields_v1 read of a course''s declared-view copies (security.intake_view_bound_course_v1 names the course), one row or none.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2161 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2161 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, '693686c77b54470ec58f8881a2943e87',
  array[
$oa$      join pipeline.coverage_course_pages g on g.evidence_id = res.evidence_id and g.status = 'bound'
$oa$],
  array[
$na$      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
$na$]);

select pg_temp.cf_edit_def('security.reader_job_admit_intakes_governed_v2(uuid,text,uuid[])'::regprocedure, '9562c4e44b6f584a70b68f7759960624',
  array[
$ob$    from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
   where r.job_id = p_job and r.status = 'ok' and r.output->>'intake_status' = 'read';$ob$],
  array[
$nb$    from pipeline.reader_job_item_results r
    -- CF-247 s2161 (release 142): the bound page's course, or the course whose switched-on intakes view this signed copy is
    cross join lateral (select g0.course_id from pipeline.coverage_course_pages g0 where g0.evidence_id = r.evidence_id and g0.status = 'bound'
                        union all
                        select security.intake_view_bound_course_v1(r.job_id, r.evidence_id, r.output)) g
   where r.job_id = p_job and r.status = 'ok' and r.output->>'intake_status' = 'read' and g.course_id is not null;$nb$]);

select pg_temp.cf_edit_def('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, '5bdb7fa678758ff26edb52bafca398ab',
  array[
$oc$        from (select distinct on (g.course_id) g.course_id, r.job_id, r.output, c.course_code, c.provider_id, g.evidence_id, g.url,
                     exists (select 1 from pipeline.reader_job_items i where i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route
                               and i.result_reader_version = r.reader_version and i.fenced) signed
                from pipeline.coverage_course_pages g
                join catalogue.courses c on c.id = g.course_id
                join pipeline.evidence_artifacts e on e.id = g.evidence_id
                join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
               where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null
               order by g.course_id, r.recorded_at desc) z$oc$],
  array[
$nc$        -- CF-247 s2161 (release 142): or the course's newest signed read of its switched-on intakes view, taken first when it read intakes
        -- (a view read that read none never displaces the bound page's read)
        from (select distinct on (q.course_id) q.course_id, q.job_id, q.output, q.course_code, q.provider_id, q.evidence_id, q.url, q.signed
                from (select g.course_id, r.job_id, r.output, c.course_code, c.provider_id, g.evidence_id, g.url, r.recorded_at, 1 rank,
                             exists (select 1 from pipeline.reader_job_items i where i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route
                                       and i.result_reader_version = r.reader_version and i.fenced) signed
                        from pipeline.coverage_course_pages g
                        join catalogue.courses c on c.id = g.course_id
                        join pipeline.evidence_artifacts e on e.id = g.evidence_id
                        join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
                       where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null
                      union all
                      select g.course_id, vr.job_id, vr.output, c.course_code, c.provider_id, vr.evidence_id, g.url, vr.recorded_at,
                             case when vr.output->>'intake_status' = 'read' then 0 else 2 end, true
                        from pipeline.coverage_course_pages g
                        join catalogue.courses c on c.id = g.course_id
                        cross join lateral security.intake_view_reads_v1(g.course_id) vr
                       where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null) q
               order by q.course_id, q.rank, q.recorded_at desc) z$nc$]);

-- read-back
do $rb$
declare w text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
        g text := pg_get_functiondef('security.reader_job_admit_intakes_governed_v2(uuid,text,uuid[])'::regprocedure);
        a text := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
begin
  if strpos(w, 'security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid') = 0 then
    raise exception 's2161 read-back: security.reader_job_admit_intakes_v1 does not take declared-view reads'; end if;
  if strpos(g, 'select security.intake_view_bound_course_v1(r.job_id, r.evidence_id, r.output)) g') = 0 then
    raise exception 's2161 read-back: security.reader_job_admit_intakes_governed_v2 does not take declared-view reads'; end if;
  if strpos(a, 'cross join lateral security.intake_view_reads_v1(g.course_id) vr') = 0 or strpos(a, 'order by q.course_id, q.rank, q.recorded_at desc) z') = 0 then
    raise exception 's2161 read-back: security.admit_now_intakes_v1 does not take declared-view reads'; end if;
end $rb$;
