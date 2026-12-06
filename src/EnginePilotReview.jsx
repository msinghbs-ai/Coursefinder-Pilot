import React, { useEffect, useState } from 'react'
import { supabase } from './lib/supabase'
import { Button, Loading } from './ui-kit'

export default function EnginePilotReview({ job, onDone }) {
  const [record, setRecord] = useState(null)
  const [draft, setDraft] = useState('')
  const [reason, setReason] = useState('')
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    let ignore = false
    supabase.rpc('admin_engine_pilot_review_v1', { p_job: job.id }).then(({ data, error: failure }) => {
      if (ignore) return
      if (failure) setError(failure.message)
      else {
        setRecord(data)
        setDraft(JSON.stringify(data.approved_plan || data.plan, null, 2))
      }
    })
    return () => { ignore = true }
  }, [job.id])

  async function decide(decision) {
    setSaving(true)
    setError('')
    try {
      const adjusted = decision === 'approved' ? JSON.parse(draft) : null
      const { error: failure } = await supabase.rpc('admin_engine_pilot_review_v1', {
        p_job: job.id, p_decision: decision, p_adjusted: adjusted, p_reason: reason.trim(),
      })
      if (failure) throw failure
      setRecord(current => ({ ...current, decision }))
      await onDone()
    } catch (failure) {
      setError(failure.message || 'Could not record the pilot decision.')
    } finally {
      setSaving(false)
    }
  }

  if (!record) return error ? <p role="alert">{error}</p> : <Loading />
  const plan = record.plan
  return <section aria-label="Engine pilot review">
    <h3>Engine pilot review</h3>
    <p>{record.gap.module} · {record.gap.gap_kind} · {record.gap.scope_key}</p>
    <p>{plan.expected_gain}</p>
    <dl>
      <dt>Estimated AI cost</dt><dd>US${plan.estimated_ai_usd}</dd>
      <dt>Estimated Firecrawl cost</dt><dd>US${plan.estimated_firecrawl_usd}</dd>
      <dt>Estimated time</dt><dd>{plan.estimated_minutes} minutes</dd>
      <dt>Planning cost</dt><dd>US${record.plan_usd}</dd>
    </dl>
    <ol>{plan.steps.map((step, i) => <li key={i}>{step}</li>)}</ol>
    <details><summary>Evidence and owned evaluation pages</summary><pre>{JSON.stringify({ evidence: record.gap.evidence, pages: record.sample_ids }, null, 2)}</pre></details>
    {record.decision ? <p>Decision recorded as {record.decision}.</p> : <>
      <label>Reviewed plan (JSON)
        <textarea rows={12} value={draft} onChange={event => setDraft(event.target.value)} />
      </label>
      <p>For a configuration pilot, select the evaluation pages and D56 module. Supply the university’s draft mapping version unless the plan derives a URL pattern from its bound links.</p>
      <label>Decision reason <input value={reason} onChange={event => setReason(event.target.value)} /></label>
      <Button disabled={saving || !reason.trim()} onClick={() => decide('approved')}>Approve pilot</Button>
      <Button disabled={saving || !reason.trim()} onClick={() => decide('rejected')}>Reject pilot</Button>
    </>}
    {error && <p role="alert">{error}</p>}
  </section>
}
