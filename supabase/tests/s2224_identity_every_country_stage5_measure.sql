-- Guards: CF-247 s2224 Identity-EveryCountry stage 5 (COORD-S1 release 348 §2): name parts set aside in identity step 3, and the Australian measure. Run after the migration, then rolled back.
-- Part 1, Massey (S1-Acceptance 12:40 (4)): the three New Zealand pages are matched by step 3 only once the parts named by
-- all.identity_title_ignore_patterns are set aside. Without the key each gives no match (refuse); with a fixture value for the university (set
-- inside this transaction only; S3-FieldConfig sets the real value as configuration) each is matched to its own course, basis
-- exact_title_parts_ignored; a page whose name, its parts set aside, fits two courses with no printed part to tell them apart is not matched.
-- Part 2, measure only, changes nothing (release 348 §2 "measure first in Australia"): the active Australian fees and starts whose evidence is the
-- course's own active official link, sampled by evidence and course; for each, the identity outcome of that page. A row whose page identity is
-- not "matched" to its course rests on the official link alone. Counts are posted; no row is touched.
-- Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_pairs int := 700;   -- fixed: evidence and course pairs sampled per field in part 2 (one statement under the time limit)
  v_prov uuid; x record; o record; bad jsonb := '[]'::jsonb; p1 jsonb := '[]'::jsonb; p2 jsonb := '{}'::jsonb; f text;
  v_pop int; v_n int; v_rows int; v_off int; v_by jsonb;
begin
  -- part 1
  select k.provider_id into v_prov from catalogue.courses k where upper(k.course_code) = 'MY0010' and k.lifecycle_status = 'active';
  for x in select * from (values ('c17b4ae6-8f3e-4c46-8441-6ddb0741f23b'::uuid, 'MY0010'), ('d8dccd83-bf5e-4bc3-8b9f-647556a56dbf'::uuid, 'MY0108'),
                                 ('ddf72f12-cfc0-4864-9dbf-92776ca24348'::uuid, 'MY0128')) v(ev, code) loop
    select i.outcome, i.reason, i.course_id, i.basis into o from security.course_identity_outcome_v2(v_prov, x.ev) i;
    p1 := p1 || jsonb_build_object('code', x.code, 'before', o.outcome || coalesce(':' || o.reason, '') || coalesce(':' || o.basis, ''));
    if o.outcome = 'matched' then bad := bad || jsonb_build_object('c', x.code, 'why', 'matched before any name part is set aside'); end if;
  end loop;
  -- fixture: the university's value of the new key (a level suffix on our record; a short form after a dash on the page)
  insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, state, reason)
  values ('provider', v_prov, 'all', 'identity_title_ignore_patterns', jsonb_build_array('\s*\(Level [0-9]+\)', '\s+[–-]\s+[A-Za-z]+\s*$'), 'active',
          's2224 stage 5 rolled-back test fixture only');
  for x in select * from (values ('c17b4ae6-8f3e-4c46-8441-6ddb0741f23b'::uuid, 'MY0010'), ('d8dccd83-bf5e-4bc3-8b9f-647556a56dbf'::uuid, 'MY0108'),
                                 ('ddf72f12-cfc0-4864-9dbf-92776ca24348'::uuid, 'MY0128')) v(ev, code) loop
    select i.outcome, i.reason, i.course_id, i.basis into o from security.course_identity_outcome_v2(v_prov, x.ev) i;
    p1 := (select jsonb_agg(case when e->>'code' = x.code then e || jsonb_build_object('after', o.outcome || coalesce(':' || o.reason, '') || coalesce(':' || o.basis, '')) else e end)
             from jsonb_array_elements(p1) e);
    if o.outcome is distinct from 'matched' or o.basis is distinct from 'exact_title_parts_ignored'
       or o.course_id is distinct from (select k.id from catalogue.courses k where upper(k.course_code) = x.code and k.provider_id = v_prov and k.lifecycle_status = 'active') then
      bad := bad || jsonb_build_object('c', x.code, 'why', 'not matched to its own course with the parts set aside'); end if;
  end loop;
  -- the same name at two levels and no printed part: a second course of the same name at another level makes MY0010's page ambiguous
  -- fixture: another active course of the university takes MY0010's name at Level 8 (inside this transaction only)
  update catalogue.courses set canonical_title = (select regexp_replace(k.canonical_title, '\(Level 7\)', '(Level 8)') from catalogue.courses k
                                                   where upper(k.course_code) = 'MY0010' and k.provider_id = v_prov and k.lifecycle_status = 'active')
   where id = (select k.id from catalogue.courses k where k.provider_id = v_prov and k.lifecycle_status = 'active'
                  and upper(k.course_code) not in ('MY0010', 'MY0108', 'MY0128') order by k.course_code limit 1);
  select i.outcome, i.reason into o from security.course_identity_outcome_v2(v_prov, 'c17b4ae6-8f3e-4c46-8441-6ddb0741f23b'::uuid) i;
  p1 := p1 || jsonb_build_object('code', 'MY0010 with a Level 8 twin', 'after', o.outcome || coalesce(':' || o.reason, ''));
  if o.outcome is distinct from 'hold' or o.reason is distinct from 'ambiguous_title_parts_ignored' then
    bad := bad || jsonb_build_object('c', 'MY0010 twin', 'why', 'two levels and no printed part, expected hold ambiguous_title_parts_ignored'); end if;

  -- part 2 (measure)
  foreach f in array array['fees', 'starts'] loop
    with rowsx as (
      select r.course_id, r.evidence_id, k.provider_id from catalogue.course_fees r
        join catalogue.courses k on k.id = r.course_id join catalogue.providers p on p.id = k.provider_id join ref.countries kc on kc.id = p.country_id and kc.iso_alpha2 = 'AU'
       where f = 'fees' and r.status = 'active' and r.evidence_id is not null
      union all
      select r.course_id, r.evidence_id, k.provider_id from catalogue.course_intakes r
        join catalogue.courses k on k.id = r.course_id join catalogue.providers p on p.id = k.provider_id join ref.countries kc on kc.id = p.country_id and kc.iso_alpha2 = 'AU'
       where f = 'starts' and r.status = 'active' and r.evidence_id is not null),
    pairs as (select rx.course_id, rx.evidence_id, rx.provider_id, count(*) n from rowsx rx
                join pipeline.evidence_artifacts e on e.id = rx.evidence_id
               where exists (select 1 from catalogue.course_links l where l.course_id = rx.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                               and lower(rtrim(l.url, '/')) = lower(rtrim(e.source_url, '/')))
               group by 1, 2, 3),
    pop as (select count(*) np, coalesce(sum(n), 0) nr from pairs),
    smp as (select * from pairs order by md5(evidence_id::text || course_id::text) limit v_pairs),
    judged as (select s.n, case when o2.outcome = 'matched' and o2.course_id = s.course_id then 'matched'
                                when o2.outcome = 'matched' then 'matched_other_course'
                                else coalesce(o2.outcome, 'none') || ':' || coalesce(o2.reason, '') end v
                 from smp s left join lateral (select * from security.course_identity_outcome_v2(s.provider_id, s.evidence_id) limit 1) o2 on true)
    select (select np from pop), (select nr from pop), (select count(*) from judged), (select coalesce(sum(n), 0) from judged where v <> 'matched'),
           (select jsonb_object_agg(v, jsonb_build_array(c, r)) from (select v, count(*) c, sum(n) r from judged group by v) z)
      into v_pop, v_rows, v_n, v_off, v_by;
    p2 := p2 || jsonb_build_object(f, jsonb_build_object('official_link_pairs', v_pop, 'rows_on_them', v_rows, 'sampled_pairs', v_n, 'sampled_rows_not_matched', v_off, 'by_outcome_pairs_rows', v_by));
  end loop;

  if jsonb_array_length(bad) > 0 then
    raise exception 's2224 stage 5 measure FAILED · %', jsonb_build_object('bad', bad, 'massey', p1, 'au', p2)::text;
  end if;
  raise exception 'CF-DBTEST-PASSED s2224 stage 5 measure · %', jsonb_build_object('massey', p1, 'au', p2)::text;
end $t$;
