// Guards: v7.2 writers, Platform Admin approval 11 Dec 2026 07:15 and 10:46 (part 3, the description writer), with the addition approved 11:20 ("Keep 2026 labelled; add the route to the writers PR"): stored description readings of the course's proven own page become D74 proof items (every quote on the same copy, wording, shape, duplicates); one writer under the machine-admission policy with a receipt naming its decided Layer 4 item; what cannot be settled goes to Layer 4; a governed route registers a university's own fee list; an earlier-year-only fee on the own page records not_published_for_year and the earlier value stays
// CF-247 v7.2 UniFinder writers part 3. supabase/migrations/20261215060000_cf247_v72_unifinder_writers_descriptions.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215060000_cf247_v72_unifinder_writers_descriptions.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const body = (name) => {
  const s = sql()
  const i = s.indexOf(`CREATE OR REPLACE FUNCTION ${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return s.slice(i, s.indexOf('$function$;', i))
}

test('approvals, housekeeping lines, md5 guard and no catalogue value', () => {
  const s = sql()
  expect(s).toContain('APPROVED BY NAME: Platform Admin, 11 Dec 2026 about 07:15 AEDT (RULE 0.1): "One PR: links, entry, descriptions"')
  expect(s).toContain('"Make sure its aligned with v7.2 flow no old jobs, need converted if required"')
  expect(s).toContain('"Keep 2026 labelled; add the route to the writers PR"')
  expect(s).toMatch(/^-- Replaces: security\.d74_fee_proofs_v2/m)
  expect(s).toMatch(/^-- Retires: course-description-machine/m)
  expect(s).toContain("<> 'b94d8e80529a3d4a4c9749e362daead4' then")
  expect(s).not.toMatch(/https?:\/\/[a-z0-9]/i)
  expect(s).not.toMatch(/\b[0-9]{6}[A-Z]\b/)
  expect(s).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(s).not.toMatch(/cron\.(schedule|unschedule)\(|update cron\.job/i)
  for (const f of ['course_description_machine_run_v1', 'course_description_machine_admit_v1', 'course_description_machine_check_v1', 'cdesc_e16_reoffer_v1'])
    expect(s).not.toContain(`security.${f}(`)
})

test('the proof: the proven link copy, every quote on the same copy, wording, shape, lock, pending item and duplicate', () => {
  const b = body('security.d74_description_proofs_v1')
  expect(b).toContain("r.route = 'description_summary_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash")
  expect(b).toContain("l.link_type = 'official_course' and l.status = 'active'")
  expect(b).toContain("security.gdam_printed_v1(k.pt->>'text', x->>'exact_text')")
  expect(b).toContain("(s->>'on_page')::boolean is distinct from true")
  expect(b).toContain('security.cdesc_machine_text_check_v1(p_provider, j.txt, j.sents)')
  expect(b).toContain("security.description_text_check_v1('course', j.txt)")
  for (const r of ['QUOTE_NOT_ON_PAGE', 'DESCRIPTION_POLICY', 'DESCRIPTION_SHAPE', 'DUPLICATE_TEXT', 'MANUAL_LOCK', 'LAYER4_PENDING', 'PAGE_TEXT_NOT_READ', 'ROW_VERIFIED'])
    expect(b).toContain(`'${r}'`)
})

test('one writer: an empty description only, a decided Layer 4 item named in the receipt, D74 dispositions, Layer 4 for the rest', () => {
  const b = body('security.d74_description_batch_v1')
  expect(b).toContain("security.pipeline_num_v1('enrich.course_description_machine_on', 0) >= 1")
  expect(b).toContain("where c.id = item.course_id and nullif(btrim(coalesce(c.description, '')), '') is null")
  expect(b).toContain("'review_item_id', v_item")
  expect(b).toContain("'table', 'catalogue.courses', 'field', 'description'")
  expect(b).toContain("values (p_provider, item.job_id, 'description', p_year, 'running')")
  expect(b).toContain("security.pipeline_num_v1('d74.description_layer4_max_pending', 400)")
  expect(b).toContain('security.page_text_ensure_v1(p_provider, v_no_text')
  expect(b).not.toMatch(/set\s+description\s*=\s*null/i)
  const t = body('security.d74_descriptions_tick_v1')
  expect(t).toContain('security.d74_validate_pending_v1(')
  expect(t).toContain("'VALIDATOR_QUALIFICATION_REQUIRED'")
  expect(sql()).toContain("values ('d74-descriptions', 'select security.d74_descriptions_tick_v1()'")
})

test('the fee-list route and the not-published outcome', () => {
  const f = body('security.fee_schedule_register_v1')
  expect(f).toContain("security.provider_page_host_v1(p_provider, v_url) is distinct from 'own'")
  expect(f).toContain("security.pipeline_num_v1('lookups.intake_years_ahead', 2)")
  expect(f).toContain("'ALREADY_REGISTERED'")
  expect(f).toContain("'fee_schedule_register'")
  const s = sql()
  expect(s).toContain("then 'FEE_YEAR_NOT_PUBLISHED'")
  expect(s).toContain("values ('FEE_YEAR_NOT_PUBLISHED', 'closed', 'not_published_for_year',")
})
