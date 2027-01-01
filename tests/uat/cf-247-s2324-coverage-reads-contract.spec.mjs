// Guards: CF-247 s2324, the server reads of UI-CompletenessReasons and UI-UniversityClaims (COORD-S1 release 519 section 2): the missing values are the coverage section's own, each has exactly one
// reason, a reader that found nothing never counts as "held" or "not published", the reads are rank 3 and read only, and a claim is a note that nothing in the engine asks.
// Database half: supabase/tests/s2324_coverage_reads.sql (every row against the live section, the sums, the access, the claims).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
const DIR = 'supabase/migrations', files = fs.readdirSync(DIR).filter((f) => f.endsWith('.sql')).sort(), FILE = files.find((f) => f.includes('_s2324_')), M = fs.readFileSync(`${DIR}/${FILE}`, 'utf8')
const code = M.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, ''), flat = (t) => t.replace(/\s+/g, '').toLowerCase()
const fn = (name) => { const i = code.indexOf(`create function ${name}(`); expect(i, name).toBeGreaterThan(-1); return code.slice(i, code.indexOf('$function$;', i)) }

test('the courses and the seven tests are the coverage section\'s, word for word', () => {
  const src = files.filter((f) => f < FILE).map((f) => fs.readFileSync(`${DIR}/${f}`, 'utf8')).filter((t) => /function\s+security\.admin_course_delivery_v1\(p_section text\)/i.test(t)).pop()
  const section = flat(src.slice(src.search(/function\s+security\.admin_course_delivery_v1\(p_section text\)/i))), mine = flat(fn('security.admin_coverage_reasons_v1'))
  const tests = [...section.slice(section.indexOf('q.yr,nullif(')).matchAll(/(exists\(select1from(?:[^()]|\([^()]*\))*\))as(link|fee|intake|entry|english|scholarship)\b/g)].slice(0, 6)
  expect(tests.map((t) => t[2])).toEqual(['link', 'fee', 'intake', 'entry', 'english', 'scholarship'])
  let at = mine.indexOf("nullif(btrim(c.description),'')isnotnull"); expect(at).toBeGreaterThan(0)
  for (const [, sql, name] of tests) { const next = mine.indexOf(sql, at); expect(next, name).toBeGreaterThan(at); at = next }
  const where = "whereco.student_search_enabledandco.course_ingestion_enabledandpt.codein('university','university_college')andc.lifecycle_status='active'andp.lifecycle_status='active'"
  expect(section).toContain(where); expect(mine).toContain(where)
  expect(mine).toContain("(values('dashboard',b.kind='university'),('international',b.open_to_internationalistrue))")
})

test('one reason for each missing value, in this order; what found nothing is not fetched yet', () => {
  const f = fn('security.admin_coverage_reasons_v1'), order = ["then 'withdrawn'", "then 'held'", "then 'not_published'", "else 'not_fetched' end as why"].map((s) => f.indexOf(s))
  expect(order.every((x, i) => x > 0 && (!i || x > order[i - 1]))).toBe(true)
  expect(f).toContain("l.outcome='held' and l.source_kind in ('d74_batch','bulk_admit','validator_outcome')")
  for (const s of ['reader_result', 'capture_vet', 'course_page_cycle\'']) expect(f).not.toContain(s)
  expect(f).toContain('(a.reporting_year=g.yr or (a.reporting_year is null and not g.yearly))'); expect(f).toContain("when l.outcome is null and a.course_id is not null then 'not_published'")
})

test('the shape the screens read', () => {
  const f = fn('security.admin_coverage_reasons_v1')
  for (const k of ['missing', 'not_published', 'not_published_check_again', 'held', 'withdrawn', 'not_fetched', 'not_fetched_page_stored', 'not_published_recorded', 'oldest_not_published_check', 'measured_at', 'report_rows']) expect(f).toMatch(new RegExp(`as ${k}\\b`))
  expect(fn('security.admin_university_claims_v1')).toContain("jsonb_build_object('provider_id', c.provider_id, 'lane', c.lane, 'field', c.field, 'claimed_at', c.claimed_at)")
})

test('rank 3, read only, never for a signed-out browser; the claim functions are the service role\'s', () => {
  for (const n of ['security.admin_coverage_reasons_v1', 'security.admin_university_claims_v1']) {
    const f = fn(n); expect(f).toContain('stable security definer'); expect(f).toContain('auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3')
    expect(f).not.toMatch(/\b(insert into|update|delete from)\b/i)
  }
  expect(M).toMatch(/from public, anon, authenticated;\ngrant execute on function security\.admin_coverage_reasons_v1/); expect(M).toMatch(/university_claim_close_v1\(bigint, text\) to service_role;/)
  expect(M).toContain('alter table pipeline.university_claims enable row level security;')
})

test('one open claim for a university, lane and field; a closed one is kept; no other migration asks a claim', () => {
  expect(code).toContain('(provider_id, lower(lane), lower(field)) where released_at is null'); expect(code).not.toMatch(/delete\s+from|\bdrop\b|\btruncate\b/i)
  // the one reader allowed beside the screen: the list of missing readers (s2390) shows who has claimed a line. It is a read for people; it writes nothing and no work asks it
  const LIST = files.find((f) => f.includes('_s2390_reader_gap_queue'))
  for (const f of files.filter((x) => x !== FILE && x !== LIST)) expect(fs.readFileSync(`${DIR}/${f}`, 'utf8'), f).not.toContain('university_claims')
  const list = fs.readFileSync(`${DIR}/${LIST}`, 'utf8')
  expect(list.match(/university_claims/g)).toHaveLength(1); expect(list).not.toMatch(/\b(insert into|update|delete from) pipeline\.(?!platform_toolset_settings|component_register)/i)
})

test('no catalogue value in the code', () => { expect(code).not.toMatch(/https?:\/\/[a-z]|\.edu\b|\b\d{6}[A-Z]\b|\bS[123]-/) })
