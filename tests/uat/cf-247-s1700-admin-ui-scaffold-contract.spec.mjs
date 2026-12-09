// Guards: D38 new lightweight Admin UI (Platform Admin 4 Dec 2026 10:21; SS-Admin-UI start pack §3): separate Worker studysearch-admin in admin/, same sign-in and roles, public key only, no legacy controls, purpose-built reads; Platform Admin 4 Dec 2026 13:12: users carry a name and branch, the Proposal PDF's header, disclaimer and footer are managed from the Admin, and reported data gaps arrive in one Requests inbox; COORD-310 records the signed University funnel.
// CF-247 s1700: the new Admin is its own app and Worker in admin/, beside the current Admin (repository root) and the Portal (portal/), and changes neither.
// It reads only small purpose-built RPCs (never the heavy admin_read operations), registers every control against the formalised object it drives,
// and leaves every role decision to the database as well as the screen.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import path from 'node:path'

const read = (p) => fs.readFileSync(p, 'utf8')
const walk = (dir) => fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => (e.name === 'node_modules' || e.name === 'dist' ? [] : e.isDirectory() ? walk(path.join(dir, e.name)) : [path.join(dir, e.name)]))
const strip = (s) => s.replace(/\/\*[\s\S]*?\*\//g, '').replace(/^\s*\/\/.*$/gm, '')
const sources = () => walk('admin/src').filter((f) => /\.(jsx?|css)$/.test(f))

test('the new Admin is a separate Worker; the current Admin and the Portal are untouched', () => {
  const admin = JSON.parse(strip(read('admin/wrangler.jsonc')))
  expect(admin.name).toBe('studysearch-admin')
  expect(admin.assets.not_found_handling).toBe('single-page-application')
  expect(JSON.parse(strip(read('wrangler.jsonc'))).name).toBe('coursefinder-pilot')
  expect(JSON.parse(strip(read('portal/wrangler.jsonc'))).name).toBe('studysearch-portal')
  expect(JSON.parse(read('admin/package.json')).name).toBe('studysearch-admin')
  for (const lock of ['admin/package-lock.json', 'package-lock.json', 'portal/package-lock.json']) expect(fs.existsSync(lock), `never create ${lock}`).toBe(false)
})

test('the browser holds only the publishable key and the Supabase address', () => {
  for (const f of walk('admin').filter((f) => /\.(jsx?|html|jsonc?|css)$/.test(f) && !f.endsWith('package.json'))) {
    const text = read(f)
    expect(text, f).not.toMatch(/service[_-]?role/i)
    expect(text, f).not.toMatch(/SUPABASE_SERVICE|sb_secret_[A-Za-z0-9]/)
    expect(text, f).not.toMatch(/eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}/)
    expect(text, f).not.toContain('coursefinder-demo')
  }
  const client = read('admin/src/lib/supabase.js')
  expect(client).toContain('VITE_SUPABASE_PUBLISHABLE_KEY')
  expect(client).not.toContain('VITE_SUPABASE_ANON_KEY')
})

test('access follows the database role rank; actions are the Platform Admin\'s', async () => {
  const { adminAccess, canSee, ADMIN_ENTRY_RANK, PIM_ADMIN_RANK, PLATFORM_ADMIN_RANK } = await import('../../admin/src/lib/access.js')
  expect([ADMIN_ENTRY_RANK, PIM_ADMIN_RANK, PLATFORM_ADMIN_RANK]).toEqual([3, 5, 6])
  expect(adminAccess(null).allowed).toBe(false)
  expect(adminAccess({ authenticated: false, role_rank: 6 }).allowed).toBe(false)
  expect(adminAccess({ authenticated: true, role: 'counsellor', role_rank: 2 }).allowed).toBe(false)
  expect(adminAccess({ authenticated: true, role: 'curator', role_rank: 3 })).toMatchObject({ allowed: true, isPlatformAdmin: false })
  expect(adminAccess({ authenticated: true, role: 'pim_admin', role_rank: 5 })).toMatchObject({ allowed: true, label: 'PIM Admin', isPlatformAdmin: false })
  expect(adminAccess({ authenticated: true, role: 'platform_admin', role_rank: 6 })).toMatchObject({ allowed: true, isPlatformAdmin: true })
  expect(canSee(adminAccess({ authenticated: true, role_rank: 3 }), PIM_ADMIN_RANK)).toBe(false)
})

test('design v1.1: the catalogue, the control plane, the Portal and access are registered, each screen with its own small read', async () => {
  const { SCREENS, SECTIONS } = await import('../../admin/src/lib/screens.js')
  expect(SCREENS.length).toBe(39)  // v7.2 PR-D D5 (9 Dec 2026): Configuration (one home) added; Rules was already registered
  expect(new Set(SCREENS.map((s) => s.path)).size).toBe(SCREENS.length)
  expect(new Set(SCREENS.map((s) => s.id)).size).toBe(SCREENS.length)
  for (const s of SCREENS) expect(SECTIONS, s.id).toContain(s.section)
  const labels = (section) => SCREENS.filter((s) => s.section === section).map((s) => s.label)
  // the catalogue as the current Admin has it (src/nav-map.js SECTIONS 'Catalogue')
  expect(labels('Catalogue')).toEqual(['Courses', 'Providers', 'Provider contacts', 'Scholarships', 'Entry requirements', 'Rankings & statistics', 'Destination data', 'Reference data'])
  expect(SCREENS.find(s => s.id === 'university-funnel')).toMatchObject({
    section: 'Autonomy', path: '/university-funnel', minRank: 6, reads: ['admin_university_funnel_v1'],
  })
  expect(labels('Portal')).toEqual(['Portal settings & branding', 'Branches & teams'])
  expect(labels('Access')).toEqual(['Users & roles', 'Sign-in & email'])
  // v7.2 PR-D D5 (9 Dec 2026): the configuration homes moved into one Configuration section
  for (const id of ['mappings', 'jobs', 'layer4', 'sources', 'routes', 'rules', 'workflow']) expect(SCREENS.find((s) => s.id === id)?.section, id).toBe('Configuration')
  for (const id of ['requests', 'maintenance', 'countries']) expect(SCREENS.find((s) => s.id === id)?.section, id).toBe('Control plane')
  for (const s of SCREENS) {
    expect(['built', 'ready', 'contract', 'planned'], s.id).toContain(s.state)
    if (s.state === 'contract') expect(s.contract, s.id).toMatch(/^C\d+$/)
    if (s.contract) expect(s.contract, s.id).toMatch(/^C\d+$/)
    if (s.state !== 'planned' && !['reference', 'configuration'].includes(s.id)) expect(s.reads.length, s.id).toBeGreaterThan(0)  // PR-D D5: the Configuration page lists the register itself
    for (const r of s.reads) expect(r, `${s.id} must not use the heavy admin_read`).not.toBe('admin_read')
    expect(s.from, s.id).toBeTruthy()
  }
  // access and Portal settings stay with the Platform Admin, as in the current Admin
  for (const id of ['users', 'sign-in', 'portal-settings', 'branches']) expect(SCREENS.find((s) => s.id === id).minRank, id).toBe(6)
})

test('simple menu (design v1.2): a short Frequent list per role, All screens on demand, folding sections one at a time, pins kept to screens the role may open', async () => {
  const { SCREENS } = await import('../../admin/src/lib/screens.js')
  const { frequentScreens, togglePin, FREQUENT_DEFAULT, FREQUENT_MAX, FREQUENT_DEFAULT_MAX } = await import('../../admin/src/lib/nav.js')
  const { canSee } = await import('../../admin/src/lib/access.js')
  const visibleFor = (rank) => SCREENS.filter((s) => canSee({ allowed: true, rank }, s.minRank))
  for (const id of FREQUENT_DEFAULT) expect(SCREENS.map((s) => s.id), id).toContain(id)
  expect(frequentScreens(visibleFor(6), [], null).map((s) => s.id)).toEqual(['home', 'courses', 'providers', 'scholarships', 'layer4', 'mappings', 'jobs', 'users'])
  expect(frequentScreens(visibleFor(5), [], null).map((s) => s.id)).toEqual(['home', 'courses', 'providers', 'scholarships', 'layer4', 'mappings', 'jobs'])
  expect(frequentScreens(visibleFor(3), [], null).map((s) => s.id)).toEqual(['home', 'courses', 'providers', 'scholarships', 'layer4'])
  for (const r of [3, 4, 5, 6]) expect(frequentScreens(visibleFor(r), [], null).length).toBeLessThanOrEqual(FREQUENT_DEFAULT_MAX)
  // the screen open now is shown even when it is not frequent
  expect(frequentScreens(visibleFor(6), [], 'sign-in').at(-1)).toMatchObject({ id: 'sign-in', current: true })
  // a pin for a screen the role cannot open never shows
  expect(frequentScreens(visibleFor(3), ['users', 'courses'], null).map((s) => s.id)).toEqual(['courses'])
  // pinning starts from the role default, adds at the end, stops at the maximum, and unpins
  const v6 = visibleFor(6)
  const p1 = togglePin([], 'evidence', v6)
  expect(p1.length).toBe(FREQUENT_DEFAULT_MAX + 1)
  expect(p1.at(-1)).toBe('evidence')
  let full = p1
  for (const id of ['sources', 'consumers', 'branches']) full = togglePin(full, id, v6)
  expect(full.length).toBe(FREQUENT_MAX)
  const p2 = togglePin(togglePin([], 'jobs', v6), 'evidence', v6)
  expect(p2.at(-1)).toBe('evidence')
  expect(togglePin(p2, 'evidence', v6)).not.toContain('evidence')
  // folding: one group open at a time; clicking the open group closes it
  const { openGroup, FREQUENT_GROUP } = await import('../../admin/src/lib/nav.js')
  expect(openGroup(FREQUENT_GROUP, 'Catalogue')).toBe('Catalogue')
  expect(openGroup('Catalogue', 'Catalogue')).toBe('')
  const menu = read('admin/src/components/NavMenu.jsx')
  expect(menu).toContain('nav-group-head')
  expect(menu).toContain('All screens')
  expect(menu).toContain('aria-expanded')
})

test('light and dark mode (Platform Admin 4 Dec 11:49): chosen per person, remembered, server copy wins', async () => {
  const p = await import('../../admin/src/lib/prefs.js')
  expect(p.THEMES).toEqual(['light', 'dark'])
  expect(p.resolveTheme('dark', false)).toBe('dark')
  expect(p.resolveTheme(null, true)).toBe('dark')
  expect(p.resolveTheme('purple', false)).toBe('light')
  expect(p.normalisePrefs({ theme: 'x', nav: { pins: ['courses', 5], open: 'Catalogue', allOpen: 'yes' } }))
    .toEqual({ theme: null, nav: { pins: ['courses'], open: 'Catalogue', allOpen: false } })
  const local = { theme: 'light', nav: { pins: ['jobs'], open: 'frequent', allOpen: false } }
  expect(p.mergePrefs(local, { theme: 'dark', nav: { pins: ['courses'], open: 'Access', allOpen: true } })).toEqual({ theme: 'dark', nav: { pins: ['courses'], open: 'Access', allOpen: true } })
  expect(p.mergePrefs(local, null)).toEqual(local) // C11 not released: this browser's copy stands
  expect(p.mergePrefs(local, { theme: null })).toEqual(local)
  const css = read('admin/src/styles.css')
  expect(css).toContain(":root[data-theme='dark']")
  // light-only colours are variables, so dark mode covers every surface the screens use
  const body = css.split(":root[data-theme='dark']")[1].split('}').slice(1).join('}')
  for (const bad of ['background:#fff', '#eceefa', '#eef0f6', '#f6f6ff', '#f7f8fb', '#f0d890']) expect(body, bad).not.toContain(bad)
  const shell = read('admin/src/screens/Shell.jsx')
  expect(shell).toContain('<PrefsProvider')
  expect(shell).toContain('<ThemeSwitch')
  expect(read('admin/src/components/Prefs.jsx')).toContain("rpc('admin_prefs_v1'")
})

test('Portal settings & branding runs on the live s1529 function: drafts, reset, publish with a reason; Platform Admin only', async () => {
  const v = await import('../../admin/src/lib/portalSettingsView.js')
  const S = (key, kind, value, draft = null, section = 'brand') => ({ key, kind, value, draft, section, label: key })
  const links = S('footer_links', 'list', [{ label: 'Privacy', url: 'https://example.org/p' }], null, 'footer')
  expect(v.toText(links)).toBe('Privacy | https://example.org/p')
  expect(v.fromText(links, 'Privacy | https://example.org/p\nTerms | https://example.org/t')).toEqual([{ label: 'Privacy', url: 'https://example.org/p' }, { label: 'Terms', url: 'https://example.org/t' }])
  const tabs = S('destination_tabs', 'list', ['AU', 'NZ'], null, 'display')
  expect(v.toText(tabs)).toBe('AU, NZ')
  expect(v.fromText(tabs, ' AU , NZ,, UK ')).toEqual(['AU', 'NZ', 'UK'])
  expect(v.current(S('x', 'text', 'a', 'b'))).toBe('b')
  expect(v.drafted([S('a', 'text', 'x', 'y'), S('b', 'text', 'x', 'x'), S('c', 'text', 'x')]).map((s) => s.key)).toEqual(['a'])
  expect(v.groupSettings([S('a', 'text', 1, null, 'footer'), S('b', 'text', 1, null, 'brand'), S('c', 'text', 1, null, 'display')]).map((g) => g.code)).toEqual(['brand', 'display', 'footer'])
  // the Proposal PDF settings show together (screen grouping only: no Reset section, which works on server sections)
  const pdf = v.groupSettings([S('proposal_pdf_disclaimer', 'text', 'x', null, 'footer'), S('footer_text', 'text', 'y', null, 'footer')])
  expect(pdf.map((g) => [g.code, g.virtual])).toEqual([['footer', false], ['pdf', true]])
  expect(read('admin/src/screens/PortalSettings.jsx')).toContain('!g.virtual')
  expect(v.COLOUR_RE.test('#CC2034')).toBe(true)
  expect(v.COLOUR_RE.test('red')).toBe(false)
  const { SCREENS } = await import('../../admin/src/lib/screens.js')
  expect(SCREENS.find((s) => s.id === 'portal-settings')).toMatchObject({ state: 'built', minRank: 6 })
  const { CONTROLS } = await import('../../admin/src/lib/controls.js')
  for (const id of ['portal.draft', 'portal.reset', 'portal.publish']) expect(CONTROLS.find((c) => c.id === id)?.drives.name, id).toBe('public.admin_portal_settings_v1')
  const screen = read('admin/src/screens/PortalSettings.jsx')
  for (const a of ["'get'", "'draft_set'", "'draft_discard'", "'reset_section'", "'publish'"]) expect(screen, a).toContain(a)
  expect(screen).toContain('reason.trim().length < 4') // the server refuses a publish without a reason; the button waits for one
})

test('the new Admin carries the Study Square brand from the Portal setting, not a new one', () => {
  for (const f of ['admin/public/brand/study-square-logo.png', 'admin/public/brand/study-square-logo-light.png', 'admin/public/brand/study-square-mark.png']) expect(fs.existsSync(f), f).toBe(true)
  const css = read('admin/src/styles.css')
  expect(css).toContain('--brand:#CC2034')
  expect(css).toContain('--brand-dark:#484445')
})

test('no screen calls the heavy admin_read operations; only the sign-in context read uses it', () => {
  for (const f of sources()) {
    const hits = (read(f).match(/['"]admin_read['"]/g) || []).length
    if (f.endsWith(path.join('lib', 'supabase.js'))) expect(read(f)).toContain("p_operation: 'context'")
    else expect(hits, f).toBe(0)
  }
})

test('every control is registered against the formalised object it drives, and hides when that object retires', async () => {
  const { CONTROLS, controlVisible, controlledObjects } = await import('../../admin/src/lib/controls.js')
  expect(CONTROLS.length).toBeGreaterThan(0)
  for (const c of CONTROLS) {
    if (c.drives.kind === 'edge') { expect(c.drives.name, c.id).toMatch(/^[a-z0-9-]+$/); expect(c.via.edge, c.id).toBe(c.drives.name); expect(c.via.action, c.id).toMatch(/^[a-z_]+$/) }
    else { expect(c.drives.name, c.id).toMatch(/^[a-z_]+\.[a-z0-9_]+$/); expect(c.via.rpc, c.id).toMatch(/^[a-z0-9_]+$/) }
    // a path that is not formalised yet names the contract it waits on and is never offered
    if (c.pending) { expect(c.formalisedBy, c.id).toBeNull(); expect(c.pending, c.id).toMatch(/^C\d+$/); expect(controlVisible(c.id, { allowed: true, rank: 6 }, null), c.id).toBe(false) }
    else expect(c.formalisedBy, c.id).toMatch(/^(D|s)\d+$/)
  }
  const pa = { allowed: true, rank: 6 }, pim = { allowed: true, rank: 5 }
  expect(controlVisible('mapping.activate', pa, null)).toBe(true)
  expect(controlVisible('mapping.activate', pim, null)).toBe(false)
  expect(controlVisible('mapping.activate', pa, { 'security.mapping_module_activate_v1': 'active' })).toBe(true)
  expect(controlVisible('mapping.activate', pa, { 'security.mapping_module_activate_v1': 'retiring' })).toBe(false)
  expect(controlVisible('mapping.activate', pa, { 'security.mapping_module_activate_v1': 'retired' })).toBe(false)
  expect(controlVisible('mapping.activate', pa, 'unavailable')).toBe(false)
  expect(controlVisible('mapping.activate', pa, {})).toBe(true)
  expect(controlledObjects()).toEqual(expect.arrayContaining(['security.mapping_module_activate_v1', 'security.mapping_module_rollback_v1']))
  // every control the screens render is in the register
  for (const f of sources()) for (const m of read(f).matchAll(/data-control="([^"]+)"/g)) expect(CONTROLS.map((c) => c.id), f).toContain(m[1])
})

test('display rules: writers, qualification facts, job labels and progress', async () => {
  const mv = await import('../../admin/src/lib/mappingView.js')
  expect(mv.writerLabel('mapping:v5')).toBe('Mapping v5')
  expect(mv.writerLabel('legacy_adapter')).toBe('Legacy adapter')
  expect(mv.writerTone('none')).toBe('muted')
  const facts = mv.qualificationFacts({ check: { ok: true, errors: [] }, against_pilot: { passed: true, fee_agree: 230, fee_pilot_read: 252, fee_disagree: 0, pages: 265 } })
  expect(facts.find((f) => f.label === 'Against the pilot read').value).toBe('Passed')
  expect(facts.find((f) => f.label === 'Fees agree').value).toContain('230 of 252')
  expect(mv.reasonOk('  ok ')).toBe(false)
  expect(mv.reasonOk('D33 cycle 2 instruction')).toBe(true)
  const jv = await import('../../admin/src/lib/jobView.js')
  expect(jv.parseLabel('description-v1@5dd3c90bb595:desc-batch3')).toEqual({ route: 'description-v1', build: '5dd3c90bb595', chat: 'desc', purpose: 'batch3' })
  expect(jv.parseLabel('fields-v1').route).toBe('fields-v1')
  expect(jv.parseLabel('page-meta-v1:desc-diag-latrobe')).toMatchObject({ route: 'page-meta-v1', build: '', chat: 'desc' })
  expect(jv.parseLabel('fields-v1@s1588:fi-uow-identity-v1')).toMatchObject({ build: 's1588', chat: 'fi', purpose: 'uow-identity-v1' })
  expect(jv.tagChat('s1-stage6-c1-20261204')).toBe('s1')
  expect(jv.tagChat(null)).toBe('')
  expect(jv.progress({ items: 450, items_done: 356, items_failed: 0 }).share).toBeCloseTo(356 / 450)
  expect(jv.progress({ items: 0 }).share).toBe(0)
})

test('the stale-chunk guard and the browser headers match the current Admin and the Portal', () => {
  expect(read('admin/src/lib/chunkReload.js')).toBe(read('src/lib/chunkReload.js'))
  const headers = read('admin/public/_headers')
  for (const h of ['Content-Security-Policy', 'Strict-Transport-Security', 'X-Frame-Options: DENY', 'X-Content-Type-Options: nosniff', "frame-ancestors 'none'"]) expect(headers).toContain(h)
  expect(headers).toContain('https://fxcwkweaxjtknorudmwp.supabase.co')
})

test('Access: Users & roles and Sign-in & email run on the live s568/s573 backends, Platform Admin only; name and branch wait on C13', async () => {
  const a = await import('../../admin/src/lib/accessView.js')
  const u = (over) => ({ id: 'u1', email: 'a@example.org', email_confirmed_at: '2026-11-01', last_sign_in_at: '2026-11-02', disabled: false, effective_role: { code: 'counsellor', rank: 2 }, roles: [{ role_code: 'counsellor', active: true }], ...over })
  expect(a.userStatus(u())).toBe('active')
  expect(a.userStatus(u({ email_confirmed_at: null, last_sign_in_at: null }))).toBe('invited')
  expect(a.userStatus(u({ disabled: true }))).toBe('disabled')
  // where each role works: Curator and above the Admin; Viewer to Partner Manager the Portal (negative ranks included)
  expect(a.appFor({ code: 'curator', rank: 3 })).toBe('Admin')
  expect(a.appFor({ code: 'partner_manager', rank: -1 })).toBe('Portal')
  expect(a.appFor({ code: 'subagent', rank: -2 })).toBe('Portal')
  expect(a.appFor({ code: 'dot_submitter', rank: 0 })).toBe('Upload endpoint')
  // never offered on your own account, a Platform Admin or the system account (the server refuses them too)
  expect(Object.values(a.rowActions(u({ id: 'me' }), 'me')).some(Boolean)).toBe(false)
  expect(Object.values(a.rowActions(u({ effective_role: { code: 'platform_admin', rank: 6 } }), 'me')).some(Boolean)).toBe(false)
  expect(Object.values(a.rowActions(u({ email: 'system@studysearch.invalid' }), 'me')).some(Boolean)).toBe(false)
  expect(a.rowActions(u(), 'me')).toMatchObject({ roles: true, disable: true, enable: false, reset: true, resend: false, remove: true })
  expect(a.rowActions(u({ email_confirmed_at: null, last_sign_in_at: null }), 'me')).toMatchObject({ resend: true, reset: false })
  expect(a.inviteProblems({ email: 'x', roles: [] }).length).toBe(2)
  expect(a.inviteProblems({ email: 'a@b.org', roles: ['curator'], mode: 'password', password: 'short' })).toEqual(['The password needs at least 12 characters.'])
  expect(a.fullNameOf({ firstName: ' Alex ', lastName: 'Nguyen' })).toBe('Alex Nguyen')
  expect(a.personName({ profile: { first_name: 'Alex', last_name: 'Nguyen' } })).toBe('Alex Nguyen')
  expect(a.profileSupported({ users: [] })).toBe(false)
  expect(a.edgeText('platform_admin_role_required')).toBe('Only the Platform Admin can manage users.')
  const users = read('admin/src/screens/Users.jsx')
  for (const x of ["action: 'create'", "action: 'roles'", "action: 'resend_invite'", "action: 'reset_password'", "action: 'disable'", "action: 'enable'", "action: 'delete'", "action: 'profile'", 'branch_id', 'first_name', 'last_name']) expect(users, x).toContain(x)
  const edge = read('admin/src/lib/edge.js')
  expect(edge).toContain("functions.invoke('admin-user-management'")
  expect(edge).toContain('FunctionsFetchError') // refused from this address until C12: shown as not switched on yet
  const si = await import('../../admin/src/lib/signInView.js')
  expect(si.templateProblems('invite', { subject: 'Hi', body: 'no link' })[0]).toContain('{{link}}')
  expect(si.templateProblems('invite', { subject: 'Hi', body: '{{link}} {{oops}}' })[0]).toContain('{{oops}}')
  expect(si.templateProblems('recovery', { subject: 'Reset', body: '<p>{{link}}</p>' })).toEqual([])
  expect(si.templateProblems('recovery', { subject: 'x', body: '{{link}}<script>1</script>' }).length).toBe(1)
  expect(si.linkProblems({ site_url: 'https://x.supabase.co', guide_link: 'https://a.b' }).length).toBe(1)
  expect(si.deliveryProblems({ email_provider: 'resend', sender_name: 'StudySearch', from_email: '' }).length).toBe(1)
  expect(si.deliveryProblems({ email_provider: 'supabase', sender_name: 'StudySearch', from_email: '' }, 'sk_live')).toHaveLength(1)
  expect(si.renderTemplate('<a href="{{link}}">{{user_name}}</a>', { link: 'https://x/#s', user_name: '<b>' })).toBe('<a href="https://x/#s">&lt;b&gt;</a>')
  // the login screen (screens/SignIn.jsx) stays the password sign-in; the Access screen is its own file
  expect(read('admin/src/screens/SignIn.jsx')).toContain('signInWithPassword')
  const sign = read('admin/src/screens/SignInEmail.jsx')
  expect(sign).toContain('sandbox=""') // the preview runs no script
  expect(sign).toContain("rpc('admin_auth_template_settings_save', { p_payload: form, p_reason:")
  expect(sign).toContain("rpc('admin_email_delivery_save'")
  expect(sign).not.toMatch(/key_hint[^}]*value=/) // the Resend key is write-only
  expect(read('admin/public/_headers')).toContain('frame-src about:;') // only the srcdoc preview may frame
  const { SCREENS } = await import('../../admin/src/lib/screens.js')
  for (const id of ['users', 'sign-in', 'branches']) expect(SCREENS.find((s) => s.id === id), id).toMatchObject({ state: 'built', minRank: 6 })
  const b = await import('../../admin/src/lib/branchesView.js')
  const rows = [{ id: '1', name: 'Melbourne', country_code: 'AU', country_name: 'Australia', head_office: true }, { id: '2', name: 'Delhi', country_code: 'IN', country_name: 'India' }, { id: '3', name: 'Sydney', country_code: 'AU', country_name: 'Australia', suburb_city: 'Sydney' }]
  expect(b.groupBranches(rows).map((g) => [g.country_code, g.items.length])).toEqual([['AU', 2], ['IN', 1]])
  expect(b.filterBranches(rows, 'sydney').map((x) => x.id)).toEqual(['3'])
  expect(b.branchOptions(rows)[0].label).toBe('Melbourne (Australia)')
})

test('Requests inbox (Platform Admin 4 Dec 13:12): reported data gaps, resolved by an edit or an on-demand job; built on C15, actions hidden until formalised', async () => {
  const v = await import('../../admin/src/lib/inboxView.js')
  expect(v.actionsFor({ status: 'open' })).toEqual(['resolve_edit', 'resolve_ondemand', 'decline', 'duplicate'])
  expect(v.actionsFor({ status: 'in_progress' })).toEqual(['resolve_edit', 'decline'])
  expect(v.actionsFor({ status: 'resolved' })).toEqual(['reopen'])
  expect(v.actProblems('decline', { reason: 'no' }).length).toBe(1)
  expect(v.actProblems('duplicate', { reason: 'same course', of_id: 'x' }).length).toBe(1)
  expect(v.actProblems('resolve_edit', { reason: 'Fee corrected from the 2027 list' })).toEqual([])
  const { SCREENS } = await import('../../admin/src/lib/screens.js')
  expect(SCREENS.find((s) => s.id === 'requests')).toMatchObject({ section: 'Control plane', contract: 'C15', minRank: 6, reads: ['admin_inbox_v1'] })
  const { controlVisible } = await import('../../admin/src/lib/controls.js')
  expect(controlVisible('inbox.act', { allowed: true, rank: 6 }, null)).toBe(false)
  expect(read('admin/src/screens/Requests.jsx')).toContain("rpc('admin_inbox_act_v1'")
})
