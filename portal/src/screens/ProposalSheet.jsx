import React, { useEffect, useMemo, useState } from 'react'
import { getProposal, saveProposal } from '../lib/proposalApi.js'
import { sheetModel, proposalPayload, closedIntakes } from '../lib/proposals.js'
import { initials } from '../lib/format.js'
import { LoadState } from '../components/ui.jsx'
import { usePortal } from '../lib/portal.jsx'
import { ProviderLogo } from '../components/ProviderLogo.jsx'
import { Caution } from '../components/CourseNotes.jsx'
import { useCourseNotes } from '../lib/courseNotes.js'

// The Student Proposal Sheet (Mockups 13 and 14). It is the browser's own print layout: Save as PDF / Print opens the
// browser's print window, where "Save as PDF" makes the file. Nothing is rendered on a server, so there is no daily allowance
// to run out and the same sheet prints from a desktop or a phone.
// The sheet prints only what the student may see. The counsellor notes, internal labels and other students never reach it:
// sheetModel() does not read them, and the print styles hide everything outside .sheet.
// s1791: the course cautions (portal_course_notes_v1) are different: they are short public lines about a course fact (an older fee
// year, start dates not confirmed, a course link to check), read live when the sheet opens and printed under that fact.
const rowsOf = (list, n) => { const out = []; for (let i = 0; i < list.length; i += n) out.push(list.slice(i, i + n)); return out }

export default function ProposalSheet({ id }) {
  const [state, setState] = useState({ loading: true, error: '', unavailable: false, p: null, counsellor: null })
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(null)
  const [ack, setAck] = useState(false)  // s1526 (board 8G): closed intakes acknowledged for this export

  useEffect(() => {
    let live = true
    getProposal({ id })
      .then(r => { if (live) setState({ loading: false, error: '', unavailable: false, p: { ...r.proposal, counsellor: r.counsellor || r.proposal?.counsellor || null }, counsellor: r.counsellor || null }) })
      .catch(e => { if (live) setState({ loading: false, error: e.message, unavailable: e.kind === 'missing', p: null, counsellor: null }) })
    return () => { live = false }
  }, [id])

  const { settings } = usePortal()  // s1529: the proposal PDF disclaimer and logo from Settings › Portal UI & Branding
  const m = useMemo(() => {
    if (!state.p) return null
    const x = sheetModel(state.p)
    if (typeof settings?.proposal_pdf_disclaimer === 'string' && settings.proposal_pdf_disclaimer.trim()) x.disclaimerCommon = settings.proposal_pdf_disclaimer.trim()
    return x
  }, [state.p, settings])
  const closed = useMemo(() => (state.p ? closedIntakes(state.p) : []), [state.p])
  const notesFor = useCourseNotes(m ? m.courses.map(k => k.courseId) : [])

  const markSent = async () => {
    setBusy(true); setNote(null)
    try {
      const r = await saveProposal({ id: state.p.id, base_version: state.p.version, proposal: { ...proposalPayload(state.p), status: 'sent' }, note: 'sent as PDF' })
      if (r.status === 'saved') { setState(s => ({ ...s, p: { ...r.proposal, counsellor: s.counsellor } })); setNote({ tone: 'ok', text: `Marked as sent (version ${r.proposal?.version}).` }) }
      else setNote({ tone: 'bad', text: `${r.by_name || 'Someone'} saved a newer version first. Open the proposal to review it, then try again.` })
    } catch (e) { setNote({ tone: 'bad', text: e.message }) } finally { setBusy(false) }
  }

  if (state.loading) return <p className="muted" role="status">Preparing the sheet…</p>
  if (state.unavailable) return <div className="notice" role="status"><strong>Proposals are not switched on yet.</strong> The sheet appears here once they are.</div>
  if (state.error || !m) return <div className="stack"><a className="backlink" href="#/proposals">← Proposals</a><LoadState error={state.error || 'We could not open this proposal.'} /></div>

  const p = state.p
  const sendable = p.status === 'draft' || p.status === 'ready'
  const c = m.counsellor
  const f = m.footer
  const land = m.template.orientation === 'landscape'
  const blocked = closed.length > 0 && !ack
  const perRow = Math.max(1, Math.min(m.courses.length || 1, land ? 3 : m.template.code === 'b' ? 1 : 4))  // fixed: layout, courses per printed row
  // s1526 (boards 7 and 8): the brand bar, the disclaimer and the counsellor contact repeat on every page
  const PageFoot = () => (
    <footer className="sheet-pagefoot">
      <p className="sheet-disclaimer">{m.disclaimer} {m.disclaimerCommon}</p>
      {f && (f.name || f.email || f.phone) && <p className="sheet-contact"><strong>{f.name}</strong>{[f.email, f.phone].filter(Boolean).map(x => ` · ${x}`).join('')}</p>}
    </footer>
  )
  // s1527 (Step 1.4): each sheet page is a table whose header (the brand bar) and footer (the disclaimer and the counsellor contact)
  // the browser repeats on every printed page, so a long Template B list that runs onto page 2 and beyond keeps both
  const Frame = ({ head, children }) => (
    <section className="sheet-page">
      <table className="sheet-frame" role="presentation">
        <thead><tr><td>{head}</td></tr></thead>
        <tfoot><tr><td><PageFoot /></td></tr></tfoot>
        <tbody><tr><td className="sheet-body">{children}</td></tr></tbody>
      </table>
    </section>
  )
  return (
    <div className="stack-lg sheet-wrap">
      <div className="sheet-toolbar no-print">
        <a className="backlink" href={`#/proposals/${p.id}`}>← Back to the proposal</a>
        {closed.length > 0 && (
          <div className="notice before-export" role="alert">
            <strong>Before you export</strong>
            <p>{closed.length === 1 ? 'This course’s next intake is closed' : `${closed.length} courses have a closed next intake`}: {closed.map(x => `${x.title}${x.intake ? ` (${x.intake})` : ''}`).join('; ')}.</p>
            <p>Switch to another course or intake in the proposal, or confirm that the student should see it as it is.</p>
            <div className="actions">
              <a className="btn small" href={`#/proposals/${p.id}`}>Open the proposal to switch</a>
              <label className="check"><input type="checkbox" checked={ack} onChange={e => setAck(e.target.checked)} /> Show it as it is</label>
            </div>
          </div>
        )}
        <div className="actions">
          <button type="button" className="btn primary" disabled={blocked} title={blocked ? 'Switch or confirm the closed intake first' : undefined} onClick={() => window.print()}>Save as PDF / Print</button>
          {sendable && <button type="button" className="btn" disabled={busy} onClick={markSent}>Mark as sent</button>}
        </div>
        <p className="muted small">In the print window, choose “Save as PDF” as the printer. {m.template.name}{m.template.detail ? ` (${m.template.detail.toLowerCase()})` : ''}. The sheet shows the saved version {p.version}{p.status === 'sent' ? ' (already sent)' : ''}.</p>
        {note && <div className={`notice ${note.tone}`} role="status">{note.text}</div>}
      </div>

      {/* s1526: the page orientation follows the template (A landscape, B portrait) */}
      <style>{`@media print { @page { size: A4 ${land ? 'landscape' : 'portrait'}; } }`}</style>
      <div className={`sheet tpl-${m.template.code || 'standard'}${land ? ' land' : ' port'}`} aria-label="Student proposal sheet">
        <Frame head={<header className="sheet-head brand-bar"><span className="sheet-brand">Study Square</span><span className="sheet-small">Prepared {m.prepared}{m.asAt ? ` · Details as at ${m.asAt}` : ''}</span></header>}>
          <h1>{m.heading}</h1>
          <dl className="sheet-student">
            {m.student.who && <div><dt>Student</dt><dd>{m.student.who}{m.student.ref ? ` (${m.student.ref})` : ''}</dd></div>}
            {m.student.qualification && <div><dt>Studied in</dt><dd>{[m.student.country, m.student.qualification].filter(Boolean).join(', ')}</dd></div>}
            {m.student.english && <div><dt>English</dt><dd>{m.student.english}</dd></div>}
            {m.student.budget && <div><dt>Budget</dt><dd>{m.student.budget}</dd></div>}
          </dl>
          {m.message && <p className="sheet-message">{m.message}</p>}
          <h2>Your options side by side</h2>
          {/* s1527: courses in rows (A: three side by side; B and the standard sheet: one, or up to four side by side), each row kept on one printed page */}
          <div className="sheet-rows">{rowsOf(m.courses, perRow).map((row, ri) => (
          <div key={ri} className="sheet-courses sheet-row" style={{ '--n': perRow }}>
            {row.map(k => (
              <article key={k.courseId} className="sheet-course">
                <header><span className="sheet-num">{k.n}</span><ProviderLogo courseId={k.courseId} name={k.provider} size="sm" /><h3>{k.title}</h3></header>
                <dl>
                  <div><dt>Provider</dt><dd>{k.provider}</dd></div>
                  <div><dt>Campus</dt><dd>{k.campus}</dd></div>
                  <div><dt>Length</dt><dd>{k.length}</dd></div>
                  <div><dt>Tuition</dt><dd>{k.tuition}{k.tuitionTotal && <small>{k.tuitionTotal}</small>}<Caution lines={notesFor(k.courseId).fee} /></dd></div>
                  <div><dt>Next intake</dt><dd>{k.nextIntake}<Caution lines={notesFor(k.courseId).intake} /></dd></div>
                  <div><dt>Entry</dt><dd>{k.entry}</dd></div>
                  <div><dt>English</dt><dd>{k.english}</dd></div>
                  <div><dt>Scholarship</dt><dd>{k.scholarship}</dd></div>
                </dl>
                <Caution lines={notesFor(k.courseId).link} />
                {k.why && <p className="sheet-why"><strong>Why this course:</strong> {k.why}</p>}
              </article>
            ))}
          </div>))}</div>
        </Frame>
        <div className="sheet-break" aria-hidden="true" />
        <Frame head={<header className="sheet-head brand-bar"><span className="sheet-brand">Study Square</span><span className="sheet-small">{m.heading}</span></header>}>
          <h1>Your next steps</h1>
          <ol className="sheet-steps">
            {m.steps.map(s => (
              <li key={s.n}>
                <strong>{s.title}</strong>{s.due ? <span> · {s.due}</span> : null}{s.owner ? <span> · {s.owner}</span> : null}
                {s.detail && <p>{s.detail}</p>}
              </li>
            ))}
          </ol>
          <div className="sheet-two">
            {m.documents.length > 0 && <div><h2>Documents to have ready</h2><ul>{m.documents.map((d, i) => <li key={i}>{d}</li>)}</ul></div>}
            {m.dates.length > 0 && <div><h2>Dates to remember</h2><ul>{m.dates.map((d, i) => <li key={i}><strong>{d.when}</strong>: {d.what}</li>)}</ul><p className="sheet-small">Dates are targets. Each provider sets its own deadlines.</p></div>}
          </div>
          {c && (c.name || c.email || c.phone) && (
            <div className="sheet-counsellor">
              <span className="logo-tile" aria-hidden="true">{initials(c.name)}</span>
              <div><strong>{c.name}</strong>{c.title ? `, ${c.title}` : ''}<p>Your counsellor for every step. Questions about any provider, fee or date, ask before you pay anything.</p>
                <p className="sheet-small">{[f?.phone || c.phone, c.email, f?.branch || c.office].filter(Boolean).join(' · ')}</p></div>
            </div>
          )}
        </Frame>
      </div>
    </div>
  )
}
