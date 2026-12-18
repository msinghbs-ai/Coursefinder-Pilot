// Guards: CF-247 s2037 Engine-ReaderGateMaintenance MAINT-03 (Platform Admin approval admin #3498; PC-V743-AU53-26): the grouped review judges a draft's lineage by the module's active start (current when made after the latest activation), counts a qualification only when it tested this exact version and passed (module qualification first, else the version's own D19 qualification; a carried or failed one does not count), names the first blocking reason of every row and summarises them by row and by distinct draft; reviewable stays strict (changed, current, exact passed qualification on the intended build, independent, unexpired, no rule change, nothing paused, no legacy admission)
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261217183500_cf247_s2037_review_lineage_qualification.sql', 'utf8')

test('s2037: lineage by the active start, exact qualification, blocking reasons in order', () => {
  expect(M).toContain("if md5(pg_get_functiondef('security.reader_gate_review_v1(text,uuid,text,integer)'::regprocedure)) <> '8eaa7a6990190196f1ec87641efefafc'")
  expect(M).toContain("a.provider_id = prov.provider_id and a.module = fld.module and a.version = st.active_version and a.action = 'activate'), av.created_at) active_since")
  expect(M).toContain('q.draft_created_at > q.active_since current_base')
  expect(M).toContain("when (p.vq->>'version_tested') is distinct from p.draft_version::text then 'carried'")
  const order = ['identical_to_active', 'built_before_current_active', 'newer_version_exists', 'qualification_failed', 'qualification_carried_from_another_version',
    'not_qualified', 'qualified_on_another_build', 'self_qualified', 'qualification_expired', 'rules_changed_since_qualification', 'legacy_adapter_admits_field', "'paused'"]
  const at = order.map((s) => M.indexOf(`then '${s.replace(/'/g, '')}'`.replace("''", "'")))
  expect(at.every((i, k) => i > 0 && (k === 0 || i > at[k - 1]))).toBe(true)
  expect(M).toContain("'blocking', j.blocking, 'reviewable', j.blocking is null")
  expect(M).toContain("'drafts_by_reason'")
  expect(M.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')).not.toMatch(/drop |delete from|update pipeline\.|insert into|cron\.schedule/i)
})

test('s2037: the screen names each draft\'s blocking reason and the summary', () => {
  const ui = fs.readFileSync('src/ReaderGateMaintenance.jsx', 'utf8')
  expect(ui).toContain('data-rgm-review-why')
  expect(ui).toContain('data-rgm-review-blocking')
})
