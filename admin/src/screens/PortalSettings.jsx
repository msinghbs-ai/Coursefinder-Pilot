import React, { useState } from 'react'
import { rpc, useRpc } from '../lib/api.js'
import { controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { ScreenHead, ReadProblem, Badge, Empty } from '../components/ui.jsx'
import { groupSettings, toText, fromText, current, same, drafted, isColour, COLOUR_RE } from '../lib/portalSettingsView.js'
import { when } from '../lib/format.js'

// Portal › Portal settings & branding (design v1.1 B09). Live backend: public.admin_portal_settings_v1 (s1529), Platform Admin only,
// checked on the server: get, draft_set, draft_discard, reset_section, publish (with a reason, kept in the audit). Changes are drafts
// until published; the preview reads the drafts. Nothing reaches the Portal until Publish.
const call = (action, args = {}) => rpc('admin_portal_settings_v1', { p_action: action, p_args: args })

export default function PortalSettings({ screen, access }) {
  const r = useRpc('admin_portal_settings_v1', { p_action: 'get', p_args: {} })
  const controls = useControlState()
  const canDraft = controlVisible('portal.draft', access, controls.state)
  const canPublish = controlVisible('portal.publish', access, controls.state)
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [note, setNote] = useState(null)
  const settings = r.data?.settings || []
  const pending = drafted(settings)
  const groups = groupSettings(settings)

  async function act(fn, okText) {
    setBusy(true); setNote(null)
    try { const res = await fn(); setNote({ ok: true, text: okText(res) }); r.reload() } catch (e) { setNote({ ok: false, text: e.message }) }
    setBusy(false)
  }

  return (
    <section className="stack" data-screen-body="portal-settings">
      <ScreenHead title={screen.title} summary={screen.summary} ms={r.data ? r.ms : null} loading={r.loading} onReload={r.reload} />
      <ReadProblem error={r.error} onRetry={r.reload} />
      {r.data && (
        <>
          <div className="ps-layout">
            <div className="stack">
              {groups.map(g => (
                <div className="card" key={g.code} data-section={g.code}>
                  <div className="card-head">
                    <h3>{g.label}</h3>
                    {canDraft && !g.virtual && <button className="btn small-btn" disabled={busy} data-control="portal.reset"
                      onClick={() => act(() => call('reset_section', { section: g.code }), res => `Defaults drafted for ${res?.drafted ?? 0} settings. Publish to apply them.`)}>Reset section</button>}
                  </div>
                  {g.code === 'pdf' && <p className="muted small">The Portal’s Student Proposal PDF. The disclaimer is live; header and footer text come with contract C14 (until then the header shows the brand name and the footer the counsellor’s contact).</p>}
                  {g.items.map(s => <SettingRow key={s.key} s={s} editable={canDraft} disabled={busy}
                    onSave={value => act(() => call('draft_set', { key: s.key, value }), () => `Draft saved: ${s.label}.`)} />)}
                </div>
              ))}
            </div>
            <Preview settings={settings} />
          </div>

          {note && <p role="status" className={`notice ${note.ok ? 'ok' : 'bad'}`}>{note.text}</p>}

          {canPublish && (
            <div className="publish-bar" data-control="portal.publish">
              <Badge tone={pending.length ? 'warn' : 'muted'}>{pending.length ? `Draft · ${pending.length} unpublished change${pending.length === 1 ? '' : 's'}` : 'No unpublished changes'}</Badge>
              <label className="grow"><span className="sr">Reason for this change</span>
                <input value={reason} onChange={e => setReason(e.target.value)} placeholder="Reason for this change (required, kept in the audit)" /></label>
              <button className="btn" disabled={busy || !pending.length} data-control="portal.draft"
                onClick={() => act(() => call('draft_discard', {}), res => `Discarded ${res?.discarded ?? 0} drafts.`)}>Discard draft</button>
              <button className="btn primary" disabled={busy || !pending.length || reason.trim().length < 4}
                onClick={() => act(() => call('publish', { reason: reason.trim() }), res => { setReason(''); return `Published ${res?.published ?? 0} change(s) to the Portal.` })}>Publish</button>
            </div>
          )}

          <div className="card">
            <h3>Audit</h3>
            {Array.isArray(r.data.audit) && r.data.audit.length ? (
              <ul className="history">{r.data.audit.map((a, i) => (
                <li key={i}><strong>{a.action}</strong> {a.target} · {a.by || '—'} · {when(a.at)}{a.detail?.reason && <div className="muted small">{a.detail.reason}</div>}</li>))}</ul>
            ) : <Empty>Nothing published from this screen yet.</Empty>}
          </div>
        </>
      )}
    </section>
  )
}

function SettingRow({ s, editable, disabled, onSave }) {
  const [text, setText] = useState(() => toText(s))
  const [on, setOn] = useState(() => Boolean(current(s)))
  const isDraft = s.draft !== null && s.draft !== undefined && !same(s.draft, s.value)
  const next = s.kind === 'boolean' ? on : fromText(s, text)
  const changed = !same(next, current(s))
  const colourBad = isColour(s) && s.kind === 'text' && !COLOUR_RE.test(String(next))
  const id = `ps-${s.key}`
  return (
    <div className="ps-row" data-setting={s.key}>
      <label htmlFor={id} className="ps-label"><span>{s.label}</span>{isDraft && <Badge tone="warn">draft</Badge>}</label>
      <div className="ps-field">
        {s.kind === 'boolean'
          ? <label className="check"><input id={id} type="checkbox" checked={on} disabled={!editable || disabled} onChange={e => setOn(e.target.checked)} /> {on ? 'On' : 'Off'}</label>
          : s.kind === 'list'
            ? <textarea id={id} rows={Math.min(4, Math.max(1, String(text).split('\n').length))} value={text} disabled={!editable || disabled} onChange={e => setText(e.target.value)} />
            : <span className="ps-inline">{isColour(s) && <span className="swatch" style={{ background: COLOUR_RE.test(String(next)) ? String(next) : 'transparent' }} aria-hidden="true" />}
                <input id={id} value={text} disabled={!editable || disabled} onChange={e => setText(e.target.value)} /></span>}
        {s.help && <span className="muted small">{s.help}</span>}
        {colourBad && <span className="small tone-bad">A colour is #RRGGBB.</span>}
        {editable && changed && <button className="btn small-btn" disabled={disabled || colourBad} onClick={() => onSave(next)}>Save draft</button>}
      </div>
    </div>
  )
}

// Live preview of the drafts (what the Portal will show once published). Values come from the settings, never the code.
function Preview({ settings }) {
  const v = key => current(settings.find(s => s.key === key))
  const primary = COLOUR_RE.test(String(v('brand_color_primary'))) ? v('brand_color_primary') : undefined
  const dark = COLOUR_RE.test(String(v('brand_color_dark'))) ? v('brand_color_dark') : undefined
  const logo = String(v('brand_logo_url') || '')
  return (
    <aside className="ps-preview" aria-label="Preview of the Portal with the drafts">
      <div className="pv-bar" style={{ background: dark, borderBottomColor: primary }}>
        {logo && <img src={logo} alt="Portal logo" onError={e => { e.currentTarget.style.display = 'none' }} />}
        <span>Preview · drafts</span>
      </div>
      {v('announcement_on') === true && <div className="pv-ann" style={{ borderLeftColor: primary }}>{v('announcement_text')}</div>}
      {v('disclaimer_banner_on') === true && <div className="pv-note">{v('disclaimer_banner_text')}</div>}
      <div className="pv-card">
        {v('match_pill') === true && <span className="pv-match" style={{ background: primary }}>92%</span>}
        <strong>Bachelor of Nursing</strong>
        <span className="muted small">Example provider</span>
        {v('cricos_badges') === true && <span className="badge">CRICOS 0000000</span>}
        <span className="badge">{v('fee_display') === 'total' ? 'A$… total' : v('fee_display') === 'both' ? 'A$… / yr · A$… total' : 'A$… / yr'}</span>
      </div>
      <p className="muted small pv-foot">{v('accuracy_notice')}</p>
      <p className="muted small pv-foot">{v('footer_text')}</p>
    </aside>
  )
}
