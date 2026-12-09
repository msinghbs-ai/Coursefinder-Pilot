-- CF-247 PR-B item B1 (9 Dec 2026, S2-Build; COORD-20261209-020 and -023; PR-B approved by name by the Platform Admin 9 Dec 17:45 AEDT).
-- Fee schedule sources out of fee-schedule-etl. The worker held, written into its code, the hosts it would read (14 university hosts) and the
-- two documents of one university's English language table (an address pair and its label). Both become data:
--   - an address is read only when it is on the provider's own site (security.provider_page_host_v1 = 'own': its website, approved aliases and
--     extra domains), answered by the new service route public.svc_provider_url_own_v1; the hosts list in code is removed;
--   - English language tables are rows of the new table pipeline.english_table_registrations, read by public.svc_english_table_registrations_v1
--     and added with security.english_table_register_v1 (the Platform Admin signed in, or a direct database session: configuration by COORD).
--     The table is created empty; COORD adds the existing table's row after deploy.
-- The worker's amount cells, amount range and excluded titles are reader rules (fees.schedule_amount_cell_patterns, fees.schedule_amount_range,
-- fees.schedule_exclude_title_patterns; registered by 20261214020000).
-- Guards: G1: no job. G2: no operational value. G3: no consumer object. No spend. No catalogue value: no address, host or label is written here.
-- Nothing is dropped or deleted.
-- Replaces: the HOSTS list and ENGLISH_TABLES map written into supabase/functions/fee-schedule-etl/index.ts
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the new table and functions

create table if not exists pipeline.english_table_registrations (
  table_key text primary key check (table_key ~ '^[a-z0-9_]+$'),
  provider_cricos text not null check (provider_cricos ~ '^[0-9]{5}[A-Z]$'),
  label text not null check (btrim(label) <> ''),
  table1_url text not null check (table1_url ~ '^https://'),
  table3_url text not null check (table3_url ~ '^https://'),
  state text not null default 'active' check (state in ('active', 'held', 'retired')),
  reason text not null check (btrim(reason) <> ''),
  updated_by uuid,
  updated_at timestamptz not null default now()
);
comment on table pipeline.english_table_registrations is 'CF-247 PR-B B1: the English language requirement tables a university publishes as documents (its own Table 1 of programmes and Table 3 of minimum scores), read by fee-schedule-etl modes elp_dry_run and elp_apply. Configuration rows, added with security.english_table_register_v1; replaces the map written into the worker.';
alter table pipeline.english_table_registrations enable row level security;
revoke all on table pipeline.english_table_registrations from public, anon, authenticated;

create or replace function security.english_table_register_v1(p_table_key text, p_provider_cricos text, p_label text, p_table1_url text, p_table3_url text,
                                                               p_state text, p_reason text) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- PR-B B1: the Platform Admin (signed in), or a direct database session with no API claims (configuration by COORD), adds or changes an English table.
-- Both documents must be on the provider's own site.
declare v_provider uuid;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'a reason is needed' using errcode = '22023'; end if;
  select (array_agg(distinct i.provider_id))[1] into v_provider from catalogue.provider_identifiers i
   where upper(btrim(i.identifier)) = upper(btrim(p_provider_cricos)) having count(distinct i.provider_id) = 1;
  if v_provider is null then raise exception 'the CRICOS code names no single provider' using errcode = '22023'; end if;
  if security.provider_page_host_v1(v_provider, p_table1_url) is distinct from 'own' or security.provider_page_host_v1(v_provider, p_table3_url) is distinct from 'own' then
    raise exception 'both documents must be on the provider''s own site' using errcode = '22023';
  end if;
  insert into pipeline.english_table_registrations as r (table_key, provider_cricos, label, table1_url, table3_url, state, reason, updated_by, updated_at)
  values (btrim(p_table_key), upper(btrim(p_provider_cricos)), btrim(p_label), btrim(p_table1_url), btrim(p_table3_url), coalesce(nullif(btrim(p_state), ''), 'active'),
          btrim(p_reason), auth.uid(), now())
  on conflict (table_key) do update set provider_cricos = excluded.provider_cricos, label = excluded.label, table1_url = excluded.table1_url,
    table3_url = excluded.table3_url, state = excluded.state, reason = excluded.reason, updated_by = excluded.updated_by, updated_at = excluded.updated_at;
  return (select to_jsonb(r) from pipeline.english_table_registrations r where r.table_key = btrim(p_table_key));
end $function$;
revoke all on function security.english_table_register_v1(text,text,text,text,text,text,text) from public,anon,authenticated,service_role;

create or replace function public.svc_english_table_registrations_v1() returns jsonb
language plpgsql stable security definer set search_path to ''
as $function$
-- PR-B B1: the active English tables, keyed by table key, for fee-schedule-etl
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(r.table_key, jsonb_build_object('provider_cricos', r.provider_cricos, 'label', r.label,
                                                                             'table1', r.table1_url, 'table3', r.table3_url))
                     from pipeline.english_table_registrations r where r.state = 'active'), '{}'::jsonb);
end $function$;
revoke all on function public.svc_english_table_registrations_v1() from public, anon, authenticated;
grant execute on function public.svc_english_table_registrations_v1() to service_role;

create or replace function public.svc_provider_url_own_v1(p_provider_cricos text, p_url text) returns boolean
language plpgsql stable security definer set search_path to ''
as $function$
-- PR-B B1: true only when the address is https and on the own site of the single provider the CRICOS code names
declare v_provider uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if coalesce(p_url, '') !~* '^https://' then return false; end if;
  select (array_agg(distinct i.provider_id))[1] into v_provider from catalogue.provider_identifiers i
   where upper(btrim(i.identifier)) = upper(btrim(p_provider_cricos)) having count(distinct i.provider_id) = 1;
  return v_provider is not null and security.provider_page_host_v1(v_provider, p_url) = 'own';
end $function$;
revoke all on function public.svc_provider_url_own_v1(text,text) from public, anon, authenticated;
grant execute on function public.svc_provider_url_own_v1(text,text) to service_role;
