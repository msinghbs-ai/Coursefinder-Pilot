-- CF-247 s1671 executed cases. Runs only inside a rolled-back rehearsal after 20261213104500. Every burst and cycle change here rolls back.
create temp table s1671_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare v_cy uuid; r jsonb; p0 int; p1 int;
begin
  -- 1 the latest admitted cycle with draining bursts (daily 44517841): its clean members settle and the bursts end drained
  select y.id into v_cy from pipeline.mdg_cycles y where y.state = 'admitted'
     and exists (select 1 from jsonb_each(y.bursts) b join pipeline.mdg_bursts m on m.id = (b.value->>'burst_id')::uuid where m.state = 'draining')
   order by y.started_at desc limit 1;
  select count(*) into p0 from pipeline.mdg_burst_cohort c where c.state = 'pending' and c.burst_id in (select (b.value->>'burst_id')::uuid from pipeline.mdg_cycles y, jsonb_each(y.bursts) b where y.id = v_cy);
  r := security.mdg_cycle_step_v1(v_cy);
  select count(*) into p1 from pipeline.mdg_burst_cohort c where c.state = 'pending' and c.burst_id in (select (b.value->>'burst_id')::uuid from pipeline.mdg_cycles y, jsonb_each(y.bursts) b where y.id = v_cy);
  insert into s1671_t values (1, 'an admitted cycle''s clean pending members settle; bursts end drained when none is pending',
    v_cy is null or (p1 < p0 and exists (select 1 from jsonb_each(r->'bursts') b where b.value ? 'settled_clean'))
    and (p1 > 0 or ((r->>'ended')::boolean and not exists (select 1 from jsonb_each(r->'bursts') b where b.value->>'end_reason' is distinct from 'drained'))),
    jsonb_build_object('cycle', v_cy, 'pending_before', p0, 'pending_after', p1, 'result', r));
  insert into s1671_t values (2, 'md5', true, jsonb_build_object('step', md5(pg_get_functiondef('security.mdg_cycle_step_v1(uuid)'::regprocedure))));
end $t$;
