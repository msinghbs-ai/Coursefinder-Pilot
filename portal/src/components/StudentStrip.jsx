import React, { useRef, useState } from 'react'
import { usePortal } from '../lib/portal.jsx'
import { useDialog } from './DetailDrawer.jsx'
import { MarketOptions, PinCountry, QuickCountries } from './ui.jsx'

// s1480 (S2-Portal-UI; Mockup v2 boards 1, 1b, 2 and 2b as revised by V3-03/V3-03c, approved by the Platform Admin 1 Dec 2026 21:20):
// the student-country strip on Courses. It shows the active student's country of education, or says the search is general, and opens a
// panel (a drawer on a desktop, a bottom sheet on a phone) to choose it: the quick-select chips first (pins, then the priority countries),
// then every country A to Z. It is the same student country Course details and Entry Requirements use (usePortal market), so changing it
// here changes it there. It holds the country only: no name, qualification or result is asked for or kept (privacy gate; G2 is held).
export function StudentStrip() {
  const { market, setMarket, markets, priority } = usePortal()
  const [open, setOpen] = useState(false)
  const box = useRef(null), closer = useRef(null)
  const close = () => setOpen(false)
  useDialog(open ? 'student-country' : null, close, box, closer)
  const name = market ? (markets.find(m => m.code === market)?.name || market) : ''
  return (
    <>
      <section className={`student-strip${market ? ' on' : ''}`} aria-label="Student profile">
        {market ? (
          <p className="ss-text"><strong>Student profile:</strong> <span className="ss-chip">Country of education: {name}</span>
            <span className="muted small ss-note">Entry requirements in Course details are shown for {name}.</span></p>
        ) : (
          <p className="ss-text"><strong>No student profile</strong> <span className="muted ss-note">General search: published requirements only, no individual assessment.</span></p>
        )}
        <span className="actions ss-actions">
          <button type="button" className="btn small" aria-haspopup="dialog" onClick={() => setOpen(true)}>{market ? 'Change country' : '+ Add student country'}</button>
          {market && <button type="button" className="btn small ghost ss-remove" onClick={() => setMarket('')}>Remove</button>}
        </span>
      </section>
      {open && (
        <div className="drawer-backdrop ss-backdrop" onMouseDown={e => { if (e.target === e.currentTarget) close() }}>
          <aside className="drawer ss-panel" role="dialog" aria-modal="true" aria-labelledby="ss-title" ref={box}>
            <header className="drawer-head">
              <div className="drawer-top">
                <h2 id="ss-title">Student profile (optional)</h2>
                <button type="button" className="btn drawer-close" ref={closer} onClick={close} aria-label="Close student profile">×</button>
              </div>
              <p className="muted small">Removing it keeps your search, saved courses and proposal. Only the country is kept, never the student’s name or results.</p>
            </header>
            <div className="drawer-body stack">
              <div>
                <p className="field-label">Country of education</p>
                <QuickCountries markets={markets} priority={priority} value={market} onPick={setMarket} label="Country of education, quick select" />
                <p className="muted small">Order: your pinned countries, then the countries set by the Platform Admin. Every country is in the list below.</p>
              </div>
              <label className="field"><span className="field-label">Show all countries (A to Z)</span>
                <select value={market} onChange={e => setMarket(e.target.value)}>
                  <option value="">Not chosen (general search)</option>
                  <MarketOptions markets={markets} priority={priority} />
                </select>
              </label>
              <PinCountry code={market} />
              <div className="actions">
                <button type="button" className="btn primary" onClick={close}>{market ? `Use ${name}` : 'Done'}</button>
                {market && <button type="button" className="btn ghost ss-remove" onClick={() => { setMarket(''); close() }}>Remove profile</button>}
              </div>
            </div>
          </aside>
        </div>
      )}
    </>
  )
}
