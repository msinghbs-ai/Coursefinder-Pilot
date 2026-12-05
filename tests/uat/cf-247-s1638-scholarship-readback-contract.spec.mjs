// Guards: CF-247 s1638 (ruling C61): a scholarship write can be read back from its consumers: security.scholarship_readback_v1 reports the Website v2 stored item against the live builder (hashed as the sync check hashes it), the Website v3 live read, and Zoho v3's live top five over the courses that list it, read-only and with the course read-back's grants
// CF-247 s1638. supabase/migrations/20261213092500_cf247_s1638_scholarship_readback.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213092500_cf247_s1638_scholarship_readback.sql', 'utf8')
const CASES = fs.readFileSync('tests/fixtures/s1638/readback-tests.sql', 'utf8')

test('governance: Replaces and Retires; read-only; grants as the course read-back; nothing dropped', () => {
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toContain(' STABLE SECURITY DEFINER\n')
  expect(M).toContain('revoke all on function security.scholarship_readback_v1(uuid[]) from public, anon, authenticated;')
  expect(M).toContain('grant execute on function security.scholarship_readback_v1(uuid[]) to service_role;')
  const code = M.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/^--.*$/gm, '')
  expect(code).not.toMatch(/\b(drop|delete|truncate|insert|update)\b/i)
  expect(M).not.toMatch(/sync_item_readback_v1\(uuid\[\]\)\s*\n RETURNS/)
})

test('Website v2 is the stored item against the live builder, hashed as the sync check hashes it; v3 is a live read', () => {
  expect(M).toContain("select * into w from pipeline.website_sync_items i where i.entity = 'scholarship' and i.item_key = v_key;")
  expect(M).toContain("vw := case when v_key is null then null else security.website_sync_item_v1('scholarship', s, v_key) end;")
  expect(M).toContain("hw := case when vw is null then null else md5((vw - 'generated_at' - 'freshness')::text) end;")
  expect(M).toContain("v3 := case when v_key is null then null else public.website_v3_scholarship(v_key) end;")
  expect(M).toContain("website_v3 := case when jsonb_typeof(v3->'item') = 'object' then 'showing' else 'not_published' end;")
})

test('Zoho v3: one containment read of the course documents and one call of the live top five for all scholarships asked about', () => {
  expect(M).toContain("d.has_scholarship and d.scholarship_options @> any (v_probes) and o->>'scholarship_key' = any (v_keys) group by 1) z;")
  expect(M).toContain('from public.zoho_v3_scholarships_top(v_courses) t cross join jsonb_array_elements(t.top) e')
  expect(M).toMatch(/zoho := case when not coalesce\(v_pub, false\) then 'not_published' when zoho_courses_linked = 0 then 'not_linked'\s+when zoho_courses_showing > 0 then 'showing' else 'linked_not_top' end;/)
})

test('executed cases kept for the rolled-back rehearsal', () => {
  expect(CASES).toMatch(/^-- CF-247 s1638 executed cases\. Runs only inside a rolled-back rehearsal/)
  for (const s of ["r.website_v3 = 'showing'", "'not_published'", 'ms < 8000', 'security.sync_item_readback_v1(uuid[])']) expect(CASES).toContain(s)
})
