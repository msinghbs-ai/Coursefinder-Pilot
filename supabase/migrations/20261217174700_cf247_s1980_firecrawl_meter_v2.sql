-- CF-247 s1980: Firecrawl meter correction (Platform Admin 17 Dec 2026 10:29 "correct the Firecrawl meter"; COORD-S1 #3398 and 11:32).
-- 1. security.firecrawl_credit_observe_tick_v1 reads the v2 team credit-usage endpoint (the v1 endpoint answers HTTP 410 since its removal). The address is
--    a setting (firecrawl.credit_usage_url, G2). It reads data.remainingCredits, data.planCredits and data.billingPeriodEnd (the older snake_case names
--    still read); the whole data object, with billingPeriodStart, is kept in raw. A response that is not HTTP 200 with a number is recorded as a failed
--    observation on its request row (http_status, failure, failed_at); nothing is written to the observations the meter reads.
-- 2. The existing firecrawl-credit job (*/15, cron job firecrawl-credit) is switched back on. Not a new cron.
-- 3. security.layer2_provider_budget_status: when no vendor reading of the last 2 hours stands, its own count runs from the vendor's billing period
--    start (the latest reading's billingPeriodStart, rolled forward a month at a time to the current period) instead of the calendar month; it reports
--    that period, where it came from, and the age of the reading.
-- 4. The own count was measured against Firecrawl's own per-request figures, 8 Dec 01:04 UTC to the 16 Dec 23:32 UTC reading: platform usage rows
--    49,762 credits; Firecrawl's creditsUsed on the same calls 49,715 (0.1% apart). The balance reading says 24,885 used. The meter therefore records
--    what Firecrawl's responses charge; the gap is between Firecrawl's per-request figures and its balance (11,923 cache hits each reported 1 credit
--    are part of it, not all). The vendor reading stays the authority (Decision 253); the own count is only the fallback, now on the vendor's period.
-- 5. billing_config.plan_note corrected: the billing period runs from the 8th to the 8th (reason recorded in admin_control_events).
-- G1: no new job (job 82 re-enabled). G2: the address is a setting. G3: no consumer object. No catalogue value.
-- Replaces: security.firecrawl_credit_observe_tick_v1 (live md5 6c7de08028847c795719a8c88aff0598) and security.layer2_provider_budget_status
--   (live md5 30267f08ebf396738f2a83d72b853c78), guarded.
-- Retires: nothing

do $g$
begin
  if md5(pg_get_functiondef('security.firecrawl_credit_observe_tick_v1()'::regprocedure)) <> '6c7de08028847c795719a8c88aff0598'
     or md5(pg_get_functiondef('security.layer2_provider_budget_status(uuid,numeric)'::regprocedure)) <> '30267f08ebf396738f2a83d72b853c78' then
    raise exception 's1980: a replaced function is not the reviewed body';
  end if;
end $g$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
select 'firecrawl', 'credit_usage_url', 'Firecrawl credit balance address',
  'The Firecrawl team credit-usage endpoint the meter reads every 15 minutes (remainingCredits, planCredits, billing period).',
  'text', to_jsonb('https://api.firecrawl.dev/v2/team/credit-usage'::text), null, null, 'address', 9001,
  (select s.section from pipeline.platform_toolset_settings s where s.toolset_key = 'firecrawl' order by s.sort limit 1),
  'security.firecrawl_credit_observe_tick_v1 (s1980)', 'CF-247 s1980 (Platform Admin 17 Dec 2026 10:29): the v1 endpoint answers HTTP 410'
on conflict (toolset_key, key) do nothing;

alter table pipeline.vendor_credit_requests add column if not exists http_status integer;
alter table pipeline.vendor_credit_requests add column if not exists failure text;
alter table pipeline.vendor_credit_requests add column if not exists failed_at timestamptz;
comment on column pipeline.vendor_credit_requests.failure is 'CF-247 s1980: why a balance request gave no observation (HTTP status other than 200, no number, or no answer within 30 minutes); null when it was observed.';

create or replace function security.firecrawl_credit_observe_tick_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare r record; v jsonb; d jsonb; n int := 0; f int := 0; fc jsonb := public.svc_coverage_firecrawl(); v_pid uuid; v_req bigint; v_rem text;
        v_url text := nullif(btrim(coalesce(security.toolset_setting('firecrawl', 'credit_usage_url') #>> '{}', '')), '');
begin
  for r in select q.req_id, q.provider_id, x.status_code, x.content from pipeline.vendor_credit_requests q
             join net._http_response x on x.id = q.req_id where not q.collected loop
    begin v := r.content::jsonb; exception when others then v := null; end;
    d := case when jsonb_typeof(v->'data') = 'object' then v->'data' end;
    v_rem := coalesce(d->>'remainingCredits', d->>'remaining_credits');
    if r.status_code = 200 and v_rem ~ '^[0-9]+(\.[0-9]+)?$' then
      insert into pipeline.vendor_credit_observations(provider_id, remaining_units, plan_units, period_end, raw)
      values (r.provider_id, v_rem::numeric, nullif(coalesce(d->>'planCredits', d->>'plan_credits'), '')::numeric,
              nullif(coalesce(d->>'billingPeriodEnd', d->>'billing_period_end'), '')::timestamptz, d || jsonb_build_object('source', v_url));
      update pipeline.vendor_credit_requests set collected = true, http_status = r.status_code where req_id = r.req_id;
      n := n + 1;
    else  -- a failed observation: kept on the request, never read by the meter
      update pipeline.vendor_credit_requests set collected = true, http_status = r.status_code, failed_at = now(),
             failure = case when r.status_code <> 200 then 'HTTP ' || r.status_code else 'NO_REMAINING_CREDITS' end where req_id = r.req_id;
      f := f + 1;
    end if;
  end loop;
  update pipeline.vendor_credit_requests set collected = true, failed_at = now(), failure = 'NO_RESPONSE'
   where not collected and sent_at < now() - interval '30 minutes';  -- fixed: a request with no answer in 30 minutes is a failed observation
  v_pid := nullif(fc->'budget_status'->>'provider_id', '')::uuid;
  if v_pid is not null and fc->>'secret' is not null and v_url is not null then
    v_req := net.http_get(url := v_url, headers := jsonb_build_object('Authorization', 'Bearer ' || (fc->>'secret')), timeout_milliseconds := 30000);  -- fixed: API time-out
    insert into pipeline.vendor_credit_requests(req_id, provider_id) values (v_req, v_pid);
  end if;
  return jsonb_build_object('collected', n, 'failed', f, 'sent', v_req);
end $function$;
revoke all on function security.firecrawl_credit_observe_tick_v1() from public, anon, authenticated;

create or replace function security.layer2_provider_budget_status(p_provider_id uuid, p_planned_units numeric DEFAULT 1)
returns jsonb language plpgsql stable security definer set search_path to 'pg_catalog', 'security', 'pipeline' as $function$
declare
  v_provider pipeline.layer2_acquisition_providers%rowtype;
  v_limit numeric; v_stop numeric:=0; v_unit numeric:=1; v_used numeric:=0; v_remaining numeric; v_allowed boolean:=true;
  v_start timestamptz; v_end timestamptz; v_source text; o record; v_vendor numeric;
begin
  select * into v_provider from pipeline.layer2_acquisition_providers where id=p_provider_id;
  if not found then raise exception 'Layer 2 provider not found' using errcode='22023'; end if;
  begin v_limit:=nullif(v_provider.billing_config->>'monthly_vendor_units_limit','')::numeric; exception when invalid_text_representation then v_limit:=null; end;
  begin v_stop:=coalesce(nullif(v_provider.billing_config->>'stop_at_vendor_units_remaining','')::numeric,0); exception when invalid_text_representation then v_stop:=0; end;
  begin v_unit:=coalesce(nullif(v_provider.request_template->>'fixed_credit_units','')::numeric,1); exception when invalid_text_representation then v_unit:=1; end;
  if v_limit is null then
    return jsonb_build_object('provider_id',p_provider_id,'provider_key',v_provider.provider_key,'bounded',false,'planned_units',greatest(coalesce(p_planned_units,v_unit),0),'allowed',true);
  end if;
  -- s1980: the vendor's billing period (the latest reading's start, rolled forward to the period that holds now); the calendar month only with no reading
  select x.observed_at, x.remaining_units, x.raw into o from pipeline.vendor_credit_observations x where x.provider_id=p_provider_id order by x.observed_at desc limit 1;
  begin v_start:=nullif(coalesce(o.raw->>'billingPeriodStart', o.raw->>'billing_period_start'),'')::timestamptz; exception when others then v_start:=null; end;
  if v_start is not null then
    while v_start + interval '1 month' <= now() loop v_start := v_start + interval '1 month'; end loop;  -- fixed: the vendor period is one month
    v_end := v_start + interval '1 month'; v_source := 'vendor_billing_period';
  else
    v_start := date_trunc('month',now()); v_end := v_start + interval '1 month'; v_source := 'calendar_month';
  end if;
  select count(*)::numeric*v_unit into v_used from pipeline.layer2_provider_attempts
   where acquisition_provider_id=p_provider_id and started_at>=v_start and started_at<v_end;
  v_used:=v_used+coalesce((select sum(u.units) from pipeline.coverage_vendor_usage u where u.acquisition_provider_id=p_provider_id and u.at>=v_start and u.at<v_end),0);
  v_remaining:=greatest(v_limit-v_used,0);
  -- Decision 253: Firecrawl's own balance is the authority when read in the last 2 hours, less what the platform used since
  v_vendor:=(select greatest(x.remaining_units
      - coalesce((select sum(u.units) from pipeline.coverage_vendor_usage u where u.acquisition_provider_id=p_provider_id and u.at>x.observed_at),0)
      - (select count(*)::numeric*v_unit from pipeline.layer2_provider_attempts a where a.acquisition_provider_id=p_provider_id and a.started_at>x.observed_at),0)
    from pipeline.vendor_credit_observations x where x.provider_id=p_provider_id and x.observed_at>now()-interval '2 hours'  -- fixed: Decision 253 authority window
    order by x.observed_at desc limit 1);
  v_remaining:=coalesce(v_vendor, v_remaining);
  v_allowed:=(v_remaining-greatest(coalesce(p_planned_units,v_unit),0))>=v_stop;
  return jsonb_build_object(
    'provider_id',p_provider_id,'provider_key',v_provider.provider_key,'bounded',true,
    'period_start',v_start,'period_end',v_end,'period_source',v_source,
    'remaining_source',case when v_vendor is not null then 'vendor_reading' else 'own_count' end,
    'reading_observed_at',o.observed_at,'reading_remaining_units',o.remaining_units,
    'reading_age_minutes',case when o.observed_at is not null then round(extract(epoch from now()-o.observed_at)/60) end,
    'limit_units',v_limit,'used_units',v_used,'remaining_units',v_remaining,
    'planned_units',greatest(coalesce(p_planned_units,v_unit),0),'remaining_after_planned',greatest(v_remaining-greatest(coalesce(p_planned_units,v_unit),0),0),
    'stop_at_remaining_units',v_stop,'allowed',v_allowed,
    'no_silent_paid_fallback',coalesce((v_provider.billing_config->>'no_silent_paid_fallback')::boolean,false)
  );
end
$function$;

update pipeline.layer2_acquisition_providers set billing_config = jsonb_set(billing_config, '{plan_note}',
  to_jsonb('Standard plan, 100,000 credits a month ($99 a month). The billing period runs from the 8th of each month to the 8th of the next (01:04 UTC), as Firecrawl''s own credit-usage reading gives it (billingPeriodStart and billingPeriodEnd).'::text))
 where provider_key = 'firecrawl';
insert into pipeline.admin_control_events (area, action, target, detail)
values ('firecrawl', 'plan_note_corrected', 'firecrawl', jsonb_build_object('reason', 'CF-247 s1980 (Platform Admin 17 Dec 2026 10:29; COORD-S1 #3398): the note named the 8 Nov to 8 Dec period only; the period runs from the 8th to the 8th'));

-- the existing job, back on (not a new cron)
select cron.alter_job(j.jobid, active := true) from cron.job j where j.jobname = 'firecrawl-credit' and j.command = 'select security.firecrawl_credit_observe_tick_v1()';

do $rb$
begin
  if pg_get_functiondef('security.firecrawl_credit_observe_tick_v1()'::regprocedure) !~ 'remainingCredits' then raise exception 's1980 read-back: tick'; end if;
  if pg_get_functiondef('security.layer2_provider_budget_status(uuid,numeric)'::regprocedure) !~ 'vendor_billing_period' then raise exception 's1980 read-back: budget'; end if;
  if not exists (select 1 from cron.job where jobname = 'firecrawl-credit' and active) then raise exception 's1980 read-back: job not on'; end if;
end $rb$;
