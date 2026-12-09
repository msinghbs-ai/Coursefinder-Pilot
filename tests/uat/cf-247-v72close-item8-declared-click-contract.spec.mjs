// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 8: a mapping page_view may declare Firecrawl steps (click a selector, wait, scroll; nothing typed, pressed or submitted, so no sign-in or challenge is passed), checked by security.page_view_actions_check_v1 (sizes are settings) and the mapping check, carried by security.ondemand_page_capture_v3 to the ondemand-crawl edge function and sent with one Firecrawl scrape after robots.txt; the selectors are configuration.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const M = fs.readFileSync('supabase/migrations/20261214110500_cf247_v72close_declared_view_recapture.sql', 'utf8')
const IDX = fs.readFileSync('supabase/functions/ondemand-crawl/index.ts', 'utf8')

test('the database checks the steps (settings bound them) and the mapping check refuses a step that may not be sent', () => {
  expect(M).toContain("v_max int := security.pipeline_num_v1('ondemand.view_actions_max', 8)::int;")
  expect(M).toContain("v_wait int := security.pipeline_num_v1('ondemand.view_action_wait_max_ms', 10000)::int;")
  expect(M).toContain("return 'page_view.actions: only click, wait and scroll steps (nothing is typed, pressed or submitted)';")
  expect(M).toContain("  if p->'page_view' ? 'actions' and security.page_view_actions_check_v1(p->'page_view'->'actions') is not null then")
  expect(M).toContain(`or security.page_view_actions_check_v1('[{"type": "write", "text": "x"}]'::jsonb) is null`)
  // v3 carries the steps for this call only, reads through Firecrawl, never with a cookie or for an original file
  expect(M).toContain("  perform set_config('cf.capture_actions', p_actions::text, true);")
  expect(M).toContain("    v_res := security.ondemand_page_capture_v2(p_provider, p_url, p_reason, p_via, 'firecrawl', null);")
  expect(M).toContain("|| case when nullif(current_setting('cf.capture_actions', true), '') is not null then jsonb_build_object('actions', current_setting('cf.capture_actions', true)::jsonb) else '{}'::jsonb end);")
  expect(M).toContain('update pipeline.ondemand_crawls set page_actions = p_actions where id = (v_res->>\'crawl_id\')::uuid;')
})

test('the edge function checks the steps again and sends them with one Firecrawl scrape, robots.txt first', async () => {
  const { pageActions } = await import(pathToFileURL('supabase/functions/ondemand-crawl/page.ts').href)
  expect(pageActions([{ type: 'click', selector: '#tab-intl' }, { type: 'wait', milliseconds: 1500 }, { type: 'scroll' }])).toEqual([{ type: 'click', selector: '#tab-intl' }, { type: 'wait', milliseconds: 1500 }, { type: 'scroll', direction: 'down' }])
  expect(pageActions([{ type: 'click', selector: "[aria-label='x']", all: true }])).toEqual([{ type: 'click', selector: "[aria-label='x']", all: true }])
  for (const bad of [[{ type: 'write', text: 'x' }], [{ type: 'press', key: 'Enter' }], [{ type: 'click', selector: '<script>' }], [{ type: 'wait', milliseconds: 0 }],
    [{ type: 'wait', milliseconds: 1, selector: '#a' }], [{ type: 'executeJavascript', script: 'x' }], [], 'x', [{ type: 'click', selector: '#a', extra: 1 }]]) expect(pageActions(bad), JSON.stringify(bad)).toBeNull()
  expect(IDX).toContain('  for (const route of actions ? ["firecrawl"] : await readOrder(c, provider, read)) {')
  expect(IDX).toContain('location: { country: "AU", languages: ["en-AU"] }, ...(actions ? { actions } : {}) },')
  expect(IDX).toContain('const stop = await robotsGate(url);  // s1819')
  expect(IDX).toContain('const why = !r?.accepted ? `FIRECRAWL_NOT_ACCEPTED_${r?.code ?? "NO_ANSWER"}` : !html ? "FIRECRAWL_EMPTY" : mark ? `FIRECRAWL_CHALLENGE:${mark}` : "";')
  expect(IDX).toContain('p_error: "ACTIONS_INVALID" }); return { ok: false, code: "ACTIONS_INVALID" }')
})
