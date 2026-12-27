// Guards: CF-247 s2211 Binding-SharedPageOwnCode (approved by the Platform Admin by name, 26 Dec 2026; COORD-S1 release 263 §2 as corrected by release 264 §1, with release 240 §3, release 285 §1, release 288 §1 and release 292 §2 and §3): the reader keeps every code-shaped token of a CRICOS label's window (cricos_label_list); only such a reading counts, and the heading comes from the same signed copy as the codes; a course page shared only by its address (binding.shared_page_patterns) whose newest signed read prints exactly one course code, this course's own, under a heading equal to its title, is not a shared page; a page printing two codes, a page other courses are bound to, or a page without such a heading stays shared; checks before the shared step still refuse first; the identity exceptions are not changed. Release 292: the label list holds only tokens inside CRICOS label windows (no window, no list); a signed heading naming another title keeps the page shared (the page row is read only when the signed copy has no level-1 heading); the on-demand fee binding binds a fee only when every label window holds exactly the course's own code.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2211_binding_shared_page_own_code.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228070_cf247_s2211_binding_shared_page_own_code.sql', 'utf8')
const body = sql.replace(/^--.*$/gm, '')
const dbt = fs.readFileSync('supabase/tests/s2211_binding_shared_page_own_code.sql', 'utf8')
const unq = (s) => s.replace(/''/g, "'")

test('housekeeping header, md5 pre-check, an in-place patch with each anchor found once, read-back; nothing dropped, deleted or temporary; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: security\.course_page_check_v1 body \(s2153 form, md5 ce873879; same signature\)$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$pre\$[\s\S]*ce873879647961a5005026f9ca369c85[\s\S]*end \$pre\$/)
  expect(body).toContain("raise exception 's2211: an anchor is not found exactly once in the live check'; end if;")
  expect(body).toContain('v_new := replace(replace(replace(replace(replace(v_def, a1, a1 || n1), a2, n2 || a2), a3, r3), a4, r4), a5, r5);')
  expect(body).toContain('execute v_new;')
  expect(body).toMatch(/do \$rb\$[\s\S]*s2211 read-back[\s\S]*end \$rb\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|identity_exceptions/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
})

test('the new evidence: shared only by the address, exactly one printed code and it is the course\'s own, a heading equal to the title', () => {
  const add = unq(body.slice(body.indexOf('n1 text := '), body.indexOf('a2 text := ')))
  expect(add).toContain('(sh.n_other < s.min_other')
  expect(add).toContain("and jsonb_typeof(pp.printed_label_codes) = 'array'")  // release 288 §1: only a label-window list counts; an older reading has none
  expect(add).toContain("where g.provider_id = t.provider_id and g.read_status = 'read' and g.evidence_id = pp.printed_evidence")  // the same signed copy
  expect(add).toContain("where ptx.evidence_id = pp.printed_evidence and ptx.route = 'page_text_v1' and ptx.status = 'ok'")
  expect(add).toContain("and ptx.evidence_sha256 = pe.content_hash and jsonb_typeof(ptx.output -> 'headings') = 'array'")
  expect(add).toContain("(select bool_and(security.course_title_key(hd->>'text') = t.tk) and count(*) > 0")
  expect(add).not.toContain('course_page_url_variants_v1')  // no other read of the address supplies the heading
  expect(add).toContain("(select count(distinct lower(btrim(x #>> '{}'))) from jsonb_array_elements(pp.printed_label_codes) x")
  expect(add).toContain("and not exists (select 1 from jsonb_array_elements(pp.printed_label_codes) x")
  expect(add).toContain("where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '') = 1")
  expect(add).toContain("or not coalesce(lower(btrim(x #>> '{}')) = any (k.own || k.cricos), false))")
  expect(add).toContain("and nullif(btrim(g.candidates->>'h1'), '') is not null and security.course_title_key(g.candidates->>'h1') = t.tk))) shared_own_code,")
})

test('the decision: one pass line right before the shared-page refusal; the answer carries the evidence', () => {
  const a2 = unq(body.slice(body.indexOf('a2 text := '), body.indexOf('n2 text := ')))
  const n2 = unq(body.slice(body.indexOf('n2 text := '), body.indexOf('a3 text := ')))
  expect(a2).toContain("when ev.shared then array['refuse', 'shared_page',")
  expect(n2).toContain("when ev.shared and ev.shared_own_code then array['pass', 'shared_address_own_code',")
  expect(body).toContain('v_new := replace(replace(replace(replace(replace(v_def, a1, a1 || n1), a2, n2 || a2), a3, r3), a4, r4), a5, r5);')  // n2 goes before the refusal
  const pp = unq(body.slice(body.indexOf('a4 text := '), body.indexOf('begin\n  if (length')))
  expect(pp).toContain('select z.codes printed_codes, z.ev_id printed_evidence, z.label_codes printed_label_codes')
  expect(pp).toContain("select r.output -> 'cricos_codes' codes, e.id ev_id, case when jsonb_typeof(r.output -> 'cricos_label_list') = 'array' then r.output -> 'cricos_label_list' end label_codes")
  expect(unq(body)).toContain("'printed_own', v.printed_own, 'shared_own_code', v.shared_own_code, 'printed_codes'")
})

test('rolled-back database test: release 264 §1 and 285 §1 cases, today and after the label-list re-read; only the readings it names are touched, rolled back', () => {
  for (const k of ['s2211 (0)', 's2211 (A)', 's2211 (B)', 's2211 (E)', 'CF-DBTEST-PASSED s2211']) expect(dbt).toContain(k)
  for (const c of ['071997F', '092944A', '096869G', '103891C', '105139H', '108667D', '121412G', '121414E', '115012G', '115975M', '118891B',
                   '0100213', '0100214', '0100215', '0100216', '103521G', '105141C', '103256H', '083307E', '105066J', '103292D', '083310K']) expect(dbt).toContain(c)
  expect(dbt).toContain("'B6', '071997F', 'https://www.vu.edu.au/courses/bachelor-of-information-technology-nbit/international', '[\"071997F\"]', '[\"071997F\",\"093390M\"]'")
  expect(dbt).toContain('if v_pass <> 41 then')
  expect(dbt).toContain('if v_today <> 0 then')
  expect(dbt).toContain('if v_cur is distinct from r.before then')
  expect(dbt).not.toMatch(/\bdelete\s+from\b|\binsert\s+into\b|create\s+temp/i)
  const upd = [...dbt.matchAll(/\bupdate\s+([a-z_]+\.[a-z_]+)\s+set\b/gi)].map((m) => m[1])
  expect([...new Set(upd)]).toEqual(['pipeline.reader_job_results'])  // release 292 §2 (H), (I) touch the same table only
  expect(dbt).toContain("set output = output || jsonb_build_object('cricos_label_list', r.after) where ctid = v_ctid;")
})

test('reader (release 288 §1): one code per label window or not one code, whatever stands between; the shape from identity.cricos_code_forms; cricos and cricos_codes as before', async () => {
  const { pathToFileURL } = await import('node:url')
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  const every = (t, m = {}) => od.readCricosCodes('', t, m, 400, { every: true })
  expect(every('VU course code: NBIT | CRICOS: 071997F, 093390M | Level of study: Undergraduate')).toEqual(['071997F', '093390M'])
  expect(every('CRICOS 121414E | 121416C')).toEqual(['121414E', '121416C'])  // must stay refused
  expect(every('CRICOS 001722B / 104589A')).toEqual(['001722B', '104589A'])
  expect(every('CRICOS 118292C or 120855K')).toEqual(['118292C', '120855K'])
  for (const sep of ['&', ';', '-', ' ', '(', '[']) expect(every('CRICOS: 012345A' + sep + '067890B'), sep).toEqual(['012345A', '067890B'])
  expect(every('CRICOS: 012345A,\nDuration 3 years')).toEqual(['012345A'])
  expect(every('CRICOS: 071997F')).toEqual(['071997F'])
  // the shape is configuration: a mapping whose identity.cricos_code_forms holds only the six-digit form does not count a seven-digit number
  expect(every('CRICOS: 012345A Telephone 1234567', { identity: { cricos_code_forms: ['^[0-9]{6}[A-Za-z]$'] } })).toEqual(['012345A'])
  expect(od.readCricosCodes('', 'CRICOS: 071997F, 093390M', {})).toEqual(['071997F'])  // without every: the first code of each label, as before
  const f = od.readFields('CRICOS: 071997F, 093390M', {}, 2027, null, 'CRICOS: 071997F, 093390M')
  expect(f.cricos).toBe('071997F')
  expect(f.cricos_codes).toEqual(['071997F'])
  expect(f.cricos_label_list).toEqual(['071997F', '093390M'])
  const src = fs.readFileSync('supabase/functions/coverage-sweep/ondemand.ts', 'utf8')
  expect(src).not.toContain('LIST_JOIN')
  const idx = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  expect(idx).toContain('const codes = readCricosCodes(raw, text, nx.mapping, Number(nx.cricos_window) || 400);')  // the first-code read stays the first test
})

// COORD-S1 release 292 §2 (HOLDs SS-Programme-Control 12:16, S1-Acceptance 12:34) and §3 (the one-code test on the on-demand fee binding)
test('release 292 §2: the label list comes only from CRICOS label windows: meta tag only or mapping pattern only gives no list; pipe pair two; labelled singleton one', async () => {
  const { pathToFileURL } = await import('node:url')
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  const meta = '<html><head><meta name="cricos" content="012345A"></head><body><h1>Example Course</h1><p>Course code ABC1</p></body></html>'
  expect(od.readCricosCodes(meta, 'Example Course Course code ABC1', {}, 400, { every: true })).toEqual([])
  expect(od.readCricosCodes(meta, 'Example Course Course code ABC1', {})).toEqual(['012345A'])  // cricos and cricos_codes as before
  const m = { patterns: { cricos: 'Registration number:?\\s*([0-9]{6}[0-9A-Z])' } }
  expect(od.readCricosCodes('', 'Registration number: 067890B', m, 400, { every: true })).toEqual([])
  expect(od.readCricosCodes('', 'Registration number: 067890B', m)).toEqual(['067890B'])
  expect(od.readCricosCodes('', 'CRICOS 121414E | 121416C', {}, 400, { every: true })).toEqual(['121414E', '121416C'])
  expect(od.readCricosCodes(meta, 'CRICOS code: 067890B', {}, 400, { every: true })).toEqual(['067890B'])  // the meta tag's code is not added
  const f = od.readFields('Example Course', {}, 2027, null, meta)
  expect(f.cricos_label_list ?? []).toEqual([])
})

test('release 292 §2: migration 20261217228090 — a signed heading decides; the page row only when the signed copy has no level-1 heading', () => {
  const fx = fs.readFileSync('supabase/migrations/20261217228090_cf247_s2211_shared_page_signed_heading_decides.sql', 'utf8')
  const fb = fx.replace(/^--.*$/gm, '')
  expect(fx).toMatch(/^-- Replaces: security\.course_page_check_v1 body \(s2211 form, md5 bdc70d39; same signature\)$/m)
  expect(fx).toMatch(/^-- Retires: nothing$/m)
  expect(fb).toMatch(/do \$pre\$[\s\S]*bdc70d398a94207a569c8e47f2b0baab[\s\S]*end \$pre\$/)
  expect(fb).toContain("raise exception 's2211 fix: an anchor is not found exactly once in the live check'; end if;")
  expect(fb).toContain('execute replace(replace(v_def, a1, n1), a2, n2);')
  const n1 = unq(fb.slice(fb.indexOf('n1 text := '), fb.indexOf('a2 text := ')))
  expect(n1).toContain('or (not exists (select 1')
  expect(n1).toContain("where ptx.evidence_id = pp.printed_evidence and ptx.route = 'page_text_v1' and ptx.status = 'ok'")
  expect(n1).toContain("where hd->>'level' = '1' and nullif(btrim(hd->>'text'), '') is not null)")
  expect(n1).toContain('and exists (select 1 from pipeline.coverage_course_pages g')
  expect(unq(fb)).toContain("security.course_title_key(g.candidates->>'h1') = t.tk)))) shared_own_code,")
  expect(fb).toMatch(/do \$rb\$[\s\S]*s2211 fix read-back[\s\S]*end \$rb\$/)
  expect(fb).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|trigger|column)\b|\btruncate\b|create\s+temp|identity_exceptions/i)
  expect(fb).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(fb).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
  for (const k of ['(H)', '(I)', "jsonb_set(output, '{headings}', '[]'::jsonb)", 'Another Course Entirely']) expect(dbt).toContain(k)
})

test('release 292 §3: the on-demand fee binding binds a fee only when every label window holds exactly the course\'s own code; several codes or no label hold', () => {
  const idx = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')
  const at = idx.indexOf('if (!codes.includes(code)) { bump("held:cricos_differs"); continue }')
  const seg = idx.slice(at, at + 900)
  expect(seg).toContain('const labelled = readCricosCodes(raw, text, nx.mapping, Number(nx.cricos_window) || 400, { every: true });')
  expect(seg).toContain('if (!labelled.length) { bump("held:no_cricos_label"); continue }')
  expect(seg).toContain('if (labelled.length !== 1 || labelled[0] !== code) { bump("held:several_codes_on_page"); continue }')
  expect(idx.indexOf('held:several_codes_on_page')).toBeLessThan(idx.indexOf('rows.push({ course_id: it.course_id, fee_year: Number(nx.fee_year)'))
})
