-- UNTETHER-01 §6 Untether-Equivalence (release 148 item 2, release 154 D5): v7.4.3 acceptance cases MAINT-02, GATE-01, GATE-04 and GATE-05 on the
-- existing reader rule draft route (security.reader_rule_draft_save_v1, _review_v1, _activate_v1, _rollback_v1; CF-247 s2098, s2101), rolled back.
-- One provider and three registered keys are picked at run time; no university, course, URL or catalogue value is written here.
--   MAINT-02 (1-4): a supported change makes one narrow draft and writes nothing live; nothing goes live before an independent, bound qualification;
--                   unsupported or ambiguous operations fail closed.
--   GATE-01  (5-7): the active value wins over newer drafts; a conflicting (stale) draft holds only its own key; no registered key can switch off a
--                   protected check, and a draft for such a key is refused.
--   GATE-04  (8-9): a malformed or stale draft leaves a healthy sibling key eligible; an unchanged replay writes zero rows.
--   GATE-05 (10-12): roll back restores the prior qualified value and keeps every receipt and retired row; a lost-response retry of activate or roll
--                   back cannot write twice; a live value changed by someone else is never reversed automatically.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  k1 text; k2 text; k3 text; v_pid uuid; r jsonb; q jsonb; v_live jsonb;
  d1 bigint; d2 bigint; d3 bigint; d4 bigint; d5 bigint; d6 bigint;
  n_rules int; n_events int; n_drafts int; v_bad int;
  a jsonb := '["\\macceptance-fixture-a\\M"]'; b jsonb := '["\\macceptance-fixture-b\\M"]'; c jsonb := '["\\macceptance-fixture-c\\M"]';
  out text[] := '{}';
begin
  -- three registered regex-list keys of one field and one provider with no provider value for any of them
  select array_agg(x.rule_key order by x.rule_key) into strict out from (
    select k.rule_key from pipeline.reader_rule_keys k where k.field = 'intakes' and k.value_kind = 'regex_list' and coalesce(k.min_items, 0) <= 1
     order by k.rule_key limit 3) x;
  if coalesce(array_length(out, 1), 0) < 3 then raise exception 'test setup: three registered regex-list keys are needed'; end if;
  k1 := out[1]; k2 := out[2]; k3 := out[3]; out := '{}';
  select p.id into v_pid from catalogue.providers p
   where not exists (select 1 from pipeline.reader_rules x where x.scope = 'provider' and x.provider_id = p.id and x.field = 'intakes' and x.rule_key in (k1, k2, k3))
     and not exists (select 1 from pipeline.reader_rule_drafts x where x.provider_id = p.id and x.field = 'intakes' and x.rule_key in (k1, k2, k3))
   order by p.id limit 1;
  if v_pid is null then raise exception 'test setup: no provider without a value for the picked keys'; end if;

  -- MAINT-02 (1) one narrow draft; nothing live is written
  select count(*) into n_rules from pipeline.reader_rules x where x.provider_id = v_pid;
  select count(*) into n_drafts from pipeline.reader_rule_drafts;
  r := security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k1, a, 'acceptance MAINT-02 draft one', 'S1-Build-acceptance');
  d1 := (r->>'draft')::bigint;
  if r->>'state' <> 'draft' or (select count(*) from pipeline.reader_rule_drafts) <> n_drafts + 1
     or (select count(*) from pipeline.reader_rules x where x.provider_id = v_pid) <> n_rules
     or security.reader_rule_scope_value_v1('provider', v_pid, null, 'intakes', k1) is not null
     or (select count(*) from pipeline.admin_control_events e where e.target = 'draft:' || d1 and e.action = 'draft_save') <> 1 then
    raise exception 'MAINT-02 (1) the draft was not one narrow draft, or something live was written: %', r;
  end if;
  out := array_append(out, 'MAINT-02.1 one narrow draft, nothing live written');

  -- MAINT-02 (2) no activation before a qualification; the author cannot qualify; a qualification not bound to the value is refused
  begin perform security.reader_rule_draft_activate_v1(d1, 'acceptance activation before review', 'COORD-acceptance'); raise exception 'MAINT-02 (2) an unreviewed draft went live';
  exception when sqlstate '22023' then null; end;
  select jsonb_build_object('draft', d.id, 'value_sha256', encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 'acceptance fixture evidence')
    into q from pipeline.reader_rule_drafts d where d.id = d1;
  begin perform security.reader_rule_draft_review_v1(d1, 'qualify', 'acceptance self review attempt', 'S1-Build-acceptance', q); raise exception 'MAINT-02 (2) the author qualified their own draft';
  exception when sqlstate '42501' then null; end;
  begin perform security.reader_rule_draft_review_v1(d1, 'qualify', 'acceptance unbound qualification', 'COORD-acceptance', q || jsonb_build_object('value_sha256', repeat('0', 64)));
    raise exception 'MAINT-02 (2) a qualification not bound to the value was taken';
  exception when sqlstate '22023' then null; end;
  if security.reader_rule_scope_value_v1('provider', v_pid, null, 'intakes', k1) is not null then raise exception 'MAINT-02 (2) a value went live before qualification'; end if;
  out := array_append(out, 'MAINT-02.2 no write before an independent bound qualification');

  -- MAINT-02 (3) unsupported or ambiguous operations fail closed: unknown key, provider scope without a provider, provider and country together,
  -- a malformed value for the key
  v_bad := 0;
  begin perform security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', 'acceptance_unregistered_key', a, 'acceptance unknown key', 'S1-Build-acceptance');
  exception when others then v_bad := v_bad + 1; end;
  begin perform security.reader_rule_draft_save_v1('provider', null, null, 'intakes', k1, a, 'acceptance provider scope without provider', 'S1-Build-acceptance');
  exception when others then v_bad := v_bad + 1; end;
  begin perform security.reader_rule_draft_save_v1('provider', v_pid, 'AU', 'intakes', k1, a, 'acceptance provider and country together', 'S1-Build-acceptance');
  exception when others then v_bad := v_bad + 1; end;
  begin perform security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k1, '{"not": "a list"}'::jsonb, 'acceptance malformed value', 'S1-Build-acceptance');
  exception when others then v_bad := v_bad + 1; end;
  if v_bad <> 4 or (select count(*) from pipeline.reader_rule_drafts) <> n_drafts + 1 then raise exception 'MAINT-02 (3) % of 4 ambiguous operations failed closed', v_bad; end if;
  out := array_append(out, 'MAINT-02.3 unsupported and ambiguous operations fail closed (4 of 4)');

  -- MAINT-02 (4) an independent bound qualification, then activation through the one writer
  perform security.reader_rule_draft_review_v1(d1, 'qualify', 'acceptance independent review', 'COORD-acceptance', q);
  r := security.reader_rule_draft_activate_v1(d1, 'acceptance activation one', 'COORD-acceptance');
  if r->>'state' <> 'active' or security.reader_rule_v1(v_pid, 'intakes', k1, null) is distinct from a then raise exception 'MAINT-02 (4) the qualified draft did not go live: %', r; end if;
  out := array_append(out, 'MAINT-02.4 qualified draft live through the one writer');

  -- GATE-01 (5) the active value wins over a newer draft (saved, and even qualified)
  d2 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k1, b, 'acceptance GATE-01 newer draft', 'S1-Build-acceptance')->>'draft')::bigint;
  select jsonb_build_object('draft', d.id, 'value_sha256', encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 'acceptance fixture evidence')
    into q from pipeline.reader_rule_drafts d where d.id = d2;
  perform security.reader_rule_draft_review_v1(d2, 'qualify', 'acceptance review of the newer draft', 'COORD-acceptance', q);
  if security.reader_rule_v1(v_pid, 'intakes', k1, null) is distinct from a then raise exception 'GATE-01 (5) a newer draft displaced the active value'; end if;
  out := array_append(out, 'GATE-01.5 active value wins over a newer qualified draft');

  -- GATE-01 (6) a conflicting draft (its base changed) holds only its own key: a sibling key on the same provider still goes live
  d3 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k2, a, 'acceptance GATE-01 sibling draft', 'S1-Build-acceptance')->>'draft')::bigint;
  perform security.reader_rule_apply_v2('provider', v_pid, null, 'intakes', k1, c, 'acceptance live change under the newer draft', null);
  begin perform security.reader_rule_draft_activate_v1(d2, 'acceptance activation on a changed base', 'COORD-acceptance'); raise exception 'GATE-01 (6) a stale draft went live';
  exception when sqlstate '40001' then null; end;
  select jsonb_build_object('draft', d.id, 'value_sha256', encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 'acceptance fixture evidence')
    into q from pipeline.reader_rule_drafts d where d.id = d3;
  perform security.reader_rule_draft_review_v1(d3, 'qualify', 'acceptance review of the sibling', 'COORD-acceptance', q);
  r := security.reader_rule_draft_activate_v1(d3, 'acceptance sibling activation', 'COORD-acceptance');
  if r->>'state' <> 'active' or security.reader_rule_v1(v_pid, 'intakes', k1, null) is distinct from c or security.reader_rule_v1(v_pid, 'intakes', k2, null) is distinct from a
     or (select state from pipeline.reader_rule_drafts where id = d2) <> 'qualified' then
    raise exception 'GATE-01 (6) the conflict was not held on its own key: %', r;
  end if;
  out := array_append(out, 'GATE-01.6 a conflicting draft holds only its own key');

  -- GATE-01 (7) protected checks cannot be disabled: no registered key switches one off, and a draft for such a key is refused
  if exists (select 1 from pipeline.reader_rule_keys k
              where k.rule_key ~* '(disable|bypass|override_(identity|provenance|audience|lock|year|conflict|qualif)|skip_(identity|provenance|audience|lock|year|conflict|qualif|receipt|readback))') then
    raise exception 'GATE-01 (7) a registered key can switch off a protected check';
  end if;
  begin perform security.reader_rule_draft_save_v1('global', null, null, 'intakes', 'disable_identity_check', 'true'::jsonb, 'acceptance protected check off', 'S1-Build-acceptance');
    raise exception 'GATE-01 (7) a draft switched off a protected check';
  exception when sqlstate '22023' then null; end;
  out := array_append(out, 'GATE-01.7 no key can switch off a protected check');

  -- GATE-04 (8) a malformed draft and a stale draft leave a healthy sibling eligible
  v_bad := 0;
  begin perform security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k3, '[1, 2]'::jsonb, 'acceptance malformed child', 'S1-Build-acceptance');
  exception when others then v_bad := 1; end;
  d4 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k3, b, 'acceptance GATE-04 healthy sibling', 'S1-Build-acceptance')->>'draft')::bigint;
  select jsonb_build_object('draft', d.id, 'value_sha256', encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 'acceptance fixture evidence')
    into q from pipeline.reader_rule_drafts d where d.id = d4;
  perform security.reader_rule_draft_review_v1(d4, 'qualify', 'acceptance review of the healthy sibling', 'COORD-acceptance', q);
  r := security.reader_rule_draft_activate_v1(d4, 'acceptance healthy sibling activation', 'COORD-acceptance');
  if v_bad <> 1 or r->>'state' <> 'active' or security.reader_rule_v1(v_pid, 'intakes', k3, null) is distinct from b
     or (select state from pipeline.reader_rule_drafts where id = d2) <> 'qualified' then
    raise exception 'GATE-04 (8) a malformed or stale child blocked a healthy sibling: % %', v_bad, r;
  end if;
  out := array_append(out, 'GATE-04.8 malformed and stale children leave the healthy sibling eligible');

  -- GATE-04 (9) an unchanged replay writes zero: activating the live draft again is refused and adds no rule row, draft or receipt
  select count(*) into n_rules from pipeline.reader_rules x where x.provider_id = v_pid;
  select count(*) into n_events from pipeline.admin_control_events e where e.area = 'reader_rules';
  select count(*) into n_drafts from pipeline.reader_rule_drafts;
  begin perform security.reader_rule_draft_activate_v1(d4, 'acceptance replay of the same activation', 'COORD-acceptance'); raise exception 'GATE-04 (9) a replay wrote again';
  exception when sqlstate '22023' then null; end;
  if (select count(*) from pipeline.reader_rules x where x.provider_id = v_pid) <> n_rules or (select count(*) from pipeline.reader_rule_drafts) <> n_drafts
     or (select count(*) from pipeline.admin_control_events e where e.area = 'reader_rules') <> n_events then
    raise exception 'GATE-04 (9) the replay wrote something';
  end if;
  out := array_append(out, 'GATE-04.9 unchanged replay writes zero');

  -- GATE-05 (10) roll back restores the prior qualified value and keeps every receipt and retired row
  d5 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k3, c, 'acceptance GATE-05 next value', 'S1-Build-acceptance')->>'draft')::bigint;
  select jsonb_build_object('draft', d.id, 'value_sha256', encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 'acceptance fixture evidence')
    into q from pipeline.reader_rule_drafts d where d.id = d5;
  perform security.reader_rule_draft_review_v1(d5, 'qualify', 'acceptance review of the next value', 'COORD-acceptance', q);
  perform security.reader_rule_draft_activate_v1(d5, 'acceptance activation of the next value', 'COORD-acceptance');
  select count(*) into n_rules from pipeline.reader_rules x where x.provider_id = v_pid;
  select count(*) into n_events from pipeline.admin_control_events e where e.area = 'reader_rules';
  r := security.reader_rule_draft_rollback_v1(d5, 'acceptance roll back to the prior qualified value', 'COORD-acceptance');
  v_live := security.reader_rule_v1(v_pid, 'intakes', k3, null);
  if r->>'state' <> 'rolled_back' or v_live is distinct from b
     or (select count(*) from pipeline.reader_rules x where x.provider_id = v_pid) < n_rules
     or (select count(*) from pipeline.admin_control_events e where e.area = 'reader_rules') < n_events
     or not exists (select 1 from pipeline.reader_rules x where x.provider_id = v_pid and x.field = 'intakes' and x.rule_key = k3 and x.value = c and x.state = 'retired')
     or (select activation->>'rollback_reason' from pipeline.reader_rule_drafts where id = d5) is null
     or (select count(*) from pipeline.admin_control_events e where e.target = 'draft:' || d5) < 2 then
    raise exception 'GATE-05 (10) roll back did not restore the prior value with receipts kept: % / %', r, v_live;
  end if;
  out := array_append(out, 'GATE-05.10 prior qualified value restored, receipts and retired rows kept');

  -- GATE-05 (11) a lost-response retry cannot write twice: roll back again and activate again are refused and write nothing
  select count(*) into n_rules from pipeline.reader_rules x where x.provider_id = v_pid;
  select count(*) into n_events from pipeline.admin_control_events e where e.area = 'reader_rules';
  v_bad := 0;
  begin perform security.reader_rule_draft_rollback_v1(d5, 'acceptance retry of the roll back', 'COORD-acceptance'); exception when sqlstate '22023' then v_bad := v_bad + 1; end;
  begin perform security.reader_rule_draft_activate_v1(d5, 'acceptance retry of the activation', 'COORD-acceptance'); exception when sqlstate '22023' then v_bad := v_bad + 1; end;
  if v_bad <> 2 or (select count(*) from pipeline.reader_rules x where x.provider_id = v_pid) <> n_rules
     or (select count(*) from pipeline.admin_control_events e where e.area = 'reader_rules') <> n_events or security.reader_rule_v1(v_pid, 'intakes', k3, null) is distinct from b then
    raise exception 'GATE-05 (11) a retry wrote twice (% of 2 refused)', v_bad;
  end if;
  out := array_append(out, 'GATE-05.11 lost-response retries refused, nothing written twice');

  -- GATE-05 (12) no automatic reversal of retained data: after someone else changed the live value, roll back is refused and the value stays
  d6 := (security.reader_rule_draft_save_v1('provider', v_pid, null, 'intakes', k2, b, 'acceptance GATE-05 value later changed by hand', 'S1-Build-acceptance')->>'draft')::bigint;
  select jsonb_build_object('draft', d.id, 'value_sha256', encode(sha256(convert_to(coalesce(d.value::text, 'null'), 'UTF8')), 'hex'), 'evidence', 'acceptance fixture evidence')
    into q from pipeline.reader_rule_drafts d where d.id = d6;
  perform security.reader_rule_draft_review_v1(d6, 'qualify', 'acceptance review before the hand change', 'COORD-acceptance', q);
  perform security.reader_rule_draft_activate_v1(d6, 'acceptance activation before the hand change', 'COORD-acceptance');
  perform security.reader_rule_apply_v2('provider', v_pid, null, 'intakes', k2, c, 'acceptance hand change after activation', null);
  begin perform security.reader_rule_draft_rollback_v1(d6, 'acceptance roll back over a hand change', 'COORD-acceptance'); raise exception 'GATE-05 (12) a hand change was reversed automatically';
  exception when sqlstate '40001' then null; end;
  if security.reader_rule_v1(v_pid, 'intakes', k2, null) is distinct from c or (select state from pipeline.reader_rule_drafts where id = d6) <> 'active' then
    raise exception 'GATE-05 (12) the retained value or the draft state moved';
  end if;
  out := array_append(out, 'GATE-05.12 a later hand change is never reversed automatically');

  raise exception 'CF-DBTEST-PASSED untether_acceptance_rule_drafts: % checks: %', array_length(out, 1), array_to_string(out, '; ');
end $t$;
