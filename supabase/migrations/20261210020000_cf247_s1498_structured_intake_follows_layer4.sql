-- CF-247 s1498 (1 Dec 2026, S1-Build single engineering channel; Platform Admin 09:15 AEDT item 2: "Sync Gordon's intake status to match its existing approval").
-- Found: a governed intake item (pipeline.structured_intake_items) is written once, by security.structured_intake_record_v1, and stays "proposed" after
-- the Layer 4 decision on its review item. Gordon 112035B (intake 21e6fb4e, Layer 4 4704ab20 approved 29 Nov 00:48 UTC) still reads "proposed".
-- Change: when a Layer 4 item a governed intake item waits on is decided, the intake item follows it: approved or edited and approved -> admitted,
-- rejected -> rejected, with the decision and its time in status_reason. Only items still "proposed" move; nothing else is written. The items
-- already decided are brought in line once (today: Gordon only). Nothing is admitted, published or withdrawn by this change: the Layer 4 decision
-- and its own triggers already did that; this records it on the intake item.
-- G1: no job. G2: no value. G3: no consumer object (checked). Locks and cron unchanged. No spend.
-- Replaces: nothing
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the trigger

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
end $g$;

create temp table s1498_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
       (select count(*) from pipeline.structured_intake_items si join pipeline.layer4_review_items l on l.id = si.review_item_id
         where si.status = 'proposed' and l.status in ('approved', 'edited_approved', 'rejected')) to_move,
       (select count(*) from pipeline.structured_intake_items) items;

create or replace function security.structured_intake_follow_layer4_v1(p_review_item uuid) returns integer
language plpgsql security definer set search_path = '' as $function$
declare v_n integer;
begin
  update pipeline.structured_intake_items si
     set status = case when l.status in ('approved', 'edited_approved') then 'admitted' else 'rejected' end,
         status_reason = left('LAYER4: ' || l.status || ' ' || to_char(coalesce(l.decided_at, now()) at time zone 'Australia/Melbourne', 'DD Mon YYYY HH24:MI') || ' (Melbourne)'
                              || coalesce('; was: ' || si.status_reason, ''), 400),  -- fixed: the reason column's own width
         updated_at = now()
    from pipeline.layer4_review_items l
   where l.id = p_review_item and si.review_item_id = l.id and si.status = 'proposed'
     and l.status in ('approved', 'edited_approved', 'rejected');
  get diagnostics v_n = row_count;
  return v_n;
end $function$;
comment on function security.structured_intake_follow_layer4_v1(uuid) is 'CF-247 s1498: a governed intake item still proposed follows the Layer 4 decision on its review item (approved or edited and approved -> admitted, rejected -> rejected); writes nothing else.';
revoke all on function security.structured_intake_follow_layer4_v1(uuid) from public, anon, authenticated;

create or replace function security.structured_intake_follow_layer4_trg_v1() returns trigger
language plpgsql security definer set search_path = '' as $function$
begin
  perform security.structured_intake_follow_layer4_v1(new.id);
  return null;
end $function$;
comment on function security.structured_intake_follow_layer4_trg_v1() is 'CF-247 s1498: trigger of pipeline.layer4_review_items: a decided item brings the governed intake items waiting on it in line.';
revoke all on function security.structured_intake_follow_layer4_trg_v1() from public, anon, authenticated;

create trigger layer4_review_items_structured_intake after update of status on pipeline.layer4_review_items
  for each row when (old.status = 'pending' and new.status in ('approved', 'edited_approved', 'rejected'))
  execute function security.structured_intake_follow_layer4_trg_v1();

-- the items already decided (Gordon 112035B today)
select security.structured_intake_follow_layer4_v1(l.id)
  from pipeline.layer4_review_items l
 where exists (select 1 from pipeline.structured_intake_items si where si.review_item_id = l.id and si.status = 'proposed')
   and l.status in ('approved', 'edited_approved', 'rejected');

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1498_before;
  if exists (select 1 from pipeline.structured_intake_items si join pipeline.layer4_review_items l on l.id = si.review_item_id
              where si.status = 'proposed' and l.status in ('approved', 'edited_approved', 'rejected')) then
    raise exception 'post-check: a decided item is still proposed';
  end if;
  if (select count(*) from pipeline.structured_intake_items) <> b.items then raise exception 'post-check: intake items added or removed'; end if;
  if (select count(*) from pipeline.structured_intake_items where status_reason like 'LAYER4: %') < b.to_move then raise exception 'post-check: fewer items moved than were decided'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  raise notice 'CF-247 s1498: % decided intake item(s) brought in line; the trigger keeps the rest in line', b.to_move;
end $post$;
