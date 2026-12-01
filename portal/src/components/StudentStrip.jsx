import React, { useEffect, useRef, useState } from 'react'
import { usePortal } from '../lib/portal.jsx'
import { MarketOptions, PinCountry, QuickCountries } from './ui.jsx'

// s1480 (S2-Portal-UI) introduced the student-country strip and its right-hand drawer; s1527 replaces both with the floating panel below.

// s1527 (S1 consolidated prompt Step 1.2; Mockup v2 board P2): the collapsible floating Student Profile. Collapsed it is one chip in the
// sticky search bar; expanded it floats over the results (a bottom sheet on a phone) without moving them or opening a full-height drawer.
// The pinned and priority countries (portal setting priority_source_countries: India, Nepal) come first. Expanding, collapsing, changing
// or removing the country never clears the search, the shortlist or a draft proposal: it changes only the student country (usePortal market).
export function StudentProfileChip() {
  const { market, setMarket, markets, priority } = usePortal()
  const [open, setOpen] = useState(false)
  const panel = useRef(null), chip = useRef(null)
  const name = market ? (markets.find(m => m.code === market)?.name || market) : ''
  useEffect(() => {
    if (!open) return undefined
    panel.current?.querySelector('button, select')?.focus()
    const onKey = e => { if (e.key === 'Escape') { e.stopPropagation(); setOpen(false); chip.current?.focus() } }
    const onDown = e => { if (panel.current && !panel.current.contains(e.target) && !chip.current?.contains(e.target)) setOpen(false) }
    addEventListener('keydown', onKey, true); addEventListener('mousedown', onDown)
    return () => { removeEventListener('keydown', onKey, true); removeEventListener('mousedown', onDown) }
  }, [open])
  return (
    <span className="sp-wrap">
      <button type="button" ref={chip} className={`sp-chip${market ? ' on' : ''}`} aria-expanded={open} aria-controls="student-profile-panel" onClick={() => setOpen(o => !o)}>
        <span aria-hidden="true">👤</span> {market ? `Student: ${name}` : 'Student profile'} <span aria-hidden="true">{open ? '▴' : '▾'}</span>
      </button>
      {open && (
        <div className="sp-float" id="student-profile-panel" role="dialog" aria-modal="false" aria-labelledby="sp-title" ref={panel}>
          <div className="sp-head"><strong id="sp-title">Student profile</strong>
            <button type="button" className="btn small" onClick={() => { setOpen(false); chip.current?.focus() }}>— Collapse</button></div>
          <p className="muted small">{market ? `Entry requirements and the match % use ${name}.` : 'General search: published requirements only, no individual assessment.'} Only the country is kept, never the student’s name or results.</p>
          <p className="field-label">Student’s country</p>
          <QuickCountries markets={markets} priority={priority} value={market} onPick={setMarket} label="Student country, quick select" />
          <label className="field"><span className="field-label">All countries (A to Z)</span>
            <select value={market} onChange={e => setMarket(e.target.value)}>
              <option value="">Not chosen (general search)</option>
              <MarketOptions markets={markets} priority={priority} />
            </select>
          </label>
          <PinCountry code={market} />
          <div className="actions">
            <button type="button" className="btn primary" onClick={() => { setOpen(false); chip.current?.focus() }}>{market ? `Use ${name}` : 'Done'}</button>
            {market && <button type="button" className="btn ghost ss-remove" onClick={() => setMarket('')}>Remove profile</button>}
          </div>
          <p className="muted small">Changing or removing keeps your results, shortlist and draft proposals.</p>
        </div>
      )}
    </span>
  )
}
