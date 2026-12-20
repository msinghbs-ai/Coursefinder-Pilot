// Guards: Engine-AdmissionObservability (Platform Admin named approval, 13 Dec 2026 21:45; PC-OD3-20261213-08; F-OPS.07 part 2): a permitted operator traces a success and each failure class from Coverage & completeness without SQL (sources and freshness, classes with owner and retry, search on both writer paths, capture-to-consumer trace with queued and resolved identity, redacted export); attempts are kept by statement-level triggers with idempotent event keys; rank 6 enforced on the server; no admission or identity rule, consumer API, job or catalogue value is changed.
// CF-247 s1947. supabase/migrations/20261217030000_cf247_s1947_engine_admission_observability.sql, src/ui-v1/AdmissionDiagnosticsView.jsx, src/ui-v1/admissionDiagnostics.js
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { mockAdmin } from './support/admin-mock.mjs'

const read = p => fs.readFileSync(p, 'utf8')
const SQL = 'supabase/migrations/20261217030000_cf247_s1947_engine_admission_observability.sql'


test('database: one bounded read, rank 6 on the server, attempts kept idempotently, nothing about admission changed', () => {
  const sql = read(SQL)
  expect(sql).toMatch(/^-- Replaces: security\.rollup_runs_trim_v1/m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
  expect(sql).toContain('Approval (RULE 0.1): Platform Admin, 13 Dec 2026 21:45 AEDT')
  // access: both entry points refuse below rank 6 and without a signed-in user; no owner-role bypass
  expect(sql.match(/auth\.uid\(\) is null or coalesce\(security\.current_role_rank\(\), 0\) < 6/g).length).toBe(2)
  expect(sql).not.toMatch(/current_user\s+(not\s+)?in/i)
  expect(sql).toContain('revoke all on function security.admission_diagnostics_v1(jsonb) from public, anon, authenticated, service_role;')
  expect(sql).toContain('grant execute on function public.admin_course_delivery_v1(text, jsonb) to authenticated;')
  expect(sql).toContain("if p_section is distinct from 'diagnostics' then\n    return security.admin_course_delivery_v1(p_section);")
  // attempts: statement-level triggers (no per-row subtransaction), stable event key, replay writes nothing
  expect(sql.match(/for each statement execute function security\.admission_trace_capture_v1\(\)/g).length).toBe(2)
  expect(sql).not.toMatch(/for each row/i)
  expect(sql).not.toMatch(/exception when others then null/i)
  expect(sql).toContain('create unique index if not exists admission_trace_events_key on pipeline.admission_trace_events (event_key);')
  expect(sql.match(/on conflict \(event_key\) do nothing/g).length).toBe(3)
  expect(sql).toContain('is distinct from (o.state, o.reason, o.offers, o.run_id, o.receipt_ids)')
  // redaction: page text never selected into the output; proof values pass through the redactor; hashes shortened
  expect(sql).toContain("security.admission_value_redact_v1(p.value)")
  expect(sql).toContain("k !~* '(quote|text|html|raw|snippet|markdown|page|body|context)'")
  expect(sql).not.toMatch(/'quote',\s*[a-z]+\.quote\b/)
  expect(sql).not.toMatch(/'source_url',/)
  // truth about time and consumers: receipt time is labelled, HTTP is not claimed, missing signals are listed
  for (const s of ["'receipt time (commit time not recorded)'", "'http', 'not checked'", "'commit time not recorded (receipt time shown)'",
    "'the page row was decided for another course (queued and resolved identities differ)'",
    "'this bulk receipt is not validated yet; the latest validation of the row belongs to an earlier receipt'"]) expect(sql).toContain(s)
  // the independent run log covers timeouts the dispatcher cannot record
  expect(sql).toContain("from cron.job_run_details d join cron.job j on j.jobid = d.jobid")
  // retention through the existing daily trim, bounded by settings; no new job
  expect(sql).toContain('perform security.admission_trace_events_trim_v1(); return v_n;')
  for (const k of ['diagnostics.events_keep_days', 'diagnostics.trim_batch', 'diagnostics.page_size']) expect(sql).toContain(`'${k}'`)
  expect(sql).not.toMatch(/cron\.schedule/)
  // no admission, identity or consumer change; the D74 build key is checked unchanged
  expect(sql).not.toMatch(/create or replace function security\.d74_/)
  expect(sql).not.toMatch(/create or replace function security\.admit_ready_tick_v1/)
  expect(sql).not.toMatch(/(website|zoho)_(v2|edge|api)/)
  expect(sql).toContain("raise exception 's1947: the D74 build key moved")
  // no catalogue value: no course code, university, URL or year written in
  expect(sql).not.toMatch(/\b\d{6}[A-Z]\b/)
  expect(sql).not.toMatch(/https?:\/\//)
  expect(sql).not.toMatch(/university of|\bUNSW\b|Monash/i)
})


const DIAG = {
  summary: { view: 'summary', as_of: '2026-12-13T11:00:00Z', release: { migration_head: '20261217030000', build_key: 'k' }, unresolved: 2, page_size: 50,
    sources: [{ source: 'Fast-path queue', latest: '2026-12-13T10:59:00Z', retention: 'kept; no purge path' }, { source: 'Commit time', latest: null, retention: 'not recorded' }],
    classes: [{ writer: 'fast', field: 'intakes', reason: 'NO_ROW_OFFERED', class: 'no_offer', owner: 'S1-Build', retry: 'identity reconciled', count: 3, unresolved: 0, oldest_age_s: 7200, example: 'ar:333' },
      { writer: 'fast', field: 'intakes', reason: 'RULE_B_APPROVED_CALENDAR_REQUIRED', class: 'policy_hold', owner: 'UniFinder', retry: 'calendar registered', count: 1, unresolved: 0, oldest_age_s: 60, example: 'ar:1218' }],
    scheduler_failures: [{ job: 'rollup-scheduler', count: 4 }] },
  list: { view: 'list', total: 1, from: '2026-12-06T11:00:00Z', until: '2026-12-13T11:00:00Z', offset: 0, limit: 50,
    rows: [{ trace: 'ar:333', writer: 'fast', field: 'intakes', queued_code: 'Q1', unresolved: false, state: 'judged', reason: 'NO_ROW_OFFERED', owner: 'S1-Build', attempts: 1, at: '2026-12-13T10:00:00Z' }] },
  trace: { view: 'trace', trace: 'ar:333', found: true, as_of: '2026-12-13T11:00:00Z', writer: 'fast',
    scope: { field: 'intakes', year: 2027, queued_code: 'Q1', unresolved: false, resolved_codes: ['S1'] },
    current: { state: 'judged', reason: 'NO_ROW_OFFERED', attempts: 1 },
    owner: { class: 'no_offer', owner: 'S1-Build', explanation: 'No row decided for this course.', retry: 'identity reconciled' },
    timeline: [{ stage: 'proof', at: '2026-12-12T09:17:42Z', reused: true }, { stage: 'decision', at: '2026-12-13T08:51:00Z', resolved_code: 'S1', same_course: false, reason: 'FIELD_ALREADY_FILLED' }],
    gaps: ['the page row was decided for another course (queued and resolved identities differ)'] }
}


