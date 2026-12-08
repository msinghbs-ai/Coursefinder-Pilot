// Guards: CF-247 s1850 (COORD-20261208-467, Platform Admin approval): course fact corrections only through a governed route that needs a stored own-site page printing the quote, records the actor and approval, logs the reverse and never deletes (campus unlink refused as a delete); undated intakes are retired only where a dated intake of the same month exists in the reporting year, preview first, logged, capped.
// CF-247 s1850. supabase/migrations/20261213292500_cf247_s1850_service_corrections_and_undated_intakes.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213292500_cf247_s1850_service_corrections_and_undated_intakes.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping; nothing dropped or deleted; settings', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const k of ['intakes.undated_retire_batch', 'intakes.undated_retire_year']) expect(body).toContain(`('pipeline','${k}',`)
})

test('corrections need own-site stored evidence printing the quote; campus unlink refused; logged with the reverse', () => {
  expect(body).toContain("if security.provider_page_host_v1(c.provider_id, e.source_url) <> 'own' then raise exception")
  expect(body).toContain("not coalesce(security.gdam_printed_v1(v_txt, p_quote), false) then")
  expect(body).toContain("raise exception 'HELD:NEEDS_DELETE:")
  expect(body).toContain("if v_own is null or v_own = any (v_codes) then raise exception")
  expect(body).toContain("values ('course_facts', 'course_fact_correct', p_course::text,")
})

test('undated intakes retire only beside a dated same-month intake in the reporting year', () => {
  expect(body).toContain("and d.intake_year = v_year and extract(month from d.start_date) = m.mon order by d.start_date limit 1) dated_id")
  expect(body).toContain("select u.*, count(*) over () total from u where u.dated_id is not null order by u.course_id, u.id limit v_limit")
  expect(body).toContain("values ('intakes', 'intake_undated_retire', r.id::text,")
})

test('every applied correction republishes the course for the website and Zoho', () => {
  expect(body).toContain("perform security.gdam_publish_v1(array[p_course], 'courses', case when p_kind = 'stale_twin_hold' then 'links' else 'course_facts' end);")
  expect(body).toContain("v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');")
})
