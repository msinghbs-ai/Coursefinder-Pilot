import React, { useEffect, useId, useState } from 'react'
import { ReadProblem } from '../components/ui.jsx'
import { rpc } from '../lib/api.js'
import { controlById } from '../lib/controls.js'
import { num, when } from '../lib/format.js'

const dispositions = {
  acknowledge: 'Acknowledge',
  escalate: 'Mark for escalation',
  dismiss: 'Dismiss',
}
const deliveryChannels = { push: 'Push', email: 'Email' }

function validReason(reason) {
  const length = [...reason.trim()].length
  return length >= 4 && length <= 1000
}

export function playbookCandidates(step) {
  if (!step.active || !Number.isInteger(step.version) || step.version < 1
      || !Number.isInteger(step.position) || step.position < 1
      || typeof step.enabled !== 'boolean' || !Array.isArray(step.e3_candidates)) return []
  return step.e3_candidates.filter(candidate => candidate?.job_id && (
    Number.isSafeInteger(candidate.candidate_id) && candidate.candidate_id > 0
    || typeof candidate.candidate_id === 'string' && /^[1-9][0-9]*$/.test(candidate.candidate_id)
  ))
}

export function ExceptionReceipt({ item }) {
  return <dl className="facts">
    <div><dt>Decision</dt><dd>{dispositions[item.decision] ?? item.decision}</dd></div>
    <div><dt>Reason given</dt><dd className="wrap">{item.decision_reason}</dd></div>
    <div><dt>Decided</dt><dd>{when(item.decided_at)}</dd></div>
  </dl>
}

export function ExceptionDecision({ gapId, onSaved }) {
  const formId = useId()
  const [open, setOpen] = useState(false)
  const [choice, setChoice] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState(null)
  const ready = Boolean(choice) && validReason(reason) && !busy && !saved

  async function submit(event) {
    event.preventDefault()
    if (!ready) return
    setBusy(true)
    setError(null)
    try {
      const explanation = reason.trim()
      const decision = await rpc(controlById('brain.exception.decide').via.rpc, {
        p_gap_id: gapId, p_choice: choice, p_reason: explanation,
      })
      if (!decision || String(decision.gap_id) !== String(gapId) || decision.choice !== choice
          || decision.reason !== explanation || !decision.decided_at) {
        setError({ message: 'Refresh to check whether the decision was recorded.' })
        return
      }
      setSaved(true)
      onSaved()
    } catch (failure) {
      setError(failure)
    } finally {
      setBusy(false)
    }
  }

  if (saved) return null
  return <div className="stack" data-control="brain.exception.decide">
    <div>
      <button type="button" className="btn" aria-expanded={open} aria-controls={open ? formId : undefined}
        disabled={busy} onClick={() => setOpen(value => !value)}>{open ? 'Close decision' : 'Record a decision'}</button>
    </div>
    {open && <form id={formId} className="stack" onSubmit={submit}>
      <div className="button-row" role="group" aria-label="Decision">
        {Object.entries(dispositions).map(([value, label]) => <button type="button" className={`btn ${value === choice ? 'primary' : ''}`}
          key={value} aria-pressed={value === choice} disabled={busy} onClick={() => setChoice(value)}>{label}</button>)}
      </div>
      {choice === 'dismiss' && <p className="muted small">Dismiss removes this exception from the decision queue.</p>}
      <label>Reason<textarea rows={3} value={reason} disabled={busy} onChange={event => setReason(event.target.value)} required/></label>
      <p className="muted small">Use 4 to 1,000 characters.</p>
      <div><button type="submit" className="btn primary" disabled={!ready}>{busy ? 'Recording…' : 'Save decision'}</button></div>
      <ReadProblem error={error}/>
    </form>}
  </div>
}

export function PlaybookSwitch({ step, candidates, onSaved }) {
  const formId = useId()
  const [open, setOpen] = useState(false)
  const [choice, setChoice] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState(null)
  const selected = candidates.find(candidate => String(candidate.candidate_id) === choice)
  const enabled = !step.enabled
  const direction = enabled ? 'on' : 'off'
  const ready = Boolean(selected) && validReason(reason) && !busy && !saved

  async function submit(event) {
    event.preventDefault()
    if (!ready) return
    setBusy(true)
    setError(null)
    try {
      const result = await rpc(controlById('brain.playbook.step').via.rpc, {
        p_job: selected.job_id, p_candidate_id: selected.candidate_id, p_class: step.class_key,
        p_version: step.version, p_position: step.position, p_enabled: enabled, p_reason: reason.trim(),
      })
      const changed = result?.step
      if (!changed || changed.class_key !== step.class_key || changed.position !== step.position
          || changed.enabled !== enabled || !Number.isInteger(changed.version) || changed.version <= step.version) {
        setError({ message: 'The switch did not return a new version. Refresh to check the current step.' })
        return
      }
      setSaved(true)
      onSaved(changed)
    } catch (failure) {
      setError(failure)
    } finally {
      setBusy(false)
    }
  }

  if (saved) return null
  return <div className="stack" data-control="brain.playbook.step">
    <div>
      <button type="button" className="btn" aria-expanded={open} aria-controls={open ? formId : undefined}
        disabled={busy} onClick={() => setOpen(value => !value)}>{open ? 'Close switch' : `Review switch ${direction}`}</button>
    </div>
    {open && <form id={formId} className="stack" onSubmit={submit}>
      <p className="muted small">This records the evidence decision and creates a new playbook version. Existing runs keep their version.</p>
      <label>Evidence candidate<select value={choice} required disabled={busy} onChange={event => setChoice(event.target.value)}>
        <option value="">Choose a candidate</option>
        {candidates.map(candidate => <option key={candidate.candidate_id} value={candidate.candidate_id}>
          {candidate.provider_name || 'Provider'} · {num(candidate.resolved_holds)} holds resolved · Evidence {candidate.candidate_id}
        </option>)}
      </select></label>
      <label>Reason<textarea rows={3} value={reason} disabled={busy} onChange={event => setReason(event.target.value)} required/></label>
      <p className="muted small">Use 4 to 1,000 characters.</p>
      <div><button type="submit" className="btn primary" disabled={!ready}>{busy ? 'Saving…' : `Switch step ${direction}`}</button></div>
      <ReadProblem error={error}/>
    </form>}
  </div>
}

export function DigestDelivery({ channel, onSaved }) {
  const [choice, setChoice] = useState(null)
  const [receipt, setReceipt] = useState(null)
  const [savedChannel, setSavedChannel] = useState(channel)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  useEffect(() => setSavedChannel(channel), [channel])
  const selected = choice ?? savedChannel
  const ready = Boolean(choice) && choice !== savedChannel && !busy

  async function submit(event) {
    event.preventDefault()
    if (!ready) return
    setBusy(true)
    setError(null)
    setReceipt(null)
    try {
      const result = await rpc(controlById('brain.digest.delivery').via.rpc, { p_channel: choice })
      setSavedChannel(result.channel)
      setReceipt(result.channel)
      setChoice(null)
      onSaved()
    } catch (failure) {
      setError(failure)
    } finally {
      setBusy(false)
    }
  }

  return <section className="card stack" data-control="brain.digest.delivery">
    <h2>Digest delivery</h2>
    <form className="stack" onSubmit={submit}>
      <div className="button-row" role="group" aria-label="Delivery channel">
        {Object.entries(deliveryChannels).map(([value, label]) => <button type="button" className={`btn ${value === selected ? 'primary' : ''}`}
          key={value} aria-pressed={value === selected} disabled={busy} onClick={() => { setChoice(value); setReceipt(null) }}>{label}</button>)}
      </div>
      <div><button type="submit" className="btn primary" disabled={!ready}>{busy ? 'Saving…' : 'Save delivery choice'}</button></div>
      {receipt && <p className="notice ok" role="status">Delivery choice saved as {deliveryChannels[receipt]}.</p>}
      <ReadProblem error={error}/>
    </form>
  </section>
}
