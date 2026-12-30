-- Guards: CF-247 s2313 OpsAnswer-BuildIdentity (COORD-S1 release 502 section 1). Run after the migration in one transaction, then rolled back. The signed answers are made here: the database checks
-- the form of a signature only; the callers verify it (tests/uat/cf-247-s2313-ops-answer-build-identity-contract.spec.mjs).
--   (1) no code recorded: an answer that names an image code is refused as today, one that names the build is taken; no code is handed to the callers;
--   (2) recording: only the confirmed build, 16 hex characters, with the deploy run and a reason; it is logged; (3) with it: the right code is stored under the confirmed build, a wrong code is
--   refused; both callers get the code, the fee route only on the core route; (4) another build confirmed: its confirmation has no code, and the earlier build's code is refused.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_ev uuid; v_ref jsonb; v_a jsonb; r jsonb; v_code text := 'abcdef0123456789'; v_n int; v_no int := 0; v_u uuid; x record; v_id bigint;
begin
  if v_build is null then raise exception 's2313: no reader build is confirmed'; end if;
  select e.id into v_ev from pipeline.evidence_artifacts e where e.storage_path is not null limit 1;
  v_ref := jsonb_build_object('kind', 's2313_test', 'key', 's2313', 'copy', repeat('a', 64), 'registration', repeat('d', 64), 'rules', repeat('b', 64));
  v_a := jsonb_build_object('ok', true, 'op', 'term_row_deadline', 'build', v_code, 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb, 'evidence_sha256', repeat('a', 64),
           'request', jsonb_build_object('evidence_id', v_ev), 'result', jsonb_build_object('hold', 'no_scope'), 'spans', '[]'::jsonb);
  -- (1)
  r := public.svc_untether_op_answer_store_v1('term_row_deadline', v_ev, v_ref, v_a, 's2313 test');
  if r ->> 'reason' is distinct from 'BUILD_NOT_CONFIRMED' then raise exception 's2313 (1): an image code is taken with none recorded: %', r; end if;
  if security.reader_build_image_code_v1() is not null then raise exception 's2313 (1): a code is answered'; end if;
  r := public.svc_untether_op_answer_store_v1('term_row_deadline', v_ev, v_ref || jsonb_build_object('registration', repeat('e', 64)), v_a || jsonb_build_object('build', v_build), 's2313 test');
  if r -> 'stored' is distinct from 'true'::jsonb then raise exception 's2313 (1): an answer naming the build is refused: %', r; end if;
  -- (2)
  for x in select * from (values ('ffffffffffff', v_code, 'run', 'why'), (v_build, 'abc', 'run', 'why'), (v_build, v_code, ' ', 'why'), (v_build, v_code, 'run', null), (null, v_code, 'run', 'why')) q(b, c, e, w) loop
    begin perform security.reader_build_image_code_set_v1(x.b, x.c, x.e, x.w); raise exception 's2313 (2): accepted %', to_jsonb(x) using errcode = 'P0002';
    exception when sqlstate '22023' then v_no := v_no + 1; end;
  end loop;
  r := security.reader_build_image_code_set_v1(v_build, v_code, 'deploy run of the test', 's2313 rolled-back proof');
  if r ->> 'image_code' <> v_code or not exists (select 1 from pipeline.admin_control_events a where a.area = 'reader' and a.action = 'build_image_code' and a.target = r ->> 'confirmation' and a.detail ->> 'after' = v_code) then
    raise exception 's2313 (2): not recorded or not logged: %', r; end if;
  -- (3)
  r := public.svc_untether_op_answer_store_v1('term_row_deadline', v_ev, v_ref, v_a || '{"build":"0000000000000000"}', 's2313 test');
  if r ->> 'reason' is distinct from 'BUILD_NOT_CONFIRMED' then raise exception 's2313 (3): a wrong code is taken: %', r; end if;
  r := public.svc_untether_op_answer_store_v1('term_row_deadline', v_ev, v_ref, v_a - 'build', 's2313 test');
  if r ->> 'reason' is distinct from 'BUILD_NOT_CONFIRMED' then raise exception 's2313 (3): an answer without a build is taken: %', r; end if;
  r := public.svc_untether_op_answer_store_v1('term_row_deadline', v_ev, v_ref, v_a, 's2313 test');
  select count(*) into v_n from pipeline.untether_op_answers a where a.registration = repeat('d', 64) and a.reader_build = v_build and a.answer ->> 'build' = v_code;
  if r -> 'stored' is distinct from 'true'::jsonb or v_n <> 1 then raise exception 's2313 (3): the right code is not stored under the confirmed build: % (%)', r, v_n; end if;
  select c.provider_id into v_u from catalogue.courses c where c.lifecycle_status = 'active' limit 1;
  r := public.svc_untether_op_requests_v1('term_row_deadline', v_u, 1);
  if r ->> 'image_code' is distinct from v_code or r ->> 'build' is distinct from v_build then raise exception 's2313 (3): the reading caller does not get the code: %', r - 'requests'; end if;
  insert into pipeline.untether_read_pointers (operation, subject_kind, subject_key, route, copy_digest, registration, rule_set_version, reader_build)
  values ('fee_schedule_block', 'fee_schedule_registration', 's2313-test', 'core', repeat('a', 64), repeat('d', 64), repeat('b', 64), v_build);
  r := public.svc_untether_read_route_v1('fee_schedule_block', 'fee_schedule_registration', 's2313-test', repeat('a', 64), repeat('d', 64), repeat('b', 64));
  if r ->> 'route' <> 'core' or r ->> 'image_code' is distinct from v_code or r ->> 'reader_build' is distinct from v_build then raise exception 's2313 (3): the fee route does not hand on the code: %', r; end if;
  r := public.svc_untether_read_route_v1('fee_schedule_block', 'fee_schedule_registration', 's2313-test', repeat('c', 64), repeat('d', 64), repeat('b', 64));
  if r ->> 'route' <> 'old' or r ->> 'image_code' is not null then raise exception 's2313 (3): a changed proof still hands on a code: %', r; end if;
  -- (4) another build is confirmed (its row and the setting, as the confirmation writes them)
  update pipeline.reader_build_confirmations set superseded_at = now() where superseded_at is null;
  insert into pipeline.reader_build_confirmations (build, reason, evidence, confirmed_by) values ('ffffffffffff', 's2313 test', '{}', 's2313') returning id into v_id;
  update pipeline.platform_toolset_settings set value = to_jsonb('ffffffffffff'::text) where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build';
  if security.reader_build_intended_v1() ->> 'build' <> 'ffffffffffff' or security.reader_build_image_code_v1() is not null then raise exception 's2313 (4): the new confirmation carries a code'; end if;
  r := public.svc_untether_op_answer_store_v1('term_row_deadline', v_ev, v_ref || jsonb_build_object('registration', repeat('f', 64)), v_a, 's2313 test');
  if r ->> 'reason' is distinct from 'BUILD_NOT_CONFIRMED' then raise exception 's2313 (4): the earlier build''s code is taken for the new one: %', r; end if;
  raise exception 'CF-DBTEST-PASSED s2313: confirmed build %; refused with no code, a wrong code, no build and another build''s code; stored with the right code under the build; % bad recordings refused; both callers get the code', v_build, v_no;
end $t$;
