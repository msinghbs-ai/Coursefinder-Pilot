-- Guards: CF-247 s2329 Cycle-UpdateAllFields, fee lists (UPDATE-CYCLE-V743.md section 7 tests 2, 7 and 8). Run after its own migration, then rolled back.
-- The list and its courses are picked at run time: a registered list whose last verified write is still current, with the rows, quotes and read it was written with. The older copy and the older
-- amounts are made in the test. The container is not called: the rows are the ones it gave.
--   (A) off: a changed amount is left as it is, and the answer is the one of today;
--   (B) on: two changed amounts replaced, each with two receipts, the old value kept and off, the new one on the site's own answer; one change that is too large held by name; a fee that rests on
--       another address untouched; a new value the writer refuses leaves the old one live byte for byte (test 8);
--   (C) the same copy again writes nothing (test 7).
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); x record; reg pipeline.fee_schedule_registrations; a pipeline.evidence_artifacts; v_rows jsonb; v_ctx text; v_old uuid; v_other uuid; v_new uuid; v_c uuid[]; v_was jsonb; v_all jsonb; r jsonb; v_say text[] := '{}'; v_ev bigint; i integer; v_f jsonb;
begin
  if has_function_privilege('authenticated', 'security.fee_list_replace_changed_v1(text,text,integer,text,uuid,text,jsonb)', 'execute') then raise exception '(0) the function is open'; end if;
  -- the list: written by the verified apply, every row's quote prints its course code, the rules it was read under are today's, no key scope
  select e.detail->>'schedule' s, (e.detail #>> '{evidence,id}')::uuid ev, count(*) n into x
    from pipeline.admin_control_events e join pipeline.fee_schedule_registrations g on g.schedule_key = e.detail->>'schedule' and g.state = 'active' and not coalesce(g.capture_only, false) and not coalesce(g.authorised_scope_required, false) and coalesce(g.row_code, 'registry') = 'registry'
    join catalogue.course_fees f on f.id::text = e.detail->>'row_id' and f.status = 'active' and f.evidence_id::text = e.detail #>> '{evidence,id}'
    join catalogue.course_registrations cr on cr.course_id = f.course_id and lower(cr.scheme) = 'cricos' and e.detail->>'quote' like '%' || cr.registration_code || '%'
   where e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified' and not e.detail ? 'audience_companion' and e.detail->>'rules_digest' = security.fee_schedule_rules_digest_v1((e.detail->>'provider_id')::uuid)
   group by 1, 2 having count(*) >= 6 order by max(e.created_at) desc limit 1;
  if x.s is null then raise exception 's2329 setup: no list whose last write is still current'; end if;
  select * into reg from pipeline.fee_schedule_registrations g where g.schedule_key = x.s and g.state = 'active'; select * into a from pipeline.evidence_artifacts z where z.id = x.ev;
  select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('course_cricos', cr.registration_code, 'title', '', 'amount', f.amount, 'quote', e.detail->>'quote', 'rules_digest', e.detail->>'rules_digest', 'read_route', e.detail->'read', 'amount_header', e.detail->>'amount_header')) order by f.course_id),
         min(e.detail->>'year_context'), array_agg(f.course_id order by f.course_id) into v_rows, v_ctx, v_c
    from pipeline.admin_control_events e join catalogue.course_fees f on f.id::text = e.detail->>'row_id' and f.status = 'active' and f.evidence_id = a.id
    join catalogue.course_registrations cr on cr.course_id = f.course_id and lower(cr.scheme) = 'cricos' and e.detail->>'quote' like '%' || cr.registration_code || '%'
   where e.area = 'fees' and e.action = 'pilot_write_v1' and e.detail->>'method' = 'schedule_verified' and e.detail->>'schedule' = x.s and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id);
  -- an older copy of the same address, and a copy of another address
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('b', 64), 'captured_at', a.captured_at - interval '30 days', 'evidence_group_key', null, 'capture_version', null))).* returning id into v_old;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('c', 64), 'source_url', a.source_url || '?another', 'captured_at', a.captured_at - interval '30 days', 'evidence_group_key', null, 'capture_version', null))).* returning id into v_other;
  -- yesterday's values: 1 and 2 five in a hundred lower, 3 half, 4 another address, 5 a value the writer will refuse
  perform set_config('cf.manual_edit', 'on', true);
  for i in 1 .. 5 loop
    update catalogue.course_fees f set amount = round(f.amount * case i when 3 then 0.5 else 0.95 end), evidence_id = case i when 4 then v_other else v_old end where f.course_id = v_c[i] and f.status = 'active' and f.evidence_id = a.id;
  end loop;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(a, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('d', 64), 'source_url', a.source_url || '?newer', 'captured_at', a.captured_at + interval '1 hour', 'evidence_group_key', null, 'capture_version', null))).* returning id into v_new;
  insert into catalogue.course_fees select (jsonb_populate_record(f, jsonb_build_object('id', gen_random_uuid(), 'status', 'superseded', 'amount', f.amount + 777, 'evidence_id', v_new, 'source_fee_key', 'test:s2329'))).* from catalogue.course_fees f where f.course_id = v_c[5] and f.status = 'active' and f.evidence_id = v_old;
  perform set_config('cf.manual_edit', '', true);
  if (select count(*) from catalogue.course_fees f where f.course_id = any (v_c[1:5]) and f.status = 'active' and f.evidence_id in (v_old, v_other)) <> 5 then raise exception 's2329 setup: the older fees did not stand: %', (select jsonb_agg(jsonb_build_array(f.status, f.amount, f.evidence_id)) from catalogue.course_fees f where f.course_id = any (v_c[1:5])); end if;
  select jsonb_agg(to_jsonb(f) order by f.id) into v_all from catalogue.course_fees f where f.course_id = any (v_c);
  select jsonb_agg(to_jsonb(f) order by f.id) into v_was from catalogue.course_fees f where f.course_id = any (v_c[3:5]);

  -- (A)
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, a.id, a.content_hash, v_ctx, v_rows);
  if r->>'reason' is distinct from 'NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS' or r ? 'changed_amounts' or (select jsonb_agg(to_jsonb(f) order by f.id) from catalogue.course_fees f where f.course_id = any (v_c)) is distinct from v_all then raise exception '(A) off, but: %', left(r::text, 600); end if;

  -- (B)
  insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, sort, reason, section, used_by, updated_at) values ('pipeline', 'cycle.update_on', 'test', 'test', 'number', '1'::jsonb, 1, 'test only: rolled back', 'Governance', 'test', now())
  on conflict (toolset_key, key) do update set value = '1'::jsonb;
  select max(id) into v_ev from pipeline.admin_control_events;
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, a.id, a.content_hash, v_ctx, v_rows);
  if r #>> '{changed_amounts,replaced}' is distinct from '2' or r->>'applied' is distinct from '2' or jsonb_array_length(r #> '{changed_amounts,old_out}') <> 2 then raise exception '(B) two replaced: %', left(r::text, 1500); end if;
  if (select count(*) from jsonb_array_elements(r #> '{changed_amounts,held}') h where h.value->>'course_id' = v_c[3]::text and h.value->>'why' = 'CHANGE_TOO_LARGE') <> 1 or (select count(*) from jsonb_array_elements(r #> '{changed_amounts,held}') h where h.value->>'course_id' = v_c[5]::text) <> 1
     or jsonb_array_length(r #> '{changed_amounts,held}') <> 2 then raise exception '(B) the held ones: %', r #> '{changed_amounts,held}'; end if;
  if (select jsonb_agg(to_jsonb(f) order by f.id) from catalogue.course_fees f where f.course_id = any (v_c[3:5])) is distinct from v_was then raise exception '(B) a held course or a fee of another address changed'; end if;
  for i in 1 .. 2 loop
    v_f := (select e.value from jsonb_array_elements(v_rows) with ordinality e(value, n) where e.n = i);
    if (select count(*) from catalogue.course_fees f where f.course_id = v_c[i] and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = reg.fee_year and f.amount = (v_f->>'amount')::numeric and f.evidence_id = a.id) <> 1
       or (select count(*) from catalogue.course_fees f where f.course_id = v_c[i] and f.status = 'superseded' and f.evidence_id = v_old and f.amount <> (v_f->>'amount')::numeric) <> 1
       or (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'fees' and e.action in ('pilot_write_v1', 'fee_slot_replace') and e.detail->>'course_id' = v_c[i]::text) <> 2 then
      raise exception '(B) course %: % receipts %', i, (select jsonb_agg(jsonb_build_array(f.status, f.amount, f.fee_year, f.source_fee_key)) from catalogue.course_fees f where f.course_id = v_c[i]), (select jsonb_agg(e.action) from pipeline.admin_control_events e where e.id > v_ev and e.detail->>'course_id' = v_c[i]::text); end if;
  end loop;
  if (public.website_v3_course((select c.stable_key from catalogue.courses c where c.id = v_c[1])) #>> '{item,tuition,amount}')::numeric is distinct from (v_rows #>> '{0,amount}')::numeric then
    raise exception '(B) the website answer: %', public.website_v3_course((select c.stable_key from catalogue.courses c where c.id = v_c[1])) #> '{item,tuition}'; end if;
  v_say := v_say || format('%s rows of a list; off: nothing; on: 2 replaced, 2 receipts each, new amount on the website answer; held: %s; another address untouched', jsonb_array_length(v_rows), (select string_agg(h.value->>'why', ', ' order by h.value->>'why') from jsonb_array_elements(r #> '{changed_amounts,held}') h));

  -- (C)
  select jsonb_agg(to_jsonb(f) order by f.id) into v_all from catalogue.course_fees f where f.course_id = any (v_c);
  r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, a.id, a.content_hash, v_ctx, v_rows);
  if r->>'applied' is distinct from '0' or r #>> '{changed_amounts,replaced}' is distinct from '0' or (select jsonb_agg(to_jsonb(f) order by f.id) from catalogue.course_fees f where f.course_id = any (v_c)) is distinct from v_all then raise exception '(C) again: %', left(r::text, 800); end if;
  raise exception 'CF-DBTEST-PASSED s2329: %; again: nothing written; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
