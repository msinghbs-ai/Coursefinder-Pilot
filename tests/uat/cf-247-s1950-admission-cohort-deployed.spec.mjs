// Guards: UI-AdmissionDiagnosticsCohort (Platform Admin named approval, 14 Dec 2026 12:11, PC-V73-20261214-05; PA-P0-ADMISSION-RECOVERY-01): signed, read-only trace of frozen live cohorts to their first failed check.
// CF-247 s1950. Signed in as the rank 6 UAT account on the live Admin, it reads Admission diagnostics through the screen's own read
// (admin_course_delivery_v1 'diagnostics', rank 6 enforced on the server) with the session the screen holds, freezes one window, and
// prints for each cohort where its keys stopped, with one example trace each. It reads only: nothing is saved, retried or admitted.
// Codes printed are public course codes; quotes, page text and values are never returned by the read.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'
import { loginAsUatUser } from './support/runtime-evidence.mjs'

test.setTimeout(10 * 60_000)

const COHORTS = [
  { name: 'intakes with no row offered', args: { field: 'intakes', reason: 'NO_ROW_OFFERED' } },
  { name: 'queued proofs without a course', args: { unresolved: true } },
  { name: 'ready rows', args: { state: 'ready' } },
  { name: 'retained success (control)', args: { reason: 'ADMITTED' } },
  { name: 'already filled (control)', args: { reason: 'FIELD_ALREADY_FILLED' } },
  { name: 'calendar hold (control)', args: { reason: 'RULE_B_APPROVED_CALENDAR_REQUIRED' } },
]

test.describe('Admission diagnostics cohorts on the live Admin @deployed', () => {
  test('frozen cohorts: first failed check and why for each key, with an example trace', async ({ page }, info) => {
    await loginAsUatUser(page, 6)
    // the screen's own read carries the signed session; it is reused here, never printed
    const seen = page.waitForRequest((r) => r.url().includes('/rest/v1/rpc/admin_course_delivery_v1'), { timeout: 120_000 })
    await page.goto('/#coverage')
    const req = await seen
    const url = req.url(), headers = req.headers()
    const auth = { apikey: headers.apikey, authorization: headers.authorization, 'content-type': 'application/json' }
    expect(auth.authorization, 'the screen read carries the signed session').toMatch(/^Bearer /)
    const diag = async (args) => {
      const res = await page.request.post(url, { headers: auth, data: { p_section: 'diagnostics', p_args: args } })
      expect(res.status(), JSON.stringify(args)).toBe(200)
      return res.json()
    }
    const until = new Date().toISOString(), from = new Date(Date.now() - 7 * 86400_000).toISOString()
    const lines = [`frozen window ${from} to ${until} (signed rank 6, read only)`]
    for (const c of COHORTS) {
      const r = await diag({ view: 'cohort', from, until, ...c.args })
      lines.push(`\n## ${c.name} ${JSON.stringify(c.args)}: ${r.size} keys (limit ${r.limit}), offered more than once ${r.repeated}`)
      lines.push(`by first failed check: ${JSON.stringify(r.by_first_failed)}`)
      if (r.oldest_unoffered_s != null) lines.push(`oldest never-offered key waited ${Math.round(r.oldest_unoffered_s / 60)} min`)
      for (const w of r.by_why || []) {
        lines.push(`- ${w.first_failed} | ${w.count} keys | repeated ${w.repeated} | ${w.why} | example ${w.example}`)
      }
      const top = (r.by_why || [])[0]
      if (top?.example) {
        const t = await diag({ view: 'trace', trace: top.example })
        const stages = (t.timeline || []).map((e) => `${e.stage}${e.same_course === false ? '(other course ' + e.resolved_code + ')' : ''}${e.reason ? ':' + e.reason : ''}${e.writer_reason ? '/' + e.writer_reason : ''}`)
        lines.push(`  example ${top.example}: queued ${t.scope?.queued_code ?? 'none'} resolved ${JSON.stringify(t.scope?.resolved_codes || [])} now ${t.current?.state}/${t.current?.reason} attempts ${t.current?.attempts}`)
        lines.push(`  stages: ${stages.join(' > ')}`)
        lines.push(`  gaps: ${(t.gaps || []).join('; ')}`)
      }
    }
    // s1950 r5: the first effects of s1952 (intake identity, live 14 Dec 2026 14:45 AEDT) and s1953 (entry keeps, live 15:29 AEDT)
    const s1952 = '2026-12-14T03:45:16Z', s1953 = '2026-12-14T04:29:06Z'
    const fresh = await diag({ view: 'cohort', from: s1952, until, field: 'intakes' })
    lines.push(`\n## intake keys updated since s1952 went live: ${fresh.size} keys; by first failed check ${JSON.stringify(fresh.by_first_failed)}`)
    const newest = (fresh.rows || []).filter((r) => !r.unresolved).sort((a, b) => Number(b.trace.slice(3)) - Number(a.trace.slice(3)))  // newest queue keys first
    for (const k of newest.slice(0, 12)) {
      const t = await diag({ view: 'trace', trace: k.trace })
      lines.push(`- ${k.trace} ${k.state}/${k.reason} offers ${k.offers} | ${k.first_failed}: ${k.why}`)
      lines.push(`  queued ${t.scope?.queued_code ?? 'none'} resolved ${JSON.stringify(t.scope?.resolved_codes || [])} queued at ${t.scope?.queued_at ?? t.current?.queued_at ?? '?'}`)
    }
    // the keys that closed as "no row offered" after s1952 went live: each one, with its queued and resolved course
    const nro = await diag({ view: 'cohort', from: s1952, until, field: 'intakes', reason: 'NO_ROW_OFFERED' })
    lines.push(`\n## intakes closed as no row offered since s1952 went live: ${nro.size} keys; ${JSON.stringify(nro.by_first_failed)}`)
    for (const k of (nro.rows || []).slice(-50)) {
      const t = await diag({ view: 'trace', trace: k.trace })
      lines.push(`- ${k.trace} offers ${k.offers} | ${k.first_failed}: ${k.why} | queued ${t.scope?.queued_code ?? 'none'} resolved ${JSON.stringify(t.scope?.resolved_codes || [])}`)
    }
    // s1954 Engine-AdmissionStageTrace: each post-s1952 key and the named controls measured now against the writer's own input
    const controls = ['ar:21863', 'ar:21864', 'ar:21867', 'ar:21868', 'ar:21875', 'ar:21876', 'ar:6683', 'ar:146', ...(nro.rows || []).map((r) => r.trace)]
    lines.push('\n## diagnosis against the writer (s1954)')
    for (const key of [...new Set(controls)].slice(0, 20)) {
      const d = await diag({ view: 'cohort', kind: 'diagnose', trace: key })
      if (!d.found) { lines.push(`- ${key}: not found`); continue }
      lines.push(`- ${key} ${d.key.field} ${d.key.year} ${d.key.course ?? 'no course'} ordinal ${d.key.ordinal ?? '-'} ${d.key.state}/${d.key.reason} offers ${d.key.offers} | ${d.first_failed}: ${d.why}`)
      lines.push(`  writer pages with this page ${d.writer_pages_with_this_page ?? '-'}; writer rows on page ${JSON.stringify(d.writer_rows_on_page ?? null)}; earlier decisions ${JSON.stringify((d.earlier_decisions_on_page || []).slice(0, 6))}; judgement ${JSON.stringify(d.row_judgement)}`)
      if ('prior_decision' in d) lines.push(`  s1955 exact earlier decision ${JSON.stringify(d.prior_decision)}; writer rows on page ${d.writer_rows_on_page_total ?? '-'}; earlier decisions ${d.earlier_decisions_total ?? '-'}; settle ${JSON.stringify(d.key.settle_detail ?? null)}`)
    }
    // s1955 Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue: keys settled without a decision of their own in the last two hours
    const since2h = new Date(Date.now() - 2 * 3600_000).toISOString()
    lines.push('\n## s1955 keys with no decision of their own (two hours)')
    for (const reason of ['NO_WRITER_DECISION', 'NO_WRITER_DECISION_RETRY', 'NO_WRITER_DECISION_AFTER_RETRIES', 'NO_WRITER_ROW', 'PRIOR_DISPOSITION_NO_REASON', 'NO_ROW_OFFERED']) {
      const c = await diag({ view: 'cohort', from: since2h, until: new Date(Date.now() + 60_000).toISOString(), reason })
      lines.push(`- ${reason}: ${c.size ?? 0} keys ${JSON.stringify(c.by_first_failed ?? {})}`)
    }
    const st2 = await diag({ view: 'cohort', kind: 'stage_trace', from: since2h, until: new Date(Date.now() + 60_000).toISOString() })
    lines.push(`  offers in two hours ${JSON.stringify(st2.by_kind)} ${JSON.stringify(st2.by_writer)}`)
    for (const t of (st2.latest || []).filter((x) => x.kind === 'offer').slice(0, 10))
      lines.push(`  - ${t.at} ${t.field} writer ${t.detail?.writer_state}:${t.detail?.writer_reason ?? '-'} batches ${t.detail?.batches} ms ${t.detail?.ms} settled ${JSON.stringify(t.detail?.settled)} no_decision ${JSON.stringify(t.detail?.no_decision ?? null)}`)
    const st = await diag({ view: 'cohort', kind: 'stage_trace', from: until, until: new Date(Date.now() + 60_000).toISOString() })
    lines.push(`\n## stage trace rows since this read began: ${JSON.stringify(st.by_kind)} ${JSON.stringify(st.by_writer)}`)
    const val = await diag({ view: 'cohort', kind: 'validator', from, until })
    lines.push(`\n## validator (7 days): waiting ${val.receipts_waiting}, oldest waiting ${val.oldest_waiting ?? '-'}, outcomes ${JSON.stringify(val.outcomes)}, latest validated ${val.latest_validated ?? '-'}`)
    const keeps = await diag({ view: 'cohort', kind: 'entry_keeps', from: s1953, until })
    lines.push(`\n## entry rows kept by s1953 since it went live: ${keeps.keeps}`)
    for (const e of keeps.latest || []) lines.push(`- ${e.at} row ${e.row} provider ${e.provider} country ${e.country} (was going to ${e.from_status})`)
    const body = lines.join('\n')
    console.log(`[s1950 evidence]\n${body}`)
    const dir = path.resolve('uat-artifacts'); fs.mkdirSync(dir, { recursive: true })
    fs.writeFileSync(path.join(dir, `s1950-${info.project.name}-cohorts.txt`), body)
    await info.attach('s1950-cohorts', { body, contentType: 'text/plain' })
  })
})
