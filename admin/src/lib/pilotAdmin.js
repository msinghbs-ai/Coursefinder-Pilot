import { cleanEnv } from './keyInfo.js'

// CF-247 s1948 UI-AdminCatalogueOperationsParity (Platform Admin approval by name, 14 Dec 2026, PC-V73-20261214-03): interim access from every
// destination of the new Admin that has no screen of its own yet to its matching screen in the current (Pilot) Admin. Both Admins run in
// parallel (D38); the current Admin stays maintained and checks the person's role again on its own server. A link is interim access only:
// it is never counted as parity, and it carries no control of its own.
const CURRENT_ADMIN = 'https://coursefinder-pilot.techm.workers.dev'  // fixed: the current Admin's public address (D38); a build variable overrides it
const configuredBase = cleanEnv(import.meta.env?.VITE_PILOT_ADMIN_URL).replace(/\/+$/, '')  // import.meta.env is undefined outside a Vite build (contract tests import this file directly)
export const pilotAdminBase = /^https:\/\/[a-z0-9.-]+$/i.test(configuredBase) ? configuredBase : CURRENT_ADMIN

// Exact routes of the current Admin (its docs/UI-MAP.md), one per destination registered here. null: the current Admin has no matching screen.
// The current Admin's own minimum role is recorded beside each route; this Admin's own minimum (lib/screens.js) is never lower.
export const PILOT_ROUTES = {
  home: { route: 'dashboard', label: 'Dashboard', minRank: 1 },
  courses: { route: 'courses', label: 'Courses', minRank: 1 },
  providers: { route: 'providers', label: 'Providers', minRank: 1 },
  contacts: { route: 'provider-contacts', label: 'Provider contacts', minRank: 1 },
  scholarships: { route: 'scholarships', label: 'Scholarships', minRank: 1 },
  entry: { route: 'entry-requirements', label: 'Entry requirements', minRank: 1 },
  rankings: { route: 'statistics-rankings', label: 'Rankings & statistics', minRank: 1 },
  destination: { route: 'destination-data', label: 'Destination data', minRank: 3 },
  reference: { route: 'reference-data', label: 'Reference data', minRank: 3 },
  sources: { route: 'layer-1-register', label: 'Layer 1 Register', minRank: 3 },
  routes: null,
  countries: null,
  evidence: { route: 'evidence', label: 'Evidence', minRank: 3 },
  'human-edits': { route: 'human-edits-audit', label: 'Human Edits & Periodic Audit', minRank: 4 },
  consumers: { route: 'environment?tab=api', label: 'Settings › API usage', minRank: 4 },
  ai: { route: 'models-services?tab=ai', label: 'Models & services › AI', minRank: 3 },
  owners: null,
  settings: { route: 'environment', label: 'Settings', minRank: 4 },
  'go-live': { route: 'environment-migration', label: 'Go-live checklist', minRank: 6 },
  guides: { route: 'platform-guide', label: 'Guides', minRank: 1 },
  // mounted screens of this Admin and their counterpart, for the parity record (lib/parity in the admin repository's parity matrix)
  layer4: { route: 'layer-4-review', label: 'Layer 4 Review', minRank: 3 },
  jobs: { route: 'scheduled-jobs', label: 'Scheduled jobs', minRank: 4 },
  workflow: { route: 'scheduled-jobs', label: 'Scheduled jobs › Automations', minRank: 4 },
  maintenance: { route: 'coverage', label: 'Coverage & completeness', minRank: 1 },
  users: { route: 'users-roles', label: 'Users & roles', minRank: 6 },
  'sign-in': { route: 'users-roles', label: 'Users & roles › Links & Email Templates', minRank: 6 },
  'portal-settings': { route: 'environment?tab=portal', label: 'Settings › Portal UI & Branding', minRank: 4 },
  mappings: { route: 'layer-2-discovery', label: 'Layer 2/3 Build & enrich', minRank: 3 },
}

const ROUTE = /^[a-z0-9-]+(\?tab=[a-z0-9-]+)?$/

// The address of a destination's matching screen in the current Admin, or null when there is none (never an address built from input).
export function pilotHref(id) {
  const p = PILOT_ROUTES[id]
  if (!p || !ROUTE.test(p.route)) return null
  return `${pilotAdminBase}/#${p.route}`
}
