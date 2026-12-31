import React, { useState } from 'react'
import { rpc } from '../lib/api.js'
import { usePortal } from '../lib/portal.jsx'
import { useMyReports } from '../lib/reports.js'
import { PROBLEMS, personalDetail, reportArgs, reportFields, reportState, shownValue } from '../lib/reportFormat.js'
import { instantText, displayZone } from '../lib/time.js'
import { Pill, Select } from './ui.jsx'

const day = t => instantText(new Date(t), displayZone(), 'date')

// One report of the person's own. Opening it reads its history (public.report_detail_v1), which also checks a correction that waits to be verified.
export function ReportItem({ r, categories, showCourse }) {
  const [d, setD] = useState({ open: false, data: null, error: '' })
  const now = d.data || r, state = reportState(now)
  function toggle() {
    if (d.open) return setD(x => ({ ...x, open: false }))
    setD({ open: true, data: null, error: '' })
    rpc('report_detail_v1', { p_args: { id: r.id } }).then(data => setD(x => ({ ...x, data }))).catch(e => setD(x => ({ ...x, error: e.message })))
    return undefined
  }
  const answer = d.data?.outcome ? d.data.outcome.question || d.data.outcome.note : r.triage_note
  return (
    <li className="report-item" data-report={r.id}>
      <div className="title-row"><strong>{showCourse ? r.course : reportFields(r, categories)}</strong><Pill tone={state.tone}>{state.label}</Pill></div>
      {showCourse && <span className="muted">{r.provider} · {reportFields(r, categories)}</span>}
      <span className="muted small">Sent {day(r.created_at)}</span>
      {r.notes && <p>{r.notes}</p>}
      {answer && <p className="notice small">Data team: {answer}</p>}
      <button type="button" className="textlink" aria-expanded={d.open} onClick={toggle}>{d.open ? 'Hide history' : 'Show history'}</button>
      {d.open && (d.error ? <p role="alert" className="muted small">{d.error}</p> : !d.data ? <p className="muted small" role="status">Loading…</p>
        : <ol className="report-history">{(d.data.timeline || []).map((t, n) => <li key={n}>{t.label} <span className="muted small">{day(t.at)}</span></li>)}</ol>)}
    </li>
  )
}

const newKey = () => `portal-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 12)}`

// Report a missing or wrong value, at the end of the course details. It goes to the same Reported issues list as a report from the Admin, marked as from
// the Portal (public.counsellor_feedback_submit_v1, rank 2 and above, unchanged). Nothing about a student is sent.
export function ReportValue({ courseId, body }) {
  const { context } = usePortal()
  const can = context?.access !== 'viewer'  // the database enforces the same rule on every call
  const mine = useMyReports({ courseId, limit: 20, enabled: can })  // fixed: the newest reports about one course
  const [open, setOpen] = useState(false), [category, setCategory] = useState(''), [problem, setProblem] = useState(''), [note, setNote] = useState('')
  const [key, setKey] = useState(newKey), [busy, setBusy] = useState(false), [error, setError] = useState(''), [sent, setSent] = useState('')
  if (!can) return null
  const shown = category ? shownValue(category, body) : ''
  const personal = personalDetail(note)
  function send(e) {
    e.preventDefault()
    if (busy || !category || !problem || !note.trim() || personal) return
    setBusy(true); setError('')
    rpc('counsellor_feedback_submit_v1', { p_args: reportArgs({ courseId, category, problem, note, shown, key }) })
      .then(r => {
        setSent(r?.duplicate ? 'You already have an open report about this. It is listed below, and nothing new was sent.' : 'Thank you. Your report is with the data team. What becomes of it is shown here and under My reports.')
        setOpen(false); setCategory(''); setProblem(''); setNote(''); setKey(newKey()); mine.reload()
      })
      .catch(x => setError(x.message)).finally(() => setBusy(false))
  }
  return (
    <section className="d-sec" data-report-value>
      <h4>Something missing or wrong?</h4>
      {sent && <div className="notice ok" role="status">{sent}</div>}
      {!open && <div className="actions"><button type="button" className="btn" onClick={() => { setSent(''); setOpen(true) }}>Report a missing or wrong value</button></div>}
      {open && (
        <form className="report-form" onSubmit={send}>
          <Select label="Which value?" value={category} onChange={setCategory}>
            <option value="">{mine.loading && !mine.categories.length ? 'Loading…' : 'Choose a value'}</option>
            {mine.categories.map(c => <option key={c.key} value={c.key}>{c.label}</option>)}
          </Select>
          {category && <p className="muted small" data-report-shown>{shown ? `Shown now: ${shown}` : 'No value is shown now.'}</p>}
          <fieldset className="report-problem"><legend className="field-label">What is the problem?</legend>
            {PROBLEMS.map(p => <label key={p.key}><input type="radio" name={`problem-${courseId}`} checked={problem === p.key} onChange={() => setProblem(p.key)} /> {p.label}</label>)}
          </fieldset>
          <label className="field"><span className="field-label">Short note</span>
            <textarea rows={3} value={note} onChange={e => setNote(e.target.value)} placeholder="What should it say, and where did you see it?" /></label>
          <p className="muted small">Describe the course, not the student. Don’t type names or contact details.</p>
          {personal && <div className="notice bad" role="alert">The note holds {personal}. Take it out before you send the report.</div>}
          {error && <div className="notice bad" role="alert">{error}</div>}
          <div className="actions">
            <button className="btn primary" disabled={busy || !category || !problem || !note.trim() || Boolean(personal)}>{busy ? 'Sending…' : 'Send report'}</button>
            <button type="button" className="btn" disabled={busy} onClick={() => setOpen(false)}>Cancel</button>
          </div>
        </form>
      )}
      {mine.error && <p className="muted small" role="alert">{mine.error}</p>}
      {mine.items.length > 0 && <><h5>Your reports about this course</h5><ul className="d-list">{mine.items.map(r => <ReportItem key={r.id} r={r} categories={mine.categories} />)}</ul></>}
    </section>
  )
}
