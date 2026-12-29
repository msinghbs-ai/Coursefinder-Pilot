-- Guards: CF-247 s2240 IntakeGate-IdentityStep2 widened (COORD-S1 release 417 §2), the Australian part, half A (university ids below 8; the
-- whole list in one statement passed the time limit). Run after the migration, then rolled back.
-- Every active course of an Australian university on its bound copy whose latest signed fields read read intakes. v2 is v1 or the identity
-- test, so it names every course v1 names (none lost, by its definition; v2 is called here only where v1 says no). The courses v2 adds are those whose stored copy's identity is exactly that course, listed by university and by
-- identity basis (GOLD2 step 2 or 3; step 1 is the printed register code, which v1 already takes) for S1-Acceptance before the merge. Read only inside the rolled-back transaction. Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare v_r jsonb;
begin
  with b as (
    select g.course_id, c.course_code, c.provider_id, p.display_name pn, g.evidence_id, g.url,
           (select r.output from pipeline.reader_job_item_results r where r.evidence_id = g.evidence_id and r.status = 'ok' and r.route = 'fields_v1' order by r.recorded_at desc limit 1) o
      from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active'
      join catalogue.providers p on p.id = c.provider_id
      join ref.countries k on k.id = p.country_id
     where g.status = 'bound' and g.evidence_id is not null and c.provider_id::text < '8'
       and k.id = (select country_id from catalogue.providers where id = '0f5373c8-d724-4303-9267-739530a5ce53')),  -- an Australian university's own country row
  x as (select b.*, coalesce(security.intake_read_names_course_v1(course_id, course_code, o, url), false) v1 from b where o->>'intake_status' = 'read'),
  y as (select x.*, case when v1 then true else security.intake_read_names_course_v2(course_id, course_code, o, url, evidence_id) end v2,
               case when not v1 then (select jsonb_agg(s.basis) from security.course_identity_v2(provider_id, evidence_id) s) end basis
          from x)
  select jsonb_build_object('intake_read', count(*), 'v1', count(*) filter (where v1), 'v2', count(*) filter (where v2),
                            'gained', count(*) filter (where v2 and not v1),
                            'by_university', (select jsonb_object_agg(pn, n) from (select pn, count(*) n from y where v2 and not v1 group by pn) z),
                            'by_basis', (select jsonb_object_agg(bs, n) from (select basis->>0 bs, count(*) n from y where v2 and not v1 group by 1) z))
    into v_r from y;
  raise exception 'CF-DBTEST-PASSED s2240 AU trial A: %', v_r;
end $t$;
