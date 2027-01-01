import React, { useEffect, useState } from 'react'
import { rpc } from '../lib/api.js'
import { themeLabel } from '../lib/themes.js'
import { firstName } from '../lib/roles.js'
import { PortalProvider, usePortal } from '../lib/portal.jsx'
import Dashboard from './Dashboard.jsx'
import Courses from './Courses.jsx'
import EntryRequirements from './EntryRequirements.jsx'
import Providers from './Providers.jsx'
import Scholarships from './Scholarships.jsx'
import Saved from './Saved.jsx'
import Proposals from './Proposals.jsx'
import ProposalEditor from './ProposalEditor.jsx'
import ProposalSheet from './ProposalSheet.jsx'
import Reports from './Reports.jsx'
import { ExtLink } from '../components/ExtLink.jsx'

// Menu. Saved courses and Proposals belong to a Counsellor (rank 2 and above); a Viewer (rank 1) browses only.
// The database enforces the same rule on every call; this decides what the screen offers.
const NAV = [
  // s1480 (Mockup v2 board 1, point 4): Dashboard, Courses, Entry Requirements, Course Comparison with its count, Proposals, Universities &
  // Providers, Scholarships. Course Comparison is the saved shortlist and its side-by-side table (route /saved, unchanged).
  { to: '/', label: 'Dashboard' },
  { to: '/courses', label: 'Courses' },
  { to: '/entry-requirements', label: 'Entry Requirements' },
  { to: '/saved', label: 'Course Comparison', counsellor: true, count: 'saved' },
  { to: '/proposals', label: 'Proposals', counsellor: true },
  { to: '/providers', label: 'Universities & Providers' },
  { to: '/scholarships', label: 'Scholarships' },
  { to: '/reports', label: 'My reports', counsellor: true },  // Portal-ReportMissingValue (release 670)
]

const COUNSELLOR_ONLY = what => (
  <div className="empty"><strong>{what} are for Counsellors.</strong><p className="muted">Your role is Viewer. Ask a Platform Admin for the Counsellor role to save, compare and build proposals.</p><a className="btn" href="#/courses">Back to Courses</a></div>
)

// /proposals, /proposals/new, /proposals/<id> and /proposals/<id>/sheet
function proposalRoute(here) {
  const m = /^\/proposals(?:\/([^/]+))?(?:\/(sheet))?\/?$/.exec(here)
  return m ? { id: m[1] || '', sheet: m[2] === 'sheet' } : null
}

function Screen({ here, route, access, name, userId }) {
  const prop = proposalRoute(here)
  if (prop) {
    if (access.kind !== 'counsellor') return COUNSELLOR_ONLY('Proposals')
    if (!prop.id) return <Proposals />
    if (prop.sheet) return <ProposalSheet key={prop.id} id={prop.id} />
    return <ProposalEditor key={prop.id} id={prop.id} params={route.params} />
  }
  if (here === '/courses') return <Courses params={route.params} access={access} />
  if (here === '/entry-requirements') return <EntryRequirements access={access} />
  if (here === '/providers') return <Providers />
  if (here === '/scholarships') return <Scholarships />
  if (here === '/reports') return access.kind === 'counsellor' ? <Reports /> : COUNSELLOR_ONLY('Reports')
  if (here === '/saved') {
    return access.kind === 'counsellor'
      ? <Saved />
      : <div className="empty"><strong>Course Comparison is for Counsellors.</strong><p className="muted">Your role is Viewer. Ask a Platform Admin for the Counsellor role to save and compare courses.</p><a className="btn" href="#/courses">Back to Courses</a></div>
  }
  return <Dashboard name={name} access={access} userId={userId} />
}

export default function Shell({ session, context, access, loading, error, route, onSignOut }) {
  if (loading) return <div className="center-card"><p>Checking your access…</p></div>
  if (error) return <div className="center-card"><h1>StudySearch Portal</h1><p>{error}</p><button className="btn" onClick={onSignOut}>Sign out</button></div>
  if (!access.allowed) {
    return (
      <main className="center-card">
        <h1>No access yet</h1>
        <p>Your account is signed in, but it does not have a Counsellor or Viewer role. Ask a Platform Admin to give you one in Users and Roles.</p>
        <button className="btn" onClick={onSignOut}>Sign out</button>
      </main>
    )
  }
  const name = firstName(session.user, context)
  const nav = NAV.filter(n => !n.counsellor || access.kind === 'counsellor')
  const here = route.path
  return (
    <PortalProvider userId={context?.user_id}>
      <ShellFrame>
        <aside className="side">
          {/* s1480 (Mockup v2 board 1, point 1): the Study Square logo in the menu, with "StudySearch Portal" beneath */}
          {/* s1529: the logo is the portal setting brand_logo_url (Settings › Portal UI & Branding), the Study Square file until it is changed */}
          <div className="brand"><span className="brand-logo"><BrandLogo /></span><span className="brand-name">StudySearch Portal</span></div>
          <nav aria-label="Portal">
            {nav.map(n => <a key={n.to} href={`#${n.to}`} aria-current={here === n.to || (n.to !== '/' && here.startsWith(`${n.to}/`)) ? 'page' : undefined}>{n.label}{n.count === 'saved' && <SavedCount />}</a>)}
          </nav>
        </aside>
        <div className="main">
          <Announcement />
          <header className="top">
            <HeaderLinks />
            <ThemePicker />
            <span className="who">{name || 'Signed in'} <span className="pill">{access.label}</span></span>
            <button className="btn" onClick={onSignOut}>Sign out</button>
          </header>
          <div className="content"><Screen here={here} route={route} access={access} name={name} userId={context?.user_id} /><PortalFooter /></div>
        </div>
      </ShellFrame>
    </PortalProvider>
  )
}

// s1480 (Mockup v2): the shell carries the person's colour theme (saved on the server; the default is the first in the portal setting "themes")
function ShellFrame({ children }) {
  const { theme, settings } = usePortal()
  // s1529: the Study Square theme's two colours come from the portal settings brand_color_primary and brand_color_dark
  const hex = v => (typeof v === 'string' && /^#[0-9A-Fa-f]{6}$/.test(v) ? v : null)
  const style = theme === 'studysquare' && (hex(settings?.brand_color_dark) || hex(settings?.brand_color_primary))
    ? { ...(hex(settings.brand_color_dark) ? { '--indigo': settings.brand_color_dark } : {}), ...(hex(settings.brand_color_primary) ? { '--teal': settings.brand_color_primary } : {}) } : undefined
  const fav = settings?.brand_favicon_url
  useEffect(() => {
    if (typeof fav !== 'string' || !fav) return
    let link = document.querySelector('link[rel="icon"]')
    if (!link) { link = document.createElement('link'); link.rel = 'icon'; document.head.appendChild(link) }
    link.href = fav
  }, [fav])
  return <div className="shell" data-theme={theme || undefined} style={style}>{children}</div>
}

// s1529 (Settings › Portal UI & Branding): the logo, the announcement bar, header links and the footer, all from the portal settings
const safeLinks = v => (Array.isArray(v) ? v.filter(l => l && typeof l.label === 'string' && /^https:\/\//.test(String(l.url || ''))) : [])
function BrandLogo() {
  const { settings } = usePortal()
  const src = typeof settings?.brand_logo_url === 'string' && settings.brand_logo_url ? settings.brand_logo_url : '/brand/study-square-logo.png'
  return <img src={src} alt="Study Square, International Education Advisors" width="520" height="125" onError={e => { if (!e.currentTarget.src.endsWith('/brand/study-square-logo.png')) e.currentTarget.src = '/brand/study-square-logo.png' }} />
}
function Announcement() {
  const { settings } = usePortal()
  if (settings?.announcement_on !== true || !settings?.announcement_text) return null
  return <div className="announce" role="note">{settings.announcement_text}</div>
}
function HeaderLinks() {
  const { settings } = usePortal()
  const links = safeLinks(settings?.header_links)
  if (!links.length) return null
  return <nav className="head-links" aria-label="Links">{links.map((l, i) => <ExtLink key={i} href={l.url}>{l.label}</ExtLink>)}</nav>
}
function PortalFooter() {
  const { settings } = usePortal()
  const links = safeLinks(settings?.footer_links)
  if (!settings?.footer_text && !links.length) return null
  return <footer className="portal-foot"><span>{settings?.footer_text}</span>{links.map((l, i) => <ExtLink key={i} href={l.url}>{l.label}</ExtLink>)}</footer>
}

// s1480 (Mockup v2 board 2, point 2): one Theme control instead of colour dots, so the header fits at 412 px
function ThemePicker() {
  const { theme, themes, setTheme } = usePortal()
  const [err, setErr] = useState('')
  if (!themes || themes.length < 2) return null
  return (
    <label className="theme-pick"><span>Theme</span>
      <select aria-label="Colour theme" value={theme || themes[0]} onChange={e => setTheme(e.target.value).then(() => setErr('')).catch(x => setErr(x.message))}>
        {themes.map(code => <option key={code} value={code}>{themeLabel(code)}</option>)}
      </select>
      {err && <span role="alert" className="muted small"> {err}</span>}
    </label>
  )
}

// s1480 (Mockup v2 board 1, point 4): the Course Comparison count in the menu, the number of saved courses (the list the comparison is made from)
function SavedCount() {
  const [n, setN] = useState(null)
  useEffect(() => {
    let live = true
    const load = () => rpc('portal_saved_list_v1').then(r => { if (live) setN(Array.isArray(r?.items) ? r.items.length : null) }).catch(() => { if (live) setN(null) })
    load()
    window.addEventListener('portal-saved-changed', load)
    return () => { live = false; window.removeEventListener('portal-saved-changed', load) }
  }, [])
  return n ? <span className="nav-count" aria-label={`${n} saved`}>{n}</span> : null
}
