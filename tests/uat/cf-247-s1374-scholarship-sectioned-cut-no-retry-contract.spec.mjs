// Guards: Agent Operating Model (no unchanged retries; a paid answer is not asked again with the same input) and S2-Scholarship rule 2, s1371 follow-up (S2-Build): a cut two-part scholarship read (sectioned-v1, part A or B) is closed at once instead of being queued again
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261201173700_cf247_s1374_scholarship_sectioned_cut_no_retry.sql', 'utf8')

test('s1374: a cut part of a two-part read closes the item; other errors keep their retries', () => {
  expect(sql).toContain("'public.svc_scholarship_ai_record(bigint,jsonb,jsonb,text,numeric,integer,integer,numeric,text,text,text,text,jsonb,boolean)'")
  expect(sql).toContain("set state = case when p_error is null or attempts >= 3 or coalesce(p_error, '') like 'recovery part _: held_partial: output_truncated%' then 'done' else 'queued' end")
  expect(sql).toContain("done_at = case when p_error is null or attempts >= 3 or coalesce(p_error, '') like 'recovery part _: held_partial: output_truncated%' then now() end")
})

test('s1374: anchored, idempotent, guarded; no table, job, setting or data change', () => {
  expect(sql).toContain('found % times')
  expect(sql).toContain('already applied')
  expect(sql).toContain('security.consumer_api_check_v1()')
  expect(sql).toContain('manual locks changed')
  expect(sql).toContain('active job count changed')
  expect(sql).toMatch(/^-- Replaces: /m)
  expect(sql).toMatch(/^-- Retires: nothing\./m)
  expect(sql).not.toMatch(/create table|alter table|cron\.schedule|platform_toolset_settings|insert into/i)
  expect(sql).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
