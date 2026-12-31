-- CF-247 s2327 Cycle-UpdateAllFields, steps 1 (due), 2 (look) and 3 (new address) (UPDATE-CYCLE-V743.md section 5 piece 4; COORD-S1 release 522 section 2; author lane S1-Build-2; S1-Build numbers,
-- merges and deploys). Database only. Generic engine: no university, country, course, phrase or value is written here; every time is a setting.
--   (1) security.cycle_due_v1(university, fields, courses, at): what is due and why. A field is looked at on the course's own page and on the document its live value rests on (a fee list, a calendar,
--       a policy, a guide), so a changed list reaches its courses without a list of lists. TIME_PASSED, NEW_COPY_STORED (a later stored copy nobody has looked at) or CLOSED_SINCE (an award).
--   (2) security.cycle_look_start_v1 stores one run's due lines, one look for each address. security.cycle_look_step_v1 moves the looks on: the stored copy first, else one capture made the way the copy
--       in use was made; a stored copy counts only when it was made that way too (the same clicks, cookie and format, never a plain read for a rendered one), or in the view the settings declare; the same bytes, or the same page text, is UNCHANGED and writes nothing. A changed course page is read, and bound only when it proves the same course; else HELD, old copy kept.
--   (3) an address that names a year: the same address with a later year, taken only from what the university itself lists (its site map and its stored documents), is a row of
--       pipeline.cycle_address_proposals. Nothing is guessed, fetched or registered from it. None found: NOT_PUBLISHED_YET.
--   (4) security.cycle_hand_over_v1 gives the changed lines to steps 4 and 5 (security.cycle_update_start_v1, s2326), once each.
--   Ships off: setting cycle.update_on is 0. No job or schedule calls any of this.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, no rule row. No temporary objects. No catalogue value is written by this part. Spend: none by this file; on, a look is a plain read
-- first, within the limits on Settings.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2327-cycle-due-and-look-contract.spec.mjs; rolled-back database test supabase/tests/s2327_cycle_due_and_look.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.ondemand_page_capture_v3(uuid,text,text,text,text,text,jsonb)', '0e1ce2965b3fa6235116a21f189010e0'),
      ('security.course_page_rebind_v2(uuid,text,text,text)', '4302b280d2827c7ce7c6b85b0f0250ec'),
      ('security.page_text_ensure_v1(uuid,uuid[],text,integer)', '935b97f53ced5fd172030fcd867e83b5')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2327 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regclass('pipeline.cycle_due_lines') is not null then raise exception 's2327 pre-flight: the due lines already exist'; end if;
  perform set_config('s2327.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
select 'pipeline', v.key, v.label, v.help, v.kind, v.value::jsonb, v.lo, v.hi, v.unit, v.sort, 'CF-247 s2327 Cycle-UpdateAllFields (COORD-S1 release 522 section 2): starting values of UPDATE-CYCLE-V743.md section 3', 'Governance',
       'security.cycle_due_v1, security.cycle_look_start_v1, security.cycle_look_step_v1 (s2327)', now()
  from (values
    ('cycle.update_on', 'Update cycle: on', '1: the due values of a university can be read again and compared with what is live, and a changed one replaced. 0: the update cycle starts nothing.', 'number', '0', 0, 1, 'switch', 3997),
    ('cycle.days.links', 'Update cycle: course link again after', 'Days after which a course page is looked at again for its link.', 'number', '30', 1, 365, 'days', 3998),
    ('cycle.days.fees', 'Update cycle: fee again after', 'Days after which a fee is looked at again on its course page and in its fee list, outside the season.', 'number', '30', 1, 365, 'days', 3999),
    ('cycle.days.fees_season', 'Update cycle: fee again after, in season', 'The same in the months of cycle.season_months, when universities publish next year''s fees.', 'number', '7', 1, 365, 'days', 4000),
    ('cycle.season_months', 'Update cycle: fee season', 'The months (1 to 12, Melbourne time) in which fees are looked at more often.', 'list', '[8, 9, 10, 11, 12, 1]', null, null, 'months', 4001),
    ('cycle.days.intakes', 'Update cycle: start dates again after', 'Days after which start dates are looked at again on the course page and in the calendar.', 'number', '30', 1, 365, 'days', 4002),
    ('cycle.days.deadline', 'Update cycle: closing dates again after', 'Days after which application closing dates are looked at again (only courses that show one).', 'number', '14', 1, 365, 'days', 4003),
    ('cycle.days.english', 'Update cycle: English again after', 'Days after which English scores are looked at again on the course page and in the policy.', 'number', '60', 1, 365, 'days', 4004),
    ('cycle.days.entry_wording', 'Update cycle: entry wording again after', 'Days after which the entry requirement wording is looked at again.', 'number', '60', 1, 365, 'days', 4005),
    ('cycle.days.aer', 'Update cycle: entry marks again after', 'Days after which a university''s entry marks documents are looked at again.', 'number', '60', 1, 365, 'days', 4006),
    ('cycle.days.award', 'Update cycle: awards again after', 'Days after which an award''s page is looked at again.', 'number', '30', 1, 365, 'days', 4007),
    ('cycle.days.award_closing', 'Update cycle: awards again after, near closing', 'The same for an award that closes within cycle.award_closing_window_days.', 'number', '7', 1, 365, 'days', 4008),
    ('cycle.award_closing_window_days', 'Update cycle: an award is near closing within', 'Days before its closing date in which an award''s page is looked at more often.', 'number', '30', 1, 365, 'days', 4009),
    ('cycle.days.description', 'Update cycle: description again after', 'Days after which a course description is looked at again.', 'number', '180', 1, 730, 'days', 4010),
    ('cycle.pages_per_run', 'Update cycle: addresses a run', 'At most this many addresses are looked at in one run of one university, the longest unchecked first.', 'number', '200', 1, 1000, 'addresses', 4011),
    ('cycle.looks_per_step', 'Update cycle: addresses a step', 'At most this many addresses move on in one step of a run.', 'number', '10', 1, 100, 'addresses', 4012),
    ('cycle.look_wait_minutes', 'Update cycle: wait for an answer', 'Minutes a look waits for a capture or a reading before it is held by that name.', 'number', '60', 5, 1440, 'minutes', 4013)) v(key, label, help, kind, value, lo, hi, unit, sort)
on conflict (toolset_key, key) do nothing;

create table pipeline.cycle_look_runs (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null,
  actor uuid,
  reason text not null,
  state text not null default 'looking' check (state in ('looking', 'looked')),
  left_for_next integer not null default 0,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create unique index cycle_look_runs_one_open on pipeline.cycle_look_runs (provider_id) where state = 'looking';
comment on table pipeline.cycle_look_runs is 'CF-247 s2327: one run of the update cycle''s due and look steps for one university; at most one open.';

create table pipeline.cycle_looks (
  id bigint generated always as identity primary key,
  run_id uuid not null references pipeline.cycle_look_runs (id),
  provider_id uuid not null,
  url text not null,
  url_kind text not null check (url_kind in ('page', 'source')),
  state text not null default 'due' check (state in ('due', 'asked', 'text', 'read', 'done')),
  base_evidence_id uuid not null,
  evidence_id uuid,
  crawl_id uuid,
  outcome text check (outcome in ('UNCHANGED', 'NEW_COPY', 'HELD')),
  why text,
  next_address text check (next_address in ('PROPOSED', 'NOT_PUBLISHED_YET', 'NOT_LISTED')),
  asked_at timestamptz,
  looked_at timestamptz,
  created_at timestamptz not null default now(),
  unique (run_id, url)
);
create index cycle_looks_url on pipeline.cycle_looks (url, looked_at desc);
create index cycle_looks_open on pipeline.cycle_looks (run_id, id) where state <> 'done';
comment on table pipeline.cycle_looks is 'CF-247 s2327: one address looked at in a run: the copy in use, the new copy, and UNCHANGED, NEW_COPY or HELD with its reason.';

create table pipeline.cycle_due_lines (
  id bigint generated always as identity primary key,
  run_id uuid not null references pipeline.cycle_look_runs (id),
  look_id bigint references pipeline.cycle_looks (id),
  provider_id uuid not null,
  course_id uuid,
  award_id uuid,
  field text not null,
  url text,
  reason text not null check (reason in ('TIME_PASSED', 'NEW_COPY_STORED', 'CLOSED_SINCE')),
  last_checked_at timestamptz,
  due_since timestamptz not null,
  evidence_id uuid,
  copy_is_new boolean,
  look_outcome text check (look_outcome in ('UNCHANGED', 'NEW_COPY', 'HELD', 'NO_LOOK_NEEDED')),
  look_why text,
  handed_at timestamptz,
  update_run_id uuid,
  created_at timestamptz not null default now(),
  unique nulls not distinct (run_id, course_id, award_id, field, url),
  check (course_id is null or award_id is null)
);
create index cycle_due_lines_look on pipeline.cycle_due_lines (look_id);
create index cycle_due_lines_hand on pipeline.cycle_due_lines (run_id) where handed_at is null and look_outcome in ('NEW_COPY', 'NO_LOOK_NEEDED');
comment on table pipeline.cycle_due_lines is 'CF-247 s2327: what is due and why, one line for each field of a course, an award or the university (both ids empty) and the address it is looked at on; what the look found; when it was handed to the read.';

create table pipeline.cycle_address_proposals (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  old_url text not null,
  new_url text not null,
  new_year integer,
  found_in text not null check (found_in in ('site_map', 'stored_document', 'redirect')),
  look_id bigint references pipeline.cycle_looks (id),
  created_at timestamptz not null default now(),
  unique (provider_id, old_url, new_url)
);
comment on table pipeline.cycle_address_proposals is 'CF-247 s2327: a later year''s address, or the address a page moved to, found in what the university itself lists; a proposal only: nothing is registered or bound from it.';

alter table pipeline.cycle_look_runs enable row level security;
alter table pipeline.cycle_looks enable row level security;
alter table pipeline.cycle_due_lines enable row level security;
alter table pipeline.cycle_address_proposals enable row level security;
revoke all on pipeline.cycle_look_runs, pipeline.cycle_looks, pipeline.cycle_due_lines, pipeline.cycle_address_proposals from public, anon, authenticated;

create function security.cycle_field_days_v1(p_field text, p_at timestamptz, p_closes date default null)
returns integer
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2327: the days after which a field is looked at again: a fee sooner in its season, an award sooner near its closing date
  select greatest(1, security.pipeline_num_v1('cycle.days.' || case
           when p_field = 'fees' and coalesce(security.toolset_setting('pipeline', 'cycle.season_months'), '[]'::jsonb) @> to_jsonb(extract(month from p_at at time zone 'Australia/Melbourne')::integer) then 'fees_season'
           when p_field = 'award' and p_closes between (p_at at time zone 'Australia/Melbourne')::date
                and (p_at at time zone 'Australia/Melbourne')::date + security.pipeline_num_v1('cycle.award_closing_window_days', 30)::integer then 'award_closing'
           else p_field end, 30))::integer
$function$;
comment on function security.cycle_field_days_v1(text, timestamptz, date) is 'CF-247 s2327: days after which one field is looked at again, from the cycle.days settings.';

create function security.cycle_address_shape_v1(p_url text)
returns text
language sql immutable set search_path to ''
as $function$
  -- CF-247 s2327: an address with its years and its long file numbers taken out, so that two years' editions of one document compare equal
  select regexp_replace(regexp_replace(lower(split_part(p_url, '#', 1)), '(^|[^0-9])20[0-9]{2}(?![0-9])', '\1~', 'g'), '[0-9]{4,}', '#', 'g')
$function$;
comment on function security.cycle_address_shape_v1(text) is 'CF-247 s2327: an address without its years and long file numbers, for finding the next year''s edition.';

create function security.cycle_address_year_v1(p_url text)
returns integer
language sql immutable set search_path to ''
as $function$
  -- CF-247 s2327: the latest year an address names, or null
  select max(m[1]::integer) from regexp_matches(split_part(p_url, '#', 1), '(?:^|[^0-9])(20[0-9]{2})(?![0-9])', 'g') m
$function$;
comment on function security.cycle_address_year_v1(text) is 'CF-247 s2327: the latest year named in an address, or null.';

create function security.cycle_copy_made_v1(p_evidence uuid)
returns jsonb
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2327: how a stored copy was made: its clicks and waits, cookie and format, and whether it is a rendered read (true), a plain read (false) or not recorded (null)
  select jsonb_build_object('actions', case when jsonb_typeof(k.page_actions) = 'array' and k.page_actions <> '[]'::jsonb then k.page_actions end, 'cookie', k.request_cookie, 'format', k.page_format,
                            'rendered', case when e.metadata->>'read_via' like 'firecrawl%' then true when e.metadata->>'read_via' = 'direct_read' then false end)
    from pipeline.evidence_artifacts e
    left join pipeline.ondemand_crawls k on k.id = case when pg_input_is_valid(e.metadata->>'crawl_id', 'uuid') then (e.metadata->>'crawl_id')::uuid end
   where e.id = p_evidence
$function$;
comment on function security.cycle_copy_made_v1(uuid) is 'CF-247 s2327: how a stored copy was made: clicks, cookie, format, rendered or plain.';

create function security.cycle_copy_usable_v1(p_provider uuid, p_url text, p_base uuid, p_later uuid)
returns boolean
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2327 (S1-Acceptance 30 Dec 2026 22:16): a later copy of an address stands in for the copy in use only when it shows the same view: made the same way, or in the view the university's settings declare
declare a jsonb := security.cycle_copy_made_v1(p_base); b jsonb := security.cycle_copy_made_v1(p_later); v jsonb;
begin
  if (a->>'rendered')::boolean and not coalesce((b->>'rendered')::boolean, false) then return false; end if;  -- a plain read may miss what the rendered page shows
  if a - 'rendered' = b - 'rendered' then return true; end if;
  if b->'actions' = 'null'::jsonb and b->'cookie' = 'null'::jsonb then return false; end if;
  v := security.course_page_cycle_view_v1(p_provider, p_url, security.d74_reporting_year_v1());
  return coalesce(lower(v->>'url') = lower(split_part(p_url, '#', 1)) and coalesce(nullif(v->'actions', '[]'::jsonb), 'null'::jsonb) = b->'actions' and v->>'cookie' is not distinct from b->>'cookie', false);
end $function$;
comment on function security.cycle_copy_usable_v1(uuid, text, uuid, uuid) is 'CF-247 s2327: whether a later stored copy shows the same view of the page as the copy in use.';

-- (1)
create function security.cycle_due_v1(p_provider uuid, p_fields text[] default null, p_courses uuid[] default null, p_at timestamptz default now())
returns table (course_id uuid, award_id uuid, field text, url text, url_kind text, evidence_id uuid, last_checked_at timestamptz, due_since timestamptz, reason text, newer_copy uuid)
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2327: every due field of one university, with the address it is looked at on, the copy in use, when it was last checked and why it is due
  with c as materialized (
    select k.id from catalogue.courses k where k.provider_id = p_provider and k.lifecycle_status = 'active' and k.open_to_international and (p_courses is null or k.id = any (p_courses))
  ), pg as materialized (
    select g.course_id, g.url, g.evidence_id from pipeline.coverage_course_pages g join c on c.id = g.course_id where g.status = 'bound' and g.evidence_id is not null and g.url is not null
  ), shows as materialized (  -- the live values and the copy each one rests on
    select f.course_id, 'fees' field, f.evidence_id from catalogue.course_fees f join c on c.id = f.course_id where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international'
    union select i.course_id, 'intakes', i.evidence_id from catalogue.course_intakes i join c on c.id = i.course_id where i.status = 'active'
    union select i.course_id, 'deadline', i.evidence_id from catalogue.course_intakes i join c on c.id = i.course_id where i.status = 'active' and i.application_deadline is not null
    union select q.course_id, 'english', q.evidence_id from catalogue.course_english_requirements q join c on c.id = q.course_id where q.status = 'active'
    union select q.course_id, 'entry_wording', q.evidence_id from catalogue.course_entry_requirements q join c on c.id = q.course_id where q.status = 'active' and q.country_id is null
  ), want as materialized (
    select pg.course_id, null::uuid award_id, f.field, pg.url, 'page' url_kind, pg.evidence_id, null::date closes
      from pg cross join unnest(string_to_array('links fees intakes deadline english entry_wording description', ' ')) f(field)
     where f.field <> 'deadline' or exists (select 1 from shows s where s.course_id = pg.course_id and s.field = 'deadline')
    union all
    select s.course_id, null, s.field, e.source_url, 'source', (array_agg(e.id order by e.captured_at desc nulls last, e.id))[1], null
      from shows s join pipeline.evidence_artifacts e on e.id = s.evidence_id and e.source_url ~* '^https://' and e.storage_path is not null
     where not exists (select 1 from pipeline.coverage_course_pages g where g.url = e.source_url and g.status = 'bound') group by s.course_id, s.field, e.source_url
    union all
    select null, null, 'aer', e.source_url, 'source', (array_agg(e.id order by e.captured_at desc nulls last, e.id))[1], null
      from catalogue.provider_entry_matrix m join pipeline.evidence_artifacts e on e.id = m.evidence_id and e.source_url ~* '^https://' and e.storage_path is not null
     where m.provider_id = p_provider and m.status = 'active' and p_courses is null group by e.source_url
    union all
    select null, s.id, 'award', e.source_url, 'source', e.id, s.application_close_date
      from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id and e.source_url ~* '^https://' and e.storage_path is not null
     where s.provider_id = p_provider and s.lifecycle_status = 'active' and s.publication_status = 'published' and p_courses is null
  ), u as materialized (  -- each address once: when it was last checked, and a later stored copy nobody has looked at
    select a.url, a.evidence_id, greatest(e.captured_at, l.looked_at) checked, n.id newer, n.captured_at newer_at
      from (select distinct on (w.url) w.url, w.evidence_id from want w join pipeline.evidence_artifacts z on z.id = w.evidence_id order by w.url, z.captured_at desc nulls last, w.evidence_id) a
      join pipeline.evidence_artifacts e on e.id = a.evidence_id
      left join lateral (select max(k.looked_at) looked_at from pipeline.cycle_looks k where k.url = a.url and k.outcome in ('UNCHANGED', 'NEW_COPY')) l on true
      left join lateral (select x.id, x.captured_at, x.content_hash from pipeline.evidence_artifacts x
                          where lower(x.source_url) = lower(a.url) and x.source_url = a.url and x.captured_at > e.captured_at and x.storage_path is not null and x.valid_to is null
                            and x.evidence_type = e.evidence_type and x.mime_type is not distinct from e.mime_type and security.cycle_copy_usable_v1(p_provider, a.url, a.evidence_id, x.id)
                          order by x.captured_at desc, x.id limit 1) n
             on n.content_hash is distinct from e.content_hash and not exists (select 1 from pipeline.cycle_looks k where k.url = a.url and k.evidence_id = n.id and k.state = 'done')
  )
  select w.course_id, w.award_id, w.field, w.url, w.url_kind, u.evidence_id, u.checked, d.since, d.reason, u.newer
    from want w join u on u.url = w.url
    cross join lateral (select u.checked + make_interval(days => security.cycle_field_days_v1(w.field, p_at, w.closes)) again) t
    cross join lateral (select case when w.field = 'award' and w.closes < (p_at at time zone 'Australia/Melbourne')::date then 'CLOSED_SINCE' when u.newer is not null then 'NEW_COPY_STORED' when t.again <= p_at then 'TIME_PASSED' end reason,
                               case when w.field = 'award' and w.closes < (p_at at time zone 'Australia/Melbourne')::date then w.closes::timestamptz when u.newer is not null then u.newer_at else t.again end since) d
   where d.reason is not null and (p_fields is null or w.field = any (p_fields))
$function$;
comment on function security.cycle_due_v1(uuid, text[], uuid[], timestamptz) is 'CF-247 s2327: what is due to be looked at again for one university and why; reads only.';

-- (2)
create function security.cycle_look_start_v1(p_provider uuid, p_fields text[], p_courses uuid[], p_actor uuid, p_reason text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2327: stores one run's due lines and one look for each address, the longest unchecked first; asks nothing of any site
declare v_reason text := left(btrim(coalesce(p_reason, '')), 300); v_run uuid; v_max integer := greatest(1, security.pipeline_num_v1('cycle.pages_per_run', 200)::integer); v_left integer; v_n integer;  -- fixed: room for the reason in the receipts
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('cycle.update_on', 0) < 1 then raise exception 'OFF: cycle.update_on is 0; the update cycle starts nothing' using errcode = '22023'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if exists (select 1 from unnest(p_fields) f where f <> all (string_to_array('links fees intakes deadline description english entry_wording aer award', ' '))) then raise exception 'INVALID_INPUT: an unknown field is named' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider and p.lifecycle_status = 'active') then raise exception 'INVALID_INPUT: not an active university' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cycle_look:' || p_provider::text, 0));
  if exists (select 1 from pipeline.cycle_look_runs r where r.provider_id = p_provider and r.state = 'looking') then return jsonb_build_object('started', false, 'why', 'BUSY'); end if;
  insert into pipeline.cycle_look_runs (provider_id, actor, reason) values (p_provider, p_actor, v_reason) returning id into v_run;
  with d as materialized (select * from security.cycle_due_v1(p_provider, p_fields, p_courses)),
  a as (select d.url, min(d.url_kind) url_kind, min(d.last_checked_at) checked, (array_agg(d.evidence_id))[1] ev, (array_agg(d.newer_copy))[1] newer, bool_or(d.reason = 'NEW_COPY_STORED') has_new,
               row_number() over (order by min(d.last_checked_at), d.url) rn from d where d.reason <> 'CLOSED_SINCE' group by d.url),
  k as (insert into pipeline.cycle_looks (run_id, provider_id, url, url_kind, state, base_evidence_id, evidence_id, asked_at)
        select v_run, p_provider, a.url, a.url_kind, case when a.newer is not null then 'text' else 'due' end, a.ev, a.newer, case when a.newer is not null then now() end from a where a.rn <= v_max returning id, url),
  l as (insert into pipeline.cycle_due_lines (run_id, look_id, provider_id, course_id, award_id, field, url, reason, last_checked_at, due_since, look_outcome)
        select v_run, k.id, p_provider, d.course_id, d.award_id, d.field, d.url, d.reason, d.last_checked_at, d.due_since, case when d.reason = 'CLOSED_SINCE' then 'NO_LOOK_NEEDED' end
          from d left join k on k.url = d.url and d.reason <> 'CLOSED_SINCE' where k.id is not null or d.reason = 'CLOSED_SINCE' returning 1)
  select (select count(*) from a where a.rn > v_max), (select count(*) from l) into v_left, v_n;
  update pipeline.cycle_look_runs r set left_for_next = v_left,
         state = case when exists (select 1 from pipeline.cycle_looks k where k.run_id = v_run) then 'looking' else 'looked' end,
         finished_at = case when not exists (select 1 from pipeline.cycle_looks k where k.run_id = v_run) then now() end where r.id = v_run;
  return jsonb_build_object('started', true, 'run', v_run, 'due', v_n, 'addresses', (select count(*) from pipeline.cycle_looks k where k.run_id = v_run), 'left_for_next', v_left,
                            'reasons', (select jsonb_object_agg(z.reason, z.n) from (select t.reason, count(*) n from pipeline.cycle_due_lines t where t.run_id = v_run group by 1) z));
end $function$;
comment on function security.cycle_look_start_v1(uuid, text[], uuid[], uuid, text) is 'CF-247 s2327: starts one run of the update cycle''s look for one university: its due lines and one look for each address; off while cycle.update_on is 0; service only.';

-- (3)
create function security.cycle_next_address_v1(p_run uuid)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2327: the later year's edition of each address of a run that names a year, only from what the university itself lists: its newest site maps and its stored documents. One reading of those
-- lists for the whole run. A proposal, never a fetch
declare v_p uuid; v_last integer := security.d74_reporting_year_v1() + 1; v_days integer := greatest(1, security.pipeline_num_v1('fetch.remap_days', 30)::integer); v_years text; v_map boolean;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select r.provider_id into v_p from pipeline.cycle_look_runs r where r.id = p_run;
  -- the years worth looking for: after the earliest year an address of this run names, to the year after the reporting year
  select string_agg(y::text, '|') into v_years from generate_series((select min(security.cycle_address_year_v1(k.url)) + 1 from pipeline.cycle_looks k where k.run_id = p_run), v_last) y;
  if v_years is null then return '{}'::jsonb; end if;
  v_map := exists (select 1 from pipeline.university_site_maps m where m.provider_id = v_p and m.state = 'done' and m.finished_at > now() - make_interval(days => v_days));
  insert into pipeline.cycle_address_proposals (provider_id, old_url, new_url, new_year, found_in, look_id)
  with k as materialized (select z.id, z.url, z.y, security.cycle_address_shape_v1(z.url) shape from (select q.id, q.url, security.cycle_address_year_v1(q.url) y from pipeline.cycle_looks q where q.run_id = p_run) z where z.y is not null),
  x as materialized (
    select z.url, min(z.found_in) found_in from (
      select split_part(u.url, '#', 1) url, 'site_map' found_in from pipeline.university_site_maps m join pipeline.site_map_returns s on s.map_id = m.id cross join lateral unnest(s.urls) u(url)
       where m.provider_id = v_p and m.state = 'done' and m.finished_at > now() - make_interval(days => v_days) and u.url ~ v_years
      union all
      select split_part(e.source_url, '#', 1), 'stored_document' from pipeline.evidence_artifacts e where e.entity_id = v_p and e.source_url ~ v_years and e.storage_path is not null and e.valid_to is null) z
     where z.url ~* '^https://' group by z.url),
  c as materialized (select x.url, x.found_in, security.cycle_address_year_v1(x.url) y, security.cycle_address_shape_v1(x.url) shape from x)
  select v_p, k.url, c.url, c.y, c.found_in, k.id from k join c on c.shape = k.shape and c.y > k.y and c.y <= v_last
   where security.provider_page_host_v1(v_p, c.url) is not distinct from 'own'
  on conflict (provider_id, old_url, new_url) do nothing;
  update pipeline.cycle_looks q
     set next_address = case when exists (select 1 from pipeline.cycle_address_proposals p where p.provider_id = v_p and p.old_url = q.url and p.new_year > security.cycle_address_year_v1(q.url)) then 'PROPOSED'
                             when v_map then 'NOT_PUBLISHED_YET' else 'NOT_LISTED' end  -- NOT_LISTED: no recent site map to say so from
   where q.run_id = p_run and security.cycle_address_year_v1(q.url) is not null;
  return coalesce((select jsonb_object_agg(z.a, z.n) from (select q.next_address a, count(*) n from pipeline.cycle_looks q where q.run_id = p_run and q.next_address is not null group by 1) z), '{}'::jsonb);
end $function$;
comment on function security.cycle_next_address_v1(uuid) is 'CF-247 s2327: proposes the later year''s edition of each address of a run that names a year, from the university''s own site map and stored documents; service only.';

create function security.cycle_look_settle_v1(p_look bigint, p_outcome text, p_why text)
returns void
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2327: ends one look: its outcome on each of its lines that has none yet
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  update pipeline.cycle_looks k set state = 'done', outcome = p_outcome, why = left(p_why, 300), looked_at = now() where k.id = p_look;  -- fixed: display width
  update pipeline.cycle_due_lines t set look_outcome = p_outcome, look_why = left(p_why, 300), copy_is_new = p_outcome = 'NEW_COPY', evidence_id = case when p_outcome = 'NEW_COPY' then k.evidence_id else k.base_evidence_id end  -- fixed: display width
    from pipeline.cycle_looks k where k.id = p_look and t.look_id = k.id and t.look_outcome is null;
end $function$;
comment on function security.cycle_look_settle_v1(bigint, text, text) is 'CF-247 s2327: ends one look and answers its due lines; service only.';

create function security.cycle_look_step_v1(p_run uuid, p_max integer default null)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2327: moves the looks of one run on, a few addresses a call. Asked again it only looks for the answers it waits for
declare
  r pipeline.cycle_look_runs; k pipeline.cycle_looks; w pipeline.ondemand_crawls; v_base pipeline.evidence_artifacts; v_new pipeline.evidence_artifacts; v_view jsonb; v_res jsonb; v_why text; v_old text; v_text text; v_st text; t record; v_ok integer; v_bad text; v_made jsonb; v_less text;
  v_max integer := greatest(1, coalesce(p_max, security.pipeline_num_v1('cycle.looks_per_step', 10)::integer)); v_wait interval := make_interval(mins => greatest(5, security.pipeline_num_v1('cycle.look_wait_minutes', 60)::integer)); v_moved integer := 0; v_tag text;  -- fixed: the setting's own range
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('cycle.update_on', 0) < 1 then raise exception 'OFF: cycle.update_on is 0; the update cycle looks at nothing' using errcode = '22023'; end if;
  select * into r from pipeline.cycle_look_runs where id = p_run for update;
  if r.id is null then raise exception 'INVALID_INPUT: no such run' using errcode = '22023'; end if;
  v_tag := 'update cycle look (s2327), run ' || r.id || ': ' || r.reason;
  -- waiting looks first (the longest waiting), then new ones
  for k in select * from pipeline.cycle_looks z where z.run_id = r.id and z.state <> 'done' order by z.asked_at nulls last, z.id limit v_max loop
    select * into v_base from pipeline.evidence_artifacts where id = k.base_evidence_id;
    if k.state = 'due' then
      -- the capture is made as the copy in use was made; a copy from before that record: the university's declared view of the same address, else the address itself
      v_made := security.cycle_copy_made_v1(v_base.id);
      select * into w from pipeline.ondemand_crawls q where q.id = case when pg_input_is_valid(v_base.metadata->>'crawl_id', 'uuid') then (v_base.metadata->>'crawl_id')::uuid end and q.page_url is not null;
      begin
        if w.id is not null then
          v_res := security.ondemand_page_capture_v3(k.provider_id, w.page_url, v_tag, 'course_cycle', case when w.page_format = 'original_file' then 'original_file' when w.page_actions is not null or (v_made->>'rendered')::boolean and w.request_cookie is null then 'firecrawl' else 'direct_first' end,
                                                     case when w.page_actions is null and w.page_format is distinct from 'original_file' then w.request_cookie end, w.page_actions);
        else
          v_view := case when k.url_kind = 'page' then security.course_page_cycle_view_v1(k.provider_id, k.url, security.d74_reporting_year_v1()) end;
          if lower(v_view->>'url') is distinct from lower(split_part(k.url, '#', 1)) then v_view := null; end if;
          v_res := security.ondemand_page_capture_v3(k.provider_id, k.url, v_tag, 'course_cycle', case when v_base.mime_type ~* 'html|markdown|text' or v_base.mime_type is null then case when jsonb_typeof(v_view->'actions') = 'array' and v_view->'actions' <> '[]'::jsonb or (v_made->>'rendered')::boolean and v_view->>'cookie' is null then 'firecrawl' else 'direct_first' end else 'original_file' end,
                                                     v_view->>'cookie', case when jsonb_typeof(v_view->'actions') = 'array' and v_view->'actions' <> '[]'::jsonb then v_view->'actions' end);
        end if;
        if v_res->>'state' = 'refused' then perform security.cycle_look_settle_v1(k.id, 'HELD', 'CAPTURE_REFUSED: ' || coalesce(v_res->>'refused', ''));
        else update pipeline.cycle_looks set state = 'asked', crawl_id = (v_res->>'crawl_id')::uuid, asked_at = now() where id = k.id; end if;
      exception when others then perform security.cycle_look_settle_v1(k.id, 'HELD', 'CAPTURE_NOT_ASKED: ' || sqlerrm);
      end;
      v_moved := v_moved + 1; continue;
    end if;

    if k.state = 'asked' then
      select * into w from pipeline.ondemand_crawls where id = k.crawl_id;
      if w.state in ('failed', 'refused') then perform security.cycle_look_settle_v1(k.id, 'HELD', 'CAPTURE_FAILED: ' || coalesce(w.refused, w.state)); v_moved := v_moved + 1; continue; end if;
      v_new := null;
      if w.state = 'done' then
        select * into v_new from pipeline.evidence_artifacts e where lower(e.source_url) = lower(regexp_replace(coalesce(w.redirected_to, w.page_url), '#.*$', '')) and e.metadata->>'crawl_id' = w.id::text and e.storage_path is not null order by e.captured_at desc, e.id limit 1;
      end if;
      if v_new.id is null then
        if k.asked_at < now() - v_wait then perform security.cycle_look_settle_v1(k.id, 'HELD', 'CAPTURE_NO_ANSWER'); v_moved := v_moved + 1; end if;
        continue;
      end if;
      update pipeline.cycle_looks set evidence_id = v_new.id where id = k.id; k.evidence_id := v_new.id; v_moved := v_moved + 1;
      -- the site sent another address: proposed, never taken
      if lower(rtrim(split_part(v_new.source_url, '#', 1), '/')) <> lower(rtrim(split_part(k.url, '#', 1), '/')) then
        insert into pipeline.cycle_address_proposals (provider_id, old_url, new_url, new_year, found_in, look_id) values (k.provider_id, k.url, v_new.source_url, security.cycle_address_year_v1(v_new.source_url), 'redirect', k.id) on conflict (provider_id, old_url, new_url) do nothing;
        perform security.cycle_look_settle_v1(k.id, 'HELD', 'ADDRESS_MOVED: ' || v_new.source_url); continue;
      end if;
      if v_new.content_hash = v_base.content_hash then perform security.cycle_look_settle_v1(k.id, 'UNCHANGED', 'SAME_BYTES'); continue; end if;
      update pipeline.cycle_looks set state = 'text', asked_at = now() where id = k.id; k.state := 'text'; k.asked_at := now();
    end if;

    select * into v_new from pipeline.evidence_artifacts where id = k.evidence_id;
    if k.state = 'text' then
      -- a page's bytes change with every visit; its text says whether anything changed for a reader
      select q.output->>'text' into v_old from pipeline.reader_job_results q where q.evidence_id = v_base.id and q.route = 'page_text_v1' and q.status = 'ok' and q.evidence_sha256 = v_base.content_hash order by q.recorded_at desc limit 1;
      select q.output->>'text' into v_text from pipeline.reader_job_results q where q.evidence_id = v_new.id and q.route = 'page_text_v1' and q.status = 'ok' and q.evidence_sha256 = v_new.content_hash order by q.recorded_at desc limit 1;
      if v_old is null or v_text is null then
        v_res := security.page_text_ensure_v1(k.provider_id, array[v_base.id, v_new.id], v_tag, 2);  -- fixed: the two copies compared
        if k.asked_at >= now() - v_wait and coalesce((v_res->>'submitted')::integer, 0) + coalesce((v_res->>'in_flight')::integer, 0) > 0 then continue; end if;
        v_why := 'TEXT_NOT_READ';  -- not comparable: taken as changed, so nothing is missed
      elsif regexp_replace(v_old, '\s+', ' ', 'g') = regexp_replace(v_text, '\s+', ' ', 'g') then perform security.cycle_look_settle_v1(k.id, 'UNCHANGED', 'SAME_TEXT'); v_moved := v_moved + 1; continue;
      else v_why := 'TEXT_CHANGED'; end if;
      v_moved := v_moved + 1;
      if k.url_kind = 'source' then perform security.cycle_look_settle_v1(k.id, 'NEW_COPY', v_why); continue; end if;
      if not exists (select 1 from pipeline.reader_job_results q where q.evidence_id = v_new.id and q.route = 'fields_v1' and q.evidence_sha256 = v_new.content_hash) then
        begin perform public.svc_ondemand_submit_v1(k.provider_id, 'fields_v1', array[v_new.id], null, null, security.d74_reporting_year_v1(), v_tag);
        exception when others then perform security.cycle_look_settle_v1(k.id, 'HELD', 'READ_NOT_ASKED: ' || sqlerrm); continue; end;
      end if;
      update pipeline.cycle_looks set state = 'read', why = v_why, asked_at = now() where id = k.id; k.state := 'read'; k.why := v_why; k.asked_at := now();
    end if;

    -- a changed course page: read, and bound only when it proves the same course
    select q.status into v_st from pipeline.reader_job_results q where q.evidence_id = v_new.id and q.route = 'fields_v1' and q.evidence_sha256 = v_new.content_hash order by q.status = 'ok' desc, q.recorded_at desc limit 1;
    if v_st is null then
      if k.asked_at < now() - v_wait then perform security.cycle_look_settle_v1(k.id, 'HELD', 'READER_NO_ANSWER'); v_moved := v_moved + 1; end if;
      continue;
    end if;
    if v_st <> 'ok' then perform security.cycle_look_settle_v1(k.id, 'HELD', 'READER_FAILED: ' || v_st); v_moved := v_moved + 1; continue; end if;
    -- a copy that shows another view stays out, and the copy in use stays: the international view lost; or, where it is not recorded how the copy in use was made, a fee or start dates lost
    select string_agg(f.what, ', ') into v_less
      from (select q.output from pipeline.reader_job_results q where q.evidence_id = v_base.id and q.route = 'fields_v1' and q.status = 'ok' and q.evidence_sha256 = v_base.content_hash order by q.recorded_at desc limit 1) o
      cross join (select q.output from pipeline.reader_job_results q where q.evidence_id = v_new.id and q.route = 'fields_v1' and q.status = 'ok' and q.evidence_sha256 = v_new.content_hash order by q.recorded_at desc limit 1) n
      cross join (select security.cycle_copy_made_v1(v_base.id)->'rendered' = 'null'::jsonb unknown) m
      cross join lateral (values ('no international view', o.output->'international_view' = 'true'::jsonb and n.output->'international_view' = 'false'::jsonb),
                                 ('no fee', m.unknown and jsonb_typeof(o.output->'fee') = 'object' and jsonb_typeof(n.output->'fee') is distinct from 'object'),
                                 ('no start dates', m.unknown and o.output->>'intake_status' = 'read' and n.output->>'intake_status' is distinct from 'read')) f(what, lost)
     where f.lost;
    if v_less is not null then perform security.cycle_look_settle_v1(k.id, 'HELD', 'NEW_COPY_SHOWS_LESS: ' || v_less); v_moved := v_moved + 1; continue; end if;
    v_ok := 0; v_bad := null;
    for t in select distinct d.course_id, g.basis from pipeline.cycle_due_lines d join pipeline.coverage_course_pages g on g.course_id = d.course_id and g.status = 'bound' and g.url = k.url where d.look_id = k.id loop
      begin
        v_text := security.course_page_rebind_v2(t.course_id, k.url, t.basis, v_tag);
        if not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = t.course_id and g.status = 'bound' and g.evidence_id = v_new.id and g.identity_basis is not null) then raise exception using errcode = 'P0098', message = left(v_text, 200); end if;  -- fixed: display width
        v_ok := v_ok + 1;
      exception when others then  -- the binding in use is back as it was
        v_bad := 'NEW_COPY_NOT_PROVED: ' || sqlerrm;
        update pipeline.cycle_due_lines d set look_outcome = 'HELD', look_why = left(v_bad, 300), copy_is_new = true, evidence_id = v_new.id where d.look_id = k.id and d.course_id = t.course_id;  -- fixed: display width
      end;
    end loop;
    if v_ok > 0 then perform security.cycle_look_settle_v1(k.id, 'NEW_COPY', k.why); else perform security.cycle_look_settle_v1(k.id, 'HELD', coalesce(v_bad, 'PAGE_NO_LONGER_BOUND')); end if;
    v_moved := v_moved + 1;
  end loop;
  -- every address answered: the next year's addresses in a call of their own, so that no step does both
  if r.state = 'looking' and not exists (select 1 from pipeline.cycle_looks z where z.run_id = r.id and z.state <> 'done') then
    if v_moved = 0 then perform security.cycle_next_address_v1(r.id); update pipeline.cycle_look_runs set state = 'looked', finished_at = now() where id = r.id; r.state := 'looked'; end if;
  end if;
  return jsonb_build_object('run', r.id, 'state', r.state, 'moved', v_moved, 'open', (select count(*) from pipeline.cycle_looks z where z.run_id = r.id and z.state <> 'done'),
                            'outcomes', (select jsonb_object_agg(z.o, z.n) from (select coalesce(q.outcome, 'WAITING') o, count(*) n from pipeline.cycle_looks q where q.run_id = r.id group by 1) z));
end $function$;
comment on function security.cycle_look_step_v1(uuid, integer) is 'CF-247 s2327: moves the looks of one run on: capture, compare the bytes, then the text, read a changed course page and bind it only when it proves the same course; off while cycle.update_on is 0; service only.';

-- (4)
create function security.cycle_hand_over_v1(p_run uuid)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2327: gives a run's changed lines to the read and compare (s2326), each line once; an unchanged or held line goes nowhere
declare r pipeline.cycle_look_runs; v_ids bigint[]; v_due jsonb; v_out jsonb; v_max integer := greatest(1, security.pipeline_num_v1('admit_now.batch_courses', 200)::integer);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.pipeline_num_v1('cycle.update_on', 0) < 1 then raise exception 'OFF: cycle.update_on is 0; the update cycle hands nothing over' using errcode = '22023'; end if;
  select * into r from pipeline.cycle_look_runs where id = p_run for update;
  if r.id is null then raise exception 'INVALID_INPUT: no such run' using errcode = '22023'; end if;
  if to_regprocedure('security.cycle_update_start_v1(uuid,jsonb,uuid,text)') is null then return jsonb_build_object('handed', 0, 'why', 'NO_READ_AND_COMPARE_YET'); end if;
  with d as materialized (select t.* from pipeline.cycle_due_lines t where t.run_id = r.id and t.handed_at is null and t.look_outcome in ('NEW_COPY', 'NO_LOOK_NEEDED')),
  c as (select distinct d.course_id from d where d.course_id is not null order by d.course_id limit v_max),
  x as materialized (select d.* from d where d.course_id is null or d.course_id in (select c.course_id from c))
  select array(select x.id from x), (select jsonb_agg(z.line) from (
      select jsonb_build_object('course', x.course_id, 'fields', jsonb_agg(distinct x.field), 'reason', min(x.reason)) line from x where x.course_id is not null group by x.course_id
      union all select jsonb_build_object('award', x.award_id, 'reason', min(x.reason)) from x where x.award_id is not null group by x.award_id
      union all select jsonb_build_object('fields', jsonb_agg(distinct x.field), 'reason', min(x.reason)) from x where x.course_id is null and x.award_id is null having count(*) > 0) z)
    into v_ids, v_due;
  if v_due is null then return jsonb_build_object('handed', 0, 'why', 'NOTHING_CHANGED'); end if;
  v_out := security.cycle_update_start_v1(r.provider_id, v_due, r.actor, left('look run ' || r.id || ': ' || r.reason, 300));  -- fixed: display width
  if not coalesce((v_out->>'started')::boolean, false) then return jsonb_build_object('handed', 0, 'why', coalesce(v_out->>'why', 'NOT_STARTED')); end if;
  update pipeline.cycle_due_lines t set handed_at = now(), update_run_id = (v_out->>'run')::uuid where t.id = any (v_ids);
  return jsonb_build_object('handed', cardinality(v_ids), 'left', (select count(*) from pipeline.cycle_due_lines t where t.run_id = r.id and t.handed_at is null and t.look_outcome in ('NEW_COPY', 'NO_LOOK_NEEDED')), 'started', v_out);
end $function$;
comment on function security.cycle_hand_over_v1(uuid) is 'CF-247 s2327: gives a run''s changed lines to security.cycle_update_start_v1 (s2326), each once; off while cycle.update_on is 0; service only.';

revoke all on function security.cycle_field_days_v1(text, timestamptz, date), security.cycle_address_shape_v1(text), security.cycle_address_year_v1(text), security.cycle_copy_made_v1(uuid), security.cycle_copy_usable_v1(uuid, text, uuid, uuid), security.cycle_due_v1(uuid, text[], uuid[], timestamptz),
  security.cycle_look_start_v1(uuid, text[], uuid[], uuid, text), security.cycle_next_address_v1(uuid), security.cycle_look_settle_v1(bigint, text, text), security.cycle_look_step_v1(uuid, integer), security.cycle_hand_over_v1(uuid) from public, anon, authenticated;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note)
select v.kind, v.name, 'L2 acquire', 'Update cycle', v.purpose, 'active', '{}'::text[], 's2327', 'COORD-S1 release 522 section 2'
  from (values
    ('table', 'pipeline.cycle_look_runs', 'One run of the due and look steps for one university'),
    ('table', 'pipeline.cycle_looks', 'One address looked at in a run and what was found'),
    ('table', 'pipeline.cycle_due_lines', 'What is due and why, what the look found, when it was handed over'),
    ('table', 'pipeline.cycle_address_proposals', 'A later year''s address, or the address a page moved to; a proposal only'),
    ('function', 'security.cycle_field_days_v1', 'Days after which a field is looked at again, from the settings'),
    ('function', 'security.cycle_address_shape_v1', 'An address without its years and long file numbers'),
    ('function', 'security.cycle_address_year_v1', 'The latest year named in an address'),
    ('function', 'security.cycle_copy_made_v1', 'How a stored copy was made: clicks, cookie, format, rendered or plain'),
    ('function', 'security.cycle_copy_usable_v1', 'Whether a later stored copy shows the same view as the copy in use'),
    ('function', 'security.cycle_due_v1', 'What is due for one university and why; reads only'),
    ('function', 'security.cycle_look_start_v1', 'Starts one look run; off by cycle.update_on'),
    ('function', 'security.cycle_next_address_v1', 'Proposes the later year''s edition of the addresses of a run'),
    ('function', 'security.cycle_look_settle_v1', 'Ends one look and answers its due lines'),
    ('function', 'security.cycle_look_step_v1', 'Moves the looks of a run on; off by cycle.update_on'),
    ('function', 'security.cycle_hand_over_v1', 'Hands the changed lines to the read and compare; off by cycle.update_on')) v(kind, name, purpose)
on conflict do nothing;

do $post$
declare v text;
begin
  foreach v in array string_to_array('security.cycle_due_v1(uuid,text[],uuid[],timestamptz) security.cycle_look_start_v1(uuid,text[],uuid[],uuid,text) security.cycle_next_address_v1(uuid) security.cycle_look_settle_v1(bigint,text,text) security.cycle_look_step_v1(uuid,integer) security.cycle_hand_over_v1(uuid)', ' ') loop
    if has_function_privilege('anon', v, 'execute') or has_function_privilege('authenticated', v, 'execute') then raise exception 's2327 read-back: % is open to a caller without the service role', v; end if;
  end loop;
  if security.pipeline_num_v1('cycle.update_on', 1) <> 0 then raise exception 's2327 read-back: the update cycle is not off'; end if;
  if (select count(*) from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key like 'cycle.%' and s.used_by like '%s2327%') < 16 then raise exception 's2327 read-back: a setting is missing'; end if;
  if exists (select 1 from pipeline.cycle_look_runs) then raise exception 's2327 read-back: a run exists'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2327.cron') then raise exception 's2327 read-back: the active jobs changed'; end if;
end $post$;
