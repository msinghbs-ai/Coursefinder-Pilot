-- CF-247 s2387 Retention-CheckHistory (COORD-S1 release 686, PRODUCTION-RELEASE-V743 B12 line 1; Platform Admin 1 Jan 2027 16:12, PA-2027-01-01-1612; author lane S2-Build-2).
-- Generic engine: no university, country, address, amount or year.
--   The validator adds one row to pipeline.pilot_write_outcomes at every check, also when nothing changed. This file adds the one route that may take such a repeat off again. THIS FILE TAKES NOTHING OFF.
--   * A repeat is a check that says exactly what the check before it on the same receipt says. Everything is compared (security.check_history_mark_v1: the whole row, a column added later included), except the
--     row's own number, the link to the check before, the time of the check, how long it took and the run it belongs to.
--   * Always kept: the first check of a receipt, every check that differs from the one before, the newest check, every check younger than retention.check_history_keep_days, a check that the field ledger cites,
--     a check that found a page not showing (the reconciler counts those), and every check of a receipt that still waits for a repeat (security.d74_validate_pending_v1 counts them up to its limit).
--   * A kept check whose link names a repeat is linked to the kept check that says the same; the foreign key stays.
--   * security.check_history_trim_v1 takes one batch a call and files one receipt a batch. It needs the Platform Admin's approval by reference and by count, and never goes past that count.
--   * The append-only guard (s1620) stays for every other caller. For this route it tests each row again itself: a row that is no repeat cannot be taken off, nor any word of a kept row changed.
-- The pages that count checks, not receipts (Admission cohort; Served and cost, where a value checked ten times is counted ten times), show lower numbers afterwards.
-- Consumer API: untouched (G3). No job, schedule, catalogue value or reader change. Spend: none.
-- Replaces: security.pilot_write_outcomes_append_only_v1 (md5 923a4cc7)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2387-retention-check-history-contract.spec.mjs; rolled-back database test supabase/tests/s2387_retention_check_history.sql

set local lock_timeout = '10s';  -- fixed: lock wait of this file

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_outcomes_append_only_v1()'::regprocedure)) is distinct from '923a4cc72e87e562aefec06538d64b14' then
    raise exception 'CF-247 s2387: the append-only guard is not the live definition this change reads; nothing changed';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values
  ('pipeline', 'retention.check_history_keep_days', 'Keep every check of a written value for',
   'The validator checks written values again and again. A check younger than this always stays. Of the older ones, only those that repeat the check before them word for word can be taken off, and only on an approved count.',
   'number', to_jsonb(1), 1, 365, 'days', 749, 'CF-247 s2387: Retention-CheckHistory', 'Housekeeping', 'security.check_history_repeats_v1'),
  ('pipeline', 'batch.check_history_receipts', 'Check history: receipts read per batch',
   'One batch of the check history clean-up reads this many receipts and takes off their repeated checks, with one receipt for the batch.',
   'number', to_jsonb(500), 10, 5000, 'receipts', 750, 'CF-247 s2387: Retention-CheckHistory', 'Housekeeping', 'security.check_history_trim_v1')
on conflict do nothing;

-- the link to the check before is searched at every removal
create index pilot_write_outcomes_prior_idx on pipeline.pilot_write_outcomes (prior_outcome_id) where prior_outcome_id is not null;

create function security.check_history_mark_v1(p_row pipeline.pilot_write_outcomes) returns text
language sql stable set search_path to ''
as $function$
  -- what a check says: the whole row without its number, its link, its time, its duration and its run
  select md5((to_jsonb(p_row) - 'id' - 'prior_outcome_id' - 'validated_at' - 'check_ms' - 'latency_ms' - 'run_id')::text)
$function$;

create function security.check_history_repeats_v1(p_receipts bigint[]) returns table (outcome_id bigint, receipt_event_id bigint, same_as_id bigint)
language sql stable security definer set search_path to ''
as $function$
  -- the one rule: the repeats of these receipts, each with the kept check that says the same
  with g as (
    select o.id, o.receipt_event_id rid, o.state, o.reason, o.validated_at, security.check_history_mark_v1(o) mark
      from pipeline.pilot_write_outcomes o where o.receipt_event_id = any (p_receipts)
  ), w as (
    select g.*, lag(g.mark) over (partition by g.rid order by g.id) before_mark, lead(g.id) over (partition by g.rid order by g.id) next_id from g
  ), waits as (  -- its checks are counted up to readback.consumer_retry_max (security.d74_validate_pending_v1)
    select w.rid from w where w.next_id is null and w.state = 'cannot_validate' and (w.reason = 'validator_error' or w.reason in ('consumer_not_showing', 'refresh_not_acknowledged'))
  ), k as (
    select w.id, w.rid, w.next_id is null or w.before_mark is null or w.mark <> w.before_mark
                        or w.validated_at >= now() - make_interval(days => greatest(1, security.pipeline_num_v1('retention.check_history_keep_days', 1)::integer))
                        or w.reason = 'consumer_not_showing'
                        or w.rid in (select x.rid from waits x)
                        or w.id::text in (select l.source_id from pipeline.field_check_ledger l where l.source_kind = 'validator_outcome' and l.source_id is not null) kept
      from w
  ), s as (
    select k.*, max(k.id) filter (where k.kept) over (partition by k.rid order by k.id rows unbounded preceding) same_as from k
  )
  select s.id, s.rid, s.same_as from s where not s.kept order by s.id
$function$;

create or replace function security.pilot_write_outcomes_append_only_v1() returns trigger
language plpgsql set search_path to ''
as $function$
declare v_before pipeline.pilot_write_outcomes%rowtype; v_was pipeline.pilot_write_outcomes%rowtype; v_now pipeline.pilot_write_outcomes%rowtype;
begin
  -- CF-247 s2387: only inside one batch of security.check_history_trim_v1, and each row is tested here again
  if coalesce(current_setting('cf247.check_history_batch', true), '') = pg_current_xact_id()::text then
    if tg_op = 'DELETE' then
      select * into v_before from pipeline.pilot_write_outcomes o where o.receipt_event_id = old.receipt_event_id and o.id < old.id order by o.id desc limit 1;
      if v_before.id is not null and security.check_history_mark_v1(v_before) = security.check_history_mark_v1(old)
         and exists (select 1 from pipeline.pilot_write_outcomes o where o.receipt_event_id = old.receipt_event_id and o.id > old.id) then
        return old;
      end if;
    elsif to_jsonb(new) - 'prior_outcome_id' = to_jsonb(old) - 'prior_outcome_id' and new.prior_outcome_id < old.prior_outcome_id then
      select * into v_was from pipeline.pilot_write_outcomes o where o.id = old.prior_outcome_id;
      select * into v_now from pipeline.pilot_write_outcomes o where o.id = new.prior_outcome_id;
      if v_now.receipt_event_id = v_was.receipt_event_id and security.check_history_mark_v1(v_now) = security.check_history_mark_v1(v_was) then
        return new;
      end if;
    end if;
  end if;
  raise exception 'pipeline.pilot_write_outcomes is append-only (CF-247 s1620): a new validation adds a row';
end $function$;

create function security.check_history_trim_v1(p_approved_rows bigint, p_approval text) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare
  v_ref text := btrim(coalesce(p_approval, '')); v_n integer := greatest(1, security.pipeline_num_v1('batch.check_history_receipts', 500)::integer);
  v_done bigint; v_after bigint; v_receipts bigint[]; v_ids bigint[]; v_same bigint[]; v_taken bigint; v_linked bigint; v_digest text; v_event bigint; v_newest_before text; v_newest_after text;
begin
  if coalesce(p_approved_rows, 0) < 1 or length(v_ref) < 8 then  -- fixed: a reference of a few words
    raise exception 'INVALID_INPUT: give the approved number of rows and the reference of the approval' using errcode = '22023';
  end if;
  -- not beside a validator run: the key the run itself holds
  if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then  -- fixed: the validator run lock key
    return jsonb_build_object('state', 'validator_running', 'rows', 0);
  end if;
  -- where this approval stands, from its own receipts
  select coalesce(sum((e.detail->>'rows')::bigint), 0), coalesce(max((e.detail->>'last_receipt')::bigint), 0) into v_done, v_after
    from pipeline.admin_control_events e where e.area = 'retention' and e.action = 'check_history_trim' and e.target = v_ref;
  loop
    select array_agg(x.rid order by x.rid) into v_receipts
      from (select distinct o.receipt_event_id rid from pipeline.pilot_write_outcomes o where o.receipt_event_id > v_after order by 1 limit v_n) x;
    if v_receipts is null then return jsonb_build_object('state', 'finished', 'rows', 0, 'rows_total', v_done, 'approved', p_approved_rows); end if;
    select array_agg(r.outcome_id order by r.outcome_id), array_agg(r.same_as_id order by r.outcome_id) into v_ids, v_same from security.check_history_repeats_v1(v_receipts) r;
    v_after := v_receipts[cardinality(v_receipts)];
    exit when v_ids is not null;
  end loop;
  if v_done + cardinality(v_ids) > p_approved_rows then
    return jsonb_build_object('state', 'approved_count_reached', 'rows', 0, 'rows_total', v_done, 'next_batch', cardinality(v_ids), 'approved', p_approved_rows);
  end if;

  select md5(string_agg(z.t, '|' order by z.rid)) into v_newest_before from (
    select distinct on (o.receipt_event_id) o.receipt_event_id rid, o.id::text || security.check_history_mark_v1(o) t from pipeline.pilot_write_outcomes o
     where o.receipt_event_id = any (v_receipts) order by o.receipt_event_id, o.id desc) z;
  select md5(string_agg(i::text, ',' order by i)) into v_digest from unnest(v_ids) i;
  perform set_config('cf247.check_history_batch', pg_current_xact_id()::text, true);
  update pipeline.pilot_write_outcomes o set prior_outcome_id = m.same_as
    from unnest(v_ids, v_same) m(gone, same_as) where o.prior_outcome_id = m.gone and not (o.id = any (v_ids));
  get diagnostics v_linked = row_count;
  delete from pipeline.pilot_write_outcomes o where o.id = any (v_ids);
  get diagnostics v_taken = row_count;
  perform set_config('cf247.check_history_batch', '', true);
  select md5(string_agg(z.t, '|' order by z.rid)) into v_newest_after from (
    select distinct on (o.receipt_event_id) o.receipt_event_id rid, o.id::text || security.check_history_mark_v1(o) t from pipeline.pilot_write_outcomes o
     where o.receipt_event_id = any (v_receipts) order by o.receipt_event_id, o.id desc) z;
  if v_taken <> cardinality(v_ids) or v_newest_after is distinct from v_newest_before then
    raise exception 'check_history_trim: % of % rows taken, newest checks unchanged: %; the batch is undone', v_taken, cardinality(v_ids), v_newest_after is not distinct from v_newest_before;
  end if;

  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('retention', 'check_history_trim', v_ref,
          jsonb_build_object('table', 'pipeline.pilot_write_outcomes', 'rows', v_taken, 'rows_total', v_done + v_taken, 'approved', p_approved_rows, 'links_moved', v_linked,
                             'first_receipt', v_receipts[1], 'last_receipt', v_after, 'receipts', cardinality(v_receipts), 'first_id', v_ids[1], 'last_id', v_ids[cardinality(v_ids)], 'ids_md5', v_digest,
                             'keep_days', security.pipeline_num_v1('retention.check_history_keep_days', 1), 'way_back', 'the database backup of the night before', 'by', 'CF-247 s2387 Retention-CheckHistory'), auth.uid())
  returning id into v_event;
  return jsonb_build_object('state', 'batch_done', 'rows', v_taken, 'rows_total', v_done + v_taken, 'approved', p_approved_rows, 'links_moved', v_linked, 'last_receipt', v_after, 'receipt', v_event);
end $function$;

comment on function security.check_history_repeats_v1(bigint[]) is 'CF-247 s2387: the checks of these receipts that only repeat the check before them and may be taken off, each with the kept check that says the same. Reads only.';
comment on function security.check_history_trim_v1(bigint, text) is 'CF-247 s2387: takes off one batch of repeated checks under a named approval and its count, with one receipt (admin_control_events, retention / check_history_trim). Call again until it answers finished.';
comment on table pipeline.pilot_write_outcomes is 'CF-247 s1620 (C58): validator outcomes for pilot write receipts (pipeline.admin_control_events, contract pilot_write_v1), append-only: one row per validation; the latest row per receipt is its current outcome (pipeline.pilot_write_outcomes_latest_v1). missing lists what a cannot_validate lacked; checks holds each C58 check; latency_ms is receipt to outcome, check_ms the validation itself. A receipt with no row here has not been validated; it is never an outcome. Since s2387 an older check that only repeats the one before it may be taken off, by security.check_history_trim_v1 alone.';

revoke all on function security.check_history_mark_v1(pipeline.pilot_write_outcomes), security.check_history_repeats_v1(bigint[]), security.check_history_trim_v1(bigint, text) from public, anon, authenticated, service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.check_history_trim_v1', 'Operations', 'Retention', 'Takes off repeated validator checks, a batch at a time, under an approved count', 'active', '{}', 's2387', 'On demand only; no job')
on conflict do nothing;

do $post$
begin
  if exists (select 1 from unnest(array['anon', 'authenticated']) r where has_function_privilege(r, 'security.check_history_trim_v1(bigint,text)', 'execute'))
     or has_function_privilege('service_role', 'security.check_history_trim_v1(bigint,text)', 'execute') then raise exception 'CF-247 s2387 read-back: the clean-up can be called by more than the owner'; end if;
  if exists (select 1 from pipeline.admin_control_events e where e.area = 'retention' and e.action = 'check_history_trim') then raise exception 'CF-247 s2387 read-back: a clean-up has a receipt already'; end if;
end $post$;
