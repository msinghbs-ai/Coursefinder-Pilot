// Guards: UI-CoverageCompleteness (Platform Admin named approval, 13 Dec 2026 19:53, PC-COVERAGE-20261213-01): Coverage & completeness > Courses is one screen led by the provider coverage dashboard (two cohorts never summed, seven-field preset, priority three, missing and one-short modes, provider detail, both CSV exports); coverage for every rank that opens the page, readers and hourly activity only for the operational rank, enforced on the server; authoritative coverage fails closed; independently validated rank-6 sections are unavailable on mismatch; every field, ETA, completeness trend and link refresh kept once; no legacy switch, no country or provider literal
// CF-247 s1946. supabase/migrations/20261217020000_cf247_s1946_ui_coverage_completeness.sql, src/ui-v1/StudySearchCoverage/
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { assemble, readDashboard, sectionsFor, comparableCoverage } from '../../src/ui-v1/StudySearchCoverage/report.js'
import { aggregate, csv, sum } from '../../src/ui-v1/StudySearchCoverage/coverage.js'
import { aggregateOps, bucketLabel, hourlyCsv, duration } from '../../src/ui-v1/StudySearchCoverage/operations.js'

function fixture() {
  const regions=[{iso:'AU',name:'Australia',currency:'AUD',tracked:true},{iso:'NZ',name:'New Zealand',currency:'NZD',tracked:false}]
  const cohorts=['dashboard','international'].flatMap(scope=>regions.map((place,i)=>({
    scope,country:place.iso,yr:2027,courses:2,measured_at:'2026-12-13T08:13:44.000Z', report_rows:4,
    provider_id:'11111111-1111-1111-1111-11111111111'+i
  })))
  const coverage=cohorts.map((r,i)=>({...r,kind:'university',display_name:i===0?'=Sample':'Example',cricos:'T01',
    complete:1,priority_complete:1,filled:[2,2,1,2,2,2,2],last_gaps:[0,0,1,0,0,0,0],
    core:[2,1,2],core_last:[0,1,0],matrix_signal:0,matrix_last:0,regions:i?null:regions
  }))
  const readers=cohorts.map(r=>({...r,readers:Array(7).fill('Partial'),cycle_copies:2,fields_results:1,fee_rule:false,
    schedules:1,intake_rule:true,calendar_year:null,entry_sources:1
  })).reverse()
  const activity=cohorts.map(r=>({...r,activity:r.country==='NZ'?[]:[
    // 4 checks, 2 receipts on one course and field, 1 repeat, 1 held binding.
    [1,1,4,2,1,1,1,0,0,0,0,0,1,0,0,120,2,1026,2,0,0],
    [0,0,1,1,1,0,0,0,0,0,0,0,0,1,1,60,1,0,0,0,0],
    [8,2,2,0,0,0,0,1,1,0,0,0,1,0,0,0,0,0,0,0,0]
  ]})).reverse()
  return [coverage,readers,activity]
}


const client = (data, calls, fault) => ({ rpc(name, { p_section }) {
  expect(name).toBe('admin_course_delivery_v1'); calls.push(p_section)
  return { async abortSignal() { return fault?.[p_section] ? { error: { code: fault[p_section] } } : { data: data[['coverage', 'readers', 'activity'].indexOf(p_section)] } } }
} })

test('two overlapping populations stay separate; readers match by provider', () => {
  const { rows } = assemble(fixture())
  const summary = aggregate(rows.filter(x => x.scope === 'international' && x.country === 'AU'))
  expect(summary.courses).toBe(2)
  expect(summary.priority_complete).toBe(1)
  expect(sum(summary.last_gaps)).toBe(1)
  expect(aggregateOps(rows.filter(x => x.scope === 'international' && x.country === 'NZ'), 24, -1, null).all.checks).toBe(0)
  expect(rows[0].regions.map(r => r.iso)).toEqual(['AU', 'NZ'])
})

test('hour and field filters keep attempts, distinct admissions and receipts; Melbourne hours; spreadsheet-safe CSV', () => {
  const { rows: both, times } = assemble(fixture()), rows = both.filter(x => x.scope === 'international')
  expect(aggregateOps(rows, 24, -1, null).all.checks).toBe(7)
  expect(aggregateOps(rows, 6, -1, null).all.checks).toBe(5)
  const all = aggregateOps(rows, 6, 1, 1).all
  expect([all.checks, all.writes, all.admitted, all.repeat, all.binding, all.proofHeld]).toEqual([4, 2, 1, 1, 1, 1])
  expect(duration(all.validateLag, all.validated)).toBe('8m 33s')
  expect(duration(0, 0)).toBe('—')
  expect(bucketLabel(times[2], 1)).toBe('18:00')
  expect(hourlyCsv(both, 6, -1, null).split('\r\n').length).toBe(97)
  expect(csv(both).includes("'=Sample") && hourlyCsv(both, 6, 1, 1).includes("'=Sample")).toBe(true)
})

test('incomplete, conflicting, malformed and mixed-hour reports fail as a whole', () => {
  for (const change of [
    v => v[1].pop(), v => v[1][0].yr++, v => v[0][0].courses++, v => { v[2][0] = v[2][1] },
    v => v[2][1].activity[0][2]++, v => { v[2][1].activity[0][0] = 24 },
    v => { v[0][0].complete = 3 }, v => v[2].forEach(row => { row.measured_at = '2026-12-13T08:15:00.000Z' }),
  ]) { const data = fixture(); change(data); expect(() => assemble(data)).toThrow() }
})

test('the client asks only for what the rank may see, and fails closed', async () => {
  expect(sectionsFor(6)).toEqual(['coverage', 'readers', 'activity'])
  expect(sectionsFor(3)).toEqual(['coverage'])
  const data = fixture(), signal = new AbortController().signal
  let calls = []
  const full = await readDashboard(client(data, calls), signal, 6)
  expect(calls).toEqual(['coverage', 'readers', 'activity'])
  expect(full.operational).toBe(true)
  calls = []
  const lower = await readDashboard(client(data, calls), signal, 3)
  expect(calls).toEqual(['coverage'])
  expect(lower.operational).toBe(false)
  expect(lower.rows.every(r => r.readers === null && r.activity.length === 0)).toBe(true)
  expect(csv(lower.rows).split('\r\n').length).toBe(5)
  const partial = await readDashboard(client(data, [], { activity: '57014' }), signal, 6)
  expect(partial.availability).toEqual({readers:true, activity:false})
  expect(partial.rows.every(r => r.readers?.length === 7 && r.activity_measured_at === null)).toBe(true)
  expect(() => hourlyCsv(partial.rows, 6, -1, null)).toThrow('Hourly activity unavailable')
  const denied = { readers: '42501' }
  await expect(readDashboard(client(data, [], denied), signal, 6)).rejects.toMatchObject({ denied: true })
  await expect(readDashboard(client(data, [], { coverage: '57014' }), signal, 6)).rejects.toMatchObject({ code: '57014' })
  await expect(readDashboard(client(data, [], { coverage: '42501' }), signal, 3)).rejects.toMatchObject({ denied: true })
})

test('optional reads validate independently; reader counts remain blank when unavailable', async () => {
  const f = fixture(), signal = new AbortController().signal
  f[1].pop()
  f[2].forEach(row => { row.measured_at = '2026-12-13T08:13:50.000Z' })
  const out = await readDashboard(client(f, []), signal, 6)
  expect(out.availability).toEqual({readers:false, activity:true})
  expect(out.rows.every(r => r.readers === null && r.cycle_copies === null && r.fee_rule === null)).toBe(true)
  expect(out.times).toEqual(['2026-12-13T08:13:44.000Z', null, '2026-12-13T08:13:50.000Z'])
  const header = csv(out.rows).split('\r\n')[0].split(',')
  const line = csv(out.rows).split('\r\n')[1].split(',')
  expect(line[header.indexOf('"cycle_copies"')]).toBe('""')
  expect(line[header.indexOf('"fee_rule"')]).toBe('""')
  expect(hourlyCsv(out.rows, 6, 1, 1)).toContain('"2026-12-13T08:13:50.000Z"')
  expect(hourlyCsv(out.rows, 6, 1, 1)).toContain('"unknown: aggregate write activity only"')
  expect(() => aggregateOps(out.rows, 6, -1, null)).toThrow('Select one course population')
})
test('changed population and conflicting optional clocks cannot imply a gain', async () => {
  const f = fixture(), before = assemble(f).rows
  expect(comparableCoverage(before, structuredClone(before))).toBe(true)
  const changed = structuredClone(before)
  changed[0].courses--
  expect(comparableCoverage(before, changed)).toBe(false)
  const swapped = structuredClone(before)
  swapped[0].provider_id = '22222222-2222-2222-2222-222222222222'
  expect(comparableCoverage(before, swapped)).toBe(false)
  f[1].forEach(row => { row.measured_at = '2026-12-13T08:13:15.000Z' })
  f[2].forEach(row => { row.measured_at = '2026-12-13T08:14:13.000Z' })
  const out = await readDashboard(client(f, []), new AbortController().signal, 6)
  expect(out.availability).toEqual({readers:false, activity:false})
  expect(out.rows[0].courses).toBe(before[0].courses)
})
test('duplicate hourly tuple is unknown, not a double count; malformed coverage is fatal', async () => {
  const f = fixture()
  const row = f[2].find(r => r.activity.length)
  row.activity.push(row.activity[0])
  const signal = new AbortController().signal
  const out = await readDashboard(client(f, []), signal, 6)
  expect(out.availability).toEqual({readers:true, activity:false})
  f[0][0].courses = 0
  await expect(readDashboard(client(f, []), signal, 6)).rejects.toThrow()
})
test('server: coverage from rank 3, readers and activity rank 6, no country written in; one route, no legacy switch', () => {
  const sql = fs.readFileSync('supabase/migrations/20261217020000_cf247_s1946_ui_coverage_completeness.sql', 'utf8')
  expect(sql).toContain("if p_section = 'coverage' then v_need := 3; end if;")
  expect(sql).toContain('declare v_need integer := 6;')
  expect(sql).toContain('coalesce(security.current_role_rank(),0) < v_need')
  expect(sql).not.toMatch(/country\s*=\s*'[A-Z]{2}'/)
  expect(sql).toContain('language sql stable security invoker')
  expect(sql).toMatch(/^-- Replaces: /m)
  expect(sql).toMatch(/^-- Retires: /m)
  const main = fs.readFileSync('src/mature-main.jsx', 'utf8')
  expect(main).toContain("case'coverage':return tab==='attributes'?<CoverageAttributes rank={rank}/>:<StudySearchCoverage rank={rank} onError={err}/>")
  for (const gone of ["import('./ui-v1/CoverageTelemetryView')", "import('./ui-v1/PipelineEtaView')", "import('./ui-v1/LinkRefreshView')"]) expect(main).not.toContain(gone)
  const dir = 'src/ui-v1/StudySearchCoverage/'
  const ui = fs.readdirSync(dir).map(f => fs.readFileSync(dir + f, 'utf8')).join('\n')
  for (const gone of ['openOriginal', 'Existing tools', 'fallback={original}', 'setLegacy', '"AU"', 'CRICOS', 'NZQA', 'Newcastle']) expect(ui).not.toContain(gone)
  const page = fs.readFileSync(dir + 'index.jsx', 'utf8')
  for (const part of ['<CoverageTelemetry onError={onError}/>', '<PipelineEta onError={onError}/>', '<CompletenessTrend/>', '<LinkRefresh/>']) expect(page).toContain(part)
  // CoverageView keeps the Attributes tab; its former Courses branch now lives once, in CompletenessTrend
  expect(page).toContain('report?.rank === Number(rank) ? report : null')
  expect(page).toContain('{operational && visible && <Section id="diagnostics"')
  expect(page).toContain('{opened && <Suspense')
  const dashboard = fs.readFileSync(dir + 'dashboard.jsx', 'utf8')
  expect(dashboard).toContain('app.availability.activity ? <Activity')
  expect(dashboard).toContain('app.cohortChanged')
  const cov = fs.readFileSync('src/ui-v1/CourseCoverageView.jsx', 'utf8')
  expect(cov).toContain('export function CompletenessTrend()')
  expect(cov).not.toContain("{view!=='attributes'&&<>")
})
