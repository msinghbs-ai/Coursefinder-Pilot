-- CF-247 s2388 CarryForward-NoBlockedHead (named by COORD-S1, release 693, 1 Jan 2027 20:16, under the Platform Admin's answer of 26 Dec 2026, item 2; fault U1 of rehearsal 2; author lane S2-Build).
-- Generic engine: no university, country, address, amount or year.
--   After a reader build is confirmed, each field setting needs its proof on that build before a university run may read with it. The job that carries the proof over took a fixed number of versions, the
--   newest first. Versions that can never be carried were not set aside, so the same ones filled every run and the others never had a turn: a university run then skipped the field.
--   Now the order is: versions that hold a passed qualification to carry, before those that hold none; among them the ones that are switched on for a field, before the others; then by turns, another
--   order at each run. So a version that is held never keeps another one out. What may be carried, and the test for it, stay word for word as they were.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule, schedule or value; nothing is switched on. Spend: none.
-- Replaces: security.mapping_qualification_carry_forward_v1 (md5 ae964516), by three exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2388-carry-forward-no-blocked-head-contract.spec.mjs; rolled-back database test supabase/tests/s2388_carry_forward_no_blocked_head.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $edit$
declare
  d text := pg_get_functiondef('security.mapping_qualification_carry_forward_v1(integer)'::regprocedure); n text; i integer;
  a text[] := array[
    $a$  v_out jsonb := '[]'::jsonb; v_carried integer := 0;
begin$a$,
    $a$  for c in
    select v.provider_id, v.version, v.state, v.mapping,$a$,
    $a$     order by v.version desc, (v.state = 'active') desc, v.provider_id  -- CF-247 s1928: newest first
     limit v_limit$a$];
  b text[] := array[
    $b$  v_out jsonb := '[]'::jsonb; v_carried integer := 0;
  v_turn text := clock_timestamp()::text;  -- CF-247 s2388: another order at each run
begin$b$,
    $b$  for c in
    select z.* from (  -- CF-247 s2388: the candidates, each once; the order below lets no held version keep another one out
    select v.provider_id, v.version, v.state, v.mapping,$b$,
    $b$     offset 0) z
     order by (z.r is not null and pg_input_is_valid(z.r->>'job', 'uuid') and coalesce((z.r->>'passed')::boolean, false)) desc,
              exists (select 1 from pipeline.mapping_module_state ms where ms.provider_id = z.provider_id and ms.active_version = z.version) desc,
              md5(z.provider_id::text || ':' || z.version || ':' || v_turn)  -- CF-247 s2388: by turns
     limit v_limit$b$];
begin
  if md5(d) is distinct from 'ae9645165383958db0e884d966312883' then raise exception 's2388 pre-flight: the live definition is not the one this change reads'; end if;
  n := d;
  for i in 1 .. 3 loop
    if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2388: place % is not found exactly once', i; end if;
    n := replace(n, a[i], b[i]);
  end loop;
  execute n;
  n := pg_get_functiondef('security.mapping_qualification_carry_forward_v1(integer)'::regprocedure);
  for i in 1 .. 3 loop n := replace(n, b[i], a[i]); end loop;
  if n is distinct from d then raise exception 's2388 read-back: more than the three places changed'; end if;
  if has_function_privilege('anon', 'security.mapping_qualification_carry_forward_v1(integer)', 'execute') or has_function_privilege('authenticated', 'security.mapping_qualification_carry_forward_v1(integer)', 'execute')
     or not has_function_privilege('service_role', 'security.mapping_qualification_carry_forward_v1(integer)', 'execute') then raise exception 's2388 read-back: the permissions changed'; end if;
end $edit$;
