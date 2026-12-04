-- StudySearch layer 1 plausibility checks, v1.1 (Coordination, 5 Dec 2026 07:30 AEDT). Read-only.
-- To list one university: add  where uni ilike '%Monash%'  to the final select. To list one check: where chk like 'F1%'.
-- Scope: active courses open to international students at AU universities and university colleges.
-- Returns one row per exception: university, course code, check, detail.
with scope as (
  select c.id, c.course_code, c.provider_id, p.canonical_name uni,
         case c.duration_unit when 'weeks' then c.duration_value/52.0 when 'months' then c.duration_value/12.0
                              when 'years' then c.duration_value end yrs
  from catalogue.courses c
  join catalogue.providers p on p.id = c.provider_id
  join ref.provider_types pt on pt.id = p.provider_type_id and pt.code in ('university','university_college')
  join ref.countries co on co.id = p.country_id and co.iso_alpha2 = 'AU'
  where c.lifecycle_status = 'active' and c.open_to_international
),
cur as (  -- current international provider tuition by year
  select f.course_id, f.fee_year, f.amount, f.basis
  from catalogue.course_fees f
  where f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international'
),
reg as (
  select course_id, max(amount) reg from catalogue.course_fees
  where status = 'active' and fee_type = 'tuition' and basis = 'registered_total_course' and amount > 0 group by 1
),
prev26 as (  -- the most recent 2026 international tuition, current or superseded
  select distinct on (course_id) course_id, amount, basis from catalogue.course_fees
  where fee_year = 2026 and fee_type = 'provider_current_tuition' and audience = 'international' and amount > 0
  order by course_id, (status = 'active') desc, updated_at desc
),
x as (
  -- F1: 2027 fee x course length against the CRICOS registered total (outside 0.85 to 1.35).
  --     Annual fees are multiplied by the course length in years (a half-year course counts half).
  --     Skipped where the register figure is below one year's fee on a course of 1.5 years or more (register holds an annual figure).
  select s.uni, s.course_code, 'F1 fee vs CRICOS total' chk,
         format('2027 %s %s; length %s y; implied total %s; CRICOS total %s; ratio %s', c.basis, c.amount, round(s.yrs, 2),
                round(case when c.basis ilike '%total%' then c.amount else c.amount*s.yrs end), r.reg,
                round((case when c.basis ilike '%total%' then c.amount else c.amount*s.yrs end) / r.reg, 2)) detail
  from scope s join cur c on c.course_id = s.id and c.fee_year = 2027 join reg r on r.course_id = s.id
  where s.yrs > 0
    and not (s.yrs >= 1.5 and c.basis not ilike '%total%' and r.reg < c.amount * 1.05)
    and not (s.yrs < 0.95 and c.basis ilike '%annual%' and c.amount between r.reg * 0.85 and r.reg * 1.35)  -- reported as F4 instead
    and (case when c.basis ilike '%total%' then c.amount else c.amount*s.yrs end) / r.reg not between 0.85 and 1.35
  union all
  -- F2: two current years on one course
  select s.uni, s.course_code, 'F2 two current fee years', string_agg(c.fee_year || ' ' || c.amount, '; ' order by c.fee_year)
  from scope s join cur c on c.course_id = s.id group by s.uni, s.course_code having count(distinct c.fee_year) > 1
  union all
  -- F3: 2027 against 2026 for the same course (outside 0.90 to 1.25, same basis family)
  select s.uni, s.course_code, 'F3 2027 vs 2026 jump', format('2027 %s %s; 2026 %s %s; ratio %s', c.basis, c.amount, p.basis, p.amount, round(c.amount/p.amount, 2))
  from scope s join cur c on c.course_id = s.id and c.fee_year = 2027 join prev26 p on p.course_id = s.id
  where (c.basis ilike '%total%') = (p.basis ilike '%total%') and c.amount/p.amount not between 0.90 and 1.25
  union all
  -- F4: a course under one year labelled with an annual fee (consumers show "per year"; the student pays less). Usually the amount is the whole-course fee: relabel as total
  select s.uni, s.course_code, 'F4 basis vs length', format('2027 %s %s; length %s years', c.basis, c.amount, round(s.yrs, 2))
  from scope s join cur c on c.course_id = s.id and c.fee_year = 2027
  where s.yrs < 0.95 and c.basis ilike '%annual%'
  union all
  -- I1: 2027 intake dated on the 1st of a month (often a month-only placeholder)
  select s.uni, s.course_code, 'I1 intake on the 1st', string_agg(coalesce(i.intake_label, '') || ' ' || i.start_date, '; ' order by i.start_date)
  from scope s join catalogue.course_intakes i on i.course_id = s.id and i.status = 'active' and i.intake_year = 2027
  where extract(day from i.start_date) = 1 group by s.uni, s.course_code
  union all
  -- I2: active 2027 intake with no date
  select s.uni, s.course_code, 'I2 intake without a date', string_agg(coalesce(i.intake_label, '?'), '; ')
  from scope s join catalogue.course_intakes i on i.course_id = s.id and i.status = 'active' and i.intake_year = 2027
  where i.start_date is null group by s.uni, s.course_code
  union all
  -- L1: no active official course link
  select s.uni, s.course_code, 'L1 no course link', ''
  from scope s join catalogue.courses cc on cc.id = s.id
  where cc.course_url is null
    and not exists (select 1 from catalogue.course_links l where l.course_id = s.id and l.status = 'active' and l.link_type = 'official_course')
  union all
  -- L2: primary link to a domestic view, an old-year handbook, or (UOW) without the international 2027 view
  select s.uni, s.course_code, 'L2 link opens the wrong view', l.url
  from scope s join catalogue.course_links l on l.course_id = s.id and l.status = 'active' and l.link_type = 'official_course' and l.is_primary
  where l.url ~* 'domestic'
     or l.url ~* '/(19|20)[0-9]{2}/' and l.url !~* '/(2026|2027)/'
     or (l.url ilike '%uow.edu.au/study/courses/%' and l.url not ilike '%students=international%year=2027%')
  union all
  -- E1: English scores outside the test's scale, or a band above IELTS overall + 1
  select s.uni, s.course_code, 'E1 English out of range', t.code || ' ' || e.overall_score
  from scope s join catalogue.course_english_requirements e on e.course_id = s.id and e.status = 'active'
  join ref.english_tests t on t.id = e.english_test_id
  where (t.code = 'IELTS' and e.overall_score not between 4.5 and 9)
     or (t.code = 'TOEFL_IBT' and e.overall_score not between 30 and 120)
     or (t.code = 'PTE' and e.overall_score not between 30 and 90)
     or (t.code in ('CAE','CPE') and e.overall_score not between 140 and 230)
  union all
  -- D1: description text naming a past year (often copied from an old handbook)
  select s.uni, s.course_code, 'D1 description names a past year', substring(c.description from '(19|20)[0-9]{2}')
  from scope s join catalogue.courses c on c.id = s.id
  where c.description ~ '\m(201[0-9]|202[0-4])\M'
)
select * from x
