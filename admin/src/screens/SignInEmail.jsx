import React, { useEffect, useMemo, useRef, useState } from 'react'
import { rpc, useRpc } from '../lib/api.js'
import { edge, useEdge } from '../lib/edge.js'
import { controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { ScreenHead, ReadProblem, Empty, Badge } from '../components/ui.jsx'
import { when } from '../lib/format.js'
import {
  TEMPLATE_KINDS, TOKENS, TOKEN_LABEL, sampleValues, previewDoc, linkProblems, templateProblems, deliveryProblems, reasonOk, EVENT_LABEL,
} from '../lib/signInView.js'

// Access › Sign-in & email (design v1.1 B11). Live backends (Platform Admin only, checked on the server):
// public.admin_auth_template_settings_read / _save(payload, reason): the sign-in address, the guide link, the Invite and Reset password emails;
// public.admin_email_delivery_read / _save(payload, reason): who sends them (Supabase or Resend), the sender and the write-only Resend key.
// Copying a save to Supabase Auth and sending a test go through the edge function admin-user-management (contract C12 until it accepts
// calls from this address). Per-app addresses and the Portal invitation (C8) wait on UI-D1 (PA-032).

export default function SignInEmail({ screen, access }) {
  const tpl = useRpc('admin_auth_template_settings_read', undefined)
  const dlv = useRpc('admin_email_delivery_read', undefined)
  const status = useEdge({ action: 'auth_templates_status' })
  const controls = useControlState()
  const can = id => controlVisible(id, access, controls.state)
  const ms = tpl.data && dlv.data ? Math.max(tpl.ms || 0, dlv.ms || 0) : null
  const reload = () => { tpl.reload(); dlv.reload(); status.reload() }

  return (
    <section className="stack" data-screen-body="sign-in">
      <ScreenHead title={screen.title} summary={screen.summary} ms={ms} loading={tpl.loading || dlv.loading} onReload={reload} />
      <ReadProblem error={tpl.error || dlv.error} onRetry={reload} />
      {status.error?.kind === 'missing' && (
        <p className="notice" data-backend-missing>
          <strong>Copy to Supabase Auth and test emails are not switched on yet.</strong> The user service does not accept calls from the new Admin yet (contract C12). Saving here works; until then, copy a save to Supabase Auth from Users &amp; roles › Links &amp; Email Templates in the current Admin.
        </p>
      )}
      {tpl.data && <Templates data={tpl.data} status={status.data} edgeOn={!status.error} can={can} onSaved={tpl.reload} />}
      {dlv.data && <Delivery data={dlv.data} status={status.data} edgeOn={!status.error} can={can} onSaved={() => { dlv.reload(); status.reload(); tpl.reload() }} />}
      {tpl.data && (
        <div className="card">
          <h3>Recent changes</h3>
          {Array.isArray(tpl.data.last_events) && tpl.data.last_events.length ? (
            <ul className="history">{tpl.data.last_events.map((e, i) => (
              <li key={i}><strong>{EVENT_LABEL[e.action] || e.action}</strong>{e.synced === true && <Badge tone="good">done</Badge>}{e.synced === false && <Badge tone="bad">not done</Badge>} · {when(e.at)}{e.reason && <div className="muted small">{e.reason}</div>}{e.note && e.note !== 'sent' && e.note !== 'synced' && <div className="muted small">{e.note}</div>}</li>))}</ul>
          ) : <Empty>No changes recorded.</Empty>}
        </div>
      )}
    </section>
  )
}

const copyOf = s => ({ site_url: s.site_url || '', guide_link: s.guide_link || '', templates: JSON.parse(JSON.stringify(s.templates || {})) })

function Templates({ data, status, edgeOn, can, onSaved }) {
  const saved = data.settings || {}
  const [form, setForm] = useState(() => copyOf(saved))
  const [kind, setKind] = useState('invite')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(null)
  const bodyRef = useRef(null)
  useEffect(() => { setForm(copyOf(saved)) }, [data]) // eslint-disable-line react-hooks/exhaustive-deps

  const editable = can('signin.templates')
  const t = form.templates[kind] || { subject: '', body: '' }
  const values = useMemo(() => sampleValues(form.site_url, form.guide_link), [form.site_url, form.guide_link])
  const doc = useMemo(() => previewDoc(t.body, values), [t.body, values])
  const problems = [...linkProblems(form), ...TEMPLATE_KINDS.flatMap(([k]) => templateProblems(k, form.templates[k]))]
  const dirty = JSON.stringify(form) !== JSON.stringify(copyOf(saved))

  const setT = (field, v) => setForm(f => ({ ...f, templates: { ...f.templates, [kind]: { ...f.templates[kind], [field]: v } } }))
  function insert(token) {
    const el = bodyRef.current, cur = t.body || '', text = `{{${token}}}`
    const a = el?.selectionStart ?? cur.length, b = el?.selectionEnd ?? cur.length
    setT('body', cur.slice(0, a) + text + cur.slice(b))
  }
  async function run(fn, okText) {
    setBusy(true); setNote(null)
    try { const res = await fn(); setNote({ ok: true, text: okText(res) }) } catch (e) { setNote({ ok: false, text: e.message }) }
    setBusy(false)
  }

  return (
    <>
      <div className="card stack" data-card="links">
        <h3>Where sign-in links land</h3>
        <div className="form-grid">
          <label>Sign-in address (site URL)<input value={form.site_url} disabled={!editable} onChange={e => setForm(f => ({ ...f, site_url: e.target.value }))} /></label>
          <label>Guide link<input value={form.guide_link} disabled={!editable} onChange={e => setForm(f => ({ ...f, guide_link: e.target.value }))} /></label>
        </div>
        <p className="muted small">
          Every invitation and password reset lands here today, a counsellor’s included. Landing by role (Portal for Viewer to Partner Manager, Admin for Curator and above) waits on the Platform Admin’s decision (PA-032) and contract C8; this address moves to the new Admin only once its Access screens are live and checked.
          {status?.login_url && <> The user service sends people to <code>{status.login_url}</code>.</>}
        </p>
      </div>

      <div className="card stack" data-card="templates">
        <div className="card-head">
          <h3>Emails</h3>
          <div className="seg" role="tablist" aria-label="Email">
            {TEMPLATE_KINDS.map(([k, label]) => <button key={k} role="tab" aria-selected={kind === k} className={kind === k ? 'on' : ''} onClick={() => setKind(k)}>{label}</button>)}
          </div>
        </div>
        <label>Subject<input value={t.subject} disabled={!editable} maxLength={200} onChange={e => setT('subject', e.target.value)} /></label>
        <div className="tpl-layout">
          <div className="stack">
            {editable && (
              <div className="chips" aria-label="Insert a token">
                {TOKENS.map(tok => <button key={tok} type="button" className="chip" onClick={() => insert(tok)} title={`Inserts {{${tok}}}`}>{TOKEN_LABEL[tok]}</button>)}
              </div>
            )}
            <label><span className="sr">Body (HTML)</span>
              <textarea ref={bodyRef} className="code-area" rows={16} value={t.body} disabled={!editable} onChange={e => setT('body', e.target.value)} spellCheck={false} /></label>
          </div>
          <div className="stack">
            <span className="muted small">Preview with sample values (runs no script)</span>
            <iframe title="Email preview" sandbox="" srcDoc={doc} className="tpl-preview" data-preview />
          </div>
        </div>
      </div>

      {problems.length > 0 && <ul className="problems">{problems.map(p => <li key={p}>{p}</li>)}</ul>}
      {note && <p role="status" className={`notice ${note.ok ? 'ok' : 'bad'}`}>{note.text}</p>}

      {editable && (
        <div className="publish-bar static" data-control="signin.templates">
          <Badge tone={dirty ? 'warn' : 'muted'}>{dirty ? 'Unsaved changes' : 'Saved'}</Badge>
          <label className="grow"><span className="sr">Reason for this change</span>
            <input value={reason} onChange={e => setReason(e.target.value)} placeholder="Reason for this change (required, kept in the log)" /></label>
          <button className="btn" disabled={busy || !dirty} onClick={() => { setForm(copyOf(saved)); setNote(null) }}>Undo changes</button>
          <button className="btn primary" disabled={busy || !dirty || problems.length > 0 || !reasonOk(reason)}
            onClick={() => run(() => rpc('admin_auth_template_settings_save', { p_payload: form, p_reason: reason.trim() }).then(res => { setReason(''); onSaved(); return res }),
              res => `Saved (${(res?.changed || []).join(', ') || 'no change'}). ${edgeOn ? 'Copy it to Supabase Auth so the emails use it.' : 'Copy it to Supabase Auth from the current Admin until C12 is released.'}`)}>Save links and emails</button>
        </div>
      )}

      {edgeOn && (can('signin.sync') || can('signin.test')) && (
        <div className="button-row">
          {can('signin.sync') && <button className="btn" disabled={busy || dirty} data-control="signin.sync"
            onClick={() => run(() => edge({ action: 'auth_templates_sync' }), res => (res?.synced ? 'Copied to Supabase Auth.' : `Not copied: ${String(res?.note || '').replace(/_/g, ' ')}. Supabase Auth keeps the previous emails.`))}>Copy to Supabase Auth</button>}
          {can('signin.test') && <button className="btn" disabled={busy || dirty} data-control="signin.test"
            onClick={() => run(() => edge({ action: 'auth_template_test', template: kind }), res => `Test sent to ${res?.sent_to || 'you'}.`)}>Send this email to me as a test</button>}
          {dirty && <span className="muted small">Save first: copying and testing use what is saved.</span>}
        </div>
      )}
    </>
  )
}

function Delivery({ data, status, edgeOn, can, onSaved }) {
  const saved = data.delivery || {}
  const pick = d => ({ email_provider: d.email_provider || 'supabase', sender_name: d.sender_name || '', from_email: d.from_email || '' })
  const [form, setForm] = useState(() => pick(saved))
  const [key, setKey] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(null)
  useEffect(() => { setForm(pick(saved)); setKey('') }, [data]) // eslint-disable-line react-hooks/exhaustive-deps

  const editable = can('signin.delivery')
  const problems = deliveryProblems(form, key)
  const dirty = JSON.stringify(form) !== JSON.stringify(pick(saved)) || key.trim() !== ''
  const set = (k, v) => setForm(f => ({ ...f, [k]: v }))

  async function run(fn, okText) {
    setBusy(true); setNote(null)
    try { const res = await fn(); setNote({ ok: true, text: okText(res) }) } catch (e) { setNote({ ok: false, text: e.message }) }
    setBusy(false)
  }

  return (
    <div className="card stack" data-card="delivery">
      <div className="card-head">
        <h3>Who sends the emails</h3>
        {status?.delivery?.effective && <Badge tone="info">Sending through {status.delivery.effective === 'resend' ? 'Resend' : 'Supabase'} now</Badge>}
      </div>
      <fieldset className="radio-row" disabled={!editable}>
        <legend className="sr">Provider</legend>
        {(data.providers || ['supabase', 'resend']).map(p => (
          <label key={p} className="check"><input type="radio" name="provider" checked={form.email_provider === p} onChange={() => set('email_provider', p)} /> {p === 'resend' ? 'Resend' : 'Supabase built-in'}</label>
        ))}
      </fieldset>
      <div className="form-grid">
        <label>Sender name<input value={form.sender_name} maxLength={80} disabled={!editable} onChange={e => set('sender_name', e.target.value)} /></label>
        <label>From email<input type="email" value={form.from_email} disabled={!editable} onChange={e => set('from_email', e.target.value)} /></label>
        <label>Resend API key{saved.key_saved && <span className="muted small"> · saved, ends {saved.key_hint} ({when(saved.key_saved_at)})</span>}
          <input type="password" autoComplete="off" value={key} disabled={!editable} placeholder={saved.key_saved ? 'Leave empty to keep the saved key' : 're_…'} onChange={e => setKey(e.target.value)} /></label>
      </div>
      <p className="muted small">The key is kept in Vault and is never shown again, here or anywhere else.</p>
      {problems.length > 0 && <ul className="problems">{problems.map(p => <li key={p}>{p}</li>)}</ul>}
      {note && <p role="status" className={`notice ${note.ok ? 'ok' : 'bad'}`}>{note.text}</p>}
      {editable && (
        <div className="publish-bar static" data-control="signin.delivery">
          <label className="grow"><span className="sr">Reason for this change</span>
            <input value={reason} onChange={e => setReason(e.target.value)} placeholder="Reason for this change (required, kept in the log)" /></label>
          <button className="btn primary" disabled={busy || !dirty || problems.length > 0 || !reasonOk(reason)}
            onClick={() => run(() => rpc('admin_email_delivery_save', { p_payload: { ...form, resend_api_key: key.trim() || undefined }, p_reason: reason.trim() }).then(res => { setReason(''); onSaved(); return res }),
              res => `Saved (${(res?.changed || []).join(', ') || 'no change'}).`)}>Save sender</button>
          {edgeOn && can('signin.test') && <button className="btn" disabled={busy || dirty} data-control="signin.test"
            onClick={() => run(() => edge({ action: 'auth_template_test', template: 'recovery', via: 'resend' }), res => `Test sent through Resend to ${res?.sent_to || 'you'} from ${res?.from || 'the saved sender'}.`)}>Send a test through Resend</button>}
        </div>
      )}
      <p className="muted small">Last saved {when(saved.updated_at)}.</p>
    </div>
  )
}
