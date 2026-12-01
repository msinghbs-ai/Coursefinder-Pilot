// Guards: CF-247 s1526 (SS-Programme-Control 2 Dec 2026 04:34 and 04:35 AEDT; DW-33.5 gaps and Mockup v2 boards 4 to 8G): Subagent and Partner
// Manager hold unique ranks below every role with Counsellor access only through current_role_rank; Partner Managers manage many branches; the Report
// switch stops a report; the PDF footer follows D-PUX-3; general proposals name no student; the template list is read from the database.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261210230000_cf247_s1526_dw335_roles_branches_report_footer.sql', 'utf8')
const P = () => import('../../portal/src/lib/proposals.js')

test('roles: unique ranks below every role, Counsellor access through current_role_rank only, no existing rank changes', () => {
  expect(SQL).toContain("('subagent', 'Subagent', -2, 2,")
  expect(SQL).toContain("('partner_manager', 'Partner Manager', -1, 2,")
  expect(SQL).toContain('select coalesce(max(coalesce(r.access_rank, r.rank)),0)::smallint')
  expect(SQL).toContain("post-check: an existing rank changed")
  expect(SQL).not.toMatch(/update security\.roles/i)
})

test('Partner Manager branches, the Report switch and the footer contact', () => {
  expect(SQL).toMatch(/create table if not exists pipeline\.portal_user_managed_branches[\s\S]*primary key \(user_id, branch_id\)/)
  expect(SQL).toMatch(/comment on table pipeline\.portal_user_managed_branches is/)
  expect(SQL).toContain("elsif p_action = 'managed_branches_set' then")
  expect(SQL).toContain("managed branches are for a person who holds the Partner Manager role")
  expect(SQL).toContain("'managed_by_me', b.id = any (v_managed)")
  expect(SQL).toContain('REPORT_OFF: reporting is switched off for you')
  expect(SQL).toContain("'footer_phone', coalesce(nullif(b.phone, ''), nullif(b.mobile, ''), nullif(pr.phone, ''), '')")
  expect(SQL).toContain("''pdf_templates'', coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = ''portal'' and s.key = ''pdf_templates'')")
  expect(SQL).toContain('c.updated_at > d.generated_at')
  expect(SQL).toMatch(/display_name = coalesce\(p\.display_name, excluded\.display_name\)/)
})

test('a general proposal names no student; a personalised one needs a given name', async () => {
  const { blankProposal, proposalPayload, validateProposal, defaultTitle, sheetModel } = await P()
  const p = blankProposal({ pdf_templates: ['a', 'b'], pdf_template: 'a' })
  p.student.given_name = 'Aarav'; p.student.family_initial = 'S'
  p.kind = 'general'
  expect(proposalPayload(p).student.given_name).toBe('')
  expect(proposalPayload(p).student.family_initial).toBe('')
  expect(defaultTitle(p)).toBe('Study options')
  expect(validateProposal({ ...p, student: { ...p.student, given_name: '' } }, {})).toEqual([])
  p.kind = 'personalised'; p.student.given_name = ''
  expect(validateProposal(p, {}).join(' ')).toMatch(/given name/i)
  const m = sheetModel({ ...p, student: { ...p.student, given_name: '' }, pdf_template: 'a' })
  expect(m.heading).toBe('Study options')
  expect(m.general).toBe(true)
  expect(m.disclaimer).toMatch(/not an assessment/)
  expect(m.template.orientation).toBe('landscape')
})

test('the footer reads the branch phone, then the work phone; closed intakes are caught before export', async () => {
  const { footerContact, closedIntakes, templateInfo } = await P()
  expect(footerContact({ name: 'A', email: 'a@x', phone: '111', footer_phone: '222', footer_phone_source: 'branch', branch_name: 'Melbourne' }).phone).toBe('222')
  expect(footerContact({ name: 'A', email: 'a@x', phone: '111' }).phone).toBe('111')
  expect(closedIntakes({ courses: [{ course_id: 'c1', snapshot: { title: 'X', next_intake: { status: 'closed', label: 'Feb 2027' } } }, { course_id: 'c2', snapshot: { next_intake: { status: 'open' } } }] }))
    .toEqual([{ courseId: 'c1', title: 'X', intake: 'Feb 2027' }])
  expect(templateInfo('b').orientation).toBe('portrait')
  expect(templateInfo('').name).toBe('Standard')
})

test('the screens read the template list from the proposal and keep held items out', () => {
  const ed = fs.readFileSync('portal/src/screens/ProposalEditor.jsx', 'utf8')
  const sh = fs.readFileSync('portal/src/screens/ProposalSheet.jsx', 'utf8')
  expect(ed).toContain('list={draft.pdf_templates || []}')
  expect(ed).toContain('pdf_template: draft.pdf_template')
  expect(ed).toContain('aria-label="Proposal type"')
  expect(ed).not.toMatch(/\['a',\s*'b'\]/)
  expect(sh).toContain('Before you export')
  expect(sh).toContain('disabled={blocked}')
  expect(sh).toMatch(/@page \{ size: A4 \$\{land \? 'landscape' : 'portrait'\}/)
  for (const held of [/My reports/, /Compare similar programmes/, /local time/i]) { expect(ed).not.toMatch(held); expect(sh).not.toMatch(held) }
})
