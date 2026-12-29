// Guards: CF-247 s2279 Binding-RefusalDisprovedByOwnCode (COORD-S1 release 456 section 2): an automatic refusal of a page gives way when a newer stored copy proves the course by its own register code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2279_'))}`, 'utf8')
const code = M.replace(/^--.*$/gm, '')
const body = (t) => t.match(/AS \$function\$([\s\S]*)\$function\$/)[1]
const md5 = (t) => crypto.createHash('md5').update(body(t)).digest('hex')
const FN = { page_refused_v1: 1, binding_refusal_route_v1: 1, coverage_page_refused_host_guard: 2 }

/** The migration's own in-place edits, applied to the live texts it was written for. */
function edited() {
  const out = {}
  const edit = code.slice(code.indexOf('do $edit$'), code.indexOf('end $edit$;'))
  for (const part of edit.split("pg_get_functiondef('").slice(1)) {
    const name = part.match(/^security\.(\w+)\(/)[1]
    let t = fs.readFileSync(`tests/fixtures/s2279/${name}.live.sql`, 'utf8')
    const pairs = [...part.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
    expect(pairs.length, name).toBe(FN[name])
    for (const [, a, b] of pairs) { expect(t.split(a).length, name).toBe(2); t = t.replace(a, () => b) }
    out[name] = t
  }
  return out
}

test('the three live functions are changed only where the migration says, checked before and after by md5', () => {
  const pre = code.slice(code.indexOf('do $pre$'), code.indexOf('end $pre$;')), post = code.slice(code.indexOf('do $post$')), now = edited()
  expect(Object.keys(now).sort()).toEqual(Object.keys(FN).sort())
  for (const n of Object.keys(FN)) {
    expect(pre, n).toContain(md5(fs.readFileSync(`tests/fixtures/s2279/${n}.live.sql`, 'utf8')))
    expect(post, n).toContain(md5(now[n]))
  }
})

test('only an automatic refusal with a proof stops standing; a person\'s refusal, any other source and a block always stand', () => {
  const f = edited().page_refused_v1
  expect(f).toContain("not (r.source = 'binding_check' and r.signals ? 'disproved')")
  expect(f).toContain('or exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course and b.url = p_url)')
  const d = code.slice(code.indexOf('function security.page_refusal_disproof_v1'), code.indexOf('function security.page_refusal_identity_rule_v1'))
  expect(d).toContain("x.source = 'binding_check'"); expect(d).toContain('course_page_blocks')
  expect(d).toContain('e.at <= r.rejected_at')
  // the newest copy decides alone, by the one identity function, step 1 only
  expect(d).toMatch(/order by coalesce\(a\.captured_at, a\.created_at\) desc, a\.created_at desc limit 1/)
  expect(d).toContain('security.course_identity_outcome_v2(r.provider_id, e.id)'); expect(d).toContain('o.step is distinct from 1'); expect(d).toContain('o.course_id is distinct from p_course')
})

test('the rules that judge whose page it is are the check\'s own; year, audience, university and search address are never answered by a code', () => {
  const rules = [...code.slice(code.indexOf('function security.page_refusal_identity_rule_v1')).match(/p_rule in \(([^)]*)\)/)[1].matchAll(/'(\w+)'/g)].map((m) => m[1])
  expect(rules.sort()).toEqual(['campus', 'level', 'name', 'other_code', 'printed_other_code', 'shared_page', 'sibling', 'variant'])
  for (const r of ['old_year', 'older_year', 'audience', 'provider', 'search_result', 'no_course']) expect(rules).not.toContain(r)
})

test('the guard asks for the proof in both places, and a refusal found again stands again with the earlier one kept', () => {
  const { coverage_page_refused_host_guard: g, binding_refusal_route_v1: r } = edited()
  expect(g).toContain('security.page_refused_v1(new.course_id, new.url) and not security.page_refusal_disprove_v1(new.course_id, new.url) then')
  expect(g).toContain("v_chk->>'verdict' = 'refuse' and not security.page_refusal_disproof_holds_v1(new.course_id, new.url, v_chk->>'rule') then")
  expect(r).toContain('on conflict (course_id, url) do update'); expect(r).toContain("where page_rejections.source = 'binding_check' and page_rejections.signals ? 'disproved'"); expect(r).toContain("'earlier'")
})

test('no drop, delete, grant to people or catalogue value; the new functions are for the service only', () => {
  expect(code).not.toMatch(/\b(drop|delete|truncate)\b/i)
  expect(code).not.toMatch(/https?:\/\/\w|\.edu\b|university of|cricos_code|\b\d{6}[a-z]\b/i)
  expect(code).toMatch(/from public, anon, authenticated;/)
  expect([...code.matchAll(/grant execute[\s\S]*? to ([\w, ]+);/g)].map((m) => m[1])).toEqual(['service_role'])
  expect(M).toMatch(/^-- Replaces: security\.page_refused_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
  const made = [...code.matchAll(/create or replace function (security\.\w+)\([^)]*\)[\s\S]*?as \$f\$/g)]
  expect(made.length).toBe(5)
  for (const m of made) expect(m[0], m[1]).toMatch(/set search_path = ''/)
})
