-- CF-247 s2042: rolled back. The rules digest is stable, follows a fees.schedule_* rule change, and the verified apply refuses rows with no digest or a
-- stale one before any write.
do $t$
declare reg record; d0 text; d1 text; r jsonb; tried int := 0; checked int := 0; reasons text[] := '{}';
begin
  select security.fee_schedule_rules_digest_v1(null) into d0;
  if d0 !~ '^[0-9a-f]{64}$' or d0 <> security.fee_schedule_rules_digest_v1(null) then raise exception 'digest not stable: %', d0; end if;
  for reg in select r.provider_cricos, r.fee_year, r.schedule_key, s.provider_id from pipeline.fee_schedule_registrations r
               join pipeline.sources s on s.url = r.url and s.source_type = 'provider_fee_schedule'
              where r.state = 'active' and not r.capture_only order by r.schedule_key limit 12 loop
    tried := tried + 1;
    d0 := security.fee_schedule_rules_digest_v1(reg.provider_id);
    if (public.svc_fee_schedule_rules_digest_v1(reg.provider_cricos)->>'digest') is distinct from d0
       and (public.svc_fee_schedule_rules_digest_v1(reg.provider_cricos)->>'provider_id')::uuid = reg.provider_id then raise exception 'service digest differs'; end if;
    begin
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, gen_random_uuid(), repeat('a', 64),
             'International tuition fees ' || reg.fee_year, '[{"course_cricos":"000000A","amount":1,"quote":"x"}]'::jsonb);
      reasons := reasons || coalesce(r->>'reason', 'none');
      if r->>'reason' not in ('FEE_RULES_DIGEST_MISSING', 'FIRST_YEAR_PERIOD_UNPROVED') then raise exception 'row with no digest not refused: %', r; end if;
      if r->>'reason' = 'FEE_RULES_DIGEST_MISSING' then
        r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, gen_random_uuid(), repeat('a', 64),
               'International tuition fees ' || reg.fee_year, jsonb_build_array(jsonb_build_object('course_cricos','000000A','amount',1,'quote','x','rules_digest',repeat('b',64))));
        if r->>'reason' is distinct from 'FEE_RULES_CHANGED_SINCE_READ' then raise exception 'stale digest not refused: %', r; end if;
        update pipeline.reader_rules set value = coalesce(value, '[]'::jsonb) || '["s2042 probe"]'::jsonb
         where scope = 'provider' and provider_id = reg.provider_id and field = 'fees' and rule_key = 'schedule_exclude_title_patterns' and state = 'active';
        if not found then
          insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
          values ('provider', reg.provider_id, 'fees', 'schedule_exclude_title_patterns', '["s2042 probe"]', 'active', 's2042 test');
        end if;
        d1 := security.fee_schedule_rules_digest_v1(reg.provider_id);
        if d1 = d0 then raise exception 'digest did not follow a rule change'; end if;
        r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, gen_random_uuid(), repeat('a', 64),
               'International tuition fees ' || reg.fee_year, jsonb_build_array(jsonb_build_object('course_cricos','000000A','amount',1,'quote','x','rules_digest',d0)));
        if r->>'reason' is distinct from 'FEE_RULES_CHANGED_SINCE_READ' then raise exception 'rule change since read not refused: %', r; end if;
        checked := checked + 1;
        begin  -- the current digest passes; the next check (the retained copy, here a random id) is the one that stops it
          r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, gen_random_uuid(), repeat('a', 64),
                 'International tuition fees ' || reg.fee_year, jsonb_build_array(jsonb_build_object('course_cricos','000000A','amount',1,'quote','x','rules_digest',d1)));
          if r->>'reason' in ('FEE_RULES_CHANGED_SINCE_READ', 'FEE_RULES_DIGEST_MISSING') then raise exception 'current digest refused: %', r; end if;
          reasons := reasons || ('current:' || coalesce(r->>'reason', 'none'));
        exception when no_data_found then reasons := reasons || 'current:passed_to_retained_copy_check'::text;
        end;
        exit;
      end if;
    exception when no_data_found or too_many_rows then null;
             when raise_exception then if sqlerrm like 'D-4:%' then null; else raise; end if;
    end;
  end loop;
  if checked = 0 then raise exception 'no registration reached the digest check (tried %, reasons %)', tried, reasons; end if;
  raise exception 'CF-DBTEST-PASSED s2042 tried % checked % reasons %', tried, checked, reasons;
end $t$;
