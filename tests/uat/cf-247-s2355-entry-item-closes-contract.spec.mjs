// Guards: CF-247 s2355 EntryClause-ItemClosesWhenProven (COORD-S1 release 634): a waiting entry clause item closes only for the proof it waited for, in the step that writes the text, with a
// receipt and the way back that exists; the writer and the item ask one test.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2355_entry_item_closes.sql')), 'utf8')
const fn = (n) => { const a = MIG.indexOf(`create function security.${n}(`); return MIG.slice(a, MIG.indexOf('$function$;', a)) }
const edit = MIG.slice(MIG.indexOf('do $edit$'), MIG.indexOf('end $edit$'))

test('the migration checks each function before and after', () => {
  const sigs = (a) => [...MIG.slice(MIG.indexOf(`do $${a}$`), MIG.indexOf(`end $${a}$`)).matchAll(/\('(security\.[a-z0-9_]+\([^']*\))', '([0-9a-f]{32})'\)/g)].map((m) => [m[1], m[2]])
  expect(sigs('pre').length).toBe(3); expect(sigs('post').length).toBe(8)
  for (const [i, x] of sigs('pre').entries()) { expect(sigs('post')[i][0]).toBe(x[0]); expect(sigs('post')[i][1]).not.toBe(x[1]); expect(edit).toContain(`('${x[0]}'`) }
  expect(edit).toContain('is not found exactly once')
})

test('only an item that waited for the offering, that nobody holds and nobody decided on', () => {
  const f = fn('entry_clause_item_settled_v1')
  for (const x of ["i.status <> 'pending'", "i.field_code <> 'course_entry_clause'", 'i.assigned_to is not null', 'i.claimed_at is not null', 'i.decided_at is not null', 'INTERNATIONAL_OFFERING_NOT_PROVEN;',
    'pipeline.layer4_decisions d where d.review_item_id = i.id', "'security.course_entry_clause_submit_v1'", 'not security.course_online_only_v1(']) expect(f).toContain(x)
  expect(f).toContain('stable security definer')
})

test('a reading proves the offering for an item only when its saved mapping version names the view', () => {
  const f = fn('entry_clause_item_settled_v1'), v = fn('entry_offering_view_proved_v1'), m = fn('mapping_names_view_v1')
  expect(f).toContain('(security.page_offer_words_v1(v_provider, v_bound) is not null or security.entry_offering_view_proved_v1(v_provider, v_bound))')
  expect(f).not.toContain('entry_offering_proved_v1(v_provider')
  expect(v).toContain("g.version::text = m.v->>'mapping_version'"); expect(v).toContain('security.mapping_names_view_v1(g.mapping)')
  expect(m).toContain("when 'none' then false")
})

test('it closes only beside a live text, as superseded, with a receipt', () => {
  const f = fn('entry_clause_item_close_v1')
  expect(f.indexOf("q.status = 'active') then return null")).toBeGreaterThan(0)
  expect(f.indexOf("q.status = 'active') then return null")).toBeLessThan(f.indexOf('update pipeline.layer4_review_items'))
  expect(f).toContain('continue when not security.entry_clause_item_settled_v1(i.id);')
  expect(f).toContain("set status = 'superseded'"); expect(f).not.toMatch(/'(approved|edited_approved|rejected)'/)
  expect(f).toContain('insert into pipeline.layer4_supersessions'); expect(f).toContain('layer4_supersession_reverse_v1')
  expect(MIG.replace(/--.*$/gm, '')).not.toMatch(/delete from|drop /i)
})

test('the writer asks the moved test and closes after its own insert', () => {
  expect(edit).toContain('v_offer := security.entry_offering_proved_v1(c.provider_id, e.id, v_bound_ev)')
  expect((edit.match(/security\.entry_clause_item_close_v1\(c\.id, \(v_row->>'id'\)::uuid, v_reason\)/g) || []).length).toBe(1)
  expect(edit).toContain('and not security.entry_clause_item_settled_v1(i.id)')
})
