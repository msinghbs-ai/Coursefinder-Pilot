import {REASONS, whyFor} from './reasons.js'

// UI-CoverageToCourses (Platform Admin named approval, 1 Jan 2027 09:26; COORD-S1 release 670 section 2): the courses behind one number of this screen.
// The server finds, counts and pages them (public.admin_coverage_courses_v1); nothing is counted here. The number clicked is only compared with
// the list's total, so the screen can say that values changed. A course opens in Courses, at that field of the one existing editor.
export const PAGE = 25  // fixed: courses of one screen page
const SEVEN = ['description', 'official_link', 'fees', 'intakes', 'entry', 'english', 'scholarships'], THREE = ['official_link', 'fees', 'intakes']
export const fieldKey = (i, core) => (core ? THREE : SEVEN)[i]
export const COUNTS = {missing: 'missing', one_short: 'missing only this field', priority_missing: 'without this priority check', priority_one_short: 'missing only this priority check'}
export const reasonLabel = key => key === 'value_held' ? 'A value is held, without what the priority check asks for' : REASONS.find(r => r.key === key)?.label || key

// The number of the screen now, for the same group, providers, field, count and reason; null while the reasons are not read.
export function shownNumber(pick, rows, reasons) {
  const i = (pick.count.startsWith('priority') ? THREE : SEVEN).indexOf(pick.field)
  const mine = rows.filter(r => r.scope === pick.scope && (!pick.providers || pick.providers.includes(r.provider_id)))
  const of = r => {
    if (pick.reason) return reasons ? whyFor(reasons, r)?.[pick.reason]?.[i] ?? null : null
    if (pick.count === 'missing') return r.courses - r.filled[i]
    if (pick.count === 'one_short') return r.last_gaps[i]
    return pick.count === 'priority_missing' ? r.courses - r.core[i] : r.core_last[i]
  }
  return mine.reduce((n, r) => { const v = of(r); return n === null || v === null ? null : n + v }, 0)
}

// The editor's own names (src/RecordEditor.jsx). A scholarship is not a value of one course, so it has no editor there.
const EDIT = {description: 'description', official_link: 'url', fees: 'tuition', intakes: 'intakes', entry: 'entry', english: 'english'}
export const courseHref = (id, field) => '#courses?id=' + encodeURIComponent(id) + (field && EDIT[field] ? '&edit=' + EDIT[field] : '')
export const canAdd = (list, field) => list?.can_edit === true && Boolean(EDIT[field])

export async function loadCourses(client, pick, {find = '', offset = 0} = {}, signal) {
  const args = {scope: pick.scope, field: pick.field, count: pick.count, limit: PAGE, offset}
  if (pick.reason) args.reason = pick.reason
  if (pick.providers) args.provider_ids = pick.providers
  if (find.trim()) args.find = find.trim()
  const {data, error} = await client.rpc('admin_coverage_courses_v1', {p_args: args}).abortSignal(signal)
  if (error) throw error
  if (!data || !Number.isSafeInteger(data.total) || !Array.isArray(data.items)) throw new Error('Incomplete course list')
  return data
}
