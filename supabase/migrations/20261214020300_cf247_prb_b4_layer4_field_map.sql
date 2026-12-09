-- CF-247 PR-B item B4 (9 Dec 2026, S2-Build; COORD-20261209-020 and -023; PR-B approved by name by the Platform Admin 9 Dec 17:45 AEDT).
-- The Layer 4 field map as a block table. security.layer4_adapter_field_v1 named, in a CASE written into code, which Layer 4 field codes are
-- re-read by which reader when a course is rerouted (security.layer4_reroute_course_v1). The map is now the reader rule all.layer4_field_map,
-- pairs written "field code=reader"; COORD sets today's three pairs as the global row before this deploys. The readers a pair may name are the
-- engine's own readers (intakes, english, fee); any other name is ignored. No row: no field is rerouted (the item stays with a person).
-- The function now reads a rule row, so it becomes STABLE (it was IMMUTABLE); no index, default or generated column uses it.
-- Guards: the live body is md5-checked first. G1: no job. G2: no operational value. G3: no consumer object. No spend. No catalogue value.
-- Nothing is dropped or deleted.
-- Replaces: security.layer4_adapter_field_v1(text) (prosrc md5 9b7ce4c5fd6727ee0cecddbdb0de59ac): the written-in CASE gives way to all.layer4_field_map
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.layer4_adapter_field_v1(text)'::regprocedure) <> '9b7ce4c5fd6727ee0cecddbdb0de59ac' then
    raise exception 'B4: security.layer4_adapter_field_v1 is not the expected live body';
  end if;
end
$do$;

create or replace function security.layer4_adapter_field_v1(p_field_code text) returns text
language sql stable security definer set search_path to ''
as $function$
  -- PR-B B4: the reader of a Layer 4 field code, from reader rule all.layer4_field_map ("field code=reader"); null when the map has no pair for it
  select max(btrim(split_part(x, '=', 2)))
    from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'all', 'layer4_field_map', null)) = 'array'
                                        then security.reader_rule_v1(null, 'all', 'layer4_field_map', null) else '[]'::jsonb end) x
   where p_field_code is not null and btrim(split_part(x, '=', 1)) = btrim(p_field_code)
     and btrim(split_part(x, '=', 2)) in ('intakes', 'english', 'fee')
   having count(distinct btrim(split_part(x, '=', 2))) = 1
$function$;
revoke all on function security.layer4_adapter_field_v1(text) from public,anon,authenticated;
comment on function security.layer4_adapter_field_v1(text) is
  'CF-247 PR-B B4: the reader (intakes, english or fee) that re-reads a Layer 4 field code on reroute, from reader rule all.layer4_field_map. Null when unmapped or mapped to two readers.';
