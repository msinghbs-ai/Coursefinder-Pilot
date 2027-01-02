// Guards: ReaderGap-Queue (Platform Admin 1 Jan 2027 20:14; COORD-S1 releases 693 and 695; READER-GAP-QUEUE-V743): the list of missing readers is read live for every public institution and field, never typed; "on" alone is never "works"; it reads only
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const SQL = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2390_reader_gap_queue.sql')), 'utf8')
const flat = SQL.replace(/--[^\n]*/g, '').replace(/\s+/g, ' ')

test('eleven fields, nine states and four queues of the design; each open state has a cause and a next step', () => {
  for (const f of ['link', 'fee', 'start', 'closing_date', 'english', 'entry_text', 'country_marks', 'description', 'delivery', 'campus', 'awards']) expect(flat).toMatch(new RegExp(`\\('${f}', \\d+, '(general|module|starts|rule)'`))
  for (const s of ['works', 'not_tied', 'waits_for_review', 'draft', 'no_setting', 'no_page', 'engine_gap', 'not_published', 'blocked']) expect(flat).toContain(`'${s}'`)
})

test('works needs the confirmed reader and a reading since, never the switch alone', () => {
  expect(flat).toContain("when c.read_at is not null and ((c.kind in ('module', 'starts') and c.av is not null and c.tied)"); // this field's own reading, never another's
  expect(flat).not.toMatch(/read_since|read_fields/);
  expect(flat).toContain("the platform keeps no proof of a reading of this field");
  expect(flat).toContain("q.saved_at >= b.confirmed_at and coalesce((q.result->>'passed')::boolean, false)")
  expect(flat).toContain('j.finished_at >= b.confirmed_at')
  expect(flat).toContain("g.gap_kind = 'reader_cell' and g.state = 'approved'") // never 'open': the pilot starter takes every open row
})

test('no country, institution or year is named; types and hours are settings; a country without types is counted by its courses', () => {
  expect(flat).not.toMatch(/'(AU|NZ|CA)'|\b20(26|27|28)\b/)
  expect(flat).toContain("security.toolset_setting('pipeline', 'reader_gap.institution_types')")
  expect(flat).toContain("security.pipeline_num_v1('reader_gap.stale_hours', 24)")
  expect(flat).toContain('p.provider_type_id is null and not exists (select 1 from typed y where y.country_id = p.country_id)')
})

test('reads only; the Admin from rank 3, the service by its own key, nobody else', () => {
  expect(flat.match(/create function [^$]*?stable/g)).toHaveLength(4)
  expect(flat).not.toMatch(/\b(update [a-z]+\.|delete from|drop |truncate|cron\.|create table)/i)
  expect(flat.match(/insert into [a-z_.]+/g)).toEqual(['insert into pipeline.platform_toolset_settings', 'insert into pipeline.component_register'])
  expect(flat).toContain('coalesce(security.current_role_rank(), 0) < 3')
  expect(flat.match(/grant execute/g)).toHaveLength(2)
})
