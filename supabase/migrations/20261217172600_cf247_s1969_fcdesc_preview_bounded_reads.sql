-- CF-247 s1969 F-CDESC #3241 / D82 (Engine-ContainerExecutionBoundary, ECB-4 part; Platform Admin approval by name 16 Dec 2026 14:25 AEDT; COORD-S1 #3306,
--   migration 20261217172600 reserved; patch by S2-CF Course Module, admin #3280, integrated by S1-Build as given except this header, one unused line and one comment that named the retired call (it failed the read-back)): the Enrich fields "Fill / Recheck description" preview answers from bounded, indexed, persisted state.
--   Authority: SS-Programme-Control P0 PC-CONTAINER-BOUNDARY-20261216-01 point 3 (F-CDESC #3241 preview must answer from bounded indexed persisted state,
--   never increase a timeout to conceal the defect) and the F-CDESC / D82 assignment to S2-CF Course Module, 16 Dec 2026 14:01 AEDT.
-- Measured live 16 Dec 2026 (read-only): for the five courses listed in admin #3280 the per-course state read
--   security.cdesc_state_v1 takes 165 ms. Two reads inside security.cdesc_on_demand_v1 do not depend on the courses and made the preview time out:
--   (a) security.enrich_unit_costs_v1(), only for the "AI cost" line, rescans 30 days of pipeline.coverage_vendor_usage and pipeline.field_enrich_items
--       (7,881 ms, 33,518 buffer reads); (b) the day's capacity count was a sequential scan of pipeline.field_enrich_items (978 ms, 21,223 reads).
-- 1. The cost per item is the average cost of the newest 500 settled description items (primary-key range, 4 ms). Description only, so it is the
--    figure the preview is about; null stays "not known" on the screen.
-- 2. The day's count reads the newest primary-key range of pipeline.field_enrich_items (about 24 ms). If that range does not reach back a full
--    day, the room is 0 (fail closed): the request is held as "daily_capacity", never shown as more room than there is.
-- Nothing else changes: quotas, identity, evidence, locks, held outcomes, the item rows, the job, the start gate and every result key are as before.
-- No timeout, setting, cron, queue, cache or table is added or changed; no row is written by this migration; no spend.
-- Replaces: security.cdesc_on_demand_v1 (body: two reads, in place, guarded by the body md5)
-- Retires: the call to security.enrich_unit_costs_v1() and the day-count sequential scan inside security.cdesc_on_demand_v1
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $m$
declare v_src text; v_def text; v_new text; v_n int;
  v_old1 constant text := $o1$  v_used int; v_room int;$o1$;
  v_new1 constant text := $n1$  v_used int; v_made int; v_oldest timestamptz; v_room int;$n1$;
  v_old2 constant text := $o2$  select v_cap - count(*) into v_used from pipeline.field_enrich_items e where e.field = 'description' and e.created_at > now() - interval '1 day'; -- fixed: the cap is a day's$o2$;
  v_new2 constant text := $n2$  -- s1969: the newest primary-key range only (ids rise with time; about 2,000 rows), never a scan of the table. A range that does not reach back a full day leaves no room (fail closed).
  select count(*) filter (where e.field = 'description' and e.created_at > now() - interval '1 day'), min(e.created_at) into v_made, v_oldest
    from pipeline.field_enrich_items e where e.id > (select max(f.id) - 16000 from pipeline.field_enrich_items f); -- fixed: the id range read for the day's count
  v_used := case when v_oldest > now() - interval '1 day' then 0 else v_cap - v_made end; -- fixed: the cap is a day's$n2$;
  v_old3 constant text := $o3$  v_usd := nullif((security.enrich_unit_costs_v1()->>'enrich_usd_per_item')::numeric, 0);$o3$;
  v_new3 constant text := $n3$  -- s1969: the cost of a description item is the average of the newest settled description items, read by primary-key range (not the 30-day all-fields usage scan)
  v_usd := nullif((select round(avg(coalesce(z.cost_usd, 0)), 5) from (select e.cost_usd from pipeline.field_enrich_items e
                    where e.id > (select max(f.id) - 20000 from pipeline.field_enrich_items f) and e.field = 'description' and e.state in ('filled', 'skipped', 'review', 'failed')
                    order by e.id desc limit 500) z), 0); -- fixed: the id range and the number of items averaged$n3$;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure('security.cdesc_on_demand_v1(text,jsonb,integer,uuid)');
  if v_src is null then raise exception 's1969: security.cdesc_on_demand_v1 is missing'; end if;
  if v_src like '%s1969:%' then raise notice 's1969: security.cdesc_on_demand_v1 already carries the bounded reads'; return; end if;
  if md5(v_src) <> '7be9df01f6953e4e81062c09a77bb7c7' then raise exception 's1969: security.cdesc_on_demand_v1 is not the reviewed body (md5 %)', md5(v_src); end if;
  v_def := replace(pg_get_functiondef('security.cdesc_on_demand_v1(text,jsonb,integer,uuid)'::regprocedure), chr(13), '');
  v_n := (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1);
  if v_n <> 1 then raise exception 's1969: declaration found % times, expected once', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2);
  if v_n <> 1 then raise exception 's1969: day count found % times, expected once', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, v_old3, ''))) / length(v_old3);
  if v_n <> 1 then raise exception 's1969: cost estimate found % times, expected once', v_n; end if;
  v_new := replace(replace(replace(v_def, v_old1, v_new1), v_old2, v_new2), v_old3, v_new3);
  execute v_new;
  select p.prosrc into v_src from pg_proc p where p.oid = to_regprocedure('security.cdesc_on_demand_v1(text,jsonb,integer,uuid)');
  if v_src like '%enrich_unit_costs_v1%' or v_src not like '%s1969: the newest primary-key range%' then raise exception 's1969 read-back: the bounded reads are not in place'; end if;
  raise notice 's1969: security.cdesc_on_demand_v1 now reads the cost and the day count by bounded primary-key range (body md5 %)', md5(v_src);
end $m$;
