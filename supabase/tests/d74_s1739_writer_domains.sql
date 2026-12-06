do $test$
declare
  receipt record;
  fee_routes regprocedure[];
  executor regprocedure;
  provider uuid;
begin
  select a.id,a.detail into strict receipt from pipeline.admin_control_events a
    where a.action='d74_writer_domain_cutover' and a.detail->>'release'='s1739';
  if jsonb_array_length(receipt.detail->'before')<>7 or jsonb_array_length(receipt.detail->'after')<>7 then
    raise exception 'D-10 did not record the exact seven replaced routes';
  end if;
  if exists(select from jsonb_array_elements(receipt.detail->'after') j
    where j->'cron_active'='true'::jsonb or j->>'retire_after' is null) then
    raise exception 'D-10 still has a scheduled retired writer or lost its retention date';
  end if;
  if not exists(select from cron.job j where j.jobname='mdg-daily-cycle' and not j.active)
    or not exists(select from pipeline.rollup_targets r where r.target_code='workflow-dispatch' and r.enabled and r.mode='live') then
    raise exception 'D-10 removed the legacy schedule or failed to keep its live replacement';
  end if;
  if (select count(*) from pipeline.d74_writer_domains)<>6 then
    raise exception 'D-10 did not register the six exact field owners';
  end if;
  select d.executors into strict fee_routes from pipeline.d74_writer_domains d where d.field='fees';
  if cardinality(fee_routes)<>3 then raise exception 'D-10 fee evidence entry points are incomplete'; end if;
  foreach executor in array fee_routes loop
    if strpos(pg_get_functiondef(executor),'security.course_fee_writer_key_v1(')=0 then
      raise exception 'D-10 fee route did not join the shared writer scope %',executor;
    end if;
  end loop;
  select p.id into strict provider from catalogue.providers p where p.lifecycle_status='active' order by p.id limit 1;
  if security.course_fee_writer_key_v1(provider) is distinct from security.course_fee_writer_key_v1(provider)
    or security.course_fee_writer_key_v1(provider) is not distinct from security.course_fee_writer_key_v1(gen_random_uuid()) then
    raise exception 'D-10 fee serialisation is not scoped per provider';
  end if;
  if has_table_privilege('authenticated','pipeline.d74_writer_domains','UPDATE')
    or security.pipeline_num_v1('validator.recovery_writes',0)<>0
    or security.pipeline_num_v1('validator.unattended_writes',0)<>0 then
    raise exception 'D-10 changed the validator or public write boundary';
  end if;
  raise exception 'CF-DBTEST-PASSED s1739 exact field owners, shared fee scope, and retained disabled legacy writer with live replacement';
end $test$;
