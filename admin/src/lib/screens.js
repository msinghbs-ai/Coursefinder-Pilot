import { ADMIN_ENTRY_RANK, PIM_ADMIN_RANK } from './access.js'

// The 12 control-plane screens of the v7.2 flow page (D38). Each one edits declared state; the platform carries it out; approval gates stay as
// they are. `reads` names the purpose-built RPC each screen loads (never the old heavy admin_read calls); `state` says whether it is built.
// `contract` is the id of the RPC contract posted to Coordination (claude/mailbox/admin-ui.md) for S1-Build.
export const SCREENS = [
  { id: 'home', order: 1, path: '/', label: 'Home', title: 'Home: service levels', minRank: ADMIN_ENTRY_RANK, state: 'contract', contract: 'C1',
    reads: ['admin_home_summary_v1'], summary: 'Consumer API calls, 95th-percentile time and errors; spend; open decisions.' },
  { id: 'countries', order: 2, path: '/countries', label: 'Countries', title: 'Countries', minRank: PIM_ADMIN_RANK, state: 'planned',
    reads: [], summary: 'Country packs: identity scheme, fee basis, calendar terms, source classes, projection rule, owners and budget.' },
  { id: 'mappings', order: 3, path: '/mappings', label: 'Universities and mappings', title: 'Universities and mappings', minRank: PIM_ADMIN_RANK, state: 'built', contract: 'C2',
    reads: ['admin_mapping_overview_v1', 'admin_mapping_modules_v1'], summary: 'Per university and field: draft, qualified and active mapping versions, with evidence. Activate and Roll back for the Platform Admin.' },
  { id: 'sources', order: 4, path: '/sources', label: 'Sources and editions', title: 'Sources and editions', minRank: PIM_ADMIN_RANK, state: 'planned',
    reads: [], summary: 'Official sources by class and their yearly editions.' },
  { id: 'routes', order: 5, path: '/routes', label: 'Routes and builds', title: 'Routes and builds', minRank: PIM_ADMIN_RANK, state: 'planned',
    reads: [], summary: 'Reader routes, their builds, golden sets and the build each job is pinned to.' },
  { id: 'rules', order: 6, path: '/rules', label: 'Rules', title: 'Rules', minRank: PIM_ADMIN_RANK, state: 'planned',
    reads: [], summary: 'Triage and admission rules, their versions and what each one closed.' },
  { id: 'layer4', order: 7, path: '/layer4', label: 'Layer 4 inbox', title: 'Layer 4 inbox', minRank: ADMIN_ENTRY_RANK, state: 'contract', contract: 'C4',
    reads: ['admin_layer4_inbox_summary_v1'], summary: 'Pending items typed by field, age and owner.' },
  { id: 'maintenance', order: 8, path: '/maintenance', label: 'Maintenance and freshness', title: 'Maintenance and freshness', minRank: PIM_ADMIN_RANK, state: 'planned',
    reads: [], summary: 'Freshness clock per field, link and lifecycle checks, rollover.' },
  { id: 'consumers', order: 9, path: '/consumers', label: 'Consumers', title: 'Consumers', minRank: PIM_ADMIN_RANK, state: 'planned',
    reads: [], summary: 'Consumer register: contract, fields, countries, quota, service level and completeness.' },
  { id: 'jobs', order: 10, path: '/jobs', label: 'Jobs, burst and spend', title: 'Jobs, burst and spend', minRank: PIM_ADMIN_RANK, state: 'built', contract: 'C3',
    reads: ['admin_jobs_overview_v1'], summary: 'Container jobs per chat (labels), progress, pauses and cost; Firecrawl use.' },
  { id: 'ai', order: 11, path: '/ai', label: 'AI routes', title: 'AI routes', minRank: PIM_ADMIN_RANK, state: 'planned',
    reads: [], summary: 'Qualified service, model and prompt triples; budget and calls through the model gateway.' },
  { id: 'owners', order: 12, path: '/owners', label: 'Owners and approvals', title: 'Owners and approvals', minRank: ADMIN_ENTRY_RANK, state: 'planned',
    reads: [], summary: 'Decisions waiting, each with its recommended option; ownership per provider and field.' },
]

export const screenFor = path => SCREENS.find(s => s.path === path) || null
