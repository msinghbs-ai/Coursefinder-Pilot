import React, { useState } from 'react'
import RunNow from '../components/RunNow.jsx'
import { Badge, Empty, ReadProblem, ScreenHead, Stat } from '../components/ui.jsx'
import { useRpc } from '../lib/api.js'
import { num, when } from '../lib/format.js'
import {
  CODE_GROUPS, evidenceLinks, hashFor, labelFor, openTotal, queuedText, selectionFrom, sortUniversities, stepLabel, stepStateLabels,
  trend, universityMatches, yesterdayTotal,
} from '../lib/freshnessView.js'

// Control plane › Maintenance & freshness (s1793; plan claude/s1-currency-validator-plan-2026-12-07.md section 3). Reads the currency
// validator's open notes from public.admin_currency_summary_v1 (contract C16): per university, the courses checked, the open notes by
// code, the trend since yesterday and the engine step each note has queued. A count opens the courses behind it, with each note and its
// evidence (the international view first). Read only: the validator itself opens, closes and queues; this screen changes nothing.

function go(path, selection) { location.hash = hashFor(path, selection) }

function CodeCount({ path, university, code, codes }) {
  const n = Number(university.open?.[code] ?? 0)
  if (!n) return null
  const label = labelFor(code, codes)
  return <button type="button" className="link inline" aria-label={`${label}: ${num(n)} at ${university.name}`}
    onClick={() => go(path, { provider: university.provider_id, code })}>{label} {num(n)}</button>
}

function UniversityRow({ path, university, codes, selected }) {
  const total = openTotal(university)
  const t = trend(total, yesterdayTotal(university))
  return <tr className={selected ? 'selected' : ''} data-provider={university.provider_id}>
    <td data-label="University"><strong>{university.name}</strong>
      {university.engine_not_updating && <div><Badge tone="bad" title={university.last_admission_at ? `Last admission ${when(university.last_admission_at)}` : 'No admission recorded'}>
        {labelFor('ENGINE_NOT_UPDATING', codes)}</Badge></div>}</td>
    <td data-label="Courses">{num(university.courses)}</td>
    {CODE_GROUPS.map(group => <td key={group.key} data-label={group.label}>
      <div className="stack tight">{group.codes.map(code => <CodeCount key={code} path={path} university={university} code={code} codes={codes}/>)}</div>
      {!group.codes.some(code => Number(university.open?.[code] ?? 0) > 0) && <span className="muted small">Current</span>}
    </td>)}
    <td data-label="Open notes">{total
      ? <button type="button" className="link inline" aria-label={`All ${num(total)} open notes at ${university.name}`}
          onClick={() => go(path, { provider: university.provider_id })}>{num(total)}</button>
      : '0'}</td>
    <td data-label="Since yesterday"><Badge tone={t.tone}>{t.text}</Badge></td>
    <td data-label="Engine step queued" className="small">{queuedText(university.queued)}</td>
  </tr>
}

function Note({ note, codes }) {
  const [stateLabel, tone] = stepStateLabels[note.step_state] ?? [note.step_state ? String(note.step_state) : 'Not queued', 'neutral']
  const links = evidenceLinks(note.evidence)
  return <li className="stack">
    <div className="button-row"><Badge tone="warn">{labelFor(note.code, codes)}</Badge><span className="small">Open since {when(note.opened_at)}</span></div>
    {note.message && <p className="wrap">{note.message}</p>}
    <dl className="facts">
      <div><dt>Engine step</dt><dd>{note.step_label || stepLabel(note.step)} <Badge tone={tone}>{stateLabel}</Badge></dd></div>
      {note.evidence?.captured_at && <div><dt>Page captured</dt><dd>{when(note.evidence.captured_at)}</dd></div>}
      {note.evidence?.content_hash && <div><dt>SHA-256</dt><dd className="wrap small">{note.evidence.content_hash}</dd></div>}
    </dl>
    {links.length
      ? <ul className="plain">{links.map(link => <li key={link.href}><a href={link.href} target="_blank" rel="noopener noreferrer">{link.label}</a></li>)}</ul>
      : <p className="muted small">No evidence page held.</p>}
  </li>
}

// s1795: the steps a note code's Run now starts with (the panel can switch to the whole workflow)
const RUN_STEPS_FOR_CODE = {
  LINK_NOT_INTERNATIONAL: ['plan', 'fetch', 'currency_validator'],
  FEE_PREVIOUS_YEAR: ['fetch', 'read', 'admit', 'validate', 'publish', 'currency_validator'],
  FEE_MISSING: ['fetch', 'read', 'admit', 'validate', 'publish', 'currency_validator'],
  INTAKE_PREVIOUS_YEAR: ['fetch', 'read', 'admit', 'validate', 'publish', 'currency_validator'],
  INTAKE_MISSING: ['fetch', 'read', 'admit', 'validate', 'publish', 'currency_validator'],
}

function CourseList({ screen, selection, codes, universities, access }) {
  const args = { p_provider: selection.provider, p_code: selection.code || null, p_page: selection.page }
  const read = useRpc(screen.reads[0], args)
  const data = read.data
  const courses = Array.isArray(data?.courses) ? data.courses : null
  const name = data?.provider?.name || universities?.find(u => u.provider_id === selection.provider)?.name || 'This university'
  const pageSize = Number(data?.page_size) || 0
  const total = Number(data?.total ?? 0)
  const pages = pageSize ? Math.max(1, Math.ceil(total / pageSize)) : 1
  const headingId = 'freshness-courses'
  return <section className="card stack" aria-labelledby={headingId} data-freshness-courses>
    <div className="button-row">
      <h2 id={headingId}>{name}: {selection.code ? labelFor(selection.code, codes) : 'all open notes'}</h2>
      <button type="button" className="btn small-btn" onClick={() => go(screen.path, {})}>Back to all universities</button>
      {selection.code && <button type="button" className="btn small-btn" onClick={() => go(screen.path, { provider: selection.provider })}>Every code</button>}
      <RunNow key={`${selection.provider}-${selection.code || ''}`} access={access} providerId={selection.provider} name={name}
        steps={RUN_STEPS_FOR_CODE[selection.code] || null} label={selection.code ? `Run now for ${labelFor(selection.code, codes).toLocaleLowerCase('en-AU')}` : 'Run now'}/>
    </div>
    <ReadProblem error={read.error} contract={screen.contract} onRetry={read.reload}/>
    {read.loading && <p className="muted">Loading the courses…</p>}
    {courses && <>
      <p className="muted small">{num(total)} {total === 1 ? 'course' : 'courses'}{pages > 1 ? `, page ${num(selection.page)} of ${num(pages)}` : ''}. Links open the international view where it is held.</p>
      {courses.length
        ? <ul className="stack plain">{courses.map(course => <li key={course.course_id} className="card stack" data-course={course.course_id}>
            <h3>{course.title || 'Untitled course'}{course.code ? <span className="muted small"> · {course.code}</span> : null}</h3>
            <ul className="stack plain">{(course.notes ?? []).map((note, i) => <Note key={`${note.code}-${i}`} note={note} codes={codes}/>)}</ul>
          </li>)}</ul>
        : <Empty>No open notes for this choice. The validator may have closed them since the counts were read.</Empty>}
      {pages > 1 && <div className="button-row" role="group" aria-label="Pages">
        <button type="button" className="btn small-btn" disabled={selection.page <= 1} onClick={() => go(screen.path, { ...selection, page: selection.page - 1 })}>Previous page</button>
        <button type="button" className="btn small-btn" disabled={selection.page >= pages} onClick={() => go(screen.path, { ...selection, page: selection.page + 1 })}>Next page</button>
      </div>}
    </>}
  </section>
}

export default function Freshness({ screen, route, access }) {
  const read = useRpc(screen.reads[0])
  const [search, setSearch] = useState('')
  const selection = selectionFrom(route?.params)
  const data = read.data
  const codes = data?.codes ?? null
  const totals = data?.totals ?? null
  const universities = Array.isArray(data?.universities) ? sortUniversities(data.universities) : null
  const query = search.trim().toLocaleLowerCase('en-AU')
  const shown = universities?.filter(u => universityMatches(u, query)) ?? null
  const withNotes = universities?.filter(u => openTotal(u) > 0).length ?? 0
  const notUpdating = universities?.filter(u => u.engine_not_updating).length ?? 0

  return <section className="stack" data-screen-body={screen.id}>
    <ScreenHead title={screen.title} summary={screen.summary} ms={read.ms} loading={read.loading} onReload={read.reload}/>
    <ReadProblem error={read.error} contract={screen.contract} onRetry={read.reload}/>
    {totals && <>
      <div className="stats">
        <Stat label="Courses checked" value={num(totals.courses)}/>
        <Stat label="Open notes" value={num(totals.open)}/>
        <Stat label="Universities with notes" value={num(withNotes)} note={`of ${num(universities?.length ?? 0)}`}/>
        <Stat label="Engine not updating" value={num(notUpdating)}/>
      </div>
      <p className="muted small">
        Last validator run {when(data.last_run_at)} (Melbourne time){data.reporting_year ? `, checking against ${data.reporting_year}` : ''}.
        Notes close by themselves when a later run passes. A count opens the courses behind it.
      </p>
      {totals.by_code && <dl className="facts" aria-label="Open notes by code">
        {CODE_GROUPS.flatMap(group => group.codes).map(code => <div key={code}><dt>{labelFor(code, codes)}</dt><dd>{num(totals.by_code[code] ?? 0)}</dd></div>)}
      </dl>}
    </>}
    {selection.provider && !read.error && <CourseList screen={screen} selection={selection} codes={codes} universities={universities} access={access}/>}
    {universities && <>
      <label>Find a university<input type="search" value={search} onChange={event => setSearch(event.target.value)}/></label>
      {shown.length
        ? <div className="table-wrap"><table className="grid compact" aria-label="Open notes by university">
            <thead><tr><th>University</th><th>Courses</th>{CODE_GROUPS.map(group => <th key={group.key}>{group.label}</th>)}<th>Open notes</th><th>Since yesterday</th><th>Engine step queued</th></tr></thead>
            <tbody>{shown.map(u => <UniversityRow key={u.provider_id} path={screen.path} university={u} codes={codes} selected={u.provider_id === selection.provider}/>)}</tbody>
          </table></div>
        : <Empty>{universities.length ? 'No university matches.' : 'The validator has not checked any university yet.'}</Empty>}
    </>}
  </section>
}
