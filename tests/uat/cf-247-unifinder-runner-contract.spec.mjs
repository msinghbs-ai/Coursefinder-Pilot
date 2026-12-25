// Guards: CF-247 PR I "UniFinder runner in the reader container" (approved by name by the Platform Admin 10 Dec 2026 15:27 AEDT, COORD-20261210-1530-APPROVED-UFR; answers S2-20261210-1705-BUILD; sample rules 15:29): the runner authors from stored own-site page texts only, through the gateway's pinned model with a governed prompt checked by its SHA-256, data collection denied and page text fenced, under per-call, per-university and daily caps; it saves at most a draft mapping (rules inside the draft's own rules block), never writes catalogue values, admits rows, calls D74 or decides a calendar; samples follow the Platform Admin's rules; no model, prompt or catalogue value in code.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261214180000_cf247_unifinder_runner.sql', 'utf8')
const gw = fs.readFileSync('cloudflare/model-gateway/src/unifinder.ts', 'utf8')
const gwi = fs.readFileSync('cloudflare/model-gateway/src/index.ts', 'utf8')
const rb = fs.readFileSync('cloudflare/reader-burst/src/unifinder.ts', 'utf8')
const rbi = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')

test('gateway lane: pinned model only, prompt by SHA-256, no fallback, deny and zdr, fenced page text, reservation and settle', () => {
  expect(gwi).toContain('if (req.method === "POST" && u.pathname === "/v1/unifinder-author") return authorUnifinder(')
  expect(gw).toContain('if (input.model !== laneModels(env)[0]) return { refused: "MODEL_NOT_ALLOWED" }')  // release 229 §2: the route's first model (s2195)
  expect(gw).toContain('if ((await sha256Hex(input.prompt)) !== input.prompt_sha256) return { refused: "PROMPT_NOT_ALLOWED" }')
  expect(gw).toContain('if ("models" in input) return { refused: "FALLBACK_NOT_ALLOWED" }')
  expect(gw).toContain('provider: { data_collection: "deny", zdr: true, require_parameters: true, allow_fallbacks: false }')
  expect(gw).toContain('fenceSourceText(stripHiddenContent(p.text))')
  expect(gw).toContain('send("pilot-reserve", { usd: quote.max_cost_usd, daily: Number(env.DAILY_CAP_USD) })')
  expect(gw).toContain('if (hasBill) await send("pilot-settle", { usd: cost })')
  expect(gw).not.toMatch(/qwen|claude|gpt-|openai\//i)  // no model in code
  // release 215 §6 (fix inside PR I): each refusal names its own check; the upstream status as a number, never the provider's message text
  expect(gw).toContain('if (!refusals.length) return json({ error: "UNIFINDER_UPSTREAM_HTTP_" + upstream.status, upstream_status: upstream.status,')
  expect(gw).toContain('if (data?.model !== model) return json({ error: "UNIFINDER_MODEL_UNVERIFIED", ...billed }, 502)')
  expect(gw).toContain('return json({ error: "UNIFINDER_BILL_MISSING" }, 502)')
  expect(gw).toContain('if (cost > quote.max_cost_usd) return json({ error: "UNIFINDER_BILL_ABOVE_QUOTE", cost }, 502)')
  expect(gw).not.toContain('UNIFINDER_MODEL_OR_BILL_UNVERIFIED')
  expect(gw).not.toMatch(/error\?\.message|data\.error\.message/)
})

test('reader route: stored texts and lane from the signed settings, over the service binding only', () => {
  expect(rbi).toContain('if (m.route === "unifinder_v1") {')
  expect(rbi).toContain('authorItem(m.settings?.unifinder, m.settings?.unifinder_by_evidence?.[it.evidence_id]')
  expect(rb).toContain('if (item.refused) return { ok: false, reason: String(item.refused).slice(0, 80) };')
  expect(rb).not.toMatch(/fetch\(\s*["'`]https:/)
})

test('database: governed prompt, caps, sample rules, drafts only, nothing live, guarded edits', () => {
  expect(m).toContain('APPROVED BY NAME: Platform Admin, 10 Dec 2026 15:27 AEDT (RULE 0)')
  expect(m).toContain('create table if not exists pipeline.unifinder_prompts (')
  expect(m).toContain("comment on table pipeline.unifinder_prompts is 'CF-247 PR I")
  expect(m).toContain("comment on table pipeline.unifinder_runs is 'CF-247 PR I")
  expect(m).not.toMatch(/prompt_templates/)  // s553: the registry stays shadow only
  expect(m).toContain("if p.version is null then return jsonb_build_object('refused', 'UNIFINDER_PROMPT_NOT_SET'); end if;")
  expect(m).toContain("return jsonb_build_object('refused', 'ROUTE_NOT_ENABLED');")
  expect(m).toContain("if v_spent >= v_cap then return jsonb_build_object('refused', 'UNIFINDER_DAILY_CAP'")
  for (const k of ['unifinder.universities_per_run', 'unifinder.calls_per_university', 'unifinder.daily_cap_usd', 'unifinder.cap_usd_per_call', 'unifinder.retry_hours', 'unifinder.page_chars', 'unifinder.sample_pages', 'unifinder.max_tokens'])
    expect(m).toContain(`('pipeline', '${k}',`)
  // sample rules: exceptions, failed pages, stratified, make-up; also on qualify_v2 sample_only
  expect(m).toContain("x.reason_code = 'not_offered')) then 'not_offered'")
  expect(m).toContain("then 'absent_on_page'")
  expect(m).toContain("when src.evidence_id = any (coalesce(p_failed, '{}'::uuid[])) then 'failed_before'")
  expect(m).toContain("row_number() over (partition by ok.stratum order by md5(ok.evidence_id::text)) rn")
  expect(m).toContain("security.field_sample_pick_v1(p_provider, array[''fees'', ''intakes'']")
  expect(m).toContain("''sample_make_up''")
  // drafts only; rules inside the draft; calendars proposed only; no catalogue write, no D74, no live rule write
  expect(m).toContain("v_save := security.uni_adapter_mapping_save_v1(r.provider_id, v_new, 'draft',")
  expect(m).toContain("v_new := jsonb_set(v_new, array['rules', k.field], coalesce(v_new->'rules'->k.field, '{}'::jsonb) || k.v, true);")
  expect(m).toContain("values ('unifinder', 'calendar_proposal',")
  const body = m.replace(/comment on [\s\S]*?;\n/g, '')
  expect(body).not.toMatch(/insert into catalogue\.|update catalogue\.|reader_rule_set_v1\(|calendar_decision_record_v1\(|security\.d74_[a-z_]+\(/)
  expect(m).toContain("if v_text is null or not security.gdam_printed_v1(v_text, p->>'quote') then")
  // G1: a catalogued rollup target, no cron job
  expect(m).toContain("insert into pipeline.rollup_targets(target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, note, max_age)")
  expect(m).toContain("insert into pipeline.automation_catalogue(jobname, area, sort, label, description, control_rank, batch_editable)")
  expect(m).not.toMatch(/cron\.schedule\(/)
  for (const md5 of ['c34765c3efd810be75c9ee2a9d933a75', '926ef86239246e4b6d7d8ba1e7acb2c0', '15215a0f0c645858b90698f912f32770', '9788ed5d68c915c7c7a98160181d5207']) expect(m).toContain(`'md5', '${md5}'`)
  expect(m).toMatch(/^-- Retires: nothing$/m)
  expect(m).not.toMatch(/https?:\/\/|\b\d{6}[A-Z]\b/)
})
