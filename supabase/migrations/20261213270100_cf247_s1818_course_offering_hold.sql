-- CF-247 s1818 (S2-Dev-B, 8 Dec 2026; COORD-20261208-436, TESTSET-LINKS-1028; Platform Admin 8 Dec 2026 10:5x, charter 5(e) escalation
--   answered: the 63 test-set courses with no page on their university's own current course list are "not currently offered": hidden from
--   students, kept in the catalogue, reversible, and back automatically if the page reappears).
--   Gap: there is no service route for a course-level offering decision.
--   - security.course_offering_hold_v1(p_course_ids, p_evidence {"course_lists": [evidence ids]}, p_reason, p_approved_by): service role or
--     the database owner. A course is held only when it is active, has no active official link and no bound page, its university has a
--     listed current course list stored with page text, and no such list prints its CRICOS (or university) code or its title. It is set
--     lifecycle 'suspended' (search and the website already leave a non-active course out; the consumer API shape is unchanged, G3), a hold
--     row keeps the value it had, and a course_offering_hold event records before, after, evidence, reason and the reverse. At most
--     courses.offering_hold_max a call (new setting). Never deletes; search is refreshed.
--   - security.course_offering_release_v1(p_course_ids, p_reason, p_actor): puts back the value the hold kept, logged.
--   - Automatic release: when pipeline.coverage_course_pages binds a held course's page on a basis of reader rule all.offering_release_bases
--     (global cricos_code, adapter_code, exact_title), the hold is released by trigger, logged; the binding write never fails because of it.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job (a trigger on the binding table). G2: one setting and one reader rule. G3: no consumer object. Nothing dropped or deleted.
-- No spend.

create table if not exists pipeline.course_offering_holds (
  id bigint generated always as identity primary key,
  course_id uuid not null references catalogue.courses(id),
  provider_id uuid not null references catalogue.providers(id),
  state text not null check (state in ('held', 'released')),
  before_lifecycle text not null,
  evidence jsonb not null,
  reason text not null,
  approved_by text not null,
  held_by text not null,
  held_at timestamptz not null default now(),
  hold_event_id bigint,
  released_at timestamptz,
  released_by text,
  release_reason text,
  release_event_id bigint
);
comment on table pipeline.course_offering_holds is 'CF-247 s1818 (COORD-20261208-436): courses held as not currently offered (lifecycle suspended), with the lifecycle they had, the course-list evidence, who approved it, and the release. Kept after release; never deleted.';
create unique index if not exists course_offering_holds_one_held on pipeline.course_offering_holds (course_id) where state = 'held';

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','courses.offering_hold_max','Courses: most held as not offered in one call',
  'The most courses one "not currently offered" hold may take. A larger change goes to the Platform Admin first.',
  'number','100',1,1000,'courses',3670,'D74','security.course_offering_hold_v1','s1818 COORD-20261208-436')
on conflict do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'offering_release_bases', 'Bases that bring a not-offered course back',
   'When a held course''s page is bound again on one of these identity bases, the course is released automatically.',
   'text_list', null, 1, 'bases', 'security.course_offering_auto_release_tg_v1', true, 57, 'CF-247 s1818')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'offering_release_bases', '["cricos_code", "adapter_code", "exact_title"]'::jsonb, 's1818 seed: CRICOS, the university''s own code or the exact title (COORD-20261208-436)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'offering_release_bases' and r.state = 'active');

create or replace function security.course_offering_release_internal_v1(p_course uuid, p_reason text, p_actor text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare h pipeline.course_offering_holds%rowtype; v_now text; v_event bigint;
begin
  select * into h from pipeline.course_offering_holds where course_id = p_course and state = 'held' for update;
  if h.id is null then return jsonb_build_object('course_id', p_course, 'released', false, 'why', 'not held'); end if;
  select c.lifecycle_status into v_now from catalogue.courses c where c.id = p_course for update;
  if v_now = 'suspended' then
    update catalogue.courses set lifecycle_status = h.before_lifecycle, updated_at = now() where id = p_course;
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('courses', 'course_offering_release', p_course::text,
          jsonb_build_object('decision', 'COORD-20261208-436: not currently offered, released', 'course_id', p_course, 'provider_id', h.provider_id, 'hold_id', h.id,
                             'before', jsonb_build_object('lifecycle_status', v_now), 'after', jsonb_build_object('lifecycle_status', case when v_now = 'suspended' then h.before_lifecycle else v_now end),
                             'reason', left(btrim(coalesce(p_reason, '')), 500), 'actor', p_actor), null)
  returning id into v_event;
  update pipeline.course_offering_holds set state = 'released', released_at = now(), released_by = left(coalesce(p_actor, 'unknown'), 120),
         release_reason = left(btrim(coalesce(p_reason, '')), 500), release_event_id = v_event where id = h.id;
  perform search.course_refresh_request_v1(array[p_course], 'course_offering_release');
  insert into search.refresh_requests(requested_by) values ('course offering release: ' || p_course::text);
  return jsonb_build_object('course_id', p_course, 'released', true, 'lifecycle_status', case when v_now = 'suspended' then h.before_lifecycle else v_now end, 'event_id', v_event);
end $function$;
comment on function security.course_offering_release_internal_v1(uuid, text, text) is
  'CF-247 s1818: releases one held course (puts back the lifecycle the hold kept), logged. Called by the release route and the automatic release; not callable directly.';
revoke all on function security.course_offering_release_internal_v1(uuid, text, text) from public, anon, authenticated, service_role;

create or replace function security.course_offering_hold_v1(p_course_ids uuid[], p_evidence jsonb, p_reason text, p_approved_by text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_by text := btrim(coalesce(p_approved_by, ''));
  v_ids uuid[];
  v_max integer := greatest(1, security.pipeline_num_v1('courses.offering_hold_max', 100)::integer);
  v_lists jsonb;
  c record;
  v_texts text[];
  v_codes text[];
  v_why text; v_after text; v_event bigint; v_hold bigint;
  v_res jsonb := '[]'::jsonb;
  v_held uuid[] := '{}';
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the hold' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_by) < 2 then raise exception 'INVALID_INPUT: name who approved the hold' using errcode = '22023'; end if;
  select array_agg(distinct x) into v_ids from unnest(coalesce(p_course_ids, '{}'::uuid[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(v_ids) > v_max then
    raise exception 'INVALID_INPUT: % courses is more than courses.offering_hold_max (%); a larger change goes to the Platform Admin', cardinality(v_ids), v_max using errcode = '22023';
  end if;
  -- the listed course lists: each a stored capture with page text
  select coalesce(jsonb_agg(jsonb_build_object('evidence_id', e.id, 'provider_id', coalesce(nullif(e.metadata->>'provider_id', ''), e.entity_id::text), 'url', e.source_url,
                                               'host', lower(substring(e.source_url from '^https?://(?:www[.])?([^/?#]+)')), 'text', t.txt)), '[]'::jsonb)
    into v_lists
    from pipeline.evidence_artifacts e
    join lateral (select r.output->>'text' txt from pipeline.reader_job_item_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
                   and coalesce(r.output->>'text', '') <> '' order by r.recorded_at desc limit 1) t on true
   where e.id in (select (x #>> '{}')::uuid from jsonb_array_elements(case when jsonb_typeof(p_evidence->'course_lists') = 'array' then p_evidence->'course_lists' else '[]'::jsonb end) x
                   where pg_input_is_valid(x #>> '{}', 'uuid'));
  if jsonb_array_length(v_lists) = 0 then raise exception 'INVALID_INPUT: evidence.course_lists names no stored course list with page text' using errcode = '22023'; end if;

  for c in select x.id, co.provider_id, co.lifecycle_status, co.course_code, coalesce(nullif(co.display_title, ''), co.canonical_title) title
             from unnest(v_ids) x(id) left join catalogue.courses co on co.id = x.id order by x.id
  loop
    v_why := null; v_event := null;
    if c.provider_id is null then v_why := 'no such course';
    elsif exists (select 1 from pipeline.course_offering_holds h where h.course_id = c.id and h.state = 'held') then v_why := 'already held';
    elsif c.lifecycle_status is distinct from 'active' then v_why := 'not active (' || coalesce(c.lifecycle_status, 'none') || ')';
    elsif exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.status = 'active' and l.link_type in ('official_course', 'official')) then v_why := 'has an active official link';
    elsif exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound') then v_why := 'has a bound page';
    else
      -- the course lists of its university: by provider, else by one of the provider's hosts
      select array_agg(l->>'text') into v_texts from jsonb_array_elements(v_lists) l
       where l->>'provider_id' = c.provider_id::text
          or exists (select 1 from unnest(security.provider_hosts_v1(c.provider_id)) h where l->>'host' = lower(h) or l->>'host' like '%.' || lower(h));
      select array_agg(distinct upper(btrim(x))) into v_codes from (
        select c.course_code x union all
        select cr.registration_code from catalogue.course_registrations cr where cr.course_id = c.id and cr.status = 'active') z where coalesce(btrim(x), '') <> '';
      if coalesce(cardinality(v_texts), 0) = 0 then v_why := 'no listed course list of its university';
      elsif exists (select 1 from unnest(v_texts) t, unnest(coalesce(v_codes, '{}'::text[])) k where t ~* ('\m' || k || '\M')) then v_why := 'its code is printed on its university''s course list';
      elsif exists (select 1 from unnest(v_texts) t where security.gdam_printed_v1(t, c.title)) then v_why := 'its title is printed on its university''s course list';
      else
        begin
          update catalogue.courses set lifecycle_status = 'suspended', updated_at = now() where id = c.id and lifecycle_status = 'active';
          select co.lifecycle_status into v_after from catalogue.courses co where co.id = c.id;
          if v_after is distinct from 'suspended' then
            v_why := 'the lifecycle is locked by hand';
          else
            insert into pipeline.admin_control_events(area, action, target, detail, actor)
            values ('courses', 'course_offering_hold', c.id::text,
                    jsonb_build_object('decision', 'COORD-20261208-436: not currently offered (Platform Admin approved)', 'course_id', c.id, 'provider_id', c.provider_id,
                                       'before', jsonb_build_object('lifecycle_status', c.lifecycle_status), 'after', jsonb_build_object('lifecycle_status', 'suspended'),
                                       'codes', to_jsonb(v_codes), 'title', c.title,
                                       'course_lists', (select jsonb_agg(l - 'text') from jsonb_array_elements(v_lists) l where l->>'text' = any(v_texts)),
                                       'reason', v_reason, 'approved_by', v_by,
                                       'reverse', format('select security.course_offering_release_v1(array[%L]::uuid[], <reason>, <actor>)', c.id)), null)
            returning id into v_event;
            insert into pipeline.course_offering_holds(course_id, provider_id, state, before_lifecycle, evidence, reason, approved_by, held_by, hold_event_id)
            values (c.id, c.provider_id, 'held', c.lifecycle_status,
                    jsonb_build_object('course_lists', (select jsonb_agg(l - 'text') from jsonb_array_elements(v_lists) l where l->>'text' = any(v_texts)), 'given', p_evidence),
                    v_reason, v_by, security.session_actor_v1(), v_event)
            returning id into v_hold;
            v_held := v_held || c.id;
          end if;
        exception when others then
          v_why := left(sqlerrm, 300);
        end;
      end if;
    end if;
    v_res := v_res || jsonb_build_array(jsonb_build_object('course_id', c.id, 'held', v_why is null, 'why', v_why, 'event_id', v_event));
  end loop;

  if cardinality(v_held) > 0 then
    perform search.course_refresh_request_v1(v_held, 'course_offering_hold');
    insert into search.refresh_requests(requested_by) values ('course offering hold: ' || cardinality(v_held) || ' courses');
  end if;
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids), 'held', cardinality(v_held), 'courses', v_res);
end $function$;
comment on function security.course_offering_hold_v1(uuid[], jsonb, text, text) is
  'CF-247 s1818 (COORD-20261208-436): holds courses as not currently offered (lifecycle suspended) when they have no active official link, no bound page and are not on their university''s stored current course list. Logged, reversible (course_offering_release_v1), released automatically when the page is bound again.';
revoke all on function security.course_offering_hold_v1(uuid[], jsonb, text, text) from public, anon, authenticated;
grant execute on function security.course_offering_hold_v1(uuid[], jsonb, text, text) to service_role;

create or replace function security.course_offering_release_v1(p_course_ids uuid[], p_reason text, p_actor text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_res jsonb := '[]'::jsonb; x uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the release' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  foreach x in array coalesce(p_course_ids, '{}'::uuid[]) loop
    v_res := v_res || jsonb_build_array(security.course_offering_release_internal_v1(x, p_reason, coalesce(nullif(btrim(p_actor), ''), security.session_actor_v1())));
  end loop;
  return jsonb_build_object('ok', true, 'courses', v_res);
end $function$;
comment on function security.course_offering_release_v1(uuid[], text, text) is
  'CF-247 s1818 (COORD-20261208-436): the reverse of course_offering_hold_v1: puts back the lifecycle each hold kept, logged.';
revoke all on function security.course_offering_release_v1(uuid[], text, text) from public, anon, authenticated;
grant execute on function security.course_offering_release_v1(uuid[], text, text) to service_role;

create or replace function security.course_offering_auto_release_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if new.status = 'bound' and new.course_id is not null
     and exists (select 1 from pipeline.course_offering_holds h where h.course_id = new.course_id and h.state = 'held')
     and coalesce(security.reader_rule_v1(null, 'all', 'offering_release_bases', null), '[]'::jsonb) ? coalesce(new.identity_basis, '') then
    begin
      perform security.course_offering_release_internal_v1(new.course_id, 'page proven again: ' || new.identity_basis || ' ' || coalesce(new.url, ''), 'auto:coverage_course_pages');
    exception when others then
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('courses', 'course_offering_auto_release_failed', new.course_id::text, jsonb_build_object('error', left(sqlerrm, 300), 'url', new.url), null);
    end;
  end if;
  return new;
end $function$;
comment on function security.course_offering_auto_release_tg_v1() is
  'CF-247 s1818: releases a held course when its page is bound again on a basis of reader rule all.offering_release_bases; never fails the binding write.';
revoke all on function security.course_offering_auto_release_tg_v1() from public, anon, authenticated;
create trigger course_offering_auto_release after insert or update of status, identity_basis on pipeline.coverage_course_pages
  for each row execute function security.course_offering_auto_release_tg_v1();

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.course_offering_holds', 'L4 admit', 'Admission', 'Courses held as not currently offered, with the lifecycle they had and the release', 'active', '{}'::text[], 's1818', 'COORD-20261208-436'),
  ('function', 'security.course_offering_hold_v1', 'L4 admit', 'Admission', 'Service: hold courses as not currently offered (lifecycle suspended), logged, reversible', 'active', '{}'::text[], 's1818', 'COORD-20261208-436'),
  ('function', 'security.course_offering_release_v1', 'L4 admit', 'Admission', 'Service: release held courses (the reverse)', 'active', '{}'::text[], 's1818', 'COORD-20261208-436'),
  ('function', 'security.course_offering_release_internal_v1', 'L4 admit', 'Admission', 'Releases one held course; used by the release route and the trigger', 'active', '{}'::text[], 's1818', 'COORD-20261208-436'),
  ('function', 'security.course_offering_auto_release_tg_v1', 'L4 admit', 'Admission', 'Trigger: a held course comes back when its page is bound again', 'active', '{}'::text[], 's1818', 'COORD-20261208-436'),
  ('setting', 'courses.offering_hold_max', 'L4 admit', 'Admission', 'The most courses one not-offered hold may take', 'active', '{}'::text[], 's1818', 'COORD-20261208-436')
on conflict do nothing;
