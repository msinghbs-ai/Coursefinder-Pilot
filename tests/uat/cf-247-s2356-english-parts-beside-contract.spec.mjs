// Guards: CF-247 s2356 English-PartsBesideOtherTests (COORD-S1 release 634): where only the four skills are added to the same overall score, another live test the page does not prove no longer
// holds the course; everything else in the replace route is as it was.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2356_english_parts_beside.sql')), 'utf8')

test('one statement changes, found once, checked before and after', () => {
  const edits = [...MIG.slice(MIG.indexOf('do $edit$'), MIG.indexOf('end $edit$')).matchAll(/\('(security\.[^']+)', \$x\$([\s\S]*?)\$x\$,\s*\$x\$([\s\S]*?)\$x\$\)/g)]
  expect(edits.length).toBe(1)
  expect(edits[0][3].replace(' and not security.english_only_adds_parts_v1(v_change)', '')).toBe(edits[0][2])
  expect(MIG).toContain('is not found exactly once')
  expect((MIG.match(/is distinct from '[0-9a-f]{32}'/g) || []).length).toBe(3)
})

test('only the same overall score and a live row without any skill', () => {
  const f = MIG.slice(MIG.indexOf('create function security.english_only_adds_parts_v1'), MIG.indexOf('$function$;'))
  expect(f).toContain("(z.value #>> '{live,overall_score}')::numeric is distinct from (z.value #>> '{new,overall}')::numeric")
  expect(f).toContain("not in ('null'::jsonb, '{}'::jsonb)")
  expect(f).toContain('immutable')
})
