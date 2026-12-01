// Guards: CF-247 s1522 (Platform Admin 1 Dec 2026 22:13 AEDT, Mockup v2 boards 4 to 8G sequence): proposal versions carry pdf_template; the
// templates offered are the portal setting pdf_templates (first = default), an unknown code is refused, a save with none keeps the previous choice;
// the proposal read returns the template and the list; the Study Square theme is the first theme.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210210000_cf247_s1522_proposal_pdf_template.sql', 'utf8')

test('the column, the setting, the save rule and the read are in place, with no template list in code paths', () => {
  expect(SQL).toContain('alter table pipeline.portal_proposal_versions add column if not exists pdf_template text;')
  expect(SQL).toContain("('portal', 'pdf_templates', 'Portal: proposal PDF templates a counsellor can choose'")
  expect(SQL).toContain("raise exception 'INVALID_INPUT: unknown PDF template %'")
  expect(SQL).toContain("pipeline.portal_pdf_template_v1(v_a->>''pdf_template'', v_p.id)")
  expect(SQL).toContain("''pdf_templates'', coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = ''portal'' and s.key = ''pdf_templates'')")
  expect(SQL).toContain("md5(d1) <> 'e20b8c0f8f97cf89f027c377d009712c'")
  expect(SQL).toContain('["studysquare", "indigo", "ocean", "forest", "plum", "graphite"]')
  expect(SQL).not.toMatch(/\bdrop\s+(table|function|view|column|index|schema|policy|trigger)\b|\bdelete\s+from\b|\btruncate\b|cron\.(un)?schedule/i)
})
