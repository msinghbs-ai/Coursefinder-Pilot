// Guards: UniScout-Vet per field (plan item E1, review C1): a probe page passes on its whole-page checks, a missing section is that field's outcome, the profile records each field, every probe exception names its fault, and the verdict is given per field (Platform Admin approval by name 12 Dec 2026 09:22, UniScout-Vet steps 1 to 4)
// CF-247 s1935. supabase/migrations/20261216200000_cf247_s1935_uniscout_verdict_per_field.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216200000_cf247_s1935_uniscout_verdict_per_field.sql', 'utf8')

test('a missing section is the field outcome; the profile records fields; exceptions name their fault', () => {
  expect(s).toContain("v_text ~* v_marker  -- CF-247 s1935: a missing section is that field's outcome, not the page's")
  expect(s).toContain("then 'SECTION_MISSING' else 'passed' end)")
  expect(s).toContain("'fault', case when s->>'evidence_id' is null or v_text is null then 'capture'")
  expect(s).toContain("else 'source' end,")
  expect(s).toContain("v_all := v_all and (jsonb_array_length(v_sections) = 0 or exists (")
  expect(s).toContain("<> '207e4504690145760ffc6c97dcd0995b'")
})

test('the verdict is per field; the university passes when any field passes; old profiles count every field', () => {
  expect(s).toContain("'fields', coalesce((select jsonb_object_agg(per.field, jsonb_build_object('passed'")
  expect(s).toContain("'passed', (select ok.v from ok) and exists (select 1 from per where per.probe_ok and per.version is not null)")
  expect(s).toContain("then p.f->>fl.field = 'passed' else true end")
  expect(s).toContain('create or replace function security.uniscout_field_verdict_v1(p_provider uuid, p_field text)')
  expect(s).toContain("v.qualification->>'reader_build' = b.build")
})

test('no D74 function, no catalogue value, header lines, nothing dropped', () => {
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).not.toMatch(/https?:\/\//)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
