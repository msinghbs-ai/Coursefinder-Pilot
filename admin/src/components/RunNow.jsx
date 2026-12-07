import React, { useEffect, useState } from 'react'
import { rpc } from '../lib/api.js'
import { num, usd, when } from '../lib/format.js'
import { Badge } from './ui.jsx'

// s1795 (on-demand flow, section 3): "Run now" for one university. Preview first (the platform warns: scope, estimates, settings gone past, the open
// run it joins, what it never does), then one Confirm (no reason box). The database checks every rule again: preview for Pipeline Operator and
// above, run for the Platform Admin.
export const ONDEMAND_PREVIEW_RANK = 4 // fixed: role rule (Pipeline Operator and above see the preview)
export const ONDEMAND_RUN_RANK = 6     // fixed: role rule (the Platform Admin runs)
const WATCH_MS = 15000                 // fixed: how often the open panel re-reads the request (screen refresh, not an operating value)

const STEP_LABELS = {
  website_discover: 'Discover and map the site', plan: 'Plan the fetch list', fetch: 'Capture pages (international view)',
  read: 'Page text and read fields', admit: 'Prove and admit (D74)', validate: 'Check the consumer read-back', publish: 'Publish',
  report: 'Report', currency_validator: 'Currency validator',
}
export const stepLabel = key => STEP_LABELS[key] || String(key ?? '').replace(/[_-]+/g, ' ')

const OVERRIDE_LABELS = {
  cadence: o => `Cadence: a university run started ${when(o.last_standard_run_at)}; the ${num(o.value)}-day cadence is not waited for`,
  open_run_cap: o => `Open runs in the country: ${num(o.open_in_country)} of ${num(o.value)}; this run starts anyway`,
  fetch_batch_per_tick: o => `Pages captured a tick: ${num(o.to)} instead of ${num(o.from)}`,
  daily_firecrawl_credits: o => `Daily page-capture credits: ${num(o.used_today)} of ${num(o.limit)} used today; this run is reported, not held`,
  queue_order: () => 'Queue: advanced first in each controller tick',
}

function overrideLines(overrides) {
  return Object.entries(overrides || {}).map(([key, value]) => (OVERRIDE_LABELS[key] ? OVERRIDE_LABELS[key](value || {}) : `${key}: ${JSON.stringify(value)}`))
}

function Preview({ preview }) {
  const totals = preview?.totals || {}
  return <div className="stack" data-ondemand-preview>
    <dl className="facts" aria-label="What this run would do">
      <div><dt>Courses in scope</dt><dd>{num(totals.courses)}</dd></div>
      <div><dt>Pages to capture</dt><dd>{num(totals.pages_to_capture)}</dd></div>
      <div><dt>Firecrawl credits (at most)</dt><dd>{num(totals.firecrawl_credits_max)}</dd></div>
      <div><dt>Container items</dt><dd>{num(totals.container_items)}</dd></div>
      <div><dt>Container minutes</dt><dd>{num(totals.container_minutes)}</dd></div>
      <div><dt>AI calls</dt><dd>{num(totals.ai_calls)} · {usd(totals.ai_usd)}</dd></div>
    </dl>
    {(preview?.universities || []).map(u => <div key={u.provider_id} className="stack" data-ondemand-university={u.provider_id}>
      <p><strong>{u.name}</strong>: {u.action}{u.open_run ? ` (${stepLabel(u.open_run.stage)}, ${u.open_run.trigger}, started ${when(u.open_run.started_at)})` : ''}.
        {' '}{num(u.courses)} courses, {num(u.courses_with_official_link)} with an official link, {num(u.open_notes)} open notes.</p>
      {u.notes && <p className="notice">{u.notes}</p>}
      {overrideLines(u.overrides).length > 0 && <>
        <p className="small">This run goes past:</p>
        <ul className="small">{overrideLines(u.overrides).map(line => <li key={line}>{line}</li>)}</ul>
      </>}
    </div>)}
    {preview?.credit_left && <p className="muted small">Account credit now: OpenRouter {usd(preview.credit_left.openrouter_balance_usd)} (floor {usd(preview.credit_left.openrouter_floor_usd)}).</p>}
    <details><summary>What it never does</summary>
      <ul className="small">{(preview?.will_not_do || []).map(line => <li key={line}>{line}</li>)}</ul>
    </details>
  </div>
}

function Progress({ request }) {
  if (!request) return null
  const result = request.result
  return <div className="stack" data-ondemand-request={request.request} data-ondemand-state={request.state}>
    <p>Request {request.request.slice(0, 8)}: <Badge tone={request.state === 'closed' ? 'good' : 'warn'}>{request.state === 'closed' ? 'Finished' : 'Running'}</Badge></p>
    {(request.refused || []).length > 0 && <p className="notice bad">Refused: {request.refused.map(r => r.refused).join('; ')}</p>}
    <ul className="small">{(request.runs || []).map(run => <li key={run.run_id}>
      {run.joined ? 'Joined run' : 'Run'} {run.run_id.slice(0, 8)}: {run.state}{run.stage ? `, ${stepLabel(run.stage)}` : ''}
      {run.last_step ? ` (last: ${run.last_step.step} ${run.last_step.status || ''}, ${num(run.last_step.n_out)} out, ${when(run.last_step.at)})` : ''}
    </li>)}</ul>
    {result && <dl className="facts" aria-label="Result">
      <div><dt>Rows admitted</dt><dd>{num(result.admitted?.cycle_rows)} (D74 {num(result.admitted?.d74_rows)})</dd></div>
      <div><dt>Rows held</dt><dd>{num(result.held?.cycle_rows)}</dd></div>
      <div><dt>Notes closed</dt><dd>{num(result.notes?.closed)} (open now {num(result.notes?.open_now)})</dd></div>
      <div><dt>Container</dt><dd>{num(result.cost?.container_items)} items · {num(result.cost?.container_minutes)} min</dd></div>
      <div><dt>Firecrawl units</dt><dd>{num(result.cost?.window?.actual?.firecrawl_units)}</dd></div>
      <div><dt>AI spend in the window (all lanes)</dt><dd>{usd(result.cost?.window?.actual?.openrouter_usd_in_window_all_lanes)}</dd></div>
    </dl>}
    {result && Object.keys(result.held?.d74_by_reason || {}).length > 0 && <ul className="small" aria-label="Held by reason">
      {Object.entries(result.held.d74_by_reason).map(([reason, n]) => <li key={reason}>{reason}: {num(n)}</li>)}
    </ul>}
  </div>
}

export default function RunNow({ access, providerId, name, steps: preset = null, label = 'Run now' }) {
  const rank = Number(access?.rank || 0)
  const [open, setOpen] = useState(false)
  const [steps, setSteps] = useState(preset)
  const [preview, setPreview] = useState(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [request, setRequest] = useState(null)
  const scope = { provider_id: providerId }

  async function loadPreview(nextSteps) {
    setBusy(true); setError('')
    try { setPreview(await rpc('admin_ondemand_run_v1', { p_scope: scope, p_steps: nextSteps, p_mode: 'preview' })) }
    catch (e) { setError(e?.message || 'The preview could not be read.'); setPreview(null) }
    finally { setBusy(false) }
  }

  async function confirm() {
    setBusy(true); setError('')
    try {
      const started = await rpc('admin_ondemand_run_v1', { p_scope: scope, p_steps: steps, p_mode: 'run' })
      const read = await rpc('admin_ondemand_requests_v1', { p_request: started.request })
      setRequest(read?.requests?.[0] || { request: started.request, state: started.state, runs: [], refused: started.refused })
    } catch (e) { setError(e?.message || 'The run could not start.') }
    finally { setBusy(false) }
  }

  useEffect(() => {
    if (!open || !request || request.state === 'closed') return undefined
    const timer = setInterval(async () => {
      try { const read = await rpc('admin_ondemand_requests_v1', { p_request: request.request }); if (read?.requests?.[0]) setRequest(read.requests[0]) } catch { /* the next read retries */ }
    }, WATCH_MS)
    return () => clearInterval(timer)
  }, [open, request])

  if (rank < ONDEMAND_PREVIEW_RANK) return null
  const available = (preview?.available_steps || []).filter(k => k !== 'report')
  const chosen = new Set(steps || [])
  function toggle(key) {
    const next = new Set(chosen); if (next.has(key)) next.delete(key); else next.add(key)
    const list = available.filter(k => next.has(k))
    setSteps(list.length ? list : null); loadPreview(list.length ? list : null)
  }

  return <span className="run-now" data-run-now={providerId}>
    <button type="button" className="btn small-btn" aria-expanded={open}
      onClick={() => { const next = !open; setOpen(next); if (next && !preview) loadPreview(steps) }}>{label}</button>
    {open && <div className="card stack" role="region" aria-label={`Run now: ${name}`}>
      <h3>Run now: {name}</h3>
      {!request && <>
        <fieldset className="stack" disabled={busy}>
          <legend>Steps</legend>
          <label><input type="radio" name={`steps-${providerId}`} checked={!steps} onChange={() => { setSteps(null); loadPreview(null) }}/> Whole workflow and the currency validator</label>
          {available.length > 0 && <div className="button-row">{available.map(key => <label key={key}>
            <input type="checkbox" checked={chosen.has(key)} onChange={() => toggle(key)}/> {stepLabel(key)}
          </label>)}</div>}
        </fieldset>
        {busy && <p className="muted">Reading the preview…</p>}
        {preview && <Preview preview={preview}/>}
        {rank >= ONDEMAND_RUN_RANK
          ? <div className="button-row">
              <button type="button" className="btn primary" disabled={busy || !preview} onClick={confirm}>Confirm and run</button>
              <button type="button" className="btn" onClick={() => setOpen(false)}>Cancel</button>
            </div>
          : <p className="muted small">Only the Platform Admin can run it. The preview shows what it would do.</p>}
      </>}
      {error && <p className="notice bad" role="alert">{error}</p>}
      <Progress request={request}/>
    </div>}
  </span>
}
