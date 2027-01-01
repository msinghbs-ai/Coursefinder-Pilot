-- CF-247 s2368 AdmitNow-Field-Campus (approved by name, Platform Admin 21 Dec 2026, V743-DECISION-AUTHORITY.md; COORD-S1 release 658 section 8c item 2; author lane S2-Build-2). Database only. Stands on s2367.
-- Generic engine: no university, country, campus, phrase or value is written here.
--   Admit now cannot say at which campus a course is taught. The register gives it for one country only; elsewhere thousands of courses show none. The change:
--   (1) "campus" is a field of Admit now, for named courses only, run only when it is named, after delivery (a new campus row takes the course's own delivery mode). One more step of the same run: no second queue or job.
--   (2) three rule keys, set per university and empty here: all.campus_patterns (group 1 is what the page prints as the course's campus or campuses), all.campus_exclude_patterns, all.campus_ignore_words.
--   (3) security.admit_now_campus_proofs_v1: one answer for each course, from the container's signed page text of its bound page. Every printed name must be one campus of this university's own active list, by its name or by the
--       names the university's rule intakes.campus_aliases already holds. One name that is not known holds the whole course: a campus is never guessed, and never added to the list.
--   (4) security.admit_now_campus_v1: the first fill of catalogue.course_campuses with one pilot_write_v1 receipt a course, publishing and both feeds read back. A course that has a campus is never changed.
--   (5) security.admit_now_field_unread_v1 gets the line that asks the container for a missing page text.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule value or schedule; three rule keys. No temporary objects. Nothing is admitted by this file. Spend: none (stored copies only).
-- Replaces: security.admit_now_enqueue_v1, security.admit_now_next_field_v1, security.admit_now_field_chunk_v1, security.admit_now_named_step_v1 (each as s2367 leaves it), by exact replacements, each found once in the live
--           definition; security.admit_now_field_unread_v1 (s2367), whole
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2368-admit-now-campus-contract.spec.mjs; rolled-back database test supabase/tests/s2368_admit_now_campus.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.admit_now_container_field_step_v1(uuid,text)') is null then raise exception 's2368 pre-flight: s2367 (delivery) goes first'; end if;
  if to_regprocedure('security.admit_now_campus_v1(uuid[],text)') is not null then raise exception 's2368 pre-flight: the writer already exists'; end if;
  perform set_config('s2368.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, unit, min_items, sort, shown, used_by, change_ref) values
  ('all', 'campus_patterns', 'Campus patterns', 'Regular expressions over the stored page text of the course''s official page; group 1 is what the page prints as this course''s campus or campuses for international students (any other group is (?:...)). No pattern, no reading.',
   'regex_list', 'patterns', 0, 96, true, 'security.admit_now_campus_proofs_v1 (s2368)', 'CF-247 s2368'),
  ('all', 'campus_exclude_patterns', 'Campus exclusions', 'Regular expressions: a matched campus quote that also matches one of these (a menu, a class timetable) is not campus evidence.',
   'regex_list', 'patterns', 0, 97, true, 'security.admit_now_campus_proofs_v1 (s2368)', 'CF-247 s2368'),
  ('all', 'campus_ignore_words', 'Printed beside campuses, not a campus', 'Words the page prints in the campus list that name no campus (for example that the course is also taught online), as printed, case ignored. They are left out; every other name must be a campus of the university.',
   'text_list', 'names', 0, 98, true, 'security.admit_now_campus_proofs_v1 (s2368)', 'CF-247 s2368')
on conflict (field, rule_key) do nothing;

create function security.admit_now_campus_proofs_v1(p_courses uuid[])
returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, sha256 text, storage_path text, captured_at timestamptz, campus_ids uuid[], printed text[], quote text, reason text, detail text)
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2368: one answer for each course asked; ROW_VERIFIED is the only one that may be written
declare
  c record; g record; m text[]; v_text text; v_job uuid; v_ident jsonb; v_aud jsonb; v_prov uuid; v_pats text[]; v_excl text[]; v_skip text[]; v_pat text; v_name text; v_id uuid; v_ids uuid[]; v_names text[]; v_quote text; v_why text; v_hits integer; v_bad text;
begin
  for c in select x.id rid, k.id, k.provider_id pid, k.lifecycle_status, k.delivery_mode, k.empty_reason_code
             from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses k on k.id = x.id order by k.provider_id, x.id loop
    v_text := null; v_job := null; v_ids := '{}'; v_names := '{}'; v_quote := null; v_why := null; detail := null; v_hits := 0; v_bad := null;
    if c.pid is distinct from v_prov then
      v_prov := c.pid;
      v_pats := array(select x from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(c.pid, 'all', 'campus_patterns', null)) = 'array' then security.reader_rule_v1(c.pid, 'all', 'campus_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '');
      v_excl := array(select x from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(c.pid, 'all', 'campus_exclude_patterns', null)) = 'array' then security.reader_rule_v1(c.pid, 'all', 'campus_exclude_patterns', null) else '[]'::jsonb end) x where btrim(x) <> '');
      v_skip := array(select lower(btrim(x)) from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(c.pid, 'all', 'campus_ignore_words', null)) = 'array' then security.reader_rule_v1(c.pid, 'all', 'campus_ignore_words', null) else '[]'::jsonb end) x where btrim(x) <> '');
    end if;
    select e.id, e.source_url, e.content_hash, e.storage_path, e.captured_at into g
      from pipeline.coverage_course_pages p left join pipeline.evidence_artifacts e on e.id = p.evidence_id where p.course_id = c.id and p.status = 'bound' limit 1;
    v_why := case
      when c.id is null then 'COURSE_UNKNOWN'
      when c.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when exists (select 1 from catalogue.course_campuses cc where cc.course_id = c.id) then 'FIELD_ALREADY_FILLED'
      when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('campus', 'campuses', 'course_campuses', 'all')) then 'MANUAL_LOCK'
      when c.delivery_mode = 'online' or c.empty_reason_code = 'online_only_no_campus' then 'COURSE_ONLINE_ONLY'
      when cardinality(v_pats) = 0 then 'CAMPUS_NOT_SWITCHED_ON'
      when not exists (select 1 from catalogue.campuses k where k.provider_id = c.pid and k.status = 'active') then 'NO_CAMPUS_LIST'
      when g.id is null then 'NO_BOUND_PAGE'
      when not security.reader_evidence_public_v1(g.id) then 'NOT_PUBLIC_STORED_EVIDENCE'
      when security.provider_page_host_v1(c.pid, g.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
      when security.d74_domestic_course_url_v2(c.pid, g.source_url) then 'DOMESTIC_VIEW_SELECTED'
    end;
    if v_why is null then
      -- the container's signed text of exactly these bytes, whole; before the identity: a page nobody has read proves no course yet, and is asked for
      select r.output->>'text', r.job_id into v_text, v_job from pipeline.reader_job_results r
       where r.evidence_id = g.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = g.content_hash order by r.recorded_at desc, r.reader_version desc limit 1;
      if coalesce(v_text, '') = '' or not coalesce(security.page_text_complete_v1(g.id, g.content_hash), false) then v_why := 'PAGE_TEXT_NOT_READ'; end if;
    end if;
    if v_why is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = c.id)) into v_ident from security.course_identity_v2(c.pid, g.id) i;
      if coalesce((v_ident->>'n')::integer, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_why := 'IDENTITY_NOT_THIS_COURSE'; detail := 'identity rows ' || coalesce(v_ident->>'n', '0'); end if;
    end if;
    if v_why is null then
      v_aud := security.page_audience_outcome_v1(c.pid, g.id);
      if v_aud is not null then v_why := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); detail := v_aud->>'reason'; end if;
    end if;
    if v_why is null then
      foreach v_pat in array v_pats loop
        for m in select r from regexp_matches(v_text, '(' || v_pat || ')', 'gi') r loop
          continue when nullif(btrim(m[2]), '') is null or exists (select 1 from unnest(v_excl) x where m[1] ~* x);
          v_hits := v_hits + 1; v_quote := coalesce(v_quote, btrim(m[1]));
          -- the whole label first (a campus name may hold a comma or an "and"), else each name of the list
          foreach v_name in array case when security.intake_named_campus_v1(c.pid, btrim(m[2])) is not null then array[btrim(m[2])] else regexp_split_to_array(btrim(m[2]), '[[:space:]]*(?:[,;|/\n\r]|&|\mand\M)[[:space:]]*', 'i') end loop
            v_name := btrim(regexp_replace(v_name, '[[:space:]]+', ' ', 'g'), ' .');
            continue when v_name = '' or lower(v_name) = any (v_skip);
            v_id := security.intake_named_campus_v1(c.pid, v_name);
            if v_id is null then v_bad := coalesce(v_bad, v_name); continue; end if;
            if not v_id = any (v_ids) then v_ids := v_ids || v_id; v_names := v_names || v_name; end if;
          end loop;
        end loop;
      end loop;
      v_why := case when v_hits = 0 then 'CAMPUS_NOT_PRINTED' when v_bad is not null then 'CAMPUS_NAME_UNKNOWN' when cardinality(v_ids) = 0 then 'CAMPUS_NONE_NAMED' else 'ROW_VERIFIED' end;
      detail := left(v_bad, 120);  -- fixed: display width of a printed name
    end if;
    course_id := c.rid; provider_id := c.pid; evidence_id := g.id; job_id := v_job; url := g.source_url; sha256 := g.content_hash; storage_path := g.storage_path; captured_at := g.captured_at;
    campus_ids := v_ids; printed := v_names; quote := v_quote; reason := v_why;
    return next;
  end loop;
end $function$;

create function security.admit_now_campus_v1(p_courses uuid[], p_reason text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2368: the first fill of a course's campuses, all of them or none; what fails for one course undoes that course alone, and a feed that does not show them undoes the call
declare
  item record; k record; v_msg text; v_disp text; v_receipt bigint; n integer; v_source uuid; v_mode text; v_rows jsonb := '[]'::jsonb; v_done uuid[] := '{}'; v_pub jsonb; v2 jsonb; v3 jsonb; v_c2 text; v_c3 text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  for item in select * from security.admit_now_campus_proofs_v1(p_courses) loop
    v_disp := item.reason; v_receipt := null; v_msg := null;
    if v_disp = 'ROW_VERIFIED' then
      begin
        v_source := security.coverage_sweep_source(item.provider_id);
        if v_source is null then raise exception 'acam:NATIVE_SOURCE_MISSING'; end if;
        select coalesce(nullif(btrim(c.delivery_mode), ''), '') into v_mode from catalogue.courses c where c.id = item.course_id for update;  -- the course's own mode, or none: never a default
        if exists (select 1 from catalogue.course_campuses cc where cc.course_id = item.course_id) then raise exception 'acam:FIELD_ALREADY_FILLED'; end if;
        insert into catalogue.course_campuses (course_id, campus_id, delivery_mode, is_primary, source_id, evidence_id)
        select item.course_id, x.id, v_mode, cardinality(item.campus_ids) = 1, v_source, item.evidence_id from unnest(item.campus_ids) x(id);
        get diagnostics n = row_count;
        if n <> cardinality(item.campus_ids) then raise exception 'acam:FIELD_NOT_WRITTEN'; end if;
        insert into pipeline.admin_control_events (area, action, target, detail)
        values ('courses', 'pilot_write_v1', item.course_id::text,
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'AdmitNow', 'method', 'printed_names', 'table', 'catalogue.course_campuses', 'field', 'campus', 'write', 'insert',
                  'row_id', item.course_id, 'course_id', item.course_id, 'provider_id', item.provider_id, 'source_id', v_source, 'reader_job_id', item.job_id, 'quote', item.quote,
                  'before', jsonb_build_object('campus_ids', '[]'::jsonb), 'after', jsonb_build_object('campus_ids', to_jsonb(item.campus_ids), 'printed', to_jsonb(item.printed), 'delivery_mode', v_mode),
                  'evidence', jsonb_build_object('id', item.evidence_id, 'sha256', item.sha256, 'url', item.url, 'storage_path', item.storage_path, 'captured_at', item.captured_at),
                  'decision', 'CF-247 s2368 AdmitNow-Field-Campus', 'reason', btrim(p_reason), 'reversible', true, 'reverse', jsonb_build_object('campus_ids', '[]'::jsonb)))
        returning id into strict v_receipt;
        v_disp := 'ADMITTED'; v_done := v_done || item.course_id;
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := case when v_msg like 'acam:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_receipt := null;
      end;
    end if;
    v_rows := v_rows || jsonb_build_object('course_id', item.course_id, 'provider_id', item.provider_id, 'outcome', v_disp, 'campuses', to_jsonb(item.printed), 'evidence_id', item.evidence_id, 'receipt_id', v_receipt,
                                           'detail', case when v_disp = 'WRITE_REFUSED' then left(v_msg, 300) else item.detail end);  -- fixed: display width of a refusal message
  end loop;
  if cardinality(v_done) > 0 then
    v_pub := security.gdam_publish_v1(v_done, 'courses', 'course_facts');
    -- the course's state and delivery filters come from the search rebuild (job search-refresh-requested). One open request is enough
    insert into search.refresh_requests (requested_by) select 'Admit now campus (s2368)'
     where not exists (select 1 from search.refresh_requests q where q.processed_at is null and q.requested_by = 'Admit now campus (s2368)');
    -- both feeds read back (read only): as many campuses as the course now has
    for k in select c.id, c.stable_key, (select count(*) from catalogue.course_campuses cc where cc.course_id = c.id) n from catalogue.courses c where c.id = any (v_done) loop
      begin v2 := public.website_v2_course(k.stable_key); exception when others then v2 := null; end;
      begin v3 := public.website_v3_course(k.stable_key); exception when others then v3 := null; end;
      v_c2 := case when v2 is null then 'error' when v2 ? 'error' then 'not_in_feed' when jsonb_typeof(v2->'item'->'campuses') = 'array' and jsonb_array_length(v2->'item'->'campuses') = k.n then 'matched' else 'mismatch' end;
      v_c3 := case when v3 is null then 'error' when v3 ? 'error' then 'not_in_feed' when jsonb_typeof(v3->'item'->'campuses') = 'array' and jsonb_array_length(v3->'item'->'campuses') = k.n then 'matched' else 'mismatch' end;
      if 'mismatch' in (v_c2, v_c3) then raise exception 'acam:CONSUMER_MISMATCH: a feed does not show the % campuses of course % after the write (v2 %, v3 %); nothing was kept', k.n, k.id, v_c2, v_c3; end if;
      v_rows := (select jsonb_agg(case when r->>'course_id' = k.id::text then r || jsonb_build_object('consumer_v2', v_c2, 'consumer_v3', v_c3) else r end) from jsonb_array_elements(v_rows) r);
    end loop;
  end if;
  return jsonb_build_object('admitted', cardinality(v_done), 'rows', v_rows, 'publish', v_pub);
end $function$;

create or replace function security.admit_now_field_unread_v1(p_field text, p_courses uuid[])
returns table(course_id uuid, evidence_id uuid, route text)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2367: the courses whose bound copy has no current signed reading for a field, and the reader route that makes one. A new container field adds its line here
  select d.course_id, d.evidence_id, 'fields_v1' from security.admit_now_delivery_proofs_v1(case when p_field = 'delivery' then p_courses else '{}'::uuid[] end) d where d.reason = 'DELIVERY_NOT_READ'
  union all  -- CF-247 s2368
  select k.course_id, k.evidence_id, 'page_text_v1' from security.admit_now_campus_proofs_v1(case when p_field = 'campus' then p_courses else '{}'::uuid[] end) k where k.reason = 'PAGE_TEXT_NOT_READ'
$function$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    (1, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'description', 'delivery'))) then$a$, $b$'description', 'delivery', 'campus'))) then$b$),
    (2, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$entry_wording, description and delivery'$a$, $b$entry_wording, description, delivery and campus'$b$),
    (3, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'description', 'delivery']) with ordinality$a$, $b$'description', 'delivery', 'campus']) with ordinality$b$),
    (4, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$name the courses to fill' using errcode = '22023'; end if;
$a$, $b$name the courses to fill' using errcode = '22023'; end if;
  -- CF-247 s2368: so is campus
  if 'campus' = any (v_fields) and v_scope <> 'courses' then raise exception 'INVALID_INPUT: campus is admitted for named courses; name the courses to place' using errcode = '22023'; end if;
$b$),
    (5, 'security.admit_now_next_field_v1(uuid)', $a$'description', 'delivery'];$a$, $b$'description', 'delivery', 'campus'];$b$),
    (6, 'security.admit_now_field_chunk_v1(uuid)', $a$when 'delivery' then security.admit_now_container_field_step_v1(u.id, 'delivery') end;$a$, $b$when 'delivery' then security.admit_now_container_field_step_v1(u.id, 'delivery')
                            when 'campus' then security.admit_now_container_field_step_v1(u.id, 'campus') end;$b$),
    (7, 'security.admit_now_named_step_v1(uuid,text,integer)', $a$when 'delivery' then security.admit_now_delivery_v1(array[v_ids[v_at]], v_reason) end;$a$, $b$when 'delivery' then security.admit_now_delivery_v1(array[v_ids[v_at]], v_reason)
                        when 'campus' then security.admit_now_campus_v1(array[v_ids[v_at]], v_reason) end;$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2368: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

comment on function security.admit_now_campus_proofs_v1(uuid[]) is 'CF-247 s2368: for each course, whether the signed text of its bound page names its campuses, every one on the university''s own active list (ROW_VERIFIED), or the reason it does not. Read only.';
comment on function security.admit_now_campus_v1(uuid[], text) is 'CF-247 s2368: Admit now''s writer of a course''s campuses: first fill only, all or none, receipt pilot_write_v1, published and read back in both feeds. Service role only.';
revoke all on function security.admit_now_campus_proofs_v1(uuid[]), security.admit_now_campus_v1(uuid[], text), security.admit_now_field_unread_v1(text, uuid[]) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.admit_now_campus_proofs_v1', 'L4 admit', 'Admission', 'Admit now: the proof of a course''s campuses on the signed text of its bound page', 'active', '{}'::text[], 's2368', 'COORD-S1 release 658 section 8c'),
  ('function', 'security.admit_now_campus_v1', 'L4 admit', 'Admission', 'Admit now: first fill of a course''s campuses', 'active', '{}'::text[], 's2368', 'COORD-S1 release 658 section 8c')
on conflict do nothing;

do $post$
declare f text;
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname in ('admit_now_enqueue_v1', 'admit_now_next_field_v1', 'admit_now_field_chunk_v1', 'admit_now_named_step_v1')
        and p.prosrc like '%''campus''%') <> 4 then raise exception 's2368 read-back: a place is missing'; end if;
  foreach f in array string_to_array('security.admit_now_campus_proofs_v1(uuid[]) security.admit_now_campus_v1(uuid[],text) security.admit_now_field_unread_v1(text,uuid[])', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2368 read-back: % is open to a signed-in caller', f; end if; end loop;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2368.cron') then raise exception 's2368 read-back: the active jobs changed'; end if;
end $post$;
