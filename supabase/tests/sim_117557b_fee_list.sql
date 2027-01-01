-- Guards: CF-247 s2329 Cycle-UpdateAllFields, fee lists (UPDATE-CYCLE-V743.md section 7 tests 2, 7 and 8). Run after its own migration, then rolled back.
-- The list and its courses are picked at run time: a registered list whose last verified write is still current, with the rows, quotes and read it was written with. The older copy and the older
-- amounts are made in the test. The container is not called: the rows are the ones it gave.
--   (A) off: a changed amount is left as it is, and the answer is the one of today;
--   (B) on: two changed amounts replaced, each with two receipts, the old value kept and off, the new one on the site's own answer; one change that is too large held by name; a fee that rests on
--       another address untouched; a new value the writer refuses leaves the old one live byte for byte (test 8);
--   (C) the same copy again writes nothing (test 7);
--   (D) a course that the list prints with two amounts, one of them the live one, is held in both orders of its rows: no receipt, no change, the same answer in both feeds; its sibling with one changed
--       amount is replaced in the same call, in both feeds.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); x record; reg pipeline.fee_schedule_registrations; a pipeline.evidence_artifacts; v_rows jsonb; v_ctx text; v_old uuid; v_other uuid; v_new uuid; v_c uuid[]; v_was jsonb; v_all jsonb; r jsonb; v_say text[] := '{}'; v_ev bigint; i integer; v_f jsonb; v_two jsonb;
begin
  if has_function_privilege('authenticated', 'security.fee_list_replace_changed_v1(text,text,integer,text,uuid,text,jsonb)', 'execute') then raise exception '(0) the function is open'; end if;
  -- the list: written by the verified apply, every row's quote prints its course code, the rules it was read under are today's, no key scope
  with w as materialized (select e.detail->>'schedule' s, (e.detail #>> '{evidence,id}')::uuid ev, count(*) n, max(e.created_at) at_, min(e.detail->>'provider_id') p, min(e.detail->>'rules_digest') d, bool_or(e.detail ? 'audience_companion' or e.detail ? 'own_code' or e.detail ? 'group') other
                            from pipeline.admin_control_events e where e.area = 'fees' and e.action = 'pilot_write_v1' and e.created_at > now() - interval '30 days' and e.detail->>'method' = 'schedule_verified' group by 1, 2 having count(*) >= 6)
  select w.s, w.ev, w.n into x from w join pipeline.fee_schedule_registrations g on g.schedule_key = w.s and g.state = 'active' and not coalesce(g.capture_only, false) and not coalesce(g.authorised_scope_required, false) and coalesce(g.row_code, 'registry') = 'registry'
   where not w.other and exists (select 1 from pipeline.admin_control_events y where y.area = 'fees' and y.action = 'pilot_write_v1' and y.detail->>'schedule' = w.s and y.detail #>> '{evidence,id}' = w.ev::text and y.detail #>> '{read,evidence_id}' = w.ev::text) and w.d = security.fee_schedule_rules_digest_v1(w.p::uuid) and (select count(*) from catalogue.course_fees f where f.evidence_id = w.ev and f.status = 'active') >= 6 order by w.at_ desc limit 1;
  if x.s is null then raise exception 's2329 setup: no list whose last write is still current'; end if;
  select * into reg from pipeline.fee_schedule_registrations g where g.schedule_key = x.s and g.state = 'active'; select * into a from pipeline.evidence_artifacts z where z.id = x.ev;
  with w as materialized (select distinct on (e.detail->>'course_id') (e.detail->>'row_id')::uuid row_id, e.detail d from pipeline.admin_control_events e where e.area = 'fees' and e.action = 'pilot_write_v1' and e.created_at > now() - interval '30 days' and e.detail->>'method' = 'schedule_verified' and e.detail->>'schedule' = x.s
                            and e.detail #>> '{evidence,id}' = x.ev::text order by e.detail->>'course_id', e.id desc),
       m as (select w.d->'read' rd from w group by 1 order by count(*) desc limit 1)  -- the rows of one read, as the apply asks
  select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('course_cricos', cr.registration_code, 'title', '', 'amount', f.amount, 'quote', w.d->>'quote', 'rules_digest', w.d->>'rules_digest', 'read_route', w.d->'read', 'amount_header', w.d->>'amount_header')) order by f.course_id),
         min(w.d->>'year_context'), array_agg(f.course_id order by f.course_id) into v_rows, v_ctx, v_c
    from w join m on w.d->'read' is not distinct from m.rd join catalogue.course_fees f on f.id = w.row_id and f.status = 'active' and f.evidence_id = a.id
    join catalogue.course_registrations cr on cr.course_id = f.course_id and lower(cr.scheme) = 'cricos' and position(cr.registration_code in w.d->>'quote') > 0
   where not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id);
  if coalesce(cardinality(v_c), 0) < 6 then raise exception 's2329 setup: % rows of list %', cardinality(v_c), left(x.s, 12); end if;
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

  -- (D)
  for i in 1 .. 2 loop
    begin
      perform set_config('cf.manual_edit', 'on', true);
      update catalogue.course_fees f set evidence_id = v_old, amount = case when f.course_id = v_c[2] then round(f.amount * 0.95) else f.amount end where f.course_id in (v_c[2], v_c[6]) and f.status = 'active' and f.evidence_id = a.id;
      perform set_config('cf.manual_edit', '', true);
      v_f := v_rows->5; v_f := v_f || jsonb_build_object('amount', (v_f->>'amount')::numeric + 1000, 'quote', regexp_replace(replace(v_f->>'quote', ',', ''), trunc((v_f->>'amount')::numeric)::text, (trunc((v_f->>'amount')::numeric) + 1000)::text));
      select jsonb_agg(to_jsonb(f) order by f.id) into v_was from catalogue.course_fees f where f.course_id = v_c[6];
      select jsonb_build_array(public.website_v3_course(c.stable_key) #> '{item,tuition}', public.zoho_v3_course(c.stable_key, null) #> '{item,tuition}') into v_two from catalogue.courses c where c.id = v_c[6];
      select max(id) into v_ev from pipeline.admin_control_events;
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, a.id, a.content_hash, v_ctx,
             case i when 1 then v_rows || jsonb_build_array(v_f) else jsonb_build_array(v_f) || v_rows end);
      if (select h.value->>'why' from jsonb_array_elements(r #> '{changed_amounts,held}') h where h.value->>'course_id' = v_c[6]::text) is distinct from 'LISTED_WITH_TWO_AMOUNTS' then raise exception '(D) order %: the two amounts are not held: %', i, left(r::text, 900); end if;
      if (select jsonb_agg(to_jsonb(f) order by f.id) from catalogue.course_fees f where f.course_id = v_c[6]) is distinct from v_was
         or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.area = 'fees' and e.detail->>'course_id' = v_c[6]::text)
         or (select jsonb_build_array(public.website_v3_course(c.stable_key) #> '{item,tuition}', public.zoho_v3_course(c.stable_key, null) #> '{item,tuition}') from catalogue.courses c where c.id = v_c[6]) is distinct from v_two then raise exception '(D) order %: the held course changed', i; end if;
      if r #>> '{changed_amounts,replaced}' is distinct from '1' or (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.area = 'fees' and e.action in ('pilot_write_v1', 'fee_slot_replace') and e.detail->>'course_id' = v_c[2]::text) <> 2
         or exists (select 1 from catalogue.courses c cross join lateral (values (public.website_v3_course(c.stable_key)), (public.zoho_v3_course(c.stable_key, null))) y(j) where c.id = v_c[2] and (y.j #>> '{item,tuition,amount}')::numeric is distinct from (v_rows #>> '{1,amount}')::numeric) then
        raise exception '(D) order %: the sibling: %', i, left(r::text, 900); end if;
      raise exception 's2329 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
  end loop;
  v_say := v_say || 'two amounts for one course, one of them the live one: held in both row orders, no receipt, same in both feeds; its sibling replaced, new in both feeds'::text;
  raise exception 'CF-DBTEST-PASSED s2329: %; again: nothing written; % s', array_to_string(v_say, '; '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
