-- CF-247 s2167 Engine-Writers (fees): the fee writers accept a signed read of the switched-on fees module's declared view of the course's bound
-- page as they accept the bound page itself (COORD-S1 release 147, P0, 23 Dec 2026 22:06 AEDT).
--   * Fault (live, 23 Dec 2026 22:05 AEDT). Release 142 (s2161) gave the intake writers the module's declared view (page_view data_path or query).
--     The fee writers still join a read to a course only through the bound page's own evidence (pipeline.coverage_course_pages.status = 'bound'):
--       - security.reader_job_admit_fees_v1 (the row builder for the native GDAM fee writer) joins the read to a bound page by evidence id;
--       - security.reader_job_admit_fees_governed_v2 (the governed route, also run by the Admit now cycle through security.mdg_cycle_admit_v1)
--         finds no course and answers "no fee readings".
--     A fees module whose proved values are read from its declared view of the bound page writes nothing, and no configuration key routes a read
--     of the view to the course (RULE 0 §4).
--   * Fix:
--       - security.field_view_bound_course_v1(module, job, evidence, output), module fees or intakes: the one course whose bound page's declared view
--         (the switched-on version of that module) this stored copy is, or null. Every condition of s2161 holds:
--           * the copy is not itself a bound page (that is the unchanged route);
--           * the job holds a fenced (signed) item of this copy whose result is a successful read of these exact bytes (result sha = the stored
--             copy's content hash);
--           * the job ran under the university's switched-on version of the module (its number, or the same full mapping digest);
--           * that version declares a page_view of type data_path or query; the copy's address is the university's own host;
--           * the read reports the international view as JSON true;
--           * the copy's address is that view of the bound page (security.d74_same_course_page_v2; data_path: the switched-on template built from
--             the bound link's last path segment, security.page_view_data_path_rx_v1, year segment rule as in d74; query:
--             security.page_view_declared_v1);
--           * the read names the course: for fees the read's own CRICOS code is the course's own (the fee writer's unchanged identity rule); for
--             intakes security.intake_read_names_course_v1 as in s2161;
--           * exactly one bound course passes (two or more: none, a gap rather than a guess).
--         For fees a read with no fee object is named for no course.
--       - security.reader_job_admit_fees_v1 and security.reader_job_admit_fees_governed_v2 take a read for the bound page's course, or for the course
--         security.field_view_bound_course_v1('fees', …) names. The row keeps the view copy as its evidence, and its notes and the writer's answer
--         (declared_view_rows) name both the bound page and the view copy. Every other gate is unchanged: write scope, own code, year, typed gate,
--         fee-list year proof (release 115b), C26, C27, approved source, locks, fence, C29, C30. The course link stays the bound page.
--   * The intake writers are not edited (they keep security.intake_view_bound_course_v1 from s2161).
--   * Live definitions edited (read 23 Dec 2026 22:30 AEDT; the migration stops if any differs):
--       security.reader_job_admit_fees_v1(uuid,jsonb)                    definition md5 55d63c69c38fa1a35ae0c0b2f49d5916
--       security.reader_job_admit_fees_governed_v2(uuid,text,uuid[])     definition md5 9e31896873d3ce130d514be19123a105
-- No catalogue value: no university, address, template, marker, course code, amount, date or period phrase in this file. No value is written by
-- this migration. G3 untouched (no writer is on the consumer surface). Nothing dropped or deleted. No job, schedule or setting. No temporary object.
-- Replaces: the bound-page-only evidence join in security.reader_job_admit_fees_v1 and security.reader_job_admit_fees_governed_v2
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2167-fee-writers-declared-view-reads-contract.spec.mjs; rolled-back database test
-- supabase/tests/s2167_fee_writers_declared_view_reads.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.field_view_bound_course_v1(p_module text, p_job uuid, p_evidence uuid, p_output jsonb)
returns uuid
language plpgsql
stable
security definer
set search_path to ''
as $fn$
declare a pipeline.evidence_artifacts; v_prov uuid; v_act int; v_act_sha text; v_pv jsonb; v_mp jsonb; v_yr text; v_path text; v_hits uuid[];
begin
  if p_module is null or p_module not in ('fees', 'intakes') or p_job is null or p_evidence is null or p_output is null then return null; end if;
  -- a fee read without a fee object names no course for the fee writers
  if p_module = 'fees' and jsonb_typeof(p_output -> 'fee') is distinct from 'object' then return null; end if;
  -- the view's marker: the read reports the international view
  if p_output -> 'international_view' is distinct from 'true'::jsonb then return null; end if;
  -- a copy that is itself a bound page takes the unchanged route
  if exists (select 1 from pipeline.coverage_course_pages b where b.evidence_id = p_evidence and b.status = 'bound') then return null; end if;
  select * into a from pipeline.evidence_artifacts e where e.id = p_evidence;
  if a.id is null or a.content_hash is null or nullif(btrim(coalesce(a.source_url, '')), '') is null then return null; end if;
  -- a fenced (signed) item of this copy in this job, whose result is a successful read of these exact stored bytes
  if not exists (select 1 from pipeline.reader_job_items it
                   join pipeline.reader_job_results r on r.evidence_id = it.evidence_id and r.route = it.route and r.reader_version = it.result_reader_version
                  where it.job_id = p_job and it.evidence_id = p_evidence and it.fenced
                    and r.status = 'ok' and r.evidence_sha256 = a.content_hash) then
    return null;
  end if;
  -- the university: the copy's own entity (a university, or a course of it)
  v_prov := coalesce((select p.id from catalogue.providers p where p.id = a.entity_id),
                     (select c.provider_id from catalogue.courses c where c.id = a.entity_id));
  if v_prov is null then return null; end if;
  -- the switched-on version of the module, its declared view, and the job's manifest under it (number or the same full digest)
  select s.active_version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex'), v.mapping -> 'page_view' into v_act, v_act_sha, v_pv
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
   where s.provider_id = v_prov and s.module = p_module and s.active_version is not null;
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
     and case when p_module = 'fees'
              then nullif(btrim(coalesce(c.course_code, '')), '') is not null and upper(coalesce(p_output ->> 'cricos', '')) = upper(btrim(c.course_code))
              else security.intake_read_names_course_v1(g.course_id, c.course_code, p_output, g.url) end;
  if coalesce(cardinality(v_hits), 0) <> 1 then return null; end if;
  return v_hits[1];
end $fn$;
revoke all on function security.field_view_bound_course_v1(text, uuid, uuid, jsonb) from public, anon, authenticated;
comment on function security.field_view_bound_course_v1(text, uuid, uuid, jsonb) is 'CF-247 s2167 (release 147): the one course whose bound page''s declared view (switched-on fees or intakes module, page_view data_path or query) this stored copy is, read signed and fenced in the job under that version, international view, own host, the course''s own code printed (fees: the read''s own CRICOS); else null.';

-- security.reader_job_admit_fees_v1: the row builder takes the bound page's course, or the course whose switched-on fees view this signed copy is
do $ed$
declare v_sig regprocedure := 'security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure;
        v_def text := replace(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure), chr(13), '');
        v_old text[] := array[
$o1$    select r.output, r.evidence_id, r.recorded_at, g.course_id, c.provider_id,
$o1$,
$o2$      join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
$o2$,
$o3$           'read_at', k.recorded_at,
$o3$,
$o4$           'notes', case when k.sy then$o4$,
$o5$  return v_out || jsonb_build_object('page_fee_year_held', v_held);$o5$];
        v_new text[] := array[
$n1$    select r.output, r.evidence_id, r.recorded_at, g.course_id, c.provider_id, g.bound_evidence_id, g.bound_url,
$n1$,
$n2$      -- CF-247 s2167 (release 147): the course's bound page, or the bound page whose switched-on fees view this signed copy is
      join lateral (select g0.course_id, g0.evidence_id bound_evidence_id, g0.url bound_url
                      from pipeline.coverage_course_pages g0 where g0.evidence_id = r.evidence_id and g0.status = 'bound'
                    union all
                    (select g1.course_id, g1.evidence_id, g1.url
                       from (select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) cid) vw
                       join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound'
                      order by g1.bound_at desc nulls last limit 1)) g on true
$n2$,
$n3$           'read_at', k.recorded_at, 'bound_evidence_id', k.bound_evidence_id,
$n3$,
$n4$           'notes', case when k.evidence_id is distinct from k.bound_evidence_id
                         then 'declared fees view of the bound page ' || coalesce(k.bound_url, '') || ' (evidence ' || coalesce(k.bound_evidence_id::text, '')
                              || '), read from the stored copy ' || k.evidence_id::text || ' | ' else '' end
                    || case when k.sy then$n4$,
$n5$  -- CF-247 s2167 (release 147): the rows read from a declared view name both the view copy and the bound page
  return v_out || jsonb_build_object('page_fee_year_held', v_held,
    'declared_view_rows', coalesce((select jsonb_agg(jsonb_build_object('course_id', w->>'course_id', 'view_evidence_id', w->>'evidence_id',
                                                                        'bound_evidence_id', w->>'bound_evidence_id'))
                                      from jsonb_array_elements(v_rows) w where w->>'evidence_id' is distinct from w->>'bound_evidence_id'), '[]'::jsonb));$n5$];
        v_c int; i int;
begin
  if md5(v_def) <> '55d63c69c38fa1a35ae0c0b2f49d5916' then raise exception 's2167 pre-check: % changed since it was read (definition md5 %)', v_sig, md5(v_def); end if;
  for i in 1 .. array_length(v_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]);
    if v_c <> 1 then raise exception 's2167 pre-check: %: fragment % must occur exactly once (found %)', v_sig, i, v_c; end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
end $ed$;

-- security.reader_job_admit_fees_governed_v2: the governed route (and the Admit now cycle) finds the course of a declared-view read
do $ed$
declare v_sig regprocedure := 'security.reader_job_admit_fees_governed_v2(uuid,text,uuid[])'::regprocedure;
        v_def text := replace(pg_get_functiondef('security.reader_job_admit_fees_governed_v2(uuid,text,uuid[])'::regprocedure), chr(13), '');
        v_old text := $o1$    from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
   where r.job_id = p_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object';$o1$;
        v_new text := $n1$    from pipeline.reader_job_item_results r
    -- CF-247 s2167 (release 147): the bound page's course, or the course whose switched-on fees view this signed copy is
    cross join lateral (select g0.course_id from pipeline.coverage_course_pages g0 where g0.evidence_id = r.evidence_id and g0.status = 'bound'
                        union all
                        select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output)) g
   where r.job_id = p_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and g.course_id is not null;$n1$;
        v_c int;
begin
  if md5(v_def) <> '9e31896873d3ce130d514be19123a105' then raise exception 's2167 pre-check: % changed since it was read (definition md5 %)', v_sig, md5(v_def); end if;
  v_c := (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old);
  if v_c <> 1 then raise exception 's2167 pre-check: %: the bound-page join must occur exactly once (found %)', v_sig, v_c; end if;
  execute replace(v_def, v_old, v_new);
end $ed$;

-- read-back
do $rb$
declare w text := pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure);
        g text := pg_get_functiondef('security.reader_job_admit_fees_governed_v2(uuid,text,uuid[])'::regprocedure);
begin
  if strpos(w, 'security.field_view_bound_course_v1(''fees'', r.job_id, r.evidence_id, r.output) cid') = 0
     or strpos(w, '''declared_view_rows''') = 0 or strpos(w, '''bound_evidence_id'', k.bound_evidence_id') = 0 then
    raise exception 's2167 read-back: security.reader_job_admit_fees_v1 does not take declared-view reads'; end if;
  if strpos(g, 'select security.field_view_bound_course_v1(''fees'', r.job_id, r.evidence_id, r.output)) g') = 0 then
    raise exception 's2167 read-back: security.reader_job_admit_fees_governed_v2 does not take declared-view reads'; end if;
end $rb$;
