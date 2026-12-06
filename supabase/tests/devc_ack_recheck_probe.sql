-- DEVC-2209. Roll back the priority recheck of an already acknowledged consumer revision.
create function security.pilot_write_refresh_recheck_candidates_v1(p_limit integer)
returns table(id bigint,acknowledged_at timestamptz) language sql stable security definer set search_path='' as $fn$
  select o.receipt_event_id,ack.at
  from pipeline.pilot_write_outcomes o
  join pipeline.admin_control_events receipt on receipt.id=o.receipt_event_id
  cross join lateral (
    select min(r.acknowledged_at) at from pipeline.refresh_revisions r
    where r.course_id=case when pg_input_is_valid(receipt.detail->>'course_id','uuid') then (receipt.detail->>'course_id')::uuid end
      and r.state='acknowledged' and r.acknowledged_at>o.validated_at and r.acknowledged_at>=receipt.created_at
  ) ack
  where p_limit>0 and o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')
    and receipt.created_at>=now()-make_interval(days=>security.pipeline_num_v1('validator.lookback_days',14)::integer)
    and o.validated_at>=now()-make_interval(days=>security.pipeline_num_v1('validator.lookback_days',14)::integer)
    and ack.at is not null and not exists(select from pipeline.pilot_write_outcomes newer
      where newer.receipt_event_id=o.receipt_event_id and newer.id>o.id)
  order by ack.at,o.receipt_event_id limit greatest(coalesce(p_limit,0),0)
$fn$;
revoke all on function security.pilot_write_refresh_recheck_candidates_v1(integer) from public,anon,authenticated,service_role;

do $patch$
declare
  body text:=pg_get_functiondef('security.pilot_write_validator_run_v1(text,integer)'::regprocedure);
  before text:=$old$      select l.receipt_event_id id from pipeline.pilot_write_outcomes_latest_v1 l
       where (p_kind = 'recheck' and (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
                                 and l.validated_at < now() - make_interval(mins => v_minutes))
          or (p_kind = 'recover' and l.state = 'invalid'
                                 and l.reason in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed'))
       order by l.receipt_event_id desc
       limit v_limit$old$;
  after text:=$new$      with refreshed as materialized (
        select * from security.pilot_write_refresh_recheck_candidates_v1(case when p_kind='recheck'
          then least(v_limit,ceil(v_cons_left/2.0)::integer) else 0 end)
      ), existing as (
        select l.receipt_event_id id from pipeline.pilot_write_outcomes_latest_v1 l
        where (p_kind = 'recheck' and (l.state = 'invalid' or (l.state = 'cannot_validate' and l.reason = 'validator_error'))
                                  and l.validated_at < now() - make_interval(mins => v_minutes))
           or (p_kind = 'recover' and l.state = 'invalid'
                                  and l.reason in ('evidence_missing', 'evidence_sha256_differs', 'evidence_storage_path_differs', 'source_missing', 'course_differs', 'machine_check_failed'))
        order by l.receipt_event_id desc limit v_limit
      ), scheduled as (
        select id,0 priority,acknowledged_at from refreshed
        union all select id,1,null::timestamptz from existing
      )
      select id from scheduled order by priority,acknowledged_at,id desc limit v_limit$new$;
begin
  if md5(body)<>'a49c167a31d03be4cbaa40e36754bf03'
    or (length(body)-length(replace(body,before,'')))/length(before)<>1 then
    raise exception 'DEVC: validator recheck baseline changed'; end if;
  execute replace(body,before,after);
end $patch$;

do $proof$
declare
  receipt pipeline.admin_control_events;
  acknowledged timestamptz;
  fixture bigint;
  later_result bigint;
  result jsonb;
  ids bigint[]:=array[98936,98937,98938,98940,98941,98959,98960,98995,99012,99025,99048,99050,99065];
  expected bigint;
  ready bigint;
begin
  select * into strict receipt from pipeline.admin_control_events where id=98936;
  select max(r.acknowledged_at) into strict acknowledged from pipeline.refresh_revisions r
  where r.course_id=(receipt.detail->>'course_id')::uuid and r.state='acknowledged' and r.acknowledged_at>=receipt.created_at;
  if acknowledged is null then raise exception 'DEVC: retained acknowledgement is missing'; end if;
  insert into pipeline.admin_control_events(area,action,target,detail,created_at)
    values(receipt.area,receipt.action,receipt.target,receipt.detail,receipt.created_at) returning id into fixture;
  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version,validated_at)
    values(fixture,'cannot_validate','consumer_not_showing',receipt.area,receipt.action,'DEVC fixture',acknowledged-interval '1 second');
  if not exists(select from security.pilot_write_refresh_recheck_candidates_v1(10000) where id=fixture) then
    raise exception 'DEVC: an acknowledged course did not become due after its previous outcome'; end if;
  insert into pipeline.pilot_write_outcomes(receipt_event_id,state,reason,area,action,validator_version,validated_at)
    values(fixture,'cannot_validate','consumer_not_showing',receipt.area,receipt.action,'DEVC fixture',acknowledged) returning id into later_result;
  if exists(select from security.pilot_write_refresh_recheck_candidates_v1(10000) where id=fixture) or later_result is null then
    raise exception 'DEVC: the same acknowledgement caused a second attempt'; end if;
  select count(*) into expected from (
    select tracked.receipt_id from unnest(ids) tracked(receipt_id) cross join lateral(
      select o.state,o.reason from pipeline.pilot_write_outcomes o
      where o.receipt_event_id=tracked.receipt_id order by o.id desc limit 1) last
    where last.state='cannot_validate' and last.reason='consumer_not_showing'
  ) pending;
  select count(*) into ready from security.pilot_write_refresh_recheck_candidates_v1(10000) c where c.id=any(ids);
  if expected<>ready then raise exception 'DEVC: expected % due tracked receipts and found %',expected,ready; end if;
  if security.pilot_write_validator_md5_v1() is distinct from '3700534aa739fe3fe7a2ba37e685e356' then
    raise exception 'DEVC: refresh recheck changed the live qualification fingerprint'; end if;
  result:=security.pilot_write_validator_run_v1('recheck',2);
  if result->'reconciled' is distinct from 'true'::jsonb or result->'errors' is distinct from '0'::jsonb then
    raise exception 'DEVC: the bounded recheck failed reconciliation: %',result; end if;
end $proof$;

do $done$ begin raise exception 'CF-DBTEST-PASSED DEVC acknowledged refresh recheck (exact receipts, once per revision, reconciled, same qualification fingerprint)'; end $done$;
