// UI-ReaderGapQueue (Platform Admin 1 Jan 2027 20:14; READER-GAP-QUEUE-V743.md section 4; COORD-S1 release 695): the live list of missing readers, one cell for each
// institution and field, from the server (public.admin_reader_gap_queue_v1). The states, causes and next steps are the server's; only their names are written here.
const bad = () => { throw new Error('List of missing readers not readable') }
const PAGE = 2000  // fixed: the largest page the server answers
export const FIELDS = {link: 'Link', fee: 'Fee', start: 'Start date', closing_date: 'Closing date', english: 'English', entry_text: 'Entry text', country_marks: 'Marks by country', description: 'Description', delivery: 'Delivery mode', campus: 'Campus', awards: 'Awards'}
export const STATES = {
  works: {label: 'Works', tone: 'high', meaning: 'This field was read at this institution by the reader in use, since that reader was confirmed.'},
  not_tied: {label: 'Not proven', tone: 'low', meaning: 'It is switched on, but no reading of this field by the reader in use is proven.'},
  waits_for_review: {label: 'In review', tone: 'neutral', meaning: 'A setting passed its test and waits for a person.'},
  draft: {label: 'Draft', tone: 'neutral', meaning: 'A setting is written and not tested yet.'},
  no_setting: {label: 'No setting', tone: 'gap', meaning: 'Pages are stored; nobody has written the setting for this field.'},
  no_page: {label: 'No page', tone: 'gap', meaning: 'No page of the institution is stored.'},
  engine_gap: {label: 'Needs a change', tone: 'last', meaning: 'A person found that no setting can read it; the platform needs a change.'},
  not_published: {label: 'Not published', tone: 'empty', meaning: 'A person found that the institution does not publish it. It opens again on the day to look again.'},
  blocked: {label: 'Blocked', tone: 'empty', meaning: 'The institution\'s website does not let the page be read. It is never gone round.'},
}
export const QUEUES = {config: 'Settings', review: 'Review', build: 'Build'}
const text = value => (value === null || value === undefined ? null : typeof value === 'string' && value.length <= 2000 ? value : bad())
const time = value => (value === null || value === undefined ? null : Number.isFinite(Date.parse(value)) ? value : bad())
const count = value => (Number.isInteger(value) && value >= 0 ? value : bad())

export function readPage(input) {
  if (!input || !Array.isArray(input.rows) || !Number.isFinite(Date.parse(input.read_at))) bad()
  count(input.cells); count(input.total)
  return {at: input.read_at, total: input.total, rows: input.rows.map(r => {
    if (!r || !/^[0-9a-f-]{36}$/i.test(r.provider_id) || !/^[A-Z]{2}$/.test(r.country) || !text(r.institution) || !text(r.field) || !text(r.state) || typeof r.red !== 'boolean') bad()
    return {id: r.provider_id, country: r.country, name: r.institution, courses: count(r.courses), field: r.field, state: r.state, queue: text(r.queue), cause: text(r.cause), next: text(r.next_step), waiting: count(r.waiting), pages: count(r.pages),
      on: text(r.switched_on), draft: text(r.newest_draft), owner: text(r.owner), claimed: time(r.claimed_at), since: time(r.since), read: time(r.last_read), changed: time(r.last_change), red: r.red}
  })}
}

// one line for each institution; a field the server does not answer for one of them is refused, never shown as empty
export function grid(rows) {
  const fields = [...new Set(rows.map(r => r.field))], known = Object.keys(FIELDS)
  fields.sort((a, b) => (known.indexOf(a) + 1 || 99) - (known.indexOf(b) + 1 || 99) || a.localeCompare(b))
  const lines = new Map()
  for (const r of rows) {
    const line = lines.get(r.id) || {id: r.id, country: r.country, name: r.name, courses: r.courses, cells: {}}
    if (line.cells[r.field]) bad()
    line.cells[r.field] = r
    lines.set(r.id, line)
  }
  for (const line of lines.values()) if (Object.keys(line.cells).length !== fields.length) bad()
  return {fields, lines: [...lines.values()].sort((a, b) => b.courses - a.courses || a.name.localeCompare(b.name, 'en'))}
}

export const open = c => !['works', 'not_published', 'blocked'].includes(c.state)
export const fieldName = f => FIELDS[f] || f.replaceAll('_', ' ')
export const stateOf = s => STATES[s] || {label: s.replaceAll('_', ' '), tone: 'neutral', meaning: ''}
export const countryName = (iso, regions = []) => {
  const known = regions.find(r => r.iso === iso)?.name
  if (known) return known
  try { return new Intl.DisplayNames(['en-AU'], {type: 'region'}).of(iso) } catch { return iso }
}
export const matches = (c, show) => show === 'all' || (show === 'red' ? c.red : show === 'open' ? open(c) : show.startsWith('queue:') ? c.queue === show.slice(6) : c.state === show)

export async function loadReaders(client, signal) {
  let rows = [], first = null
  do {
    const {data, error} = await client.rpc('admin_reader_gap_queue_v1', {p_args: {all: true, limit: PAGE, offset: rows.length}}).abortSignal(signal)
    if (error) throw error
    const page = readPage(data)
    if (first && page.total !== first.total || !page.rows.length && page.total) bad()  // the list changed between two pages
    first = first || page
    rows = rows.concat(page.rows)
  } while (rows.length < first.total)
  return {at: first.at, ...grid(rows)}
}
