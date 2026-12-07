// Guards: CF-247 s1781 (COORD-20261207-360 item 3, COORD-20261207-361 (c); C92; D56): a university's mapping is read and edited by section in the new Admin; each change is saved as a new DRAFT version with a reason through security.uni_adapter_mapping_save_v1, only on the latest version, attributed to the person, and never qualified or activated; unchanged sections round-trip unchanged.
// CF-247 s1781. supabase/migrations/20261213220100_cf247_s1781_mapping_config_editor.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213220100_cf247_s1781_mapping_config_editor.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const screens = fs.readFileSync('admin/src/lib/screens.js', 'utf8')
const editor = fs.readFileSync('admin/src/screens/MappingConfig.jsx', 'utf8')

test('both functions are signed PIM Admin or higher; signed-in users may execute, anon may not; nothing dropped or deleted', () => {
  expect(body.match(/if auth\.uid\(\) is null or coalesce\(security\.current_role_rank\(\), 0\) < 5 then -- fixed: role rule/g)).toHaveLength(2)
  expect(body.match(/raise exception 'Signed PIM Admin required' using errcode = '42501';/g)).toHaveLength(2)
  for (const sig of ['public.admin_mapping_config_v1(uuid, integer)', 'public.admin_mapping_config_save_v1(uuid, integer, text, jsonb, text)']) {
    expect(body).toContain(`revoke all on function ${sig} from public, anon;`)
    expect(body).toContain(`grant execute on function ${sig} to authenticated;`)
  }
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(body).not.toMatch(/\binsert into pipeline\.uni_adapter_mapping_versions\b/)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("('function', 'public.admin_mapping_config_v1', 'Operations', 'Mappings',")
  expect(body).toContain("('function', 'public.admin_mapping_config_save_v1', 'Operations', 'Mappings',")
})

test('the read returns the chosen version, every version, its sections and the platform checker result', () => {
  expect(body).toContain('x.version = coalesce(p_version, v_latest)')
  expect(body).toContain("'check', security.uni_adapter_mapping_check_v1(coalesce(v_row.mapping, '{}'::jsonb))")
  expect(body).toContain("'sections', coalesce((select jsonb_agg(k order by k) from jsonb_object_keys(coalesce(v_row.mapping, '{}'::jsonb)) k), '[]'::jsonb)")
  expect(body).toMatch(/'versions', coalesce\(\(select jsonb_agg\(jsonb_build_object\('version', x\.version, 'state', x\.state, 'reason', x\.reason, 'created_at', x\.created_at\)\s+order by x\.version desc\)/)
  expect(body).not.toMatch(/\blimit\b/)
})

test('a save changes one section of the latest version only, with a reason, as a draft, attributed to the person', () => {
  expect(body).toContain("if coalesce(p_section, '') !~ '^[a-z][a-z0-9_]*$' then")
  expect(body).toContain("if char_length(btrim(coalesce(p_reason, ''))) < 8 then -- fixed: the reason rule")
  expect(body).toContain("perform pg_advisory_xact_lock(hashtext('uni_mapping:' || p_provider::text));")
  expect(body).toContain('if coalesce(p_base_version, -1) <> coalesce(v_latest, 0) then')
  expect(body).toContain("v_next := case when p_value is null or jsonb_typeof(p_value) = 'null' then v_base - p_section")
  expect(body).toContain("else v_base || jsonb_build_object(p_section, p_value) end;")
  expect(body).toContain("raise exception 'INVALID_INPUT: nothing changed in %', p_section")
  expect(body).toMatch(/v_saved := security\.uni_adapter_mapping_save_v1\(\s+p_provider, v_next, 'draft',/)
  expect(body).not.toMatch(/'qualified'|mapping_module_activate|switch_off/)
  expect(body).toContain("set created_by = coalesce((select u.email::text from auth.users u where u.id = auth.uid()), auth.uid()::text)")
})

test('the new Admin edits the mapping through the registered control, on the latest version only', async () => {
  expect(screens).toContain("['admin_mapping_overview_v1', 'admin_mapping_modules_v1', 'admin_mapping_config_v1'], 'C2',")
  const { controlById } = await import('../../admin/src/lib/controls.js')
  expect(controlById('mapping.config.save')).toMatchObject({ screen: 'mappings', drives: { kind: 'function', name: 'security.uni_adapter_mapping_save_v1' },
    via: { rpc: 'admin_mapping_config_save_v1' }, formalisedBy: 's1781', minRank: 5 })
  expect(editor).toContain('data-control="mapping.config.save"')
  expect(editor).toContain("const canEdit = Boolean(isLatest) && controlVisible('mapping.config.save', access, controls.state)")
  expect(editor).toContain('p_provider: provider, p_base_version: baseVersion, p_section: section, p_value: value, p_reason: reason.trim(),')
  expect(editor).not.toContain('admin_mapping_modules_v1')
  expect(editor).not.toContain('mapping.activate')
  expect(editor.match(/rpc\(/g)).toHaveLength(1)
})

test('unchanged sections round-trip unchanged; edits keep the keys the editor does not show', async () => {
  const view = await import('../../admin/src/lib/mappingConfigView.js')
  const sae = { year: 2027, months: { May: 'Trimester 2', February: 'Trimester 1' }, quotes: { 'Trimester 1': 'Trimester 1: Monday 8 February 2027' },
    source: 'https://sae.edu.au/calendar.pdf', pending: 'kept', periods: { 'Trimester 1': '2027-02-08', 'Trimester 2': '2027-05-31' }, evidence_id: null, default_intakes: true }
  expect(view.calendarValue(sae, view.calendarForm(sae))).toEqual(sae)
  const acap = { year: 2027, scope: 'main_teaching', months: { May: 'trimester 2' }, periods: { 'trimester 2': '2027-05-31' }, evidence: [{ id: 'e' }] }
  expect(view.calendarValue(acap, view.calendarForm(acap))).toEqual(acap)
  const form = view.calendarForm(acap)
  form.defaultIntakes = true
  form.periods.push({ name: 'trimester 3', date: '2027-09-20', quote: 'Trimester 3: 20 September 2027' })
  expect(view.calendarValue(acap, form)).toMatchObject({ scope: 'main_teaching', default_intakes: true, evidence: [{ id: 'e' }],
    periods: { 'trimester 2': '2027-05-31', 'trimester 3': '2027-09-20' }, quotes: { 'trimester 3': 'Trimester 3: 20 September 2027' } })
  const patterns = { cricos: 'c', fee: 'f {year}', intakes: [{ re: 'r {year}', kind: 'named', period: 'T1', campus: 'x' }], other: { a: 1 } }
  expect(view.patternsValue(patterns, view.patternsForm(patterns))).toEqual(patterns)
  const bands = [{ band: 'Nursing', match: { titles_re: 'Nursing' }, amount: 15000, period: 'semester', periods_per_year: 2, quote: 'q', evidence_id: 'e1' }]
  expect(view.bandsValue(view.bandRows(bands))).toEqual(bands)
  expect(view.parseJson('')).toEqual({ ok: true, value: null })
  expect(view.parseJson('{"type":"query"}')).toEqual({ ok: true, value: { type: 'query' } })
  expect(view.parseJson('{').ok).toBe(false)
  expect(view.checkText({ ok: false, errors: ['page_view.type'] })).toBe('The platform checker found a problem: page_view.type.')
})
