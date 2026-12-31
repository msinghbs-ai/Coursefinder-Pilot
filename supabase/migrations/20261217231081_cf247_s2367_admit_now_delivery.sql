-- CF-247 s2367 AdmitNow-Field-DeliveryMode (approved by name, Platform Admin 21 Dec 2026, V743-DECISION-AUTHORITY.md; COORD-S1 release 658 section 8c item 1; author lane S2-Build-2). Database only.
-- Generic engine: no university, country, course, phrase or value is written here.
--   Admit now has no delivery mode. The reader container has read it since s2033 (rule keys all.delivery_patterns, all.delivery_mode_words, all.delivery_exclude_patterns), but only a batch by hand wrote it. The change:
--   (1) "delivery" is a field of Admit now, for named courses only, run only when it is named, after description. It is one more step of the same run: no second queue, job or schedule.
--   (2) security.admit_now_delivery_proofs_v1: one answer for each course. It reads the container's own signed answer on the course's bound page, made on the confirmed reader build with the rules in force now. No page
--       text is read by the database for the mode. A university without a delivery pattern is answered DELIVERY_NOT_SWITCHED_ON by name.
--   (3) security.admit_now_delivery_v1: the first fill of catalogue.courses.delivery_mode, with a pilot_write_v1 receipt, publishing and both feeds read back. A live mode is never replaced: the same page writes nothing,
--       and a page that prints another mode than the live one is held by name. The publishing of one course does not carry its delivery mode (only the search rebuild does), so the writer asks for that rebuild; until it
--       has run (every ten minutes) the read-back says "lag", never "matched".
--   (4) security.admit_now_container_field_step_v1: the step. It asks the container once, by name, for the readings its courses lack, waits, and then sends each course through the writer by itself. What stays unread is held.
--       It is written for any field the container reads (security.admit_now_field_unread_v1 names the missing readings), so the next field adds a line and no second step.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, rule row or schedule; two settings. No temporary objects. Nothing is admitted by this file. Spend: none (stored copies only).
-- Replaces: security.admit_now_enqueue_v1 (md5 3751ed0d), security.admit_now_next_field_v1 (6633e334), security.admit_now_field_chunk_v1 (8b9f9011, after s2326), security.admit_now_named_step_v1 (b0e26bb3), by exact
--           replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2367-admit-now-delivery-contract.spec.mjs; rolled-back database test supabase/tests/s2367_admit_now_delivery.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.admit_now_enqueue_v1(jsonb,uuid,text)', '3751ed0de93ff21bd36fa8c7bd291eb5'),
      ('security.admit_now_next_field_v1(uuid)', '6633e3340706d448d997c293a5818f22'),
      ('security.admit_now_field_chunk_v1(uuid)', '8b9f9011faef40575b824b64b972c76b'),
      ('security.admit_now_named_step_v1(uuid,text,integer)', 'b0e26bb311f11f0d4d982f6fb760323c')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2367 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regprocedure('security.admit_now_delivery_v1(uuid[],text)') is not null then raise exception 's2367 pre-flight: the writer already exists'; end if;
  perform set_config('s2367.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
select 'pipeline', v.key, v.label, v.help, 'number', v.value::jsonb, v.lo, v.hi, v.unit, v.sort, 'CF-247 s2367 AdmitNow-Field-DeliveryMode (COORD-S1 release 658)', s.section, 'security.admit_now_container_field_step_v1 (s2367)', now()
  from (values
    ('admit_now.field_courses_per_call', 'Admit now: courses asked of the reader at a time', 'How many named courses of one university a field step looks at, and asks the reader for, before it writes them.', '50', 1, 500, 'courses', 4031),
    ('admit_now.field_read_checks', 'Admit now: looks at a reading before giving up', 'How many times a field step looks whether the reader has answered (one look each admit_now.read_check_seconds). After that the unread courses are held by name.', '15', 1, 120, 'looks', 4032)) v(key, label, help, value, lo, hi, unit, sort)
  cross join (select coalesce((select t.section from pipeline.platform_toolset_settings t where t.toolset_key = 'pipeline' and t.key = 'admit_now.tick_seconds'), 'Governance') section) s
on conflict (toolset_key, key) do nothing;

create function security.admit_now_delivery_proofs_v1(p_courses uuid[])
returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, sha256 text, storage_path text, captured_at timestamptz, delivery_mode text, quote text, reason text, detail text)
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2367: one answer for each course asked; ROW_VERIFIED is the only one that may be written
declare
  c record; g record; v_job uuid; v_out jsonb; v_row jsonb; v_live text; v_ident jsonb; v_aud jsonb; v_prov uuid; v_rules jsonb; v_sha text; v_why text;
  v_build text := security.reader_build_intended_v1()->>'build'; v_year integer := security.d74_reporting_year_v1();  -- the target year of the setting d74.intake_reporting_year_ahead, never the calendar's
begin
  for c in select x.id rid, k.id, k.provider_id pid, k.lifecycle_status, nullif(btrim(coalesce(k.delivery_mode, '')), '') live
             from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses k on k.id = x.id order by k.provider_id, x.id loop
    v_job := null; v_out := null; v_row := null; v_why := null; detail := null;
    if c.pid is distinct from v_prov then  -- the rules in force, once for each university
      v_prov := c.pid; v_rules := security.reader_rule_v1(c.pid, 'all', 'delivery_patterns', null); v_sha := null;
      if jsonb_typeof(v_rules) = 'array' and jsonb_array_length(v_rules) > 0 then v_sha := security.d74_proof_snapshot_v1(c.pid, v_year, null)->'field_shas'->>'delivery'; end if;
    end if;
    select e.id, e.source_url, e.content_hash, e.storage_path, e.captured_at, p.evidence_id is not null has_copy into g
      from pipeline.coverage_course_pages p left join pipeline.evidence_artifacts e on e.id = p.evidence_id where p.course_id = c.id and p.status = 'bound' limit 1;
    if g.id is not null and v_sha is not null then
      -- the newest signed reading of exactly these bytes, on the confirmed build, with the delivery rules in force now
      select r.job_id, r.output into v_job, v_out from pipeline.reader_job_results r
       where r.evidence_id = g.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = g.content_hash and r.reader_build = v_build
         and r.output->'d74_proof'->>'year' = v_year::text and r.output->'d74_proof'->'field_shas'->>'delivery' = v_sha
       order by r.recorded_at desc limit 1;
      select q into v_row from jsonb_array_elements(case when jsonb_typeof(v_out->'d74_proof'->'rows') = 'array' then v_out->'d74_proof'->'rows' else '[]'::jsonb end) q where q->>'field' = 'delivery' limit 1;
    end if;
    v_why := case
      when c.id is null then 'COURSE_UNKNOWN'
      when c.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      -- a live mode stands; only a clean reading of another mode is told
      when c.live is not null then case when (v_row->>'portable')::boolean and v_row->>'n' = '1' and v_row->>'unknown' = '0' and v_row->>'value' <> c.live then 'DELIVERY_DIFFERS_FROM_LIVE' else 'FIELD_ALREADY_FILLED' end
      when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('delivery', 'delivery_mode', 'all')) then 'MANUAL_LOCK'
      when v_sha is null then 'DELIVERY_NOT_SWITCHED_ON'
      when g.id is null then 'NO_BOUND_PAGE'
      when not security.reader_evidence_public_v1(g.id) then 'NOT_PUBLIC_STORED_EVIDENCE'
      when security.provider_page_host_v1(c.pid, g.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
      when security.d74_domestic_course_url_v2(c.pid, g.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when v_out is null then 'DELIVERY_NOT_READ'  -- before the identity: a page nobody has read proves no course yet, and is asked for
    end;
    if v_why is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = c.id)) into v_ident from security.course_identity_v2(c.pid, g.id) i;
      if coalesce((v_ident->>'n')::integer, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_why := 'IDENTITY_NOT_THIS_COURSE'; detail := 'identity rows ' || coalesce(v_ident->>'n', '0'); end if;
    end if;
    if v_why is null then
      v_aud := security.page_audience_outcome_v1(c.pid, g.id);
      if v_aud is not null then v_why := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); detail := v_aud->>'reason'; end if;
    end if;
    if v_why is null then
      v_why := case
        when v_row is null then 'DELIVERY_NOT_PRINTED'
        when (v_row->>'portable')::boolean is distinct from true then 'DELIVERY_RULE_NOT_PORTABLE'
        when (v_row->'checks'->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
        when coalesce((v_row->>'n')::integer, 0) > 1 then 'DELIVERY_AMBIGUOUS'
        when coalesce((v_row->>'unknown')::integer, 0) > 0 or v_row->>'value' is null then 'DELIVERY_WORDS_UNKNOWN'
        when not exists (select 1 from catalogue.courses o where o.delivery_mode = v_row->>'value') then 'DELIVERY_MODE_UNKNOWN'  -- a mode the catalogue already uses
        when (v_row->'checks'->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
        -- the feeds show a course's campus modes before its own: a campus mode that says otherwise is never contradicted
        when exists (select 1 from catalogue.course_campuses cc where cc.course_id = c.id and nullif(btrim(cc.delivery_mode), '') is not null and cc.delivery_mode <> v_row->>'value') then 'CAMPUS_MODE_DISAGREES'
        else 'ROW_VERIFIED' end;
    end if;
    course_id := c.rid; provider_id := c.pid; evidence_id := g.id; job_id := v_job; url := g.source_url; sha256 := g.content_hash; storage_path := g.storage_path; captured_at := g.captured_at;
    delivery_mode := v_row->>'value'; quote := v_row->>'quote'; reason := v_why;
    return next;
  end loop;
end $function$;

create function security.admit_now_delivery_v1(p_courses uuid[], p_reason text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2367: the first fill of a course's delivery mode; what fails for one course undoes that course alone, and a feed that shows another mode undoes the call
declare
  item record; k record; v_msg text; v_disp text; v_receipt bigint; n integer; v_source uuid; v_rows jsonb := '[]'::jsonb; v_done uuid[] := '{}'; v_pub jsonb; v2 jsonb; v3 jsonb; v_c2 text; v_c3 text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  for item in select * from security.admit_now_delivery_proofs_v1(p_courses) loop
    v_disp := item.reason; v_receipt := null; v_msg := null;
    if v_disp = 'ROW_VERIFIED' then
      begin
        v_source := security.coverage_sweep_source(item.provider_id);
        if v_source is null then raise exception 'adel:NATIVE_SOURCE_MISSING'; end if;
        update catalogue.courses c set delivery_mode = item.delivery_mode, updated_at = now() where c.id = item.course_id and nullif(btrim(coalesce(c.delivery_mode, '')), '') is null;
        get diagnostics n = row_count;
        if n <> 1 or (select c.delivery_mode from catalogue.courses c where c.id = item.course_id) is distinct from item.delivery_mode then raise exception 'adel:FIELD_NOT_WRITTEN'; end if;
        insert into pipeline.admin_control_events (area, action, target, detail)
        values ('courses', 'pilot_write_v1', item.course_id::text,
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'AdmitNow', 'method', 'row_verified', 'table', 'catalogue.courses', 'field', 'delivery', 'write', 'update',
                  'row_id', item.course_id, 'course_id', item.course_id, 'provider_id', item.provider_id, 'source_id', v_source, 'reader_job_id', item.job_id, 'quote', item.quote,
                  'before', jsonb_build_object('delivery_mode', null), 'after', jsonb_build_object('delivery_mode', item.delivery_mode),
                  'evidence', jsonb_build_object('id', item.evidence_id, 'sha256', item.sha256, 'url', item.url, 'storage_path', item.storage_path, 'captured_at', item.captured_at),
                  'decision', 'CF-247 s2367 AdmitNow-Field-DeliveryMode', 'reason', btrim(p_reason), 'reversible', true, 'reverse', jsonb_build_object('delivery_mode', null)))
        returning id into strict v_receipt;
        v_disp := 'ADMITTED'; v_done := v_done || item.course_id;
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := case when v_msg like 'adel:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_receipt := null;
      end;
    end if;
    v_rows := v_rows || jsonb_build_object('course_id', item.course_id, 'provider_id', item.provider_id, 'outcome', v_disp, 'delivery_mode', item.delivery_mode, 'evidence_id', item.evidence_id, 'receipt_id', v_receipt,
                                           'detail', case when v_disp = 'WRITE_REFUSED' then left(v_msg, 300) else item.detail end);  -- fixed: display width of a refusal message
  end loop;
  if cardinality(v_done) > 0 then
    v_pub := security.gdam_publish_v1(v_done, 'courses', 'course_facts');
    -- the course's own publish does not rebuild its delivery modes; the search rebuild does (job search-refresh-requested). One open request is enough
    insert into search.refresh_requests (requested_by) select 'Admit now delivery (s2367)'
     where not exists (select 1 from search.refresh_requests q where q.processed_at is null and q.requested_by = 'Admit now delivery (s2367)');
    -- both feeds read back (read only): a feed that shows a mode must show this one
    for k in select c.id, c.stable_key, c.delivery_mode from catalogue.courses c where c.id = any (v_done) loop
      begin v2 := public.website_v2_course(k.stable_key); exception when others then v2 := null; end;
      begin v3 := public.website_v3_course(k.stable_key); exception when others then v3 := null; end;
      v_c2 := case when v2 is null then 'error' when v2 ? 'error' then 'not_in_feed' when jsonb_typeof(v2->'item'->'delivery_modes') is distinct from 'array' or v2->'item'->'delivery_modes' = '[]'::jsonb then 'lag'
                   when v2->'item'->'delivery_modes' ? k.delivery_mode then 'matched' else 'mismatch' end;
      v_c3 := case when v3 is null then 'error' when v3 ? 'error' then 'not_in_feed' when jsonb_typeof(v3->'item'->'delivery_modes') is distinct from 'array' or v3->'item'->'delivery_modes' = '[]'::jsonb then 'lag'
                   when v3->'item'->'delivery_modes' ? k.delivery_mode then 'matched' else 'mismatch' end;
      if 'mismatch' in (v_c2, v_c3) then raise exception 'adel:CONSUMER_MISMATCH: a feed shows another delivery mode for course % after the write (v2 %, v3 %); nothing was kept', k.id, v_c2, v_c3; end if;
      v_rows := (select jsonb_agg(case when r->>'course_id' = k.id::text then r || jsonb_build_object('consumer_v2', v_c2, 'consumer_v3', v_c3) else r end) from jsonb_array_elements(v_rows) r);
    end loop;
  end if;
  return jsonb_build_object('admitted', cardinality(v_done), 'rows', v_rows, 'publish', v_pub);
end $function$;

create function security.admit_now_field_unread_v1(p_field text, p_courses uuid[])
returns table(course_id uuid, evidence_id uuid, route text)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2367: the courses whose bound copy has no current signed reading for a field, and the reader route that makes one. A new container field adds its line here
  select d.course_id, d.evidence_id, 'fields_v1' from security.admit_now_delivery_proofs_v1(case when p_field = 'delivery' then p_courses else '{}'::uuid[] end) d where d.reason = 'DELIVERY_NOT_READ'
$function$;

create function security.admit_now_container_field_step_v1(p_unit uuid, p_field text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2367: the next named courses of the unit; the readings they lack are asked for once, waited for, and then every course goes through the field's writer
declare
  u pipeline.admit_now_units; v_ids uuid[]; v_from integer; v_to integer; v_ask jsonb; v_key text := p_field || '_reading'; q record; v_jobs jsonb := '[]'::jsonb; v_n integer := 0; v_left integer; v_open boolean; v_tries integer; a jsonb; r jsonb;
  v_skip text := current_setting('ondemand.skip_filled', true);
  v_max integer := greatest(1, security.pipeline_num_v1('admit_now.field_courses_per_call', 50)::integer); v_checks integer := greatest(1, security.pipeline_num_v1('admit_now.field_read_checks', 15)::integer);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.id is null then raise exception 'INVALID_INPUT: unknown Admit now unit' using errcode = '22023'; end if;
  v_from := coalesce((u.detail->>(p_field || '_at'))::integer, 0); v_to := coalesce((u.detail->>(p_field || '_read_to'))::integer, 0); v_ask := u.detail->v_key;
  if coalesce(cardinality(u.course_ids), 0) = 0 or v_to > v_from then return security.admit_now_named_step_v1(u.id, p_field, case when v_to > v_from then v_to end); end if;
  v_ids := array(select x from (select distinct y x from unnest(u.course_ids) y) z order by x offset v_from limit v_max); v_to := v_from + cardinality(v_ids);
  if v_ask is not null and (v_ask->>'from')::integer = v_from then
    v_tries := coalesce((v_ask->>'checks')::integer, 0) + 1;
    select count(*) into v_left from security.admit_now_field_unread_v1(p_field, v_ids);
    -- a job the reader has not opened yet, or is still reading
    v_open := exists (select 1 from jsonb_array_elements_text(v_ask->'jobs') j where not exists (select 1 from pipeline.reader_jobs x where x.id = j::uuid and x.state not in ('open', 'running'))
                        and not exists (select 1 from pipeline.reader_dispatch_queue x where x.job_id = j::uuid and x.state = 'failed'));
    v_ask := v_ask || jsonb_build_object('checks', v_tries, 'left', v_left);
    if v_left > 0 and v_open and v_tries < v_checks then return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object(v_key, v_ask)); end if;
  else
    v_ask := null;
    perform set_config('ondemand.skip_filled', 'off', true);  -- the pages are asked for this field; that another field is filled does not count
    for q in select n.route, array_agg(distinct n.evidence_id) ev, count(*) c from security.admit_now_field_unread_v1(p_field, v_ids) n where n.evidence_id is not null group by n.route loop
      a := public.svc_ondemand_submit_v1(u.provider_id, q.route, q.ev, p_fee_year => security.d74_reporting_year_v1(), p_reason => 'Admit now ' || p_field || ' (s2367), unit ' || u.id);
      v_jobs := v_jobs || coalesce(a->'jobs', '[]'::jsonb) || coalesce(a->'already_queued_jobs', '[]'::jsonb); v_n := v_n + q.c;
    end loop;
    perform set_config('ondemand.skip_filled', coalesce(v_skip, ''), true);
    if v_n > 0 then return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object(v_key, jsonb_build_object('from', v_from, 'jobs', v_jobs, 'asked', v_n, 'checks', 0))); end if;
  end if;
  r := security.admit_now_named_step_v1(u.id, p_field, v_to);
  return jsonb_set(r, '{detail}', (r->'detail') || jsonb_build_object(p_field || '_read_to', v_to) || case when v_ask is not null then jsonb_build_object(v_key, v_ask) else '{}'::jsonb end);
end $function$;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    (1, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'entry_wording', 'description'))) then$a$, $b$'entry_wording', 'description', 'delivery'))) then$b$),
    (2, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$aer, english, entry_wording and description'$a$, $b$aer, english, entry_wording, description and delivery'$b$),
    (3, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$'entry_wording', 'description']) with ordinality$a$, $b$'entry_wording', 'description', 'delivery']) with ordinality$b$),
    (4, 'security.admit_now_enqueue_v1(jsonb,uuid,text)', $a$name the courses' using errcode = '22023'; end if;
$a$, $b$name the courses' using errcode = '22023'; end if;
  -- CF-247 s2367: so is delivery
  if 'delivery' = any (v_fields) and v_scope <> 'courses' then raise exception 'INVALID_INPUT: delivery is admitted for named courses; name the courses to fill' using errcode = '22023'; end if;
$b$),
    (5, 'security.admit_now_next_field_v1(uuid)', $a$'entry_wording', 'description'];$a$, $b$'entry_wording', 'description', 'delivery'];$b$),
    (6, 'security.admit_now_field_chunk_v1(uuid)', $a$when 'description' then security.admit_now_named_step_v1(u.id, 'description', null) end;$a$, $b$when 'description' then security.admit_now_named_step_v1(u.id, 'description', null)
                            when 'delivery' then security.admit_now_container_field_step_v1(u.id, 'delivery') end;  -- CF-247 s2367$b$),
    (7, 'security.admit_now_named_step_v1(uuid,text,integer)', $a$when 'description' then security.admit_now_description_v1(array[v_ids[v_at]], v_reason) end;$a$, $b$when 'description' then security.admit_now_description_v1(array[v_ids[v_at]], v_reason)
                        when 'delivery' then security.admit_now_delivery_v1(array[v_ids[v_at]], v_reason) end;  -- CF-247 s2367$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2367: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

comment on function security.admit_now_delivery_proofs_v1(uuid[]) is 'CF-247 s2367: for each course, whether the container''s signed reading of its bound page proves its delivery mode (ROW_VERIFIED), or the reason it does not. Read only.';
comment on function security.admit_now_delivery_v1(uuid[], text) is 'CF-247 s2367: Admit now''s writer of a course''s delivery mode: first fill only, receipt pilot_write_v1, published and read back in both feeds. Service role only.';
comment on function security.admit_now_field_unread_v1(text, uuid[]) is 'CF-247 s2367: the named courses whose bound copy has no current signed reading for a field of Admit now, with the reader route that makes one. Read only.';
comment on function security.admit_now_container_field_step_v1(uuid, text) is 'CF-247 s2367: Admit now: one step of a field read by the container; asks once for the missing readings, waits, then writes course by course. Service role only.';
revoke all on function security.admit_now_delivery_proofs_v1(uuid[]), security.admit_now_delivery_v1(uuid[], text), security.admit_now_field_unread_v1(text, uuid[]), security.admit_now_container_field_step_v1(uuid, text) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.admit_now_delivery_proofs_v1', 'L4 admit', 'Admission', 'Admit now: the proof of a course''s delivery mode on the container''s signed reading', 'active', '{}'::text[], 's2367', 'COORD-S1 release 658 section 8c'),
  ('function', 'security.admit_now_delivery_v1', 'L4 admit', 'Admission', 'Admit now: first fill of a course''s delivery mode', 'active', '{}'::text[], 's2367', 'COORD-S1 release 658 section 8c'),
  ('function', 'security.admit_now_field_unread_v1', 'L4 admit', 'Admission', 'Admit now: the readings a container field still lacks', 'active', '{}'::text[], 's2367', 'one line for each field'),
  ('function', 'security.admit_now_container_field_step_v1', 'L4 admit', 'Admission', 'Admit now: the step of a field the container reads', 'active', '{}'::text[], 's2367', 'COORD-S1 release 658 section 8c')
on conflict do nothing;

do $post$
declare f text;
begin
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'security' and p.proname in ('admit_now_enqueue_v1', 'admit_now_next_field_v1', 'admit_now_field_chunk_v1', 'admit_now_named_step_v1')
        and p.prosrc like '%''delivery''%') <> 4 then raise exception 's2367 read-back: a place is missing'; end if;
  foreach f in array string_to_array('security.admit_now_delivery_proofs_v1(uuid[]) security.admit_now_delivery_v1(uuid[],text) security.admit_now_field_unread_v1(text,uuid[]) security.admit_now_container_field_step_v1(uuid,text)', ' ') loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') then raise exception 's2367 read-back: % is open to a signed-in caller', f; end if; end loop;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2367.cron') then raise exception 's2367 read-back: the active jobs changed'; end if;
end $post$;
