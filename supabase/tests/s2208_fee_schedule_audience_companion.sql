-- CF-247 s2208 FeeSchedule-AudienceCompanion (COORD-S1 release 261 §2), rolled back. No university, registration, evidence id, address or code is written
-- here: the fixture is a live registration and a held stored copy of another page on the same host, found by query.
--   (A) set: a held copy on the provider's own site, another page than the list, a one-line quote and a reason: stored, logged with before and after,
--       and read back by the reader's read (held, own site);
--   (B) refused: the list's own copy; a copy that is not held; an empty reason; a quote that is not one short line;
--   (C) clear: nothing set afterwards, logged with the before;
--   (D) the migration set no companion on any registration.
-- Each case is undone by its own raised marker; the run ends with CF-DBTEST-PASSED (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c record; c_ev uuid; fx record; r jsonb; v_n0 bigint; v_n1 bigint; v_list uuid; v_e text := '';
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2208 (0): the validator md5 changed'; end if;
  -- (D)
  if exists (select 1 from pipeline.fee_schedule_registrations where audience_companion is not null) then raise exception 's2208 (D): a companion is already set'; end if;

  for c in select rg.schedule_key, rg.fee_year, rg.url, rg.provider_cricos from pipeline.fee_schedule_registrations rg
             where rg.state = 'active' and rg.url ~ '^[a-z]+://[^/]+/' order by rg.schedule_key loop
    select e.id into c_ev from pipeline.evidence_artifacts e
     where lower(e.source_url) like lower(substring(c.url from '^[a-z]+://[^/]+/')) || '%' and e.source_url is distinct from c.url
       and e.valid_to is null and coalesce(e.storage_path, '') <> '' and e.content_hash ~ '^[0-9a-f]{64}$'
     order by e.id limit 1;
    if c_ev is not null and public.svc_provider_url_own_v1(c.provider_cricos, (select e.source_url from pipeline.evidence_artifacts e where e.id = c_ev)) then
      select c.schedule_key, c.fee_year, c.url, c.provider_cricos, c_ev ev into fx; exit;
    end if;
    c_ev := null;
  end loop;
  if c_ev is null then raise exception 's2208: no registration with a held own-site copy of another page today (fixture)'; end if;
  select e.id into v_list from pipeline.evidence_artifacts e where e.source_url = fx.url and e.valid_to is null and coalesce(e.storage_path, '') <> ''
     and e.content_hash ~ '^[0-9a-f]{64}$' order by e.captured_at desc limit 1;

  -- (A) set
  begin
    select count(*) into v_n0 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_audience_companion_set' and target = fx.schedule_key;
    r := security.fee_schedule_audience_companion_set_v1(fx.schedule_key, fx.fee_year, fx.ev, '  International students   pay the fees in this list.  ', 's2208 test', 's2208 test');
    select count(*) into v_n1 from pipeline.admin_control_events where area = 'fees' and action = 'fee_schedule_audience_companion_set' and target = fx.schedule_key;
    if v_n1 <> v_n0 + 1 or r->'audience_companion'->>'quote' is distinct from 'International students pay the fees in this list.' then
      raise exception 's2208 (A): not stored once with the quote on one line: %', r; end if;
    if not exists (select 1 from pipeline.fee_schedule_registrations g where g.schedule_key = fx.schedule_key and g.fee_year = fx.fee_year
                     and g.audience_companion->>'evidence_id' = fx.ev::text and g.audience_companion->>'reason' = 's2208 test') then
      raise exception 's2208 (A): the registration does not carry the companion'; end if;
    r := public.svc_fee_schedule_audience_companion_v1(fx.schedule_key, fx.fee_year);
    if r->>'evidence_id' is distinct from fx.ev::text or (r->>'held')::boolean is not true or (r->>'own_site')::boolean is not true or coalesce(r->>'storage_path', '') = '' then
      raise exception 's2208 (A): the reader''s read is wrong: %', r; end if;
    if not exists (select 1 from pipeline.admin_control_events e where e.area = 'fees' and e.action = 'fee_schedule_audience_companion_set' and e.target = fx.schedule_key
                     and e.detail->'before' = 'null'::jsonb and e.detail->'after'->>'evidence_id' = fx.ev::text) then
      raise exception 's2208 (A): the log has no before and after'; end if;
    -- (C) clear
    r := security.fee_schedule_audience_companion_set_v1(fx.schedule_key, fx.fee_year, null, null, 's2208 test clear', 's2208 test');
    if exists (select 1 from pipeline.fee_schedule_registrations g where g.schedule_key = fx.schedule_key and g.audience_companion is not null)
       or public.svc_fee_schedule_audience_companion_v1(fx.schedule_key, fx.fee_year) is not null then
      raise exception 's2208 (C): clearing left a companion: %', r; end if;
    if not exists (select 1 from pipeline.admin_control_events e where e.area = 'fees' and e.action = 'fee_schedule_audience_companion_set' and e.target = fx.schedule_key
                     and e.detail->'before'->>'evidence_id' = fx.ev::text and e.detail->'after' = 'null'::jsonb) then
      raise exception 's2208 (C): the clear was not logged with its before'; end if;
    raise exception 's2208-undo';
  exception when others then if sqlerrm <> 's2208-undo' then raise; end if;
  end;

  -- (B) refusals
  if v_list is not null then
    begin
      r := security.fee_schedule_audience_companion_set_v1(fx.schedule_key, fx.fee_year, v_list, 'International students pay the fees in this list.', 's2208 test', 's2208 test');
      raise exception 's2208 (B): the list''s own copy was accepted: %', r;
    exception when others then if sqlerrm not like 'AUDIENCE_COMPANION_IS_THE_LIST%' then raise; end if;
    end;
  else
    v_e := v_e || ' | (B) no held copy of the list itself today: the list-copy refusal is guarded by the spec';
  end if;
  begin
    update pipeline.evidence_artifacts set valid_to = now() where id = fx.ev;  -- test only: stands for a closed copy
    r := security.fee_schedule_audience_companion_set_v1(fx.schedule_key, fx.fee_year, fx.ev, 'International students pay the fees in this list.', 's2208 test', 's2208 test');
    raise exception 's2208 (B): a copy that is not held was accepted: %', r;
  exception when others then if sqlerrm not like 'AUDIENCE_COMPANION_COPY_NOT_HELD%' then raise; end if;
  end;
  begin
    r := security.fee_schedule_audience_companion_set_v1(fx.schedule_key, fx.fee_year, fx.ev, 'International students pay the fees in this list.', '  ', 's2208 test');
    raise exception 's2208 (B): an empty reason was accepted';
  exception when others then if sqlerrm not like 'INVALID_INPUT: give a reason%' then raise; end if;
  end;
  begin
    r := security.fee_schedule_audience_companion_set_v1(fx.schedule_key, fx.fee_year, fx.ev, 'short', 's2208 test', 's2208 test');
    raise exception 's2208 (B): a quote that is not a line was accepted';
  exception when others then if sqlerrm not like 'INVALID_INPUT: the verbatim line%' then raise; end if;
  end;
  if exists (select 1 from pipeline.fee_schedule_registrations where audience_companion is not null) then raise exception 's2208 (B): a refusal stored a companion'; end if;

  raise exception 'CF-DBTEST-PASSED s2208 (fixture list %, copy %)%', left(fx.schedule_key, 6), left(fx.ev::text, 8), v_e;
end $t$;
