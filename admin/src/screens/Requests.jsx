import React, { useState } from 'react'
import { rpc, useRpc } from '../lib/api.js'
import { controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { ScreenHead, ReadProblem, Empty, Badge, Stat } from '../components/ui.jsx'
import { when, num } from '../lib/format.js'
import { STATUS_LABEL, STATUS_TONE, GAP_LABEL, ENTITY_LABEL, ACTIONS, actionsFor, actProblems, ageDays } from '../lib/inboxView.js'

// Control plane › Requests inbox (Platform Admin 4 Dec 2026 13:12). Contract C15: public.admin_inbox_v1 (list) and public.admin_inbox_act_v1
// (resolve by edit, issue an on-demand job, decline, duplicate, reopen; Platform Admin only, each with a reason). The server writes the
// audit and tells the reporter (Portal notice, and email when the setting is on). An on-demand job opens through the existing
// security.on_demand_open_v1 path, so its estimate and the credit left are shown before it runs.
export default function Requests({ screen, access }) {
  const [status, setStatus] = useState('open')
  const [q, setQ] = useState('')
  const list = useRpc('admin_inbox_v1', { p_args: { status: status || null, q: q.trim() || null } })
  const controls = useControlState()
  const canAct = controlVisible('inbox.act', access, controls.state)
  const [openId, setOpenId] = useState(null)
  const items = Array.isArray(list.data?.items) ? list.data.items : []
  const t = list.data?.totals || {}
  const open = items.find(i => i.id === openId)

  return (
    <section className="stack" data-screen-body="requests">
      <ScreenHead title={screen.title} summary={screen.summary} ms={list.data ? list.ms : null} loading={list.loading} onReload={list.reload} />
      <ReadProblem error={list.error} contract="C15" onRetry={list.reload} />
      {list.error?.kind === 'missing' && <p className="muted small">Asked for in v7.2: people report a gap from the Portal or the Admin, it lands here, and the reporter hears back when it is resolved.</p>}
      {list.data && (
        <>
          <div className="stats">
            <Stat label="Open" value={num(t.open)} />
            <Stat label="In progress" value={num(t.in_progress)} note="On-demand job running" />
            <Stat label="Resolved, 7 days" value={num(t.resolved_7d)} />
            <Stat label="Declined, 7 days" value={num(t.declined_7d)} />
          </div>
          <div className="toolbar">
            <label className="grow"><span className="sr">Find</span>
              <input type="search" placeholder="Find by course, provider or reporter" value={q} onChange={e => setQ(e.target.value)} /></label>
            <label><span className="sr">Status</span>
              <select value={status} onChange={e => setStatus(e.target.value)}>
                <option value="">Every status</option>
                {Object.entries(STATUS_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select></label>
          </div>
          {items.length === 0 ? <Empty>Nothing waiting.</Empty> : (
            <div className="table-wrap">
              <table className="grid" data-table="requests">
                <thead><tr><th>Item</th><th>Gap</th><th>Reported by</th><th>Waiting</th><th>Status</th><th><span className="sr">Open</span></th></tr></thead>
                <tbody>{items.map(i => (
                  <tr key={i.id} className={i.id === openId ? 'selected' : ''}>
                    <td data-label="Item" className="wrap"><strong>{i.entity?.title || '—'}</strong><div className="muted small">{ENTITY_LABEL[i.entity?.type] || i.entity?.type}{i.entity?.provider_name ? ` · ${i.entity.provider_name}` : ''}</div></td>
                    <td data-label="Gap">{GAP_LABEL[i.gap_type] || i.gap_type} · {i.field}</td>
                    <td data-label="Reported by" className="wrap">{i.reporter?.name || i.reporter?.email || '—'}{i.reporter?.branch && <div className="muted small">{i.reporter.branch}</div>}</td>
                    <td data-label="Waiting">{ageDays(i.reported_at) ?? '—'} d</td>
                    <td data-label="Status"><Badge tone={STATUS_TONE[i.status]}>{STATUS_LABEL[i.status] || i.status}</Badge></td>
                    <td data-label=""><button className="btn small-btn" onClick={() => setOpenId(i.id)}>Open</button></td>
                  </tr>))}</tbody>
              </table>
            </div>
          )}
        </>
      )}
      {open && <RequestDrawer key={open.id} item={open} canAct={canAct} onClose={() => setOpenId(null)} onChanged={list.reload} />}
    </section>
  )
}

function RequestDrawer({ item, canAct, onClose, onChanged }) {
  const [action, setAction] = useState('')
  const [reason, setReason] = useState('')
  const [ofId, setOfId] = useState('')
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(null)
  const problems = action ? actProblems(action, { reason, of_id: ofId }) : []

  async function submit() {
    setBusy(true); setNote(null)
    try {
      const res = await rpc('admin_inbox_act_v1', { p_id: item.id, p_action: action, p_args: { reason: reason.trim(), of_id: action === 'duplicate' ? ofId.trim() : undefined } })
      const job = res?.job ? ` On-demand job ${res.job.id} opened (estimate ${res.job.estimate ?? '—'}, credit left ${res.job.credit_left ?? '—'}).` : ''
      setNote({ ok: true, text: `Done.${job} ${res?.notified ? 'The reporter has been told.' : ''}`.trim() })
      setAction(''); setReason(''); onChanged()
    } catch (e) { setNote({ ok: false, text: e.message }) }
    setBusy(false)
  }

  return (
    <div className="drawer" role="dialog" aria-label="Request" data-drawer="request">
      <div className="drawer-head"><h2 className="wrap">{item.entity?.title || 'Request'}</h2><button className="btn small-btn" onClick={onClose}>Close</button></div>
      <div className="card">
        <dl className="facts">
          <div><dt>Status</dt><dd><Badge tone={STATUS_TONE[item.status]}>{STATUS_LABEL[item.status] || item.status}</Badge></dd></div>
          <div><dt>Gap</dt><dd>{GAP_LABEL[item.gap_type] || item.gap_type} · {item.field}</dd></div>
          <div><dt>Reported</dt><dd>{when(item.reported_at)}</dd></div>
          <div><dt>By</dt><dd>{item.reporter?.name || '—'} {item.reporter?.email && <span className="muted small block">{item.reporter.email}</span>}</dd></div>
          {item.job && <div><dt>On-demand job</dt><dd>{item.job.id} · {item.job.status}</dd></div>}
        </dl>
        {item.note && <p className="wrap">{item.note}</p>}
        {item.evidence_url && <p className="small wrap">Source given: <a href={item.evidence_url} target="_blank" rel="noopener noreferrer">{item.evidence_url}</a></p>}
      </div>
      {item.resolution && <div className="card"><h3>Resolution</h3><p>{ACTIONS[item.resolution.action]?.label || item.resolution.action} · {when(item.resolution.at)}</p>{item.resolution.note && <p className="muted small">{item.resolution.note}</p>}</div>}
      {canAct && actionsFor(item).length > 0 && (
        <div className="card stack" data-control="inbox.act">
          <h3>Resolve</h3>
          <div className="button-row">{actionsFor(item).map(a => (
            <button key={a} className={`btn ${action === a ? 'primary' : ''}`} aria-pressed={action === a} onClick={() => setAction(a)}>{ACTIONS[a].label}</button>))}</div>
          {action && (
            <>
              {action === 'resolve_edit' && <p className="muted small">Make the edit on the item first; this records it and tells the reporter.</p>}
              {action === 'resolve_ondemand' && <p className="muted small">Opens an on-demand job for this item’s fields. The request stays In progress until the job’s value is admitted, then it resolves and the reporter is told.</p>}
              {action === 'duplicate' && <label>Id of the request this repeats<input value={ofId} onChange={e => setOfId(e.target.value)} /></label>}
              <label>Reason (the reporter sees it)<input value={reason} onChange={e => setReason(e.target.value)} /></label>
              {problems.length > 0 && <ul className="problems">{problems.map(p => <li key={p}>{p}</li>)}</ul>}
              <div><button className="btn primary" disabled={busy || problems.length > 0} onClick={submit}>{ACTIONS[action].label}</button></div>
            </>
          )}
        </div>
      )}
      {note && <p role="status" className={`notice ${note.ok ? 'ok' : 'bad'}`}>{note.text}</p>}
    </div>
  )
}
