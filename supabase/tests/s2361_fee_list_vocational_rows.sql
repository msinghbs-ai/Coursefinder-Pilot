-- Guards: CF-247 s2361 FeeSchedule-VocationalRowsBySetting (COORD-S1 release 648). Run after its own migration, then rolled back. The lists and courses are picked at run time.
--   (A) set on a held list that names one vocational course: the worker's configuration gives that course the platform's own lowest fee for its level and period, and nothing else in any list changes; (B) the level check
--   refuses one below that fee and takes the fee itself; (C) refused by name: no codes, a course that is not vocational, a level without a band, a list in use, no reason, no such list; (D) put back exactly, with receipts.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); r pipeline.fee_schedule_registrations; x record; v_was jsonb; v_now jsonb; j jsonb; v_c uuid; v_low numeric; v_common numeric; v_seen text[] := '{}'; v_got text; v_f text; v_other text; v_lvl uuid; v_n integer;
begin
  v_was := public.svc_fee_schedule_registrations_v2(true);
  select g.* into r from pipeline.fee_schedule_registrations g where g.state = 'held' and cardinality(g.codes) = 1 and g.skip_vet
     and exists (select 1 from catalogue.course_registrations cr join catalogue.course_regulatory_observations o on o.course_id = cr.course_id and nullif(btrim(o.vet_national_code), '') is not null where cr.registration_code = g.codes[1]) order by g.schedule_key limit 1;
  if r.schedule_key is null then raise exception 's2361 setup: no held list that names one vocational course'; end if;
  select cr.course_id into v_c from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active' where cr.registration_code = r.codes[1] and cr.status = 'active';
  v_common := (security.reader_rule_v1((select c.provider_id from catalogue.courses c where c.id = v_c), 'fees', 'schedule_amount_range', null)->>0)::numeric;

  -- (A)
  j := security.fee_schedule_registration_vocational_set_v1(r.schedule_key, true, 'rolled-back test s2361');
  v_now := public.svc_fee_schedule_registrations_v2(true); v_low := (v_now #>> array[r.schedule_key, 'codeFloors', r.codes[1]])::numeric;
  if v_low is null or v_low >= v_common or (select count(*) from jsonb_object_keys(v_now->r.schedule_key->'codeFloors')) <> 1 then raise exception '(A) lowest fee % beside the common %: %', v_low, v_common, v_now->r.schedule_key; end if;
  if (v_now #- array[r.schedule_key, 'codeFloors']) is distinct from v_was then raise exception '(A) another part of a list changed'; end if;
  if j->'lowest_fees' is distinct from v_now->r.schedule_key->'codeFloors' or public.svc_fee_schedule_registrations_v2(false) is distinct from (select jsonb_object_agg(k, v) from jsonb_each(v_was) z(k, v) where not coalesce((v->>'held')::boolean, false)) then raise exception '(A) the answer or the lists in use differ: %', j; end if;
  j := security.fee_schedule_registration_vocational_set_v1(r.schedule_key, true, 'rolled-back test s2361');
  if j->'changed' <> 'false'::jsonb then raise exception '(A) set twice: %', j; end if;
  -- (B)
  v_f := security.fee_schedule_period_v1(r);
  if security.d74_fee_level_reason_v2(v_c, v_low, v_f) <> 'OK' or security.d74_fee_level_reason_v2(v_c, v_low - 1, v_f) <> 'FEE_OUTSIDE_LEVEL_BAND' then raise exception '(B) the lowest fee is not the level check''s own: %', v_low; end if;

  -- (D) before (C): the way back, and the receipts
  j := security.fee_schedule_registration_vocational_set_v1(r.schedule_key, false, 'rolled-back test s2361');
  if public.svc_fee_schedule_registrations_v2(true) is distinct from v_was then raise exception '(D) not put back exactly'; end if;
  select count(*) into v_n from pipeline.admin_control_events e where e.action = 'fee_schedule_vocational_rows' and e.target = r.schedule_key and e.detail ? 'reverse' and e.created_at >= now();
  if v_n <> 2 then raise exception '(D) % receipts', v_n; end if;

  -- (C) each by itself, undone after it
  select upper(cr.registration_code) into v_other from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.lifecycle_status = 'active' and c.provider_id = (select k.provider_id from catalogue.courses k where k.id = v_c)
   where cr.status = 'active' and lower(cr.scheme) = 'cricos' and not exists (select 1 from catalogue.course_regulatory_observations o where o.course_id = c.id and nullif(btrim(o.vet_national_code), '') is not null) order by 1 limit 1;
  select l.id into v_lvl from ref.study_levels l where security.pipeline_num_v1('d74.fee_level.' || l.code || '.' || security.fee_basis_family_v1(v_f) || '.min', null) is null order by l.sort_order limit 1;
  for x in select * from (values ('names no codes'), ('not a vocational course'), ('a level without a band'), ('in use'), ('no reason'), ('no such list')) z(note) loop
    v_got := null;
    begin
      case x.note when 'names no codes' then update pipeline.fee_schedule_registrations g set codes = null where g.schedule_key = r.schedule_key;
        when 'not a vocational course' then update pipeline.fee_schedule_registrations g set codes = g.codes || v_other where g.schedule_key = r.schedule_key;
        when 'a level without a band' then update catalogue.courses c set study_level_id = v_lvl where c.id = v_c;
        when 'in use' then update pipeline.fee_schedule_registrations g set state = 'active' where g.schedule_key = r.schedule_key;
        else null; end case;
      perform security.fee_schedule_registration_vocational_set_v1(case when x.note = 'no such list' then 'no_such_list' else r.schedule_key end, true, case when x.note = 'no reason' then ' ' else 'rolled-back test s2361' end);
      v_got := 'taken'; raise exception 's2361 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; when others then v_got := sqlerrm;
    end;
    if v_got not like 'INVALID_INPUT:%' or x.note = 'not a vocational course' and v_got not like '%' || v_other || '%' then raise exception '(C) %: %', x.note, v_got; end if;
    v_seen := v_seen || x.note;
  end loop;
  -- (E) CF-247 s2363: the new rule key takes the sentence's form, refuses a broken one, and no university has a value
  perform security.reader_rule_check_v1('fees', 'schedule_tables_statement_patterns', '["\\mtables[[:space:]]+below\\M .* in {year}"]'::jsonb, null);
  v_got := null;
  begin perform security.reader_rule_check_v1('fees', 'schedule_tables_statement_patterns', '["(tables {year}"]'::jsonb, null); v_got := 'taken'; exception when others then v_got := sqlerrm; end;
  if v_got not like '%not a valid regular expression%' or exists (select 1 from pipeline.reader_rules rr where rr.rule_key = 'schedule_tables_statement_patterns') then raise exception '(E) %', v_got; end if;
  raise exception 'CF-DBTEST-PASSED s2361: the named course counts from % instead of %; every other list the same; put back exactly, 2 receipts; refused: % (% s)', v_low, v_common, array_to_string(v_seen, ', '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
