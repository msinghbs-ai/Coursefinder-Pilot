// Guards: CF-247 s1590, integrated by S1-Build in s1588 (AER and scholarship pilot, Platform Admin 3 Dec 2026 PC-20261203-PILOT-CONTAINER-FIRST and PC-20261203-CONTAINER-ALIGNMENT-V1.1):
// AER provider entry tables are read in the reader container (route entry_tables_v1) through the common execution contract; the AER table mapping is
// data (pipeline.aer_table_mappings), never code; the container fetches nothing and writes nothing; its readings reach the catalogue only through the
// unchanged platform writer public.svc_entry_matrix_record; a changed mapping never reuses an earlier result; a job takes at most the set number of items.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261213053000_cf247_s1588_reader_d11_d13_entry_tables.sql', 'utf8')
const SV = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const GW = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const DF = fs.readFileSync('cloudflare/reader-burst/container/Dockerfile', 'utf8')
const MAP = fs.readFileSync('supabase/functions/coverage-sweep/aer-table-map.ts', 'utf8')

test('the route goes through the common contract: one route name added to the open gate, its switch, the gateway path', () => {
  expect(SQL).toMatch(/md5\(pg_get_functiondef\('security\.reader_job_open_v2\(uuid,text,integer,text,text,text,text\)'::regprocedure\)\) <> '[0-9a-f]{32}'/)
  expect(SQL).toContain("$q$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'entry_tables_v1')$q$")
  expect(SQL).toContain("'cloudflare_reader.route_ondemand_entry_tables_v1'")
  expect(GW).toContain('if (m.route === "entry_tables_v1") {')
  expect(GW).toContain('"http://reader/entry-tables-v1"')
  expect(SV).toContain('url.pathname === "/entry-tables-v1"')
})

test('the container still fetches nothing and holds no credential; the readers are copied byte for byte', () => {
  expect(SV).not.toMatch(/fetch\(/)
  expect(MAP).not.toMatch(/fetch\(/)
  expect(DF).toContain('COPY supabase/functions/coverage-sweep/entry.ts supabase/functions/coverage-sweep/entry-cells.ts supabase/functions/coverage-sweep/entry-html-table.ts supabase/functions/coverage-sweep/aer-table-map.ts ./reader/')
  expect(SV).toContain('if (hex(await crypto.subtle.digest("SHA-256", raw)) !== want) return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });')
})

test('the mapping is data, checked before use, and every row goes through the existing parser', () => {
  expect(MAP).toContain('export function aerTableMappingProblem(m: unknown): string | null {')
  expect(MAP).toContain('return "shape is label_by_level, band_ladder, heading_panels or pdf_rows";')  // s1774 adds heading_panels, s1775 pdf_rows
  expect(SV).toContain('const p = entryMatrixParsed(answer, text, empty, { ...(j.mapping && quals.length ? { qualifications: quals } : {}), ...(opts.parse || {}) });')  // s1779: qualifications reach the parser with a mapping
  expect(SQL).toContain("check (state in ('trial', 'qualified', 'active', 'retired'))")
  expect(SQL).toContain("raise exception 'INVALID_INPUT: shape is label_by_level or band_ladder';")
})

test('result identity carries the mapping set; jobs are bounded by a setting', () => {
  expect(SQL).toContain("v_ver := 'entry-tables-v1@' || left(md5(v_maps::text), 8);  -- the mapping set is part of the result identity")
  expect(SQL).toContain("security.pipeline_num_v1('aer_container.job_items_max', 500)")
  expect(SQL).toContain("'aer_container.job_items_max', 'Reader container: AER entry pages a job'")
})

test('admission only through the unchanged platform writer; a run the edge worker holds is left to it; every outcome recorded', () => {
  expect(SQL).toContain('from pipeline.reader_job_item_results res  -- s1588: the job\'s own items (s1586)')
  expect(SQL).toContain("v_rec := public.svc_entry_matrix_record(r.id, x.output->'result' || jsonb_build_object('container_job', p_job), 0, null);")
  expect(SQL).toContain("elsif r.state = 'leased' and r.leased_until > now() then v_k := 'run_leased';")
  expect(SQL).toContain('insert into pipeline.aer_container_outcomes')
  expect(SQL).not.toMatch(/insert into catalogue\./i)
  expect(SQL).not.toMatch(/cron\.schedule/i)
})
