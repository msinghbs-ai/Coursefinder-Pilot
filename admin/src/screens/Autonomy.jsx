import React, { useState } from 'react'
import { Badge, Empty, ReadProblem, ScreenHead, Stat } from '../components/ui.jsx'
import { useRpc } from '../lib/api.js'
import { duration, num, usd, when } from '../lib/format.js'
import { controlVisible } from '../lib/controls.js'
import { useControlState } from '../lib/controlState.js'
import { DigestDelivery, ExceptionDecision, ExceptionReceipt, PlaybookSwitch, playbookCandidates } from './BrainControls.jsx'
import RunNow from '../components/RunNow.jsx'
import { ServedCost } from './ServedCost.jsx'

const unavailable = 'Not available yet'
const localDay = new Intl.DateTimeFormat('en-CA', { timeZone: 'Australia/Sydney', dateStyle: 'short' })
const dayLabel = new Intl.DateTimeFormat('en-AU', { timeZone: 'Australia/Sydney', dateStyle: 'long' })
const countryNames = new Intl.DisplayNames('en-AU', { type: 'region' })
const status = { queued: ['In progress', 'warn'], solved: ['Solved', 'good'], exception: ['Needs a person', 'bad'] }

function words(value) {
  const label = String(value ?? '').replace(/[_-]+/g, ' ').trim()
  return label ? label[0].toUpperCase() + label.slice(1) : '—'
}

function count(value) {
  return value == null ? unavailable : num(value)
}

function share(part, total) {
  return part != null && Number(total) > 0
    ? new Intl.NumberFormat('en-AU', { style: 'percent', maximumFractionDigits: 1 }).format(Number(part) / Number(total))
    : '—'
}

function BrainScreen({ screen, read, children }) {
  return <section className="stack" data-screen-body={screen.id}>
    <ScreenHead title={screen.title} summary={screen.summary} ms={read?.ms} loading={read?.loading} onReload={read?.reload}/>
    {read?.error?.kind === 'missing'
      ? <p className="notice" role="status">{unavailable}</p>
      : <ReadProblem error={read?.error} onRetry={read?.reload}/>}
    {children}
  </section>
}

function Rows({ columns, rows, empty }) {
  if (!rows.length) return <Empty>{empty}</Empty>
  return <div className="table-wrap">
    <table className="grid compact">
      <thead><tr>{columns.map(([label]) => <th key={label} scope="col">{label}</th>)}</tr></thead>
      <tbody>{rows.map(({ key, item }) => <tr key={key}>
        {columns.map(([label, read]) => <td data-label={label} key={label}>{read(item)}</td>)}
      </tr>)}</tbody>
    </table>
  </div>
}

function Region({ title, rows, columns, empty }) {
  return <section className="card">
    <h2>{title}</h2>
    {rows ? <Rows columns={columns} rows={rows} empty={empty}/> : <Empty>{unavailable}</Empty>}
  </section>
}

export function Home({ screen, access }) {
  const read = useRpc(screen.reads[0], undefined, access.isPlatformAdmin)
  const streams = useRpc(screen.reads[1], undefined, access.isPlatformAdmin)
  const overview = read.data
  const exceptions = overview?.open_exceptions ?? overview?.exceptions
  function refresh() {
    read.reload()
    streams.reload()
  }
  return <BrainScreen screen={screen} read={access.isPlatformAdmin ? { ...read, reload: refresh } : null}>
    {!access.isPlatformAdmin && <p className="notice">Autonomy figures are available to Platform Admins.</p>}
    {access.isPlatformAdmin && overview && <>
      <div className="stats">
        <Stat label="Roadblocks in progress" value={count(overview.queued)}/>
        <Stat label="Roadblocks solved" value={count(overview.solved)}/>
        <Stat label="Open exceptions" value={count(exceptions)} note={<a className="autonomy-link" href="#/exceptions">View exceptions</a>}/>
        <Stat label="Active playbooks" value={count(overview.active_playbooks)} note={<a href="#/playbooks">View playbooks</a>}/>
      </div>
      <div className="stats">
        <Stat label="Engine share of writes" value={overview.engine_writes ? share(overview.engine_writes.engine, overview.engine_writes.total) : unavailable}
          note={overview.engine_writes?.basis === 'settled_engine_fee_and_intake_rows_plus_pilot_change_receipts'
            ? 'Engine fee and intake rows and recorded pilot changes' : null}/>
        <Stat label="Stalls found" value={overview.stalls_found ? `${num(overview.stalls_found.platform)} by the platform` : unavailable}
          note={overview.stalls_found && `${num(overview.stalls_found.chat)} by chats`}/>
      </div>
      {overview.engine_writes?.since && <p className="muted small">Counts from {when(overview.engine_writes.since)} (Sydney time).</p>}
      {overview.as_of && <p className="muted small">Updated {when(overview.as_of)} (Sydney time).</p>}
      <ServedCost name={screen.reads[2]}/>
      <div className="autonomy-grid">
        <Region title="Universities on automated admission" empty="No universities in scope."
          columns={[[ 'Country', row => row.country_name ], [ 'Universities', row => `${num(row.universities_on)} of ${num(row.universities_total)}` ]]}
          rows={overview.admission_by_country?.map(row => ({ key: row.country_code, item: row }))}/>
        <Region title="Automated admission by field" empty="Automatic admission is off for all fields."
          columns={[[ 'Country', row => row.country_name ], [ 'Field', row => row.module_label ], [ 'Universities', row => num(row.universities_on) ]]}
          rows={overview.admission_by_field?.map(row => ({ key: `${row.country_code}:${row.module}`, item: row }))}/>
        <Region title="Engine runs by status" empty="No university runs yet."
          columns={[[ 'Status', row => row.state_label ], [ 'Runs', row => num(row.runs) ]]}
          rows={overview.runs_by_state?.map(row => ({ key: row.state, item: row }))}/>
        <section className="card">
          <h2>Spend today</h2>
          {overview.spend_today ? <>
            <p>{num(overview.spend_today.credits_used)} Firecrawl credits used
              {overview.spend_today.credits_cap != null && ` of ${num(overview.spend_today.credits_cap)}`}</p>
            {overview.spend_today.ai_usd != null && <p>AI spend {usd(overview.spend_today.ai_usd)}</p>}
            {overview.spend_today.paid_daily_cap_usd != null && <p>Paid daily cap {usd(overview.spend_today.paid_daily_cap_usd)}</p>}
            <Rows empty="No crawls recorded today."
              columns={[[ 'Requested by', row => row.source_label ], [ 'Credits used', row => num(row.credits_used) ]]}
              rows={(overview.spend_today.by_request_source ?? []).map(row => ({ key: row.requested_via, item: row }))}/>
          </> : <Empty>{unavailable}</Empty>}
        </section>
      </div>
    </>}
    {access.isPlatformAdmin && <CourseCoverage read={streams}/>}
  </BrainScreen>
}

const coverageFields = [
  ['Fees', 'fees'], ['Dated intakes', 'intakes'], ['Entry requirements', 'entry'],
  ['Official course links', 'links'], ['English requirements', 'english'], ['Descriptions', 'description'],
]

function CourseCoverage({ read }) {
  const snapshot = read.data
  const columns = [
    ['Provider type', row => words(row.provider_type)], ['Providers', row => num(row.providers)], ['Courses', row => num(row.courses)],
    ...coverageFields.map(([label, key]) => [label, row => {
      const recorded = row.fields?.[key]
      const total = row.courses
      if (recorded == null || total == null) return unavailable
      return <>{num(recorded)} of {num(total)}<span className="muted small block">{num(Number(total) - Number(recorded))} missing</span></>
    }]),
  ]
  return <section className="card" aria-labelledby="au-course-coverage">
    <h2 id="au-course-coverage">Australian course coverage</h2>
    {read.loading && <p className="muted small" role="status">Reading coverage…</p>}
    {read.error?.kind === 'missing' ? <Empty>{unavailable}</Empty> : <ReadProblem error={read.error} onRetry={read.reload}/>}
    {snapshot && !snapshot.hour && <Empty>No hourly coverage snapshot recorded yet.</Empty>}
    {snapshot?.hour && <>
      <p className="muted small">Active courses. Fees and dated intakes are for {snapshot.reporting_year}. Updated {when(snapshot.observed_at)} (Sydney time).</p>
      <Rows columns={columns} rows={snapshot.provider_types.map(row => ({ key: row.provider_type, item: row }))}
        empty="No active Australian courses in this snapshot."/>
    </>}
  </section>
}

function gapScope(row) {
  const provider = row.provider_name || (row.provider_id == null ? '' : `Provider ${num(row.provider_id)}`)
  return [provider, words(row.module ?? row.scope_kind)].filter(Boolean).join(' · ')
}

function timeOpen(row) {
  if (!row.opened_at) return '—'
  const opened = new Date(row.opened_at).getTime()
  const end = row.finished_at ? new Date(row.finished_at).getTime() : Date.now()
  const elapsed = end - opened
  return elapsed === 0 ? '0 s' : duration(elapsed)
}

const roadblockColumns = [
  ['Roadblock', row => words(row.class_label ?? row.class_key)],
  ['Scope', gapScope],
  ['Playbook', row => `Version ${num(row.version)}${row.step_label ? ` · ${row.step_label}` : ''}`],
  ['Attempts', row => count(row.attempts)],
  ['Cost', row => row.actual_usd == null ? unavailable : usd(row.actual_usd)],
  ['Opened', row => when(row.opened_at)],
  ['Time open', timeOpen],
  ['Outcome', row => <Badge tone={status[row.state]?.[1]}>{status[row.state]?.[0] ?? words(row.state)}</Badge>],
]

const roadblockStepColumns = [
  ['Version', step => `${num(step.version)} · ${step.active ? 'Active' : 'Inactive'}`],
  ['Step', step => `${num(step.position)}. ${step.label ?? words(step.action_kind)}`],
  ['Setting', step => step.enabled === true ? 'On' : step.enabled === false ? 'Off' : unavailable],
  ['Executor', step => {
    if (step.executor_exists === false) return 'Not built'
    if (step.executor_exists !== true) return unavailable
    return step.execution_mode === 'observation' ? 'Yes · Observation only' : 'Yes'
  }],
]

function groupPlaybookSteps(rows) {
  const classes = new Map()
  for (const step of rows) {
    if (!classes.has(step.class_key)) {
      classes.set(step.class_key, { class_key: step.class_key, label: step.label, steps: [] })
    }
    if (step.position != null) classes.get(step.class_key).steps.push({ ...step, label: null })
  }
  return [...classes.values()]
}

export function Roadblocks({ screen }) {
  const read = useRpc(screen.reads[0])
  const detail = useRpc(screen.reads[1])
  const playbooks = useRpc(screen.reads[2], undefined, detail.error?.kind === 'missing')
  const hasClassDetail = Array.isArray(detail.data)
  const classes = hasClassDetail ? detail.data : Array.isArray(playbooks.data) ? groupPlaybookSteps(playbooks.data) : null
  function refresh() {
    read.reload()
    detail.reload()
  }
  return <BrainScreen screen={screen} read={{ ...read, reload: refresh, loading: read.loading || detail.loading || playbooks.loading }}>
    {Array.isArray(read.data) && <Region title="Recent roadblocks" empty="No recent roadblocks." columns={roadblockColumns}
      rows={read.data.map(row => ({ key: row.gap_id, item: row }))}/>}
    <section className="stack" aria-labelledby="roadblock-classes">
      <h2 id="roadblock-classes">Roadblock classes</h2>
      {classes && <p className="muted small">Setting shows whether the step is on or off. Executor shows whether the code exists. Observation-only steps check progress or evidence.</p>}
      {classes && !hasClassDetail && <p className="notice" role="status">Showing the first page of playbook steps. Totals by class are not available yet.</p>}
      {!classes && !detail.loading && !playbooks.loading && <Empty>{unavailable}</Empty>}
      {classes?.length === 0 && <Empty>No roadblock classes recorded.</Empty>}
      {classes?.map(group => <section key={group.class_key} className="card stack">
        <h3>{group.label ?? words(group.class_key)}</h3>
        {hasClassDetail && <dl className="facts">
          <div><dt>Queued</dt><dd>{count(group.counts?.queued)}</dd></div>
          <div><dt>Solved</dt><dd>{count(group.counts?.solved)}</dd></div>
          <div><dt>In exception</dt><dd>{count(group.counts?.exception)}</dd></div>
        </dl>}
        <Rows columns={roadblockStepColumns} empty="No playbook steps recorded."
          rows={(group.steps ?? []).map(step => ({ key: `${step.version}:${step.position}`, item: step }))}/>
      </section>)}
    </section>
  </BrainScreen>
}

function byOpeningDay(items) {
  const groups = new Map()
  for (const item of items) {
    const date = new Date(item.opened_at ?? '')
    const day = Number.isNaN(date.getTime()) ? 'Opening date unavailable' : localDay.format(date)
    if (!groups.has(day)) groups.set(day, { label: day === 'Opening date unavailable' ? day : dayLabel.format(date), items: [] })
    groups.get(day).items.push(item)
  }
  return [...groups.entries()]
}

const universityFunnelColumns = [
  ['Field', row => words(row.field)],
  ['Pages stored', row => count(row.pages_stored)],
  ['Pages read', row => count(row.pages_read)],
  ['Rows verified', row => count(row.rows_ok)],
  ['Admitted', row => count(row.admitted)],
  ['Already filled', row => count(row.already_filled)],
  ['D57 checks passed', row => count(row.d57_valid)],
  ['Held by reason', row => {
    if (row.held_by_reason == null) return unavailable
    const reasons = Object.entries(row.held_by_reason)
    if (!reasons.length) return 'None recorded'
    return <ul>{reasons.map(([reason, total]) => <li key={reason}>
      {words(reason.toLowerCase())} · {count(total)}
    </li>)}</ul>
  }],
]

const refusedColumns = [
  ['Run', row => `${words(row.template)}${row.sandbox ? ' · Sandbox' : ''}`],
  ['Stage', row => words(row.stage)],
  ['Reason', row => row.reason === 'unrecorded' ? 'Not recorded' : row.reason],
  ['Runs', row => count(row.runs)],
  ['Last refused', row => when(row.last_at)],
]

function FunnelUniversity({ university, access }) {
  const rank = university.in_cohort && university.priority_rank != null ? `${num(university.priority_rank)}. ` : ''
  const headingId = `funnel-${university.provider_id}`
  const refused = university.refused ?? { total: null, by_reason: [] }
  return <section className="card stack" aria-labelledby={headingId}>
    <div className="card-head"><h3 id={headingId}>{rank}{university.provider}</h3>
      <RunNow access={access} providerId={university.provider_id} name={university.provider}/></div>
    {university.has_results
      ? <Rows columns={universityFunnelColumns} empty="No D74 results recorded."
          rows={(university.fields ?? []).map(row => ({ key: row.field, item: row }))}/>
      : <p className="muted">No D74 results yet for this reporting year.</p>}
    <p className="small">Refused runs: {count(refused.total)}{refused.total ? ` (live ${count(refused.live)}, sandbox ${count(refused.sandbox)})` : ''}</p>
    {refused.by_reason?.length > 0 && <Rows columns={refusedColumns} empty="No refused runs."
      rows={refused.by_reason.map(row => ({ key: `${row.stage}:${row.reason}`, item: row }))}/>}
  </section>
}

export function UniversityFunnel({ screen, access }) {
  const read = useRpc(screen.reads[0])
  const [search, setSearch] = useState('')
  const universities = Array.isArray(read.data?.universities) ? read.data.universities : null
  const query = search.trim().toLocaleLowerCase('en-AU')
  const matches = universities?.filter(row => (row.provider ?? '').toLocaleLowerCase('en-AU').includes(query)) ?? null
  const priority = matches?.filter(row => row.in_cohort) ?? []
  const others = matches?.filter(row => !row.in_cohort) ?? []
  return <BrainScreen screen={screen} read={read}>
    {read.data && !universities && <Empty>{unavailable}</Empty>}
    {universities && <>
      <p className="muted small">Reporting year {read.data.reporting_year ?? '—'}. Each field shows its D74 results. A university with no results says so, which is not the same as zero.</p>
      <label>Find a university<input type="search" value={search} onChange={event => setSearch(event.target.value)}/></label>
      <section className="stack" aria-labelledby="funnel-priority">
        <h2 id="funnel-priority">Priority universities</h2>
        {priority.length ? priority.map(row => <FunnelUniversity key={row.provider_id} university={row} access={access}/>)
          : <Empty>{universities.some(row => row.in_cohort) ? 'No priority university matches.' : 'No priority universities recorded.'}</Empty>}
      </section>
      <section className="stack" aria-labelledby="funnel-others">
        <h2 id="funnel-others">Other universities</h2>
        {others.length ? others.map(row => <FunnelUniversity key={row.provider_id} university={row} access={access}/>)
          : <Empty>{universities.some(row => !row.in_cohort) ? 'No other university matches.' : 'No other university has results or refused runs.'}</Empty>}
      </section>
    </>}
  </BrainScreen>
}

export function Exceptions({ screen, access }) {
  const read = useRpc(screen.reads[0])
  const controls = useControlState()
  const canDecide = !controls.loading && controlVisible('brain.exception.decide', access, controls.state)
  const [notice, setNotice] = useState('')
  const days = Array.isArray(read.data) ? byOpeningDay(read.data) : null
  return <BrainScreen screen={screen} read={read}>
    {notice && <p className="notice ok" role="status">{notice}</p>}
    {days?.length === 0 && <Empty>No exceptions need a decision.</Empty>}
    {days?.map(([day, group]) => <section key={day} className="stack">
      <h2>{group.label}</h2>
      <div className="autonomy-grid">
        {group.items.map(item => <article key={item.gap_id} className="card stack">
          <h3>{words(item.class_label ?? item.class_key)}</h3>
          <dl className="facts">
            <div><dt>Scope</dt><dd>{gapScope(item)}</dd></div>
            <div><dt>Reason</dt><dd>{words(item.reason_label ?? item.reason_code)}</dd></div>
            <div><dt>Playbook</dt><dd>Version {num(item.version)}</dd></div>
            <div><dt>Opened</dt><dd>{when(item.opened_at)}</dd></div>
            <div><dt>Reference</dt><dd>{num(item.gap_id)}</dd></div>
            <div><dt>Attempt details</dt><dd>{unavailable}</dd></div>
            <div><dt>Recommended decision</dt><dd>{unavailable}</dd></div>
          </dl>
          {item.decision && <ExceptionReceipt item={item}/>}
          {canDecide && Object.hasOwn(item, 'decision') && item.decision === null && <ExceptionDecision gapId={item.gap_id} onSaved={() => {
            setNotice(`Decision recorded for exception ${num(item.gap_id)}.`)
            read.reload()
          }}/>}
        </article>)}
      </div>
    </section>)}
  </BrainScreen>
}

export function Playbooks({ screen, access }) {
  const read = useRpc(screen.reads[0])
  const learning = useRpc(screen.reads[1])
  const controls = useControlState()
  const canSwitch = !controls.loading && controlVisible('brain.playbook.step', access, controls.state)
  const [notice, setNotice] = useState('')
  const rankings = new Map()
  for (const rank of learning.data?.rankings ?? []) {
    const key = `${rank.class_key}:${rank.version}:${rank.position}`
    if (!rankings.has(key)) rankings.set(key, rank)
  }
  function refresh() {
    read.reload()
    learning.reload()
  }
  const columns = [
    ['Roadblock', row => row.label],
    ['Version', row => row.version == null ? 'Awaiting a playbook' : `${num(row.version)} · ${row.active ? 'Active' : 'Inactive'}`],
    ['Step', row => row.position == null ? '—' : `${num(row.position)}. ${words(row.action_kind)} · ${row.enabled ? 'On' : 'Off'}`],
    ['Success', row => row.attempts ? `${share(row.solved, row.attempts)} of ${num(row.attempts)} attempts` : 'No recorded attempts'],
    ['Median cost', row => row.ranking ? usd(row.ranking.median_usd) : '—'],
    ['Median time', row => row.ranking ? (Number(row.ranking.median_ms) === 0 ? '0 s' : duration(row.ranking.median_ms)) : '—'],
    ['Last weekly review', row => row.ranking ? `Step ${row.position} → ${row.ranking.recommended_position}` : '—'],
  ]
  if (canSwitch && Array.isArray(read.data) && read.data.some(row => Object.hasOwn(row, 'e3_candidates'))) {
    columns.push(['Step switch', row => {
      const candidates = playbookCandidates(row)
      if (!row.active || row.position == null) return '—'
      if (!candidates.length) return 'No eligible evidence'
      return <PlaybookSwitch step={row} candidates={candidates} onSaved={changed => {
        setNotice(`Step ${changed.position} switched ${changed.enabled ? 'on' : 'off'} in playbook version ${changed.version}.`)
        refresh()
      }}/>
    }])
  }
  return <BrainScreen screen={screen} read={{
    ...read, reload: refresh, loading: read.loading || learning.loading,
    ms: Math.max(read.ms ?? 0, learning.ms ?? 0),
  }}>
    {notice && <p className="notice ok" role="status">{notice}</p>}
    {read.data && learning.error && <p className="notice" role="status">Weekly playbook review is unavailable.</p>}
    {Array.isArray(read.data) && <Rows empty="No playbooks recorded." columns={columns} rows={read.data.map(row => {
      const key = `${row.class_key}:${row.version}:${row.position}`
      return { key, item: { ...row, ranking: rankings.get(key) } }
    })}/>}
  </BrainScreen>
}

export function Onboarding({ screen }) {
  const read = useRpc(screen.reads[0])
  const counts = read.data
  const stages = [
    ['Country', row => /^[A-Z]{2}$/.test(row.country_code ?? '') ? countryNames.of(row.country_code) : 'Unspecified country'],
    ['Stage', row => words(row.status)],
    ['Count', row => num(row.total)],
  ]
  const workflows = [
    ['Workflow', row => row.label], ['Version', row => num(row.version)], ['Due', row => num(row.due)],
    ['Held', row => num(row.held)], ['Finished in 24 hours', row => num(row.done_24h)],
  ]
  return <BrainScreen screen={screen} read={read}>
    {counts && <>
      {counts.observed_at && <p className="muted small">Updated {when(counts.observed_at)} (Sydney time).</p>}
      <Region title="Workflows" columns={workflows} empty="No active onboarding workflows."
        rows={counts.workflows?.map(row => ({ key: `${row.template_key}:${row.version}`, item: row }))}/>
      <div className="autonomy-grid">
        <Region title="Provider onboarding" columns={stages} empty="No provider onboarding counts to show."
          rows={counts.providers?.map(row => ({ key: `${row.country_code}:${row.status}`, item: row }))}/>
        <Region title="Register sources" columns={stages} empty="No register sources in progress or updated in the last 24 hours."
          rows={counts.source_inductions?.map(row => ({ key: `${row.country_code}:${row.status}`, item: row }))}/>
      </div>
    </>}
  </BrainScreen>
}

export function Learning({ screen }) {
  const read = useRpc(screen.reads[0])
  return <BrainScreen screen={screen} read={read}>
    {read.data && <>
      <Region title="Weekly playbook suggestions" empty="No weekly suggestions recorded."
        columns={[[ 'Week starting', row => when(row.week_start) ], [ 'Roadblock', row => words(row.class_key) ],
          [ 'Version', row => num(row.version) ], [ 'Step order', row => `${row.position} → ${row.recommended_position}` ],
          [ 'Resolved', row => `${num(row.solved_count)} of ${num(row.sample_count)} attempts` ]]}
        rows={read.data.rankings?.map(row => ({ key: `${row.week_start}:${row.class_key}:${row.version}:${row.position}`, item: row }))}/>
      <Region title="Repeated fixes" empty="No repeated fixes meet the learning rules yet."
        columns={[[ 'Roadblock', row => words(row.class_key) ], [ 'Field', row => words(row.field) ], [ 'Fix', row => words(row.fix_action) ],
          [ 'Holds resolved', row => num(row.resolved_holds) ], [ 'Mapping version', row => num(row.mapping_version) ]]}
        rows={read.data.candidates?.map((row, index) => ({ key: `${row.class_key}:${row.provider_id}:${row.field}:${index}`, item: row }))}/>
    </>}
  </BrainScreen>
}

const digestCounts = [
  ['Opened', row => num(row.opened)], ['Solved', row => num(row.solved)],
  ['Exceptions', row => num(row.exceptions)], ['Cost', row => usd(row.actual_usd)],
]

function dailyDigests(hours) {
  const days = new Map()
  for (const hour of hours) {
    const date = new Date(hour.hour)
    const key = localDay.format(date)
    const day = days.get(key) ?? { label: dayLabel.format(date), hours: 0, opened: 0, solved: 0, exceptions: 0, actual_usd: 0 }
    day.hours += 1
    day.opened += Number(hour.opened)
    day.solved += Number(hour.solved)
    day.exceptions += Number(hour.exceptions)
    day.actual_usd += Number(hour.actual_usd)
    days.set(key, day)
  }
  return Array.from(days, ([key, item]) => ({ key, item }))
}

export function Digest({ screen, access }) {
  const read = useRpc(screen.reads[0])
  const overview = useRpc(screen.reads[1])
  const controls = useControlState()
  const canChoose = !controls.loading && overview.data && Object.hasOwn(overview.data, 'digest_delivery')
    && controlVisible('brain.digest.delivery', access, controls.state)
  function refresh() {
    read.reload()
    overview.reload()
  }
  return <BrainScreen screen={screen} read={{ ...read, reload: refresh }}>
    {canChoose && <DigestDelivery channel={overview.data.digest_delivery} onSaved={overview.reload}/>}
    {Array.isArray(read.data) && <>
      {read.data.length > 0 && <section className="card" aria-labelledby="digest-daily">
        <h2 id="digest-daily">Daily totals</h2>
        <p className="muted small">Totals use the hourly reports shown below, grouped by Sydney date.</p>
        <Rows columns={[[ 'Date', row => row.label ], [ 'Hours reported', row => num(row.hours) ], ...digestCounts]}
          rows={dailyDigests(read.data)}/>
      </section>}
      <section className="card" aria-labelledby="digest-hourly">
        <h2 id="digest-hourly">Hourly reports</h2>
        <Rows columns={[[ 'Hour', row => when(row.hour) ], ...digestCounts]} empty="No hourly reports recorded."
          rows={read.data.map(row => ({ key: row.hour, item: row }))}/>
      </section>
    </>}
  </BrainScreen>
}
