// Guards: P0 brief §4 (writer failure modes A–L) and PC-V73-20261214-20/-22 (ar:21876 settled by prior_judgement without a writer decision).
// Runs the VERBATIM s1954 security.admit_ready_tick_v1, s1944 security.admit_row_take_v1 and the D74 refusal list in a local, ephemeral
// PostgreSQL (127.0.0.1:54329), with test doubles for the tables and the writer call (doubles.sql). Without that database the test is SKIPPED
// (reported as not run, never as passed).
// Run: PILOT=<checkout> node --experimental-strip-types --test tools/admission-shadow-preview/writer-repro/writer-repro.test.mts
import { test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync, spawnSync } from "node:child_process"
import { existsSync } from "node:fs"
import { fileURLToPath } from "node:url"
import { dirname, resolve } from "node:path"

const here = dirname(fileURLToPath(import.meta.url))
const pilot = process.env.PILOT || resolve(here, "../../..")
const pg = spawnSync("psql", ["-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-Atc", "select 1"], { encoding: "utf8" })
const hasS1954 = existsSync(resolve(pilot, "supabase/migrations/20261217130000_cf247_s1954_engine_admission_stage_trace.sql"))
const available = pg.status === 0 && pg.stdout.trim() === "1" && hasS1954
const why = !hasS1954 ? "PILOT checkout lacks the s1954 migration (needs Pilot main at d289a72 or later): NOT RUN" : "no local PostgreSQL on 127.0.0.1:54329: NOT RUN"

test("writer settlement failure modes, executed on the production tick body", { skip: available ? false : why }, () => {
  const out = execFileSync(resolve(here, "run.sh"), [pilot], { encoding: "utf8", maxBuffer: 8 << 20 })
  const block = (name: string) => { const i = out.indexOf("=== " + name + "\n"); assert.ok(i >= 0, name + " missing"); const j = out.indexOf("\n=== ", i + 4); return out.slice(i, j < 0 ? undefined : j) }
  const row = (b: string) => b.split("\n").find((l) => /^\s+1 \|/.test(l))!.split("|").map((x) => x.trim())
  // [id, state, reason, settled_by, offers, row_number, receipts]
  assert.deepEqual(row(block("S1_missing_row")).slice(1, 4), ["judged", "NO_ROW_OFFERED", "prior_judgement"], "G/H: a row the writer did not judge closes as judged by a prior judgement that does not exist")
  assert.deepEqual(row(block("S1b_page_absent")).slice(1, 4), ["judged", "NO_ROW_OFFERED", "prior_judgement"], "B outcome: zero writer rows still closes the claim as judged")
  assert.deepEqual(row(block("S2_stale_prior")).slice(1, 4), ["held", "DATE_NOT_IN_QUOTE", "prior_judgement"], "E: a fresh proof inherits an earlier batch's refusal")
  assert.match(block("S2b_stale_prior_repeats"), /tick 3\|held\|DATE_NOT_IN_QUOTE\|prior_judgement\|1\|1\n.*writer batches created\|1/s, "E: never woken, never judged again")
  const s3 = block("S3_identity_split")
  assert.match(s3, /00000000-0000-0000-0000-00000000000b \| ROW_VERIFIED +\| t/, "the writer judged and wrote the proof's row for another course")
  assert.deepEqual(row(s3).slice(1, 4), ["judged", "NO_ROW_OFFERED", "prior_judgement"], "C: the queue key reports no row offered")
  assert.deepEqual(row(block("S4_partial_limit")).slice(1, 5), ["held", "CONTINUATION_LIMIT", "continuation", "6"], "F: limits end a never-judged row")
  const s5 = block("S5_writer_error")
  assert.deepEqual(row(s5).slice(1, 2), ["ready"]); assert.match(s5, /dispositions_for_item_row\s*\n-+\n\s+0/, "I: the writer's own dispositions are rolled back")
  assert.match(s5, /\| offers \|[\s\S]*\|\s+1 \|/, "A: the offer counter moved although nothing was judged")
  assert.deepEqual(row(block("S6_control_written")).slice(1, 4), ["written", "ROW_VERIFIED", "own_disposition"], "control: ar:6683 shape is written with a receipt")
  assert.deepEqual(row(block("S7_conflict_held")).slice(1, 4), ["held", "NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING", "own_disposition"], "control: ar:146 shape is a policy hold")
  assert.match(out, /security\.admit_ready_tick_v1\(\)\|482f964846bc5776860e735c763bb2e4/, "the tick under test is the s1954 body")
})

test("J and the date-in-quote substring: verbatim pure SQL functions", { skip: available ? false : why }, () => {
  const M = resolve(pilot, "supabase/migrations")
  const pick = (file: string, start: string, stop: string) => execFileSync("awk", ["-v", "s=" + start, "-v", "e=" + stop, "index($0,s)==1{p=1} p{print} p&&index($0,e)==1{exit}", resolve(M, file)], { encoding: "utf8" })
  const sql = ["drop schema if exists security cascade; drop schema if exists catalogue cascade; create schema security; create schema catalogue;",
    "create table catalogue.course_intakes(course_id uuid, status text, intake_year int, start_date date, campus_id uuid, intake_label text);",
    pick("20261202040000_cf247_s1403_gdam_matrix_scholarship_adapters.sql", "create or replace function security.gdam_printed_v1", "$f$;"),
    pick("20261213248000_cf247_s1805_supersede_if_differs.sql", "create or replace function security.d74_intake_on_filled_v1", "$function$;"),
    "insert into catalogue.course_intakes values ('00000000-0000-0000-0000-00000000000a','active',2027,'2027-02-22',null,'February');",
    "select 'J', security.d74_intake_on_filled_v1('hold','00000000-0000-0000-0000-00000000000a',2027,'July',null,'2027-07-19',true), security.d74_intake_on_filled_v1('supersede_if_differs','00000000-0000-0000-0000-00000000000a',2027,'July',null,'2027-07-19',true);",
    "select 'DQ', security.gdam_printed_v1('Starts 15 February 2027', to_char(date '2027-02-05','FMDD FMMonth YYYY')), security.gdam_printed_v1('Starts 21 July 2027', to_char(date '2027-07-01','FMDD FMMonth YYYY'));",
    "select 'NB', security.gdam_printed_v1('Starts 15'||chr(160)||'February 2027','15 February 2027'), security.gdam_printed_v1('IELTS 6,5','IELTS 65');",
    "select 'md5', md5(prosrc) from pg_proc where proname = 'd74_intake_on_filled_v1';"].join("\n")
  execFileSync("psql", ["-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-X", "-q", "-c", "drop database if exists asp_sql", "-c", "create database asp_sql"])
  const out = execFileSync("psql", ["-h", "127.0.0.1", "-p", "54329", "-U", "postgres", "-X", "-q", "-At", "-d", "asp_sql", "-v", "ON_ERROR_STOP=1"], { input: sql, encoding: "utf8" })
  assert.match(out, /^J\|FIELD_ALREADY_FILLED\|FIELD_ALREADY_FILLED$/m, "J: a new July intake beside February is refused in both on_filled modes")
  assert.match(out, /^DQ\|t\|t$/m, "a wrong day (5 vs 15, 1 vs 21) passes the date-in-quote check")
  assert.match(out, /^NB\|f\|t$/m, "no-break space refused; decimal comma equated")
  assert.match(out, /^md5\|6a2bb9fcbd4153804805c16e0b1035cb$/m)
})
