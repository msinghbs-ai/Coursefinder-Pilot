import { ADMIN_ENTRY_RANK, PIM_ADMIN_RANK, PLATFORM_ADMIN_RANK } from './access.js'

// Screen register of the new Admin, design v1.1 (4 Dec 2026, Drive M3 › Admin UI, studysearch-admin-v72-lightweight-mockups-v1.1):
// the catalogue as the current Admin has it, the v7.2 control plane, the Portal's settings and branches, and sign-in and access.
// `state`: built (on this branch), ready (its backend is live; next to build), contract (waits for an RPC contract with S1-Build),
// planned (its backend is not designed yet). `reads` names what the screen loads (never the heavy admin_read pages, G11).
// `from` is where the screen lives in the current Admin today, so it can retire there once it is live here.
// `minRank` follows the current Admin's own minimum for that screen; the database checks every read and action again.
const CURATOR = ADMIN_ENTRY_RANK
const OPERATOR = 4 // fixed: role rule (Pipeline Operator), as in the current Admin
const VIEWER = 1   // fixed: role rule; the Admin itself opens from Curator, so Viewer-level screens show to every Admin user

const S = (section, id, label, path, minRank, state, reads, contract, from, summary) => ({ section, id, label, title: label, path, minRank, state, reads, contract, from, summary })

// v7.2 PR-D D5 (Platform Admin 9 Dec 2026 17:45): 'Configuration' is the one home for configuration (Rule 0 item 2), beside the Control plane.
export const SECTIONS = ['', 'Catalogue', 'Autonomy', 'Configuration', 'Control plane', 'Quality', 'Consumers & AI', 'Portal', 'Access', 'Governance', 'Help']

export const SCREENS = [
  S('', 'home', 'Home', '/', CURATOR, 'built', ['admin_brain_overview_v1', 'admin_brain_streams_v1', 'admin_served_and_cost_v1'], null, 'Dashboard', 'What the engine handles and what needs a person, what was admitted but is not served, and the cost per admitted row.'),

  S('Catalogue', 'courses', 'Courses', '/courses', VIEWER, 'contract', ['admin_catalogue_v1'], 'C6', 'Courses', 'Every course, with its sources and evidence.'),
  S('Catalogue', 'providers', 'Providers', '/providers', VIEWER, 'contract', ['admin_catalogue_v1'], 'C6', 'Providers (Providers, Campuses, Logos, Archived)', 'Providers, their campuses, logos and archive.'),
  S('Catalogue', 'contacts', 'Provider contacts', '/provider-contacts', VIEWER, 'contract', ['admin_catalogue_v1'], 'C6', 'Provider contacts', 'International recruitment contacts for each provider.'),
  S('Catalogue', 'scholarships', 'Scholarships', '/scholarships', VIEWER, 'contract', ['admin_catalogue_v1'], 'C6', 'Scholarships (list, coverage)', 'Scholarships, where each value came from, and what is published.'),
  S('Catalogue', 'entry', 'Entry requirements', '/entry-requirements', VIEWER, 'ready', ['admin_aer'], null, 'Entry requirements', 'Academic entry requirements by country of prior education.'),
  S('Catalogue', 'rankings', 'Rankings & statistics', '/rankings', VIEWER, 'contract', ['admin_catalogue_v1'], 'C6', 'Rankings & statistics', 'THE, ARWU, QS, QILT and PRISMS, side by side.'),
  S('Catalogue', 'destination', 'Destination data', '/destination-data', CURATOR, 'ready', ['admin_destination_overview'], null, 'Destination data', 'Country and city datasets the website and Zoho read.'),
  S('Catalogue', 'reference', 'Reference data', '/reference-data', CURATOR, 'ready', [], null, 'Reference data', 'Key dates, reference sites, the API field dictionary and grade scales.'),

  S('Autonomy', 'roadblocks', 'Roadblocks', '/roadblocks', PLATFORM_ADMIN_RANK, 'built', ['admin_brain_roadblocks_v1', 'admin_brain_roadblock_classes_v1', 'admin_brain_playbooks_v1'], null, '— (new, D70)', 'See recent issues, plus the steps and available totals for each kind of roadblock.'),
  S('Autonomy', 'university-funnel', 'University funnel', '/university-funnel', PLATFORM_ADMIN_RANK, 'built', ['admin_university_funnel_v1'], null, '— (new, D70)', 'See each priority university and field: pages stored and read, rows verified, admitted and held, and runs refused by reason. Run now previews and starts an on-demand run for one university.'),
  S('Autonomy', 'playbooks', 'Playbooks', '/playbooks', PLATFORM_ADMIN_RANK, 'built', ['admin_brain_playbooks_v1', 'admin_brain_learning_v1'], null, '— (new, D70)', 'The steps the engine uses and what the weekly review recommends.'),
  S('Autonomy', 'exceptions', 'Exceptions', '/exceptions', PLATFORM_ADMIN_RANK, 'built', ['admin_brain_exceptions_v1'], null, '— (new, D70)', 'Problems that need a person, grouped by the day they opened.'),
  S('Autonomy', 'onboarding', 'Onboarding', '/onboarding', PLATFORM_ADMIN_RANK, 'built', ['admin_brain_onboarding_v1'], null, 'Layer 2/3 Build & enrich (onboarding)', 'See workflow progress, provider stages and new register sources.'),
  S('Autonomy', 'learning', 'Learning', '/learning', PLATFORM_ADMIN_RANK, 'built', ['admin_brain_learning_v1'], null, '— (new, D70)', 'Repeated fixes and weekly suggestions to improve playbooks.'),
  S('Autonomy', 'digest', 'Digest', '/digest', PLATFORM_ADMIN_RANK, 'built', ['admin_brain_digest_v1', 'admin_brain_overview_v1'], null, '— (new, D70)', 'What the engine opened, solved and spent each hour.'),

  S('Configuration', 'configuration', 'Configuration', '/configuration', CURATOR, 'built', [], null, '— (new, PR-D D5)', 'One home for configuration: every university, course and field setting is a row changed here, never code. Each screen below, with whether it is live.'),
  S('Configuration', 'mappings', 'Universities & mappings', '/mappings', PIM_ADMIN_RANK, 'built', ['admin_mapping_overview_v1', 'admin_mapping_modules_v1', 'admin_mapping_config_v1'], 'C2', 'Layer 2/3 Build & enrich (part)', 'Per university and field: draft, qualified and active mapping versions, with evidence. Edit each section of the mapping (calendar, fee bands, patterns, page view) as a new draft. Activate and Roll back for the Platform Admin.'),
  S('Configuration', 'rules', 'Rules', '/rules', CURATOR, 'built', ['admin_reader_rules_v1'], null, 'Settings › Toolsets & limits › Reader rules', 'Reader rules: the words, patterns, years and periods each reader accepts, for every university and for one. The Platform Admin changes a rule with a reason; it applies at the next read.'),
  S('Configuration', 'sources', 'Sources & editions', '/sources', CURATOR, 'contract', ['admin_sources_v1'], 'C7', 'Layer 1 Register', 'Every source the pipeline reads, and its yearly editions.'),
  S('Configuration', 'routes', 'Routes & builds', '/routes', PIM_ADMIN_RANK, 'planned', [], null, '—', 'Reader routes, their builds, golden sets and the build each job is pinned to.'),
  S('Configuration', 'jobs', 'Jobs, burst & spend', '/jobs', PIM_ADMIN_RANK, 'built', ['admin_jobs_overview_v1'], 'C3', 'Scheduled jobs, Platform health (part)', 'Container jobs per chat (labels), progress, pauses and cost; Firecrawl use; on-demand runs and their results.'),
  S('Configuration', 'workflow', 'Workflow & automations', '/workflow', CURATOR, 'built', ['admin_workflow_automations_v1'], null, 'Scheduled jobs (Automations)', 'The university workflow steps and where each runs, each university\'s last on-demand run and result, and the old Supabase jobs being retired (D82).'),
  S('Configuration', 'layer4', 'Layer 4 inbox', '/layer4', CURATOR, 'built', ['admin_layer4_causes_v1'], null, 'Layer 4 Review', 'Every waiting item grouped by cause, with age alerts, the evidence of the oldest items and a batch decision for each cause.'),

  S('Control plane', 'requests', 'Requests inbox', '/requests', PLATFORM_ADMIN_RANK, 'built', ['admin_inbox_v1'], 'C15', '— (new, Platform Admin 4 Dec 13:12)', 'Data gaps reported by Portal and Admin users. Resolve each by an edit or an on-demand job; the reporter is told.'),
  S('Control plane', 'maintenance', 'Maintenance & freshness', '/freshness', CURATOR, 'built', ['admin_currency_summary_v1'], 'C16', 'Coverage & completeness', 'Whether each university\'s course links, international fees and intakes are current: open notes by code, the trend since yesterday and the engine step each note has queued. Run now on a university\'s notes previews and starts an on-demand run.'),
  S('Control plane', 'countries', 'Countries', '/countries', PIM_ADMIN_RANK, 'planned', [], null, '—', 'Country packs: identity, fee basis, calendar, sources, owners and budget.'),

  S('Quality', 'evidence', 'Evidence', '/evidence', CURATOR, 'contract', ['admin_evidence_v1'], 'C7', 'Evidence', 'Saved source pages and files, and what they changed.'),
  S('Quality', 'human-edits', 'Human edits', '/human-edits', OPERATOR, 'ready', ['admin_layer4_inbox'], null, 'Human Edits & Periodic Audit', 'Descriptions a person edited before admitting them.'),

  S('Consumers & AI', 'consumers', 'Consumers & API', '/consumers', OPERATOR, 'ready', ['admin_api_usage'], null, 'Settings › API usage', 'Consumer register, keys and usage by version.'),
  S('Consumers & AI', 'ai', 'AI routes', '/ai', CURATOR, 'planned', [], null, 'Models & services › AI', 'Qualified service, model and prompt triples; budget and calls.'),

  S('Portal', 'portal-settings', 'Portal settings & branding', '/portal-settings', PLATFORM_ADMIN_RANK, 'built', ['admin_portal_settings_v1'], null, 'Settings › Portal UI & Branding', 'The Portal\'s brand, display and footer settings: Draft, then Publish with a reason.'),
  S('Portal', 'branches', 'Branches & teams', '/branches', PLATFORM_ADMIN_RANK, 'built', ['portal_branches_v1'], 'C10', '— (branch register only)', 'Study Square branches and partner offices, and who belongs to each.'),

  S('Access', 'users', 'Users & roles', '/users', PLATFORM_ADMIN_RANK, 'built', ['admin-user-management', 'portal_branches_v1'], 'C12', 'Users & roles', 'Who can sign in to the Admin and the Portal, and what each person may do.'),
  S('Access', 'sign-in', 'Sign-in & email', '/sign-in', PLATFORM_ADMIN_RANK, 'built', ['admin_auth_template_settings_read', 'admin_email_delivery_read'], 'C12', 'Users & roles › Links & Email Templates', 'Sign-in addresses for each app, invitation and reset emails, and the sender.'),

  S('Governance', 'owners', 'Owners & approvals', '/owners', CURATOR, 'planned', [], null, '— (mailbox today)', 'Decisions waiting, each with its recommended option; ownership per field.'),
  S('Governance', 'settings', 'Settings', '/settings', PLATFORM_ADMIN_RANK, 'planned', [], null, 'Settings (settings, integrations, backup)', 'Pipeline settings, integrations and backup.'),
  S('Governance', 'go-live', 'Go-live checklist', '/go-live', PLATFORM_ADMIN_RANK, 'planned', [], null, 'Go-live checklist', 'What must pass before Production, with the v7.2 gates.'),

  S('Help', 'guides', 'Guides', '/guides', VIEWER, 'planned', [], null, 'Guides', 'The platform guide, role guides and the SOPs.'),
].map((s, i) => ({ ...s, order: i + 1 }))

export const screenFor = path => SCREENS.find(s => s.path === path) || null
