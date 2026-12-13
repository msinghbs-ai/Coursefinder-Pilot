// Guards: Engine-AdmitWhatIsMissing (Platform Admin named approval, 13 Dec 2026, PC-OD3-20261213-01): missing-field-first D74 selection; unchanged no-write work rests; writers and data delivery start work only when its measured time fits what the statement limit leaves; bulk re-offer and capture missing-field first; C23 link refresh scope links; superseded only with proven lineage, never a pass; one bounded re-evaluation of every failed check; no D74 build-key move
// CF-247 s1943. supabase/migrations/20261216233000_cf247_s1943_engine_admit_what_is_missing.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216233000_cf247_s1943_engine_admit_what_is_missing.sql', 'utf8')
const outside = s.replace(/\$f\$[\s\S]*?\$f\$/g, '').replace(/\$e\$[\s\S]*?\$e\$/g, '').replace(/\$edit\$[\s\S]*?\$edit\$/g, '')

test('every live body it edits or copies is md5-checked first, and edits apply exactly once', () => {
  for (const f of ['bulk_admit_tick_v1', 'course_page_cycle_tick_v1', 'c23_batch_check_v2', 'c23_record_v2', 'c23_progress_v1', 'data_delivery_refresh_v1',
    'd74_field_candidates_v1', 'd74_intake_candidates_v1', 'd74_fields_tick_v1', 'd74_intakes_tick_v1', 'run_remaining_seconds_v1']) {
    expect(s).toMatch(new RegExp(`s1943: security\\.${f} is not the reviewed body`))
  }
  expect(s).toMatch(/if v is distinct from '[0-9a-f]{32}' then raise exception/)
  expect(s).toContain('not found exactly once')
})

test('no D74 function is created or changed, and the build key is checked unchanged', () => {
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).toContain("perform set_config('s1943.build_key', security.d74_build_key_v1(), true)")
  expect(s).toContain("s1943: the D74 build key moved")
  // the D74 candidate and tick bodies are copied under new names, never edited in place
  expect(s).toContain("length(replace(v_def, $e$security.d74_field_candidates_v1($e$, ''))) / length($e$security.d74_field_candidates_v1($e$) <> 1")
  expect(s).toContain("v_def := replace(v_def, $e$security.d74_field_candidates_v1($e$, $e$security.admit_field_candidates_v1($e$)")
  expect(s).toContain("v_def := replace(v_def, $e$security.d74_fields_tick_v1($e$, $e$security.admit_fees_english_tick_v2($e$)")
  expect(s).toContain("v_def := replace(v_def, $e$security.d74_intakes_tick_v1($e$, $e$security.admit_intakes_tick_v2($e$)")
})

test('missing-field first, with every existing gate kept', () => {
  expect(s).toContain('security.admit_course_lacks_v1')
  expect(s).toContain("b.status = 'bound'")
  expect(s).toContain('if candidates=1 then cutoff:=greatest(cutoff,clock_timestamp()+make_interval(secs=>')
  expect(s).toContain('security.admit_field_candidates_v1(reporting_year,')
  expect(s).toContain('security.admit_intake_candidates_v1(reporting_year,')
  expect(s).toContain('coalesce(mw.w, 0) desc')
  expect(s).toContain('and (cand.ready or not security.admit_job_resting_v1(')
  expect(s).toContain("'admit.unchanged_skip_hours'")
  expect(s).toContain('s.written = 0')
})

test('writers and data delivery start work only when its measured time fits', () => {
  expect(s).toContain('v_left:=security.run_remaining_seconds_v1();')
  expect(s).toContain('if v_left is not null and v_left - v_margin < v_exp then v_deferred:=v_deferred+1; continue; end if;')
  expect(s).toContain('create table if not exists pipeline.admit_job_timings')
  expect(s).toContain("security.data_delivery_fits_v1('jobs'")
  expect(s).toContain('security.data_delivery_pim_parts_v1(p_force, v_every)')
  expect(s).toContain("select count(*) = 5 into v_ok")
  expect(s).toContain("exit when not security.data_delivery_fits_v1('measure', m.took_ms)")
})

test('C23: links under scope links; superseded only with lineage, never a pass; every failed receipt re-evaluated once', () => {
  expect(s).toContain("when 'official_link' then 'links' else b.field end")
  expect(s).toContain("e.detail->>'write' = 'supersede'")
  expect(s).toContain("e.detail->'before' @> jsonb_build_array(jsonb_build_object('id', v_row::text))")
  expect(s).toContain("'outcome', case")
  expect(s).toContain("'all_pass', coalesce((a->>'pass')::boolean, false)")
  expect(s).toContain('create table if not exists pipeline.c23_recheck_queue')
  expect(s).toContain('from pipeline.d74_c23_receipts r where not r.all_pass')
  expect(s).toContain("or exists (select from pipeline.c23_recheck_queue rq where rq.batch_id = x.id and rq.done_at is null)")
  expect(s).toContain("'d74.c23_recheck_minutes'")
  expect(s).toContain("or b.last_eval is null or k.run_id = v_run))")
  expect(s).toContain('from pipeline.d74_proved_rows r')
})

test('governance: settings, comments, no cron, nothing dropped, targets repointed, register', () => {
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  for (const t of ['admit_job_timings', 'admit_job_skips', 'admit_tick_runs', 'c23_recheck_queue', 'data_delivery_pim_parts', 'data_delivery_unit_deferrals'])
    expect(s).toContain(`comment on table pipeline.${t} `)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
  expect(outside).not.toMatch(/cron\.(schedule|alter_job|unschedule)\s*\(/)
  expect(s).toContain("call_sql = 'select security.admit_fees_english_tick_v2()'")
  expect(s).toContain("call_sql = 'select security.admit_intakes_tick_v2()'")
  expect(s).toContain("('function', 'security.d74_fields_tick_v1'")
})
