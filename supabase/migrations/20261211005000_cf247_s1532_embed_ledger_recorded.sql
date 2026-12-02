-- CF-247 s1532 (S1-Build; SS-Programme-Control S1 addendum, 2 Dec 2026 10:33 AEDT, P1 IQ-00676).
-- Mode portal_search_embed answers {batches, recorded, failed, ...} with no "items" key. security.worker_call_work_v1 counts only the keys
-- providers, items, rows, found, read, searched, pages, picked, discover, applied, done and checked, so every embedding call counted 0 items:
-- the ledger row said idle (the 04:27:34 AEDT call recorded 2 embeddings, failed 0, items 0, idle), and further calls were folded into that
-- idle row (worker_idle_collapse_v1), losing their counts. In 30 days 175 rows held 18,597 recorded embeddings and every one said 0 items.
-- 1. security.worker_call_work_v1 also counts a numeric "recorded" when the reply has no "items" key (a reply that carries both counts its
--    items once, as before). portal_search_embed is the only mode whose ledger detail holds a numeric recorded with no items (30-day read).
-- 2. Those portal_search_embed rows are recounted from their own detail (items = recorded, ok = recorded - failed) and their outcome and lane
--    outcome recomputed by the same functions svc_worker_report_v1 uses. Counts folded into an idle row by later calls were not kept and stay lost.
-- G1: no new job. G2: no operational value added. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: security.worker_call_work_v1 (md5 79078cbb21c0a4ee55000218ade6d2a3): a numeric recorded counts as work when there is no items key.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

create temp table s1532_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from pipeline.mode_outcome_ledger where mode = 'portal_search_embed' and items = 0 and jsonb_typeof(detail->'recorded') = 'number'
                                                          and (detail->>'recorded')::numeric > 0) wrong_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.worker_call_work_v1(text)'::regprocedure)) <> '79078cbb21c0a4ee55000218ade6d2a3' then
    raise exception 'pre-check: security.worker_call_work_v1 is not the definition read on 2 Dec 2026';
  end if;
end $pre$;

CREATE OR REPLACE FUNCTION security.worker_call_work_v1(p_content text)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare j jsonb;
begin
  begin j := p_content::jsonb; exception when others then return null; end;
  if jsonb_typeof(j) <> 'object' then return null; end if;
  return (select coalesce(sum(case when jsonb_typeof(v) = 'number' then (v #>> '{}')::numeric when jsonb_typeof(v) = 'array' then jsonb_array_length(v) else 0 end), 0)
            from jsonb_each(j) e(k, v) where k in ('providers', 'items', 'rows', 'found', 'read', 'searched', 'pages', 'picked', 'discover', 'applied', 'done', 'checked'))
         + coalesce(case when jsonb_typeof(j->'candidates'->'items') = 'number' then (j->'candidates'->>'items')::numeric end, 0)  -- s1518: scholarship_discover candidate reads
         + coalesce(case when not (j ? 'items') and jsonb_typeof(j->'recorded') = 'number' then (j->>'recorded')::numeric end, 0);  -- s1532: portal_search_embed
end $function$;

-- 2. recount the portal_search_embed rows from their own detail
update pipeline.mode_outcome_ledger l
   set items = (l.detail->>'recorded')::numeric::int,
       ok = greatest(0, (l.detail->>'recorded')::numeric::int - coalesce(l.failed, 0))
 where l.mode = 'portal_search_embed' and l.items = 0 and jsonb_typeof(l.detail->'recorded') = 'number' and (l.detail->>'recorded')::numeric > 0;

update pipeline.mode_outcome_ledger l
   set outcome = security.worker_call_outcome_v1(coalesce(l.status, 200), l.detail || jsonb_build_object('ok', true, 'mode', l.mode), l.items, l.ok, l.failed)
 where l.mode = 'portal_search_embed' and l.items > 0 and l.outcome in ('idle', 'zero_work_error') and jsonb_typeof(l.detail->'recorded') = 'number';

update pipeline.mode_outcome_ledger l
   set lane_outcome = x.o[1], hold_reason = x.o[2]
  from (select y.id, security.worker_lane_outcome_v1(y.mode, y.outcome, y.detail || jsonb_build_object('ok', true, 'mode', y.mode)) o
          from pipeline.mode_outcome_ledger y
         where y.mode = 'portal_search_embed' and y.items > 0 and jsonb_typeof(y.detail->'recorded') = 'number' and y.lane_outcome = 'idle') x
 where l.id = x.id;

do $post$
declare v jsonb := security.consumer_api_check_v1(); b record; v_left int; v_idle int;
begin
  select * into b from s1532_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then raise exception 'post-check: consumer API changed: %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: cron rows changed'; end if;
  if security.worker_call_work_v1('{"batches":1,"recorded":4,"failed":0,"stop":"queue empty"}') <> 4 then raise exception 'post-check: recorded not counted'; end if;
  if security.worker_call_work_v1('{"items":3,"recorded":3}') <> 3 then raise exception 'post-check: items and recorded counted twice'; end if;
  if security.worker_call_work_v1('{"recorded":{"recorded":2}}') <> 0 then raise exception 'post-check: an object recorded counted'; end if;
  select count(*) into v_left from pipeline.mode_outcome_ledger where mode = 'portal_search_embed' and items = 0 and jsonb_typeof(detail->'recorded') = 'number' and (detail->>'recorded')::numeric > 0;
  if v_left > 0 then raise exception 'post-check: % embed rows still count 0 items', v_left; end if;
  select count(*) into v_idle from pipeline.mode_outcome_ledger where mode = 'portal_search_embed' and items > 0 and outcome = 'idle';
  if v_idle > 0 then raise exception 'post-check: % embed rows with work still idle', v_idle; end if;
  raise notice 's1532: % embed ledger rows recounted', b.wrong_rows;
end $post$;
