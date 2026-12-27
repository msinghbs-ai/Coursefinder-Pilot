-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 2, s2197; COORD-S1 releases 324 §2 (d), 327 §6 (b) and 330 §2, S1-Acceptance 28 Dec 01:21 and 02:28): run after
-- the migration, then rolled back. Synthetic register objects only (the names below are test labels, not catalogue values; no job is switched).
--   One step marks fourteen objects retiring: seven the switch registers (no row before) and seven it changes (an active row before). After the
--   switch, on one of each: a later retire_after, another replaced_by, words added to the note, the row deleted, the purpose only edited, the
--   layer only edited (release 330 §2); one of each is left untouched.
--   (E1) the switch records each row exactly as it left it (`after`: the whole row, every column).
--   (E2) the rollback skips and lists the twelve edited or deleted rows, and overwrites or deletes none of them; it returns the two untouched
--        rows to their prior state (the added one unregistered, the changed one active again). Active cron ends as it began.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  edits text[] := array['ra', 'rb', 'note', 'del', 'purpose', 'layer', 'ok']; e text; m jsonb; r jsonb; b jsonb; s0 jsonb; s1 jsonb; ret jsonb := '[]'::jsonb;
  v_skipped text[]; v_after jsonb; v_n int; out jsonb := '{}'::jsonb;
begin
  s0 := security.untether_cutover_state_v1();
  if (s0 -> 'live_switches') is distinct from '[]'::jsonb then raise exception 's2197 fix (d) setup: a switch is live (%)', s0 -> 'live_switches'; end if;
  if exists (select 1 from pipeline.component_register where name like 's2197_test.d_%') then raise exception 's2197 fix (d) setup: test rows exist'; end if;
  foreach e in array edits loop
    insert into pipeline.component_register (kind, name, layer, purpose, status, note)
    values ('function', 's2197_test.d_chg_' || e, 'Platform', 's2197 fix (d) test row', 'active', 'before the switch');
    ret := ret || jsonb_build_array(jsonb_build_object('kind', 'function', 'name', 's2197_test.d_add_' || e, 'replaced_by', 's2197 fix (d)'),
                                    jsonb_build_object('kind', 'function', 'name', 's2197_test.d_chg_' || e, 'replaced_by', 's2197 fix (d)'));
  end loop;
  m := jsonb_build_object('inventory_run', 's2197-fix-d', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', ret, 'pointers', '[]'::jsonb);
  r := security.untether_cutover_switch_v1(m, 's2197 fix (d): fourteen register rows (rolled back)', 'S1-Build');
  if (r ->> 'register_marked')::int is distinct from 14 then raise exception 's2197 (E1): marked %', r; end if;

  -- (E1) every recorded entry carries the row as the switch left it, equal to the row now
  select count(*) into v_n from pipeline.untether_cutovers c cross join lateral jsonb_array_elements(c.prior -> 'register') x
    join pipeline.component_register g on g.kind = x ->> 'kind' and g.name = x ->> 'name'
   where c.id = (r ->> 'cutover')::bigint
     and x -> 'after' = to_jsonb(g)
     and g.status = 'retiring';
  if v_n is distinct from 14 then raise exception 's2197 (E1): % of 14 rows recorded as the switch left them', v_n; end if;

  -- someone edits twelve of the rows after the switch
  foreach e in array array['add', 'chg'] loop
    update pipeline.component_register set retire_after = retire_after + 7 where kind = 'function' and name = 's2197_test.d_' || e || '_ra';
    update pipeline.component_register set replaced_by = 'another replacement (s2197 test)' where kind = 'function' and name = 's2197_test.d_' || e || '_rb';
    update pipeline.component_register set note = note || ' later words (s2197 test)' where kind = 'function' and name = 's2197_test.d_' || e || '_note';
    delete from pipeline.component_register where kind = 'function' and name = 's2197_test.d_' || e || '_del';
    -- release 330 §2: a purpose-only and a layer-only edit
    update pipeline.component_register set purpose = 'another purpose (s2197 test)' where kind = 'function' and name = 's2197_test.d_' || e || '_purpose';
    update pipeline.component_register set layer = 'Operations' where kind = 'function' and name = 's2197_test.d_' || e || '_layer';
  end loop;

  -- (E2) the rollback skips and lists those twelve and overwrites or deletes none; the two untouched rows go back
  b := security.untether_cutover_rollback_v1((r ->> 'cutover')::bigint, 's2197 fix (d): roll back (rolled back)', 'S1-Build');
  select array_agg(x ->> 'name' order by x ->> 'name') into v_skipped from jsonb_array_elements(b -> 'skipped') x where x ->> 'why' = 'register row changed since the switch';
  if v_skipped is distinct from array['s2197_test.d_add_del', 's2197_test.d_add_layer', 's2197_test.d_add_note', 's2197_test.d_add_purpose',
                                      's2197_test.d_add_ra', 's2197_test.d_add_rb',
                                      's2197_test.d_chg_del', 's2197_test.d_chg_layer', 's2197_test.d_chg_note', 's2197_test.d_chg_purpose',
                                      's2197_test.d_chg_ra', 's2197_test.d_chg_rb']
     or jsonb_array_length(b -> 'skipped') is distinct from 12 or (b ->> 'register_unregistered')::int is distinct from 1 or (b ->> 'register_restored')::int is distinct from 1 then
    raise exception 's2197 (E2): skipped % / %', v_skipped, b; end if;
  -- nothing edited was overwritten: each still carries its edit and the switch's status
  if (select count(*) from pipeline.component_register where name like 's2197_test.d_%' and status = 'retiring'
        and (name like '%_ra' or name like '%_rb' or name like '%_note' or name like '%_purpose' or name like '%_layer')) is distinct from 10
     or (select count(*) from pipeline.component_register where name like 's2197_test.d_%_purpose' and purpose = 'another purpose (s2197 test)') is distinct from 2
     or (select count(*) from pipeline.component_register where name like 's2197_test.d_%_layer' and layer = 'Operations') is distinct from 2
     or (select count(*) from pipeline.component_register where name like 's2197_test.d_%_rb' and replaced_by = 'another replacement (s2197 test)') is distinct from 2
     or (select count(*) from pipeline.component_register where name like 's2197_test.d_%_note' and note like '%later words (s2197 test)') is distinct from 2
     or exists (select 1 from pipeline.component_register where name like 's2197_test.d_%_del')
     or exists (select 1 from pipeline.component_register where name = 's2197_test.d_add_ok')
     or (select status || '|' || coalesce(note, '') || '|' || coalesce(replaced_by, '-') || '|' || coalesce(retire_after::text, '-')
           from pipeline.component_register where name = 's2197_test.d_chg_ok') is distinct from 'active|before the switch|-|-' then
    raise exception 's2197 (E2): a row was overwritten or not restored'; end if;
  s1 := security.untether_cutover_state_v1();
  if (s1 -> 'live_switches') is distinct from '[]'::jsonb or s1 ->> 'cron_md5' is distinct from s0 ->> 'cron_md5'
     or (s1 ->> 'cron_active')::int is distinct from (s0 ->> 'cron_active')::int then raise exception 's2197 (E2): %', s1; end if;
  out := jsonb_build_object('marked', r -> 'register_marked', 'skipped', jsonb_array_length(b -> 'skipped'), 'unregistered', b -> 'register_unregistered',
                            'restored', b -> 'register_restored');
  raise exception 'CF-DBTEST-PASSED s2197 fix (d): %; cron % unchanged', out, s1 ->> 'cron_active';
end
$t$;
