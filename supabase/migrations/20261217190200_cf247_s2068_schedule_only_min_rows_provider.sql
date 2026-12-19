-- CF-247 s2068: provider-scoped mapping.schedule_only_min_rows (Platform Admin, approved by name in writing 19 Dec 2026; admin #3832, P0 PC-V743-AU53-34
-- item 2). A university's own short schedule (a list that binds fewer rows than the global minimum) can register through the schedule-only route when
-- COORD sets that university's own value. The global setting mapping.schedule_only_min_rows (5) is unchanged and applies to every other university.
--   * Uses the existing provider-scoped configuration: a reader rule row (pipeline.reader_rules, scope provider, field fees, key schedule_only_min_rows),
--     set with security.reader_rule_set_v1. The key is registered here (value_kind enum, "1" to "10", so the Settings screen needs no change).
--   * security.schedule_only_min_rows_v1(provider): the provider's own active row when it holds a whole number from 1 to 10, else the global setting.
--     Only the provider scope is read (no global, country or mapping-level value replaces the global setting).
--   * Guarded edits: security.fee_schedule_source_register_v1 (the schedule-only registration) and security.mapping_schedule_route_v1 (the schedule route
--     of qualification) read the minimum through it. The minimum share (mapping.schedule_only_min_share) and every other check are unchanged.
-- Generic engine only: no university, schedule, course, amount or value here.
-- Replaces: the global-only reads of mapping.schedule_only_min_rows in the two functions above
-- Retires: nothing

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'schedule_only_min_rows', 'Schedule-only route: minimum bound rows (this university)',
        'Set per university only. A university''s own fee schedule that binds at least this many rows can register through the schedule-only route. Without a value the global setting mapping.schedule_only_min_rows applies.',
        'enum', '["1","2","3","4","5","6","7","8","9","10"]'::jsonb, null, 'rows',
        'security.schedule_only_min_rows_v1 (fee_schedule_source_register_v1, mapping_schedule_route_v1; s2068)', true, 105,
        'CF-247 s2068; Platform Admin 19 Dec 2026 (admin #3832)')
on conflict (field, rule_key) do nothing;

create or replace function security.schedule_only_min_rows_v1(p_provider uuid)
returns integer language sql stable security definer set search_path to '' as $f$
  select coalesce(
    (select (r.value #>> '{}')::int from pipeline.reader_rules r
      where r.scope = 'provider' and r.provider_id = p_provider and r.field = 'fees' and r.rule_key = 'schedule_only_min_rows' and r.state = 'active'
        and (r.value #>> '{}') ~ '^(10|[1-9])$'),  -- fixed: the registered bounds, as pipeline.reader_rule_keys
    security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int)
$f$;
comment on function security.schedule_only_min_rows_v1(uuid) is
  'CF-247 s2068: the schedule-only route''s minimum bound rows for a university: its own reader rule fees.schedule_only_min_rows (provider scope, 1 to 10), else the global setting mapping.schedule_only_min_rows.';

do $m$
declare d text;
  r_old text := $o$security.pipeline_num_v1('mapping.schedule_only_min_rows',5)$o$;
  r_new text := $o$security.schedule_only_min_rows_v1(provider.id) /* CF-247 s2068 */$o$;
  q_old text := $o$security.pipeline_num_v1('mapping.schedule_only_min_rows', 5)::int$o$;
  q_new text := $o$security.schedule_only_min_rows_v1(p_provider) /* CF-247 s2068 */$o$;
begin
  d := pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure);
  if md5(d) <> '092082fea20ea17524296ed4d15950af' then raise exception 's2068: fee_schedule_source_register_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, r_old, ''))) / length(r_old) <> 1 then raise exception 's2068: register anchor not found once'; end if;
  execute replace(d, r_old, r_new);
  d := pg_get_functiondef('security.mapping_schedule_route_v1(uuid)'::regprocedure);
  if md5(d) <> '3d69f5b4f6c758180612f37e63eaedba' then raise exception 's2068: mapping_schedule_route_v1 is not the expected live body'; end if;
  if (length(d) - length(replace(d, q_old, ''))) / length(q_old) <> 2 then raise exception 's2068: route anchors not found twice'; end if;
  execute replace(d, q_old, q_new);
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.schedule_only_min_rows_v1', 'L3 admit', 'Fees', 'Provider-scoped schedule-only minimum bound rows (s2068)', 'active', '{}'::text[], 's2068', 'Platform Admin 19 Dec 2026, admin #3832')
on conflict do nothing;

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)'::regprocedure) !~ 'schedule_only_min_rows_v1\(provider\.id\)'
     or pg_get_functiondef('security.mapping_schedule_route_v1(uuid)'::regprocedure) ~ 'pipeline_num_v1\(''mapping\.schedule_only_min_rows''' then
    raise exception 's2068 read-back: the minimum is not read per provider'; end if;
end $rb$;
