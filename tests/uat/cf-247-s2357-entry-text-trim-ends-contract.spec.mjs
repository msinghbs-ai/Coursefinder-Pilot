// Guards: CF-247 s2357 EntryText-TrimEnds (COORD-S1 release 634): the empty lines at both ends of an entry text are left out where the signed reading is taken, and its place in the page moves
// with it; nothing inside the text changes.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2357_entry_text_trim_ends.sql')), 'utf8')

test('one statement changes, found once, checked before and after', () => {
  const edits = [...MIG.slice(MIG.indexOf('do $edit$'), MIG.indexOf('end $edit$')).matchAll(/\('(security\.[^']+)', \$x\$([\s\S]*?)\$x\$,\s*\$x\$([\s\S]*?)\$x\$\)/g)]
  expect(edits.length).toBe(1)
  expect(edits[0][3].startsWith(edits[0][2])).toBe(true)
  expect(edits[0][3].slice(edits[0][2].length)).toMatch(/^  if reason is null then loc := security\.entry_clause_trim_v1\(loc\); end if;/)
  expect(MIG).toContain('is not found exactly once')
  expect((MIG.match(/is distinct from '[0-9a-f]{32}'/g) || []).length).toBe(3)
})

test('the text is cut only after it was found, letter for letter, at its place in the stored page', () => {
  expect(MIG).toMatch(/SIGNED_READING_NOT_ON_COPY'\n  end;\n  if reason is null then loc := security\.entry_clause_trim_v1/)
  const f = MIG.slice(MIG.indexOf('create function security.entry_clause_trim_v1'), MIG.indexOf('$function$;'))
  expect(f).toContain("btrim(p_loc->>'clause', w.ws)"); expect(f).not.toMatch(/regexp_replace|replace\(/)
})
