-- CF-247 s2101 Untether-Core C6 corrections (SS-Programme-Control PC-20261221-0316-R90), rolled back. Real signed-in identities: the test acts as
-- existing users through their request claims and the authenticated role (the way the API calls), picked at run time by their highest rank.
-- Each identity change first resets to the session user, then sets the claims and the role.
--   (1) anonymous: the entry point is not callable;
--   (2) a rank-2 user cannot save (refused 42501 at the route, not at value validation);
--   (3) a Pipeline Operator saves a first global draft (no value at that scope); cannot review their own draft; cannot activate;
--   (4) a Platform Admin cannot qualify without a qualification, nor with one bound to another value; qualifies with one bound to the draft;
--   (5) a qualified draft whose review is not bound cannot be activated;
--   (6) the Platform Admin activates it: the scope and effective reader resolution show the value;
--   (7) a Pipeline Operator cannot roll back; the Platform Admin rolls back: the scope reads absent, effective resolution falls back to the
--       default, the retirement is logged with its before value; the writer still refuses a global removal outside that roll back;
--   (8) a first global draft whose live row was changed by the live setter is refused STALE_LIVE;
--   (9) a direct database session (no request identity, a lane's configuration session) still works.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
create function pg_temp.s2101_q(p_id bigint, p_value jsonb) returns jsonb language sql as $q$
  select jsonb_build_object('draft', p_id, 'value_sha256', encode(sha256(convert_to(coalesce(p_value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 's2101 test fixture evidence')
$q$;
create function pg_temp.s2101_user(p_rank int) returns uuid language sql as $u$
  select ur.user_id from security.user_roles ur group by ur.user_id
  having max((select coalesce(r.access_rank, r.rank) from security.roles r where r.code = ur.role_code and r.status = 'active')) = p_rank
  order by ur.user_id limit 1
$u$;
do $t$
declare u2 uuid := pg_temp.s2101_user(2); u4 uuid := pg_temp.s2101_user(4); u6 uuid := pg_temp.s2101_user(6);
        v_field text := 'intakes'; v_key text := 'deadline_hedge_patterns'; v_val jsonb := '["\\ms2101-fixture-word\\M"]'::jsonb;
        d bigint; d2 bigint; r jsonb; q_ok jsonb; q_other jsonb;
begin
  if u2 is null or u4 is null or u6 is null then raise exception 'test setup: no users at ranks 2, 4 and 6 (% % %)', u2, u4, u6; end if;
  -- a clean first-set scope for the fixture key (rolled back)
  update pipeline.reader_rules set state = 'retired', retired_at = now() where scope = 'global' and field = v_field and rule_key = v_key and state = 'active';
  update pipeline.reader_rule_drafts set state = 'withdrawn' where scope = 'global' and field = v_field and rule_key = v_key and state in ('qualified', 'active');

  -- (1) anonymous
  if has_function_privilege('anon', 'public.admin_reader_rule_drafts_v1(text,jsonb)', 'execute') then raise exception 'anonymous can call the entry point'; end if;
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', gen_random_uuid(), 'role', 'anon')::text, true); perform set_config('role', 'anon', true);
  begin
    perform public.admin_reader_rule_drafts_v1('list', '{}'::jsonb);
    raise exception 'anonymous called the entry point';
  exception when insufficient_privilege then null;
  end;
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', '', true);

  -- (2) rank 2 cannot save
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u2, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  begin
    perform public.admin_reader_rule_drafts_v1('save', jsonb_build_object('scope', 'global', 'field', v_field, 'rule_key', v_key, 'value', v_val, 'reason', 's2101 test rank-two save'));
    raise exception 'a rank-2 user saved a draft';
  exception when insufficient_privilege then null;
  end;

  -- (3) a Pipeline Operator saves a first global draft, cannot review it, cannot activate
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u4, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  r := public.admin_reader_rule_drafts_v1('save', jsonb_build_object('scope', 'global', 'field', v_field, 'rule_key', v_key, 'value', v_val, 'reason', 's2101 test first global draft'));
  d := (r->>'draft')::bigint;
  perform set_config('role', 'none', true);
  q_ok := pg_temp.s2101_q(d, v_val); q_other := pg_temp.s2101_q(d, '["other"]'::jsonb);
  if r->>'base_value' is not null or (select author from pipeline.reader_rule_drafts where id = d) <> 'user:' || u4 then raise exception 'the first global draft is wrong: %', r; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u4, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  begin
    perform public.admin_reader_rule_drafts_v1('review', jsonb_build_object('draft', d, 'decision', 'qualify', 'reason', 's2101 test self review', 'qualification', q_ok));
    raise exception 'the author reviewed their own draft';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_reader_rule_drafts_v1('activate', jsonb_build_object('draft', d, 'reason', 's2101 test operator activation'));
    raise exception 'a Pipeline Operator activated a draft';
  exception when insufficient_privilege then null;
  end;

  -- (4) the Platform Admin: no qualification, a qualification of another value, then a bound one
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u6, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  begin
    perform public.admin_reader_rule_drafts_v1('review', jsonb_build_object('draft', d, 'decision', 'qualify', 'reason', 's2101 test unbound review'));
    raise exception 'a draft was qualified with no qualification';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.admin_reader_rule_drafts_v1('review', jsonb_build_object('draft', d, 'decision', 'qualify', 'reason', 's2101 test wrong value review',
                                                                           'qualification', q_other));
    raise exception 'a draft was qualified with a qualification of another value';
  exception when sqlstate '22023' then null;
  end;
  r := public.admin_reader_rule_drafts_v1('review', jsonb_build_object('draft', d, 'decision', 'qualify', 'reason', 's2101 test bound review', 'qualification', q_ok));
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', '', true);
  if r->>'state' <> 'qualified' or (select reviewer from pipeline.reader_rule_drafts where id = d) <> 'user:' || u6 then raise exception 'the bound review did not qualify: %', r; end if;

  -- (5) an unbound review cannot be activated
  update pipeline.reader_rule_drafts set review = review - 'qualification' where id = d;
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u6, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  begin
    perform public.admin_reader_rule_drafts_v1('activate', jsonb_build_object('draft', d, 'reason', 's2101 test unbound activation'));
    raise exception 'a draft with an unbound review was activated';
  exception when sqlstate '22023' then null;
  end;
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', '', true);
  update pipeline.reader_rule_drafts set review = review || jsonb_build_object('qualification', pg_temp.s2101_q(d, v_val)) where id = d;

  -- (6) activation: the scope and effective resolution show the value
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u6, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  r := public.admin_reader_rule_drafts_v1('activate', jsonb_build_object('draft', d, 'reason', 's2101 test first global activation'));
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', '', true);
  if r->>'state' <> 'active' or security.reader_rule_scope_value_v1('global', null, null, v_field, v_key) is distinct from v_val
     or security.reader_rule_v1(null, v_field, v_key, '"ABSENT"'::jsonb) is distinct from v_val then
    raise exception 'the first global value did not go live: %', r; end if;

  -- (7) roll back: the operator cannot; the Platform Admin returns the scope to absent
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u4, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  begin
    perform public.admin_reader_rule_drafts_v1('rollback', jsonb_build_object('draft', d, 'reason', 's2101 test operator roll back'));
    raise exception 'a Pipeline Operator rolled back a draft';
  exception when insufficient_privilege then null;
  end;
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u6, 'role', 'authenticated')::text, true); perform set_config('role', 'authenticated', true);
  r := public.admin_reader_rule_drafts_v1('rollback', jsonb_build_object('draft', d, 'reason', 's2101 test first global roll back'));
  perform set_config('role', 'none', true); perform set_config('request.jwt.claims', '', true);
  if r->>'state' <> 'rolled_back' or security.reader_rule_scope_value_v1('global', null, null, v_field, v_key) is not null
     or security.reader_rule_v1(null, v_field, v_key, '"ABSENT"'::jsonb) is distinct from '"ABSENT"'::jsonb then
    raise exception 'the first global value did not return to absent: %', r; end if;
  if not exists (select 1 from pipeline.admin_control_events ev where ev.area = 'reader_rules' and ev.action = 'retire' and ev.target = 'global:-:' || v_field || '.' || v_key
                   and ev.detail->'before' = v_val and ev.created_at >= now()) then
    raise exception 'the roll back was not logged with its before value'; end if;
  if coalesce(current_setting('cf.reader_rule_first_set_rollback', true), '') <> '' then raise exception 'the roll back fence stayed set'; end if;
  begin
    perform security.reader_rule_apply_v1('global', null, v_field, v_key, null, 's2101 test direct global removal', null);
    raise exception 'the writer removed a global rule outside a roll back';
  exception when sqlstate '22023' then null;
  end;

  -- (8) STALE_LIVE: the live setter changed the first global value after activation
  d2 := (security.reader_rule_draft_save_v1('global', null, null, v_field, v_key, v_val, 's2101 test second first global draft', 'S1-Build-test')->>'draft')::bigint;
  perform security.reader_rule_draft_review_v1(d2, 'qualify', 's2101 test lane review', 'COORD-test', pg_temp.s2101_q(d2, v_val));
  perform security.reader_rule_draft_activate_v1(d2, 's2101 test lane activation', 'COORD-test');
  perform security.reader_rule_apply_v2('global', null, null, v_field, v_key, '["\\ms2101-changed\\M"]'::jsonb, 's2101 test live change', null);
  begin
    perform security.reader_rule_draft_rollback_v1(d2, 's2101 test stale roll back', 'COORD-test');
    raise exception 'a stale first global value was rolled back';
  exception when sqlstate '40001' then null;
  end;

  -- (9) the direct lane session worked throughout (8): save, review, activate as postgres with labelled lanes
  if (select state from pipeline.reader_rule_drafts where id = d2) <> 'active' then raise exception 'the lane session did not work'; end if;

  raise exception 'CF-DBTEST-PASSED s2101: anon and rank-2 refused, operator cannot self-review or activate or roll back, qualification bound to the draft, first global value activates and rolls back to absent with effective read-back and audit, stale live refused, lane session works';
end $t$;
