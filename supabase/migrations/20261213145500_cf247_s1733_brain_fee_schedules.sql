-- CF-247 s1733 (D74 D-4): retained fee schedules and D57 through the registered C77 service.
-- Replaces: disabled fee schedule recovery steps for the registered and retained route.
-- Retires: none. The existing fee schedule service remains the writer.

create function public.svc_fee_schedule_apply_verified_v1(p_provider_cricos text,p_fee_year integer,p_schedule text,
  p_evidence_id uuid,p_sha256 text,p_year_context text,p_rows jsonb) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  reg pipeline.fee_schedule_registrations;
  retained pipeline.evidence_artifacts;
  fee_source pipeline.sources;
  native_result jsonb;
  eligible jsonb;
  written jsonb;
  courses uuid[];
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where (r.schedule_key,r.fee_year,r.provider_cricos)=(p_schedule,p_fee_year,p_provider_cricos)
    and r.state='active' and not r.capture_only and r.basis in ('annual','indicative_annual') for share;
  if p_sha256 !~ '^[0-9a-f]{64}$' or nullif(p_year_context,'') is null
    or not (p_year_context ~* '\minternational\M' and p_year_context ~* '\m(tuition|fees?)\M'
      and p_year_context ~ ('\m'||p_fee_year||'\M'))
    or jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'D-4: missing retained year, scope or parsed schedule rows';
  end if;

  -- The existing writer selects by provider CRICOS. Require that its qualified source is unique and exactly this URL.
  select s.* into strict fee_source from pipeline.sources s
  where s.source_type='provider_fee_schedule' and s.metadata->>'provider_cricos'=p_provider_cricos
    and exists(select from pipeline.course_fact_source_qualifications q where q.source_id=s.id
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if fee_source.status<>'active' or fee_source.url is distinct from reg.url
    or security.provider_page_host_v1(fee_source.provider_id,reg.url) is distinct from 'own' then
    raise exception 'D-4: fee service source differs from the official registered URL';
  end if;
  select * into strict retained from pipeline.evidence_artifacts e where e.id=p_evidence_id
    and e.content_hash=p_sha256 and e.storage_path is not null and e.source_url=reg.url
    and (e.entity_id=fee_source.provider_id or e.metadata->>'provider_id'=fee_source.provider_id::text);
  if not exists(select from pipeline.course_fact_source_qualifications q where q.source_id=fee_source.id
    and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains)
    and (
      (q.metadata->>'sha256'=p_sha256 and q.metadata->>'evidence_id'=retained.id::text
        and q.metadata->>'schedule_key'=p_schedule)
      or exists(select from pipeline.brain_fee_schedule_work w join pipeline.gap_register g on g.id=w.gap_id
        where g.state='open' and (w.provider_id,w.schedule_key,w.evidence_id,w.sha256)
          =(fee_source.provider_id,p_schedule,retained.id,p_sha256)
          and w.preview is not null and w.year_context=p_year_context
          and w.registration->'registered'='true'::jsonb and w.registration->>'qualification_id'=q.id::text)
    )) then
    return jsonb_build_object('applied',0,'reason','EXACT_SCHEDULE_QUALIFICATION_MISSING');
  end if;
  if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5
      from pipeline.pilot_write_validator_qualifications q where q.verdict='pass' order by q.id desc limit 1) then
    return jsonb_build_object('applied',0,'reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  perform pg_advisory_xact_lock(hashtextextended('d74-fee-schedule:'||fee_source.provider_id,0));

  with inputs as (
    select x.course_cricos,x.title,x.amount,x.quote,
      case when coalesce(reg.fee_period,'year')='year' then x.amount
        when reg.periods_per_year>0 then x.amount/reg.periods_per_year end printed_amount
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or x.course_cricos=any(reg.codes))
  ), uniquely_bound as (
    select i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,(array_agg(distinct c.id))[1] course_id
    from inputs i join catalogue.course_registrations cr
      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos
    join catalogue.courses c on c.id=cr.course_id and c.lifecycle_status='active' and c.provider_id=fee_source.provider_id
    group by i.course_cricos,i.title,i.amount,i.quote,i.printed_amount having count(distinct c.id)=1
  )
  select jsonb_agg(to_jsonb(x) order by x.course_cricos) into eligible
  from uniquely_bound x
  where x.quote ~ ('\m'||x.course_cricos||'\M') and replace(x.quote,',','') ~
    ('[$][[:space:]]*'||replace(trim_scale(x.printed_amount)::text,'.','[.]')||'([.]00)?(?![0-9.])')
    and not exists(select from pipeline.manual_locks l where l.entity='course' and l.entity_id=x.course_id
      and l.field in ('fee','fees','tuition','course_fees'))
    and not exists(select from catalogue.course_fees f where f.course_id=x.course_id and f.status='active'
      and f.fee_type='provider_current_tuition' and f.audience='international' and f.fee_year>=p_fee_year);
  if eligible is null then return jsonb_build_object('applied',0,'reason','NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS'); end if;

  native_result:=public.svc_fee_schedule_apply(p_provider_cricos,p_fee_year,retained.storage_path,reg.url,p_sha256,p_schedule,eligible);
  with admitted as (
    select distinct on (f.id) f.*,x.quote into_witness
    from jsonb_to_recordset(eligible) x(course_id uuid,amount numeric,quote text)
    join catalogue.course_fees f on f.course_id=x.course_id and f.source_id=fee_source.id and f.amount=x.amount
      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code='AUD'
      and f.fee_type='provider_current_tuition' and f.status='active'
    join pipeline.evidence_artifacts e on e.id=f.evidence_id and e.content_hash=p_sha256
      and e.storage_path=retained.storage_path and e.source_url=reg.url
    order by f.id,x.quote
  ), receipts as (
    insert into pipeline.admin_control_events(area,action,target,detail)
    select 'fees','pilot_write_v1',f.id::text,jsonb_build_object('contract','pilot_write_v1','by','D74',
      'method','schedule_verified','table','catalogue.course_fees','row_id',f.id,'provider_id',fee_source.provider_id,
      'course_id',f.course_id,'source_id',f.source_id,'schedule',p_schedule,'write','insert',
      'quote',f.into_witness,'year_context',p_year_context,
      'after',jsonb_build_object('course_id',f.course_id,'fee_year',f.fee_year,'audience',f.audience,
        'fee_type',f.fee_type,'amount',f.amount,'basis',f.basis,'currency_code',f.currency_code,
        'status',f.status,'source_id',f.source_id,'evidence_id',f.evidence_id),
      'evidence',jsonb_build_object('id',f.evidence_id,'sha256',p_sha256,'url',reg.url,'storage_path',retained.storage_path))
    from admitted f returning id,(detail->>'course_id')::uuid course_id
  )
  select coalesce(jsonb_agg(r.id order by r.id),'[]'),array_agg(distinct r.course_id) into written,courses from receipts r;
  return jsonb_build_object('applied',jsonb_array_length(written),'receipts',written,'native_result',native_result,
    'publication',case when cardinality(courses)>0 then security.gdam_publish_v1(courses,'courses','fees') end);
end $fn$;
revoke all on function public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)
  from public,anon,authenticated;
grant execute on function public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb) to service_role;

create table pipeline.brain_fee_schedule_work (
  gap_id bigint primary key references pipeline.gap_register(id),
  provider_id uuid not null references catalogue.providers(id),
  reporting_year integer not null,
  schedule_key text references pipeline.fee_schedule_registrations(schedule_key),
  evidence_id uuid references pipeline.evidence_artifacts(id),
  sha256 text check(sha256 ~ '^[0-9a-f]{64}$'),
  request_id bigint,
  request_action text,
  year_context text,
  preview jsonb,
  registration jsonb,
  admission jsonb,
  updated_at timestamptz not null default now()
);
comment on table pipeline.brain_fee_schedule_work is 'Pins the official retained schedule, preview and C77 repair requests to a single D68 fee gap.';
alter table pipeline.brain_fee_schedule_work enable row level security;
revoke all on pipeline.brain_fee_schedule_work from public,anon,authenticated,service_role;

create table pipeline.brain_fee_schedule_course_holds (
  gap_id bigint not null references pipeline.gap_register(id),
  course_id uuid not null references catalogue.courses(id),
  previous_fee_id uuid not null references catalogue.course_fees(id),
  reason text not null,
  recorded_at timestamptz not null default now(),
  primary key(gap_id,course_id)
);
comment on table pipeline.brain_fee_schedule_course_holds is 'D-4 course-level disposition for an older fee whose replacement is blocked by a registered-schedule requirement.';
alter table pipeline.brain_fee_schedule_course_holds enable row level security;
revoke all on pipeline.brain_fee_schedule_course_holds from public,anon,authenticated,service_role;

create function security.brain_fee_schedule_hold_v1(p_gap bigint,p_provider uuid,p_year integer,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare affected integer;
begin
  with older as (
    select distinct on (c.id) c.id course_id,f.id fee_id
    from catalogue.courses c join catalogue.course_fees f on f.course_id=c.id
    where c.provider_id=p_provider and c.lifecycle_status='active'
      and f.status='active' and f.audience='international' and f.fee_type='provider_current_tuition'
      and f.fee_year<p_year
      and not exists(select from catalogue.course_fees current_fee where current_fee.course_id=c.id and current_fee.status='active'
        and current_fee.audience='international' and current_fee.fee_type='provider_current_tuition'
        and current_fee.fee_year>=p_year)
    order by c.id,f.fee_year desc,f.created_at desc,f.id
  )
  insert into pipeline.brain_fee_schedule_course_holds(gap_id,course_id,previous_fee_id,reason)
  select p_gap,f.course_id,f.fee_id,p_reason from older f
  on conflict(gap_id,course_id) do update set previous_fee_id=excluded.previous_fee_id,
    reason=excluded.reason,recorded_at=now()
    where (brain_fee_schedule_course_holds.previous_fee_id,brain_fee_schedule_course_holds.reason)
      is distinct from (excluded.previous_fee_id,excluded.reason);
  select count(*) into affected from pipeline.brain_fee_schedule_course_holds h where h.gap_id=p_gap and h.reason=p_reason;
  return jsonb_build_object('status','failed','reason',p_reason,'course_holds',affected);
end $fn$;
revoke all on function security.brain_fee_schedule_hold_v1(bigint,uuid,integer,text)
  from public,anon,authenticated,service_role;

create function security.brain_fee_schedule_step_v1(p_gap bigint,p_action text) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  gap pipeline.gap_register;
  work pipeline.brain_fee_schedule_work;
  reg pipeline.fee_schedule_registrations;
  artifact pipeline.evidence_artifacts;
  response net._http_response;
  answer jsonb;
  mode text;
  requested bigint;
  candidates integer;
  year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  provider_code text;
  receipt bigint;
  total integer;
  checked integer;
  invalid integer;
  unresolved integer;
  reason text;
begin
  select * into strict gap from pipeline.gap_register g where g.id=p_gap and g.state='open'
    and g.provider_id is not null and g.scope_kind='university';
  if p_action not in ('year_context_read','schedule_preview','registration_row','schedule_apply') then
    raise exception 'D-4: unregistered fee schedule action';
  end if;
  insert into pipeline.brain_fee_schedule_work(gap_id,provider_id,reporting_year) values(p_gap,gap.provider_id,year)
  on conflict(gap_id) do nothing;
  select * into strict work from pipeline.brain_fee_schedule_work w where w.gap_id=p_gap for update;
  select count(distinct upper(btrim(r.registration_code))),min(upper(btrim(r.registration_code))) into candidates,provider_code
  from catalogue.provider_registrations r where r.provider_id=gap.provider_id and r.status='active'
    and lower(r.registration_scheme)='cricos';
  if candidates<>1 then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'PROVIDER_CRICOS_UNPROVED');
  end if;
  select count(*) into candidates from pipeline.fee_schedule_registrations r
  where r.provider_cricos=provider_code and r.fee_year=work.reporting_year and r.state='active' and not r.capture_only
    and (coalesce(work.schedule_key,gap.evidence->>'schedule_key') is null
      or r.schedule_key=coalesce(work.schedule_key,gap.evidence->>'schedule_key'));
  if candidates<>1 then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,
      case when candidates=0 then 'FEE_SCHEDULE_REGISTRATION_MISSING' else 'FEE_SCHEDULE_REGISTRATION_AMBIGUOUS' end);
  end if;
  select * into strict reg from pipeline.fee_schedule_registrations r
  where r.provider_cricos=provider_code and r.fee_year=work.reporting_year and r.state='active' and not r.capture_only
    and (coalesce(work.schedule_key,gap.evidence->>'schedule_key') is null
      or r.schedule_key=coalesce(work.schedule_key,gap.evidence->>'schedule_key'));
  if security.provider_page_host_v1(gap.provider_id,reg.url) is distinct from 'own' then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_HOST_UNPROVED');
  end if;
  select e.* into artifact from pipeline.evidence_artifacts e
  where (e.entity_id=gap.provider_id or e.metadata->>'provider_id'=gap.provider_id::text)
    and e.source_url=reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
    and (work.evidence_id is null or (e.id,e.content_hash)=(work.evidence_id,work.sha256))
    and (gap.evidence->>'sha256' is null or e.content_hash=gap.evidence->>'sha256')
  order by e.captured_at desc,e.id limit 1;
  if artifact.id is null then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_FEE_SCHEDULE_MISSING');
  end if;
  if p_action='schedule_preview' then
    if work.preview is null or work.year_context is null or coalesce((work.preview->>'bound')::int,0)=0 then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_PREVIEW_UNPROVED');
    end if;
    return jsonb_build_object('status','advance','schedule',reg.schedule_key,'sha256',artifact.content_hash,'preview',work.preview);
  end if;
  if p_action='registration_row' and exists(
    select from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id=s.id
    where s.provider_id=gap.provider_id and s.url=reg.url and s.source_type='provider_fee_schedule' and s.status='active'
      and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains)
      and q.metadata->>'sha256'=artifact.content_hash and q.metadata->>'evidence_id'=artifact.id::text
      and q.metadata->>'schedule_key'=reg.schedule_key
  ) then
    return jsonb_build_object('status','advance','schedule',reg.schedule_key,'sha256',artifact.content_hash,'source_already_qualified',true);
  end if;
  if p_action='schedule_apply' and work.admission is not null then
    total:=jsonb_array_length(coalesce(work.admission->'receipts','[]'));
    if total=0 then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,
        coalesce(work.admission->>'reason','FEE_SCHEDULE_WRITER_ADMITTED_NO_ROWS'));
    end if;
    if security.pilot_write_validator_md5_v1() is distinct from (select q.validator_md5
      from pipeline.pilot_write_validator_qualifications q where q.verdict='pass' order by q.id desc limit 1) then
      return jsonb_build_object('status','wait','reason','VALIDATOR_QUALIFICATION_REQUIRED','receipts',total);
    end if;
    for receipt in select x.id::bigint from jsonb_array_elements_text(work.admission->'receipts') x(id)
      left join lateral(select v.state,v.validated_at from pipeline.pilot_write_outcomes v
        where v.receipt_event_id=x.id::bigint order by v.id desc limit 1) o on true
      where o.state is null or o.state='cannot_validate'
      order by o.validated_at nulls first,x.id::bigint
      limit security.pipeline_num_v1('d74.field_readbacks_per_batch',20)::integer
    loop
      perform security.pilot_write_validate_v1(receipt,0,true);
    end loop;
    select count(*) filter(where o.state='valid'),count(*) filter(where o.state='invalid'),
      count(*) filter(where o.state is null or o.state='cannot_validate') into checked,invalid,unresolved
    from jsonb_array_elements_text(work.admission->'receipts') x(id)
    left join lateral(select v.state from pipeline.pilot_write_outcomes v
      where v.receipt_event_id=x.id::bigint order by v.id desc limit 1) o on true;
    if security.d74_batch_must_stop_v1(total,invalid) then
      return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_D57_STOP');
    end if;
    if unresolved=0 then
      if invalid>0 then
        return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'FEE_SCHEDULE_ROWS_INVALID');
      end if;
      perform security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'NO_MATCHED_CURRENT_SCHEDULE_ROW');
    end if;
    return jsonb_build_object('status',case when unresolved>0 then 'wait' else 'solved' end,
      'receipts',total,'valid',checked,'invalid',invalid,'unresolved',unresolved,'schedule',reg.schedule_key);
  end if;
  if p_action in ('registration_row','schedule_apply') and (work.preview is null or work.year_context is null) then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'EXACT_SCHEDULE_PREVIEW_MISSING');
  end if;
  mode:=case p_action when 'year_context_read' then 'dry_run' when 'registration_row' then 'register_source' else 'apply' end;
  if work.request_action is distinct from p_action then
    requested:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_build_object('mode',mode,
      'schedule',reg.schedule_key,'provider_id',gap.provider_id,'retained_only',true,
      'storage_path',artifact.storage_path,'expected_sha256',artifact.content_hash));
    update pipeline.brain_fee_schedule_work set schedule_key=reg.schedule_key,evidence_id=artifact.id,sha256=artifact.content_hash,
      request_action=p_action,request_id=requested,updated_at=now() where gap_id=p_gap;
    return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_REQUESTED','request_id',requested);
  end if;
  select * into response from net._http_response n where n.id=work.request_id;
  if response.id is null then return jsonb_build_object('status','wait','reason','RETAINED_SCHEDULE_WORKER_PENDING'); end if;
  if response.timed_out or response.error_msg is not null or not pg_input_is_valid(response.content,'jsonb') then
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_WORKER_FAILED');
  end if;
  answer:=response.content::jsonb;
  if response.status_code is distinct from 200 or answer->'ok' is distinct from 'true'::jsonb
    or answer->>'mode' is distinct from mode or answer->>'schedule' is distinct from reg.schedule_key
    or answer->>'sha256' is distinct from artifact.content_hash then
    reason:=case when answer->>'reason'='FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED' then answer->>'reason'
      when p_action='registration_row' then 'FEE_SCHEDULE_SOURCE_NOT_QUALIFIED'
      else 'RETAINED_SCHEDULE_RESPONSE_UNPROVED' end;
    return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,reason);
  end if;
  if p_action='year_context_read' and nullif(btrim(answer->>'year_context'),'') is not null then
    update pipeline.brain_fee_schedule_work set year_context=answer->>'year_context',preview=answer->'preview',updated_at=now()
      where gap_id=p_gap;
    return jsonb_build_object('status','advance','year_context',answer->>'year_context','sha256',artifact.content_hash);
  elsif p_action='registration_row' and answer#>'{registration,registered}'='true'::jsonb then
    update pipeline.brain_fee_schedule_work set registration=answer->'registration',updated_at=now() where gap_id=p_gap;
    return jsonb_build_object('status','advance','qualification',answer->'registration','sha256',artifact.content_hash);
  elsif p_action='schedule_apply' and jsonb_typeof(answer->'applied')='object' then
    update pipeline.brain_fee_schedule_work set admission=answer->'applied',updated_at=now() where gap_id=p_gap;
    return jsonb_build_object('status','wait','reason','FEE_SCHEDULE_D57_READBACK_PENDING','admission',answer->'applied');
  end if;
  return security.brain_fee_schedule_hold_v1(p_gap,gap.provider_id,work.reporting_year,'RETAINED_SCHEDULE_RESPONSE_INCOMPLETE');
end $fn$;
revoke all on function security.brain_fee_schedule_step_v1(bigint,text) from public,anon,authenticated,service_role;

create function security.brain_fee_schedule_cohort_v1() returns integer
language plpgsql security definer set search_path='' as $fn$
declare
  item record;
  evidence jsonb;
  flag jsonb;
  gap bigint;
  schedule_scope_key text;
  opened integer:=0;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74 fee schedule cohort')) then return 0; end if;
  for item in
    with cohort(provider_id) as (
      values ('fac03540-a412-4c76-a5ab-cd338d7760db'::uuid), -- Edith Cowan
        ('141c895b-9fd5-4c10-9427-bf457593de37'), -- SAE
        ('c537423d-028a-4b06-b135-003f2c6c393d'), -- Excelsia
        ('ac672bf2-086b-4d9f-8aa6-6f3057f58a51') -- ACAP
    )
    select p.id,t.fees,r.source_marker
    from cohort x join catalogue.providers p on p.id=x.provider_id and p.lifecycle_status='active'
    cross join lateral (
      select count(distinct c.id) fees from catalogue.courses c join catalogue.course_fees f on f.course_id=c.id
      where c.provider_id=p.id and c.lifecycle_status='active' and f.status='active'
        and f.audience='international' and f.fee_type='provider_current_tuition' and f.fee_year<reporting_year
        and not exists(select from catalogue.course_fees newer where newer.course_id=c.id and newer.status='active'
          and newer.audience='international' and newer.fee_type='provider_current_tuition' and newer.fee_year>=reporting_year)
    ) t
    cross join lateral (
      select coalesce(string_agg(reg.schedule_key||':'||reg.updated_at::text||':'||coalesce(last_hash.content_hash,''),
        ',' order by reg.schedule_key),'missing') source_marker
      from pipeline.fee_schedule_registrations reg
      join catalogue.provider_registrations pr on pr.provider_id=p.id and pr.status='active'
        and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=reg.provider_cricos
      left join lateral (
        select e.content_hash from pipeline.evidence_artifacts e where e.source_url=reg.url and e.storage_path is not null
          and (e.entity_id=p.id or e.metadata->>'provider_id'=p.id::text)
        order by e.captured_at desc,e.id limit 1
      ) last_hash on true
      where reg.fee_year=reporting_year and reg.state='active' and not reg.capture_only
    ) r where t.fees>0
  loop
    schedule_scope_key:=item.id::text||'/'||reporting_year||'/'||md5(item.source_marker);
    if exists(select from pipeline.gap_register g where g.opened_by='d74-fee-schedule-cohort'
      and g.source_key=schedule_scope_key) then
      continue;
    end if;
    evidence:=jsonb_build_object('class_key','fee_schedule_source_missing','provider_id',item.id,
      'fee_year',reporting_year,'older_fees',item.fees,'registration_marker',item.source_marker);
    flag:=security.flag_raise_v1('provider',item.id::text,item.id,'fees','fee_schedule_source_missing',
      'Older international fees need the registered '||reporting_year||' schedule route.',
      'hard','d74-fee-schedule','auto',evidence,schedule_scope_key,null);
    gap:=security.engine_gap_open_v1('unresolved_hold','university',item.id::text,item.id,'fees',
      evidence||jsonb_build_object('flag_id',flag->'id'),'d74-fee-schedule-cohort',schedule_scope_key);
    insert into pipeline.brain_gap_progress(gap_id,flag_id,class_key,version)
    select gap,(flag->>'id')::bigint,b.class_key,b.version
    from pipeline.brain_playbooks b where b.class_key='fee_schedule_source_missing' and b.active
    on conflict(gap_id) do nothing;
    opened:=opened+1;
  end loop;
  return opened;
end $fn$;
revoke all on function security.brain_fee_schedule_cohort_v1() from public,anon,authenticated,service_role;

update pipeline.brain_playbooks set active=false
where class_key in ('fee_year_missing','fee_schedule_source_missing','fee_list_missing') and active;
insert into pipeline.brain_playbooks(class_key,version,active)
values ('fee_year_missing',2,true),('fee_schedule_source_missing',2,true),('fee_list_missing',2,true);
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
select p.class_key,p.version,s.position,s.action,'pipeline',0,s.success_test,1,true
from pipeline.brain_playbooks p cross join (values
  (1,'year_context_read','fee_year_and_basis_proven'),
  (2,'schedule_preview','official_cricos_schedule_previewed'),
  (3,'registration_row','exact_schedule_source_qualified'),
  (4,'schedule_apply','qualified_schedule_applied')
) s(position,action,success_test)
where p.class_key in ('fee_year_missing','fee_schedule_source_missing','fee_list_missing') and p.version=2;
update pipeline.brain_action_routes set target='security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure,
  execution_mode='registered_service',
  required_gate='A retained exact registered source must print the international year and fee unit before preview or apply.'
where action_kind='year_context_read' and toolset_key='pipeline';

do $worker$
declare
  d text:=pg_get_functiondef('security.brain_governed_classes_v1(integer,text[])'::regprocedure);
  predecessor text;
  kickoff text:=$old$  if coalesce(p_limit,0)<1 then return 0; end if;$old$;
  routing text:=$old$           and step.success_test=step.action_kind||'_receipt'))$old$;
  handler text:=$old$    elsif item.action_kind='observe_plan_gate' then$old$;
begin
  select r.functions->>'security.brain_governed_classes_v1(integer,text[])' into strict predecessor
  from pipeline.release_records r where r.release='s1719' and r.migration_version='20261213145200';
  if md5(d) is distinct from predecessor
    or (length(d)-length(replace(d,kickoff,'')))/length(kickoff)<>1
    or (length(d)-length(replace(d,routing,'')))/length(routing)<>1
    or (length(d)-length(replace(d,handler,'')))/length(handler)<>1 then
    raise exception 's1733: D68 governed worker changed';
  end if;
  d:=replace(d,kickoff,kickoff||$new$
  if p_classes is null or p_classes && array['fee_year_missing','fee_schedule_source_missing','fee_list_missing'] then
    perform security.brain_fee_schedule_cohort_v1();
  end if;$new$);
  d:=replace(d,routing,$new$           and step.success_test=step.action_kind||'_receipt')
          or (a.class_key in ('fee_year_missing','fee_schedule_source_missing','fee_list_missing')
            and r.execution_mode='registered_service'
            and (step.action_kind,step.success_test) in (
              ('year_context_read','fee_year_and_basis_proven'),('schedule_preview','official_cricos_schedule_previewed'),
              ('registration_row','exact_schedule_source_qualified'),('schedule_apply','qualified_schedule_applied'))))$new$);
  execute replace(d,handler,$new$    elsif item.action_kind in ('year_context_read','schedule_preview','registration_row','schedule_apply') then
      begin
        observation:=security.brain_fee_schedule_step_v1(item.gap_id,item.action_kind);
      exception when others then
        observation:=jsonb_build_object('status','failed','reason','FEE_SCHEDULE_EXECUTOR_ERROR',
          'sqlstate',sqlstate,'detail',left(sqlerrm,300));
      end;
$new$||handler);
end $worker$;

insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
select 'd74-fee-schedules',null,command,md5(command),'*/2 * * * *','A',7,true,'live',30000,interval '15 minutes',
  'Process only the registered D-4 fee schedule roadblocks through the existing dispatcher.'
from (values ($sql$select security.brain_governed_classes_v1(security.pipeline_num_v1('brain.batch_size',20)::integer,
  array['fee_year_missing','fee_schedule_source_missing','fee_list_missing'])$sql$)) commands(command);
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values('d74-fee-schedules','Platform upkeep',27,'Recover older university fees',
  'Checks registered and retained fee schedules, then submits qualified rows to the existing fee writer and D57.',6,false,null);
