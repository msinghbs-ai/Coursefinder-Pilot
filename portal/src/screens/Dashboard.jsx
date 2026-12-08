import React, { useState } from 'react'
import { greeting } from '../lib/roles.js'
import { usePortal } from '../lib/portal.jsx'
import { useSaved } from '../lib/saved.js'
import { initials } from '../lib/format.js'
import { EXAMPLE_PROMPTS, SEARCH_HELP, CLEAR_CONFIRM, clearedText } from '../copy.js'
import { instantText, displayZone, tzLabel, zoneCity } from '../lib/time.js'  // s1471 S6a
import { rpc } from '../lib/api.js'
import { ProviderLogo } from '../components/ProviderLogo.jsx'

const key = id => `studysearch-portal-recent:${id || 'anon'}`
function readRecent(id) { try { const v = JSON.parse(localStorage.getItem(key(id)) || '[]'); return Array.isArray(v) ? v : [] } catch { return [] } }
// How many searches are kept and shown is a platform setting (portal.recent_searches_shown), read with the other portal settings.
function saveRecent(id, text, keep) {
  try { localStorage.setItem(key(id), JSON.stringify([text, ...readRecent(id).filter(x => x !== text)].slice(0, keep))) } catch { /* a light per-person convenience; ignored if the browser blocks storage */ }
}

// s1475 (S7c, S1-Portal-Admin-Config §24.8, decision P2; fixture unit U-S7C-CLEAR): Clear history, with a confirm step. The database removes the
// person's own recent-activity rows (public.portal_activity_clear_v1, S2-Build s1481; a proposal a colleague may be editing is kept) and returns the
// count; the recent searches this browser keeps are cleared too. Proposals, saved courses and reports are never touched.
function ClearHistory({ userId, onCleared }) {
  const [step, setStep] = useState('idle')  // idle | confirm | busy
  const [msg, setMsg] = useState('')
  function clear() {
    setStep('busy'); setMsg('')
    rpc('portal_activity_clear_v1')
      .then(r => { try { localStorage.removeItem(key(userId)) } catch { /* storage blocked: nothing kept here */ } setMsg(clearedText(r?.removed)); setStep('idle'); onCleared() })
      .catch(e => { setMsg(e.message); setStep('confirm') })
  }
  return (
    <div className="clear-history">
      {step === 'idle' && <button type="button" className="btn small" onClick={() => { setMsg(''); setStep('confirm') }}>Clear history</button>}
      {step !== 'idle' && (
        <div className="card confirm" role="group" aria-label="Clear history">
          <p>{CLEAR_CONFIRM}</p>
          <div className="actions">
            <button type="button" className="btn primary small" disabled={step === 'busy'} onClick={clear}>Clear history</button>
            <button type="button" className="btn small" disabled={step === 'busy'} onClick={() => setStep('idle')}>Cancel</button>
          </div>
        </div>
      )}
      {msg && <p className="muted small" role="status">{msg}</p>}
    </div>
  )
}

function SavedPanel() {
  const saved = useSaved(true)
  const shown = saved.compareMax ? saved.items.slice(0, saved.compareMax) : saved.items  // as many as the compare limit (a setting)
  return (
    <section className="card side-card" aria-labelledby="saved-h">
      <div className="side-card-head"><h2 id="saved-h">Saved courses</h2>{saved.items.length > 0 && <span className="tag tag-pink">{saved.items.length} saved</span>}</div>
      {saved.loading && <p className="muted">Loading…</p>}
      {saved.error && <p className="muted">{saved.error}</p>}
      {!saved.loading && !saved.error && shown.length === 0 && <p className="muted">Courses you save will be listed here.</p>}
      <ul className="mini">{shown.map(c => <li key={c.course_id}><ProviderLogo courseId={c.course_id} name={c.provider_name} size="sm" /><span><strong>{c.title}</strong><small>{c.provider_name}</small></span></li>)}</ul>
      <a className="btn" href="#/saved">Compare saved courses</a>
    </section>
  )
}

export default function Dashboard({ name, access, userId }) {
  const { settings } = usePortal()
  const keep = Number(settings.recent_searches_shown) || 0
  const [text, setText] = useState('')
  const [, redraw] = useState(0)
  const recent = readRecent(userId).slice(0, keep)
  const counsellor = access.kind === 'counsellor'

  function go(query) {
    const q = String(query || '').trim()
    if (!q) return
    if (keep > 0) saveRecent(userId, q, keep)
    redraw(n => n + 1)
    location.hash = `#/courses?q=${encodeURIComponent(q)}`
  }
  const today = instantText(new Date(), displayZone(), 'weekday')  // s1471 (S6a, FB-8A.01): the person's own date

  return (
    <div className="stack-lg">
      <div className="page-head">
        <h1>{greeting()}{name ? `, ${name}` : ''}</h1>
        <p className="muted">{access.label} · {today}</p>
        <TimezoneNote />
      </div>
      {/* s1480 (Mockup v2 board 9, point 2): the first tasks; Find courses and Create proposal need no student */}
      <nav className="task-row" aria-label="Start here">
        <a className="task-card" href="#/courses"><strong>Find courses</strong><span>Search in plain words. No student needed.</span></a>
        {counsellor && <a className="task-card" href="#/proposals/new"><strong>Create proposal</strong><span>Start a general proposal; attach a student profile later.</span></a>}
        {counsellor && <a className="task-card" href="#/proposals"><strong>Resume draft proposal</strong><span>Open your proposals and carry on.</span></a>}
        <a className="task-card" href="#/entry-requirements"><strong>Check entry requirements</strong><span>By the student’s country of education.</span></a>
      </nav>
      <section className="hero" aria-labelledby="find-h">
        <h2 id="find-h">Describe the course you want</h2>
        <form className="searchbar" onSubmit={e => { e.preventDefault(); go(text) }}>
          <input aria-label="Describe the course you want" placeholder="For example: Master of Data Science in Sydney under $45,000 a year" value={text} onChange={e => setText(e.target.value)} />
          <button className="btn accent">Search</button>
        </form>
        <p className="muted small search-help">{SEARCH_HELP}</p>
        <div className="chips" aria-label="Example searches">
          {EXAMPLE_PROMPTS.map(p => <button key={p} type="button" className="chip" onClick={() => go(p)}>{p}</button>)}
        </div>
      </section>
      <div className="dash-grid">
        <div className="stack-lg">
          <section aria-labelledby="pick-h">
            <h2 id="pick-h">Pick up where you left off</h2>
            {recent.length > 0
              ? <div className="card last"><span className="eyebrow">Last search</span><h3>{recent[0]}</h3><a className="btn primary" href={`#/courses?q=${encodeURIComponent(recent[0])}`}>Open results</a></div>
              : <p className="muted">Your last search will be remembered here, on this browser.</p>}
            <ClearHistory userId={userId} onCleared={() => redraw(n => n + 1)} />
          </section>
          <section aria-labelledby="recent-h">
            <h2 id="recent-h">Recent searches</h2>
            {recent.length
              ? <div className="chips">{recent.map(p => <button key={p} type="button" className="chip light" onClick={() => go(p)}>{p}</button>)}</div>
              : <p className="muted">Your recent searches will appear here.</p>}
          </section>
        </div>
        <aside className="stack-lg">
          <section className="card side-card" aria-labelledby="qs-h">
            <h2 id="qs-h">Quick start</h2>
            <div className="stack">
              <a className="btn primary" href="#/courses">Find a course</a>
              <a className="btn" href="#/providers">Universities &amp; Providers</a>
              <a className="btn" href="#/scholarships">Scholarships</a>
            </div>
          </section>
          {counsellor
            ? <SavedPanel />
            : <p className="notice">Your role is Viewer. You can browse courses, providers and scholarships. To save courses and compare them, ask a Platform Admin for the Counsellor role.</p>}
        </aside>
      </div>
    </div>
  )
}

// s1471 (S6a): "Times shown in Kathmandu time · Change"; the list is the database's (portal_timezones_v1), the choice is saved on the server
// s1845 (D-FB-TZ, Platform Admin 8 Dec 14:30): the default is the branch time zone (portal.default_timezone, Melbourne); a person's own choice overrides it
function TimezoneNote() {
  const { timezone, timezoneSource, setTimezone, defaultTimezone } = usePortal()
  const [open, setOpen] = useState(false)
  const [zones, setZones] = useState(null)
  const [err, setErr] = useState('')
  if (!timezone) return null
  const label = tzLabel(timezone)
  function show() { setOpen(true); if (!zones) rpc('portal_timezones_v1').then(z => setZones(Array.isArray(z) ? z : [])).catch(e => setErr(e.message)) }
  function choose(v) { setTimezone(v).then(() => { setOpen(false); setErr('') }).catch(e => setErr(e.message)) }
  return (
    <p className="muted small tz-note">
      Times shown in {timezoneSource === 'default_invalid' ? 'UTC (Portal default not set)' : `${label.split(',')[0]}${timezoneSource === 'default' ? ' (branch default)' : ''}`} · <button type="button" className="textlink" onClick={show}>Change</button>
      {open && (
        <select aria-label="Display time zone" value={timezoneSource === 'user' ? timezone : ''} onChange={e => choose(e.target.value)}>
          <option value="">{`Use the branch default${defaultTimezone ? ` (${zoneCity(defaultTimezone)})` : ''}`}</option>
          {(zones || []).map(z => <option key={z.name} value={z.name}>{z.name.replace(/_/g, ' ')} (UTC{z.utc_offset})</option>)}
        </select>
      )}
      {err && <span role="alert"> {err}</span>}
    </p>
  )
}
