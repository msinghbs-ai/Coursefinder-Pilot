-- CF-247 s2137 Engine-EvidenceRefresh: the selected-copy gate needs an explicit string type for a declared view, and a none view binds only when
-- the own-code proof on the newest signed read is explicitly true (S3-Build QA HOLDs on merged #2474 at 1c1b68a0, 22 Dec 2026 01:24:33;
-- COORD-S1 release 115 §2; MARATHON-PLAN §4 queue).
--   * Faults (live definitions read 22 Dec 2026 02:25 AEDT, from s2130):
--       - security.page_view_kind_v1 took coalesce(type, 'none'): a page view with a marker and no type, or a JSON null type, was classified
--         none, although release 115 §2 requires a declared type (no live mapping version of any state has either shape: read 02:22);
--       - in security.course_page_bind_copy_v1 the none-view refusal was `not (v_code is not null and (A or B))`: with both cricos and
--         cricos_codes absent from the read, A is NULL and B is false, so the refusal was NULL and skipped, and a stored-copy fallback could
--         bind a none view.
--   * Fix:
--       - page_view_kind_v1 answers no declared view unless the type is a JSON string; the branches compare the type itself (no coalesce);
--       - the none-view refusal is entered unless the own-code proof on the read is explicitly true (`is not true`).
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: page_view_kind_v1 of s2130 (an absent or null type read as none); the NULL-skipped none-view own-code refusal of s2130
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2137-bind-copy-explicit-view-type-contract.spec.mjs; rolled-back database test supabase/tests/s2128_bind_copy_none_marker.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(replace(pg_get_functiondef('security.page_view_kind_v1(jsonb)'::regprocedure), chr(13), '')) <> '9a57a058e168865b0ab72479933b01c2' then
    raise exception 's2137 pre-check: security.page_view_kind_v1 changed since it was read'; end if;
end $pre$;

create or replace function security.page_view_kind_v1(p_pv jsonb)
returns text
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2130/s2137: the kind of a module's declared page view, by its explicit string type first; a query or marker counts only as a string
  -- with a non-space character; no type, or a type that is not a string, is no declared view
  select case when jsonb_typeof(p_pv) is distinct from 'object' or jsonb_typeof(p_pv -> 'type') is distinct from 'string' then null
              when p_pv ->> 'type' = 'query' and jsonb_typeof(p_pv -> 'query') = 'string' and (p_pv ->> 'query') ~ '[^[:space:]]' then 'query'
              when p_pv ->> 'type' not in ('none', 'not_found', 'query')
                   and jsonb_typeof(p_pv -> 'marker') = 'string' and (p_pv ->> 'marker') ~ '[^[:space:]]' then 'marker'
              when p_pv ->> 'type' = 'none'
                   and jsonb_typeof(p_pv -> 'marker') = 'string' and (p_pv ->> 'marker') ~ '[^[:space:]]' then 'none' end
$function$;
revoke all on function security.page_view_kind_v1(jsonb) from public, anon, authenticated;
comment on function security.page_view_kind_v1(jsonb) is
  'CF-247 s2130/s2137: the kind of a declared page view (query, marker, none, or null for no declared view), by its explicit JSON string type first; a query or marker counts only as a JSON string with a non-space character.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2137 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2137 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, '231dc5bfb17ceb401ae463bc34aa49ec',
  array[
$oa$    if v_kind = 'none'
       and not (v_code is not null$oa$,
$ob$= v_code)) then
      v_why := 'identity_not_on_read';$ob$],
  array[
$na$    -- CF-247 s2137 (QA HOLD #2474 01:24:33): refused unless the own-code proof on the read is explicitly true (both code keys absent is NULL)
    if v_kind = 'none'
       and (v_code is not null$na$,
$nb$= v_code)) is not true then
      v_why := 'identity_not_on_read';$nb$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure);
begin
  if strpos(d, 'and not (v_code is not null') > 0 or strpos(d, '= v_code)) is not true then') = 0 then
    raise exception 's2137 read-back: the none-view own-code refusal can still be skipped by NULL'; end if;
  if security.page_view_kind_v1('{"marker": "m"}'::jsonb) is not null
     or security.page_view_kind_v1('{"type": null, "marker": "m"}'::jsonb) is not null
     or security.page_view_kind_v1('{"type": 1, "marker": "m"}'::jsonb) is not null
     or security.page_view_kind_v1('{"type": "none", "marker": false}'::jsonb) is not null
     or security.page_view_kind_v1('{"type": "query", "query": "a=1", "marker": "m"}'::jsonb) is distinct from 'query'
     or security.page_view_kind_v1('{"type": "none", "marker": "m"}'::jsonb) is distinct from 'none'
     or security.page_view_kind_v1('{"type": "click", "marker": "m"}'::jsonb) is distinct from 'marker'
     or security.page_view_kind_v1('{"type": "not_found", "marker": "m"}'::jsonb) is not null
     or security.page_view_kind_v1('{"type": "intl_url"}'::jsonb) is not null then
    raise exception 's2137 read-back: the view classifier answers wrongly'; end if;
  -- every live mapping version keeps the kind it had (none of them has an absent or non-string type)
  if exists (select 1 from pipeline.uni_adapter_mapping_versions v
              where jsonb_typeof(v.mapping -> 'page_view') = 'object' and jsonb_typeof(v.mapping -> 'page_view' -> 'type') is distinct from 'string'
                and v.state in ('active', 'qualified')) then
    raise exception 's2137 read-back: a switched-on or qualified version declares a view with no string type'; end if;
end $rb$;
