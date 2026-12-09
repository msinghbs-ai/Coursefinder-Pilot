// Guards: CF-247 s1780 (next-wave plan v1.0 W3-3, U-4, COORD-20261207-313; s930; G2): the signed Layer 4 read groups every waiting item by cause, never cut by a limit, with age alerts from settings, the evidence of the oldest items and a batch preview that follows the governed batch decision's own rules; the new Admin Layer 4 inbox reads it and decides a cause only through the registered control.
// CF-247 s1780. supabase/migrations/20261213191000_cf247_s1780_layer4_causes_read.sql
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const M = fs.readFileSync('supabase/migrations/20261213191000_cf247_s1780_layer4_causes_read.sql', 'utf8')
const body = M.replace(/^--.*$/gm, '')
const screens = fs.readFileSync('admin/src/lib/screens.js', 'utf8')
const screen = fs.readFileSync('admin/src/screens/Layer4.jsx', 'utf8')

test('signed Curator or higher; signed-in users may execute, anon may not; read only; nothing dropped or deleted', () => {
  expect(body).toContain('if v_actor is null or v_rank < 3 then')
  expect(body).toContain("raise exception 'Signed Curator or higher required' using errcode = '42501';")
  expect(body).toContain('stable security definer')
  expect(body).toContain("set search_path to ''")
  expect(body).toContain('revoke all on function public.admin_layer4_causes_v1() from public, anon;')
  expect(body).toContain('grant execute on function public.admin_layer4_causes_v1() to authenticated;')
  expect(body).not.toMatch(/\b(insert into|update|delete from) pipeline\.layer4_/)
  expect(body).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(M).toMatch(/^-- Replaces: nothing/m)
  expect(M).toMatch(/^-- Retires: nothing\./m)
  expect(body).toContain("('function', 'public.admin_layer4_causes_v1', 'Operations', 'Layer 4',")
})

test('ages, examples and the batch size come from settings with a label, range, unit and used_by (G2)', () => {
  for (const key of ['layer4.age_warn_days', 'layer4.cause_samples']) {
    expect(body).toMatch(new RegExp(`\\('pipeline','${key.replace('.', '\\.')}','[^']+',\\s*\\n\\s*'[^']+(?:''[^']*)*',\\s*\\n\\s*'number','\\d+',\\d+,\\d+,'(days|items)',\\d+,'Layer 4','public\\.admin_layer4_causes_v1`))
  }
  expect(body).toContain("v_warn := security.pipeline_num_v1('layer4.age_warn_days', 3);")
  expect(body).toContain("v_late := security.pipeline_num_v1('layer4.target_days', 7);")
  expect(body).toContain("v_samples := greatest(1, security.pipeline_num_v1('layer4.cause_samples', 3)::integer);")
  expect(body).toContain("v_batch := greatest(2, security.pipeline_num_v1('layer4.group_decide_max', 50)::integer);")
  expect(body).toContain("where toolset_key = 'pipeline' and key in ('layer4.target_days', 'layer4.group_decide_max')")
  // the only time written into the read is the claim lease, marked as a fixed technical value
  expect(body.match(/interval '[^']+'/g)).toEqual(["interval '30 minutes'"])
  expect(body).toMatch(/interval '30 minutes'\) as claimed_other -- fixed: claim lease/)
})

test('every waiting item is grouped by cause; counts are full counts; only ordered example and batch lists are bounded (s930)', () => {
  expect(body).toContain("where r.status = 'pending'")
  expect(body).toContain("md5(i.entity_type || '|' || i.field_code || '|' || regexp_replace(i.reason, '[0-9]+', 'N', 'g')) as cause_key")
  expect(body).toContain('group by k.cause_key, k.entity_type, k.field_code')
  expect(body).not.toMatch(/having/i)
  const limits = body.match(/order by [^)]*?limit \w+/g)
  expect(limits).toEqual(['order by k2.created_at, k2.id limit v_samples', 'order by k3.created_at, k3.id limit v_batch'])
  expect(body.match(/\blimit\b/g)).toHaveLength(2)
  expect(body).toContain("'alert', case when c.late > 0 then 'late' when c.due_soon > 0 then 'due_soon' else 'none' end")
  expect(body).toContain('order by c.late desc, c.waiting desc, c.oldest desc, c.cause_key')
})

test('examples carry their evidence: proposed and current value, quote, stored page, capture time and sha256', () => {
  for (const key of ["'proposed', pv.shown", "'current', cv.shown", "'quote', coalesce(s.layer2_state ->> 'quote', s.layer3_state ->> 'quote')",
    "'page_url', coalesce(e.source_url, s.layer2_state ->> 'page')", "'captured_at', e.captured_at", "'content_hash', e.content_hash"]) expect(body).toContain(key)
  expect(body).toContain('left join pipeline.evidence_artifacts e on e.id = s.evidence_id')
  // values travel in short form so the read stays light on a phone: a fee, a page, a plain value or a row count, else the field names
  expect(body.match(/cross join lateral \(/g)).toHaveLength(2)
  expect(body).toContain("else jsonb_build_object('fields', (select jsonb_agg(f order by f) from jsonb_object_keys(x.v) f)) end as shown")
})

test('the batch preview follows layer4_batch_decide_v1: operator role, descriptions and entry items one at a time, approve only for course facts', () => {
  expect(body).toContain("'can_decide', v_rank >= 4")
  expect(body).toContain("'allowed', v_rank >= 4 and c.field_code <> 'provider_description' and not (c.field_code = any (v_aer)) and c.free >= 2")
  expect(body).toContain('v_aer := coalesce(security.aer_review_kinds_v1(), \'{}\'::text[]);')
  expect(body).toContain("then jsonb_build_array('approve', 'reject', 'request_more_evidence', 'return_layer2')")
  expect(body).toContain("else jsonb_build_array('reject', 'request_more_evidence', 'return_layer2') end")
  expect(body).toContain('where k3.cause_key = c.cause_key and not k3.claimed_other')
})

test('the new Admin Layer 4 inbox reads it and decides only through the registered control', async () => {
  expect(screens).toContain("S('Configuration', 'layer4', 'Layer 4 inbox', '/layer4', CURATOR, 'built', ['admin_layer4_causes_v1'], null,")
  const { controlById } = await import('../../admin/src/lib/controls.js')
  const control = controlById('layer4.batch.decide')
  expect(control).toMatchObject({ screen: 'layer4', drives: { kind: 'function', name: 'public.layer4_batch_decide_v1' },
    via: { rpc: 'layer4_batch_decide_v1' }, formalisedBy: 's1780', minRank: 4 })
  expect(screen).toContain('data-control="layer4.batch.decide"')
  expect(screen).toContain("controlVisible('layer4.batch.decide', access, controls.state)")
  expect(screen).toContain('p_item_ids: ids, p_action: choice, p_reason: reason.trim(), p_confirmation: confirmation.trim(),')
  const view = await import('../../admin/src/lib/layer4View.js')
  expect(view.confirmationFor('approve', 12)).toBe('APPROVE 12')
  expect(view.confirmationFor('return_layer2', 3)).toBe('RETURN_LAYER2 3')
  expect(view.valueText({ amount: 20880, currency_code: 'CAD', basis: 'annual', fee_year: 2026 })).toBe('CAD 20,880 · Annual · 2026')
  expect(view.valueText({ url: 'https://example.edu/course' })).toBe('https://example.edu/course')
  expect(view.valueText(null)).toBe('—')
  expect(view.valueText({})).toBe('—')
  expect(view.valueText({ rows: 'x'.repeat(400) })).toHaveLength(160)
  expect(view.valueText({ rows: 3 })).toBe('3 rows')
  expect(view.valueText({ fields: ['active_rows', 'sample'] })).toBe('Fields: Active rows, Sample')
  expect(view.causeMatches({ field_code: 'duration', reason: 'More than one duration', samples: [{ provider: 'Murdoch University' }] }, 'murdoch')).toBe(true)
})
