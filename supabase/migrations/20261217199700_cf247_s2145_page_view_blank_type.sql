-- CF-247 s2145 Engine-EvidenceRefresh: a page view whose type is blank or whitespace only is no declared view (S3-Build QA HOLD on #2475 at
-- ff37c63, 22 Dec 2026 03:18:20; COORD-S1 release 115 §2 / 107 P0-b).
--   * Fault (live definition read 22 Dec 2026 04:03 AEDT, security.page_view_kind_v1 from s2137): a type that is a JSON string but blank ("" or a
--     tab) fell outside the three excluded values and classified a marker view as marker, which skips the gate's none-only own-code guard.
--     No live mapping version has a blank type (read 04:03).
--   * Fix: the type must be a JSON string with a non-space character; otherwise no declared view. Every other answer is unchanged.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: page_view_kind_v1 of s2137 (a blank type classified)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2145-page-view-blank-type-contract.spec.mjs; rolled-back database test supabase/tests/s2141_bind_copy_saved_copy.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(replace(pg_get_functiondef('security.page_view_kind_v1(jsonb)'::regprocedure), chr(13), '')) <> '4c935b0b1eb710ac49d4ba4089775c41' then
    raise exception 's2145 pre-check: security.page_view_kind_v1 changed since it was read'; end if;
end $pre$;

create or replace function security.page_view_kind_v1(p_pv jsonb)
returns text
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2130/s2137/s2145: the kind of a module's declared page view, by its explicit string type first (a type with a non-space character);
  -- a query or marker counts only as a string with a non-space character; no type, a type that is not a string, or a blank type is no declared view
  select case when jsonb_typeof(p_pv) is distinct from 'object' or jsonb_typeof(p_pv -> 'type') is distinct from 'string'
                   or (p_pv ->> 'type') !~ '[^[:space:]]' then null
              when p_pv ->> 'type' = 'query' and jsonb_typeof(p_pv -> 'query') = 'string' and (p_pv ->> 'query') ~ '[^[:space:]]' then 'query'
              when p_pv ->> 'type' not in ('none', 'not_found', 'query')
                   and jsonb_typeof(p_pv -> 'marker') = 'string' and (p_pv ->> 'marker') ~ '[^[:space:]]' then 'marker'
              when p_pv ->> 'type' = 'none'
                   and jsonb_typeof(p_pv -> 'marker') = 'string' and (p_pv ->> 'marker') ~ '[^[:space:]]' then 'none' end
$function$;
revoke all on function security.page_view_kind_v1(jsonb) from public, anon, authenticated;
comment on function security.page_view_kind_v1(jsonb) is
  'CF-247 s2130/s2137/s2145: the kind of a declared page view (query, marker, none, or null for no declared view), by its explicit JSON string type with a non-space character first; a query or marker counts only as a JSON string with a non-space character.';

-- read-back
do $rb$
begin
  if security.page_view_kind_v1('{"type": "", "marker": "m"}'::jsonb) is not null
     or security.page_view_kind_v1(jsonb_build_object('type', chr(9), 'marker', 'm')) is not null
     or security.page_view_kind_v1('{"marker": "m"}'::jsonb) is not null
     or security.page_view_kind_v1('{"type": "none", "marker": "m"}'::jsonb) is distinct from 'none'
     or security.page_view_kind_v1('{"type": "click", "marker": "m"}'::jsonb) is distinct from 'marker'
     or security.page_view_kind_v1('{"type": "query", "query": "a=1", "marker": "m"}'::jsonb) is distinct from 'query'
     or security.page_view_kind_v1('{"type": "not_found", "marker": "m"}'::jsonb) is not null then
    raise exception 's2145 read-back: the view classifier answers wrongly'; end if;
  if exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.state in ('active', 'qualified')
               and jsonb_typeof(v.mapping -> 'page_view') = 'object' and (v.mapping -> 'page_view' ->> 'type') !~ '[^[:space:]]') then
    raise exception 's2145 read-back: a switched-on or qualified version declares a blank view type'; end if;
end $rb$;
