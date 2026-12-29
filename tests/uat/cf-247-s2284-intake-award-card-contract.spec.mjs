// Guards: CF-247 s2284 Intakes-OwnAwardCard (COORD-S1 release 464 section 2): on a page that prints several awards in their own cards, the calendar planner and the fill gate take the identity and
// the start wording from the one international card with the course's own code (rule key intakes.award_cards), and from nothing else on the page.
// Source contract on the migration; the pure reader runs on a scratch PostgreSQL where one is installed. The rolled-back database proof is supabase/tests/s2284_intake_award_card.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import crypto from 'node:crypto'
import { execFileSync } from 'node:child_process'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2284_'))}`, 'utf8')
const F = 'tests/fixtures/s2284'
const body = (t) => t.match(/AS \$function\$([\s\S]*)\$function\$/)[1], md5 = (t) => crypto.createHash('md5').update(body(t)).digest('hex')
const edit = M.slice(M.indexOf('do $edit$'), M.indexOf('end $edit$;')), pre = M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;')), post = M.slice(M.indexOf('do $post$'))
const KEYS = { chk: 'reader_rule_check_v1', word: 'intake_page_wording_v2', fp: 'intake_wording_fp_v1', plan: 'intake_dates_plan_v3', gate: 'intake_fill_gate_v2' }
const now = {}, count = {}
for (const [k, f] of Object.entries(KEYS)) {
  const part = edit.slice(edit.indexOf(`  d := pg_get_functiondef('security.${f}(`)), one = part.slice(0, part.indexOf('  execute d;'))
  const pairs = [...one.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
  let t = fs.readFileSync(`${F}/${k}.before.sql`, 'utf8')
  for (const [, a, b] of pairs) { expect(t.split(a).length).toBe(2); t = t.replace(a, () => b) }
  now[k] = t; count[k] = pairs.length
}

test('five live definitions are edited in place, each checked by md5 before and after', () => {
  expect(count).toEqual({ chk: 1, word: 1, fp: 1, plan: 3, gate: 2 })
  for (const [k, f] of Object.entries(KEYS)) {
    expect(pre).toMatch(new RegExp(`security\\.${f}\\([^)]*\\)', '${md5(fs.readFileSync(`${F}/${k}.before.sql`, 'utf8'))}'`))
    expect(post).toMatch(new RegExp(`security\\.${f}\\([^)]*\\)', '${md5(now[k])}'`))
  }
})

test('planner: the own card stands in only for doubts about which course the page is for; the whole-page date route is not used beside it', () => {
  expect(now.plan).toContain("if v_card->>'state' = 'refuse' then reason := 'page not proved to be the course''s own (award card: '")
  expect(now.plan).toContain("string_to_array('shared_page other_code level variant sibling name printed_other_code unproven', ' ')")
  for (const kept of ["'provider'", "'search_result'", "'older_year'", "'old_year'", "'audience'", "'campus'"]) expect(edit).not.toContain(kept)
  expect(now.plan).toContain("if v_page_admit and v_named is null and r.start_date is null and coalesce(v_raw, '') <> '' and v_card->>'state' is distinct from 'own' then")
  expect(now.plan.indexOf('security.page_refused_v1(r.course_id, v_url)')).toBeLessThan(now.plan.indexOf('v_card := security.intake_award_card_v1('))
})

test('gate: code and wording from the card; variant, official link, the signed international view, excluded audience and year rules stay', () => {
  const g = now.gate, at = (s) => { expect(g.split(s).length).toBe(2); return g.indexOf(s) }
  expect(at("return jsonb_build_object('hold', 'AWARD_CARD_NOT_PROVED')")).toBeLessThan(at("return jsonb_build_object('hold', 'VARIANT_MISMATCH')"))
  expect(at("v_code := v_card->>'code'; p_page_text := left(v_card->>'wording', 600);")).toBeLessThan(at("return jsonb_build_object('hold', 'VARIANT_MISMATCH')"))
  for (const s of ['OFFICIAL_COURSE_BINDING_MISSING', 'AUDIENCE_DOMESTIC_VIEW', 'INTERNATIONAL_VIEW_UNPROVED', 'AUDIENCE_INTERNATIONAL_EXCLUDED', 'TERM_FAMILY_NOT_BOUND']) at(`'${s}'`)
  // release 467 §2: the card never stands in for the copy's signed international view
  expect(g).toContain("  if v_out->'international_view' is distinct from 'true'::jsonb then return jsonb_build_object('hold', 'INTERNATIONAL_VIEW_UNPROVED'); end if;")
  expect(edit.slice(edit.indexOf("d := pg_get_functiondef('security.intake_fill_gate_v2(")).replace(/^\s*--.*$/gm, '')).not.toContain('international_view')
})

test('wording: the own card and nothing else, no wording where the cards refuse; the copy\'s own signed bytes', () => {
  expect(now.word).toContain("if v_card->>'state' in ('own', 'refuse') then\n    wording := v_card->>'wording'; source := 'award_card'; return next; return;")
  expect(now.fp).toContain("when v_src = 'award_card' and v_w is not null then 'award_card|' else '' end")
  expect(M).toContain('join pipeline.evidence_artifacts e on e.id = t.evidence_id and e.content_hash = t.evidence_sha256')
  expect(M).toContain("if p_evidence is null or v_rule is null or jsonb_typeof(v_rule) <> 'array' or v_rule = '[]'::jsonb then return jsonb_build_object('state', 'none'); end if;")
  // one index read a row where the key has no value; the key is refused outside a university
  expect(M).toContain("r.scope = 'provider' and r.field = 'intakes' and r.rule_key = 'award_cards' and r.state = 'active'")
  expect(now.chk).toContain("if p_provider is null then raise exception '%.% is set per university'")
})

test('one key with no value; housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code.match(/insert\s+into/gi)).toHaveLength(1); expect(code).toMatch(/insert into pipeline\.reader_rule_keys[\s\S]*\('intakes', 'award_cards'/)
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|create\s+table|\bupdate\s+(pipeline|catalogue)\./i)
  expect(code).not.toMatch(/\b\d{6}[A-Z]\b|https?:\/\/|\.edu\b|cricos|satac|\b(january|february|march|july|october)\b/i)
  expect(M).toMatch(/^-- Replaces: security\.reader_rule_check_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
  for (const f of ['intake_award_cards_rule_v1(jsonb)', 'intake_award_card_read_v1(text, text, jsonb)', 'intake_award_card_v1(uuid, uuid)']) expect(M).toContain(`revoke all on function security.${f} from public, anon, authenticated;`)
})

const bin = fs.existsSync('/usr/lib/postgresql') ? fs.readdirSync('/usr/lib/postgresql').map((v) => `/usr/lib/postgresql/${v}/bin`).find((d) => fs.existsSync(`${d}/initdb`)) : null
test('the reader on invented pages: own card, neighbours, two cards, domestic block, open card, no code', () => {
  test.skip(!bin, 'no PostgreSQL server programs here')
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 's2284-')), root = process.getuid?.() === 0
  const run = (cmd, args) => root ? execFileSync('runuser', ['-u', 'postgres', '--', cmd, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }) : execFileSync(cmd, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
  if (root) execFileSync('chown', ['postgres', dir])
  try {
    run(`${bin}/initdb`, ['-D', `${dir}/d`, '-U', 'postgres', '-E', 'UTF8', '--locale=C'])
    run(`${bin}/pg_ctl`, ['-D', `${dir}/d`, '-w', '-l', `${dir}/log`, '-o', `-k ${dir} -h ''`, 'start'])
    const fns = M.slice(M.indexOf('create or replace function security.intake_award_cards_rule_v1('), M.indexOf('create or replace function security.intake_award_card_v1('))
    fs.writeFileSync(`${dir}/c.sql`, `create schema security;\n${fns}\n${fs.readFileSync(`${F}/cases.sql`, 'utf8')}`); fs.chmodSync(`${dir}/c.sql`, 0o644)
    const rows = run('psql', ['-h', dir, '-U', 'postgres', '-v', 'ON_ERROR_STOP=1', '-qAt', '-f', `${dir}/c.sql`]).trim().split('\n').map((l) => l.split('|'))
    expect(rows).toHaveLength(26)
    for (const [name, want, says, state, text] of rows) expect(`${name}: ${state} ${text}`).toBe(`${name}: ${want} ${says}`)
  } finally {
    try { run(`${bin}/pg_ctl`, ['-D', `${dir}/d`, '-m', 'immediate', 'stop']) } catch { /* never started */ }
    fs.rmSync(dir, { recursive: true, force: true })
  }
})
