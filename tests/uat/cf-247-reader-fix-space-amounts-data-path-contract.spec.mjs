// Guards: CF-247 RULE 0.1 approval (Platform Admin, in writing, 10 Dec 2026 06:00 AEDT: "Reader: space-separated fee amounts and a university's own course data address") and the reader fix it approves: (a) a fee amount whose thousands are separated by a space, a no-break space or a comma is read and proven, and a figure no amount form reads is reported as amount_unparsed (never dropped as no_match); (b) a university's own course data address, declared in its mapping as page_view data_path, binds to the course's official link and is the international view. RULE 0.5 and 0.7: no catalogue value in the code or the migrations.
// CF-247 reader fix. supabase/functions/coverage-sweep/ondemand.ts, supabase/migrations/20261214080000_cf247_reader_fix_space_separated_amounts.sql,
// supabase/migrations/20261214080100_cf247_reader_fix_course_data_address.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const A = fs.readFileSync('supabase/migrations/20261214080000_cf247_reader_fix_space_separated_amounts.sql', 'utf8')
const B = fs.readFileSync('supabase/migrations/20261214080100_cf247_reader_fix_course_data_address.sql', 'utf8')
const OD = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
const APPROVAL = 'approved by name, in writing, by the Platform Admin on 10 Dec 2026 06:00 AEDT: "Reader: space-separated fee amounts and a'
const od = () => import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)

test('(a) the reader parses "A$43 600", a no-break space and "34,432.50"; numbers side by side are never joined', async () => {
  const m = await od()
  expect(m.feeAmount('43 600')).toBe(43600)
  expect(m.feeAmount('43 600')).toBe(43600)
  expect(m.feeAmount('43 600')).toBe(43600)
  expect(m.feeAmount('34,432.50')).toBe(34432.5)
  expect(m.feeAmount('1 234 567')).toBe(1234567)
  expect(m.feeAmount('2027 43')).toBeNaN()
  expect(m.feeAmount('4 3600')).toBeNaN()
  expect(m.feeAmount('')).toBeNaN()
  // both fee readers use it: the year pattern and the page-year pattern (test mappings, not any university's)
  expect(m.readFee('2027 international fee: A$43 600 per year', { patterns: { fee: '2027 international fee:?\\s*A\\$([0-9][0-9,\\s]*[0-9])' } }, 2027)?.amount).toBe(43600)
  expect(m.readFee(m.prepareText('<p>2027 international fee: A$43&nbsp;600 per year</p>'), { patterns: { fee: '2027 international fee:?\\s*A\\$([0-9][0-9,\\s]*[0-9])' } }, 2027)?.amount).toBe(43600)
  const py = { patterns: { fee_page_year: 'Annual tuition fee\\s*A\\$([0-9][0-9,\\s]*[0-9](?:\\.[0-9]{2})?)' }, fee: { year_from_page: true }, year_context: [{ source: 'text', re: 'course year {year}' }] }
  expect(m.readFeePageYear('Selected course year 2027. Annual tuition fee A$47 200 per 120 credit points', null, py, 2027)).toMatchObject({ status: 'read', fee: { amount: 47200 } })
  expect(m.readFeePageYear('Selected course year 2027. Annual tuition fee A$34,432.50 per year', null, py, 2027)).toMatchObject({ status: 'read', fee: { amount: 34432.5 } })
  // a figure the pattern found but no amount form reads is flagged amount_unparsed, never dropped as no_match (COORD 10 Dec 06:20)
  const loose = { patterns: { fee: '2027 international fee:?\\s*A\\$([0-9][0-9 .]*[0-9])' }, page_view: { type: 'none' } }
  expect(m.readFeeDetail('2027 international fee: A$43.600.00 per year', loose, 2027)).toMatchObject({ fee: null, status: 'amount_unparsed' })
  expect(m.readFee('2027 international fee: A$43.600.00 per year', loose, 2027)).toBeNull()
  expect(m.readFields('2027 international fee: A$43.600.00 per year', loose, 2027, null, '')).toMatchObject({ fee: null, fee_status: 'amount_unparsed', fee_refused: 'amount_unparsed' })
  expect(m.readFields('2027 international fee: A$43 600 per year', loose, 2027, null, '')).toMatchObject({ fee_status: 'read', fee: { amount: 43600 } })
  expect(m.readFields('2027 international fee: A$400 per year', loose, 2027, null, '')).toMatchObject({ fee: null, fee_status: 'no_match' })
  expect(m.readFeePageYear('Selected course year 2027. Annual tuition fee A$47.200.00 per year', null,
    { ...py, patterns: { fee_page_year: 'Annual tuition fee\\s*A\\$([0-9][0-9 .]*[0-9])' } }, 2027)).toEqual({ status: 'amount_unparsed' })
  expect(OD.match(/feeAmount\(r\[1\]\)/g)).toHaveLength(2)
  expect(OD).not.toContain('Number(String(r[1] || "").replace(/,/g, ""))')
})

test('(a) the database amount forms accept the same separators; only the whole-part digits a placeholder puts in, never the cents', () => {
  expect(A).toContain(APPROVAL)
  expect(A).toMatch(/^-- Replaces: security\.fee_amount_forms_rx_v1 \(pg_get_functiondef md5 e435b59d0281447c6ee6a7a3a630ccc4/m)
  expect(A).toMatch(/^-- Retires: nothing\.$/m)
  expect(A).toContain("if md5(pg_get_functiondef('security.fee_amount_forms_rx_v1(numeric,uuid)'::regprocedure)) <> 'e435b59d0281447c6ee6a7a3a630ccc4' then")
  expect(A).toContain("chr(1), '[ ' || chr(160) || chr(8239) || ']?')")
  expect(A).toContain("regexp_replace(trim_scale(p_amount)::text, '(?<![.][0-9]{0,20})([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\\1' || chr(1), 'g') trim_g")
  expect(A).toContain("regexp_replace(trunc(p_amount)::bigint::text, '([0-9])(?=(?:[0-9]{3})+(?![0-9]))', '\\1' || chr(1), 'g') whole_g")
  // the forms stay the reader rule; the read-back proves a space, a no-break space and no join of two numbers
  expect(A).toContain("security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)")
  expect(A).toContain("and not 'A$1 2345' ~ ('A[$]' || rx) and not 'A$12 3450' ~ ('A[$]' || rx)")
})

test('(b) the mapping declares the data address; v2 binds it on the link\'s own host from the link\'s slug, v1 retires', () => {
  expect(B).toContain(APPROVAL)
  expect(B).toMatch(/^-- Retires: security\.d74_same_course_page_v1 \(marked retiring in pipeline\.component_register, replaced by security\.d74_same_course_page_v2\)\.$/m)
  for (const [sig, md] of [['security.d74_same_course_page_v1(uuid,text,text)', '88bce0244521bd1c40498de039127594'], ['security.d74_course_pages_v1(uuid,uuid)', '29ebb20026bd33c1cc84de318f8c6050'],
    ['security.course_page_refind_v1(uuid,text,boolean,text)', '895126ad22ab105cbb88707d6445b140'], ['security.uni_adapter_mapping_check_v1(jsonb)', '4db28e5899fbd98a4fe0857827a63db3']]) {
    expect(B).toContain(`if md5(pg_get_functiondef('${sig}'::regprocedure)) <> '${md}' then`)
  }
  expect(B).toContain("v.mapping#>>'{page_view,type}' in ('query', 'data_path')")
  expect(B).toContain("or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))")
  expect(B).toContain("and security.provider_page_host_v1(p_provider, p_source) = 'own'")
  expect(B).toContain("and (select host from canon where which = 'link') = (select host from canon where which = 'source')")
  expect(B).toContain("and (select upath from canon where which = 'source') ~ security.page_view_data_path_rx_v1(views.tpl, slug.s)))")
  expect(B).toContain("'\\{year\\}', '[0-9]{4}'), '\\{any\\}', '[^/]+'),")
  // both callers move to v2; the mapping check accepts the type and refuses a data_path without a valid template
  expect(B).toContain('$n$security.d74_same_course_page_v2(p_provider,l.url,e.source_url)$n$')
  expect(B).toContain("$n$security.d74_same_course_page_v2(v_pid, g.url, v_best->>'url')$n$")
  expect(B).toContain("'local_storage', 'click', 'not_found', 'data_path') then v_err := v_err || 'page_view.type'::text; end if;")
  expect(B).toContain("if p->'page_view'->>'type' = 'data_path' and security.page_view_data_path_rx_v1(p->'page_view'->>'template', 'slug') is null then")
  expect(B).toContain("'retiring', 'security.d74_same_course_page_v2(uuid,text,text)',")
  // the read-back: v2 gives v1's answer wherever no data_path is declared
  expect(B).toContain("where security.d74_same_course_page_v1(s.p, s.link, s.src) is distinct from security.d74_same_course_page_v2(s.p, s.link, s.src)")
})

test('(b) the fields reader takes the declared data address as the international view, with the mapping\'s marker when it names one', async () => {
  const m = await od()
  const t = '/data/{year}/intl/{any}/{slug}'  // a test template, not any university's
  const dp = { page_view: { type: 'data_path', template: t } }
  expect(m.dataPathTemplateOk(t)).toBe(true)
  for (const bad of ['/data/{year}', '/a/{slug}/{slug}', 'a/{slug}', '/a/(x)/{slug}', '']) expect(m.dataPathTemplateOk(bad), bad).toBe(false)
  expect(m.dataPathMatches('https://www.example.edu/data/2027/intl/bu/a-course', dp)).toBe(true)
  expect(m.dataPathMatches('https://www.example.edu/data/2027/intl/bu/a-course?x=1', dp)).toBe(true)
  expect(m.dataPathMatches('https://www.example.edu/data/27/intl/bu/a-course', dp)).toBe(false)
  expect(m.dataPathMatches('https://www.example.edu/courses/a-course', dp)).toBe(false)
  expect(m.dataPathMatches('https://www.example.edu/data/2027/intl/bu/a-course', { page_view: { type: 'query', template: t } })).toBe(false)
  const text = '{ "offerYear": 2027, "studentType": "International", "overview": "A$47 200 per 120 credit points" }'
  expect(m.internationalView('{ "x": 1 }', dp, 2027, 'https://www.example.edu/data/2027/intl/bu/a-course')).toBe(true)
  expect(m.internationalView(text, { page_view: { ...dp.page_view, marker: '"studentType": "International"' } }, 2027, 'https://www.example.edu/data/2027/intl/bu/a-course')).toBe(true)
  expect(m.internationalView('{ "studentType": "Domestic" }', { page_view: { ...dp.page_view, marker: '"studentType": "International"' } }, 2027, 'https://www.example.edu/data/2027/intl/bu/a-course')).toBe(false)
  // readFields: the data page's fee is read with the page's own year (year_context from the address) and the space-separated amount
  const map = { ...dp, patterns: { fee_page_year: 'A\\$([0-9][0-9,\\s]*[0-9]) per 120 credit points' }, fee: { period: 'year', year_from_page: true }, year_context: [{ source: 'url', re: '/data/{year}/intl/' }] }
  const out = m.readFields(text, map, 2027, 'https://www.example.edu/data/2027/intl/bu/a-course', text)
  expect(out.international_view).toBe(true)
  expect(out.fee_status).toBe('read')
  expect(out.fee).toMatchObject({ amount: 47200, year: 2027, year_basis: 'page' })
  // the same page at an address that is not the declared data address keeps today's rule (the marker near the fee block)
  expect(m.readFields('{ "overview": "A$47 200 per 120 credit points" }', map, 2027, 'https://www.example.edu/courses/a-course', '').international_view).toBe(false)
})

test('RULE 0.5 and 0.7: no university address, host, year or word in the code or the migrations of this fix', () => {
  const added = OD.split('\n').filter((l) => /dataPath|feeAmount|data_path/.test(l)).join('\n') + A + B
  expect(added).not.toMatch(/https?:\/\/(?!\.\.\.)[a-z]/i)
  expect(added).not.toMatch(/\.edu\.au|latrobe|la trobe/i)
  expect(added).not.toMatch(/\/20[0-9]{2}\//)
  expect(A.replace(/md5 [0-9a-f]{32}|'[0-9a-f]{32}'/g, '')).not.toMatch(/\b(43|47)[ ,]?[0-9]00\b/)
})
