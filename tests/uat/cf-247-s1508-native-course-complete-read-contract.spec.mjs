// Guards: CF-247 s1508 (Platform Admin 1 Dec 2026 14:53 AEDT; E13 incomplete-read gate): native module native-l3-course-page sends a complete read whole,
// every row with its own proof on the same stored copy; the record step proposes each proved row under one Layer 4 item and lists any unproved row as
// dropped, for native-l3-course-page items only.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210101000_cf247_s1508_native_course_complete_read.sql', 'utf8')

test('s1508: the caller sends every row of a complete read, each with its proof', () => {
  expect(SQL).toContain("'complete', true, 'comparison_only', false, 'rows_read', jsonb_array_length(r.rows),")
  expect(SQL).toContain("'description', left(x.e->>'description', 300), 'proof', 1 + x.n) order by x.n), '[]'::jsonb)")
  expect(SQL).toContain("then 'the course page is also the bound page of another programme (E13: rows cannot be told apart by programme)'")
  expect(SQL).toContain("submit_note = 'held: the course page is also another programme''s bound page (E13)'")
  expect(SQL).toContain("revoke all on function security.native_l3_course_page_v1() from public, anon, authenticated, service_role;")
})

test('s1508: the record step proposes proved extra rows for this submitter only, and drops unproved ones', () => {
  expect(SQL).toContain("'dde4a27adb11a7eb4d1d967be10f419b'")
  expect(SQL).toContain("if i.submitter = 'native-l3-course-page' and jsonb_typeof(v_f->'extra_rows') = 'array' then")
  expect(SQL).toContain("and exists (select 1 from jsonb_array_elements(v_proofs) z where (z.value->>'i')::int = v_pi and (z.value->>'found')::boolean)")
  expect(SQL).toContain("$function$|| ')', 300))) end || v_more_drop,$function$")
  expect(SQL).toContain("$function$set provenance = provenance || jsonb_build_object('review_item_id', v_rev) where id = v_row or id = any(v_more_ids);$function$")
  expect((SQL.match(/\$function\$/g) || []).length % 2).toBe(0)
  expect(SQL).toMatch(/-- Replaces: .+\n-- Retires: nothing/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
