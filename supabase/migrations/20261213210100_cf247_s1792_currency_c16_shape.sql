-- CF-247 s1792 (S1-Build, 7 Dec 2026; COORD-20261207-376, S1ADMINUI-20261207-001): contract C16 exactly as the Maintenance & freshness screen
--   reads it, so the screen (Pilot #2072) needs no change. public.admin_currency_summary_v1 keeps every s1790 field and adds:
--   - without a university: last_run_at (the last finished validator run), codes[].step, totals.open as a number and totals.by_code;
--   - with a university: provider.id, total (courses with open notes), notes[].year, and evidence.international_url: the note's address
--     at the university's declared international view (active mapping page_view: the address when it already carries the declared query or
--     suffix; the address with the declared query pair added when it does not; otherwise none, and the screen says the view is not proven).
-- Replaces: public.admin_currency_summary_v1 (f7c0f011…, s1790), same arguments and result type.
-- Retires: nothing.
-- One function replaced. No table, setting, job or consumer API change (G3). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('public.admin_currency_summary_v1(text,uuid,text,integer)'::regprocedure)) not like 'f7c0f011%' then raise exception 's1792 pre-check: currency summary'; end if;
end $pre$;

create or replace function public.admin_currency_summary_v1(p_country text default null, p_provider uuid default null, p_code text default null, p_page integer default 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1790 (contract C16): Maintenance & freshness. s1792: the C16 fields the screen reads (S1ADMINUI-20261207-001, COORD-20261207-376). Without a university: per university, the courses checked, open notes by code, the same
-- counts a day earlier, the engine steps queued and whether the engine is updating. With a university (p_provider): its courses with their
-- open notes (optionally one code) and evidence, paged on the server (currency.admin_page_max a page).
declare v_c text := upper(nullif(btrim(coalesce(p_country, '')), ''));
        v_size int := ceil(security.pipeline_num_v1('currency.admin_page_max', 200))::int;
        v_page int := greatest(coalesce(p_page, 1), 1);
        v_has_yesterday boolean;
        v_pv jsonb; v_q text; v_sfx text;
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then -- fixed: signed Curator or higher (read only)
    raise exception 'Signed Curator or higher required' using errcode = '42501';
  end if;
  if p_code is not null and not exists (select 1 from pipeline.currency_note_codes k where k.code = p_code) then
    raise exception 'INVALID_INPUT: unknown note code' using errcode = '22023';
  end if;
  v_has_yesterday := exists (select 1 from pipeline.currency_runs cr where cr.provider_id is null and cr.finished_at is not null and cr.trigger <> 'rehearsal'
                               and cr.started_at <= now() - interval '1 day'); -- fixed: trend since yesterday

  if p_provider is not null then
    -- the university's declared international view (active mapping page_view): the evidence link opens it where the address can carry it
    select v.mapping->'page_view' into v_pv
      from pipeline.uni_adapters a join pipeline.uni_adapter_mapping_versions v on v.provider_id = a.provider_id and v.version = a.mapping_version
     where a.provider_id = p_provider;
    v_q := case when v_pv->>'type' = 'query' then nullif(btrim(ltrim(v_pv->>'query', '?')), '') end;
    v_sfx := case when v_pv->>'type' = 'intl_url' then nullif(btrim(v_pv->>'suffix'), '') end;
    return (
      with nn as (
        select n.*, k.sort code_sort, k.label code_label
          from pipeline.currency_notes n join pipeline.currency_note_codes k on k.code = n.code
         where n.closed_at is null and n.provider_id = p_provider and n.course_id is not null and (p_code is null or n.code = p_code)
      ), cs as (
        select c.id course_id, coalesce(c.display_title, c.canonical_title) title, c.course_code
          from catalogue.courses c where c.id in (select nn.course_id from nn)
      ), pg as (
        select cs.* from cs order by cs.title nulls last, cs.course_id limit v_size offset (v_page - 1) * v_size
      )
      select jsonb_build_object(
        'observed_at', now(), 'reporting_year', security.d74_reporting_year_v1(),
        'provider', (select jsonb_build_object('id', p.id, 'provider_id', p.id, 'name', p.display_name) from catalogue.providers p where p.id = p_provider),
        'code', p_code, 'page', v_page, 'page_size', v_size, 'total', (select count(*) from cs), 'total_courses', (select count(*) from cs),
        'university_notes', coalesce((select jsonb_agg(jsonb_build_object('code', n.code, 'message', n.message, 'detail', n.detail, 'step', n.engine_step,
                                       'step_state', n.step_state, 'step_ref', n.step_ref, 'opened_at', n.opened_at))
                                       from pipeline.currency_notes n where n.closed_at is null and n.provider_id = p_provider and n.course_id is null), '[]'::jsonb),
        'codes', (select jsonb_agg(jsonb_build_object('code', k.code, 'label', k.label, 'scope', k.scope, 'field', k.field) order by k.sort) from pipeline.currency_note_codes k),
        'courses', coalesce((select jsonb_agg(jsonb_build_object(
            'course_id', pg.course_id, 'title', pg.title, 'code', pg.course_code,
            'notes', (select jsonb_agg(jsonb_build_object(
                         'code', nn.code, 'label', nn.code_label, 'message', nn.message, 'year', (nn.detail->>'year')::int, 'step', nn.engine_step,
                         'step_label', case nn.engine_step when 'relink' then 'Relink the course page' when 'capture_view' then 'Capture the international view'
                                         when 'read_fees' then 'Read fees' when 'read_intakes' then 'Read intakes' when 'run' then 'University workflow run'
                                         when 'adapter' then 'Waiting for an adapter' end,
                         'step_state', nn.step_state, 'step_ref', nn.step_ref, 'opened_at', nn.opened_at, 'detail', nn.detail,
                         'evidence', jsonb_strip_nulls(jsonb_build_object(
                             'url', nn.detail->>'url',
                             'international_url', case
                               when nn.detail->>'url' is null then null
                               when v_q is not null and position(lower(v_q) in lower(nn.detail->>'url')) > 0 then nn.detail->>'url'
                               when v_q is not null and v_q ~* '^[a-z0-9_.-]+=[a-z0-9_.-]+$'
                                 then (nn.detail->>'url') || case when position('?' in (nn.detail->>'url')) > 0 then '&' else '?' end || v_q
                               when v_sfx is not null and position(lower(v_sfx) in lower(nn.detail->>'url')) > 0 then nn.detail->>'url' end,
                             'year', nn.detail->'year', 'reason', nn.detail->>'reason', 'http_status', nn.detail->'http_status',
                             'evidence_id', ea.id, 'page_url', ea.source_url, 'captured_at', ea.captured_at, 'content_hash', ea.content_hash)))
                       order by nn.code_sort)
                        from nn left join pipeline.evidence_artifacts ea on ea.id = (nn.detail->>'evidence_id')::uuid
                       where nn.course_id = pg.course_id))
          order by pg.title nulls last, pg.course_id) from pg), '[]'::jsonb)));
  end if;

  return (
    with prov as (
      select p.id provider_id, p.display_name, rc.iso_alpha2 country, pt.code provider_type
        from catalogue.providers p left join ref.countries rc on rc.id = p.country_id left join ref.provider_types pt on pt.id = p.provider_type_id
       where p.lifecycle_status = 'active' and (v_c is null or rc.iso_alpha2 = v_c)
    ), crs as (
      select c.provider_id, count(*) n from catalogue.courses c join prov on prov.provider_id = c.provider_id
       where c.lifecycle_status = 'active' and c.open_to_international group by c.provider_id
    ), op as (
      select n.provider_id, n.code, n.engine_step, n.step_state, count(*) k,
             count(*) filter (where n.opened_at > now() - interval '1 day') k24 -- fixed: trend since yesterday
        from pipeline.currency_notes n join prov on prov.provider_id = n.provider_id where n.closed_at is null
       group by n.provider_id, n.code, n.engine_step, n.step_state
    ), cl as (
      select n.provider_id, n.code, count(*) k from pipeline.currency_notes n join prov on prov.provider_id = n.provider_id
       where n.closed_at > now() - interval '1 day' and n.opened_at <= now() - interval '1 day' group by n.provider_id, n.code -- fixed: trend since yesterday
    ), byc as (
      select x.provider_id, x.code, sum(x.k) k, sum(x.k24) k24 from op x group by x.provider_id, x.code
    ), yd as (
      select coalesce(b.provider_id, cl.provider_id) provider_id, coalesce(b.code, cl.code) code,
             coalesce(b.k, 0) - coalesce(b.k24, 0) + coalesce(cl.k, 0) k
        from byc b full join cl on cl.provider_id = b.provider_id and cl.code = b.code
    ), eng as (
      select n.provider_id, n.detail->>'last_admission_at' last_at from pipeline.currency_notes n join prov on prov.provider_id = n.provider_id
       where n.closed_at is null and n.code = 'ENGINE_NOT_UPDATING'
    ), uni as (
      select prov.*, coalesce(crs.n, 0) courses,
             exists (select 1 from pipeline.mapping_module_state m where m.provider_id = prov.provider_id and m.active_version is not null) module_active
        from prov left join crs on crs.provider_id = prov.provider_id
       where crs.n is not null or exists (select 1 from op where op.provider_id = prov.provider_id)
    )
    select jsonb_build_object(
      'observed_at', now(),
      'reporting_year', security.d74_reporting_year_v1(),
      'country', v_c,
      'page_size', v_size,
      'last_run_at', (select max(cr.finished_at) from pipeline.currency_runs cr where cr.finished_at is not null and cr.trigger <> 'rehearsal'),
      'last_full_run', (select jsonb_build_object('started_at', cr.started_at, 'seconds', cr.seconds, 'trigger', cr.trigger, 'courses', cr.result->'courses')
                          from pipeline.currency_runs cr where cr.provider_id is null and cr.finished_at is not null and cr.trigger <> 'rehearsal'
                         order by cr.started_at desc limit 1),
      'codes', (select jsonb_agg(jsonb_build_object('code', k.code, 'label', k.label, 'scope', k.scope, 'field', k.field, 'step', k.engine_step, 'engine_step', k.engine_step) order by k.sort)
                  from pipeline.currency_note_codes k),
      'totals', jsonb_build_object(
                   'universities', (select count(*) from uni), 'courses', (select coalesce(sum(uni.courses), 0) from uni),
                   'open', (select coalesce(sum(byc.k), 0) from byc),
                   'by_code', coalesce((select jsonb_object_agg(x.code, x.k) from (select byc.code, sum(byc.k) k from byc group by byc.code) x), '{}'::jsonb),
                   'yesterday', case when v_has_yesterday then coalesce((select jsonb_object_agg(x.code, x.k) from (select yd.code, sum(yd.k) k from yd group by yd.code) x), '{}'::jsonb) end,
                   'opened_24h', coalesce((select jsonb_object_agg(x.code, x.k) from (select byc.code, sum(byc.k24) k from byc group by byc.code having sum(byc.k24) > 0) x), '{}'::jsonb),
                   'closed_24h', coalesce((select jsonb_object_agg(x.code, x.k) from (select cl.code, sum(cl.k) k from cl group by cl.code) x), '{}'::jsonb)),
      'universities', coalesce((select jsonb_agg(jsonb_build_object(
          'provider_id', uni.provider_id, 'name', uni.display_name, 'country', uni.country, 'provider_type', uni.provider_type,
          'courses', uni.courses, 'module_active', uni.module_active,
          'last_checked_at', (select max(cr.started_at) from pipeline.currency_runs cr where cr.finished_at is not null and cr.trigger <> 'rehearsal'
                                and (cr.provider_id is null or cr.provider_id = uni.provider_id)),
          'engine_not_updating', exists (select 1 from eng where eng.provider_id = uni.provider_id),
          'last_admission_at', (select eng.last_at from eng where eng.provider_id = uni.provider_id limit 1),
          'open', coalesce((select jsonb_object_agg(b.code, b.k) from byc b where b.provider_id = uni.provider_id), '{}'::jsonb),
          'open_total', coalesce((select sum(b.k) from byc b where b.provider_id = uni.provider_id), 0),
          'yesterday', case when v_has_yesterday then coalesce((select jsonb_object_agg(y.code, y.k) from yd y where y.provider_id = uni.provider_id), '{}'::jsonb) end,
          'opened_24h', coalesce((select sum(b.k24) from byc b where b.provider_id = uni.provider_id), 0),
          'closed_24h', coalesce((select sum(cl.k) from cl where cl.provider_id = uni.provider_id), 0),
          'queued', coalesce((select jsonb_object_agg(s.engine_step, s.k) from (select op.engine_step, sum(op.k) k from op where op.provider_id = uni.provider_id group by op.engine_step) s), '{}'::jsonb),
          'steps', coalesce((select jsonb_object_agg(s.engine_step, s.states) from (
                      select ss.engine_step, jsonb_object_agg(ss.step_state, ss.k) states
                        from (select op.engine_step, op.step_state, sum(op.k) k from op where op.provider_id = uni.provider_id group by op.engine_step, op.step_state) ss
                       group by ss.engine_step) s), '{}'::jsonb))
        order by (select coalesce(sum(b.k), 0) from byc b where b.provider_id = uni.provider_id) desc, uni.display_name) from uni), '[]'::jsonb)
    ));
end $function$;
comment on function public.admin_currency_summary_v1(text, uuid, text, integer) is
  'CF-247 s1790, s1792 (contract C16): Maintenance & freshness: per university (optionally one country) the open currency notes by code, a day earlier, opened and closed since yesterday and the engine steps queued; with a university, its courses with their notes and evidence, paged. Signed Curator or higher; read only.';
revoke all on function public.admin_currency_summary_v1(text, uuid, text, integer) from public, anon;
grant execute on function public.admin_currency_summary_v1(text, uuid, text, integer) to authenticated;

insert into pipeline.release_records (release, migration_version, functions)
select 's1792', '20261213210100', jsonb_object_agg(f, md5(pg_get_functiondef(f::regprocedure)))
  from unnest(array['public.admin_currency_summary_v1(text,uuid,text,integer)']) f;
