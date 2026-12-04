import React from 'react'
import { SECTIONS } from '../lib/screens.js'
import { frequentScreens, togglePin, openGroup, FREQUENT_MAX, FREQUENT_GROUP } from '../lib/nav.js'
import { usePrefs } from './Prefs.jsx'

// Simple menu (design v1.2, Platform Admin 4 Dec 11:40 and 11:42): "Frequent" (the person's pins, else their role's default) and
// "All screens", which shows every section the role may open. Each group (Frequent and every section) folds on its own, and only one
// group is open at a time, so the menu fits the window with no scroll bar. Showing All screens folds Frequent; hiding it reopens Frequent. A star pins or unpins a screen.
export default function NavMenu({ visible, currentId, onNavigate }) {
  const { prefs, update } = usePrefs()
  const nav = prefs.nav
  const save = next => update({ nav: next }) // remembered per person (Prefs.jsx)
  const frequent = frequentScreens(visible, nav.pins, currentId)
  const pinnedIds = new Set(frequentScreens(visible, nav.pins, null).map(s => s.id))
  const full = pinnedIds.size >= FREQUENT_MAX
  const sections = SECTIONS.filter(sec => sec && visible.some(s => s.section === sec))
  const top = visible.filter(s => !s.section) // Home: always one click away
  const current = visible.find(s => s.id === currentId)
  const toggle = group => save({ ...nav, open: openGroup(nav.open, group) })

  const link = (s, { star } = {}) => (
    <div className="nav-row" key={s.id}>
      <a href={`#${s.path}`} aria-current={s.id === currentId ? 'page' : undefined} data-screen={s.id} onClick={onNavigate}>
        <span className="nav-label">{s.label}</span>
        {s.current && <span className="nav-note">open now</span>}
        {s.state !== 'built' && <span className="nav-state" title={s.state === 'planned' ? 'Planned' : 'Being built'}>·</span>}
      </a>
      {star && (
        <button type="button" className={`pin ${pinnedIds.has(s.id) ? 'on' : ''}`} data-pin={s.id}
          aria-pressed={pinnedIds.has(s.id)} disabled={!pinnedIds.has(s.id) && full}
          title={pinnedIds.has(s.id) ? 'Remove from Frequent' : full ? `Frequent holds ${FREQUENT_MAX}; remove one first` : 'Add to Frequent'}
          aria-label={`${pinnedIds.has(s.id) ? 'Remove' : 'Add'} ${s.label} ${pinnedIds.has(s.id) ? 'from' : 'to'} Frequent`}
          onClick={() => save({ ...nav, pins: togglePin(nav.pins, s.id, visible) })}>{pinnedIds.has(s.id) ? '★' : '☆'}</button>
      )}
    </div>
  )

  const group = (key, label, items, { star = false, marker = false } = {}) => {
    const open = nav.open === key
    const id = `nav-group-${key.replace(/[^a-z0-9]+/gi, '-').toLowerCase()}`
    return (
      <div className={`nav-group ${open ? 'open' : ''}`} key={key} data-nav-group={key}>
        <button type="button" className="nav-group-head" aria-expanded={open} aria-controls={id} onClick={() => toggle(key)}>
          <span>{label}</span>
          <span className="nav-count">{marker && <span className="nav-here" title="The screen open now is in this section">●</span>}{items.length}<span aria-hidden="true">{open ? '▴' : '▾'}</span></span>
        </button>
        {open && <div id={id} className="nav-group-body">{items.map(s => link(s, { star }))}</div>}
      </div>
    )
  }

  return (
    <nav id="admin-nav" aria-label="Admin screens" data-nav="simple">
      {top.map(s => link(s))}
      {group(FREQUENT_GROUP, 'Frequent', frequent.filter(s => s.section || s.current))}
      <button type="button" className="nav-all" aria-expanded={nav.allOpen} data-nav-all
        onClick={() => save({ ...nav, allOpen: !nav.allOpen, open: nav.allOpen ? FREQUENT_GROUP : '' })}>
        <span>All screens ({visible.length})</span><span aria-hidden="true">{nav.allOpen ? 'Hide' : 'Show'}</span>
      </button>
      {nav.allOpen && (
        <div data-nav-all-list>
          {sections.map(sec => group(sec, sec, visible.filter(s => s.section === sec), { star: true, marker: current?.section === sec }))}
          {nav.pins.length > 0 && <button type="button" className="nav-reset" onClick={() => save({ ...nav, pins: [] })}>Reset Frequent to my role's default</button>}
        </div>
      )}
    </nav>
  )
}
