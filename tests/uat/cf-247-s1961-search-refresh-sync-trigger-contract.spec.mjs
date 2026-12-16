// Guards: CF-247 s1961 search refresh unblocked (15 Dec 2026): the course_documents UPDATE comparison in security.sync_priority_enqueue_v1 groups old and new rows by course, as s1960 did for catalogue.courses; same rows enqueued; nothing else changes.
// supabase/migrations/20261217170200_cf247_s1961_search_refresh_sync_trigger.sql. Behaviour is shown on the disposable local copy and the rolled-back live rehearsal (admin evidence s1961).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217170200_cf247_s1961_search_refresh_sync_trigger.sql', 'utf8')

test('guarded, single text edit of the reviewed s1960 body; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: /m)
  expect(M).toMatch(/^-- Retires: /m)
  expect(M).toContain("if v is distinct from '662e3f049ec2f0d8bf45dde38360e9f0' then raise exception")
  expect(M).toContain("raise exception 's1961: course_documents branch found % times, expected once'")
  expect(M).toContain("raise exception 's1961 read-back: a pair join remains'")
  expect(M).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(M).not.toMatch(/delete\s+from/i)
})

test('the course_documents branch groups by course and keeps the same exclusions', () => {
  expect(M).toContain("having count(*) = 2 and min(u.h) <> max(u.h);$n$;")
  expect(M).toContain("md5((to_jsonb(n) - 'updated_at' - 'generated_at' - 'source_updated_at' - 'catalogue_generation' - 'search_tsv')::text) h from new_rows n")
})
