import React, { useId, useState } from 'react'
import { Badge, Empty, ReadProblem, ScreenHead, Stat } from '../components/ui.jsx'
import { rpc, useRpc } from '../lib/api.js'
import { num, when } from '../lib/format.js'
import { controlById, controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { actionLabels, alertLabels, causeMatches, confirmationFor, notBatchReasons, valueText, words } from '../lib/layer4View.js'

// Control plane › Layer 4 inbox (s1780, U-4; next-wave plan W3-3). Every waiting item grouped by cause, with age alerts and the evidence of
// the oldest items, read from public.admin_layer4_causes_v1. A Pipeline Operator decides a cause in one batch through the existing governed
// batch decision (control layer4.batch.decide); each item still gets its own decision, with the reason given here.

const minReason = 8 // fixed: the batch reason rule of layer4_batch_decide_v1, shown so the form agrees with the database

function days(value) {
  return value === null || value === undefined ? '—' : `${num(value)} ${Number(value) === 1 ? 'day' : 'days'}`
}

function Sample({ sample }) {
  return <li className="stack">
    <strong>{sample.title || 'Untitled'}</strong>
    <dl className="facts">
      <div><dt>Provider</dt><dd>{sample.provider || '—'}</dd></div>
      {sample.code && <div><dt>Code</dt><dd>{sample.code}</dd></div>}
      <div><dt>Waiting</dt><dd>{days(sample.age_days)}</dd></div>
      <div><dt>Proposed</dt><dd className="wrap">{valueText(sample.proposed)}</dd></div>
      <div><dt>Current</dt><dd className="wrap">{valueText(sample.current)}</dd></div>
      <div><dt>Quote on the page</dt><dd className="wrap">{sample.quote ? `“${sample.quote}”` : 'No quote held'}</dd></div>
      <div><dt>Stored page</dt><dd className="wrap">{sample.page_url
        ? <a href={sample.page_url} target="_blank" rel="noopener noreferrer">{sample.page_url}</a> : 'No stored page'}</dd></div>
      {sample.captured_at && <div><dt>Captured</dt><dd>{when(sample.captured_at)}</dd></div>}
      {sample.content_hash && <div><dt>SHA-256</dt><dd className="wrap small">{sample.content_hash}</dd></div>}
    </dl>
  </li>
}

function BatchDecision({ cause, onSaved }) {
  const formId = useId()
  const ids = Array.isArray(cause.batch?.ids) ? cause.batch.ids : []
  const actions = (cause.batch?.actions ?? []).filter(action => Object.hasOwn(actionLabels, action))
  const [open, setOpen] = useState(false)
  const [choice, setChoice] = useState('')
  const [reason, setReason] = useState('')
  const [confirmation, setConfirmation] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const expected = confirmationFor(choice, ids.length)
  const ready = Boolean(choice) && [...reason.trim()].length >= minReason && confirmation.trim() === expected && !busy

  async function submit(event) {
    event.preventDefault()
    if (!ready) return
    setBusy(true)
    setError(null)
    try {
      const result = await rpc(controlById('layer4.batch.decide').via.rpc, {
        p_item_ids: ids, p_action: choice, p_reason: reason.trim(), p_confirmation: confirmation.trim(),
        p_batch_label: `Layer 4 by cause: ${cause.field_code}`,
      })
      if (result?.ok !== true || Number(result.decided) !== ids.length) {
        setError({ message: result?.message || 'Nothing was confirmed as decided. Refresh to check this cause.' })
        return
      }
      setOpen(false)
      onSaved(`${actionLabels[choice]}: ${num(result.decided)} items decided for ${words(cause.field_code)}.`)
    } catch (failure) {
      setError(failure)
    } finally {
      setBusy(false)
    }
  }

  return <div className="stack" data-control="layer4.batch.decide">
    <div>
      <button type="button" className="btn" aria-expanded={open} aria-controls={open ? formId : undefined} disabled={busy}
        onClick={() => setOpen(value => !value)}>{open ? 'Close batch decision' : `Decide ${num(ids.length)} in one batch`}</button>
    </div>
    {open && <form id={formId} className="stack" onSubmit={submit}>
      <p className="muted small">This decides the oldest {num(ids.length)} of the {num(cause.waiting)} waiting items of this cause, one decision
        each, with the reason below.{ids.length < cause.waiting ? ' The rest stay waiting; refresh to decide the next batch.' : ''}</p>
      <div className="button-row" role="group" aria-label="Decision">
        {actions.map(action => <button type="button" key={action} className={`btn ${action === choice ? 'primary' : ''}`}
          aria-pressed={action === choice} disabled={busy} onClick={() => { setChoice(action); setConfirmation('') }}>{actionLabels[action]}</button>)}
      </div>
      <label>Reason<textarea rows={3} value={reason} disabled={busy} required onChange={event => setReason(event.target.value)}/></label>
      <p className="muted small">At least {num(minReason)} characters. It is recorded on every item.</p>
      {choice && <label>Type {expected} to confirm<input value={confirmation} disabled={busy} autoComplete="off"
        onChange={event => setConfirmation(event.target.value)}/></label>}
      <div><button type="submit" className="btn primary" disabled={!ready}>{busy ? 'Deciding…' : 'Decide the batch'}</button></div>
      <ReadProblem error={error}/>
    </form>}
  </div>
}

function Cause({ cause, settings, canDecide, onSaved }) {
  const headingId = `cause-${cause.cause_key}`
  const [label, tone] = alertLabels[cause.alert] ?? alertLabels.none
  const batch = cause.batch ?? {}
  return <article className="card stack" aria-labelledby={headingId}>
    <h3 id={headingId}>{words(cause.field_code)} · {words(cause.entity_type)}</h3>
    <div className="button-row"><Badge tone={tone}>{label}</Badge><span className="small">{num(cause.waiting)} waiting</span></div>
    <p className="wrap">{cause.reason}</p>
    {cause.wordings > 1 && <p className="muted small">Recorded in {num(cause.wordings)} wordings that differ only in their numbers.</p>}
    <dl className="facts">
      <div><dt>Late (from {days(settings?.late_days)})</dt><dd>{num(cause.late)}</dd></div>
      <div><dt>Due soon (from {days(settings?.warn_days)})</dt><dd>{num(cause.due_soon)}</dd></div>
      <div><dt>Newer</dt><dd>{num(cause.fresh)}</dd></div>
      <div><dt>Oldest</dt><dd>{days(cause.oldest_days)}</dd></div>
    </dl>
    <details>
      <summary>Evidence of the oldest {num(cause.samples?.length ?? 0)}</summary>
      {cause.samples?.length ? <ul className="stack plain">{cause.samples.map(sample => <Sample key={sample.id} sample={sample}/>)}</ul>
        : <Empty>No examples.</Empty>}
    </details>
    {canDecide && batch.allowed === true
      ? <BatchDecision cause={cause} onSaved={onSaved}/>
      : <p className="muted small">{batch.why ? notBatchReasons[batch.why] ?? 'Decided one at a time.' : canDecide ? '' : notBatchReasons.role}</p>}
    {batch.claimed_by_others > 0 && <p className="muted small">{num(batch.claimed_by_others)} being reviewed by someone else.</p>}
  </article>
}

export function Layer4Causes({ screen, access }) {
  const read = useRpc(screen.reads[0])
  const controls = useControlState()
  const [search, setSearch] = useState('')
  const [notice, setNotice] = useState('')
  const data = read.data
  const causes = Array.isArray(data?.causes) ? data.causes : null
  const totals = data?.totals ?? null
  const settings = data?.settings ?? null
  const canDecide = !controls.loading && data?.can_decide === true && controlVisible('layer4.batch.decide', access, controls.state)
  const query = search.trim().toLocaleLowerCase('en-AU')
  const shown = causes?.filter(cause => causeMatches(cause, query)) ?? null
  return <section className="stack" data-screen-body={screen.id}>
    <ScreenHead title={screen.title} summary={screen.summary} ms={read.ms} loading={read.loading} onReload={read.reload}/>
    {read.error?.kind === 'missing'
      ? <p className="notice" role="status">Not available yet</p>
      : <ReadProblem error={read.error} onRetry={read.reload}/>}
    {notice && <p className="notice ok" role="status">{notice}</p>}
    {totals && <>
      {totals.late > 0 && <p className="notice bad" role="alert">
        {num(totals.late)} {totals.late === 1 ? 'item has' : 'items have'} waited longer than {days(settings?.late_days)}. The oldest has waited {days(totals.oldest_days)}.
      </p>}
      <div className="stats">
        <Stat label="Waiting" value={num(totals.waiting)}/>
        <Stat label="Late" value={num(totals.late)} note={`From ${days(settings?.late_days)}`}/>
        <Stat label="Due soon" value={num(totals.due_soon)} note={`From ${days(settings?.warn_days)}`}/>
        <Stat label="Causes" value={num(totals.causes)}/>
      </div>
      {data.observed_at && <p className="muted small">Read {when(data.observed_at)} (Sydney time). Causes with late items come first.</p>}
    </>}
    {causes && <>
      <label>Find a cause, course or provider<input type="search" value={search} onChange={event => setSearch(event.target.value)}/></label>
      {shown.length
        ? <div className="autonomy-grid">{shown.map(cause => <Cause key={cause.cause_key} cause={cause} settings={settings} canDecide={canDecide}
            onSaved={message => { setNotice(message); read.reload() }}/>)}</div>
        : <Empty>{causes.length ? 'No cause matches.' : 'Nothing is waiting in Layer 4.'}</Empty>}
    </>}
  </section>
}
