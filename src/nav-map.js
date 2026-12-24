// StudySearch admin menu (v2.15.107): one place for every page, its tabs, who may open it,
// and where old addresses now lead. The shell (mature-main.jsx) draws the menu, the page
// header and the tabs from this map; nothing else adds or reorders menu entries.
//
// A page is visible when the user may open at least one of its tabs. A tab's `min` is the
// lowest role rank that may open it (1 Viewer ... 6 Platform Admin), unchanged from the
// screen it came from.

// CF-247 UI-Untether-Cleanup (UNTETHER-01 §8 item 5): the nine v7.4.3 modules, in flow order, with what each does. These are the only module names the
// Admin shows: a page's `module` is its menu tag and `modules` the steps it holds, drawn under its title (moduleSteps).
export const MODULES = [
  { key: 'UniScout', does: 'finds and captures the university\'s own pages' },
  { key: 'UniFinder', does: 'holds the extraction and acceptance rules' },
  { key: 'UniRead', does: 'reads the stored pages in the reader container' },
  { key: 'UniAdmit', does: 'proves each value for its course' },
  { key: 'UniGovern', does: 'locks, holds and Layer 4 decisions' },
  { key: 'UniWrite', does: 'writes the admitted value once' },
  { key: 'UniValidate', does: 'checks the write against the evidence' },
  { key: 'UniPublish', does: 'serves it to the Website and Zoho' },
  { key: 'UniTrace', does: 'records what happened to each field' },
]
export const moduleSteps = (page) => (page?.modules || (page?.module ? [page.module] : [])).map(k => MODULES.find(m => m.key === k)).filter(Boolean)

export const PAGES = {
  dashboard: { label: 'Dashboard', slug: 'dashboard', icon: 'dashboard', min: 1, title: 'Dashboard', subtitle: 'What needs attention today, and recent activity.' },
  // v2.15.141 (Decision 214): what is running at each layer right now, refreshed every 20 seconds.
  // v2.15.266 (Platform Admin, 13 Oct 2026): the Live activity page is retired; Coverage & completeness › Progress › Running now replaces
  // it (every job by journey stage, the universities each works on, pause, resume and run now). Old addresses redirect (LEGACY).

  // CF-247 s2146 UI-CourseArchive (release 123, Platform Admin 22 Dec 2026 04:14): courses are archived like providers; archived courses, why,
  // the Layer 4 items closed with them, and Restore are on their own tab
  courses: { label: 'Courses', slug: 'courses', icon: 'course', subtitle: 'Every course, with its sources and evidence.', tabs: [
    { key: 'list', label: 'Courses', min: 1 },
    { key: 'archived', label: 'Archived courses', min: 3 },
  ] },
  providers: { label: 'Providers', slug: 'providers', icon: 'provider', subtitle: 'Providers, their campuses and their logos.', tabs: [
    { key: 'providers', label: 'Providers', min: 1 },
    { key: 'campuses', label: 'Campuses', min: 1 },
    { key: 'assets', label: 'Logos & assets', min: 4 },
    // v2.15.258 (Platform Admin bug 12/10-01): Onboarding moved to Layer 2 › Onboarding; the old address redirects (resolveTarget)
    // v2.15.238 (R5, Feature 6): archived providers and courses that are not active, with why, and Restore
    { key: 'archived', label: 'Archived', min: 3 },
  ] },
  scholarships: { label: 'Scholarships', slug: 'scholarships', icon: 'scholarship', subtitle: 'Scholarships, where each value came from, and what is published.', tabs: [
    { key: 'list', label: 'Scholarships', min: 1 },
    // v2.15.240 (Platform Admin, 11 Oct 2026): each provider measured against its own scholarship listing page
    { key: 'coverage', label: 'Coverage', min: 3 },
    // CF-247 UI-V743-Navigation: finding and reading scholarships moved here from the retired Layer 2/3 page
    { key: 'reading', label: 'Finding & reading', min: 4 },
    // v2.15.249 (Platform Admin bugs 11/10-6): AI reads each stored scholarship page; models, qualification, instructions, answers.
    // v2.15.301 (Platform Admin, 20 Oct 2026): Extraction is on Models & services › AI (old address redirects). v2.16.0 (Platform Admin written
    // review 13 Nov 2026 22:10): its configuration is under the Scholarship pages service there; its operational results are a section of Coverage.
    // v2.15.174 (Platform Admin, 4 Oct 2026 01:57): Course links retired — links come from each scholarship's page (Layer 2)
    // v2.15.169 (Decision 249): Publishing moved to Layer 4 Review; v2.15.253: that tab retired, publishing is on Coverage
  ] },
  // v2.15.363 (AER operations workspace, Platform Admin mandate 29 Oct 2026 08:06, decision W1): academic entry requirements as a managed
  // data module beside Scholarships. Reading for every role; editing (Curator and above) and re-reading (Platform Admin) are checked on the
  // server (public.admin_aer). Admission of AI rows stays in Layer 4.
  entry: { label: 'Entry requirements', slug: 'entry-requirements', icon: 'entry', subtitle: 'Academic entry requirements by country of prior education: provider tables, course requirements, their sources and how a course resolves.', tabs: [
    { key: 'matrix', label: 'Provider entry matrix', min: 1 },
    { key: 'course', label: 'Course entry requirements', min: 1 },
    { key: 'sources', label: 'Sources, reads and holds', min: 1 },
    { key: 'resolve', label: 'Resolution inspection', min: 1 },
  ] },
  rankings: { label: 'Rankings & statistics', slug: 'statistics-rankings', icon: 'chart', subtitle: 'QILT, PRISMS, QS and THE data, side-by-side comparison, and every dataset with its editions and data.', tabs: [
    { key: 'overview', label: 'Overview', min: 1 },
    { key: 'compare', label: 'Compare', min: 1 },
    // SS-020 step 5 (Decision 269, 3 Nov 2026): Outcomes (QILT) and Student flow (PRISMS) are "View data" on Datasets (?data=qilt|prisms).
    // Their data stays open to every role (they were rank 1), so Datasets opens at rank 1; adding and editing datasets and the ranking
    // imports stay Pipeline Operator and above inside the tab, as before. Old addresses open Datasets on the dataset.
    { key: 'datasets', label: 'Datasets', min: 1 },
  ] },

  // UI-CoverageCompletenessSimplification (Platform Admin direction, 20 Dec 2026; COORD-S1 release 71; spec Amendment 5): one screen, Course coverage
  // by university. The Courses and Attributes tabs are retired (no tab selector); old #coverage?tab=… addresses open Course coverage.
  coverage: { label: 'Coverage & completeness', slug: 'coverage', icon: 'check', min: 1, module: 'UniTrace', subtitle: 'Course coverage by university: each field filled, missing and one short, with the readers behind them.' },
  // v2.15.246 (Platform Admin bugs 11/10-3, Feature 2): Runs and Source settings are one Sources list (expandable rows, settings
  // edited in place, + Add source); Manual batch runs is retired (each source has Run now, recorded as one job).
  // v2.15.301 (Platform Admin, 20 Oct 2026, "Merge into one Sources page"): Layer 1 is the one Sources page with a layer filter. It opens on
  // the official registers (run, schedule, settings, + Add source); "All layers" lists every source the pipeline reads (the old Sources
  // page, whose address now opens this page on All layers). Layer 1 › Scholarships moved to Layer 2/3 › Scholarships.
  // v2.16.26 (Platform Admin 17 Nov 2026 20:45): Curator and above open Layer 1 (to prepare Add source drafts); each control inside keeps its own rank
  // CF-247 UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin PR 3876): Sources › Registers (UniScout); same page, key and address
  // CF-247 UI-V743-Navigation (COORD-S1 UI-7, spec Amendment 2 D1): the menu draws each page's module tag and the "new" marker exactly as mockup 1
  layer1: { label: 'Registers', slug: 'layer-1-register', icon: 'database', min: 3, module: 'UniScout', subtitle: 'Every source the pipeline reads. Registers (such as CRICOS) first: each with its health, schedule and settings; choose All sources for every other source.' },
  // v2.15.112 (Platform Admin, 30 Sep 2026): reference data that is not a register run moved out of Layer 1.
  // v2.15.301 (Platform Admin, 20 Oct 2026, "One list with a type filter"): Key dates and Reference sources are one list with a type
  // filter (?type=dates|links); Ranking imports moved to Rankings & statistics › Datasets. Old tab addresses redirect.
  // v2.16.19 (RM0F; Platform Admin 17 Nov 2026 13:12, decision G-2): Destination data, after Rankings & statistics. Country and city datasets the
  // website and Zoho read through the API v3 destination action. Curator and above (the server's own rank for the review functions); approval,
  // publication and withdrawal are Platform Admin inside the page.
  destination: { label: 'Destination data', slug: 'destination-data', icon: 'book', subtitle: 'Country and city datasets the website and Zoho read: localities, city figures, study rules and career outcomes, with their sources and approval.', tabs: [
    { key: 'overview', label: 'Overview & editions', min: 3 },
    { key: 'localities', label: 'Localities & postcodes', min: 3 },
    { key: 'metrics', label: 'City metrics & costs', min: 3 },
    { key: 'rules', label: 'Study rules', min: 3 },
    { key: 'careers', label: 'Careers & outcomes', min: 3 },
  ] },
  reference: { label: 'Reference data', slug: 'reference-data', icon: 'book', min: 3, subtitle: 'Key dates and the third-party sites the platform refers to, with the API field dictionary and grade scale conversions to look up, under one type filter.' },
  // CF-247 UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin PR 3876): the Layer 2/3 page is split along the v7.4.3 flow. Its tabs moved:
  // Operations → Admission › Data delivery; Universities, Adapter builder and Reader & gate maintenance → Readers › Reader workbench; Course
  // sources → Sources › University pages & captures; Flags → Admission › Layer 4 Review › Flags; Scholarships → Catalogue › Scholarships ›
  // Finding & reading. Enrich fields and Enrichment plan (the AI enrichment of the retired Layer 3) are retired; their addresses open the Reader
  // workbench. Every old address redirects (MOVED_LAYER23, resolveTarget).
  readers: { label: 'Reader workbench', slug: 'reader-workbench', icon: 'activity', module: 'UniFinder', modules: ['UniFinder', 'UniRead'], subtitle: 'Build or improve one university\'s reader for one field from its own stored pages: extraction and acceptance rules, test, independent review and activation of an exact scope.', tabs: [
    { key: 'workbench', label: 'Reader workbench', min: 5 },
    { key: 'universities', label: 'Universities', min: 3 },
    // CF-247 s2003 (v7.4.3 UI-ReaderGateMaintenance, admin PR 3498): one view across a maintenance cohort, field by field
    { key: 'maintenance', label: 'Reader & gate maintenance', min: 4 },
  ] },
  delivery: { label: 'Data delivery', slug: 'data-delivery', icon: 'activity', min: 3, module: 'UniWrite', modules: ['UniRead', 'UniAdmit', 'UniWrite', 'UniValidate', 'UniPublish'], subtitle: 'What was written, validated and served to the Website and Zoho: each lane, what is working, waiting or stopped, and the jobs behind it.' },
  // v2.15.252 (Platform Admin, 12 Oct 2026): Layer 3 AI validation retired. University adapters (Layer 2) admit intakes,
  // English requirements and fees, so the AI check is no longer needed; its old addresses open Layer 2 › Adapters.
  layer4: { label: 'Layer 4 Review', slug: 'layer-4-review', icon: 'review', module: 'UniGovern', subtitle: 'Decisions that need a person, with an audit trail.', tabs: [
    // v2.15.298 (Platform Admin, 20 Oct 2026: "anything that needs attention or intervention should come to Layer 4"): one inbox, by university
    { key: 'inbox', label: 'Inbox', min: 3 },
    // CF-247 UI-V743-Navigation: Flags (raise, release, hold) moved here from the retired Layer 2/3 page
    { key: 'holds', label: 'Flags', min: 3 },
    // v2.15.300 (Platform Admin, 20 Oct 2026, "Old Layer 4 tabs now"): Review queue, AI could not decide and Websites to find retired; each
    // is a kind in the Inbox, and their addresses open the Inbox on that kind (resolveTarget). Decisions taken are under Inbox › Decided.
    // v2.15.252: the AI send-back tab retired with Layer 3. v2.15.253: Flagged values, Fee rules, Attributes, Scholarship publishing and Blocks retired.
  ] },
  // CF-247 s804/s805 (Platform Admin 20 Nov 2026 05:52): Data & Governance › Human Edits & Periodic Audit. My Human Edits for a Pipeline
  // Operator's own edits; All Human Edits (Admin Governance) for the Platform Admin. The server checks both (public.admin_layer4_inbox human_edits).
  governance: { label: 'Human Edits & Periodic Audit', slug: 'human-edits-audit', icon: 'shield', module: 'UniGovern', subtitle: 'Descriptions a person edited before admitting them: locked by hand, acknowledged, re-verified against the stored page and reviewed every six months.', tabs: [
    { key: 'mine', label: 'My Human Edits', min: 4 },
    { key: 'all', label: 'All Human Edits (Admin Governance)', min: 6 },
  ] },

  // v2.15.301 (Platform Admin, 20 Oct 2026): Capacity moved to the Go-live checklist; Storage & retention is a tab here (Platform Admin only)
  health: { label: 'Platform health', slug: 'platform-health', icon: 'health', subtitle: 'Automatic checks across jobs, queues, budgets and the database; what takes space and purging it.', tabs: [
    { key: 'checks', label: 'Health checks', min: 3 },
    // v2.15.319 (Platform Admin 22 Oct 2026 19:53, "Watchdog" first): each enrichment queue's state, alerts and self-fixes
    // SS-020 step 3 (Decision 269, 3 Nov 2026): Work queues and the Pipeline yield section of Integration queue are one tab, Queues & yield
    // (same key, so old addresses still open it; Pipeline yield keeps its PIM Admin minimum inside the tab)
    { key: 'queues', label: 'Queues & yield', min: 3 },
    // CF-247 (Platform Admin 2 Nov 2026 16:58, continuous validation mandate §3 and §9): the integration feedback queue and the operating mode
    { key: 'integration', label: 'Integration queue', min: 5 },
    { key: 'storage', label: 'Storage & retention', min: 6 },
    // Wave 2 (Platform Admin 17 Nov 2026 17:59): field fill by country and enrichment category, Layer 1 editions and retention, Layer 4 queue ageing
    { key: 'completeness', label: 'Country & category completeness', min: 3 },
  ] },
  jobs: { label: 'Scheduled jobs', slug: 'scheduled-jobs', icon: 'workflow', subtitle: 'Every automation the platform runs, the order work is taken in, and job history.', tabs: [
    { key: 'automations', label: 'Automations', min: 4 },
    // v2.15.300 (Platform Admin, 20 Oct 2026, "Priority queue"): retired (no use in 7 days; the focus list and Build adapter waves order the
    // work). The course-page search cap moved to Models & services › Toolsets & limits.
    { key: 'jobs', label: 'Jobs', min: 4 },
    // v2.15.197 (Decision 254, job system Phase A): long-running admin actions as tasks with progress, pause and cancel
    { key: 'tasks', label: 'Task manager', min: 4 },
  ] },
  // CF-247 UI-V743-Navigation: Sources › University pages & captures (UniScout): each university's official course pages (was Layer 2/3 › Course
  // sources) and the saved copies of every page and file (was Evidence); same key and address
  evidence: { label: 'University pages & captures', slug: 'evidence', icon: 'book', module: 'UniScout', subtitle: 'Each university\'s official course pages, and the saved copy of every page and file the readers read, with what each changed.', tabs: [
    { key: 'copies', label: 'Saved copies', min: 3 },
    { key: 'pages', label: 'Course pages', min: 3 },
  ] },
  // v2.15.124 (screen review): the cross-layer source list moved out of Layer 1 to Operations; v2.15.301: it is Layer 1's "All layers" filter.
  // CF-247 (16 Oct 2026) API usage: v2.15.301 (Platform Admin, 20 Oct 2026, "Move API usage to Settings") is Settings › API usage.

  // v2.15.301: two tabs. Settings (Platform Admin) and API usage (Pipeline Operator and above, as before the move).
  environment: { label: 'Settings', slug: 'environment', icon: 'plug', subtitle: 'Every pipeline setting in one place, by step: throughput, reading, page identity and budgets; keys for outside services (never shown) on Integrations; calls to the consumer APIs.', tabs: [
    { key: 'settings', label: 'Settings', min: 6 },
    // CF-247 s1888 (Platform Admin approval by name 10 Dec 2026 22:47, "Engine control screen"): run, hold and reorder the scheduler targets,
    // the whole-engine mode, and kick or hold a university in the D74 pickers (Platform Admin)
    { key: 'engine', label: 'Engine control', min: 6 },
    // v2.16.12 (Platform Admin 16 Nov 2026 08:22): keys for outside services, platform resources and the services overview are their own tab
    { key: 'integrations', label: 'Integrations', min: 6 },
    // CF-247 (16 Oct 2026, Platform Admin: "summary and stat collection"): calls to the API version URLs by key and action
    { key: 'api', label: 'API usage', min: 4 },
    // v2.15.310 (Platform Admin, 22 Oct 2026 07:41): daily backup of the provider Published switch and setting values, restore (Platform Admin)
    { key: 'backup', label: 'Backup & restore', min: 6 },
    // CF-247 s1529 (S1 consolidated prompt 2 Dec 2026, Step 3): the Portal's brand, footer, disclaimers and display switches (Platform Admin)
    { key: 'portal', label: 'Portal UI & Branding', min: 6 },
  ] },
  // v2.15.300 (Platform Admin, 20 Oct 2026): Scrapers & fetchers is the Fetchers tab of Models & services (old addresses redirect).
  // v2.15.264 (Platform Admin, 13 Oct 2026 00:09): three tabs; the AI configuration Layer 3 used to hold is back as AI & OpenRouter.
  // v2.16.0 (Platform Admin 13 Nov 2026 19:14 to 19:36): the AI tab is one page of four panes: OpenRouter key and usage, Models, Services (each
  // with its model cascade, cap, prompt and AI settings) and Recent usage. It replaces the AI & OpenRouter tab (OpenRouter account, AI uses and
  // daily guards, central pages model, adapter proposal model, scholarship models, model profiles, AI model switches); the old cards' addresses
  // open the pane that replaced them (RETIRED_AI_CARDS).
  services: { label: 'Models & services', slug: 'models-services', icon: 'ai', min: 4, subtitle: 'Page services, their switches, keys and limits; and AI: the OpenRouter key and credit, the models that may be used, each service\'s model cascade, cap and prompt, and recent usage.', tabs: [
    // SS-020 step 3 (Decision 269, 3 Nov 2026): Services, Toolsets & limits and Fetchers are one tab, Services & limits (same minimum role,
    // Pipeline Operator); their old addresses open it (resolveTarget). The AI model switches moved to AI & OpenRouter.
    { key: 'services', label: 'Services & limits', min: 4 },
    // v2.16.0 (Platform Admin written review 13 Nov 2026 22:10, "Do not silently remove role-3 read-only access"): Curator and above read it
    // (health, model in effect, errors, budget, usage; the key as present or absent). Routes, caps and switches need PIM Admin; the model list,
    // qualification, the daily ceiling and the key need the Platform Admin.
    { key: 'ai', label: 'AI', min: 3 },
  ] },
  // v2.15.301 (Platform Admin, 20 Oct 2026): Capacity (was Platform health › Capacity) is part of the checklist
  migration: { label: 'Go-live checklist', slug: 'environment-migration', icon: 'shield', min: 6, subtitle: 'What must be set up and pass before Production is switched on, and the capacity it needs.' },
  // v2.15.301 (Platform Admin, 20 Oct 2026, "Retire the page"): Data model retired (read only, no use); the attribute data stays.
  // Its address opens Coverage & completeness › Attributes. v2.15.219 Storage & retention is Platform health › Storage & retention.

  // v2.16.20 (Platform Admin 17 Nov 2026 14:40): Links & Email Templates is a tab beside the directory (the page had no tabs before)
  users: { label: 'Users & roles', slug: 'users-roles', icon: 'users', min: 6, subtitle: 'Who can sign in and what each person may do.', tabs: [
    { key: 'directory', label: 'Users & roles', min: 6 },
    { key: 'templates', label: 'Links & Email Templates', min: 6 },
  ] },
  contacts: { label: 'Provider contacts', slug: 'provider-contacts', icon: 'users', min: 1, subtitle: 'International recruitment contacts for each provider.' },
  // v2.15.136 (Decision 209): the operator and Platform Admin walkthrough, reviewed every release.
  // v2.15.257 (Platform Admin, 12 Oct 2026): Guides: the Platform guide and the two SOPs (Platform Admin, Operator), versioned
  guide: { label: 'Guides', slug: 'platform-guide', icon: 'guide', subtitle: 'How to run the platform: the Platform guide, a guide for each role, and the standard operating procedures for Platform Admins and operators.', tabs: [
    { key: 'guide', label: 'Platform guide', min: 1 },
    // v2.16.35 (Platform Admin 18 Nov 2026 10:33): a guide for each role, the signed-in person's own first (src/guide/roleGuides.js)
    { key: 'role-guides', label: 'Role guides', min: 1 },
    { key: 'admin-sop', label: 'Platform Admin SOP', min: 3 },
    { key: 'operator-sop', label: 'Operator SOP', min: 3 },
  ] },
}

export const SECTIONS = [
  { label: '', pages: ['dashboard'] },
  { label: 'Catalogue', pages: ['courses', 'providers', 'contacts', 'scholarships', 'entry', 'rankings', 'destination', 'reference'] },
  // CF-247 UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin PR 3876): the menu follows the v7.4.3 flow, UniScout → UniFinder → admission
  { label: 'Sources', pages: ['layer1', 'evidence'] },
  { label: 'Readers', pages: ['readers'] },
  { label: 'Admission', pages: ['layer4', 'delivery', 'coverage', 'governance'] },
  { label: 'Operations', pages: ['health', 'jobs'] },
  { label: 'Platform settings', pages: ['environment', 'services', 'migration'] },
  { label: 'Administration', pages: ['users'] },
  { label: 'Guides', pages: ['guide'] },
]

for (const [key, p] of Object.entries(PAGES)) { p.key = key; if (p.tabs) p.min = Math.min(...p.tabs.map(t => t.min)); p.title = p.title || p.label }
export const SECTION_OF = Object.fromEntries(SECTIONS.flatMap(s => s.pages.map(k => [k, s.label])))

export function slugify(v) { return String(v).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') }

// Old addresses (and the old menu labels, which were turned into addresses the same way) → new page and tab.
// v7.2 PR-D D4 (Platform Admin 9 Dec 2026 17:45): the old redirected addresses are retired. Only those the platform still uses are kept:
// an old menu label the screens still navigate by (Compare, Jobs, Layer 4 — Human Resolution), the Administration sections the Layer 1
// register still opens (#administration?section=…), and the two Layer 1 addresses its settings switch uses (#settings, #layer-1-regulatory).
// Any other old address opens the Dashboard. The retired keys are listed in RETIRED_ADDRESSES (guarded by the PR-D D4 spec).
export const LEGACY = {
  'compare': { page: 'rankings', tab: 'compare' },
  'layer-1-regulatory': { page: 'layer1', tab: 'operations' },
  'layer-4-human-resolution': { page: 'layer4' },
  'jobs': { page: 'jobs', tab: 'jobs' },
  // The old '#settings' address opened Administration > Platform (readiness), not the regulatory page; v2.15.301 Capacity is on the Go-live checklist.
  'settings': { page: 'migration' },
  'administration': { page: 'services', tab: 'services' },
  // CF-247 UI-V743-Navigation: the Layer 2/3 page (its key, address and old label) opens the page each tab moved to (MOVED_LAYER23)
  'layer2': { page: 'layer2' },
  'layer-2-discovery': { page: 'layer2' },
  'layer-2-3-build-enrich': { page: 'layer2' },
  'enrich-fields': { page: 'layer2', tab: 'enrich' },
  'enrichment-plan': { page: 'layer2', tab: 'plan' },
  'adapter-builder': { page: 'layer2', tab: 'builder' },
  'course-sources': { page: 'layer2', tab: 'sources' },
}

// CF-247 UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin PR 3876): where each tab of the retired Layer 2/3 page lives now. Enrich
// fields and Enrichment plan are retired (the AI enrichment of the retired Layer 3); their addresses open the Reader workbench.
export const MOVED_LAYER23 = {
  '': { page: 'delivery', tab: '' },
  operations: { page: 'delivery', tab: '' },
  universities: { page: 'readers', tab: 'universities' },
  adapters: { page: 'readers', tab: 'universities' },
  onboarding: { page: 'readers', tab: 'universities' },
  start: { page: 'readers', tab: 'universities' },
  history: { page: 'readers', tab: 'universities' },
  profiles: { page: 'readers', tab: 'universities' },
  builder: { page: 'readers', tab: 'workbench' },
  maintenance: { page: 'readers', tab: 'maintenance' },
  enrich: { page: 'readers', tab: 'workbench' },
  plan: { page: 'readers', tab: 'workbench' },
  sources: { page: 'evidence', tab: 'pages' },
  flags: { page: 'layer4', tab: 'holds' },
  scholarships: { page: 'scholarships', tab: 'reading' },
}
function movedLayer23(tab, p) {
  // v2.15.287 Build adapter (?tab=build&provider=) opened a university's build on Universities
  if (tab === 'build') { if (p.get('provider') && !p.get('build')) { p.set('build', p.get('provider')); p.delete('provider') } return { page: 'readers', tab: 'universities', params: p } }
  const m = MOVED_LAYER23[tab] || MOVED_LAYER23['']
  return { page: m.page, tab: m.tab, params: p }
}

// v7.2 PR-D D4: old addresses retired from LEGACY (each opened a screen that moved between v2.15.107 and v2.16.0; none is used by a screen,
// a guide or a navigation call any more). Kept as a list only so the guard can check that none comes back as a redirect.
export const RETIRED_ADDRESSES = ['campuses', 'provider-contacts', 'completeness', 'data-quality-readiness', 'course-coverage', 'live-activity', 'activity',
  'outcomes-qilt', 'student-flow-prisms', 'layer-1-operations', 'regulatory-settings', 'layer-1-authority', 'sources', 'pipeline-sources', 'api-usage',
  'storage-retention', 'data-model', 'onboarding', 'important-dates', 'important-links', 'layer-2-enrichment', 'layer-2-operations', 'scrapers',
  'scrapers-fetchers', 'layer-3-ai-interpretation', 'layer-3-ai', 'layer-3-ai-validation', 'review-queue', 'jobs-schedules', 'scheduled-tasks',
  'refresh-scheduling', 'attributes', 'statistics-rankings', 'layer3']

// Old Administration sections (#administration?section=...) → new page and tab.
export const LEGACY_ADMIN_SECTIONS = {
  'overview': { page: 'services', tab: 'services' },
  'sources-imports': { page: 'rankings', tab: 'datasets' },
  'layer1-sources': { page: 'layer1', tab: 'operations' },
  'layer2-providers': { page: 'services', tab: 'services' },
  'provider-assets': { page: 'providers', tab: 'assets' },
  'layer2-sources': { page: 'readers', tab: 'universities' },
  'onboarding': { page: 'readers', tab: 'universities' },
  'pim': { page: 'coverage' },  // UI-CoverageCompletenessSimplification: Attributes is retired
  'users-roles': { page: 'users' },
  'environment-migration': { page: 'environment' },
  'platform': { page: 'migration' },
  'statistics-datasets': { page: 'rankings', tab: 'datasets' },
}

// v2.16.0 (Platform Admin 13 Nov 2026 19:14): cards of the retired AI screens → the pane of Models & services › AI that replaced each. An old
// link (?card=… or ?at=…, as the notices' Go to buttons and bookmarks carry) opens the AI tab, opens that card and scrolls to it. The
// OpenRouter card keeps its address (services.ai.openrouter).
export const RETIRED_AI_CARDS = {
  'services.toolset.openrouter': 'services.ai.openrouter', 'openrouter:Key and plan limits': 'services.ai.openrouter',
  'openrouter:Daily guards': 'services.ai.services', 'services.ai.uses': 'services.ai.services', 'services.ai.scholarship-models': 'services.ai.services',
  'services.ai.provider-description-prompt': 'services.ai.services', 'services.ai.events': 'services.ai.services',
  'services.ai.profiles': 'services.ai.models', 'services.ai-models': 'services.ai.models',
}

const MOVED_L1 = { imports: { page: 'rankings', tab: 'datasets' }, dates: { page: 'reference', tab: '', set: { type: 'dates' } }, links: { page: 'reference', tab: '', set: { type: 'links' } }, onboarding: { page: 'readers', tab: 'universities' }, scholarships: { page: 'scholarships', tab: 'reading' } }

const BY_SLUG = Object.fromEntries(Object.values(PAGES).map(p => [p.slug, p.key]))
const BY_LABEL = Object.fromEntries(Object.values(PAGES).map(p => [slugify(p.label), p.key]))

// SS-016 UR-09/UR-17 (1 Nov 2026): the role that opens a page or tab, named in the handoff shown when a lower role reaches it
export const ROLE_NAMES = { 1: 'Viewer', 2: 'Counsellor', 3: 'Curator', 4: 'Pipeline Operator', 5: 'PIM Admin', 6: 'Platform Admin' }
export const roleName = (rank) => ROLE_NAMES[Number(rank)] || (Number(rank) > 6 ? 'Platform Admin' : 'no assigned role')
/** The tab asked for but not open to this rank (its page and tab, and the rank that opens it), or null. */
export function refusedTab(pageKey, requested, rank) {
  const p = PAGES[pageKey], t = (p?.tabs || []).find(x => x.key === requested)
  return t && rank < t.min ? { page: p, tab: t, min: t.min } : null
}

export function allowedTabs(page, rank) { return (page?.tabs || []).filter(t => rank >= t.min) }
// v2.15.300: a hidden tab (Layer 2/3 › Adapter builder) opens by its address (from a university row) and is drawn only while it is open
// s1270 (SS-Programme-Control 26 Nov 2026 17:47): the pages that draw the search bar (PageSearch.jsx) at their top: the long ones, where a setting, control or
// section was a long scroll away. Each page lists only its own tabs and what it has drawn, so a role never sees a result it cannot open.
export const SEARCH_PAGES = ['delivery', 'readers', 'environment', 'services', 'layer1', 'coverage', 'health', 'jobs', 'migration']
// s1270: plain words a tab is also known by, for the page search (PageSearch.jsx). Kept apart from the tab list so the menu stays one line per tab.
export const TAB_FIND = {
  'readers.workbench': 'reader configuration extraction rules acceptance rules visual builder marks samples test review activate',
  'readers.universities': 'providers readers onboarding build waves readiness field checks',
  'readers.maintenance': 'reader gate maintenance cohort first failed stage review activate',
  'evidence.pages': 'official course pages source find links',
  'layer4.holds': 'flags raise release hold soft reason recheck',
  'environment.settings': 'pipeline settings job sizes retries caps limits circuit breakers schedulers consumer apis website zoho alerts retention housekeeping',
  'environment.integrations': 'keys outside services secrets resources services overview',
  'environment.engine': 'engine control scheduler rollup targets run now pause resume priority restart stuck catch-up yearly refresh mode kick university d74 pickers',
  'environment.api': 'calls requests keys versions rotation website zoho error rate',
  'environment.backup': 'restore rollback setting values published switch',
  'environment.portal': 'portal ui branding logo favicon colours announcement header footer links disclaimer accuracy notice proposal pdf match pill cricos badges fee display default view destination tabs draft publish preview',
}

export function shownTabs(page, rank, active = '') { return allowedTabs(page, rank).filter(t => !t.hidden || t.key === active) }
export function canOpen(pageKey, rank) { const p = PAGES[pageKey]; return Boolean(p) && rank >= p.min }

/**
 * Resolve an address or a page name to {page, tab, params}.
 * Accepts a new page key, a new slug, a new label, an old slug, or an old label
 * (for example 'Layer 4 — Human Resolution' or 'Statistics & Rankings').
 */
export function resolveTarget(target, params = new URLSearchParams()) {
  const p = new URLSearchParams(params)
  const raw = String(target || '')
  let hit = null
  if (PAGES[raw]) hit = { page: raw }
  else {
    const s = slugify(raw)
    if (s === 'administration' && p.get('section')) { hit = LEGACY_ADMIN_SECTIONS[p.get('section')] || LEGACY.administration; p.delete('section') }
    else if (LEGACY[s]) hit = LEGACY[s]
    else if (BY_SLUG[s]) hit = { page: BY_SLUG[s] }
    else if (BY_LABEL[s]) hit = { page: BY_LABEL[s] }
  }
  if (!hit) return { page: 'dashboard', tab: '', params: new URLSearchParams(), unknown: Boolean(raw) }
  const tab = p.get('tab') || hit.tab || ''
  p.delete('tab')
  // CF-247 UI-V743-Navigation: every address of the retired Layer 2/3 page opens the page its tab moved to
  if (hit.page === 'layer2') return movedLayer23(tab, p)
  if (hit.view && !p.get('view')) p.set('view', hit.view)
  for (const [k, v] of Object.entries(hit.set || {})) if (!p.get(k)) p.set(k, v)
  // Layer 1 tabs moved in v2.15.112 (and v2.15.301): old links keep working.
  if (hit.page === 'layer1' && MOVED_L1[tab]) { const m = MOVED_L1[tab]; for (const [k, v] of Object.entries(m.set || {})) if (!p.get(k)) p.set(k, v); return { page: m.page, tab: m.tab, params: p } }
  // v2.15.301 (Platform Admin, 20 Oct 2026): the menu decisions. Every moved or retired tab opens its new place.
  if (hit.page === 'layer1') return { page: 'layer1', tab: '', params: p }
  if (hit.page === 'reference' && tab === 'imports') return { page: 'rankings', tab: 'datasets', params: p }
  if (hit.page === 'reference' && ['dates', 'links'].includes(tab)) { if (!p.get('type')) p.set('type', tab); return { page: 'reference', tab: '', params: p } }
  // v2.15.301: Scholarships › Extraction is on Models & services › AI; v2.16.0: under the Scholarship pages service (its results are on Coverage)
  if (hit.page === 'scholarships' && tab === 'extraction') { for (const [k, v] of [['card', 'services.ai.services'], ['at', 'services.ai.services'], ['service', 'scholarship_extraction']]) if (!p.get(k)) p.set(k, v); return { page: 'services', tab: 'ai', params: p } }
  // v2.16.0: a retired AI card (on either Models & services tab) opens the AI tab at the pane that replaced it
  if (hit.page === 'services') {
    const asked = [...String(p.get('card') || '').split(','), p.get('at') || ''].filter(Boolean)
    const pane = asked.map(c => RETIRED_AI_CARDS[c]).filter(Boolean).pop()
    if (pane) {
      if (asked.includes('services.ai.provider-description-prompt') && !p.get('service')) p.set('service', 'provider_description')
      p.set('card', pane); p.set('at', pane)
      return { page: 'services', tab: 'ai', params: p }
    }
  }
  if (hit.page === 'coverage' && tab === 'flags') return { page: 'layer4', tab: 'holds', params: p }
  if (hit.page === 'coverage' && tab === 'progress' && p.get('view') === 'running') { p.delete('view'); return { page: 'jobs', tab: 'tasks', params: p } }
  if (hit.page === 'coverage' && tab === 'progress' && p.get('view') === 'levers') { p.delete('view'); return { page: 'environment', tab: 'settings', params: p } }
  // SS-020 step 4 (Decision 269): Progress (Overview, Journeys) is on Layer 2/3 › Operations; Build adapter is a Universities row action
  if (hit.page === 'coverage' && tab === 'progress') return { page: 'delivery', tab: '', params: p }
  if (hit.page === 'health' && tab === 'readiness') return { page: 'migration', tab: '', params: p }
  if (hit.page === 'rankings' && ['qilt', 'prisms'].includes(tab)) { if (!p.get('data')) p.set('data', tab); return { page: 'rankings', tab: 'datasets', params: p } }
  // SS-020 step 3 (Decision 269, 3 Nov 2026): Toolsets & limits and Fetchers are Services & limits; Integration queue › Pipeline yield is on
  // Queues & yield (?view=yield on the old tab opens it)
  if (hit.page === 'services' && ['limits', 'fetchers'].includes(tab)) return { page: 'services', tab: 'services', params: p }
  if (hit.page === 'health' && tab === 'integration' && p.get('view') === 'yield') { p.delete('view'); return { page: 'health', tab: 'queues', params: p } }
  // v2.15.124: Readiness by area is part of Attributes; Layer 1 › Sources is Operations › Sources.
  // SS-020 follow-up (4 Nov 2026): the old Schedules tab (refresh schedules) opens Layer 1 › Sources, which edits them now
  if (hit.page === 'jobs' && tab === 'schedules') return { page: 'layer1', tab: '', params: p }
  // UI-CoverageCompletenessSimplification: Coverage has no tabs; the old Courses, Attributes and Readiness by area addresses open Course coverage
  if (hit.page === 'coverage' && ['courses', 'attributes', 'domains'].includes(tab)) return { page: 'coverage', tab: '', params: p }
  // v2.15.200 (Decision 254): Coverage › Universities and the retired Layer 2 tabs open Layer 2 › Adapters.
  if (hit.page === 'coverage' && tab === 'universities') return { page: 'readers', tab: 'universities', params: p }
  // v2.15.300: Counsellor reports, Priority queue and Scrapers & fetchers retired
  if (hit.page === 'coverage' && tab === 'reports') return inboxOf('counsellor_report', p)
  if (hit.page === 'jobs' && tab === 'priority') return { page: 'readers', tab: 'universities', params: p }
  // v2.15.246: Source settings and Manual batch runs are part of Layer 1 › Sources.
  // v2.15.122: the Layer 3 Models list is Platform settings › Models & services (still true after Layer 3 retired).
  // v2.15.252 (Platform Admin, 12 Oct 2026): every other Layer 3 address (Control, Work queue, ...) opens Layer 2 › Adapters.
  // v7.2 PR-D D4: the old Layer 3 addresses (and their Models redirect) are retired with the other old addresses
  // v2.15.252: the Layer 4 AI send-back tab retired with Layer 3; the old address opens the Review queue.
  if (hit.page === 'layer4' && tab === 'sendback') return inboxOf('course_link', p)
  // v2.15.300 (Platform Admin, 20 Oct 2026): the old Layer 4 tabs open the Inbox on their kind
  if (hit.page === 'layer4' && tab === 'review') return inboxOf('course_link', p)
  if (hit.page === 'layer4' && tab === 'aireview') return inboxOf('held_scholarship', p)
  if (hit.page === 'layer4' && tab === 'websites') return inboxOf('website_needed', p)
  // v2.15.253 (Platform Admin, 12 Oct 2026): retired Layer 4 tabs. Flagged values, Fee rules and Blocks open the Review queue;
  // Attributes (central page approvals) opens Layer 2 › Onboarding (v2.15.258); Scholarship publishing opens Scholarships › Coverage.
  if (hit.page === 'layer4' && ['flags', 'rules', 'blocks'].includes(tab)) return inboxOf('course_link', p)
  if (hit.page === 'layer4' && tab === 'attributes') return inboxOf('central_to_approve', p)
  // v2.15.258 (bug 12/10-01): Providers › Onboarding moved to Layer 2 › Onboarding (v2.15.300: Layer 2/3 › Universities)
  if (hit.page === 'providers' && tab === 'onboarding') return { page: 'readers', tab: 'universities', params: p }
  if (hit.page === 'layer4' && tab === 'publishing') return { page: 'scholarships', tab: 'coverage', params: p }
  // v2.15.169 (Decision 249) moved Scholarships › Publishing to Layer 4; v2.15.253 retired that tab, so it opens Scholarships › Coverage.
  if (hit.page === 'scholarships' && tab === 'publishing') return { page: 'scholarships', tab: 'coverage', params: p }
  // v2.15.174: Scholarships › Course links retired; the old address opens the list
  if (hit.page === 'scholarships' && tab === 'links') return { page: 'scholarships', tab: 'list', params: p }
  return { page: hit.page, tab, params: p }
}

function inboxOf(kind, p) { if (!p.get('kind')) p.set('kind', kind); return { page: 'layer4', tab: 'inbox', params: p } }

/** The canonical address for a page, tab and extra parameters. */
export function hrefFor(pageKey, tab = '', params = {}, { explicit = false } = {}) {
  // CF-247 UI-V743-Navigation: a moved page key (layer2) links straight to the page its tab moved to
  if (!PAGES[pageKey] && LEGACY[slugify(pageKey)]) {
    const r = resolveTarget(pageKey, new URLSearchParams(Object.entries({ ...(params || {}), ...(tab ? { tab } : {}) }).filter(([, v]) => v !== '' && v != null).map(([k, v]) => [k, String(v)])))
    // COORD-S1 UI-7 item 4 (S3-Build QA-1 #4, 04:15): an old address that names its own tab (adapter-builder, enrich-fields, enrichment-plan), or a tab
    // passed in the parameters, keeps it explicit
    return hrefFor(r.page, r.tab, Object.fromEntries(r.params), { explicit: Boolean(tab) || Boolean(params?.tab) || Boolean(LEGACY[slugify(pageKey)]?.tab) || explicit })
  }
  const page = PAGES[pageKey] || PAGES.dashboard
  const q = new URLSearchParams()
  const first = page.tabs?.[0]?.key
  // CF-247 UI-V743-Navigation (S3-Build QA-1, 19 Dec 2026 20:50): when an address explicitly asks for a first tab that some roles
  // who may open the page may not open (explicit), the canonical address keeps tab= so the role explanation survives a reload.
  // Links (explicit false) stay as before: the first tab is left out.
  const firstGated = explicit && Boolean(first) && (page.tabs[0].min || 0) > Math.min(...page.tabs.map(t => t.min || 0), page.min || Infinity)
  if (tab && (tab !== first || firstGated)) q.set('tab', tab)
  for (const [k, v] of Object.entries(params || {})) if (v !== '' && v != null && k !== 'tab') q.set(k, String(v))
  const s = q.toString()
  return `#${page.slug}${s ? `?${s}` : ''}`
}

/** CF-247 UI-V743-Navigation (S3-Build QA-1, 19 Dec 2026 20:50): the canonical address for an opened address. A tab the address
 *  asks for on the same page, or on a moved Layer 2/3 address, is kept even when it is the first tab, if some roles that may open
 *  the page may not open that tab, so the role explanation survives a reload. A redirect that only chooses a default tab
 *  (for example an old Progress view that opens Settings) stays without tab=. */
export function canonicalHref(route, query, r) {
  const key = slugify(route || '')
  const asked = new URLSearchParams(query || '').has('tab')
  const hit = LEGACY[key]
  // COORD-S1 UI-5 (S3-Build QA-1, 20 Dec 2026 00:16): an old address that names its own tab (for example adapter-builder or
  // enrich-fields) is explicit with no query; the page is recognised by its key as well as its slug; a plain page address
  // (#reader-workbench) asks for no tab
  const samePage = key === r.page || key === slugify(PAGES[r.page]?.slug || '')
  const explicit = Boolean(hit?.tab) || (asked && (samePage || hit?.page === 'layer2' || hit?.page === r.page))
  return hrefFor(r.page, r.tab, Object.fromEntries(r.params), { explicit })
}

/** The tab to show: the requested one if the user may open it, else the first they may open. */
export function effectiveTab(pageKey, requested, rank) {
  const tabs = allowedTabs(PAGES[pageKey], rank)
  if (!tabs.length) return ''
  return tabs.some(t => t.key === requested) ? requested : tabs[0].key
}
