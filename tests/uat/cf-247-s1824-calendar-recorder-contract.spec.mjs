// Guards: CF-247 s1824 (COORD-20261208-448 item 2): the calendar approval recorder takes a period's start after a start word, skips orientation, enrolment, census and deadline dates (both lists reader rules), takes the first date of a range printed before the label, reads dd/mm/yyyy, and takes the year from the page or document title; a university's own calendar address is registered as a fact source only on its own host, logged.
// CF-247 s1824. supabase/migrations/20261213280400_cf247_s1824_calendar_recorder_ranges_titles_sources.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213280400_cf247_s1824_calendar_recorder_ranges_titles_sources.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('housekeeping and a guarded edit; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  expect(body).toContain("<> 'cca9371eb111809fa92ae66d4f7cfd67' then")
  expect(body).toContain("raise exception 's1824: anchor % not found exactly once', e.n;")
  for (const k of ['calendar_start_words', 'calendar_skip_words']) expect(body).toContain(`('intakes', '${k}',`)
})

test('start word, skip words, range before the label, dd/mm/yyyy, page title year; own-host registration', () => {
  expect(body).toContain("v_sw := case when v_rx_start is null then 0 else coalesce(regexp_instr(v_nq, v_rx_start, v_ppos), 0) end;")
  expect(body).toContain("substr(v_nq, v_prev_end, v_pos[v_k] - v_prev_end) !~ v_rx_skip")
  expect(body).toContain("then v_best := v_hits[v_k - 1];")
  expect(body).toContain("\\m(\\d{1,2})/(\\d{1,2})/(\\d{4})\\M")
  expect(body).toContain("v_heading := ev.ttl; v_year_basis := 'page_title';")
  expect(body).toContain("if not v_ok then raise exception 'INVALID_INPUT: % is not the provider''s own host', v_host using errcode = '22023'; end if;")
})
