-- CF-247 s1538 (S1-Build, 2 Dec 2026; Platform Admin prompt 20:12 AEDT "Intakes & Fees Gap Closure, Live Retirement Audit & Governance Sync";
-- basis admin docs/platform/2026-12-02-intakes-fees-ondemand-workflow-review.md). Platform Admin answers 20:30 AEDT: fold fee-reader and
-- fid-det-sweep with an immediate cutover (no 24-hour shadow for these two); back end now, the Enrich fields screen after a mock-up is accepted.
-- Nothing here admits, approves, withdraws or deletes a fee or an intake; no AI, no Firecrawl.
--
-- Read-only live audit (2 Dec 2026 20:15 to 20:35 AEDT), recorded in the admin release entry:
--   * calendar-reread: cron row off, component register 'active' (drift). fee-reader and fid-det-sweep: every minute, 1,440 runs a day each.
--   * provider-calendar-defaults, provider-calendar-intakes, lean-qualify: cron rows off, no run, register 'retiring'.
--   * Retiring functions: security.intake_dates_plan_v1, security.intake_dates_plan_v2, public.svc_calendar_reread_next,
--     security.calendar_default_intakes_apply_v1 and security.semester_intake_apply_v1 have no caller in the database, any active cron job,
--     any lane or the repository. public.svc_calendar_reread_record is NOT unused: public.svc_calendar_reread_record_v2 calls it. It is kept and
--     its register row is corrected to active.
--   * Intake year model: catalogue.course_intakes holds one row per dated offering (intake_year, start_date); identity is
--     (course_id, source_id, source_intake_key); security.intake_dates_apply_v1 fills a year or a date only where it is empty and never
--     overwrites one; changes are kept in pipeline.course_intake_date_events. A new year's date is therefore a new dated row and the earlier
--     year stays as history (review decision 3, option A, is the model already in place).
--
-- 1. Fees in the completeness ledger (s1533): pipeline.mdg_field_bits gains fees (amount, currency, basis). The scope key is course x fee year x
--    audience x currency x basis (null where unknown; no currency is assumed). Capture trigger course_fees_mdg_capture marks the old and the
--    new grain dirty on every change; the backfill writes one row per active grain and one "missing" row for an active course with no active
--    international fee. Fee admission rules stay the fee writers' own (no AER threshold is used anywhere here).
-- 2. Fence (s1533 work_resource_claims): trigger mdg_write_fence on catalogue.course_intakes and catalogue.course_fees. A writer that holds the
--    claim for 'course:<id>:intakes' or 'course:<id>:fees' (security.mdg_fence_claim_many_v1 presents it to the transaction) writes; a stale
--    or superseded claim raises STALE_CLAIM; any other writer is not written while another owner holds a live claim, exactly as a manual lock
--    is not written (the writers already report "not written (held or locked)"), and the skip is recorded in pipeline.mdg_fence_events.
--    The governed Run now of intake-dates-apply (security.job_run_now_v1) now claims each cohort course first, leaves out (and reports) a
--    course another run holds, and settles its claims after the run. Lane mdg-reaper runs the s1533 reaper slice every minute (bounded batch,
--    SKIP LOCKED; it reports its database time against mdg.reaper_budget_ms, 10).
-- 3. Re-queue a reason group (back end for Layer 2/3 > Enrich fields; the screen follows the mock-up): public.admin_enrich_requeue_v1
--    ('targets' | 'groups' | 'preview' | 'requeue') for intake dates and fees.
--    * Intake dates (pipeline.course_intake_dates by failure class): the planner already looks again when an input changes; a re-queue is
--      only for a reader or rule change its inputs do not show, so it needs the change's time and reference, and takes only items last
--      planned before it. Hard holds (requeue.intake_dates_hard_holds), manual locks, Layer 4 pending items and providers with a course start
--      rule waiting (pipeline.intake_offering_proposals) are never re-queued; each is counted with its reason and the start-rule link.
--    * Fees: AI fee reads that failed for a technical reason (HTTP, time budget, no answer) may be read again, only when
--      security.enrich_requeue_spend_check_v1 allows it: the AI route and credit floor (security.ai_use_refusal_v1), a fresh balance
--      (openrouter.balance_max_age_minutes) and today's actual + open on-demand reservations + proposed <= budgets.ai_daily_ceiling_usd.
--      Deterministic fee reads are not re-queued: they are read again when the reader version or the page changes.
-- 4. Retirement wave 1: fee-reader and fid-det-sweep become lanes on the existing coverage-lane dispatcher (their cron command byte for byte)
--    and their cron rows are switched off (-2 active cron; 0 new). calendar-reread's register row is set to retiring (its cron row is already
--    off). public.svc_calendar_reread_next starts its 14-day hold. The drops and the cron and catalogue rows of the switched-off jobs go to the
--    Platform Admin as a paste file (nothing is dropped or deleted here).
-- G3 75/48 untouched; manual locks read, never changed.
-- Replaces: security.job_run_now_v1 (claims for intake-dates-apply); the fee-reader and fid-det-sweep cron triggers (now lanes).
-- Retires: the calendar-reread cron row (retiring); public.svc_calendar_reread_next (14-day hold).
set local lock_timeout = '5s';  -- fixed: lock wait for the additive DDL

do $$
begin
  if md5(pg_get_functiondef('security.job_run_now_v1(text,text,jsonb,uuid)'::regprocedure)) <> '7376b793ba9b55db4f5c8b077c95c25e' then
    raise exception 's1538: security.job_run_now_v1 differs from the definition this change edits (md5 %)', md5(pg_get_functiondef('security.job_run_now_v1(text,text,jsonb,uuid)'::regprocedure));
  end if;
  if (select command from cron.job where jobname = 'fee-reader') is distinct from 'select security.fee_reader_tick_v1() where security.quiet_hours_open_v1(''fee-reader'')'
     or (select command from cron.job where jobname = 'fid-det-sweep') is distinct from 'select security.fid_det_tick_v1()' then
    raise exception 's1538: a cron command to fold differs from the one read on 2 Dec 2026';
  end if;
end $$;

create or replace function pg_temp.s1538_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1538: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

-- 0. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'requeue.intake_dates_hard_holds', 'Re-queue: intake date reasons never re-queued',
   'Failure classes of pipeline.course_intake_dates a re-queue never takes: they need a person, a policy or the calendar year, not the same rules again.',
   'list', '["course_identity_unresolved", "wrong_institution_or_campus", "course_level_exception", "admission_held", "waiting_for_next_academic_year", "academic_year_unproven"]'::jsonb,
   null, null, 'failure classes', 3410, 'Job sizes', 'security.enrich_requeue_v1', 'CF-247 s1538 (intakes and fees review, failure playbook 10 and 12)'),
  ('pipeline', 'requeue.max_items', 'Re-queue: most items a re-queue takes',
   'The largest reason group one re-queue sends back; a bigger group is re-queued in parts.',
   'number', to_jsonb(2000), 1, 20000, 'items', 3411, 'Job sizes', 'security.enrich_requeue_v1', 'CF-247 s1538'),
  ('pipeline', 'mdg.reaper_budget_ms', 'Work fence: reaper time budget',
   'The database time one reaper slice should take; a slice over it is reported in its lane run.',
   'number', to_jsonb(10), 1, 1000, 'ms', 3412, 'Job sizes', 'security.mdg_reap_tick_v1', 'CF-247 s1538 (s1533 contract C13: 10 ms statement budget)')
on conflict (toolset_key, key) do nothing;

-- 1. fees in the completeness ledger
insert into pipeline.mdg_field_bits (domain, field, bit) values ('fees', 'amount', 0), ('fees', 'currency', 1), ('fees', 'basis', 2) on conflict do nothing;

create or replace function security.mdg_fee_scope_v1(p_audience text, p_year integer, p_currency text, p_basis text)
returns jsonb language sql immutable set search_path = '' as $function$
  select jsonb_build_object('v', 1, 'audience', p_audience, 'fee_year', p_year, 'currency', p_currency, 'basis', p_basis);
$function$;

create or replace function security.mdg_fees_capture_trg_v1()
returns trigger language plpgsql security definer set search_path = '' as $function$
declare v_country uuid; v_course uuid := coalesce(new.course_id, old.course_id);
begin
  select p.country_id into v_country from catalogue.courses c join catalogue.providers p on p.id = c.provider_id where c.id = v_course;
  if tg_op in ('INSERT', 'UPDATE') then
    perform security.mdg_completeness_mark_v1('course', new.course_id, 'fees', security.mdg_fee_scope_v1(new.audience, new.fee_year, new.currency_code::text, new.basis),
                                              v_country, 7, 7, 'course_fees:' || tg_op || ':' || new.id::text);
  end if;
  if tg_op = 'DELETE' or (tg_op = 'UPDATE' and (old.course_id, old.audience, old.fee_year, old.currency_code, old.basis)
                                               is distinct from (new.course_id, new.audience, new.fee_year, new.currency_code, new.basis)) then
    perform security.mdg_completeness_mark_v1('course', old.course_id, 'fees', security.mdg_fee_scope_v1(old.audience, old.fee_year, old.currency_code::text, old.basis),
                                              v_country, 7, 7, 'course_fees:' || tg_op || ':' || old.id::text);
  end if;
  return null;
end $function$;
create or replace trigger course_fees_mdg_capture after insert or update or delete on catalogue.course_fees
  for each row execute function security.mdg_fees_capture_trg_v1();

insert into pipeline.entity_completeness (entity_type, entity_id, domain, scope_key, scope_payload, country_id, target_mask, applicability_known_mask, applicable_mask,
                                          verified_mask, fresh_mask, dirty_mask, ready_mask, locked_mask, revision, last_evaluated_revision, next_evaluate_at, next_freshness_at, provenance_ref)
select 'course', g.course_id, 'fees', security.mdg_scope_key_v1(g.scope), g.scope, g.country_id, 7, 7, 7, g.vm, g.vm, 0,
       case when g.locked then 0 else 7 & ~g.vm end, case when g.locked then 7 else 0 end, 1, 1,
       case when g.locked or g.vm = 7 then null else now() end,
       case when g.vm > 0 then now() + interval '30 days' end,  -- fixed: the 30-day source obligation (design section 6), as for intakes
       'backfill:s1538'
  from (
    select f.course_id, p.country_id, security.mdg_fee_scope_v1(f.audience, f.fee_year, f.currency_code::text, f.basis) scope,
           (case when bool_and(f.amount is not null) then 1 else 0 end) | (case when bool_and(f.currency_code is not null) then 2 else 0 end)
             | (case when bool_and(nullif(btrim(f.basis), '') is not null) then 4 else 0 end) vm,
           exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = f.course_id and m.field in ('tuition', 'all')) locked
      from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active' join catalogue.providers p on p.id = c.provider_id
     where f.status = 'active'
     group by f.course_id, p.country_id, f.audience, f.fee_year, f.currency_code, f.basis
    union all
    select c.id, p.country_id, security.mdg_fee_scope_v1('international', null, null, null), 0,
           exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id and m.field in ('tuition', 'all'))
      from catalogue.courses c join catalogue.providers p on p.id = c.provider_id
     where c.lifecycle_status = 'active'
       and not exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.audience = 'international')) g
on conflict do nothing;  -- a row the capture trigger already wrote is newer and is kept

-- 2. the fence on intake and fee writes
create table if not exists pipeline.mdg_fence_events (
  id bigserial primary key,
  at timestamptz not null default now(),
  resource_key text not null,
  event text not null check (event in ('fenced', 'stale_claim')),
  holder_owner text,
  holder_generation bigint,
  presented jsonb,
  table_name text,
  op text);
comment on table pipeline.mdg_fence_events is 'CF-247 s1538: writes to catalogue.course_intakes or catalogue.course_fees refused by the work fence: fenced (another owner held a live claim; not written, like a manual lock) or stale_claim (the writer''s own claim was superseded or expired; raised).';
create index if not exists mdg_fence_events_at_idx on pipeline.mdg_fence_events (at desc);

create or replace function security.mdg_fence_key_v1(p_course uuid, p_domain text)
returns text language sql immutable set search_path = '' as $function$ select 'course:' || p_course::text || ':' || p_domain $function$;

create or replace function security.mdg_write_fence_trg_v1()
returns trigger language plpgsql security definer set search_path = '' as $function$
-- s1538: one owner writes a course's intakes or fees at a time (s1533 generation fence)
declare v_course uuid := coalesce(new.course_id, old.course_id);
        v_key text := security.mdg_fence_key_v1(v_course, case tg_table_name when 'course_intakes' then 'intakes' else 'fees' end);
        v_claims jsonb := nullif(current_setting('mdg.claims', true), '')::jsonb; v_mine jsonb; r pipeline.work_resource_claims%rowtype;
begin
  v_mine := v_claims -> v_key;
  select * into r from pipeline.work_resource_claims x where x.resource_key = v_key;
  if v_mine is not null then
    if r.resource_key is null or r.state <> 'active' or r.claim_id::text is distinct from v_mine->>'claim_id'
       or r.generation <> (v_mine->>'generation')::bigint or r.lease_until <= clock_timestamp() then
      insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
      values (v_key, 'stale_claim', r.owner, r.generation, v_mine, tg_table_name, tg_op);
      raise exception 'STALE_CLAIM: % (generation %, held now at %)', v_key, v_mine->>'generation', r.generation using errcode = 'P0001';
    end if;
  elsif r.resource_key is not null and r.state = 'active' and r.lease_until > clock_timestamp() then
    insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
    values (v_key, 'fenced', r.owner, r.generation, null, tg_table_name, tg_op);
    return null;  -- not written while another owner holds it, as for a manual lock
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $function$;
create or replace trigger mdg_write_fence before insert or update or delete on catalogue.course_intakes
  for each row execute function security.mdg_write_fence_trg_v1();
create or replace trigger mdg_write_fence before insert or update or delete on catalogue.course_fees
  for each row execute function security.mdg_write_fence_trg_v1();

create or replace function security.mdg_fence_claim_many_v1(p_courses uuid[], p_domain text, p_owner text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
-- s1538: claims each course's resource for one owner and presents the claims to this transaction; a course held by another owner is left out
declare c uuid; v_key text; v_r jsonb; v_claimed jsonb := '[]'::jsonb; v_held jsonb := '[]'::jsonb; v_claims jsonb := coalesce(nullif(current_setting('mdg.claims', true), '')::jsonb, '{}'::jsonb);
begin
  if p_domain not in ('intakes', 'fees') then raise exception 'INVALID_INPUT: domain is intakes or fees' using errcode = '22023'; end if;
  foreach c in array coalesce(p_courses, '{}'::uuid[]) loop
    v_key := security.mdg_fence_key_v1(c, p_domain);
    v_r := security.mdg_resource_claim_v1(v_key, 'canonical_field', p_owner, null, null, 'on_demand', null);
    if coalesce((v_r->>'claimed')::boolean, false) then
      v_claims := v_claims || jsonb_build_object(v_key, jsonb_build_object('claim_id', v_r->>'claim_id', 'generation', (v_r->>'generation')::bigint));
      v_claimed := v_claimed || to_jsonb(c);
    else
      v_held := v_held || jsonb_build_object('course_id', c, 'reason', v_r->>'reason');
    end if;
  end loop;
  perform set_config('mdg.claims', v_claims::text, true);
  return jsonb_build_object('domain', p_domain, 'owner', p_owner, 'claimed', v_claimed, 'held', v_held, 'claims', v_claims);
end $function$;

create or replace function security.mdg_fence_release_v1(p_fence jsonb, p_outcome text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare k text; v_n int := 0; v_stale int := 0; v_r jsonb; v_claims jsonb := coalesce(nullif(current_setting('mdg.claims', true), '')::jsonb, '{}'::jsonb);
begin
  for k in select jsonb_object_keys(coalesce(p_fence->'claims', '{}'::jsonb)) loop
    v_r := security.mdg_resource_settle_v1(k, (p_fence->'claims'->k->>'claim_id')::uuid, (p_fence->'claims'->k->>'generation')::bigint, p_outcome, true);
    if coalesce((v_r->>'ok')::boolean, false) then v_n := v_n + 1; else v_stale := v_stale + 1; end if;
    v_claims := v_claims - k;
  end loop;
  perform set_config('mdg.claims', v_claims::text, true);
  return jsonb_build_object('settled', v_n, 'stale', v_stale);
end $function$;

create or replace function security.mdg_reap_tick_v1()
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare v_t timestamptz := clock_timestamp(); v_n int; v_ms numeric;
begin
  v_n := security.mdg_reap_slice_v1(null);
  v_ms := round(extract(epoch from clock_timestamp() - v_t) * 1000, 3);
  return jsonb_build_object('reaped', v_n, 'db_ms', v_ms, 'over_budget', v_ms > security.pipeline_num_v1('mdg.reaper_budget_ms', 10));
end $function$;

-- the governed Run now of intake-dates-apply holds the fence of each cohort course while it writes
do $$
declare d text := pg_get_functiondef('security.job_run_now_v1(text,text,jsonb,uuid)'::regprocedure);
begin
  execute pg_temp.s1538_edit(d, array[
$o1$        v_err text; v_title text;
begin$o1$,
$o2$  begin
    v_res := security.intake_dates_apply_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int, v_ids);
  exception when others then
    get stacked diagnostics v_err = message_text;
  end;$o2$,
$o3$'by_outcome', v_by, 'vendor_calls', v_calls,$o3$
  ], array[
$n1$        v_err text; v_title text; v_fence jsonb; v_rel jsonb;
begin$n1$,
$n2$  -- s1538: the run holds the work fence of each cohort course's intakes while it writes; a course another run holds is left out and reported
  v_fence := security.mdg_fence_claim_many_v1(v_ids, 'intakes', 'run_now:' || v_id::text);
  v_ids := array(select x::uuid from jsonb_array_elements_text(v_fence->'claimed') x);
  begin
    v_res := security.intake_dates_apply_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int, v_ids);
  exception when others then
    get stacked diagnostics v_err = message_text;
  end;
  v_rel := security.mdg_fence_release_v1(v_fence, case when v_err is null then 'run_now done' else 'run_now failed' end);$n2$,
$n3$'by_outcome', v_by, 'vendor_calls', v_calls, 'fenced_out', coalesce(v_fence->'held', '[]'::jsonb), 'fence', v_rel,$n3$
  ]);
end $$;

-- 3. re-queue a reason group
create table if not exists pipeline.enrich_requeue_events (
  id bigserial primary key,
  at timestamptz not null default now(),
  actor uuid,
  target text not null check (target in ('intake_dates', 'fees')),
  group_key text not null,
  change_ref text,
  since timestamptz,
  reason text not null,
  requeued int not null default 0,
  skipped jsonb not null default '{}'::jsonb,
  spend jsonb,
  item_ids jsonb not null default '[]'::jsonb);
comment on table pipeline.enrich_requeue_events is 'CF-247 s1538: each re-queue of a reason group (Layer 2/3 > Enrich fields): who, which group, the change it follows, what was sent back and what was left out and why.';

create or replace function security.enrich_requeue_spend_check_v1(p_service text, p_proposed_usd numeric)
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
-- s1538: a paid re-queue only within the standing rules: the AI route and credit floor, a fresh balance, and
-- today's actual + open on-demand reservations + proposed <= the daily AI ceiling (an unknown or stale balance is a refusal)
declare v_ref text := security.ai_use_refusal_v1(p_service);
        v_cap numeric := security.pipeline_num_v1('budgets.ai_daily_ceiling_usd', 10);
        v_age int := coalesce((security.toolset_setting('openrouter', 'balance_max_age_minutes') #>> '{}')::int, 90);
        v_day timestamptz := date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne';  -- fixed: the Melbourne day
        v_base numeric; v_last numeric; v_last_at timestamptz; v_actual numeric; v_reserved numeric; v_why text;
begin
  select o.remaining_usd into v_base from pipeline.layer3_openrouter_observations o where o.kind = 'credits' and o.observed_at < v_day order by o.observed_at desc limit 1;
  if v_base is null then
    select o.remaining_usd into v_base from pipeline.layer3_openrouter_observations o where o.kind = 'credits' and o.observed_at >= v_day order by o.observed_at limit 1;
  end if;
  select o.remaining_usd, o.observed_at into v_last, v_last_at from pipeline.layer3_openrouter_observations o where o.kind = 'credits' order by o.observed_at desc limit 1;
  v_actual := greatest(0, coalesce(v_base, v_last) - v_last);
  select coalesce(sum(nullif(r.estimate->>'ai_usd', '')::numeric), 0) into v_reserved from pipeline.on_demand_requests r where r.state = 'open' and r.expires_at > now();
  v_why := case when v_ref is not null then v_ref
                when v_last_at is null or v_last_at < now() - make_interval(mins => v_age) then 'the balance reading is missing or older than openrouter.balance_max_age_minutes'
                when v_actual + v_reserved + coalesce(p_proposed_usd, 0) > v_cap then 'actual + reserved + proposed would pass budgets.ai_daily_ceiling_usd' end;
  return jsonb_build_object('ok', v_why is null, 'refusal', v_why, 'actual_usd', round(v_actual, 4), 'reserved_usd', round(v_reserved, 4),
                            'proposed_usd', round(coalesce(p_proposed_usd, 0), 4), 'cap_usd', v_cap, 'balance_at', v_last_at);
end $function$;

create or replace function security.enrich_requeue_v1(p_action text, p_args jsonb, p_actor uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
-- s1538: targets, reason groups, preview and re-queue for intake dates and fees; stored evidence and rules first; nothing is admitted here
declare v_target text := p_args->>'target'; v_group text := p_args->>'group'; v_since timestamptz; v_ref text := nullif(btrim(coalesce(p_args->>'change_ref', '')), '');
        v_hard text[] := security.pipeline_list_v1('requeue.intake_dates_hard_holds', '[]'::jsonb); v_max int := security.pipeline_num_v1('requeue.max_items', 2000)::int;
        v_out jsonb; v_ids jsonb; v_skip jsonb; v_n int := 0; v_event bigint; v_cost numeric; v_spend jsonb;
begin
  if p_action = 'targets' then
    return jsonb_build_object('targets', (select jsonb_agg(jsonb_build_object('target', t.target, 'label', t.label, 'ledger_domain', t.dom,
                'ledger', (select jsonb_build_object('rows', count(*), 'complete', count(*) filter (where e.verified_mask = e.target_mask),
                                                    'dirty', count(*) filter (where e.dirty_mask <> 0), 'locked', count(*) filter (where e.locked_mask <> 0))
                             from pipeline.entity_completeness e where e.entity_type = 'course' and e.domain = t.dom)) order by t.sort)
              from (values ('intake_dates', 'Intake dates (start dates and application deadlines)', 'intakes', 1), ('fees', 'Fees (international tuition)', 'fees', 2)) t(target, label, dom, sort)));
  end if;
  if v_target not in ('intake_dates', 'fees') then raise exception 'INVALID_INPUT: target is intake_dates or fees' using errcode = '22023'; end if;

  if v_target = 'intake_dates' then
    if p_action = 'groups' then
      return jsonb_build_object('target', v_target, 'groups', (select coalesce(jsonb_agg(x order by (x->>'items')::int desc), '[]'::jsonb) from (
        select jsonb_build_object('group', g.k, 'items', count(*), 'courses', count(distinct d.course_id), 'hard_hold', g.k = any (v_hard),
               'locked', count(*) filter (where lk.locked), 'l4_pending', count(*) filter (where l4.pending),
               'awaiting_start_rule', count(*) filter (where sr.waiting), 'due_now', count(*) filter (where d.next_revisit_at <= now()),
               'start_rule_link', 'Provider policies > Course start rules') x
          from pipeline.course_intake_dates d
          cross join lateral (select coalesce(d.failure_class, d.outcome) k) g
          cross join lateral (select exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = d.course_id and m.field in ('intakes', 'all')) locked) lk
          cross join lateral (select exists (select 1 from pipeline.layer4_review_items i where i.entity_id = d.course_id and i.status = 'pending' and i.field_code ilike '%intake%') pending) l4
          cross join lateral (select exists (select 1 from pipeline.intake_offering_proposals p where p.provider_id = d.provider_id and p.status = 'proposed') waiting) sr
         where d.outcome <> 'filled'
         group by g.k) z));
    end if;
    if p_action not in ('preview', 'requeue') then raise exception 'INVALID_INPUT: action' using errcode = '22023'; end if;
    v_since := nullif(p_args->>'since', '')::timestamptz;
    if v_group is null then raise exception 'INVALID_INPUT: group is required' using errcode = '22023'; end if;
    if v_since is null or v_since > now() or v_ref is null then
      raise exception 'INVALID_INPUT: a re-queue follows a reader or rule change: give since (when it changed) and change_ref (the release)' using errcode = '22023';
    end if;
    with c as (
      select d.intake_id, d.course_id,
             case when v_group = any (v_hard) then 'hard_hold'
                  when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = d.course_id and m.field in ('intakes', 'all')) then 'manual_lock'
                  when exists (select 1 from pipeline.layer4_review_items i where i.entity_id = d.course_id and i.status = 'pending' and i.field_code ilike '%intake%') then 'l4_pending'
                  when exists (select 1 from pipeline.intake_offering_proposals p where p.provider_id = d.provider_id and p.status = 'proposed') then 'awaiting_start_rule'
                  when d.next_revisit_at <= now() then 'already_due'
                  when d.applied_at >= v_since then 'planned_after_change'
                  else 'eligible' end why
        from pipeline.course_intake_dates d
       where coalesce(d.failure_class, d.outcome) = v_group and d.outcome <> 'filled')
    select coalesce(jsonb_agg(c.intake_id) filter (where c.why = 'eligible'), '[]'::jsonb),
           coalesce((select jsonb_object_agg(w, n) from (select why w, count(*) n from c where why <> 'eligible' group by 1) s), '{}'::jsonb)
      into v_ids, v_skip from c;
    if jsonb_array_length(v_ids) > v_max then
      v_skip := v_skip || jsonb_build_object('over_max_items', jsonb_array_length(v_ids) - v_max);
      v_ids := (select jsonb_agg(x) from (select x from jsonb_array_elements(v_ids) x limit v_max) y);
    end if;
    if p_action = 'preview' then
      return jsonb_build_object('target', v_target, 'group', v_group, 'eligible', jsonb_array_length(v_ids), 'skipped', v_skip, 'spend', 'none (stored evidence and rules)');
    end if;
    insert into pipeline.enrich_requeue_events (actor, target, group_key, change_ref, since, reason, skipped, item_ids)
    values (p_actor, v_target, v_group, v_ref, v_since, btrim(p_args->>'reason'), v_skip, v_ids) returning id into v_event;
    update pipeline.course_intake_dates d set next_revisit_at = now(), revisit_trigger = 'requeue:' || v_event
     where d.intake_id in (select x::uuid from jsonb_array_elements_text(v_ids) x);
    get diagnostics v_n = row_count;
    update pipeline.enrich_requeue_events set requeued = v_n where id = v_event;
    return jsonb_build_object('event_id', v_event, 'target', v_target, 'group', v_group, 'requeued', v_n, 'skipped', v_skip,
                              'next', 'the intake date planner (intake-dates-apply) takes them at its next run');
  end if;

  -- fees
  if p_action = 'groups' then
    return jsonb_build_object('target', v_target, 'groups', (
      select coalesce(jsonb_agg(x order by (x->>'items')::int desc), '[]'::jsonb) from (
        select jsonb_build_object('group', 'ai_failed:' || k, 'items', count(*), 'providers', count(distinct q.provider_id), 'replay', 'paid (AI); allowed for technical failures within the spend check') x
          from pipeline.fee_reader_queue q
          cross join lateral (select case when q.error ~* 'HTTP [0-9]+' then 'http_error' when q.error ~* 'time budget' then 'time_budget'
                                          when q.error ~* 'no answer' then 'no_answer' else 'other' end k) g
         where q.state = 'failed' group by g.k
        union all
        select jsonb_build_object('group', 'deterministic:' || r.outcome || ':' || left(coalesce(r.reason, '-'), 60), 'items', count(*), 'courses', count(distinct r.course_id),
                                  'replay', 'not re-queued: read again when the reader version or the page changes')
          from pipeline.fid_det_readings r where r.kind = 'fee' and r.outcome <> 'admitted'
         group by r.outcome, left(coalesce(r.reason, '-'), 60)) z));
  end if;
  if p_action not in ('preview', 'requeue') then raise exception 'INVALID_INPUT: action' using errcode = '22023'; end if;
  if v_group is null or v_group not like 'ai_failed:%' then
    raise exception 'INVALID_INPUT: only ai_failed groups are re-queued (deterministic fee reads are read again when the reader or the page changes)' using errcode = '22023';
  end if;
  if v_group = 'ai_failed:other' then raise exception 'INVALID_INPUT: only technical failures are read again; other failures need a reader change' using errcode = '22023'; end if;
  select coalesce(jsonb_agg(q.id), '[]'::jsonb) into v_ids
    from (select q.id from pipeline.fee_reader_queue q
           where q.state = 'failed'
             and 'ai_failed:' || case when q.error ~* 'HTTP [0-9]+' then 'http_error' when q.error ~* 'time budget' then 'time_budget' when q.error ~* 'no answer' then 'no_answer' else 'other' end = v_group
             and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = q.course_id and m.field in ('tuition', 'all'))
             and not exists (select 1 from pipeline.layer4_review_items i where i.entity_id = q.course_id and i.status = 'pending' and i.field_code like 'provider_current_tuition%')
           order by q.id limit v_max) q;
  select coalesce(avg(q.cost_usd), 0) into v_cost from pipeline.fee_reader_queue q where q.state = 'done' and q.finished_at > now() - interval '30 days';  -- fixed: the cost window
  v_spend := security.enrich_requeue_spend_check_v1('fee_reader', jsonb_array_length(v_ids) * v_cost);
  if p_action = 'preview' then
    return jsonb_build_object('target', v_target, 'group', v_group, 'eligible', jsonb_array_length(v_ids), 'spend', v_spend);
  end if;
  if not coalesce((v_spend->>'ok')::boolean, false) then
    raise exception 'REFUSED: %', v_spend->>'refusal' using errcode = 'P0001';
  end if;
  insert into pipeline.enrich_requeue_events (actor, target, group_key, change_ref, reason, spend, item_ids)
  values (p_actor, v_target, v_group, v_ref, btrim(p_args->>'reason'), v_spend, v_ids) returning id into v_event;
  update pipeline.fee_reader_queue q set state = 'queued', attempts = 0, leased_until = null
   where q.id in (select x::uuid from jsonb_array_elements_text(v_ids) x) and q.state = 'failed';
  get diagnostics v_n = row_count;
  update pipeline.enrich_requeue_events set requeued = v_n where id = v_event;
  return jsonb_build_object('event_id', v_event, 'target', v_target, 'group', v_group, 'requeued', v_n, 'spend', v_spend);
end $function$;

create or replace function public.admin_enrich_requeue_v1(p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_rank int := coalesce(security.current_role_rank(), 0); v_res jsonb;
begin
  if auth.uid() is null or v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
  if p_action = 'requeue' then
    if v_rank < 4 then raise exception 'Pipeline Operator role or above required' using errcode = '42501'; end if;
    if length(btrim(coalesce(p_args->>'reason', ''))) < 8 then raise exception 'INVALID_INPUT: a reason of at least 8 characters is required' using errcode = '22023'; end if;  -- fixed: the platform's minimum reason length
  end if;
  v_res := security.enrich_requeue_v1(p_action, coalesce(p_args, '{}'::jsonb), auth.uid());
  if p_action = 'requeue' then
    insert into pipeline.admin_control_events (area, action, target, detail, actor) values ('enrich_requeue', 'requeue', p_args->>'target', v_res || jsonb_build_object('args', p_args), auth.uid());
  end if;
  return v_res || jsonb_build_object('can_requeue', v_rank >= 4);
end $function$;

-- 4. retirement wave 1
insert into pipeline.field_execution_registry (lane_code, kind, legacy_job, call_sql, call_md5, schedule, priority, enabled, mode, budget_ms, expected_ms, uses_ai, owner, note)
values ('fee-reader', 'worker_lane', 'fee-reader', 'select security.fee_reader_tick_v1() where security.quiet_hours_open_v1(''fee-reader'')',
        md5('select security.fee_reader_tick_v1() where security.quiet_hours_open_v1(''fee-reader'')'), '* * * * *', 40, true, 'live', 60000, 9000, true, 'S1-Build',
        'CF-247 s1538: the fee-reader cron trigger, byte for byte (immediate cutover, Platform Admin 2 Dec 2026 20:30 AEDT); the engine is unchanged'),
       ('fid-det-sweep', 'worker_lane', 'fid-det-sweep', 'select security.fid_det_tick_v1()', md5('select security.fid_det_tick_v1()'), '* * * * *', 40, true, 'live', 30000, 1500, false, 'S1-Build',
        'CF-247 s1538: the fid-det-sweep cron trigger, byte for byte (immediate cutover, Platform Admin 2 Dec 2026 20:30 AEDT); the engine is unchanged'),
       ('mdg-reaper', 'worker_lane', 'mdg-reaper', 'select security.mdg_reap_tick_v1()', md5('select security.mdg_reap_tick_v1()'), '* * * * *', 50, true, 'live', 2000, 50, false, 'S1-Build',
        'CF-247 s1538: s1533 work-fence reaper slice (bounded batch, SKIP LOCKED); no pg_cron job')
on conflict (lane_code) do nothing;

do $$
declare j record;
begin
  for j in select jobid, jobname from cron.job where jobname in ('fee-reader', 'fid-det-sweep') and active loop
    perform cron.alter_job(j.jobid, active := false);
  end loop;
end $$;

update pipeline.component_register set note = left(coalesce(note || ' ', '') || 'CF-247 s1538 (2 Dec 2026): runs as lane ' || name || ' on coverage-lane-dispatch; its own cron row is off.', 1000), updated_at = now()
 where kind = 'job' and name in ('fee-reader', 'fid-det-sweep');
update pipeline.component_register set status = 'retiring', retire_after = current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
       replaced_by = 'Re-queue reason group (security.enrich_requeue_v1); worker mode calendar_reread with public.svc_calendar_reread_next_v2 / record_v2 stays as the replay handler',
       note = left(coalesce(note || ' ', '') || 'CF-247 s1538: the cron row was already off while the register said active (drift).', 1000), updated_at = now()
 where kind = 'job' and name = 'calendar-reread' and status = 'active';
update pipeline.component_register set status = 'active', retire_after = null, replaced_by = null,
       note = left(coalesce(note || ' ', '') || 'CF-247 s1538: still live: public.svc_calendar_reread_record_v2 calls it, so it is not retired.', 1000), updated_at = now()
 where kind = 'function' and name = 'public.svc_calendar_reread_record' and status = 'retiring';
update pipeline.component_register set retire_after = current_date + security.pipeline_num_v1('hygiene.retire_after_days', 14)::int,
       replaced_by = coalesce(replaced_by, 'public.svc_calendar_reread_next_v2'), updated_at = now()
 where kind = 'function' and name = 'public.svc_calendar_reread_next' and status = 'retiring' and retire_after is null;

revoke execute on function security.mdg_fee_scope_v1(text, integer, text, text), security.mdg_fees_capture_trg_v1(), security.mdg_fence_key_v1(uuid, text),
  security.mdg_write_fence_trg_v1(), security.mdg_fence_claim_many_v1(uuid[], text, text), security.mdg_fence_release_v1(jsonb, text), security.mdg_reap_tick_v1(),
  security.enrich_requeue_spend_check_v1(text, numeric), security.enrich_requeue_v1(text, jsonb, uuid) from public, anon, authenticated;
revoke execute on function public.admin_enrich_requeue_v1(text, jsonb) from public, anon;
grant execute on function public.admin_enrich_requeue_v1(text, jsonb) to authenticated;

-- post-checks (a self-test of the fence in a rolled-back sub-transaction)
do $$
declare v_course uuid; v_f jsonb; v_ok boolean := false; v_skipped boolean;
begin
  if (select count(*) from cron.job where jobname in ('fee-reader', 'fid-det-sweep') and active) <> 0 then raise exception 's1538: a folded cron row is still active'; end if;
  if (select count(*) from pipeline.field_execution_registry where lane_code in ('fee-reader', 'fid-det-sweep', 'mdg-reaper') and enabled and mode = 'live') <> 3 then raise exception 's1538: lanes missing'; end if;
  if security.job_dispatched_v1('fee-reader') is null or security.job_dispatched_v1('fid-det-sweep') is null then raise exception 's1538: folded jobs are not dispatched'; end if;
  if not exists (select 1 from pipeline.entity_completeness where domain = 'fees') then raise exception 's1538: fee ledger empty'; end if;
  if position('mdg_fence_claim_many_v1' in pg_get_functiondef('security.job_run_now_v1(text,text,jsonb,uuid)'::regprocedure)) = 0 then raise exception 's1538: run now edit missing'; end if;
  select i.course_id into v_course from catalogue.course_intakes i
   where i.status = 'active' and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id and m.field in ('intakes', 'all')) limit 1;
  begin
    v_f := security.mdg_fence_claim_many_v1(array[v_course], 'intakes', 's1538-selftest');
    perform set_config('mdg.claims', '', true);  -- a writer without the claim is fenced: its update is not written
    update catalogue.course_intakes set intake_label = intake_label where course_id = v_course and status = 'active';
    v_skipped := not found;
    perform set_config('mdg.claims', (v_f->'claims')::text, true);  -- the holder writes
    update catalogue.course_intakes set intake_label = intake_label where course_id = v_course and status = 'active';
    if not v_skipped or not found then raise exception 's1538: fence self-test failed (skipped %, holder wrote %)', v_skipped, found; end if;
    v_ok := true;
    raise exception 's1538_selftest_ok';
  exception when others then
    if sqlerrm <> 's1538_selftest_ok' then raise; end if;
  end;
  if not v_ok then raise exception 's1538: fence self-test did not run'; end if;
  raise notice 's1538 fee ledger rows %, run now md5 %', (select count(*) from pipeline.entity_completeness where domain = 'fees'),
    md5(pg_get_functiondef('security.job_run_now_v1(text,text,jsonb,uuid)'::regprocedure));
end $$;
