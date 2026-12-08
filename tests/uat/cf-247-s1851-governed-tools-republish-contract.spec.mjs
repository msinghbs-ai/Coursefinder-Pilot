// Guards: CF-247 s1851 (FBC-20261208-051 item 4): every governed tool that changes catalogue fee or link rows (fee re-verify, fee year relabel and its reverse, short-course correction, official link admission) republishes the courses it changed in the same call, by guarded edits.
// CF-247 s1851. supabase/migrations/20261213292800_cf247_s1851_governed_tools_republish.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213292800_cf247_s1851_governed_tools_republish.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')

test('guarded edits of five tools; nothing dropped or deleted', () => {
  expect(M).toMatch(/^-- Replaces: nothing\./m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).not.toMatch(/^\s*(drop|truncate)\b/im)
  expect(body).not.toMatch(/\bdelete from\b/i)
  for (const m of ['5f0274c35cd45e3c3ab568e51e665195', '14ab00cea7628be93c350a8e91365034', '43f53f953dc1f78dfc17dcb5444e03b1', '6aecd4eb12d90bda72c995516807b7ec', 'a28522cee6e7854369a3fd1c349e15e0']) expect(body).toContain(`'${m}'`)
  expect((body.match(/security\.gdam_publish_v1\(/g) || []).length).toBe(5)
})
