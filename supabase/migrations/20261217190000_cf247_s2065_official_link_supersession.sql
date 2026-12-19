-- CF-247 s2065 Engine-OfficialLinkSupersession: #4 of the v7.4.3 engine plan (Platform Admin 19 Dec 2026 12:34 AEDT, approved by name; admin #3831).
-- Design reviewed by PC AU53-36 (#3849): reuse the existing proof and writer; no competing link route or preference key; no heavy trigger, schedule
-- or bulk replay; deprecate only proven superseded links of the same role and scope, after the verified write.
-- What it adds (generic engine only; no university, address, code, pattern or value here):
--   1. pipeline.official_link_binding_signals: one row per course whose newly active official course link is not the address its page binding
--      reads. The link trigger only records the signal (one key lookup and one upsert); it never proves, rebinds or writes a link.
--   2. security.official_link_binding_drain_v1(provider, apply default false, actor): works a provider's open signals, at most
--      links.binding_signal_batch (a setting) per call. A signal whose link and binding are the same page (security.course_page_key_v1, the
--      declared international view set aside) is settled same_page. Every other signal goes through the existing course-scoped re-find,
--      security.course_page_refind_v1 (GOLD2 proof, all.course_page_preference, refused and blocked pages, manual locks, one transaction with its
--      receipt, log and reverse route). Its outcome is recorded: rebound settles; already_proven, ambiguous, locked, refused or no proof is held
--      with the re-find's own reason. Dry run by default: nothing changes and the would-be outcomes are returned.
--   3. security.official_link_binding_seed_v1(provider, apply default false): opens signals for a provider's existing courses whose binding is
--      not on an active official course link (at most links.binding_signal_seed_max). Dry run by default. Not called by any job.
--   4. Guarded edit of security.course_page_refind_v1: when it rebinds, it deactivates only the course's other active official course links of
--      the same scope as the new link (audience and locale), so a link for a distinct audience or locale is kept. Unchanged otherwise.
-- No consumer API object, no cron, no spend, no field withdrawn, nothing dropped or deleted.
-- Replaces: the deactivation of every other active official course link in security.course_page_refind_v1 (same-scope only)
-- Retires: nothing

create table if not exists pipeline.official_link_binding_signals (
  course_id uuid primary key references catalogue.courses(id) on delete cascade,
  provider_id uuid not null,
  link_id uuid,
  link_url text,
  state text not null default 'open' check (state in ('open', 'settled', 'held')),
  signal_count integer not null default 1,
  signalled_at timestamptz not null default now(),
  settled_at timestamptz,
  outcome jsonb
);
create index if not exists official_link_binding_signals_open on pipeline.official_link_binding_signals (provider_id, signalled_at) where state = 'open';
comment on table pipeline.official_link_binding_signals is
  'CF-247 s2065 Engine-OfficialLinkSupersession: one row per course whose newly active official course link is not the address its page binding reads. Recorded by the course_links trigger; worked one provider at a time by security.official_link_binding_drain_v1 through security.course_page_refind_v1. Signals only: no link or binding is changed here.';
alter table pipeline.official_link_binding_signals enable row level security;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
select 'pipeline', k, l, h, 'number', to_jsonb(v), lo, hi, 'courses', srt,
  (select s.section from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'maintenance.alert_after_minutes'),
  u, 'CF-247 s2065 Engine-OfficialLinkSupersession (Platform Admin 19 Dec 2026, admin #3831)'
from (values
  ('links.binding_signal_batch', 'Official link signals: courses per call', 'How many open official link signals one call of the drain works (each through the course-scoped page re-find).', 25, 1, 200, 2065, 'security.official_link_binding_drain_v1 (s2065)'),
  ('links.binding_signal_seed_max', 'Official link signals: seed limit', 'The most existing courses one seeding call opens a signal for.', 500, 1, 5000, 2066, 'security.official_link_binding_seed_v1 (s2065)')
) z(k, l, h, v, lo, hi, srt, u)
on conflict (toolset_key, key) do nothing;

create or replace function security.official_link_binding_signal_trg_v1()
returns trigger language plpgsql security definer set search_path to '' as $f$
begin
  if new.status = 'active' and new.link_type = 'official_course'
     and coalesce(current_setting('cf.s2065_drain_course', true), '') is distinct from new.course_id::text then  -- the drain's own re-find writes are not new signals
    insert into pipeline.official_link_binding_signals as s (course_id, provider_id, link_id, link_url)
    select new.course_id, p.provider_id, new.id, new.url
      from pipeline.coverage_course_pages p
     where p.course_id = new.course_id and p.url is distinct from new.url
    on conflict (course_id) do update set link_id = excluded.link_id, link_url = excluded.link_url, state = 'open',
      signal_count = s.signal_count + 1, signalled_at = now(), settled_at = null, outcome = null;
  end if;
  return new;
exception when others then
  return new;  -- fixed: a signal never stops a link writer
end $f$;
comment on function security.official_link_binding_signal_trg_v1() is
  'CF-247 s2065: records an official link binding signal when an active official course link is not the address the course''s page binding reads. Signal only.';

create or replace trigger official_link_binding_signal after insert or update of url, status, link_type on catalogue.course_links
  for each row execute function security.official_link_binding_signal_trg_v1();

create or replace function security.official_link_binding_drain_v1(p_provider uuid, p_apply boolean default false, p_actor text default null)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare s record; r jsonb; v_lim int; v_out jsonb := '[]'::jsonb; v_same boolean; v_state text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  if p_provider is null then raise exception 'INVALID_INPUT: a provider is required'; end if;
  v_lim := greatest(1, security.pipeline_num_v1('links.binding_signal_batch', 25)::int);
  for s in select g.*, p.url bound_url from pipeline.official_link_binding_signals g
             left join pipeline.coverage_course_pages p on p.course_id = g.course_id
            where g.provider_id = p_provider and g.state = 'open' order by g.signalled_at, g.course_id limit v_lim loop
    v_same := s.bound_url is not null and s.link_url is not null
              and security.course_page_key_v1(p_provider, s.bound_url) = security.course_page_key_v1(p_provider, s.link_url);
    if v_same then
      r := jsonb_build_object('course_id', s.course_id, 'outcome', 'same_page', 'url', s.bound_url);
    else
      perform set_config('cf.s2065_drain_course', s.course_id::text, true);
      r := security.course_page_refind_v1(s.course_id, 'official link changed (s2065)', p_apply, coalesce(p_actor, 'official-link-drain'));
      perform set_config('cf.s2065_drain_course', '', true);
    end if;
    v_state := case when r->>'outcome' in ('same_page', 'rebound') then 'settled' else 'held' end;
    if p_apply then
      update pipeline.official_link_binding_signals set state = v_state, settled_at = now(), outcome = r
       where course_id = s.course_id and signal_count = s.signal_count;  -- a newer signal for the course stays open
    end if;
    v_out := v_out || jsonb_build_array(r || jsonb_build_object('signal_state', v_state));
  end loop;
  return jsonb_build_object('provider', p_provider, 'applied', p_apply, 'worked', jsonb_array_length(v_out),
    'outcomes', (select coalesce(jsonb_object_agg(o, n), '{}'::jsonb) from (select x->>'outcome' o, count(*) n from jsonb_array_elements(v_out) x group by 1) z),
    'still_open', (select count(*) from pipeline.official_link_binding_signals g where g.provider_id = p_provider and g.state = 'open'),
    'courses', v_out);
end $f$;
comment on function security.official_link_binding_drain_v1(uuid, boolean, text) is
  'CF-247 s2065: works a provider''s open official link signals (links.binding_signal_batch per call) through security.course_page_refind_v1; same_page and rebound settle, every other outcome is held with the re-find''s reason. Dry run by default.';

create or replace function security.official_link_binding_seed_v1(p_provider uuid, p_apply boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_lim int; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  if p_provider is null then raise exception 'INVALID_INPUT: a provider is required'; end if;
  v_lim := greatest(1, security.pipeline_num_v1('links.binding_signal_seed_max', 500)::int);
  with c as (
    select p.course_id, l.id link_id, l.url link_url
      from pipeline.coverage_course_pages p
      join catalogue.courses cc on cc.id = p.course_id and cc.provider_id = p_provider and cc.lifecycle_status = 'active'
      join lateral (select l.id, l.url from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active' and l.link_type = 'official_course'
                    order by l.created_at desc, l.id limit 1) l on true
     where p.provider_id = p_provider
       and not exists (select 1 from catalogue.course_links k where k.course_id = p.course_id and k.status = 'active' and k.link_type = 'official_course' and k.url = p.url)
       and not exists (select 1 from pipeline.official_link_binding_signals g where g.course_id = p.course_id and g.state = 'open')
     order by p.course_id limit v_lim),
  w as (
    insert into pipeline.official_link_binding_signals as s (course_id, provider_id, link_id, link_url)
    select course_id, p_provider, link_id, link_url from c where p_apply
    on conflict (course_id) do update set link_id = excluded.link_id, link_url = excluded.link_url, state = 'open',
      signal_count = s.signal_count + 1, signalled_at = now(), settled_at = null, outcome = null
    returning 1)
  select (select count(*) from c) into v_n;
  return jsonb_build_object('provider', p_provider, 'applied', p_apply, 'courses', v_n, 'limit', v_lim);
end $f$;
comment on function security.official_link_binding_seed_v1(uuid, boolean) is
  'CF-247 s2065: opens official link signals for a provider''s existing courses whose binding is not on an active official course link (links.binding_signal_seed_max at most). Dry run by default. Called by a person, never by a job.';

revoke all on function security.official_link_binding_drain_v1(uuid, boolean, text) from public;
revoke all on function security.official_link_binding_seed_v1(uuid, boolean) from public;

-- 4. course_page_refind_v1: deactivate only same-scope official course links (guarded edit)
do $m$
declare d text;
  s_old text := $o$    update catalogue.course_links set status = 'inactive', updated_at = now() where id = any (v_old_links) and url is distinct from v_best->>'url';$o$;
  s_new text := $o$    -- s2065 Engine-OfficialLinkSupersession (PC AU53-36): only same-scope links (audience and locale of the new link) are superseded
    update catalogue.course_links o set status = 'inactive', updated_at = now() where o.id = any (v_old_links) and o.url is distinct from v_best->>'url'
       and o.audience is not distinct from coalesce((select n.audience from catalogue.course_links n where n.course_id = p_course and n.link_type = 'official_course' and n.url = v_best->>'url' limit 1), 'international')
       and o.locale is not distinct from (select n.locale from catalogue.course_links n where n.course_id = p_course and n.link_type = 'official_course' and n.url = v_best->>'url' limit 1);$o$;
begin
  d := pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure);
  if md5(d) <> '691e380128e3062763f7469d80bb13e7' then raise exception 's2065: course_page_refind_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's2065: course_page_refind_v1 anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.official_link_binding_signals', 'L2 bind', 'Course links', 'Official link binding signals (s2065)', 'active', '{}'::text[], 's2065 Engine-OfficialLinkSupersession', 'Platform Admin 19 Dec 2026 12:34, admin #3831'),
  ('function', 'security.official_link_binding_drain_v1', 'L2 bind', 'Course links', 'Works official link signals through the course-scoped re-find (s2065)', 'active', '{}'::text[], 's2065 Engine-OfficialLinkSupersession', 'Platform Admin 19 Dec 2026 12:34, admin #3831'),
  ('function', 'security.official_link_binding_seed_v1', 'L2 bind', 'Course links', 'Opens signals for existing off-link bindings, dry run by default (s2065)', 'active', '{}'::text[], 's2065 Engine-OfficialLinkSupersession', 'Platform Admin 19 Dec 2026 12:34, admin #3831')
on conflict do nothing;

-- read-back
do $rb$
declare d text;
begin
  d := pg_get_functiondef('security.course_page_refind_v1(uuid,text,boolean,text)'::regprocedure);
  if d !~ 's2065 Engine-OfficialLinkSupersession' or d !~ 'o.audience is not distinct from' then raise exception 's2065 read-back: the re-find still supersedes every scope'; end if;
  if not exists (select 1 from pg_trigger where tgname = 'official_link_binding_signal' and tgrelid = 'catalogue.course_links'::regclass) then raise exception 's2065 read-back: no signal trigger'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('links.binding_signal_batch', 'links.binding_signal_seed_max')) <> 2 then raise exception 's2065 read-back: settings'; end if;
end $rb$;
