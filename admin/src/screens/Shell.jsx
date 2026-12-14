import React, { useState } from 'react'
import { SCREENS, screenFor } from '../lib/screens.js'
import { canSee } from '../lib/access.js'
import NavMenu from '../components/NavMenu.jsx'
import { PrefsProvider, ThemeSwitch } from '../components/Prefs.jsx'
import Catalogue from './Catalogue.jsx'  // s1948 step 2: native Catalogue on C6
import InterimAccess from './InterimAccess.jsx'  // s1948: interim access replaces the placeholder
import Mappings from './Mappings.jsx'
import Jobs from './Jobs.jsx'
import PortalSettings from './PortalSettings.jsx'
import Users from './Users.jsx'
import SignInEmail from './SignInEmail.jsx'
import Branches from './Branches.jsx'
import Requests from './Requests.jsx'
import Freshness from './Freshness.jsx'
import Workflow from './Workflow.jsx'
import { Home, Roadblocks, UniversityFunnel, Playbooks, Exceptions, Onboarding, Learning, Digest } from './Autonomy.jsx'
import { Layer4Causes } from './Layer4.jsx'
import Rules from './Rules.jsx'
import Configuration from './Configuration.jsx'

const BUILT = {
  home: Home, roadblocks: Roadblocks, 'university-funnel': UniversityFunnel, playbooks: Playbooks, exceptions: Exceptions,
  onboarding: Onboarding, learning: Learning, digest: Digest,
  layer4: Layer4Causes, mappings: Mappings, jobs: Jobs, 'portal-settings': PortalSettings, users: Users,
  'sign-in': SignInEmail, branches: Branches, requests: Requests, maintenance: Freshness, workflow: Workflow,
  configuration: Configuration, rules: Rules,  // v7.2 PR-D D5
  courses: Catalogue, providers: Catalogue, scholarships: Catalogue,  // s1948 step 2: native Catalogue on C6
}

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
    <PrefsProvider userId={session?.user?.id}>
    <div className="shell">
      <aside className={`side ${menuOpen ? 'open' : ''}`}>
        <div className="brand-row">
          <div className="brand"><img src="/brand/study-square-logo-light.png" alt="Study Square" width="168" height="41" /><span>StudySearch Admin</span></div>
          <button className="menu-btn" aria-expanded={menuOpen} aria-controls="admin-nav" onClick={() => setMenuOpen(o => !o)}>{menuOpen ? 'Close' : 'Menu'}</button>
        </div>
        <NavMenu visible={visible} currentId={screen.id} onNavigate={() => setMenuOpen(false)} />
      </aside>
      <div className="main">
        <div className="top">
          <ThemeSwitch />
          <span className="who">{session?.user?.email}<span className="pill">{access.label}</span></span>
          <button className="btn small-btn" onClick={onSignOut}>Sign out</button>
        </div>
        <main className="content">
          {!allowed
            ? <div className="notice bad" role="alert">This screen needs a higher role than yours.</div>
            : Body ? <Body screen={screen} access={access} route={route} /> : <InterimAccess screen={screen} />}
        </main>
      </div>
    </div>
    </PrefsProvider>
  )
}
