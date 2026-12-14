// Guards: Engine-AdmissionStageTrace (Platform Admin named approval, 14 Dec 2026, PC-V73-20261214-22): the fast-path writer stage is traced (what was offered, what the writer returned, how proofs settled, what was passed over for time) and any queue key can be measured against the writer's own input; trace failure never stops admission; reads are rank 6.
// CF-247 s1954. supabase/migrations/20261217130000_cf247_s1954_engine_admission_stage_trace.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217130000_cf247_s1954_engine_admission_stage_trace.sql', 'utf8')
const S1952 = fs.readFileSync('supabase/migrations/20261217080000_cf247_s1952_engine_intake_row_identity.sql', 'utf8')
const tickOf = (s) => { const i = s.indexOf('create or replace function security.admit_ready_tick_v1'); const j = s.indexOf('$f$', i) + 3; return s.slice(j, s.indexOf('$f$', j)) }

test('guarded replaces; the tick differs from s1952 only by the two trace calls; the D74 build key is checked', () => {
  expect(M).toMatch(/^-- Replaces: security\.admit_ready_tick_v1 \(prosrc md5 e685a8a930bcb9a83e0206d2cd847f86/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(M).toContain("if v is distinct from 'e685a8a930bcb9a83e0206d2cd847f86' then raise exception")
  expect(M).toContain("raise exception 's1954: the D74 build key moved'")
  const before = tickOf(S1952), after = tickOf(M)
  const strip = (b) => b.replace(/\n    perform security\.admit_stage_trace_v1\(v_run, 'offer'[\s\S]*?order by i\.id limit security\.pipeline_num_v1\('trace\.admission_items_per_offer', 50\)::integer\) i\)\)\);/, '')
    .replace(/    if v_left is not null and v_left - v_margin < v_exp then\n      v_deferred := v_deferred \+ 1;\n      perform security\.admit_stage_trace_v1[\s\S]*?\n      continue;\n    end if;  -- the next field is served instead/,
             '    if v_left is not null and v_left - v_margin < v_exp then v_deferred := v_deferred + 1; continue; end if;  -- the next field is served instead')
    .replace(/\n    -- s1954 Engine-AdmissionStageTrace: what the writer was given and returned for this job, and how its claimed proofs were settled/, '')
  expect(strip(after)).toBe(before)
})

test('the trace writer swallows its own errors and keeps a bounded, redacted table; reads are rank 6', () => {
  const w = M.slice(M.indexOf('create or replace function security.admit_stage_trace_v1'), M.indexOf('-- 3. the tick'))
  expect(w).toContain('exception when others then\n  null;')
  expect(w).toContain("security.pipeline_num_v1('trace.admission_keep_days', 7)")
  expect(M).toContain('alter table pipeline.admit_stage_trace enable row level security;')
  expect(M).toContain("comment on table pipeline.admit_stage_trace is")
  const d = M.slice(M.indexOf('create or replace function security.admission_item_diagnose_v1'), M.indexOf('$d$;'))
  expect(d).toContain('coalesce(security.current_role_rank(), 0) < 6')
  expect(d).not.toMatch(/'quote'|p\.quote|'value'/)
  for (const v of ['writer_never_called', 'page_not_in_writer_scope', 'page_has_no_writer_rows', 'row_number_not_in_writer_rows', 'writer_row_for_other_course', 'row_already_decided_earlier', 'row_eligible_not_yet_decided'])
    expect(d, v).toContain(`'${v}'`)
  // no admission rule, writer or catalogue write outside the tick (whose own writes are unchanged, test above)
  expect(M.replace(tickOf(M), '')).not.toMatch(/\b(insert into|update)\s+(catalogue\.|pipeline\.(d74_|pilot_write|admit_ready_items))/i)
})

// PC-V73-20261214-22 item 10: Programme Control reproduced how the printed-words check (printedOn, the container copy of
// security.gdam_printed_v1) treats formatting. These tests record today's behaviour exactly, so any change to it is deliberate and approved;
// the check is not weakened here. The two refusals and the comma join are listed for a named reader scope (Reader-PrintedTextNormalisation).
test('printedOn today: ordinary spaces fold; a non-breaking space and a curly apostrophe do not match; "13,5" is read as "135"', async () => {
  const { printedOn } = await import(new URL('../../supabase/functions/coverage-sweep/d74-proof.ts', import.meta.url).href)
  expect(printedOn('Starts   1 March 2027', 'Starts 1 March 2027')).toBe(true)                  // repeated ordinary spaces fold
  expect(printedOn('Starts 1 March 2027', 'Starts 1 March 2027')).toBe(false)              // a non-breaking space is not folded
  expect(printedOn('Students’ intake', "Students' intake")).toBe(false)                   // curly and straight apostrophes differ
  expect(printedOn('Score 13,5 overall', 'Score 135 overall')).toBe(true)                        // commas removed: 13,5 equals 135 (numeric meaning lost)
  expect(printedOn('Fee A$40,000', 'A$40000')).toBe(true)                                        // the thousands separator, which is why commas are removed
  expect(printedOn('anything', '')).toBe(false)
})
