-- CF-247 s2398 Retire-NamedUniversityParts (engine test 5; named by COORD-S1 2 Jan 2027 16:41 and 16:45; Platform Admin 2 Jan 2027 17:18: without the screen card, remove nothing; author lane S2-Build-2).
-- Eight live functions name a university (B3). This file ends the use of six of them; no function is dropped.
--   1. security.fc_sch_held_v1: the exception for four institutions and one request of November goes. That request is closed and the exception lifts nobody today; the ordinary limit then holds for all alike.
--   2. public.admin_read: two operations that no screen asks for go; they alone led to a function that names three universities.
--   3. Five functions are marked as retiring in the component register. They stay in place for hygiene.retire_after_days; dropping them is a paste file and needs the Platform Admin's yes.
--      One of them still serves the card of governed actions, which leaves with the screen change; until then it works as before.
-- The places are found by their neighbours, so that no id of an institution is written here; the result is checked by its md5. Consumer API: untouched (G3). No job. Spend: none.
-- Replaces: security.fc_sch_held_v1 (md5 7c74b911), public.admin_read (md5 f766cc78), by exact cuts
-- Retires: security.lean_entry_qualify_start_v1, security.admin_a15_acceptance_status, public.admin_governed_action, security.governed_aer_close_snapshot_v1, security.admin_layer2_ops_read
-- Guards: tests/uat/cf-247-s2398-retire-named-university-parts-contract.spec.mjs; rolled-back database test supabase/tests/s2398_retire_named_university_parts.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $cut$
declare
  fn regprocedure := 'security.fc_sch_held_v1(uuid,boolean)'::regprocedure;
  a constant text := $a$scholarship_cap_per_uni', 150) then
$a$;
  z constant text := $z$    then return false; end if;
$z$;
  g1 constant text := $g$ if p_operation='layer2_ops_overview' then return security.admin_layer2_ops_read('layer2_ops_overview',p_args); end if;
$g$;
  g2 constant text := $g$ if p_operation='layer2_ops_run_detail' then return security.admin_layer2_ops_read(p_operation,p_args); end if;
$g$;
  d text; n text; p text;
begin
  d := pg_get_functiondef(fn);
  if md5(d) is distinct from '7c74b911a6b30e148e28bebc1ea29765' then raise exception 's2398 pre-flight: % is not the definition this change reads', fn; end if;
  foreach p in array array[a, z] loop
    if (length(d) - length(replace(d, p, ''))) / length(p) <> 1 then raise exception 's2398: a place is not found exactly once in %', fn; end if;
  end loop;
  n := left(d, strpos(d, a) + length(a) - 1) || substr(d, strpos(d, z) + length(z));
  execute n;
  if md5(pg_get_functiondef(fn)) is distinct from '1b9bbe30b3570d321b036a75c868683a' then raise exception 's2398 read-back: % is not the definition intended', fn; end if;

  fn := 'public.admin_read(text,jsonb)'::regprocedure;
  d := pg_get_functiondef(fn);
  if md5(d) is distinct from 'f766cc78184384b3707067c54fdfbd80' then raise exception 's2398 pre-flight: % is not the definition this change reads', fn; end if;
  if (length(d) - length(replace(d, g1 || g2, ''))) / length(g1 || g2) <> 1 then raise exception 's2398: the two operations are not found exactly once in %', fn; end if;
  n := replace(d, g1 || g2, '');
  execute n;
  if pg_get_functiondef(fn) is distinct from n then raise exception 's2398 read-back: % is not the definition intended', fn; end if;
  if has_function_privilege('anon', fn, 'execute') then raise exception 's2398 read-back: % is open to signed-out callers', fn; end if;
end $cut$;

insert into pipeline.component_register as r (kind, name, layer, purpose, status, replaced_by, introduced_in, retire_after, note)
select 'function', x.name, 'Platform', x.purpose, 'retiring', x.by, x.since, current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::integer, x.note
  from (values
    ('security.lean_entry_qualify_start_v1', 'A test list of entry pages of November 2026', null, '20261126190000', 'CF-247 s2398: names institutions by id; nothing calls it'),
    ('security.admin_a15_acceptance_status', 'An acceptance check of 2026, passed', null, null, 'CF-247 s2398: names universities; nothing calls it'),
    ('public.admin_governed_action', 'Decision 268: governed action runner; its one action was done once in October 2026', null, '20261027003000', 'CF-247 s2398: names institutions by id; only the card of governed actions calls it, which leaves with the screen change'),
    ('security.governed_aer_close_snapshot_v1', 'Decision 268: live state of that one action', null, '20261027003000', 'CF-247 s2398: only public.admin_governed_action calls it'),
    ('security.admin_layer2_ops_read', 'Two reads of the old Layer 2 operations page', null, null, 'CF-247 s2398: names universities; its two ways in from public.admin_read are gone; security.admin_layer2_ops_overview_fast, itself unused, still names it')
  ) x(name, purpose, by, since, note)
on conflict (kind, name) do update set status = 'retiring', retire_after = excluded.retire_after, note = excluded.note, updated_at = now();
