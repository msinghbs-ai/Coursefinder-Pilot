-- CF-247 s1394 (30 Nov 2026, S1-Build; PC-20261130-0804-S1-REVIEW, hourly measurement 08:40 AEDT): course page search probes a provider before it
-- spends on it. Measured over 7 days (2,072 title searches): 239 of 312 providers searched never found a page and took 1,238 searches (60%); of the
-- 73 providers that found pages, 68 found their first by the third search and 71 by the fifth (only 3 of 217 found pages came later). In the hour to
-- 08:40 AEDT, 182 searches found 6 pages: the picker sent five searches of a provider at once, so the stops could act only after they were paid.
--   1. A provider with search.misses_in_row_stop (5) title searches in the stop window and no page found in it stops (security.fc_search_stopped_for_v1
--      and security.fc_search_stopped_v1), until Search again or the window ends. A provider that has found pages is never stopped by this rule.
--   2. The picker (public.svc_course_link_search_next) takes at most search.unproven_per_run (1) search a run of a provider with no page found yet in
--      the window and no read page ever, and none while one of its searches is in flight; a search a person asked for is never held by this.
-- Firecrawl limits, the US$5 combined ceiling, target rules and the other stops are unchanged.
-- Replaces: security.fc_search_stopped_for_v1, security.fc_search_stopped_v1, public.svc_course_link_search_next (probe-first pacing)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('security.fc_search_stopped_for_v1(uuid)'::regprocedure)) <> '620794dc018e8fa4fd0774bce3930722'
     or md5(pg_get_functiondef('security.fc_search_stopped_v1()'::regprocedure)) <> 'fc25958e9b39ba4cb6ab6790e0d287dc'
     or md5(pg_get_functiondef('public.svc_course_link_search_next(integer)'::regprocedure)) <> '62aa37549014a73aec51ba45545bfddb' then
    raise exception 'CF-247 s1394: a course search function is not the expected live definition';
  end if;
end $g$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'search.misses_in_row_stop', 'Course-page search: stop a provider that finds nothing after',
   'A provider''s course page search stops (until Search again, or the search stop window) when it has had this many title searches in the window and none found a page. A provider that has found pages is not stopped by this rule.',
   'number', to_jsonb(5), 2, 50, 'searches', 1190, 'Course search', 'security.fc_search_stopped_for_v1, security.fc_search_stopped_v1', 'CF-247 s1394 (PC-20261130-0804-S1-REVIEW)'),
  ('pipeline', 'search.unproven_per_run', 'Course-page search: searches a run for a provider with no page found yet',
   'Until a provider has a page found (in the search stop window) or a read course page, the picker takes at most this many of its searches a run, and none while one is in flight, so the stops act before more credits are spent. A search a person asked for is not held.',
   'number', to_jsonb(1), 1, 20, 'searches', 1191, 'Course search', 'public.svc_course_link_search_next', 'CF-247 s1394 (PC-20261130-0804-S1-REVIEW)')
on conflict do nothing;

create function pg_temp.s1394_patch(p_fn text, p_old text, p_new text) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure);
begin
  if (length(d) - length(replace(d, p_old, ''))) / length(p_old) <> 1 then raise exception 's1394: the anchor in % does not occur exactly once', p_fn; end if;
  execute replace(d, p_old, p_new);
end $f$;

select pg_temp.s1394_patch('security.fc_search_stopped_for_v1(uuid)',
  $o$    -- s1392: the latest search.unreadable_in_row_stop title-search pages are all unreadable and none was read$o$,
  $n$    -- s1394: search.misses_in_row_stop title searches in the window and none found a page
    coalesce((select count(*) >= security.pipeline_num_v1('search.misses_in_row_stop', 5)::int and count(*) filter (where s.state in ('found', 'verified')) = 0
                from pipeline.course_link_search s, w
               where s.provider_id = p_provider and s.stage = 'title' and s.state in ('none', 'found', 'verified') and s.done_at > w.since), false)
  or
    -- s1392: the latest search.unreadable_in_row_stop title-search pages are all unreadable and none was read$n$);

select pg_temp.s1394_patch('security.fc_search_stopped_v1()',
  $o$      union
      select y.provider_id, count(*) n, min(y.bound_at) since$o$,
  $n$      union
      -- s1394: search.misses_in_row_stop title searches in the window and none found a page
      select m.provider_id, count(*) n, min(m.done_at) since
        from pipeline.course_link_search m
       where m.stage = 'title' and m.state in ('none', 'found', 'verified')
         and m.done_at > now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int)
         and m.done_at > coalesce((select max(r.resumed_at) from pipeline.firecrawl_search_resumes r where r.provider_id = m.provider_id), '-infinity'::timestamptz)
       group by m.provider_id
      having count(*) >= security.pipeline_num_v1('search.misses_in_row_stop', 5)::int and count(*) filter (where m.state in ('found', 'verified')) = 0
      union
      select y.provider_id, count(*) n, min(y.bound_at) since$n$);

select pg_temp.s1394_patch('public.svc_course_link_search_next(integer)',
  $o$    v_ids := v_ids || v_r.course_id;
  end loop;$o$,
  $n$    -- s1394: a provider with no page found yet (in the search stop window) and no read page is probed one search at a time: at most
    -- search.unproven_per_run in a run and none while one of its searches is in flight, so the stops act before more credits are spent
    if not (v_pv -> v_k ? 'unproven') then
      v_pv := jsonb_set(v_pv, array[v_k], (v_pv -> v_k) || jsonb_build_object(
        'unproven', not exists (select 1 from pipeline.course_link_search s2 where s2.provider_id = v_r.provider_id and s2.state in ('found', 'verified')
                                 and s2.done_at > greatest(now() - make_interval(days => security.fc_setting_num_v1('search_stop_window_days', 7)::int),
                                                           coalesce((select max(r.resumed_at) from pipeline.firecrawl_search_resumes r where r.provider_id = v_r.provider_id), '-infinity'::timestamptz)))
                    and not exists (select 1 from pipeline.coverage_course_pages pg where pg.provider_id = v_r.provider_id and pg.status = 'bound' and pg.read_status = 'read'),
        'inflight', exists (select 1 from pipeline.course_link_search s3 where s3.provider_id = v_r.provider_id and s3.state = 'sent'
                             and s3.sent_at > now() - interval '30 minutes'),  -- fixed: a search lost in flight stops holding its provider
        'n', 0));
    end if;
    if v_r.requested_at is null and coalesce((v_pv -> v_k ->> 'unproven')::boolean, false)
       and (coalesce((v_pv -> v_k ->> 'inflight')::boolean, false) or coalesce((v_pv -> v_k ->> 'n')::int, 0) >= security.pipeline_num_v1('search.unproven_per_run', 1)::int) then
      continue;
    end if;
    v_pv := jsonb_set(v_pv, array[v_k, 'n'], to_jsonb(coalesce((v_pv -> v_k ->> 'n')::int, 0) + 1));
    v_ids := v_ids || v_r.course_id;
  end loop;$n$);

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
end $post$;
