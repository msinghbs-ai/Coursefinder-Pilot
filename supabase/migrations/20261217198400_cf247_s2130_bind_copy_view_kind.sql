-- CF-247 s2130 Engine-EvidenceRefresh: the selected-copy gate reads the declared view by its type first, takes a marker only as a string with a
-- non-space character, and for a view of type none needs the newest signed read itself to print the course's own code (S3-Build QA HOLDs on
-- merged #2466 at c82ec9e3, 21 Dec 2026 22:21:58; COORD-S1 release 115 §2, release 114 §2(b), release 107 P0-b; MARATHON-PLAN §4 queue).
--   * Faults (live definition read 22 Dec 2026 00:55 AEDT, security.course_page_bind_copy_v1 from s2128):
--       - the marker test was nullif(btrim(pv ->> 'marker'), '') is not null: JSON false reads as the text "false" and btrim leaves a tab, so
--         a none view with marker false or a tab-only marker counted as declared (release 115 §2);
--       - a view of type query that also carries a marker was classified marker first, so the copy at the bound address plus exactly the
--         declared query was refused other_address (release 114 §2(b); 14 switched-on versions at 7 universities have this shape, read live);
--       - for a none view, a copy whose newest signed read prints no code could still bind on the stored-copy fallback (page text title or
--         own code), so the read itself never proved the course (release 115 §2).
--   * Fix:
--       - security.page_view_kind_v1(page_view) is the one classifier: query when the type is query and the query is a string with a
--         non-space character; marker when the type is another declared view (not none, not_found or query) and the marker is such a string;
--         none when the type is none (or absent) and the marker is such a string; otherwise no declared view. The gate uses it in all three
--         places it classified the view;
--       - a none view binds only when the newest signed read itself prints the course's own code (cricos or cricos_codes of that read; a
--         stored-copy fallback, even one that finds the code in page text, never stands in: refused identity_not_on_read, logged).
--   The release 107 P0-b writer proof is added to the rolled-back test: the positive none case moves the binding from the course's other copy,
--   runs the governed intakes writer on the read's job and asserts the printed date admitted from the chosen copy.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the inline view classification in course_page_bind_copy_v1 (a marker of false or whitespace counted; a query view with a marker read
-- as marker); a none-view bind on a stored-copy fallback identity
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2130-bind-copy-view-kind-contract.spec.mjs; rolled-back database test supabase/tests/s2128_bind_copy_none_marker.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function security.page_view_kind_v1(p_pv jsonb)
returns text
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2130: the kind of a module's declared page view, by its type first; a query or marker counts only as a string with a non-space character
  select case when jsonb_typeof(p_pv) is distinct from 'object' then null
              when p_pv ->> 'type' = 'query' and jsonb_typeof(p_pv -> 'query') = 'string' and (p_pv ->> 'query') ~ '[^[:space:]]' then 'query'
              when coalesce(p_pv ->> 'type', 'none') not in ('none', 'not_found', 'query')
                   and jsonb_typeof(p_pv -> 'marker') = 'string' and (p_pv ->> 'marker') ~ '[^[:space:]]' then 'marker'
              when coalesce(p_pv ->> 'type', 'none') = 'none'
                   and jsonb_typeof(p_pv -> 'marker') = 'string' and (p_pv ->> 'marker') ~ '[^[:space:]]' then 'none' end
$function$;
revoke all on function security.page_view_kind_v1(jsonb) from public, anon, authenticated;
comment on function security.page_view_kind_v1(jsonb) is
  'CF-247 s2130: the kind of a declared page view (query, marker, none, or null for no declared view), by its type first; a query or marker counts only as a JSON string with a non-space character.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2130 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2130 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure, '202e68336fe606934d78337054d610d1',
  array[
$oa$           case when nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
                     and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found') then 'marker'
                when v.mapping -> 'page_view' ->> 'type' = 'query' and nullif(btrim(v.mapping -> 'page_view' ->> 'query'), '') is not null then 'query'
                when coalesce(v.mapping -> 'page_view' ->> 'type', 'none') = 'none' and nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null then 'none' end
$oa$,
$ob$       and (case when nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
                      and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found') then 'marker'
                 when v.mapping -> 'page_view' ->> 'type' = 'query' and nullif(btrim(v.mapping -> 'page_view' ->> 'query'), '') is not null then 'query'
                 when coalesce(v.mapping -> 'page_view' ->> 'type', 'none') = 'none' and nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null then 'none' end) is not null$ob$,
$oc$     order by array_position(array['marker', 'query', 'none'],
                case when nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
                          and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found') then 'marker'
                     when v.mapping -> 'page_view' ->> 'type' = 'query' and nullif(btrim(v.mapping -> 'page_view' ->> 'query'), '') is not null then 'query'
                     else 'none' end),$oc$,
$od$    if v_basis is null then v_why := 'identity_unproven'; exit; end if;$od$],
  array[
$na$           security.page_view_kind_v1(v.mapping -> 'page_view')  -- CF-247 s2130: by type first; a marker or query only as a non-blank string
$na$,
$nb$       and security.page_view_kind_v1(v.mapping -> 'page_view') is not null$nb$,
$nc$     order by array_position(array['marker', 'query', 'none'], security.page_view_kind_v1(v.mapping -> 'page_view')),$nc$,
$nd$    -- CF-247 s2130 (QA HOLD #2466 22:21, release 115 §2): for a none view the newest signed read itself prints the course's own code; a
    -- stored-copy fallback (page text title or own code) never stands in for it
    if v_kind = 'none'
       and not (v_code is not null
                and ((jsonb_typeof(o -> 'cricos_codes') = 'array' and (o -> 'cricos_codes') ? v_code) or upper(coalesce(o ->> 'cricos', '')) = v_code)) then
      v_why := 'identity_not_on_read'; v_detail := v_detail || jsonb_build_object('fallback_basis', v_basis); exit; end if;
    if v_basis is null then v_why := 'identity_unproven'; exit; end if;$nd$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure);
        k text := 'security.page_view_kind_v1(v.mapping -> ''page_view'')';
begin
  if strpos(d, 'nullif(btrim(v.mapping -> ''page_view'' ->> ''marker''), '''') is not null') > 0
     or (length(d) - length(replace(d, k, ''))) / length(k) <> 3 then
    raise exception 's2130 read-back: the gate still classifies the view inline'; end if;
  if strpos(d, 'v_why := ''identity_not_on_read''') = 0 then raise exception 's2130 read-back: a none view can still bind on a fallback identity'; end if;
  if security.page_view_kind_v1('{"type": "none", "marker": false}'::jsonb) is not null
     or security.page_view_kind_v1(jsonb_build_object('type', 'none', 'marker', chr(9))) is not null
     or security.page_view_kind_v1('{"type": "query", "query": "a=1", "marker": "m"}'::jsonb) is distinct from 'query'
     or security.page_view_kind_v1('{"type": "none", "marker": "m"}'::jsonb) is distinct from 'none'
     or security.page_view_kind_v1('{"type": "click", "marker": "m"}'::jsonb) is distinct from 'marker'
     or security.page_view_kind_v1('{"type": "not_found", "marker": "m"}'::jsonb) is not null
     or security.page_view_kind_v1('{"type": "intl_url"}'::jsonb) is not null then
    raise exception 's2130 read-back: the view classifier answers wrongly'; end if;
end $rb$;
