import React, { useMemo, useState } from 'react'
import { rpc, useRpc } from '../lib/api.js'
import { controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { ScreenHead, ReadProblem, Empty, Badge, Stat, LoadTime } from '../components/ui.jsx'
import { when, num } from '../lib/format.js'
import { writerTone, writerLabel, qualificationFacts, reasonOk } from '../lib/mappingView.js'
import { MappingConfig } from './MappingConfig.jsx'

// Screen 2 (v7.2 flow page): Universities and mappings. D19 mapping modules only (one adapter per university, versioned field modules,
// one writer per field). List: contract C2 public.admin_mapping_overview_v1. Detail, Activate and Roll back: public.admin_mapping_modules_v1
// (live; reading needs PIM Admin, activate and roll back check the Platform Admin role on the server).

const STATE_TONE = { active: 'good', qualified: 'info', draft: 'neutral', retired: 'muted' }

export default function Mappings({ screen, access }) {
  const list = useRpc('admin_mapping_overview_v1', {})
  const controls = useControlState()
  const [filter, setFilter] = useState('')
  const [openId, setOpenId] = useState(null)

  const providers = useMemo(() => {
    const all = Array.isArray(list.data?.providers) ? list.data.providers : []
    const f = filter.trim().toLowerCase()
    return f ? all.filter(p => String(p.provider_name || '').toLowerCase().includes(f)) : all
  }, [list.data, filter])
  const totals = list.data?.totals || {}
  const open = providers.find(p => p.provider_id === openId) || (list.data?.providers || []).find(p => p.provider_id === openId)

  return (
    <section className="stack" data-screen-body="mappings">
      <ScreenHead title={screen.title} summary={screen.summary} ms={list.data ? list.ms : null} loading={list.loading} onReload={list.reload} />
      <ReadProblem error={list.error} contract="C2" onRetry={list.reload} />
      {list.data && (
        <>
          <div className="stats">
            <Stat label="Universities with mappings" value={num(totals.providers ?? (list.data.providers || []).length)} />
            <Stat label="Active modules" value={num(totals.active_modules)} />
            <Stat label="Qualified, not active" value={num(totals.qualified)} />
            <Stat label="Drafts" value={num(totals.draft)} />
          </div>
          <div className="toolbar">
            <label className="grow"><span className="sr">Find a university</span>
              <input type="search" placeholder="Find a university" value={filter} onChange={e => setFilter(e.target.value)} />
            </label>
            <span className="muted small">As at {when(list.data.generated_at)}</span>
          </div>
          {providers.length === 0
            ? <Empty>No university matches.</Empty>
            : <ProviderTable providers={providers} onOpen={setOpenId} openId={openId} />}
        </>
      )}
      {open && <ProviderDetail key={open.provider_id} provider={open} access={access} controls={controls} onClose={() => setOpenId(null)} onChanged={list.reload} />}
    </section>
  )
}

function ProviderTable({ providers, onOpen, openId }) {
  return (
    <div className="table-wrap">
      <table className="grid" data-table="mappings">
        <thead><tr><th>University</th><th>Fees</th><th>Intakes</th><th>Other fields</th><th>Versions</th><th>Latest qualified</th><th><span className="sr">Open</span></th></tr></thead>
        <tbody>
          {providers.map(p => {
            const mods = Array.isArray(p.modules) ? p.modules : []
            const byMod = Object.fromEntries(mods.map(m => [m.module, m]))
            const others = mods.filter(m => !['fees', 'intakes'].includes(m.module) && m.writer && m.writer !== 'none')
            const v = p.versions || {}
            const q = p.latest_qualified
            return (
              <tr key={p.provider_id} className={openId === p.provider_id ? 'selected' : ''}>
                <td data-label="University"><strong>{p.provider_name}</strong>{p.country_code && <span className="muted small"> {p.country_code}</span>}</td>
                <td data-label="Fees"><Badge tone={writerTone(byMod.fees?.writer)}>{writerLabel(byMod.fees?.writer)}</Badge></td>
                <td data-label="Intakes"><Badge tone={writerTone(byMod.intakes?.writer)}>{writerLabel(byMod.intakes?.writer)}</Badge></td>
                <td data-label="Other fields">{others.length ? others.map(m => <Badge key={m.module} tone={writerTone(m.writer)}>{m.module}: {writerLabel(m.writer)}</Badge>) : <span className="muted">—</span>}</td>
                <td data-label="Versions" className="nowrap">{num(v.active)} active · {num(v.qualified)} qualified · {num(v.draft)} draft</td>
                <td data-label="Latest qualified">{q ? <>v{q.version} · {when(q.qualified_at)}{q.passed === false && <Badge tone="bad">failed</Badge>}{q.reader_build ? <span className="muted small"> on {String(q.reader_build).slice(0, 12)}</span> : null}</> : <span className="muted">—</span>}</td>
                <td><button className="btn small-btn" onClick={() => onOpen(p.provider_id)} aria-expanded={openId === p.provider_id}>Details</button></td>
              </tr>
            )
          })}
        </tbody>
      </table>
    </div>
  )
}

function ProviderDetail({ provider, access, controls, onClose, onChanged }) {
  const detail = useRpc('admin_mapping_modules_v1', { p_action: 'versions', p_args: { provider_id: provider.provider_id } })
  const d = detail.data
  const writers = d?.writers || {}
  const versions = Array.isArray(d?.versions) ? d.versions : []
  const history = Array.isArray(d?.history) ? d.history : []
  const canActivate = controlVisible('mapping.activate', access, controls.state)
  const canRollback = controlVisible('mapping.rollback', access, controls.state)
  const refresh = () => { detail.reload(); onChanged() }

  return (
    <div className="drawer" role="dialog" aria-label={`${provider.provider_name}: mappings`} data-drawer="mapping">
      <div className="drawer-head">
        <h2>{provider.provider_name}</h2>
        <LoadTime ms={detail.data ? detail.ms : null} loading={detail.loading} />
        <button className="btn small-btn" onClick={onClose}>Close</button>
      </div>
      <ReadProblem error={detail.error} onRetry={detail.reload} />
      {d && (
        <div className="stack">
          <div className="card">
            <h3>Writer per field</h3>
            <div className="writer-grid">
              {Object.entries(writers).map(([m, w]) => <div key={m} className="writer"><span>{m}</span><Badge tone={writerTone(w)}>{writerLabel(w)}</Badge></div>)}
            </div>
          </div>
          {(canActivate || canRollback) && (
            <div className="card actions-card" data-platform-admin-actions>
              <h3>Platform Admin actions</h3>
              <p className="muted small">Each action needs a reason and is recorded with your account. A passing qualification never activates anything by itself.</p>
              {canActivate && <ActivateForm provider={provider} writers={writers} versions={versions} onDone={refresh} />}
              {canRollback && <RollbackForm provider={provider} writers={writers} onDone={refresh} />}
            </div>
          )}
          <MappingConfig provider={provider} access={access} controls={controls} onChanged={refresh} />
          <div className="card">
            <h3>Versions</h3>
            {versions.length === 0 ? <Empty>No mapping versions.</Empty> : versions.map(v => <VersionCard key={v.version} v={v} />)}
          </div>
          <div className="card">
            <h3>Activation history</h3>
            {history.length === 0 ? <Empty>Nothing activated or rolled back yet.</Empty> : (
              <ul className="history">
                {history.map(h => (
                  <li key={h.id}><strong>{h.action === 'activate' ? 'Activated' : h.action === 'rollback' ? 'Rolled back' : h.action}</strong> {h.module} v{h.version ?? '—'}
                    {h.previous_version ? ` (was v${h.previous_version})` : ''}{Array.isArray(h.legacy_switched_off) && h.legacy_switched_off.length ? ', legacy writer switched off' : ''} · {when(h.at)}
                    {h.reason && <div className="muted small">{h.reason}</div>}</li>
                ))}
              </ul>
            )}
          </div>
        </div>
      )}
    </div>
  )
}

function VersionCard({ v }) {
  const facts = qualificationFacts(v.qualification)
  return (
    <div className="version" data-version={v.version}>
      <div className="version-head">
        <strong>v{v.version}</strong>
        <Badge tone={STATE_TONE[v.state] || 'neutral'}>{v.state}</Badge>
        {Array.isArray(v.active_modules) && v.active_modules.length > 0 && <span className="muted small">active for {v.active_modules.join(', ')}</span>}
        <span className="muted small grow-right">by {v.created_by || '—'} · {when(v.created_at)}{v.qualified_at ? ` · qualified ${when(v.qualified_at)}` : ''}</span>
      </div>
      {v.reason && <p className="small">{v.reason}</p>}
      {facts.length > 0 && (
        <dl className="facts">
          {facts.map(f => <div key={f.label}><dt>{f.label}</dt><dd className={`${f.tone ? `tone-${f.tone}` : ''} ${f.mono ? 'mono' : ''}`}>{f.value}</dd></div>)}
        </dl>
      )}
      {v.qualification && <details className="small"><summary>Full qualification record</summary><pre>{JSON.stringify(v.qualification, null, 2)}</pre></details>}
      {v.source_ref && <p className="muted small mono">Source: {v.source_ref}</p>}
    </div>
  )
}


function ActivateForm({ provider, writers, versions, onDone }) {
  const modules = Object.keys(writers)
  const eligible = versions.filter(v => v.state === 'qualified' || v.state === 'active')
  const [module, setModule] = useState('')
  const [version, setVersion] = useState('')
  const [reason, setReason] = useState('')
  const [switchOff, setSwitchOff] = useState(false)
  const [confirm, setConfirm] = useState(false)
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState(null)
  const legacy = writers[module] === 'legacy_adapter'
  const ready = module && version && reasonOk(reason) && (!legacy || switchOff)

  async function go() {
    setBusy(true); setResult(null)
    try {
      const r = await rpc('admin_mapping_modules_v1', { p_action: 'activate', p_args: { provider_id: provider.provider_id, module, version: Number(version), reason: reason.trim(), switch_off_legacy: switchOff } })
      setResult(r?.activated ? { ok: true, text: `Activated ${module} v${version}.` } : { ok: false, text: `Not activated: ${r?.refused || 'the database refused it.'}` })
      if (r?.activated) { setConfirm(false); setReason(''); onDone() }
    } catch (e) { setResult({ ok: false, text: e.message }) }
    setBusy(false)
  }

  if (eligible.length === 0) return <p className="muted small">Activate: no qualified version to activate.</p>
  return (
    <form className="action-form" onSubmit={e => { e.preventDefault(); if (ready) setConfirm(true) }} data-control="mapping.activate">
      <h4>Activate a qualified version</h4>
      <div className="row">
        <label>Field<select value={module} onChange={e => { setModule(e.target.value); setConfirm(false) }} required>
          <option value="">Choose…</option>{modules.map(m => <option key={m} value={m}>{m} (now {writerLabel(writers[m])})</option>)}</select></label>
        <label>Version<select value={version} onChange={e => { setVersion(e.target.value); setConfirm(false) }} required>
          <option value="">Choose…</option>{eligible.map(v => <option key={v.version} value={v.version}>v{v.version} ({v.state})</option>)}</select></label>
      </div>
      {legacy && <label className="check"><input type="checkbox" checked={switchOff} onChange={e => setSwitchOff(e.target.checked)} /> The legacy adapter still writes {module}: switch it off in the same step</label>}
      <label>Reason<textarea rows={2} value={reason} onChange={e => { setReason(e.target.value); setConfirm(false) }} placeholder="Why, and the instruction or evidence it rests on" required /></label>
      {!confirm
        ? <button className="btn primary" disabled={!ready}>Review activation</button>
        : <div className="confirm" role="alert">
            <p>Activate <strong>{module} v{version}</strong> for <strong>{provider.provider_name}</strong>? From then on this mapping is the only writer for {module} there{legacy ? ', and the legacy adapter stops writing it' : ''}. You can roll it back.</p>
            <div className="row"><button type="button" className="btn primary" disabled={busy} onClick={go}>{busy ? 'Activating…' : 'Activate'}</button><button type="button" className="btn" onClick={() => setConfirm(false)}>Cancel</button></div>
          </div>}
      {result && <p role="status" className={`notice ${result.ok ? 'ok' : 'bad'}`}>{result.text}</p>}
    </form>
  )
}

function RollbackForm({ provider, writers, onDone }) {
  const active = Object.entries(writers).filter(([, w]) => String(w).startsWith('mapping:v')).map(([m]) => m)
  const [module, setModule] = useState('')
  const [reason, setReason] = useState('')
  const [confirm, setConfirm] = useState(false)
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState(null)
  const ready = module && reasonOk(reason)

  async function go() {
    setBusy(true); setResult(null)
    try {
      const r = await rpc('admin_mapping_modules_v1', { p_action: 'rollback', p_args: { provider_id: provider.provider_id, module, reason: reason.trim() } })
      setResult(r?.rolled_back ? { ok: true, text: `Rolled back ${module}.` } : { ok: false, text: `Not rolled back: ${r?.refused || 'the database refused it.'}` })
      if (r?.rolled_back) { setConfirm(false); setReason(''); onDone() }
    } catch (e) { setResult({ ok: false, text: e.message }) }
    setBusy(false)
  }

  if (active.length === 0) return <p className="muted small">Roll back: no field has an active mapping.</p>
  return (
    <form className="action-form" onSubmit={e => { e.preventDefault(); if (ready) setConfirm(true) }} data-control="mapping.rollback">
      <h4>Roll back a field</h4>
      <label>Field<select value={module} onChange={e => { setModule(e.target.value); setConfirm(false) }} required>
        <option value="">Choose…</option>{active.map(m => <option key={m} value={m}>{m} (now {writerLabel(writers[m])})</option>)}</select></label>
      <label>Reason<textarea rows={2} value={reason} onChange={e => { setReason(e.target.value); setConfirm(false) }} placeholder="Why it is rolled back" required /></label>
      {!confirm
        ? <button className="btn" disabled={!ready}>Review roll-back</button>
        : <div className="confirm" role="alert">
            <p>Roll back <strong>{module}</strong> at <strong>{provider.provider_name}</strong>? It returns to the version active before {writerLabel(writers[module])}, or to no mapping writer if there was none. The legacy adapter is not switched back on.</p>
            <div className="row"><button type="button" className="btn danger" disabled={busy} onClick={go}>{busy ? 'Rolling back…' : 'Roll back'}</button><button type="button" className="btn" onClick={() => setConfirm(false)}>Cancel</button></div>
          </div>}
      {result && <p role="status" className={`notice ${result.ok ? 'ok' : 'bad'}`}>{result.text}</p>}
    </form>
  )
}
