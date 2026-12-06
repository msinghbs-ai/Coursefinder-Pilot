-- Capture and auth proof in a rolled-back transaction.
do $test$
declare
  current_stamp timestamptz:=date_trunc('hour',now(),'UTC')+interval '40 minutes';
  expected bigint;
  counted bigint;
  snapshot pipeline.brain_streams_hourly;
begin
  select count(*) into expected from catalogue.courses c join catalogue.providers p on p.id=c.provider_id
    join ref.countries k on k.id=p.country_id where c.lifecycle_status='active' and k.iso_alpha2='AU';
  perform security.brain_streams_capture_v1(current_stamp);
  perform security.brain_streams_capture_v1(current_stamp-interval '1 minute');
  select * into strict snapshot from pipeline.brain_streams_hourly
    where hour=date_trunc('hour',current_stamp,'UTC');
  select sum((item->>'courses')::bigint) into counted from jsonb_array_elements(snapshot.types) item;
  if expected=0 or counted is distinct from expected or snapshot.observed_at is distinct from current_stamp
    or jsonb_array_length(snapshot.types)=0
    or exists (
      select from jsonb_array_elements(snapshot.types) t
      where jsonb_typeof(t->'fields') is distinct from 'object'
        or not (t->'fields' ?& array['fees','intakes','entry','links','english','description'])
        or exists(select from jsonb_each_text(t->'fields') f where f.value::bigint not between 0 and (t->>'courses')::bigint)
    ) then raise exception 'Streams snapshot differs from the AU denominator, field bounds or capture order'; end if;

  perform set_config('request.jwt.claim.sub','',true);
  perform set_config('request.jwt.claims','{}',true);
  begin
    perform public.admin_brain_streams_v1();
    raise exception 'Unsigned Streams caller unexpectedly passed';
  exception when insufficient_privilege then
    if sqlerrm<>'Signed Platform Admin required' then raise; end if;
  end;
  begin
    perform public.admin_brain_onboarding_v1();
    raise exception 'Unsigned Onboarding caller unexpectedly passed';
  exception when insufficient_privilege then
    if sqlerrm<>'Signed Platform Admin required' then raise; end if;
  end;
  if has_function_privilege('anon','public.admin_brain_streams_v1()','EXECUTE')
    or not has_function_privilege('authenticated','public.admin_brain_streams_v1()','EXECUTE') then
    raise exception 'Streams uses the wrong public grant';
  end if;
end $test$;
do $done$ begin raise exception 'CF-DBTEST-PASSED s1699 (AU scope, snapshot idempotence and signed Admin contracts)'; end $done$;
