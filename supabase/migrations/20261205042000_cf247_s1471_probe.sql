-- CF-247 s1471 (30 Nov 2026, S2-Build, PC-20261130-PORTAL-PHASE2A-AUTHORISED; S0 by S1-Build admin #1293 comment 7275462041; contracts: S1-Portal-Admin-Config
-- design v1.2 §24.4 (S6a, FB-8A.01) and §24.5 (S7a, FB-8A.02)). Additive Portal preferences, read through one context function:
--   S6a  pipeline.portal_user_prefs.timezone (null = the default); setting portal.default_timezone; public.portal_timezones_v1(); public.portal_context_v1()
--        (display time zone and its source, user or default); public.portal_prefs_save_v1 accepts and returns the time zone.
--   S7a  pipeline.portal_user_prefs.pinned_student_countries; setting portal.quick_select_max; portal_context_v1.quick_select.student_countries = personal
--        pins, then portal.priority_source_countries, de-duplicated, codes not in the live market list dropped, cut at quick_select_max.
-- No branch, membership, branding, report or bucket object (held slices). The Portal settings toolset has no Settings writer today, so an invalid
-- portal.default_timezone is refused where it is read: portal_context_v1 checks it against pg_timezone_names and reports source 'default_invalid' (UTC shown).
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'CF-247 s1471: consumer API is not 75/48 with no drift: %', v; end if;
  if md5(pg_get_functiondef('public.portal_prefs_save_v1(jsonb)'::regprocedure)) <> 'fe6b8b9f44221290bb0510f149761841' then raise exception 'CF-247 s1471: portal_prefs_save_v1 is not the s1210 definition (S0)'; end if;
  if to_regprocedure('public.portal_context_v1()') is not null or to_regprocedure('public.portal_timezones_v1()') is not null then raise exception 'CF-247 s1471: portal_context_v1 or portal_timezones_v1 already exists'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'pipeline' and table_name = 'portal_user_prefs' and column_name in ('timezone', 'pinned_student_countries')) then raise exception 'CF-247 s1471: preference columns already exist'; end if;
end $pre$;

create temp table s1471_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron, (select count(*) from pipeline.portal_user_prefs) prefs,
         (select count(*) from pipeline.portal_proposals) proposals;

alter table pipeline.portal_user_prefs add column timezone text;
alter table pipeline.portal_user_prefs add column pinned_student_countries text[] not null default '{}';
comment on column pipeline.portal_user_prefs.timezone is 'CF-247 s1471 (S6a): the person''s display time zone, a canonical IANA name checked against pg_timezone_names; null follows portal.default_timezone. Offsets are never stored.';
comment on column pipeline.portal_user_prefs.pinned_student_countries is 'CF-247 s1471 (S7a): the person''s pinned student countries (ISO alpha-2, in ref.countries, at most portal.quick_select_max), shown first in every student-country quick-select row.';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'default_timezone', 'Portal: default display time zone',
   'The time zone the Portal shows instants in for a person who has not chosen one (a canonical IANA name, for example Australia/Melbourne). Calendar dates are never converted.',
   'text', to_jsonb('Australia/Melbourne'::text), null, null, null, 200, 'Portal', 'public.portal_context_v1, public.portal_prefs_save_v1', 'CF-247 s1471 S6a (FB-8A.01)'),
  ('portal', 'quick_select_max', 'Portal: most countries in a quick-select row',
   'The most countries shown in a student-country quick-select row (personal pins first, then the priority countries), and the most a person may pin.',
   'number', to_jsonb(8), 3, 20, 'countries', 201, 'Portal', 'public.portal_context_v1, public.portal_prefs_save_v1', 'CF-247 s1471 S7a (FB-8A.02)')
on conflict do nothing;

-- a canonical time zone name: a region/city name or UTC; not posix/, right/, SystemV/ or Etc/, and not an abbreviation
create or replace function security.portal_timezone_ok_v1(p_name text)
returns boolean language sql stable security definer set search_path to '' as $f$
  select p_name is not null and (p_name = 'UTC' or (p_name ~ '^[A-Z][A-Za-z_-]+(/[A-Za-z0-9_+-]+)+$' and p_name !~ '^(posix|right|SystemV|Etc)/'))
     and exists (select 1 from pg_catalog.pg_timezone_names t where t.name = p_name)
$f$;
revoke all on function security.portal_timezone_ok_v1(text) from public, anon, authenticated;
comment on function security.portal_timezone_ok_v1(text) is 'CF-247 s1471 (S6a): true for a canonical IANA time zone name held in pg_timezone_names (region/city or UTC; not posix/, right/, SystemV/, Etc/ or an abbreviation).';

create or replace function public.portal_timezones_v1()
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
begin
  perform security.portal_rank_v1(1);  -- fixed: Viewer and above
  return coalesce((select jsonb_agg(jsonb_build_object('name', t.name,
             'utc_offset', case when t.utc_offset < interval '0' then '-' else '+' end || to_char(abs(extract(epoch from t.utc_offset))::int / 3600, 'FM00') || ':' || to_char((abs(extract(epoch from t.utc_offset))::int % 3600) / 60, 'FM00'),
             'abbreviation', t.abbrev, 'is_dst', t.is_dst) order by t.utc_offset, t.name)
     -- the canonical-name pattern applied to the rows read once (pg_timezone_names reads the whole time zone database on every call, so the per-name
     -- check, which reads it again, is kept for single names: a rehearsal of the per-row form timed out)
     from pg_catalog.pg_timezone_names t where t.name = 'UTC' or (t.name ~ '^[A-Z][A-Za-z_-]+(/[A-Za-z0-9_+-]+)+$' and t.name !~ '^(posix|right|SystemV|Etc)/')), '[]'::jsonb);
end $f$;
revoke all on function public.portal_timezones_v1() from public, anon;
grant execute on function public.portal_timezones_v1() to authenticated;
comment on function public.portal_timezones_v1() is 'CF-247 s1471 (S6a): canonical IANA time zones from pg_timezone_names with their current offset (+HH:MM), abbreviation and whether daylight saving is in force, ordered by offset then name. Viewer and above. No list in code.';

-- the effective display zone and the quick-select row for a person (used by portal_context_v1 and portal_prefs_save_v1)
create or replace function security.portal_display_v1(p_uid uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare
  v_row pipeline.portal_user_prefs%rowtype;
  v_def text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'default_timezone');
  v_max int := coalesce((select (s.value #>> '{}')::int from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'quick_select_max'), 8);
  v_pri jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'priority_source_countries'), '[]'::jsonb);
  v_tz text; v_src text; v_qs jsonb;
begin
  select * into v_row from pipeline.portal_user_prefs where user_id = p_uid;
  if v_row.timezone is not null and security.portal_timezone_ok_v1(v_row.timezone) then v_tz := v_row.timezone; v_src := 'user';
  elsif security.portal_timezone_ok_v1(v_def) then v_tz := v_def; v_src := 'default';
  else v_tz := 'UTC'; v_src := 'default_invalid'; end if;  -- fixed: the only safe zone when the setting names none
  select coalesce(jsonb_agg(code order by first_at), '[]'::jsonb) into v_qs from (
    select code, min(ord) first_at from (
      select upper(btrim(x)) code, o ord from unnest(coalesce(v_row.pinned_student_countries, '{}')) with ordinality p(x, o)
      union all select upper(btrim(x)), 1000 + o from jsonb_array_elements_text(case when jsonb_typeof(v_pri) = 'array' then v_pri else '[]'::jsonb end) with ordinality q(x, o)) a
     where exists (select 1 from ref.countries c where c.iso_alpha2 = a.code)
     group by code order by min(ord) limit greatest(v_max, 1)) b;
  return jsonb_build_object('timezone', v_tz, 'timezone_source', v_src, 'stored_timezone', v_row.timezone,
                            'pinned_student_countries', to_jsonb(coalesce(v_row.pinned_student_countries, '{}')), 'student_countries', v_qs, 'quick_select_max', v_max);
end $f$;
revoke all on function security.portal_display_v1(uuid) from public, anon, authenticated;
comment on function security.portal_display_v1(uuid) is 'CF-247 s1471 (S6a/S7a): a person''s effective display time zone (user, default, or UTC when the default is invalid) and quick-select student countries (pins, then portal.priority_source_countries; in ref.countries; at most portal.quick_select_max).';

create or replace function public.portal_context_v1()
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare
  v_uid uuid := auth.uid();
  v_rank smallint := security.portal_rank_v1(1);  -- fixed: Viewer and above
  v_role text; v_name text; v_theme text; v_d jsonb;
  v_themes jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'themes'), '[]'::jsonb);
begin
  select r.code into v_role from security.user_roles ur join security.roles r on r.code = ur.role_code
   where ur.user_id = v_uid and (ur.expires_at is null or ur.expires_at > now()) and r.status = 'active' order by r.rank desc, r.code limit 1;
  select coalesce(nullif(btrim(u.raw_user_meta_data->>'full_name'), ''), nullif(btrim(u.raw_user_meta_data->>'name'), ''), u.email) into v_name from auth.users u where u.id = v_uid;
  select coalesce(p.theme, v_themes->>0) into v_theme from (select 1) x left join pipeline.portal_user_prefs p on p.user_id = v_uid;
  v_d := security.portal_display_v1(v_uid);
  return jsonb_build_object(
    'user', jsonb_build_object('id', v_uid, 'name', v_name),
    'global_role', jsonb_build_object('code', v_role, 'rank', v_rank),
    'access', case when v_rank >= 2 then 'counsellor' else 'viewer' end,  -- fixed: today's rank rule (Viewer 1, Counsellor 2 and above); changes no permission
    'capabilities', '[]'::jsonb, 'memberships', '[]'::jsonb, 'active_branch', null,
    'display', jsonb_build_object('timezone', v_d->>'timezone', 'timezone_source', v_d->>'timezone_source', 'locale', 'en-AU', 'theme', v_theme),  -- fixed: the Portal's one locale
    'quick_select', jsonb_build_object('student_countries', v_d->'student_countries', 'destinations', '[]'::jsonb, 'pinned_student_countries', v_d->'pinned_student_countries', 'max', (v_d->>'quick_select_max')::int));
end $f$;
revoke all on function public.portal_context_v1() from public, anon;
grant execute on function public.portal_context_v1() to authenticated;
comment on function public.portal_context_v1() is 'CF-247 s1471 (S6a/S7a; S1-Portal-Admin-Config §24.4): the signed-in person''s Portal context (user, role and rank, access viewer or counsellor, display time zone and its source, quick-select student countries). auth.uid() only; Viewer and above; later slices add values without changing keys.';

create or replace function public.portal_prefs_save_v1(p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare
  v_uid uuid := auth.uid();
  v_a jsonb := case when jsonb_typeof(p_args) = 'object' then p_args else '{}'::jsonb end;
  v_theme text := nullif(lower(btrim(coalesce(v_a->>'theme', ''))), '');
  v_themes jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'themes'), '[]'::jsonb);
  v_max int := coalesce((select (s.value #>> '{}')::int from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'quick_select_max'), 8);
  v_tz text := nullif(btrim(coalesce(v_a->>'timezone', '')), '');
  v_pins text[]; v_bad text;
  v_row pipeline.portal_user_prefs%rowtype; v_d jsonb;
begin
  perform security.portal_rank_v1(1);  -- fixed: Viewer and above
  if v_theme is not null and not (v_themes ? v_theme) then raise exception 'that theme is not offered (see the portal setting "themes")' using errcode = '22023'; end if;
  -- s1471 S6a: a canonical time zone name, or '' / null to follow the default
  if v_tz is not null and not security.portal_timezone_ok_v1(v_tz) then raise exception 'INVALID_INPUT: % is not a time zone the Portal offers', left(v_tz, 60) using errcode = '22023'; end if;
  -- s1471 S7a: pinned student countries, ISO alpha-2 codes in ref.countries, no duplicates, at most portal.quick_select_max
  if v_a ? 'pinned_student_countries' then
    if jsonb_typeof(v_a->'pinned_student_countries') <> 'array' then raise exception 'INVALID_INPUT: pinned_student_countries is a list of country codes' using errcode = '22023'; end if;
    select coalesce(array_agg(upper(btrim(x)) order by o), '{}') into v_pins from jsonb_array_elements_text(v_a->'pinned_student_countries') with ordinality p(x, o);
    if cardinality(v_pins) <> (select count(distinct c) from unnest(v_pins) c) then raise exception 'INVALID_INPUT: a country is pinned twice' using errcode = '22023'; end if;
    if cardinality(v_pins) > v_max then raise exception 'INVALID_INPUT: at most % countries can be pinned (portal setting quick_select_max)', v_max using errcode = '22023'; end if;
    select c into v_bad from unnest(v_pins) c where not exists (select 1 from ref.countries k where k.iso_alpha2 = c) limit 1;
    if v_bad is not null then raise exception 'INVALID_INPUT: % is not a country code', left(v_bad, 8) using errcode = '22023'; end if;
  end if;
  if v_theme is not null or v_a ? 'title' or v_a ? 'phone' or v_a ? 'office' or v_a ? 'timezone' or v_a ? 'pinned_student_countries' then
    insert into pipeline.portal_user_prefs (user_id, theme, title, phone, office, timezone, pinned_student_countries, updated_at)
    values (v_uid, v_theme, left(btrim(coalesce(v_a->>'title', '')), 80), left(btrim(coalesce(v_a->>'phone', '')), 40), left(btrim(coalesce(v_a->>'office', '')), 120),  -- fixed: the columns' own limits
            v_tz, coalesce(v_pins, '{}'), now())
    on conflict (user_id) do update set
      theme = coalesce(excluded.theme, pipeline.portal_user_prefs.theme),
      title = case when v_a ? 'title' then excluded.title else pipeline.portal_user_prefs.title end,
      phone = case when v_a ? 'phone' then excluded.phone else pipeline.portal_user_prefs.phone end,
      office = case when v_a ? 'office' then excluded.office else pipeline.portal_user_prefs.office end,
      timezone = case when v_a ? 'timezone' then excluded.timezone else pipeline.portal_user_prefs.timezone end,
      pinned_student_countries = case when v_a ? 'pinned_student_countries' then excluded.pinned_student_countries else pipeline.portal_user_prefs.pinned_student_countries end,
      updated_at = now();
  end if;
  select * into v_row from pipeline.portal_user_prefs where user_id = v_uid;
  v_d := security.portal_display_v1(v_uid);
  return jsonb_build_object('theme', coalesce(v_row.theme, v_themes->>0), 'title', coalesce(v_row.title, ''), 'phone', coalesce(v_row.phone, ''),
                            'office', coalesce(v_row.office, ''), 'themes', v_themes, 'updated_at', v_row.updated_at,
                            'timezone', v_row.timezone, 'timezone_effective', v_d->>'timezone', 'timezone_source', v_d->>'timezone_source',
                            'pinned_student_countries', v_d->'pinned_student_countries', 'quick_select', v_d->'student_countries', 'quick_select_max', v_max);
end $function$;
comment on function public.portal_prefs_save_v1(jsonb) is 'CF-247 s1210, extended by s1471 (S6a/S7a): the signed-in person''s Portal preferences (theme, title, phone, office, time zone, pinned student countries); a time zone must be a canonical IANA name, pins ISO alpha-2 codes in ref.countries, unique, at most portal.quick_select_max. Existing callers are unaffected.';

do $post$
declare v jsonb := security.consumer_api_check_v1(); b record;
begin
  select * into b from s1471_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  if (select count(*) from pipeline.portal_user_prefs) <> b.prefs or (select count(*) from pipeline.portal_proposals) <> b.proposals then raise exception 'post-check: portal rows changed'; end if;
  if has_function_privilege('anon', 'public.portal_context_v1()', 'execute') or has_function_privilege('anon', 'public.portal_timezones_v1()', 'execute')
     or has_function_privilege('authenticated', 'security.portal_display_v1(uuid)', 'execute') then raise exception 'post-check: privileges'; end if;
  if not security.portal_timezone_ok_v1('Asia/Kathmandu') or security.portal_timezone_ok_v1('posix/Asia/Kathmandu') or security.portal_timezone_ok_v1('EST') then raise exception 'post-check: time zone check'; end if;
end $post$;

-- ===== s1471 rehearsal fixture (probe branch only; rolled back) =====
create temporary table p_r (n int, label text, res jsonb);
do $fx$
declare u uuid; v jsonb;
begin
  select ur.user_id into u from security.user_roles ur join security.roles r on r.code = ur.role_code where r.code = 'counsellor' and r.status = 'active' and (ur.expires_at is null or ur.expires_at > now()) limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  insert into p_r values (1, 'context, no personal zone', public.portal_context_v1() - 'user');
  insert into p_r values (2, 'save Asia/Kathmandu and pins NP, BD', public.portal_prefs_save_v1('{"timezone":"Asia/Kathmandu","pinned_student_countries":["np","BD"]}'::jsonb) - 'themes' - 'title' - 'phone' - 'office' - 'updated_at');
  insert into p_r values (3, 'context after', (public.portal_context_v1()->'display') || jsonb_build_object('qs', public.portal_context_v1()->'quick_select'));
  begin perform public.portal_prefs_save_v1('{"timezone":"Mars/Olympus"}'::jsonb); insert into p_r values (4, 'invalid zone', '"accepted"');
  exception when others then insert into p_r values (4, 'invalid zone refused', to_jsonb(sqlerrm)); end;
  begin perform public.portal_prefs_save_v1('{"pinned_student_countries":["NP","IN","BD","LK","PK","VN","CN","PH","NG"]}'::jsonb); insert into p_r values (5, 'nine pins', '"accepted"');
  exception when others then insert into p_r values (5, 'nine pins refused', to_jsonb(sqlerrm)); end;
  begin perform public.portal_prefs_save_v1('{"pinned_student_countries":["NP","NP"]}'::jsonb); insert into p_r values (6, 'duplicate pin', '"accepted"');
  exception when others then insert into p_r values (6, 'duplicate pin refused', to_jsonb(sqlerrm)); end;
  insert into p_r values (7, 'clear the zone', (public.portal_prefs_save_v1('{"timezone":""}'::jsonb)) - 'themes' - 'title' - 'phone' - 'office' - 'updated_at' - 'quick_select' - 'pinned_student_countries');
  v := public.portal_timezones_v1();
  insert into p_r values (8, 'time zones', jsonb_build_object('count', jsonb_array_length(v), 'kathmandu', (select x from jsonb_array_elements(v) x where x->>'name' = 'Asia/Kathmandu'),
     'no_posix', not exists (select 1 from jsonb_array_elements(v) x where x->>'name' ~ '^(posix|right|SystemV|Etc)/'), 'utc', exists (select 1 from jsonb_array_elements(v) x where x->>'name' = 'UTC')));
  insert into p_r values (9, 'theme save unchanged (existing caller)', (public.portal_prefs_save_v1('{"title":"Senior counsellor"}'::jsonb)) - 'themes' - 'updated_at' - 'quick_select' - 'pinned_student_countries');
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  begin perform public.portal_context_v1(); insert into p_r values (10, 'signed out', '"accepted"');
  exception when others then insert into p_r values (10, 'signed out refused', to_jsonb(sqlerrm)); end;
end $fx$;
