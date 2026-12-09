import React, { useEffect, useMemo, useState } from 'react'
import { rpc, useRpc } from '../lib/api.js'
import { controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { ScreenHead, ReadProblem, Empty, Badge, Stat } from '../components/ui.jsx'
import { when, num } from '../lib/format.js'
import { editorFor, toDraft, fromDraft, valueText, groupRules, fieldTitle, reasonOk } from '../lib/rulesView.js'

// Configuration › Rules (v7.2 PR-D D5; Rule 0 item 2: readers are rule sets, not code). Every reader rule key with its value for every
// university and each university's own value, read live (public.admin_reader_rules_v1). The Platform Admin sets a value, for every university
// or for one, with a reason (public.admin_reader_rule_set_v1 → security.reader_rule_set_v1, which checks the value and records the change).
// A setting changed here takes effect at the reader's next read: no pull request, no deploy.
export default function Rules({ screen, access }) {
  const read = useRpc('admin_reader_rules_v1', undefined)
  const controls = useControlState()
  const [filter, setFilter] = useState('')
  const [edit, setEdit] = useState(null) // { rule, scope, provider }
  const rules = Array.isArray(read.data?.rules) ? read.data.rules : []
  const groups = useMemo(() => groupRules(rules, filter), [rules, filter])
  const canSet = Boolean(read.data?.can_manage) && controlVisible('rules.set', access, controls.state)
  const overrides = rules.reduce((n, r) => n + (r.providers || []).length, 0)

  return (
    <section className="stack" data-screen-body="rules">
      <ScreenHead title={screen.title} summary={screen.summary} ms={read.data ? read.ms : null} loading={read.loading} onReload={read.reload} />
      <ReadProblem error={read.error} onRetry={read.reload} />
      {read.data && (
        <>
          <div className="stats">
            <Stat label="Rule keys" value={num(rules.length)} />
            <Stat label="Set for every university" value={num(rules.filter(r => r.global).length)} />
            <Stat label="Set for one university" value={num(overrides)} />
          </div>
          <p className="muted small">A reader rule says how a page is read: the words, patterns, years and periods it accepts. A university's own value is used before the value for every university. A change here applies at the next read, with no release.{canSet ? '' : ' Only the Platform Admin changes a rule.'}</p>
          <div className="toolbar">
            <label className="grow"><span className="sr">Find a rule</span>
              <input type="search" placeholder="Find a rule, field or university" value={filter} onChange={e => setFilter(e.target.value)} />
            </label>
          </div>
          {groups.length === 0 ? <Empty>No rule matches.</Empty> : groups.map(g => (
            <div className="card" key={g.field} data-rules-field={g.field}>
              <h3>{fieldTitle(g.field)}</h3>
              <div className="table-wrap">
                <table className="grid" data-table="rules">
                  <thead><tr><th>Rule</th><th>Every university</th><th>Universities with their own value</th>{canSet && <th><span className="sr">Change</span></th>}</tr></thead>
                  <tbody>
                    {g.rules.map(r => (
                      <tr key={`${r.field}.${r.key}`} data-rule={`${r.field}.${r.key}`}>
                        <td data-label="Rule"><strong>{r.label || r.key}</strong> <span className="muted small">{r.key}{r.unit ? ` · ${r.unit}` : ''}</span>
                          {r.help && <div className="muted small">{r.help}</div>}
                          {r.used_by && <div className="muted small">Used by {r.used_by}</div>}</td>
                        <td data-label="Every university">{r.global ? <><code className="rule-value">{valueText(r.kind, r.global.value)}</code>
                          <div className="muted small">{when(r.global.set_at)}{r.global.reason ? ` · ${r.global.reason}` : ''}</div></> : <Badge tone="warn">Not set</Badge>}</td>
                        <td data-label="Universities with their own value">{(r.providers || []).length === 0 ? <span className="muted">—</span> : (
                          <ul className="plain">{r.providers.map(p => (
                            <li key={p.provider_id}><strong>{p.provider || p.provider_id}</strong>: <code className="rule-value">{valueText(r.kind, p.value)}</code>
                              {canSet && <> <button className="link inline" onClick={() => setEdit({ rule: r, scope: 'provider', provider: { id: p.provider_id, name: p.provider }, value: p.value })}>Change</button></>}
                              <div className="muted small">{when(p.set_at)}{p.reason ? ` · ${p.reason}` : ''}</div></li>
                          ))}</ul>)}</td>
                        {canSet && <td className="nowrap">
                          <button className="btn small-btn" onClick={() => setEdit({ rule: r, scope: 'global', provider: null, value: r.global?.value })} data-rule-edit="global">Change for every university</button>{' '}
                          <button className="btn small-btn" onClick={() => setEdit({ rule: r, scope: 'provider', provider: null, value: r.global?.value })} data-rule-edit="provider">Set for one university</button></td>}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            </div>
          ))}
        </>
      )}
      {edit && <RuleEditor key={`${edit.rule.field}.${edit.rule.key}.${edit.scope}.${edit.provider?.id || ''}`} edit={edit} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); read.reload() }} />}
    </section>
  )
}

function RuleEditor({ edit, onClose, onSaved }) {
  const { rule, scope } = edit
  const kind = editorFor(rule.kind)
  const [draft, setDraft] = useState(() => toDraft(rule.kind, edit.value))
  const [provider, setProvider] = useState(edit.provider)
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState('')
  const checked = fromDraft(rule, draft)
  const ready = !checked.error && reasonOk(reason) && (scope === 'global' || provider?.id)
  const save = async () => {
    setBusy(true); setMsg('')
    try {
      await rpc('admin_reader_rule_set_v1', { p_scope: scope, p_provider: scope === 'provider' ? provider.id : null, p_field: rule.field, p_key: rule.key, p_value: checked.value, p_reason: reason.trim() })
      onSaved()
    } catch (e) { setMsg(e.message || 'Not saved.') } finally { setBusy(false) }
  }
  return (
    <div className="drawer" role="dialog" aria-label={`Change ${rule.label || rule.key}`} data-drawer="rule">
      <div className="drawer-head">
        <h2>{rule.label || rule.key}</h2>
        <button className="btn small-btn" onClick={onClose}>Close</button>
      </div>
      <div className="stack">
        <p className="muted small">{scope === 'global' ? 'For every university that has no value of its own.' : 'For one university only; it is used before the value for every university.'}</p>
        {rule.help && <p className="muted small">{rule.help}</p>}
        {scope === 'provider' && <ProviderPick value={provider} onChange={setProvider} />}
        {kind === 'choice' && (
          <label><span>Value</span>
            <select value={draft} onChange={e => setDraft(e.target.value)} data-rule-input>
              <option value="">Choose…</option>
              {(rule.allowed || []).map(a => <option key={a} value={a}>{a}</option>)}
            </select></label>
        )}
        {kind === 'lines' && (
          <label><span>One entry a line{Array.isArray(rule.allowed) ? `, in order (allowed: ${rule.allowed.join(', ')})` : ''}</span>
            <textarea rows={8} value={draft} onChange={e => setDraft(e.target.value)} data-rule-input spellCheck={false} /></label>
        )}
        {kind === 'pair' && (
          <div className="row"><label><span>From</span><input type="number" value={draft[0]} onChange={e => setDraft([e.target.value, draft[1]])} data-rule-input /></label>
            <label><span>To</span><input type="number" value={draft[1]} onChange={e => setDraft([draft[0], e.target.value])} /></label></div>
        )}
        {kind === 'json' && (
          <label><span>Value (JSON)</span><textarea rows={8} value={draft} onChange={e => setDraft(e.target.value)} data-rule-input spellCheck={false} /></label>
        )}
        {checked.error && <p className="muted small" role="status" data-rule-check>{checked.error}</p>}
        <label><span>Reason (recorded with your account)</span>
          <input value={reason} onChange={e => setReason(e.target.value)} placeholder="Why this changes" data-rule-reason /></label>
        <div className="row">
          <button className="btn primary" disabled={!ready || busy} onClick={save} data-rule-save>{busy ? 'Saving…' : 'Save rule'}</button>
          <button className="btn" onClick={onClose}>Cancel</button>
        </div>
        {msg && <p className="notice bad" role="alert">{msg}</p>}
      </div>
    </div>
  )
}

// A university for a rule of its own: searched on the server among every provider (s930: no list written here, no cut subset)
function ProviderPick({ value, onChange }) {
  const [q, setQ] = useState('')
  const [hits, setHits] = useState(null)
  useEffect(() => {
    if (value || q.trim().length < 2) { setHits(null); return undefined }
    let live = true
    const t = setTimeout(() => {
      rpc('admin_adapter_builder_basics', { p_action: 'search', p_args: { q: q.trim() } })
        .then(d => { if (live) setHits(Array.isArray(d?.providers) ? d.providers : []) })
        .catch(() => { if (live) setHits([]) })
    }, 250)  // fixed: typing pause before a search (a screen behaviour, not an operating value)
    return () => { live = false; clearTimeout(t) }
  }, [q, value])
  if (value?.id) return <p data-rule-provider>University: <strong>{value.name || value.id}</strong> <button className="link inline" onClick={() => onChange(null)}>Change</button></p>
  return (
    <div>
      <label><span>University</span><input type="search" value={q} onChange={e => setQ(e.target.value)} placeholder="Type at least two letters" data-rule-provider-search /></label>
      {hits && (hits.length ? <ul className="plain">{hits.map(p => <li key={p.provider_id}><button className="link inline" onClick={() => onChange({ id: p.provider_id, name: p.name })}>{p.name}</button> <span className="muted small">{p.country}</span></li>)}</ul>
        : <p className="muted small">No university matches.</p>)}
    </div>
  )
}
