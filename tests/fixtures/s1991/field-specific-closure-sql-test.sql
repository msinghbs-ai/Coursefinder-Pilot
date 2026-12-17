-- Guards: CF-247 s1991 field-specific closure (Platform Admin approval, SS-Programme-Control #3452 item 1; #3450): a course missing from the university's
-- fee list is closed as not published for the fee field only; its intake gap goes on to the intake's own sources.
-- One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $t$
declare c uuid; d jsonb; l jsonb;
begin
  select x.id into c from catalogue.courses x where not exists (select 1 from catalogue.course_links k where k.course_id = x.id) order by x.id limit 1;
  insert into pipeline.closure_fields (field, attribute, label, d74_field, flag_fields, year_list, sort, active, updated_at) values
    ('fees', 'provider_tuition', 'Fees', 'fees', '{}', true, 1, true, now()), ('intakes', 'intakes', 'Intakes', 'intakes', '{}', true, 2, true, now())
  on conflict do nothing;
  l := jsonb_build_object('list_state', 'checked', 'not_in_list', jsonb_build_array(c), 'lists', '[]'::jsonb, 'list_keys', 'fixture_fee_list', 'fingerprint', 'fx');
  d := security.gap_decide_v1(c, 'provider_tuition', 2027, l);
  if d->>'action' = 'closed' and d->>'class' = 'not_published_for_year' then raise notice 'PASS 1 the fee list still closes the fee field'; else raise notice 'FAIL 1 %', d; end if;
  d := security.gap_decide_v1(c, 'intakes', 2027, l);
  if coalesce(d->>'class', '') <> 'not_published_for_year' and d->>'reason' not like 'Not in the university''s own %' then raise notice 'PASS 2 the fee list never closes an intake gap (%)', d->>'action';
  else raise notice 'FAIL 2 %', d; end if;
  l := jsonb_build_object('list_state', 'checked', 'not_in_list', '[]'::jsonb, 'lists', '[]'::jsonb, 'list_keys', 'fixture_fee_list', 'fingerprint', 'fx');
  if (security.gap_decide_v1(c, 'intakes', 2027, l))->>'action' = d->>'action' then raise notice 'PASS 3 the intake decision is the same as for a course the list names'; else raise notice 'FAIL 3'; end if;
end $t$;
rollback;
