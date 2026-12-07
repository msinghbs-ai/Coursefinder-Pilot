-- CF-247 s1765 integration fixture (COORD-20261207-348, engine defect 8). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: an open run whose stage is held closes as failed, keeps the stage and reason on its report, and opens a typed stall gap with a flag and
--     a brain progress row.
-- T2: a second held run of the same university, template, stage and reason reuses the same gap.
-- T3: a run already closed (refused) is left as it is.
-- T4: workflow_advance_v1 calls the close step after the park step for held and refused answers; nothing stays open to block the next run.

do $t$
declare v_prov uuid; v_ver int; r1 uuid; r2 uuid; r3 uuid; a jsonb; b jsonb; c jsonb; v_state text; v_rep jsonb;
begin
  select max(t.version) into v_ver from pipeline.workflow_templates t where t.template_key = 'university.standard' and t.state = 'active';
  select p.id into v_prov from catalogue.providers p
   where not exists (select from pipeline.university_runs u where u.provider_id = p.id and u.state not in ('done', 'failed', 'refused'))
   order by p.id limit 1;
  if v_ver is null or v_prov is null then raise exception 'T0 no template or provider to test'; end if;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, template_key, template_version, scope_kind, scope_id, stage_seq, next_at, sandbox)
  values (v_prov, 'scheduled', 's1765 test', 's1765-test', 'university.standard', v_ver, 'university', v_prov, 2, null, true) returning id into r1;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, template_key, template_version, scope_kind, scope_id, stage_seq, next_at, sandbox)
  values (v_prov, 'scheduled', 's1765 test', 's1765-test', 'university.standard', v_ver, 'university', v_prov, 2, null, true) returning id into r2;
  insert into pipeline.university_runs (provider_id, trigger, reason, requested_by, template_key, template_version, scope_kind, scope_id, stage_seq, next_at, sandbox, state)
  values (v_prov, 'scheduled', 's1765 test', 's1765-test', 'university.standard', v_ver, 'university', v_prov, 2, null, true, 'refused') returning id into r3;

  a := security.workflow_close_held_v1(r1, 2, 'monitor', 'Monitor stage exceeded its time limit');
  select state, report into v_state, v_rep from pipeline.university_runs where id = r1;
  if v_state <> 'failed' or v_rep #>> '{closed_held,reason}' is distinct from 'Monitor stage exceeded its time limit' or v_rep #>> '{closed_held,class_key}' is distinct from 'stall' then
    raise exception 'T1.1 run % report %', v_state, v_rep; end if;
  if (a->>'gap_id') is null or not exists (select from pipeline.gap_register g where g.id = (a->>'gap_id')::bigint and g.gap_kind = 'unresolved_hold' and g.source_key like 'workflow-stall:%')
     or not exists (select from pipeline.brain_gap_progress p where p.gap_id = (a->>'gap_id')::bigint and p.class_key = 'stall') then
    raise exception 'T1.2 no stall gap: %', a; end if;

  b := security.workflow_close_held_v1(r2, 2, 'monitor', 'Monitor stage exceeded its time limit');
  if b->>'gap_id' is distinct from a->>'gap_id' then raise exception 'T2 a second gap was opened (% vs %)', b->>'gap_id', a->>'gap_id'; end if;

  c := security.workflow_close_held_v1(r3, 2, 'monitor', 'Monitor stage exceeded its time limit');
  select state, report into v_state, v_rep from pipeline.university_runs where id = r3;
  if c is not null or v_state <> 'refused' or v_rep ? 'closed_held' then raise exception 'T3 a closed run was changed: % %', c, v_state; end if;

  if strpos(pg_get_functiondef('security.workflow_advance_v1(uuid)'::regprocedure), '''closed_held'',security.workflow_close_held_v1(p_run,s.seq,coalesce(s.engine_kind,s.stage_kind),a->>''reason'')') = 0 then
    raise exception 'T4.1 workflow_advance_v1 does not close held runs'; end if;
  if exists (select from pipeline.university_runs u where u.id in (r1, r2) and u.state not in ('done', 'failed', 'refused')) then raise exception 'T4.2 a held run is still open'; end if;
end $t$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1765 (T1 held run closes with a stall gap, T2 one gap per cause, T3 closed runs untouched, T4 advance closes held runs)'; end $done$;
