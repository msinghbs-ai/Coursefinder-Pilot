// Guards: CF-247 PR-B B3 (COORD-20261209-020 and -023; PR-B approved by name 9 Dec 2026 17:45) and Rule 0 item 5: the wording that ties one score to a list of bands, and the connectors of that list, are reader rules in both named-block readers; no row reads no band list.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const all = fs.readFileSync('supabase/migrations/20261214020200_cf247_prb_b3_english_band_groups.sql', 'utf8')
const m = all.slice(0, all.indexOf('-- PR-B B7 (in this file'))  // the B3 change; the B7 edits that follow it are guarded by cf-247-prb-b7

test('both readers read their band-group rule and the shared connectors, and become STABLE', () => {
  expect(m).toContain("security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null)")
  expect(m).toContain("security.reader_rule_v1(null, 'english', 'test_band_group_patterns', null)")
  expect((m.match(/security\.reader_rule_v1\(null, 'english', 'band_list_connectors', null\), 'alternation'\)/g) || []).length).toBe(2)
  expect((m.match(/\$n\$ STABLE\n\$n\$/g) || []).length).toBe(2)
  expect(m).toContain("'8738f9e57a24b4400952215247172352'")
  expect(m).toContain("'acfef18bce4b1092f0d3205880f01b62'")
})

test('the band-list match is built from the rules; the written-in wording is only the text being replaced', () => {
  expect(m).toContain("replace(g, '{n}', b) || '(' || cnc || '(?:' || conn || cnc || ')+)'")
  expect(m).toContain("replace(g, '{n}', n) || '(' || cnc || '(?:' || conn || cnc || ')+)'")
  expect(m).toContain('where conn is not null loop')
  const news = m.split('$n$').filter((_, i) => i % 2 === 1).join('\n')
  expect(news).not.toMatch(/each\\s\+of\\s\+the|\(\?:two\|three\|four\)/)
})
