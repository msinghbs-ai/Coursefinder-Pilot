import React, { useEffect, useState } from 'react'
import { supabase } from './lib/supabase'
import { Button, Loading, humanLabel } from './ui-kit'

function configuration(form, options, item) {
  const provider = item.candidate_key.provider_id
  const versions = options.versions.filter(row => row.provider === provider)
  switch (form.kind) {
    case 'draft':
      return { kind: 'mapping', expected_latest: Math.max(0, ...versions.map(row => row.version)), mapping: JSON.parse(form.value) }
    case 'activate':
      if (!form.module || !form.version) throw new Error('Select the module and qualified version.')
      return { kind: 'mapping', module: form.module, version: Number(form.version),
        expected_active: options.active.find(row => row.provider_id === provider && row.module === form.module)?.active_version ?? null }
    case 'setting': {
      const row = options.settings.find(row => JSON.stringify([row.toolset, row.key]) === form.target)
      if (!row || !form.value?.trim()) throw new Error('Select a setting and enter its new value.')
      return { kind: 'setting', toolset: row.toolset, key: row.key, expected: row.value,
        value: ['number', 'boolean', 'list'].includes(row.kind) ? JSON.parse(form.value) : form.value }
    }
    case 'recovery': {
      const row = options.recovery.find(row => row.key === form.target)
      if (!row) throw new Error('Select a recovery rule.')
      return { kind: 'recovery_rule', rule_key: row.key, expected_updated_at: row.updated_at, action_kind: row.action, enabled: !row.enabled }
    }
    default: throw new Error('Select a configuration for each approval.')
  }
}

export default function LessonRuleBatch({ job, onDone }) {
  const [data, setData] = useState(null)
  const [forms, setForms] = useState({})
  const [reason, setReason] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [reload, setReload] = useState(0)
  useEffect(() => {
    let current = true
    supabase.rpc('admin_lesson_rule_batch_v1', { p_job: job.id }).then(({ data: result, error: fail }) => {
      if (!current) return
      if (fail) setError(fail.message)
      else setData(result)
    })
    return () => { current = false }
  }, [job.id, reload])
  const set = (id, values) => setForms(prev => ({ ...prev, [id]: { ...prev[id], ...values } }))
  const selected = (data?.items || []).filter(item => item.decision === 'pending' && forms[item.id]?.decision)
  const save = async () => {
    setBusy(true)
    setError('')
    try {
      const decisions = selected.map(item => {
        const f = forms[item.id]
        return f.decision === 'rejected' ? { id: item.id, decision: f.decision }
          : { id: item.id, decision: f.decision, configuration: configuration(f, data, item) }
      })
      const { error: fail } = await supabase.rpc('admin_lesson_rule_batch_v1', { p_job: job.id, p_decisions: decisions, p_reason: reason.trim() })
      if (fail) throw fail
      setForms({})
      setReason('')
      setReload(value => value + 1)
      await onDone()
    } catch (e) { setError(e.message) }
    finally { setBusy(false) }
  }
  return <div className="m-page-stack" data-lesson-rule-review>
    {error && <p role="alert">{error}</p>}
    {!data && !error && <Loading label="Loading candidates…"/>}
    {data?.items.map(item => {
      const key = item.candidate_key
      const f = forms[item.id] || {}
      const setting = data.settings.find(row => JSON.stringify([row.toolset, row.key]) === f.target)
      const recovery = data.recovery.find(row => row.key === f.target)
      return <fieldset key={item.id} disabled={busy}>
        <legend>{item.provider} · {key.field} · {humanLabel(key.reason_code)}</legend>
        <p>{humanLabel(key.method)} resolved {item.evidence.resolved_holds} holds.</p>
        <details><summary>Receipt evidence</summary>
          <p>Hold receipts {item.evidence.hold_events.join(', ')}</p>
          {item.receipts?.map(r => <details key={r.id}><summary>Fix {r.id} · {humanLabel(r.action)}</summary>
            <dl>{['evidence','before','after'].map(k => <React.Fragment key={k}><dt>{humanLabel(k)}</dt><dd><pre>{JSON.stringify(r[k], null, 2)}</pre></dd></React.Fragment>)}</dl>
          </details>)}
        </details>
        {item.decision !== 'pending' ? <p>{humanLabel(item.decision)} · {item.reason}</p> : <>
          <label>Decision <select aria-label="Decision" value={f.decision || ''} onChange={e => set(item.id, { decision: e.target.value })}>
            <option value="">Leave pending</option><option value="approved">Approve configuration</option><option value="rejected">Reject</option>
          </select></label>
          {f.decision === 'approved' && <>
            <label>Configuration <select aria-label="Configuration" value={f.kind || ''} onChange={e => set(item.id, { kind: e.target.value, target: '', value: '', module: '', version: '' })}>
              <option value="">Select configuration</option><option value="draft">Save a new mapping draft</option>
              <option value="activate">Activate a qualified mapping through D56</option><option value="recovery">Change a recovery rule</option>
              <option value="setting">Change a setting</option>
            </select></label>
            {f.kind === 'draft' && <label>Mapping specification (JSON) <textarea value={f.value || ''} onChange={e => set(item.id, { value: e.target.value })}/></label>}
            {f.kind === 'activate' && <>
              <label>Module <select aria-label="Module" value={f.module || ''} onChange={e => set(item.id, { module: e.target.value })}>
                <option value="">Select module</option>{data.modules.map(m => <option key={m.module} value={m.module}>{m.label}</option>)}
              </select></label>
              <label>Qualified version <select aria-label="Qualified version" value={f.version || ''} onChange={e => set(item.id, { version: e.target.value })}>
                <option value="">Select version</option>{data.versions.filter(v => v.provider === key.provider_id && ['qualified','active'].includes(v.state)).map(v => <option key={v.version} value={v.version}>{v.version} ({v.state})</option>)}
              </select></label>
            </>}
            {f.kind === 'setting' && <>
              <label>Setting <select aria-label="Setting" value={f.target || ''} onChange={e => set(item.id, { target: e.target.value, value: '' })}>
                <option value="">Select setting</option>{data.settings.map(s => {
                  const id = JSON.stringify([s.toolset, s.key])
                  return <option key={id} value={id}>{s.toolset} · {s.label} ({s.key})</option>
                })}
              </select></label>
              {setting && <><p>Current value {JSON.stringify(setting.value)} {setting.unit}</p>
                <label>New value {setting.kind === 'list' && '(JSON list)'} <input value={f.value || ''} onChange={e => set(item.id, { value: e.target.value })}/></label></>}
            </>}
            {f.kind === 'recovery' && <>
              <label>Recovery rule <select aria-label="Recovery rule" value={f.target || ''} onChange={e => set(item.id, { target: e.target.value })}>
                <option value="">Select rule</option>{data.recovery.map(r => <option key={r.key} value={r.key}>{r.key}</option>)}
              </select></label>
              {recovery && <p>Approval will {recovery.enabled ? 'pause' : 'enable'} this rule. Its action is {humanLabel(recovery.action)}.</p>}
            </>}
          </>}
        </>}
      </fieldset>
    })}
    {selected.length > 0 && <><label>Reason for this batch <input value={reason} onChange={e => setReason(e.target.value)}/></label>
      <Button disabled={busy || reason.trim().length < 4} onClick={save}>Apply {selected.length} {selected.length === 1 ? 'decision' : 'decisions'}</Button></>}
  </div>
}
