-- CF-247 s1850 (S2-Dev-B, 8 Dec 2026; COORD-20261208-467, Platform Admin approval in the COORD chat about 15:30): live in this change.
--   1. security.course_fact_correct_v1(kind, course, value, evidence, quote, reason, actor, approved_ref): a governed service correction route for
--      course facts only a curator could change. Every call needs a stored copy of a page on the university's own site whose stored text prints the
--      quote; it records the actor (a pilot, 'claude_session') and approved_ref, and logs the change with its reverse
--      (security.course_fact_correct_reverse_v1). Kinds:
--        open_to_international   set catalogue.courses.open_to_international from the page (value {"value": true|false});
--        stale_twin_hold         an older CRICOS whose linked page prints only another live course's code (never its own): its active official
--                                link is retired (inactive) and the course held (lifecycle 'suspended');
--        not_accepting           the page's own sentence that applications are not accepted: the offering is held (security.course_offering_hold_v1).
--      campus_off (unlink a campus) is refused: catalogue.course_campuses has no state, so an unlink is a row delete, which this route never does.
--   2. security.intake_undated_retire_v1(limit, apply, reason): an active intake with no year and no date (key <code>:current:<month>) is set
--      inactive ONLY where the same course has an active dated intake in that month in the reporting year (intakes.undated_retire_year, default the
--      Melbourne year + 1). Preview first; logged with the reverse; at most intakes.undated_retire_batch rows a call. Nothing is deleted, and no
--      course loses its last intake (a dated one in the same month stays).
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: two settings (intakes.*). G3: no consumer object (row values change, not shapes). Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','intakes.undated_retire_batch','Undated intake retirement: rows a call',
  'The most undated intake rows one call of the undated intake retirement may preview or set inactive.',
  'number','500',1,5000,'rows',3697,'Intakes','security.intake_undated_retire_v1','s1850 COORD-20261208-467'),
('pipeline','intakes.undated_retire_year','Undated intake retirement: reporting year (0 = next year)',
  'An undated intake is retired only where the course has a dated intake in the same month in this year; 0 means the Melbourne year plus one.',
  'number','0',0,2100,'year',3698,'Intakes','security.intake_undated_retire_v1','s1850 COORD-20261208-467')
on conflict do nothing;

create or replace function security.course_fact_correct_v1(p_kind text, p_course uuid, p_value jsonb, p_evidence uuid, p_quote text, p_reason text, p_actor text, p_approved_ref text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  c record; e record; v_txt text; v_codes text[]; v_own text; v_other uuid; v_before jsonb; v_after jsonb; v_ev bigint; v_res jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(p_kind, '') not in ('open_to_international', 'stale_twin_hold', 'not_accepting', 'campus_off') then raise exception 'INVALID_INPUT: unknown kind %', p_kind using errcode = '22023'; end if;
  if p_kind = 'campus_off' then
    raise exception 'HELD:NEEDS_DELETE: catalogue.course_campuses has no state, so unlinking a campus is a row delete; this route never deletes (send it as a paste file to the Platform Admin)' using errcode = 'P0001';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 or length(btrim(coalesce(p_actor, ''))) < 2 or length(btrim(coalesce(p_approved_ref, ''))) < 8 then
    raise exception 'INVALID_INPUT: reason, actor and approved_ref are required' using errcode = '22023';
  end if;
  select * into c from catalogue.courses x where x.id = p_course for update;
  if not found then raise exception 'INVALID_INPUT: no such course' using errcode = '22023'; end if;
  select x.id, x.source_url, x.content_hash into e from pipeline.evidence_artifacts x where x.id = p_evidence and x.storage_path is not null;
  if e.id is null then raise exception 'INVALID_INPUT: the evidence must be a stored copy' using errcode = '22023'; end if;
  if security.provider_page_host_v1(c.provider_id, e.source_url) <> 'own' then raise exception 'INVALID_INPUT: the evidence is not on the university''s own site' using errcode = '22023'; end if;
  select r.output->>'text', array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x)
    into v_txt, v_codes
    from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
   order by r.reader_version desc limit 1;
  if v_txt is null then raise exception 'INVALID_INPUT: the stored copy has no page text reading' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_quote, ''))) < 8 or not coalesce(security.gdam_printed_v1(v_txt, p_quote), false) then
    raise exception 'INVALID_INPUT: the quote is not printed on the stored page' using errcode = '22023';
  end if;

  if p_kind = 'open_to_international' then
    if jsonb_typeof(p_value->'value') is distinct from 'boolean' then raise exception 'INVALID_INPUT: value is {"value": true|false}' using errcode = '22023'; end if;
    v_before := jsonb_build_object('open_to_international', c.open_to_international);
    update catalogue.courses set open_to_international = (p_value->>'value')::boolean where id = p_course;
    v_after := jsonb_build_object('open_to_international', (p_value->>'value')::boolean);
  elsif p_kind = 'stale_twin_hold' then
    v_own := (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = p_course and lower(cr.scheme) = 'cricos' limit 1);
    if v_own is null or v_own = any (v_codes) then raise exception 'INVALID_INPUT: the page prints this course''s own CRICOS (or it has none): not a stale twin' using errcode = '22023'; end if;
    select cr.course_id into v_other from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
     where c2.provider_id = c.provider_id and c2.id <> p_course and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = any (v_codes) limit 1;
    if v_other is null then raise exception 'INVALID_INPUT: the page prints no other live course''s CRICOS' using errcode = '22023'; end if;
    if not exists (select 1 from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course'
                    and lower(regexp_replace(regexp_replace(regexp_replace(btrim(l.url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', ''))
                      = lower(regexp_replace(regexp_replace(regexp_replace(btrim(e.source_url), '^https?://(www\.)?', '', 'i'), '[?#].*$', ''), '/+$', ''))) then
      raise exception 'INVALID_INPUT: the evidence is not the course''s linked page' using errcode = '22023';
    end if;
    v_before := jsonb_build_object('lifecycle_status', c.lifecycle_status,
                  'links', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'status', l.status)), '[]'::jsonb) from catalogue.course_links l where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active'));
    update catalogue.course_links set status = 'inactive', updated_at = now() where course_id = p_course and link_type = 'official_course' and status = 'active';
    update catalogue.courses set lifecycle_status = 'suspended' where id = p_course;
    v_after := jsonb_build_object('lifecycle_status', 'suspended', 'links', 'inactive', 'current_course', v_other);
  else  -- not_accepting: the offering is held as s1818 holds it (lifecycle 'suspended', a row in pipeline.course_offering_holds)
    if c.lifecycle_status is distinct from 'active' then raise exception 'INVALID_INPUT: the course is not active (%)', c.lifecycle_status using errcode = '22023'; end if;
    if exists (select 1 from pipeline.course_offering_holds h where h.course_id = p_course and h.state = 'held') then raise exception 'INVALID_INPUT: the course is already held' using errcode = '22023'; end if;
    v_before := jsonb_build_object('lifecycle_status', c.lifecycle_status);
    update catalogue.courses set lifecycle_status = 'suspended', updated_at = now() where id = p_course;
    insert into pipeline.course_offering_holds(course_id, provider_id, state, before_lifecycle, evidence, reason, approved_by, held_by)
    values (p_course, c.provider_id, 'held', c.lifecycle_status, jsonb_build_object('evidence_id', e.id, 'url', e.source_url, 'quote', p_quote, 'kind', 'not_accepting'),
            p_reason, p_approved_ref, p_actor);
    v_after := jsonb_build_object('lifecycle_status', 'suspended', 'offering_hold', 'not_accepting');
  end if;

  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('course_facts', 'course_fact_correct', p_course::text,
          jsonb_build_object('kind', p_kind, 'course_id', p_course, 'provider_id', c.provider_id, 'before', v_before, 'after', v_after, 'value', p_value,
                             'evidence', jsonb_build_object('id', e.id, 'url', e.source_url, 'sha256', e.content_hash), 'quote', p_quote,
                             'reason', p_reason, 'actor_label', p_actor, 'approved_ref', p_approved_ref,
                             'reverse', 'security.course_fact_correct_reverse_v1(<this event id>, reason)', 'by', 'S2-Dev-B s1850'), null)
  returning id into v_ev;
  -- the website and Zoho read the change only once the course is republished (FBC-20261208-051: an active fee did not show until then)
  perform security.gdam_publish_v1(array[p_course], 'courses', case when p_kind = 'stale_twin_hold' then 'links' else 'course_facts' end);
  return jsonb_build_object('ok', true, 'kind', p_kind, 'event_id', v_ev, 'before', v_before, 'after', v_after);
end $function$;
comment on function security.course_fact_correct_v1(text, uuid, jsonb, uuid, text, text, text, text) is
  'CF-247 s1850 (COORD-20261208-467): governed service correction of course facts from a stored own-site page that prints the quote (open_to_international, stale_twin_hold, not_accepting); logged with the reverse; never deletes.';
revoke all on function security.course_fact_correct_v1(text, uuid, jsonb, uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function security.course_fact_correct_v1(text, uuid, jsonb, uuid, text, text, text, text) to service_role;

create or replace function security.course_fact_correct_reverse_v1(p_event bigint, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare d jsonb; v_course uuid; l jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;
  select x.detail into d from pipeline.admin_control_events x where x.id = p_event and x.action = 'course_fact_correct';
  if d is null then raise exception 'INVALID_INPUT: no such correction' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.admin_control_events x where x.action = 'course_fact_correct_reverse' and x.detail->>'event_id' = p_event::text) then
    raise exception 'INVALID_INPUT: already reversed' using errcode = '22023';
  end if;
  v_course := (d->>'course_id')::uuid;
  if d->>'kind' = 'open_to_international' then
    update catalogue.courses set open_to_international = (d#>>'{before,open_to_international}')::boolean where id = v_course;
  elsif d->>'kind' = 'stale_twin_hold' then
    update catalogue.courses set lifecycle_status = d#>>'{before,lifecycle_status}' where id = v_course;
    for l in select * from jsonb_array_elements(coalesce(d#>'{before,links}', '[]'::jsonb)) loop
      update catalogue.course_links set status = 'active', updated_at = now() where id = (l->>'id')::uuid and status = 'inactive';
    end loop;
  elsif d->>'kind' = 'not_accepting' then
    perform security.course_offering_release_v1(array[v_course], p_reason, 'reverse of course_fact_correct ' || p_event);  -- puts the lifecycle back and releases the hold
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('course_facts', 'course_fact_correct_reverse', v_course::text, jsonb_build_object('event_id', p_event, 'kind', d->>'kind', 'reason', p_reason, 'by', 'S2-Dev-B s1850'), null);
  perform security.gdam_publish_v1(array[v_course], 'courses', case when d->>'kind' = 'stale_twin_hold' then 'links' else 'course_facts' end);
  return jsonb_build_object('ok', true, 'reversed', p_event);
end $function$;
comment on function security.course_fact_correct_reverse_v1(bigint, text) is 'CF-247 s1850: reverses one service correction of a course fact.';
revoke all on function security.course_fact_correct_reverse_v1(bigint, text) from public, anon, authenticated;
grant execute on function security.course_fact_correct_reverse_v1(bigint, text) to service_role;

create or replace function security.intake_undated_retire_v1(p_limit integer default null, p_apply boolean default false, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_limit integer := least(greatest(1, coalesce(p_limit, security.pipeline_num_v1('intakes.undated_retire_batch', 500)::integer)), security.pipeline_num_v1('intakes.undated_retire_batch', 500)::integer);
  v_year integer := coalesce(nullif(security.pipeline_num_v1('intakes.undated_retire_year', 0)::integer, 0), extract(year from (now() at time zone 'Australia/Melbourne'))::integer + 1);
  r record; v_n integer := 0; v_ex jsonb := '[]'::jsonb; v_total integer; v_courses uuid[] := '{}'; v_pub jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_apply and length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;
  for r in
    with u as (
      select u.id, u.course_id, u.source_intake_key, u.intake_label, m.mon,
             (select d.id from catalogue.course_intakes d where d.course_id = u.course_id and d.status = 'active' and d.start_date is not null
                and d.intake_year = v_year and extract(month from d.start_date) = m.mon order by d.start_date limit 1) dated_id
        from catalogue.course_intakes u
        cross join lateral (select array_position(array['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'], left(lower(split_part(u.source_intake_key, ':', 3)), 3)) mon) m
       where u.status = 'active' and u.intake_year is null and u.start_date is null and u.source_intake_key ~ ':current:' and m.mon is not null)
    select u.*, count(*) over () total from u where u.dated_id is not null order by u.course_id, u.id limit v_limit
  loop
    v_total := r.total;
    v_n := v_n + 1;
    if jsonb_array_length(v_ex) < 3 then
      v_ex := v_ex || jsonb_build_array(jsonb_build_object('intake_id', r.id, 'key', r.source_intake_key, 'label', r.intake_label,
                     'kept_dated', (select jsonb_build_object('id', d.id, 'label', d.intake_label, 'start_date', d.start_date) from catalogue.course_intakes d where d.id = r.dated_id)));
    end if;
    if p_apply then
      update catalogue.course_intakes set status = 'inactive' where id = r.id and status = 'active';
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('intakes', 'intake_undated_retire', r.id::text,
              jsonb_build_object('table', 'catalogue.course_intakes', 'row_id', r.id, 'course_id', r.course_id, 'key', r.source_intake_key,
                                 'before', jsonb_build_object('status', 'active'), 'after', jsonb_build_object('status', 'inactive'),
                                 'kept_dated_intake', r.dated_id, 'reporting_year', v_year, 'reason', p_reason, 'decision', 'COORD-20261208-467 item 2 (Platform Admin)',
                                 'reverse', jsonb_build_object('status', 'active'), 'by', 'S2-Dev-B s1850'), null);
      v_courses := v_courses || r.course_id;
    end if;
  end loop;
  if p_apply and cardinality(v_courses) > 0 then v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes'); end if;  -- republish for the website and Zoho
  return jsonb_build_object('mode', case when p_apply then 'apply' else 'preview' end, 'reporting_year', v_year, 'eligible_total', coalesce(v_total, 0), 'this_call', v_n, 'examples', v_ex, 'published', v_pub);
end $function$;
comment on function security.intake_undated_retire_v1(integer, boolean, text) is
  'CF-247 s1850 (COORD-20261208-467): sets inactive an undated intake (no year, no date) only where the course has an active dated intake in that month in the reporting year; preview first; logged with the reverse.';
revoke all on function security.intake_undated_retire_v1(integer, boolean, text) from public, anon, authenticated;
grant execute on function security.intake_undated_retire_v1(integer, boolean, text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.course_fact_correct_v1', 'L4 admit', 'Admission', 'Governed service correction of course facts from the university''s own page', 'active', '{}'::text[], 's1850', 'COORD-20261208-467'),
  ('function', 'security.course_fact_correct_reverse_v1', 'L4 admit', 'Admission', 'Reverse of a service correction', 'active', '{}'::text[], 's1850', 'COORD-20261208-467'),
  ('function', 'security.intake_undated_retire_v1', 'Layer 2', 'Intake dates', 'Retires undated intakes that a dated intake of the same month replaces', 'active', '{}'::text[], 's1850', 'COORD-20261208-467'),
  ('setting', 'intakes.undated_retire_batch', 'Layer 2', 'Intake dates', 'Rows an undated intake retirement call', 'active', '{}'::text[], 's1850', 'COORD-20261208-467'),
  ('setting', 'intakes.undated_retire_year', 'Layer 2', 'Intake dates', 'Reporting year for the undated intake retirement', 'active', '{}'::text[], 's1850', 'COORD-20261208-467')
on conflict do nothing;
