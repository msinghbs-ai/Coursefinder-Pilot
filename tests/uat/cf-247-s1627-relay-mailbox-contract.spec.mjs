// Guards: CF-247 s1627 (COORD-20261205-054 (5), the Platform Admin's request to end copying relays by hand): relays are kept in pipeline.chat_relays (message id unique, never overwritten), posted with security.relay_post_v1 and read with security.relay_inbox_v1, which returns each chat's unread relays (to it, to several chats, or ALL) oldest first and marks them read for that chat only; service role only, no catalogue effect
// CF-247 s1627. supabase/migrations/20261213078500_cf247_s1627_relay_mailbox.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213078500_cf247_s1627_relay_mailbox.sql', 'utf8')
const T = fs.readFileSync('tests/fixtures/s1627/relay-mailbox-tests.sql', 'utf8')

test('the mailbox tables: one row per message id; each recipient keeps its own read; service role only', () => {
  expect(M).toContain('msg_id text not null unique')
  expect(M).toContain('primary key (relay_id, reader_code)')
  for (const t of ['pipeline.chat_relays', 'pipeline.chat_relay_reads']) {
    expect(M).toContain(`alter table ${t} enable row level security;`)
    expect(M).toContain(`revoke all on ${t} from public, anon, authenticated;`)
  }
  expect(M).not.toMatch(/catalogue\./)
})

test('post never overwrites; inbox returns unread relays to the code, several codes or ALL, and marks them read for that code', () => {
  expect(M).toContain('on conflict (msg_id) do nothing')
  expect(M).toContain("'duplicate', true, 'same_body', r.body = p_body")
  expect(M).toContain("where lower(btrim(t)) in (lower(v_code), 'all')")
  expect(M).toContain('not exists (select 1 from pipeline.chat_relay_reads k where k.relay_id = r.id and k.reader_code = v_code)')
  expect(M).toContain('insert into pipeline.chat_relay_reads (relay_id, reader_code) select d.id, v_code from due d on conflict do nothing')
})

test('the executed cases cover posting, repeats, recipients and reads', () => {
  for (const n of ['post stores a relay', 'a repeated msg_id keeps the stored relay', 'inbox gives the relays to the code', 'a second read of the inbox is empty',
    'another recipient still has its own unread copy', 'missing sender refused', 'row level security on']) expect(T).toContain(n)
})
