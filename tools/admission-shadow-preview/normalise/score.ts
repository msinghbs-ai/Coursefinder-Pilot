// Scores the corpus with the current TS check, the proposed check, and (from a psql result file) the production SQL check.
// Run: node --experimental-strip-types normalise/score.ts sql > corpus.sql ; psql ... -f corpus.sql > sql.tsv ; node ... score.ts report sql.tsv
import { readFileSync } from "node:fs"
import { printedOn } from "../../../supabase/functions/coverage-sweep/d74-proof.ts"
import { printedOnV2 } from "./normalise.ts"
import { CORPUS } from "./corpus.ts"
const lit = (s: string) => "convert_from(decode('" + Buffer.from(s, "utf8").toString("hex") + "','hex'),'UTF8')"
const [mode, file] = process.argv.slice(2)
if (mode === "sql") {
  console.log("\\pset format unaligned\n\\pset tuples_only on\n\\pset fieldsep '\\t'")
  for (const c of CORPUS) console.log(`select '${c.id}', security.gdam_printed_v1(${lit(c.page)}, ${lit(c.words)});`)
} else {
  const sql = new Map(readFileSync(file, "utf8").trim().split("\n").map((l) => l.split("\t")).map(([id, v]) => [id, v === "t"]))
  const tally = { current_sql: { fn: [] as string[], fp: [] as string[] }, current_ts: { fn: [] as string[], fp: [] as string[] }, proposed: { fn: [] as string[], fp: [] as string[] } }
  const rows = CORPUS.map((c) => {
    const r = { id: c.id, cat: c.cat, expected: c.found, current_sql: sql.get(c.id), current_ts: printedOn(c.page, c.words), proposed: printedOnV2(c.page, c.words) }
    for (const k of ["current_sql", "current_ts", "proposed"] as const) if (r[k] !== c.found) tally[k][c.found ? "fn" : "fp"].push(c.id)
    return r
  })
  const agree = rows.every((r) => r.current_sql === r.current_ts)
  console.log(JSON.stringify({ cases: rows.length, sql_equals_ts_port: agree, tally, rows }, null, 1))
}
