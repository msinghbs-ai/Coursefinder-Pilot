// Display rules of Control plane › Workflow & automations (s1794). The read (public.admin_workflow_automations_v1) returns the university
// workflow steps with where each runs, every university's recent runs and last run, the jobs still on a Supabase schedule, and every
// retiring or paused job (simple flow v1.1 sections 2a and 2b, D82). These rules only turn its values into words.

export const whereLabels = {
  database: ['Database', 'Supabase, started on demand by the workflow controller'],
  fetcher: ['Fetcher', 'Plain HTTP first; Firecrawl only when a page needs it'],
  reader_container: ['Reader container', 'The Cloudflare reader container, on demand'],
}

export const stageLabels = {
  plan: 'Plan', fetch: 'Fetch and store pages', read: 'Read fields', admit: 'Prove and admit', validate: 'Validate',
  publish: 'Publish', report: 'Report', requalify: 'Requalify the mapping',
}

export const triggerLabels = { scheduled: 'Controller tick', on_demand: 'On demand', changed_pages: 'Page change' }

export const stateTones = { done: 'good', failed: 'bad', refused: 'bad' }

export function words(value) {
  const label = String(value ?? '').replace(/[_-]+/g, ' ').trim()
  return label ? label[0].toUpperCase() + label.slice(1).toLocaleLowerCase('en-AU') : '—'
}

export const whereLabel = where => (whereLabels[where] ?? [words(where), ''])
export const stageLabel = stage => stageLabels[stage] || words(stage)
export const triggerLabel = trigger => triggerLabels[trigger] || words(trigger)
export const stateTone = state => stateTones[state] || 'warn'

// A run's stage as words, from the workflow's own steps (the read sends the stage number).
export function runStage(last, steps) {
  if (!last) return '—'
  if (last.held_stage) return stageLabel(last.held_stage)
  const step = (steps ?? []).find(s => Number(s.seq) === Number(last.stage_seq))
  return step ? `${num0(last.stage_seq)}. ${stageLabel(step.stage)}` : last.stage_seq ? `Stage ${last.stage_seq}` : '—'
}
const num0 = v => String(v ?? '')

// A recorded reason in plain words: codes such as PLAN_COVERAGE_BELOW keep their detail after the colon.
export function reasonText(reason) {
  if (!reason) return ''
  const text = String(reason)
  const m = text.match(/^([A-Z][A-Z0-9_]+)(?::\s*(.*))?$/)
  if (!m) return text
  return m[2] ? `${words(m[1])}: ${m[2]}` : words(m[1])
}

// A retiring or paused job: whether the component register marks it retiring yet, and whether it has been switched on again.
export function retireState(job) {
  if (job?.active) return { key: 'on', label: 'Switched on', tone: 'bad' }
  if (job?.status === 'retiring') return { key: 'retiring', label: 'Retiring', tone: 'neutral' }
  return { key: 'unmarked', label: 'Off, not marked retiring', tone: 'warn' }
}

export const retireFilters = [
  { key: 'all', label: 'All' },
  { key: 'unmarked', label: 'Not marked retiring' },
  { key: 'on', label: 'Switched on' },
  { key: 'retiring', label: 'Retiring' },
]

export function retireCounts(list) {
  const counts = { all: 0, retiring: 0, unmarked: 0, on: 0 }
  for (const job of list ?? []) { counts.all += 1; counts[retireState(job).key] += 1 }
  return counts
}

export function jobMatches(job, query) {
  if (!query) return true
  return [job.job, job.area, job.replaced_by, job.note].filter(Boolean).join(' ').toLocaleLowerCase('en-AU').includes(query)
}

// Jobs switched on again first, then those the register does not mark yet, then the rest by retire date (the read's own order).
export function sortRetiring(list) {
  const rank = { on: 0, unmarked: 1, retiring: 2 }
  return [...(list ?? [])].map((job, i) => ({ job, i })).sort((a, b) => (rank[retireState(a.job).key] - rank[retireState(b.job).key]) || (a.i - b.i)).map(x => x.job)
}
