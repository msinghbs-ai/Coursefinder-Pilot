// Guards: CF-247 s2009 Engine-FieldScopedFingerprint (Platform Admin approval by name, 17 Dec 2026 23:13; PC-V743-AU53-04/10): a bounded changed-key rule for D74 rows: a held refusal that the current proof now verifies is taken again by the four D74 batches (fees, English, English tests, intakes); a refusal that stays a refusal, a verified row and an unjudged row are unchanged; no build key is declared or re-judged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217181000_cf247_s2009_d74_verdict_changed.sql', 'utf8')
const CODE = MIG.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')

test('s2009: refusal to verified only', () => {
  expect(CODE).toContain("select p_reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and exists (")
  expect(CODE).toContain("and j.reason is not null and j.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES'))")
  expect(CODE).toContain('revoke all on function security.d74_row_verdict_changed_v1(uuid, text, integer, uuid, bigint, text) from public, anon, authenticated;')
})

test('s2009: guarded edits of the four batches, beside the retry branch, with read-back', () => {
  for (const [fn, h, f] of [['d74_fee_batch_v1', '9373d0cb5a0c8adc0c6aa219eb6400b7', "'fees'"], ['d74_english_batch_v1', 'c7c13fee663a989933e21973c9a06b83', "'english'"],
    ['d74_english_test_batch_v1', '052a75975dcdeaf85bcdbb891cdd45f7', "'english'"], ['d74_intake_batch_v1', '564284a512b0b33a8f17ef7e9a6b373d', "'intakes'"]]) {
    expect(CODE).toContain(`('security.${fn}(uuid,uuid,integer,integer)', '${h}',`)
    expect(CODE).toMatch(new RegExp(`d74_row_verdict_changed_v1\\(p_provider, ?${f}, ?p_year`))
  }
  expect(CODE).toContain("if n <> 1 then raise exception 's2009: anchor in % found % times', t.fn, n; end if;")
  expect(CODE).toContain("if n <> 4 then raise exception 's2009 read-back: % of 4 batches carry the changed-verdict branch', n; end if;")
  expect(CODE).not.toMatch(/d74_build_declare_v1|delete from|drop |cron\.schedule|\b\d{5,6}[A-Z]\b|https?:\/\//i)
})
