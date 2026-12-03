import React, { useState } from 'react'
import { SCREENS, screenFor } from '../lib/screens.js'
import { canSee } from '../lib/access.js'
import Placeholder from './Placeholder.jsx'
import Mappings from './Mappings.jsx'
import Jobs from './Jobs.jsx'

const BUILT = { mappings: Mappings, jobs: Jobs }

export default function Shell({ session, access, loading, error, route, onSignOut }) {
  const [menuOpen, setMenuOpen] = useState(false)
  if (loading) return <div className="center-card"><p>Checking your access…</p></div>
  if (error) return <div className="center-card"><h1>StudySearch Admin</h1><p role="alert">{error}</p><button className="btn" onClick={onSignOut}>Sign out</button></div>
  if (!access.allowed) {
    return (
      <div className="center-card" data-no-access>
        <h1>No access</h1>
        <p>Your account ({session?.user?.email}) has no Admin role. The Platform Admin manages roles in the current Admin (Users and Roles).</p>
        <button className="btn" onClick={onSignOut}>Sign out</button>
      </div>
    )
  }

  const visible = SCREENS.filter(s => canSee(access, s.minRank))
  const screen = screenFor(route.path) || SCREENS[0]
  const allowed = canSee(access, screen.minRank)
  const Body = BUILT[screen.id]

  return (
    <div className="shell">
      <aside className={`side ${menuOpen ? 'open' : ''}`}>
        <div className="brand-row">
          <div className="brand"><strong>StudySearch</strong><span>Admin</span></div>
          <button className="menu-btn" aria-expanded={menuOpen} aria-controls="admin-nav" onClick={() => setMenuOpen(o => !o)}>{menuOpen ? 'Close' : 'Menu'}</button>
        </div>
        <nav id="admin-nav" aria-label="Admin screens" onClick={() => setMenuOpen(false)}>
          {visible.map(s => (
            <a key={s.id} href={`#${s.path}`} aria-current={s.id === screen.id ? 'page' : undefined} data-screen={s.id}>
              <span className="nav-no">{s.order}</span><span className="nav-label">{s.label}</span>
              {s.state !== 'built' && <span className="nav-state" title={s.state === 'contract' ? 'Waiting for its data read' : 'Planned'}>{s.state === 'contract' ? '…' : '·'}</span>}
            </a>
          ))}
        </nav>
      </aside>
      <div className="main">
        <div className="top">
          <span className="who">{session?.user?.email}<span className="pill">{access.label}</span></span>
          <button className="btn small-btn" onClick={onSignOut}>Sign out</button>
        </div>
        <main className="content">
          {!allowed
            ? <div className="notice bad" role="alert">This screen needs a higher role than yours.</div>
            : Body ? <Body screen={screen} access={access} route={route} /> : <Placeholder screen={screen} />}
        </main>
      </div>
    </div>
  )
}
