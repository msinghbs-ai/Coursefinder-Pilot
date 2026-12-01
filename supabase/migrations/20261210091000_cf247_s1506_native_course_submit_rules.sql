-- CF-247 s1506 (1 Dec 2026, S1-Build): native module native-l3-course-page submits only what Layer 4 can approve.
-- The Platform Admin approved the first native receipt (CIT 108479H, Layer 4 1eb9a6f2) at 14:45 AEDT; the approval was refused by the incomplete-read
-- gate (E13): the CIT course page is also the bound page of Certificate IV and the Diploma of IT, so its rows cannot be told apart by programme, and the
-- read had two rows while one exact-course row is proposed a course. Nothing was changed; the item stays pending for the Platform Admin.
-- Change (this module's own functions, s1501): the target refuses a course whose bound page is another programme's bound page too, and the registered
-- caller submits only a complete one-row read from a page that is no other programme's; any other read is held with its reason (never submitted).
-- G1: no job. G2: no value. G3: no consumer object (checked). Locks and cron unchanged. No spend.
-- Replaces: security.native_l3_course_page_v1 and public.svc_native_l3_course_target_v1 as created by 20261210050000 (s1501)
-- Retires: nothing

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
end $g$;

create or replace function public.svc_native_l3_course_target_v1(p_course text)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare c record; g record; v_why text;
begin
  select k.id, k.course_code, k.provider_id, k.lifecycle_status, coalesce(k.display_title, k.canonical_title) title, p.display_name provider_name into c
    from catalogue.courses k join catalogue.providers p on p.id = k.provider_id
   where k.id::text = btrim(coalesce(p_course, '')) or upper(k.course_code) = upper(btrim(coalesce(p_course, '')))
   order by (k.id::text = btrim(coalesce(p_course, ''))) desc limit 1;
  if c.id is null then return jsonb_build_object('ok', false, 'error', 'course not found'); end if;
  select b.url, e.id evidence_id, e.source_url, e.storage_path, e.content_hash into g
    from pipeline.coverage_course_pages b join pipeline.evidence_artifacts e on e.id = b.evidence_id
   where b.course_id = c.id and b.status = 'bound' and e.storage_path is not null order by b.bound_at desc nulls last limit 1;
  v_why := case
    when c.lifecycle_status <> 'active' then 'the course is not active'
    when exists (select 1 from catalogue.course_entry_requirements r where r.course_id = c.id and r.status in ('active', 'proposed')) then 'the course already has active or proposed entry rows'
    when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('entry_requirements', 'all')) then 'the course entry requirements are locked'
    when exists (select 1 from pipeline.layer4_review_items o where o.entity_id = c.id and o.field_code = 'course_entry_first_read') then 'an entry read of this course is in Layer 4 or was decided'
    when g.url is null then 'the course has no bound course page held as a copy'
    when exists (select 1 from pipeline.coverage_course_pages o where o.course_id <> c.id and o.status = 'bound'
                    and security.structured_intake_url_v1(o.url) = security.structured_intake_url_v1(g.url)) then 'the course page is also the bound page of another programme (E13: rows cannot be told apart by programme)'
    when not exists (select 1 from pipeline.native_intake_modules m where m.module_key = 'native-l3-course-page' and m.enabled) then 'native-l3-course-page is not enabled'
    end;
  if v_why is not null then return jsonb_build_object('ok', false, 'error', v_why, 'course_id', c.id); end if;
  return jsonb_build_object('ok', true, 'course_id', c.id, 'course_code', c.course_code, 'provider_id', c.provider_id, 'provider_name', c.provider_name, 'title', c.title,
    'page', jsonb_build_object('evidence_id', g.evidence_id, 'source_url', g.source_url, 'bound_url', g.url, 'storage_path', g.storage_path, 'content_hash', g.content_hash),
    'route', security.ai_route_v1('course_entry_requirements'),
    'page_chars', security.pipeline_num_v1('enrich.course_entry_page_chars', 100000));
end $f$;
create or replace function security.native_l3_course_page_v1()
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s1501: registered caller of native module native-l3-course-page (see the migration header). One exact-course candidate a course a run.
declare
  v_lim int := greatest(1, security.pipeline_num_v1('batch.native_l3_course_page', 5)::int);
  r record; w jsonb; v_key text; v_items jsonb := '[]'::jsonb; v_reads uuid[] := '{}'; v_keys text[] := '{}'; v_skip jsonb := '[]'::jsonb; v_res jsonb; c record;
begin
  for r in
    select x.* from pipeline.native_l3_course_reads x
     where x.status = 'read' and x.complete and x.submitted_at is null and jsonb_array_length(x.rows) > 0
       and x.read_evidence_id is not null and coalesce(x.code_quote, '') <> ''
     order by x.created_at limit v_lim
  loop
    select k.id, k.course_code, k.provider_id into c from catalogue.courses k where k.id = r.course_id;
    if position(upper(coalesce(c.course_code, '#')) in upper(r.code_quote)) = 0 then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: the course page line does not print the course code' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'code quote')); continue;
    end if;
    -- s1506 (E13): one exact-course row is proposed a course, so only a read that is that one row whole is submitted, and only from a course page that
    -- is no other programme's bound page; any other read is held with the reason, for a person or a corrected read
    if jsonb_array_length(r.rows) <> 1 then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'held: the read has ' || jsonb_array_length(r.rows) || ' rows; only a complete one-row read is submitted (E13)' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'rows')); continue;
    end if;
    if exists (select 1 from pipeline.coverage_course_pages o where o.course_id <> r.course_id and o.status = 'bound'
                  and security.structured_intake_url_v1(o.url) = security.structured_intake_url_v1(r.course_page_url)) then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'held: the course page is also another programme''s bound page (E13)' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'shared page')); continue;
    end if;
    if exists (select 1 from pipeline.native_l3_course_reads y where y.course_id = r.course_id and y.id <> r.id and y.intake_item_id is not null) then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: an earlier read of this course was submitted' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'course already submitted')); continue;
    end if;
    select z.e into w from jsonb_array_elements(r.rows) with ordinality z(e, o)
     where coalesce(z.e->>'quote', '') <> '' and coalesce(z.e->>'description', '') <> ''
     order by case z.e->>'audience' when 'international' then 0 when 'all' then 1 else 2 end, (z.e->>'kind' = 'general_note'), z.o limit 1;
    if w is null then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: no row with a quote and a description' where id = r.id;
      continue;
    end if;
    v_key := 'native-l3-course-v1:' || r.id::text || ':' || left(r.read_sha256, 16);
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'domain', 'aer', 'scope', 'exact_course', 'status', 'READY', 'provider_id', c.provider_id, 'course_id', c.id, 'course_code', c.course_code,
      'provider_code', null, 'study_level', null, 'edition', null, 'audience', coalesce(w->>'audience', 'all'), 'unresolved', null, 'provisional_key', v_key,
      'facts', jsonb_build_object('basis', replace(coalesce(w->>'kind', 'general_note'), '_', ' '), 'minimum', left(w->>'description', 300),
                                  'complete', jsonb_array_length(r.rows) = 1, 'comparison_only', false, 'rows_read', jsonb_array_length(r.rows),
                                  'source_url', r.read_url, 'reader', 'native-l3-course-v1', 'prompt_version', r.prompt_version, 'native_read', r.id),
      'proof', jsonb_build_array(
        jsonb_build_object('mime', 'text/html', 'quote', w->>'quote', 'sha256', r.read_sha256, 'final_url', r.read_url, 'retrieved_at', r.created_at,
                           'source', 'native course-page read ' || left(r.id::text, 8), 'locator', 'entry-requirements page linked from the course page — ' || coalesce(w->>'kind', '')),
        jsonb_build_object('mime', 'text/html', 'quote', r.code_quote, 'sha256', r.course_page_sha256, 'final_url', r.course_page_url, 'retrieved_at', r.created_at,
                           'source', 'bound course page ' || left(r.course_page_evidence_id::text, 8), 'locator', 'course page — exact course code'))));
    v_reads := v_reads || r.id; v_keys := v_keys || v_key;
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('submitted', 0, 'skipped', v_skip); end if;
  v_res := security.native_intake_submit_v1('native-l3-course-page',
             'native-l3-course-page:' || to_char(now() at time zone 'Australia/Melbourne', 'YYYYMMDD"T"HH24MI'), v_items);
  update pipeline.native_l3_course_reads x
     set submitted_at = now(),
         intake_item_id = (select i.id from pipeline.structured_intake_items i where i.submitter = 'native-l3-course-page' and i.candidate_key = v_keys[array_position(v_reads, x.id)]),
         submit_note = 'submitted'
   where x.id = any(v_reads);
  return jsonb_build_object('submitted', jsonb_array_length(v_items), 'reads', to_jsonb(v_reads), 'skipped', v_skip, 'intake', v_res);
end $f$;
revoke all on function security.native_l3_course_page_v1() from public, anon, authenticated, service_role;
revoke all on function public.svc_native_l3_course_target_v1(text) from public, anon, authenticated;
grant execute on function public.svc_native_l3_course_target_v1(text) to service_role;

do $p$
begin
  if (public.svc_native_l3_course_target_v1('d54de95d-c752-4f38-90ba-5c74d3170d8f')->>'ok')::boolean is not false then
    raise exception 'post-check: CIT 108479H (a shared course page) is still a target';
  end if;
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r(n)
              where pg_catalog.has_function_privilege(r.n, 'security.native_l3_course_page_v1()'::regprocedure, 'execute')) then
    raise exception 'post-check: a client role can execute the native caller';
  end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
end $p$;
