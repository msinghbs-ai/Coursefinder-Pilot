// Guards: CF-247 s1489 (Platform Admin decision 2 Dec 2026 20:25 AEDT, "Raise all six to 19"; prompt 20:13 reason 3, E13 row limit): entry.max_rows_by_provider raises exactly AUT, ANU, UNSW, MIT, Adelaide and Deakin to 19, keeps RMIT and Monash at 19 and EIT and Ara at 7, guarded by the value it was written against; nothing is re-read or admitted and the admission bar is untouched
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261212053000_cf247_s1489_aer_row_limits_six_universities.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('exactly the six are raised; EIT and Ara stay at 7; guarded by the live value', () => {
  const v = JSON.parse(code.match(/set value = '(\[.*?\])'::jsonb/)[1])
  const lim = Object.fromEntries(v.map((e) => e.split('=')))
  for (const id of ['39301fa8-bff2-4389-bbcd-32d8415fae04', 'e47a940d-186f-4a17-bb22-2b794b73248c', '22657140-1cb0-4fa7-91df-90518ea8b35b', 'becd7287-5ede-4a62-800e-b2cd15d62c33', 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0', 'c5c5d225-3d4c-4e41-8275-78eddd261073', '8e1adb6c-e069-43db-9584-bd054255e702', '543b87b8-f0dd-4bc7-80d6-76252cfaabec']) expect(lim[id]).toBe('19')
  expect(lim['ea5a3fa6-31f4-4553-9cfd-6bff49c36a6b']).toBe('7')
  expect(lim['87576ec2-c4b0-4a00-ab94-64422c77d545']).toBe('7')
  expect(v).toHaveLength(10)
  expect(code).toContain("<> 'a4cce093b455b0fe8c9ce25080318171' then")
  expect(code).toContain("Platform Admin decision 2 Dec 2026 20:25 AEDT (CF-247 s1489)")
})

test('nothing else: no re-read, no admission, no gate change; locks, cron and admitted rows asserted unchanged', () => {
  expect(code).not.toMatch(/insert into|delete from|course_entry_requirements set|enrich_entry_record_v1\(|create or replace function/i)
  expect(code).toContain("raise exception 'post-check: locks, cron or admitted rows changed'")
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})
