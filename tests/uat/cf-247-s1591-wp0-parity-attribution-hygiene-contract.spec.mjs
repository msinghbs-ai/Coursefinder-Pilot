// Guards: CF-247 s1591 (overnight brief WP0, 3-4 Dec 2026): a migration applied live first is added byte for byte and passes pre-flight and the dry run as
// parity (never re-run); a crawl opened by a pilot chat keeps its tag (fi, aer, desc, s1); no adapter lists fee, intakes or host pages after D22.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const D24 = fs.readFileSync('supabase/migrations/20261213055000_cf247_d24_ondemand_discovery_crawl.sql')
const M = fs.readFileSync('supabase/migrations/20261213057000_cf247_s1591_wp0_crawl_chat_adapter_hygiene.sql', 'utf8')
const PRE = fs.readFileSync('scripts/ci/migration-preflight.mjs', 'utf8')
const DRY = fs.readFileSync('scripts/ci/dry-run-migration.sh', 'utf8')

test('D24 parity file equals the live history byte for byte; pre-flight and dry run accept parity', () => {
  expect(crypto.createHash('md5').update(D24).digest('hex')).toBe('14e9776fe621099e6bb718ffa1ae0870')
  expect(PRE).toContain("if (md5 === appliedMd5.get(v)) { parity.push(f); continue }")
  expect(DRY).toContain('repository parity, nothing to rehearse')
  expect(fs.readFileSync('.github/workflows/db-migration-dry-run.yml', 'utf8')).toContain('--applied "$applied"')
})

test('crawl attribution keeps the chat tag; adapters are cleaned with a record', () => {
  expect(M).toContain("add column if not exists chat text check (chat in ('fi', 'aer', 'desc', 's1'))")
  expect(M).toContain("case when p_via in ('claude_session', 'admin_screen', 'fi', 'aer', 'desc', 's1') then p_via else 'claude_session' end")
  expect(M).toContain("'d22_admit_fields_hygiene'")
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
