// Guards: CF-247 s2241 Reader-PanelCountryHeading, release 352 §4. Only a standalone country name opens the extra panel. An unrelated heading that mentions a country ends the preceding panel.
import { test, expect } from '@playwright/test'
import { execFileSync } from 'node:child_process'

test('a scholarship threshold under a heading mentioning India cannot become an academic entry minimum', () => {
  const input = `
    import './tests/fixtures/aer-minimum-rules.mjs'
    import { aerTableMapRead } from './supabase/functions/coverage-sweep/aer-table-map.ts'
    import { entryMatrixParsed } from './supabase/functions/coverage-sweep/entry.ts'

    const refs = [{ a2: 'IN', name: 'India' }, { a2: 'NP', name: 'Nepal' }]
    const mapping = {
      shape: 'heading_panels', panel_heading: 'Entry Requirements',
      sections: [{ heading_contains: 'Undergraduate entry requirements', study_level: 'Bachelor' }]
    }
    const html = '<h2>Undergraduate entry requirements</h2>'
      + '<h3>India</h3><p>Completion of the All India Senior School Certificate with an overall average of 60%</p>'
      + '<h3>Scholarships for students from India</h3><p>Completion of the All India Senior School Certificate with an overall average of 90%</p>'
      + '<h3>Nepal Entry Requirements</h3><p>Higher Secondary Education Certificate with a grade average of 65%</p>'

    function read(enabled) {
      const m = { ...mapping, panel_heading_alone: enabled }
      const raw = aerTableMapRead(html, 'https://example.invalid', m, refs, [])
      const parsed = entryMatrixParsed(raw.answer, raw.text, Object.assign([], { forms: [] }), {})
      return parsed.rows.map(r => [r.country_code, r.min_value, r.conditions.panel])
    }
    console.log(JSON.stringify({ off: read(false), on: read(true) }))
  `
  const bundle = execFileSync('node_modules/.bin/esbuild',
    ['--bundle', '--loader=ts', '--platform=node', '--format=esm', '--log-level=error'], { input })
  const result = JSON.parse(execFileSync(process.execPath, ['--input-type=module'], { input: bundle, encoding: 'utf8' }))
  const nepal = ['NP', 65, 'Nepal Entry Requirements']
  expect(result.off).toEqual([nepal])
  expect(result.on).toEqual([['IN', 60, 'India'], nepal])
})
