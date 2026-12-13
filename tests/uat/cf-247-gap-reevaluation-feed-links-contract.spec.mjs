// Guards: CF-247 PR G "Gap re-evaluation and feed-proven links" (E-3; approved by name by the Platform Admin 10 Dec 2026 15:28 AEDT, COORD-20261210-1530-APPROVED-E1E3): (a) given-up brain items are requeued when their cause (mapping, calendar, reader rules, confirmed build) changes after they gave up, and solved gaps are closed, each with a receipt and through the existing playbooks, counting attempts from the latest requeue; (b) Mandate M2: a course's official link is admitted from any own-site stored copy, including the university's own data feed, whose page text proves exactly one course by its CRICOS code; a data copy needs the university's own rule; no catalogue value in code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261214160000_cf247_gap_reevaluation_feed_links.sql', 'utf8')

test('approved by name; guarded in-place edits; housekeeping; no catalogue value; nothing dropped', () => {
  expect(m).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 15:28 AEDT (RULE 0)')
  for (const md5 of ['feb43c7f6329de4e187e4fb74e4f73c3', 'f728514620f9648caf36042fb9c6bf71', 'ccc28ca3c2b1c3dad14ff961db4a1121']) expect(m).toContain(`'md5', '${md5}'`)
  expect(m).toContain("if v_n <> 1 then raise exception 'PR G: an edit of % is found % times, not once'")
  expect(m).toMatch(/^-- Replaces: security\.brain_tick_v1, security\.brain_governed_classes_v1, security\.official_link_admit_v1/m)
  expect(m).toMatch(/^-- Retires: nothing$/m)
  expect(m).toContain('comment on table pipeline.feed_link_scan_state is')
  expect(m).not.toMatch(/\b(drop|delete|truncate)\s+(table|function|from|index)\b/i)
  expect(m).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b|latrobe/i)
})

test('(a) re-evaluation: cause change requeues with a receipt; solved gaps close; attempts count from the latest requeue', () => {
  expect(m).toContain('create or replace function security.gap_cause_changed_at_v1(p_provider uuid, p_module text)')
  expect(m).toContain("(select max(b.confirmed_at) from pipeline.reader_build_confirmations b where b.superseded_at is null)")
  expect(m).toContain("from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider")
  expect(m).toContain("(r.field = p_module or r.field = 'all' or (p_module = 'entry' and r.field = 'aer'))")
  expect(m).toContain("if v_changed is not null and v_changed > greatest(coalesce(g.finished_at, '-infinity'::timestamptz), security.brain_requeued_at_v1(g.id)) then")
  expect(m).toContain("update pipeline.brain_gap_progress set state = 'queued', next_at = now(), finished_at = null where gap_id = g.id and state = 'exception';")
  expect(m).toContain("values ('gap_reevaluate', g.id::text, 'requeue', jsonb_build_object('gap_id', g.id, 'outcome', 'requeued'")
  expect(m).toContain("update pipeline.gap_register set state = 'closed', last_seen = now() where id = g.id and state = 'open';")
  expect(m).toContain("where r.state = 'open' and p.state = 'solved'")
  expect(m).toContain("perform security.gap_reevaluate_v1(security.pipeline_num_v1(''brain.reevaluate_batch'',50)::integer);")
  expect(m).toContain("next_attempt-security.brain_attempts_before_requeue_v1(work.gap_id,work.position)>=work.max_attempts")
  expect(m).toContain("step_attempt-security.brain_attempts_before_requeue_v1(item.gap_id,item.position)<item.max_attempts")
  expect(m).toContain("else greatest(item.opened_at,security.brain_requeued_at_v1(item.gap_id)) end)")
  expect(m).toContain("and e.at>security.brain_requeued_at_v1(a.gap_id))")
})

test('(b) feed-proven links: one CRICOS code, one active course, own host, not domestic, data copy needs the university rule', () => {
  const f = m.slice(m.indexOf('create or replace function security.feed_link_admit_v1'), m.indexOf('comment on function security.feed_link_admit_v1'))
  expect(f).toContain('where cardinality(cp.codes) = 1 and cp.provider_id is not null')
  expect(f).toContain('having count(distinct cr.course_id) = 1) course_id')
  expect(f).toContain("security.provider_page_host_v1(cp.provider_id, cp.source_url) = 'own'")
  expect(f).toContain('not security.d74_domestic_course_url_v2(cp.provider_id, cp.source_url)')
  expect(f).toContain("security.reader_rule_v1(c.provider_id, 'all', 'feed_page_template', null)")
  expect(f).toContain("if v_url is null then v_gap := v_gap + 1; continue; end if;")
  expect(f).toContain("'basis', 'feed_cricos_code'")
  expect(f).toContain("'contract', 'pilot_write_v1'")
  expect(f).toContain("where r.route = 'page_text_v1' and r.recorded_at > coalesce(v_mark, '-infinity'::timestamptz) order by r.recorded_at limit v_scan) z;")
  expect(f).toContain("and r.recorded_at <= v_next")
  expect(m).toContain("''feed'', security.feed_link_admit_v1(null)")
  expect(m).toContain("('all', 'feed_page_template', 'Links: course page made from a data copy''s address'")
})
