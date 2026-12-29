-- CF-247 s2250 Validator-OnDemandReceipts, part 2 of 2: the source and the evidence sha256 are on the receipt when it is written (COORD-S1 releases
-- 397 §1 and 424 §1; author lane S1-Build-2; S1-Build numbers, merges and deploys, after part 1).
-- One step in front of the receipt table instead of the same lines in each of the on-demand writers: starts (fill, replace, re-proof, insert, month only),
-- withdrawals by a read, corrections and reversals, fee slot replacements, links, page re-finds and descriptions all insert their receipt there, and
-- so does any writer added later. No writer's body changes, so nothing here collides with the open drafts on those writers.
--   What it adds, and only where the receipt left it out: evidence.id, evidence.sha256, source_id and receipt_completed (the parts and where they
--   came from), by security.pilot_write_receipt_complete_v1 with no written time: the sha256 of the newest signed read of the copy, else the evidence
--   row's own at that moment. Nothing a writer wrote is changed, and "after" is left as the writer wrote it.
--   A receipt with nothing missing, with no course, or of another contract is stored exactly as before. An error in the step never stops a write.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2250-validator-ondemand-receipts-contract.spec.mjs; rolled-back database test supabase/tests/s2250_receipt_completed_at_write.sql
set local lock_timeout = '3s';  -- fixed: the trigger needs a short lock on the receipt table; a busy table stops the migration, not the writers

do $pre$
begin
  if to_regprocedure('security.pilot_write_receipt_complete_v1(jsonb,timestamptz)') is null then raise exception 's2250 part 2 pre-flight: part 1 is not in place'; end if;
end $pre$;

create or replace function security.pilot_write_receipt_complete_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare d jsonb;
begin
  if coalesce(new.detail->'evidence'->>'sha256', '') <> '' and coalesce(new.detail->>'source_id', new.detail->'after'->>'source_id', '') <> '' then return new; end if;
  d := security.pilot_write_receipt_complete_v1(new.detail, null);
  if d->'receipt_completed' ?| array['sha256', 'source'] then
    new.detail := new.detail
      || case when d->'receipt_completed' ? 'sha256' then jsonb_build_object('evidence', d->'evidence') else '{}'::jsonb end
      || case when d->'receipt_completed' ? 'source' then jsonb_build_object('source_id', d->'source_id') else '{}'::jsonb end
      || jsonb_build_object('receipt_completed', (d->'receipt_completed') - 'after' - 'url');
  end if;
  return new;
exception when others then
  return new;  -- fixed: completing a receipt never stops the write it records; the validator reads what is missing later
end $function$;
comment on function security.pilot_write_receipt_complete_tg_v1() is
  'CF-247 s2250: puts the source and the evidence sha256 on a pilot_write_v1 receipt that left them out, as it is written.';
revoke all on function security.pilot_write_receipt_complete_tg_v1() from public, anon, authenticated, service_role;

create trigger pilot_write_receipt_complete before insert on pipeline.admin_control_events
  for each row when (new.detail->>'contract' = 'pilot_write_v1' and new.detail ? 'course_id')
  execute function security.pilot_write_receipt_complete_tg_v1();

do $post$
begin
  if not exists (select 1 from pg_trigger g where g.tgrelid = 'pipeline.admin_control_events'::regclass and g.tgname = 'pilot_write_receipt_complete' and g.tgenabled = 'O') then
    raise exception 's2250 part 2 read-back: the trigger is not in place'; end if;
end $post$;
