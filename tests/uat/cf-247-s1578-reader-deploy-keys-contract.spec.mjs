// Guards: CF-247 s1578 (DR-1, 3 Dec 2026): a reader container release keeps its keys unless rotation is asked for, so a job in flight is not stranded
// (a busy Durable Object kept the old callback key and was refused 401 after a rotating release), and Supabase secrets are not rewritten by a
// plain release (each write moves every edge function's version with no code change). When keys rotate, the Worker secret is written first.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const W = fs.readFileSync('.github/workflows/cloudflare-reader-deploy.yml', 'utf8')

test('keys rotate only when asked, and before the release', () => {
  expect(W).toContain('rotate_keys:')
  expect(W).toMatch(/rotate_keys:[\s\S]{0,200}default: "no"/)
  expect(W).toContain("if: ${{ inputs.rotate_keys == 'yes' }}")
  expect(W.indexOf('- name: Signing key to the Worker')).toBeLessThan(W.indexOf('- name: Deploy the isolated reader'))
  expect(W).not.toContain('{name:"READER_BURST_URL"')
})
