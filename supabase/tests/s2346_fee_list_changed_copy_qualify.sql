-- Guards: CF-247 s2346 FeeList-ChangedCopyQualify (COORD-S1 release 582 section 3). Run after its own migration (and s2344's), then rolled back. The switched list and its live fees are picked at
-- run time; the changed copy is a clone of the switched one with other bytes, and its rows are the live fees as the list prints them. The container is not called: its run is a row of its ledger.
--   (A) the trial: refused by name for a list that is not switched, the switched copy itself, an older copy, a copy that is no longer the newest, a copy of another address, a build that is not
--       the confirmed one; allowed for the newest changed copy, under the switch's own registration, rules and build;
--   (B) the comparison: all equal passes; one amount moved a little passes and is named; one moved too far, more than half moved a little, too many courses missing, a code twice, a row whose quote does not hold its amount, a
--       code of no digits, no "international", another registration, and a read that is not on the ledger hold the whole copy, each by its name; nothing is written by any of them;
--   (C) taken: the switch names the new copy, the old copy is now the changed one, one receipt with both copies, no fee moves; the way back restores the switch as it was, and the copy is not taken again.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_say text[] := '{}'; p pipeline.untether_read_pointers; reg pipeline.fee_schedule_registrations; ev pipeline.evidence_artifacts; v_owner uuid; v_new uuid; v_sha text := encode(sha256(convert_to('s2346 ' || gen_random_uuid(), 'UTF8')), 'hex');
  v_rows jsonb; v_n int; r jsonb; rd jsonb; v_req text := gen_random_uuid()::text; v_ctx text; k record; v_t jsonb; v_fees text; v_ptr jsonb; v_ev bigint; v_in jsonb; v_rd jsonb; v_c text; v_other uuid;
begin
  select x.* into p from pipeline.untether_read_pointers x join pipeline.fee_schedule_registrations f on f.schedule_key = x.subject_key and f.state = 'active' and f.row_code = 'registry' and not coalesce(f.authorised_scope_required, false)
    join lateral (select count(*) n from catalogue.course_fees c join pipeline.evidence_artifacts e on e.id = c.evidence_id and e.source_url = f.url where c.status = 'active' and c.fee_year = f.fee_year and c.audience = 'international' and c.fee_type = 'provider_current_tuition') l on l.n >= 25
   where x.route = 'core' and x.operation = 'fee_schedule_block' order by x.reader_build = security.reader_build_intended_v1()->>'build' desc, l.n desc, x.subject_key limit 1;
  if p.subject_key is null then raise exception 's2346 setup: no switched list with 25 live fees'; end if;
  if p.reader_build is distinct from security.reader_build_intended_v1()->>'build' then  -- after a new reader build the lists are switched again one by one: here, for this test only
    update pipeline.untether_read_pointers x set reader_build = security.reader_build_intended_v1()->>'build' where x.operation = p.operation and x.subject_kind = p.subject_kind and x.subject_key = p.subject_key;
    select x.* into strict p from pipeline.untether_read_pointers x where x.operation = p.operation and x.subject_kind = p.subject_kind and x.subject_key = p.subject_key;
    v_say := v_say || 'setup: no list is switched on the confirmed build today, one was set to it'::text;
  end if;
  select * into strict reg from pipeline.fee_schedule_registrations f where f.schedule_key = p.subject_key;
  select pr.provider_id into strict v_owner from catalogue.provider_registrations pr where pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(reg.provider_cricos)) limit 1;
  select e.* into strict ev from pipeline.evidence_artifacts e where e.source_url = reg.url and e.content_hash = p.copy_digest and e.storage_path is not null order by e.captured_at desc limit 1;
  select jsonb_agg(jsonb_build_object('course_cricos', z.code, 'title', '', 'amount', z.amount, 'quote', z.code || ' | $' || to_char(z.amount, 'FM999,999')) order by z.code), count(*) into v_rows, v_n from (
    select distinct on (f.course_id) f.course_id, trim_scale(f.amount) amount, upper(btrim(cr.registration_code)) code from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active' and c.provider_id = v_owner
      join pipeline.evidence_artifacts e on e.id = f.evidence_id and e.source_url = reg.url join catalogue.course_registrations cr on cr.course_id = f.course_id and lower(cr.scheme) = 'cricos'
     where f.status = 'active' and f.fee_year = reg.fee_year and f.audience = 'international' and f.fee_type = 'provider_current_tuition' and security.fee_basis_family_v1(f.basis) = security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(reg), 'year'))
       and (coalesce(cardinality(reg.codes), 0) = 0 or upper(btrim(cr.registration_code)) = any (reg.codes)) order by f.course_id, cr.registration_code) z;
  v_ctx := 'International tuition fees ' || reg.fee_year || ' per year';
  select md5(jsonb_agg(to_jsonb(f) order by f.id)::text) into v_fees from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = v_owner;
  select max(id) into v_ev from pipeline.admin_control_events;

  -- (A)
  if security.fee_list_copy_trial_v1('a list nobody switched', ev.id, v_sha)->>'reason' <> 'LIST_NOT_SWITCHED' then raise exception '(A) a list that is not switched'; end if;
  if security.fee_list_copy_trial_v1(p.subject_key, ev.id, p.copy_digest)->>'reason' <> 'COPY_NOT_CHANGED' then raise exception '(A) the switched copy itself'; end if;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(ev, jsonb_build_object('id', gen_random_uuid(), 'content_hash', v_sha, 'captured_at', ev.captured_at - interval '1 day', 'evidence_group_key', null, 'capture_version', null))).* returning id into v_new;
  if security.fee_list_copy_trial_v1(p.subject_key, v_new, v_sha)->>'reason' <> 'NOT_NEWER_THAN_THE_SWITCHED_COPY' then raise exception '(A) an older copy: %', security.fee_list_copy_trial_v1(p.subject_key, v_new, v_sha); end if;
  update pipeline.evidence_artifacts set captured_at = now() where id = v_new;
  begin
    insert into pipeline.evidence_artifacts select (jsonb_populate_record(ev, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('9', 64), 'captured_at', now() + interval '1 minute', 'evidence_group_key', null, 'capture_version', null))).*;
    if security.fee_list_copy_trial_v1(p.subject_key, v_new, v_sha)->>'reason' <> 'A_NEWER_COPY_IS_STORED' then raise exception '(A) not the newest'; end if;
    raise exception 's2346 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  begin
    update pipeline.evidence_artifacts set source_url = source_url || '?another' where id = v_new;
    if security.fee_list_copy_trial_v1(p.subject_key, v_new, v_sha)->>'reason' <> 'NOT_A_READABLE_COPY_OF_THIS_LIST' then raise exception '(A) another address'; end if;
    raise exception 's2346 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  begin
    update pipeline.untether_read_pointers set reader_build = 'another' where operation = p.operation and subject_kind = p.subject_kind and subject_key = p.subject_key;
    if security.fee_list_copy_trial_v1(p.subject_key, v_new, v_sha)->>'reason' <> 'SWITCH_NOT_ON_THE_CONFIRMED_BUILD' then raise exception '(A) another build'; end if;
    raise exception 's2346 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  v_t := public.svc_fee_list_copy_trial_v1(p.subject_key, v_new, v_sha);
  if v_t->>'ok' <> 'true' or v_t->>'registration' <> p.registration or v_t->>'rule_set_version' <> p.rule_set_version or v_t->>'build' <> p.reader_build or v_t->>'switched_copy' <> p.copy_digest then raise exception '(A) the trial: %', v_t; end if;
  v_say := v_say || format('(A) %s: 6 refusals by name, the newest changed copy may be tried', p.subject_key);

  -- (B)
  rd := jsonb_build_object('build', p.reader_build, 'rule_digest', p.rule_set_version, 'registration', p.registration, 'request_id', v_req, 'rows', v_n);
  if security.fee_list_copy_check_v1(p.subject_key, v_new, v_sha, rd, v_ctx, v_rows)->'why' <> '["READ_NOT_ON_LEDGER"]'::jsonb then raise exception '(B) a read that is not on the ledger: %', left(security.fee_list_copy_check_v1(p.subject_key, v_new, v_sha, rd, v_ctx, v_rows)::text, 1500); end if;
  insert into pipeline.cloudflare_reader_runs select (jsonb_populate_record(k0, jsonb_build_object('id', gen_random_uuid(), 'evidence_id', v_new, 'status', 'done', 'started_at', now(), 'finished_at', now(),
      'result', jsonb_build_object('route', 'fee_schedule_block', 'verdict', 'ok', 'build', p.reader_build, 'request_id', v_req, 'rows', v_n)))).* from pipeline.cloudflare_reader_runs k0 where k0.id = (select y.id from pipeline.cloudflare_reader_runs y order by y.started_at desc limit 1);
  r := public.svc_fee_list_copy_take_v1(p.subject_key, v_new, v_sha, rd, v_ctx, v_rows);
  if r->>'passed' <> 'true' or r->>'taken' <> 'false' or (r->>'live')::int < v_n or (r->>'same')::int <> v_n or r->'moved_too_far' <> '[]'::jsonb then raise exception '(B) all equal: %', left(r::text, 1500); end if;
  for k in select * from (values ('a little', true, null), ('half', true, null), ('most', false, 'MOST_AMOUNTS_CHANGED'), ('too far', false, 'AMOUNT_MOVED_TOO_FAR'), ('missing', false, 'COURSES_MISSING_FROM_COPY'), ('twice', false, 'ROW_NOT_BOUND_BY_CODE'), ('quote', false, 'ROW_NOT_BOUND_BY_CODE'), ('no code', false, 'ROW_NOT_BOUND_BY_CODE'),
                                 ('audience', false, 'YEAR_FEE_OR_AUDIENCE_NOT_PRINTED'), ('year', false, 'YEAR_FEE_OR_AUDIENCE_NOT_PRINTED'), ('registration', false, 'READ_UNDER_ANOTHER_PROOF'), ('more rows', false, 'READ_NOT_ON_LEDGER'), ('unknown code', true, null)) z(what, pass, why) loop
    v_in := v_rows; v_rd := rd; v_c := v_ctx;
    case k.what
      when 'a little' then v_in := jsonb_set(v_in, '{0}', (v_in->0) || jsonb_build_object('amount', (v_in #>> '{0,amount}')::numeric + 100, 'quote', (v_in #>> '{0,course_cricos}') || ' | $' || to_char((v_in #>> '{0,amount}')::numeric + 100, 'FM999,999')));
      when 'half', 'most' then  -- every fee of the first half (and one more) moved by four per cent, as when the reading slips to another year's column
        select jsonb_agg(case when z.n <= v_n / 2 + (k.what = 'most')::int then z.value || jsonb_build_object('amount', ceil((z.value->>'amount')::numeric * 1.04), 'quote', (z.value->>'course_cricos') || ' | $' || to_char(ceil((z.value->>'amount')::numeric * 1.04), 'FM999,999')) else z.value end order by z.n)
          into v_in from jsonb_array_elements(v_rows) with ordinality z(value, n);
      when 'too far' then v_in := jsonb_set(v_in, '{0}', (v_in->0) || jsonb_build_object('amount', floor((v_in #>> '{0,amount}')::numeric / 2), 'quote', (v_in #>> '{0,course_cricos}') || ' | $' || to_char(floor((v_in #>> '{0,amount}')::numeric / 2), 'FM999,999')));
      when 'missing' then select jsonb_agg(z.value) into v_in from jsonb_array_elements(v_rows) with ordinality z(value, n) where z.n > ceil(v_n * 0.1);
      when 'twice' then v_in := jsonb_set(v_in, '{1}', v_in->0);
      when 'quote' then v_in := jsonb_set(v_in, '{0,quote}', to_jsonb((v_in #>> '{0,course_cricos}') || ' | $1'));
      when 'no code' then v_in := jsonb_set(v_in, '{0,course_cricos}', '"ABC"');
      when 'audience' then v_c := 'Tuition fees ' || reg.fee_year || ' per year';
      when 'year' then v_c := 'International tuition fees ' || (reg.fee_year - 1) || ' per year';
      when 'registration' then v_rd := rd || jsonb_build_object('registration', repeat('1', 64));
      when 'more rows' then v_rd := rd || jsonb_build_object('rows', v_n - 1);
      else v_in := jsonb_set(v_in, '{0}', '{"course_cricos": "999999Z", "title": "", "amount": 20000, "quote": "999999Z | $20,000"}'::jsonb); end case;
    r := public.svc_fee_list_copy_take_v1(p.subject_key, v_new, v_sha, v_rd, v_c, v_in, null, not k.pass);  -- asked to take it wherever it must be held
    if (r->>'passed')::boolean is distinct from k.pass or r->>'taken' <> 'false' or (k.why is not null and not r->'why' ? k.why) then raise exception '(B) %: %', k.what, left(r::text, 1500); end if;
    if k.what = 'most' and (r->'why' <> '["MOST_AMOUNTS_CHANGED"]'::jsonb or r->'moved_too_far' <> '[]'::jsonb) then raise exception '(B) most amounts, each a little: %', left(r::text, 1500); end if;
    if k.what = 'a little' and (jsonb_array_length(r->'changed') <> 1 or (r->>'same')::int <> v_n - 1) then raise exception '(B) the small change is not named: %', left(r::text, 1500); end if;
    if k.what = 'unknown code' and (r->'no_course' <> '["999999Z"]'::jsonb or jsonb_array_length(r->'missing') < 1) then raise exception '(B) a code with no course is not named: %', left(r::text, 1500); end if;
  end loop;
  select to_jsonb(x) into v_ptr from pipeline.untether_read_pointers x where x.operation = p.operation and x.subject_kind = p.subject_kind and x.subject_key = p.subject_key;
  if v_ptr is distinct from to_jsonb(p) or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.action = 'fee_list_copy_taken') then raise exception '(B) a held copy moved the switch or left a receipt'; end if;
  v_say := v_say || format('(B) %s rows: equal, one small change, half the amounts by 4 per cent and one unknown code pass; more than half by 4 per cent, 9 other faults and a read without its run hold the copy by name; the switch did not move', v_n);

  -- (C)
  r := public.svc_fee_list_copy_take_v1(p.subject_key, v_new, v_sha, rd, v_ctx, v_rows, '{"ranges": []}'::jsonb, true);
  if r->>'taken' <> 'true' or r->>'cutover' is null then raise exception '(C) not taken: %', left(r::text, 1500); end if;
  if public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, v_sha, p.registration, p.rule_set_version)->>'route' <> 'core' or public.svc_untether_read_route_v1(p.operation, p.subject_kind, p.subject_key, p.copy_digest, p.registration, p.rule_set_version)->>'why' <> 'COPY_CHANGED' then
    raise exception '(C) the switch does not name the new copy'; end if;
  if not exists (select 1 from pipeline.admin_control_events e where e.id = (r->>'receipt')::bigint and e.detail #>> '{before,sha256}' = p.copy_digest and e.detail #>> '{after,sha256}' = v_sha and e.detail->>'cutover' = r->>'cutover') then raise exception '(C) the receipt'; end if;
  if v_fees is distinct from (select md5(jsonb_agg(to_jsonb(f) order by f.id)::text) from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where c.provider_id = v_owner) then raise exception '(C) a fee moved'; end if;
  perform security.untether_cutover_rollback_v1((r->>'cutover')::bigint, 'rolled-back test s2346', 'test');
  select to_jsonb(x) - 'updated_at' into v_ptr from pipeline.untether_read_pointers x where x.operation = p.operation and x.subject_kind = p.subject_kind and x.subject_key = p.subject_key;
  if v_ptr is distinct from to_jsonb(p) - 'updated_at' then raise exception '(C) the way back: %', v_ptr; end if;
  r := public.svc_fee_list_copy_take_v1(p.subject_key, v_new, v_sha, rd, v_ctx, v_rows, null, true);
  if r->>'passed' <> 'false' or not r->'why' ? 'COPY_TAKEN_BACK_BEFORE' then raise exception '(C) a copy taken back is taken again: %', left(r::text, 600); end if;
  v_say := v_say || '(C) taken with one receipt, no fee moved, the way back restores the switch, and the copy is not taken again'::text;
  raise exception 'CF-DBTEST-PASSED s2346: %', array_to_string(v_say, ' | ');
end $t$;
