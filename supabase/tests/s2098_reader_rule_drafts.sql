-- CF-247 s2098 Untether-Core C6 draft reader rules, rolled back. On one provider (picked at run time) and one registered regex-list key:
--   (1) a draft is saved with the active value as its base; a global draft cannot remove a rule; an unknown country is refused;
--   (2) the author cannot review their own draft; an independent reviewer qualifies it; a second draft for the same key cannot be qualified
--       while one is qualified, and can be rejected;
--   (3) activation is compare and set: after the live value changed it is refused as stale; at its base it goes live through the one writer;
--   (4) roll back returns the base value and marks the draft rolled back;
--   (5) a later draft activated over an active one supersedes it.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
-- CF-247 s2101: a qualification bound to its draft (id, sha256 of the value, evidence)
create function pg_temp.s2098_q(p_id bigint) returns jsonb language sql as $q$
  select jsonb_build_object('draft', d.id, 'value_sha256', encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 's2098 test fixture evidence')
    from pipeline.reader_rule_drafts d where d.id = p_id
$q$;
do $t$
declare v_pid uuid; v_key text := 'deadline_hedge_patterns'; d1 bigint; d2 bigint; d3 bigint; d4 bigint; r jsonb; v_live jsonb;
begin
  select p.id into v_pid from catalogue.providers p
   where not exists (select 1 from pipeline.reader_rules x where x.scope = 'provider' and x.provider_id = p.id and x.field = 'intakes' and x.rule_key = v_key)
   order by p.id limit 1;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'intakes' and k.rule_key = v_key) then raise exception 'test setup: the key is not registered'; end if;

  -- (1)
  r := security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', v_key, '["\\mfixture-one\\M"]'::jsonb, 's2098 test draft one', 'S1-Build-test');
  d1 := (r->>'draft')::bigint;
  if r->>'state' <> 'draft' or r->>'base_value' is not null then raise exception 'the draft or its base is wrong: %', r; end if;
  begin
    perform security.reader_rule_draft_save_v1('global', null, null, 'intakes', v_key, null, 's2098 test global removal', 'S1-Build-test');
    raise exception 'a global draft removed a rule';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform security.reader_rule_draft_save_v1('country', null, 'QQ', 'intakes', v_key, '["x"]'::jsonb, 's2098 test unknown country', 'S1-Build-test');
    raise exception 'an unknown country was taken';
  exception when sqlstate '22023' then null;
  end;

  -- (2)
  begin
    perform security.reader_rule_draft_review_v1(d1, 'qualify', 's2098 test self review', 'S1-Build-test', pg_temp.s2098_q(d1));
    raise exception 'the author reviewed their own draft';
  exception when sqlstate '42501' then null;
  end;
  r := security.reader_rule_draft_review_v1(d1, 'qualify', 's2098 test independent review', 'COORD-test', pg_temp.s2098_q(d1));
  if r->>'state' <> 'qualified' then raise exception 'the independent review did not qualify: %', r; end if;
  d2 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', v_key, '["\\mfixture-two\\M"]'::jsonb, 's2098 test draft two', 'S1-Build-test')->>'draft')::bigint;
  begin
    perform security.reader_rule_draft_review_v1(d2, 'qualify', 's2098 test second qualification', 'COORD-test', pg_temp.s2098_q(d2));
    raise exception 'two drafts were qualified for one key';
  exception when unique_violation then null;
  end;
  r := security.reader_rule_draft_review_v1(d2, 'reject', 's2098 test rejection of the second', 'COORD-test');
  if r->>'state' <> 'rejected' then raise exception 'the second draft was not rejected: %', r; end if;

  -- (3) stale, then live
  perform security.reader_rule_apply_v2('provider', v_pid, null, 'intakes', v_key, '["\\mfixture-live\\M"]'::jsonb, 's2098 test live change', null);
  begin
    perform security.reader_rule_draft_activate_v1(d1, 's2098 test activation on a changed base', 'COORD-test');
    raise exception 'a stale draft was activated';
  exception when sqlstate '40001' then null;
  end;
  perform security.reader_rule_apply_v2('provider', v_pid, null, 'intakes', v_key, null, 's2098 test live change undone', null);
  r := security.reader_rule_draft_activate_v1(d1, 's2098 test activation at its base', 'COORD-test');
  v_live := security.reader_rule_scope_value_v1('provider', v_pid, null, 'intakes', v_key);
  if r->>'state' <> 'active' or v_live is distinct from '["\\mfixture-one\\M"]'::jsonb then raise exception 'the draft did not go live: % / %', r, v_live; end if;
  if security.reader_rule_v1(v_pid, 'intakes', v_key, null) is distinct from v_live then raise exception 'the reader does not see the activated value'; end if;

  -- (4) roll back to the base
  r := security.reader_rule_draft_rollback_v1(d1, 's2098 test roll back to base', 'COORD-test');
  if r->>'state' <> 'rolled_back' or security.reader_rule_scope_value_v1('provider', v_pid, null, 'intakes', v_key) is not null then
    raise exception 'the roll back did not restore the base: %', r; end if;

  -- (5) a later draft supersedes the active one
  d3 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', v_key, '["\\mfixture-three\\M"]'::jsonb, 's2098 test draft three', 'S1-Build-test')->>'draft')::bigint;
  perform security.reader_rule_draft_review_v1(d3, 'qualify', 's2098 test review three', 'COORD-test', pg_temp.s2098_q(d3));
  perform security.reader_rule_draft_activate_v1(d3, 's2098 test activation three', 'COORD-test');
  d4 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', v_key, '["\\mfixture-four\\M"]'::jsonb, 's2098 test draft four', 'S1-Build-test')->>'draft')::bigint;
  perform security.reader_rule_draft_review_v1(d4, 'qualify', 's2098 test review four', 'COORD-test', pg_temp.s2098_q(d4));
  perform security.reader_rule_draft_activate_v1(d4, 's2098 test activation four', 'COORD-test');
  if (select state from pipeline.reader_rule_drafts where id = d3) <> 'superseded' or (select state from pipeline.reader_rule_drafts where id = d4) <> 'active'
     or (select base_value from pipeline.reader_rule_drafts where id = d4) is distinct from '["\\mfixture-three\\M"]'::jsonb then
    raise exception 'a later draft did not supersede the active one'; end if;

  raise exception 'CF-DBTEST-PASSED s2098: drafts with base, independent review, one qualified per key, compare-and-set activation, roll back to base, supersede';
end $t$;
