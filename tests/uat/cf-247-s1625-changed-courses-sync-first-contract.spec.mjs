// Guards: CF-247 s1625 (COORD-20261205-024, Platform Admin 5 Dec 07:13): a course a pilot changes (pilot_write_v1 receipt, catalogue row or projection row; timestamps alone are not a change) is queued and its Website v2 and Zoho stored items are rebuilt first by the existing sync runs, Zoho only after the website, with lag logged per run and the rolling scan kept as the safety net; the stored-item read-back compares each stored item with a build made now
// CF-247 s1625. supabase/migrations/20261213077500_cf247_s1625_changed_courses_sync_first.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213077500_cf247_s1625_changed_courses_sync_first.sql', 'utf8')
const T = fs.readFileSync('tests/fixtures/s1625/sync-first-tests.sql', 'utf8')

test('live definitions are checked first; each replacement is found exactly once', () => {
  for (const h of ['f8095625ca8c09526900c78c73a21a91', 'ea89266fb8d0bccb6226b463b92aac4e', 'cd15a2cb4c5cdb72c19c7792d9db430f', 'a4dce41ec4fd06e5262fdc7eb3e851d0']) expect(M).toContain(`<> '${h}' then`)
  expect(M.match(/not found once'; end if;/g)).toHaveLength(4)
  // the migration itself drops and deletes nothing (function bodies run later: the queue removes its own served events)
  const top = M.replace(/(\$[A-Za-z_0-9]*\$)[\s\S]*?\1/g, '')
  expect(top).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('changes are queued by receipt, catalogue and projection; timestamps alone are not a change; the trigger never fails the write', () => {
  expect(M).toContain("(n.detail->>'contract' = 'pilot_write_v1' or n.action = 'pilot_write_v1') and n.detail->>'course_id' ~ '^[0-9a-f-]{36}$'")
  expect(M).toContain("(to_jsonb(n) - 'updated_at' - 'last_verified_at') is distinct from (to_jsonb(o) - 'updated_at' - 'last_verified_at')")
  expect(M).toContain("- 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv')")
  expect(M).toContain("raise warning 's1625 sync priority enqueue skipped (%): %', tg_table_name, sqlerrm;")
  for (const t of ['s1625_sync_priority_receipt', 's1625_sync_priority_catalogue', 's1625_sync_priority_projection_add', 's1625_sync_priority_projection_change', 's1625_sync_priority_projection_remove'])
    expect(M).toContain(`create trigger ${t} `)
})

test('the sync runs drain changed courses first; Zoho only after the website; the size is a setting', () => {
  expect(M).toContain("v_pri := security.sync_priority_drain_v1('website', least(v_left, security.pipeline_num_v1('batch.sync_priority', 200)::int));")
  expect(M).toContain("v_pri := security.sync_priority_drain_v1('zoho', least(v_left, security.pipeline_num_v1('batch.sync_priority', 200)::int));")
  expect(M).toContain("v_cap := case when p_consumer = 'zoho' then (select c.last_id from pipeline.sync_priority_cursors c where c.consumer = 'website' and c.lane = v_lane) end;")
  expect(M).toContain("if security.pipeline_num_v1('sync.priority_on', 1) < 1")
  expect(M).toContain('insert into pipeline.sync_priority_runs (consumer, courses, events, lag_max_s, lag_p50_s, waiting, oldest_wait_s)')
})

test('the stored-item read-back compares with a build made now, Zoho from the live website item', () => {
  expect(M).toContain("then security.zoho_v2_course_extra_v1(api.website_v2_course_item(c, null, null), c) end;")
  expect(M).toContain("when w.hash = hw then 'showing' else 'stale' end;")
  expect(M).toContain("when z.hash = hz then 'showing' else 'stale' end;")
})

test('the executed cases cover queueing, order, drains and read-back', () => {
  for (const n of ['receipt queues its course', 'timestamp-only catalogue update queues nothing', 'catalogue change queues lane 1', 'projection timestamp or identical value queues nothing',
    'Zoho serves nothing the website has not rebuilt', 'website drain rebuilds queued courses', 'Zoho drain follows the website', '120535D stored items equal the live build',
    'website-sync-check drains first', 'zoho-sync-check drains first', 'empty queue: nothing rebuilt', 'read-back after draining']) expect(T).toContain(n)
})
