-- CF-247 s1639 integration fixture (ruling C64). Run by scripts/ci/db-test.sh inside one transaction that always ends in an exception, so nothing is
-- kept. It passes only when the last block raises CF-DBTEST-PASSED. It changes cycle-a proposals and a test label only inside that transaction and
-- activates, qualifies or starts nothing.

do $t1$
declare v_uts uuid := '9d22a19e-c3f7-4012-b738-17bc0b481e7f'; v_draft int;
begin
  -- refusals: no such version, a draft version, an empty reason, a missing argument
  begin perform security.mdg_cycle_proposal_set_v1('cycle-a', v_uts, 999999, true, 'fixture'); raise exception 'T1.1 a version that does not exist was accepted';
  exception when sqlstate '22023' then null; end;
  select min(v.version) into v_draft from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_uts and v.state = 'draft';
  if v_draft is not null then
    begin perform security.mdg_cycle_proposal_set_v1('cycle-a', v_uts, v_draft, true, 'fixture'); raise exception 'T1.2 a draft version was accepted';
    exception when sqlstate '22023' then null; end;
  end if;
  begin perform security.mdg_cycle_proposal_set_v1('cycle-a', v_uts, 5, true, '  '); raise exception 'T1.3 an empty reason was accepted';
  exception when sqlstate '22023' then null; end;
  begin perform security.mdg_cycle_proposal_set_v1('cycle-a', v_uts, 5, null, 'fixture'); raise exception 'T1.4 a missing included flag was accepted';
  exception when sqlstate '22023' then null; end;
  if exists (select 1 from pipeline.mdg_cycle_proposal_changes where reason = 'fixture') then raise exception 'T1.5 a refused call left a change row'; end if;
end $t1$;

do $t2$
declare v_uts uuid := '9d22a19e-c3f7-4012-b738-17bc0b481e7f'; r jsonb; c record; m jsonb;
begin
  -- an existing proposal is changed (UTS v5 included) and the change is logged with before and after
  r := security.mdg_cycle_proposal_set_v1('cycle-a', v_uts, 5, true, 'fixture: include UTS');
  if (r #>> '{before,included}')::boolean is not false or (r #>> '{after,included}')::boolean is not true or (r #>> '{after,version}')::int <> 5 then
    raise exception 'T2.1 wrong before/after: %', r; end if;
  select * into c from pipeline.mdg_cycle_proposal_changes where id = (r->>'change')::bigint;
  if c.version_before <> 5 or c.version_after <> 5 or c.included_before is not false or c.included_after is not true or c.reason <> 'fixture: include UTS' or c.changed_by is null then
    raise exception 'T2.2 change row wrong: %', to_jsonb(c); end if;
  if not (select included from pipeline.mdg_cycle_proposals where label = 'cycle-a' and provider_id = v_uts) then raise exception 'T2.3 proposal not updated'; end if;
  if (select reason from pipeline.mdg_cycle_proposals where label = 'cycle-a' and provider_id = v_uts) <> 'fixture: include UTS' then raise exception 'T2.4 proposal reason not kept'; end if;
  -- readiness now treats UTS as included and lists its blockers (its modules are not active at v5)
  select e into m from jsonb_array_elements(security.mdg_mapping_readiness_v1('cycle-a')->'mappings') e where e->>'provider' = v_uts::text;
  if not (m->>'included')::boolean then raise exception 'T2.5 readiness did not follow the proposal'; end if;
  if (security.mdg_mapping_readiness_v1('cycle-a')->>'ready')::boolean then raise exception 'T2.6 ready with unbound mappings'; end if;
end $t2$;

do $t3$
declare v_curtin uuid := '982fb12f-41ed-4358-9d1b-d7422b3089dd'; r jsonb; n0 int; n1 int;
begin
  select count(*) into n0 from pipeline.mdg_cycle_proposal_changes;
  -- a new label is added (before is null) and a repeat on an existing row is logged too: every call is one row
  r := security.mdg_cycle_proposal_set_v1('cycle-fixture', v_curtin, 2, true, 'fixture: new label');
  if r->'before' is distinct from 'null'::jsonb and r->'before' is not null then raise exception 'T3.1 a new proposal reported a before: %', r; end if;
  if (select count(*) from pipeline.mdg_cycle_proposals where label = 'cycle-fixture') <> 1 then raise exception 'T3.2 new proposal not added'; end if;
  perform security.mdg_cycle_proposal_set_v1('cycle-a', v_curtin, 2, true, 'fixture: same version again');
  select count(*) into n1 from pipeline.mdg_cycle_proposal_changes;
  if n1 - n0 <> 2 then raise exception 'T3.3 expected 2 change rows, got %', n1 - n0; end if;
  -- nothing was activated or started
  if exists (select 1 from pipeline.mdg_cycles) then raise exception 'T3.4 a cycle row exists'; end if;
end $t3$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1639 (T1 refusals, T2 change logged and readiness follows, T3 new label and every call logged)'; end $done$;
