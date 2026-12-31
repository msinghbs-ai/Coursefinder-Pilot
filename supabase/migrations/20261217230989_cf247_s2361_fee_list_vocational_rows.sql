-- CF-247 s2361 FeeSchedule-VocationalRowsBySetting (COORD-S1 release 648 section 1; author lane S1-Build-3; S1-Build numbers, merges and deploys). Database and the fee list worker; no reader image. Generic engine: no
-- university, address, code or amount is written here.
--   The fee list worker reads a row only when its amount stands within fees.schedule_amount_range, one range for every course. A vocational course costs less than its lower end, so its row is never read. The
--   register of fee lists has had a column for this since s1570 (skip_vet, true on every list), but nothing read it. It gets its meaning here:
--   (1) skip_vet false on a list that names its codes: each named course that holds a national vocational code in the register's own observation counts from the platform's own lowest fee for its level and period
--       (settings d74.fee_level.<level>[.<period>].min), not from the common lower end. Every other list, and every code a list does not name, keeps the common range. The upper end is untouched.
--   (2) security.fee_schedule_code_floors_v1 gives those lowest fees; a code without a vocational mark or without a valid fee band is left out, so the common lower end stays for it.
--   (3) public.svc_fee_schedule_registrations_v2 hands them to the worker (codeFloors), only where a list has them: every other list's configuration is byte for byte what it was.
--   (4) security.fee_schedule_registration_vocational_set_v1(<list>, <count them>, <reason>) sets it, on a held list only, with a receipt and its way back; it refuses a list that names no codes, and names every code
--       that is not vocational or has no fee band.
--   A fee that the platform's own level check refuses is not let in by this: its floor is that check's own.
-- CF-247 s2363 FeeSchedule-YearFromTablesStatement (COORD-S1 releases 648 and 651; author lane S2-Build-2), in the same release and the same worker version:
--   (5) one rule key, fees.schedule_tables_statement_patterns: the university's own sentence that gives the year and the audience of the tables that follow it. Off until a university sets it: no value is set here,
--       and the rules digest of every fee list stays what it was. An authorised key scope for fees, if one is open, names the set of keys and has to be given again; none may be open when this runs.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, no rule row, no setting; no list is changed by this file. No temporary objects. Spend: none.
-- Replaces: public.svc_fee_schedule_registrations_v2 (md5 c21b8c98), by one exact replacement, found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2361-fee-list-vocational-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2361_fee_list_vocational_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if exists (select 1 from pipeline.fee_schedule_registrations r where not r.skip_vet) then raise exception 's2361 pre-flight: a list already says that its vocational rows count'; end if;
  if exists (select 1 from pipeline.authorised_key_scopes x where x.field = 'fees' and x.retired_at is null and coalesce(x.expires_at > now(), true)) then raise exception 's2363 pre-flight: an authorised key scope for fees is open; it has to be given again after this change'; end if;
  if exists (select 1 from pipeline.reader_rule_keys k where k.field = 'fees' and k.rule_key = 'schedule_tables_statement_patterns') then raise exception 's2363 pre-flight: the rule key is already registered'; end if;
  perform set_config('s2363.digests', (select md5(coalesce(string_agg(g.schedule_key || '=' || security.fee_schedule_rules_digest_v1(pr.provider_id), ',' order by g.schedule_key, pr.provider_id), ''))
    from pipeline.fee_schedule_registrations g join catalogue.provider_registrations pr on upper(btrim(pr.registration_code)) = g.provider_cricos), true);
  perform set_config('s2361.lists', md5(public.svc_fee_schedule_registrations_v2(true)::text), true);
end $pre$;

create function security.fee_schedule_code_floors_v1(p_reg pipeline.fee_schedule_registrations)
 returns jsonb
 language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2361: null, or the lowest fee each named vocational course of this list counts from: the platform's own band for its level and the list's printed period
  select case when p_reg.skip_vet is false and cardinality(p_reg.codes) > 0 then (
    select jsonb_object_agg(z.code, z.low) from (
      select distinct on (k.code) k.code, b.low from unnest(p_reg.codes) k(code)
        join catalogue.provider_registrations pr on upper(btrim(pr.registration_code)) = p_reg.provider_cricos and coalesce(pr.status, 'active') not in ('inactive', 'cancelled', 'archived')
        join catalogue.course_registrations cr on upper(btrim(cr.registration_code)) = upper(btrim(k.code)) and lower(cr.scheme) = lower(pr.registration_scheme) and cr.status = 'active'
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = pr.provider_id and c.lifecycle_status = 'active'
        join ref.study_levels l on l.id = c.study_level_id
       cross join lateral (select security.fee_basis_family_v1(security.fee_schedule_period_v1(p_reg)) fam) f
       cross join lateral (select 'd74.fee_level.' || l.code || case when f.fam in ('annual', 'first_year') then '' else '.' || f.fam end stem) s
       cross join lateral (select security.pipeline_num_v1(s.stem || '.min', null) low, security.pipeline_num_v1(s.stem || '.max', null) high) b
       where b.low > 0 and b.high >= b.low
         and exists (select 1 from catalogue.course_regulatory_observations o where o.course_id = c.id and nullif(btrim(o.vet_national_code), '') is not null)
       order by k.code, c.id) z) end
$function$;

create function security.fee_schedule_registration_vocational_set_v1(p_schedule text, p_count boolean, p_reason text)
 returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2361: whether the named vocational courses of a held fee list count from the platform's own lowest fee for their level. Configuration, set with a reason and logged with its reverse
declare r pipeline.fee_schedule_registrations; v_before boolean; v_floors jsonb; v_left text[];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if p_count is null then raise exception 'INVALID_INPUT: say whether the vocational rows count' using errcode = '22023'; end if;
  select * into r from pipeline.fee_schedule_registrations x where x.schedule_key = p_schedule for update;
  if r.schedule_key is null then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  if r.state <> 'held' then raise exception 'INVALID_INPUT: only a held list can be changed; it is proved again before it is active' using errcode = '22023'; end if;
  if p_count and coalesce(cardinality(r.codes), 0) = 0 then raise exception 'INVALID_INPUT: the list names no codes' using errcode = '22023'; end if;
  v_before := not r.skip_vet; r.skip_vet := not p_count;
  v_floors := security.fee_schedule_code_floors_v1(r);
  v_left := array(select k from unnest(r.codes) k where p_count and not coalesce(v_floors ? k, false) order by k);
  if cardinality(v_left) > 0 then raise exception 'INVALID_INPUT: not a vocational course with a fee band for its level and period: %', array_to_string(v_left, ', ') using errcode = '22023'; end if;
  if v_before = p_count then return jsonb_build_object('ok', true, 'schedule', p_schedule, 'changed', false, 'counts', p_count, 'lowest_fees', v_floors); end if;
  update pipeline.fee_schedule_registrations x set skip_vet = not p_count, updated_at = now(), reason = left(btrim(p_reason), 500) where x.schedule_key = p_schedule;  -- fixed: the column's display length
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_schedule_vocational_rows', p_schedule,
          jsonb_build_object('before', v_before, 'after', p_count, 'lowest_fees', v_floors, 'reason', btrim(p_reason), 'change_ref', 'CF-247 s2361 (COORD-S1 release 648)',
                             'reverse', format('select security.fee_schedule_registration_vocational_set_v1(%L, %s, <reason>)', p_schedule, v_before)), auth.uid());
  return jsonb_build_object('ok', true, 'schedule', p_schedule, 'changed', true, 'counts', p_count, 'lowest_fees', v_floors);
end $function$;

revoke all on function security.fee_schedule_code_floors_v1(pipeline.fee_schedule_registrations), security.fee_schedule_registration_vocational_set_v1(text, boolean, text) from public, anon, authenticated;

do $s2361$
declare
  f constant regprocedure := 'public.svc_fee_schedule_registrations_v2(boolean)'::regprocedure; d text;
  a constant text := $a$           'tableHeading', r.table_heading,$a$;
  b constant text := $b$           'codeFloors', security.fee_schedule_code_floors_v1(r),  -- CF-247 s2361: present only when the list says that its named vocational courses count
           'tableHeading', r.table_heading,$b$;
begin
  d := pg_get_functiondef(f);
  if md5(d) is distinct from 'c21b8c981afe53e6a2bb3a372ac7f018' then raise exception 's2361 pre-flight: public.svc_fee_schedule_registrations_v2 is not the definition this change edits'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2361 pre-flight: the place to change is not found exactly once in the live definition'; end if;
  execute replace(d, a, b);
end $s2361$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'schedule_tables_statement_patterns', 'Fee schedule: the sentence that gives the year and audience of the tables after it',
   'Per university: regular expressions (case ignored) with {year} for the one sentence of a fee list that states the year and the international audience for the tables that follow it. Read only from a stored PDF list that names its codes and whose tables print neither; the registration''s amount heading must state the period (fees.period_patterns), and fees.schedule_other_audience_patterns must be set.',
   'regex_list', null, 0, 'patterns', 'fee-schedule-etl tables-statement.ts (s2363)', true, 651, 'CF-247 s2363 FeeSchedule-YearFromTablesStatement (COORD-S1 releases 648 and 651)');

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_code_floors_v1', 'L2 read', 'Admission', 'The lowest fee each named vocational course of a fee list counts from: the platform''s own band for its level and period', 'active', '{}'::text[], 's2361', 'COORD-S1 release 648'),
  ('function', 'security.fee_schedule_registration_vocational_set_v1', 'L2 read', 'Admission', 'Says on a held fee list whether its named vocational courses count, with a receipt and its way back', 'active', '{}'::text[], 's2361', 'COORD-S1 release 648')
on conflict do nothing;

do $post$
begin
  if md5(public.svc_fee_schedule_registrations_v2(true)::text) is distinct from current_setting('s2361.lists') then raise exception 's2361 read-back: a fee list''s configuration changed'; end if;
  if (select md5(coalesce(string_agg(g.schedule_key || '=' || security.fee_schedule_rules_digest_v1(pr.provider_id), ',' order by g.schedule_key, pr.provider_id), ''))
        from pipeline.fee_schedule_registrations g join catalogue.provider_registrations pr on upper(btrim(pr.registration_code)) = g.provider_cricos) is distinct from current_setting('s2363.digests') then
    raise exception 's2363 read-back: the rules digest of a fee list changed'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'fees' and r.rule_key = 'schedule_tables_statement_patterns') then raise exception 's2363 read-back: the new rule key has a value'; end if;
  if has_function_privilege('authenticated', 'security.fee_schedule_registration_vocational_set_v1(text,boolean,text)', 'execute') or has_function_privilege('anon', 'public.svc_fee_schedule_registrations_v2(boolean)', 'execute') then
    raise exception 's2361 read-back: a function is open to a caller without the service role'; end if;
end $post$;
