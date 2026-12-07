import React, { useState } from 'react'
import { Badge, Empty, ReadProblem, ScreenHead, Stat } from '../components/ui.jsx'
import { useRpc } from '../lib/api.js'
import { num, when } from '../lib/format.js'
import {
  jobMatches, reasonText, retireCounts, retireFilters, retireState, runStage, sortRetiring, stageLabel, stateTone, triggerLabel, whereLabel, words,
} from '../lib/workflowView.js'

// Control plane › Workflow & automations (s1791; simple flow v1.1 sections 2a and 2b, D82). Read only, from
// public.admin_workflow_automations_v1: the university workflow's steps and where each runs, every university's runs in the last days
// (setting workflow.screen_days) with its last run and result, the jobs still on a Supabase schedule, and every retiring or paused job
// with its state, reason, replacement and retire date. Retiring a job stays the housekeeping rule's own steps; this screen shows them.

function day(value) {
  if (!value) return '—'
  const d = new Date(`${String(value).slice(0, 10)}T00:00:00Z`)
  return Number.isNaN(d.getTime()) ? '—' : new Intl.DateTimeFormat('en-AU', { timeZone: 'UTC', day: '2-digit', month: 'short', year: 'numeric' }).format(d)
}

function Steps({ template, steps }) {
  return <section className="card stack" aria-labelledby="wf-steps">
    <h2 id="wf-steps">Workflow steps{template?.label ? `: ${template.label}` : ''}</h2>
    <p className="muted small">The workflow controller and validator start each step on demand; the heavy work runs in the fetcher and the
      reader container. Reading work never runs as a Supabase scheduled lane (D82).{template ? ` Version ${template.version}.` : ''}</p>
    {steps.length
      ? <div className="table-wrap"><table className="grid compact" aria-label="Workflow steps">
          <thead><tr><th>#</th><th>Step</th><th>Runs where</th><th>What it does</th><th>On</th></tr></thead>
          <tbody>{steps.map(step => {
            const [where, hint] = whereLabel(step.runs_where)
            return <tr key={step.seq} data-step={step.seq}>
              <td data-label="#">{step.seq}</td>
              <td data-label="Step"><strong>{stageLabel(step.stage)}</strong>{step.engine_kind && <div className="muted small">{words(step.engine_kind)}</div>}</td>
              <td data-label="Runs where"><Badge tone="neutral" title={hint}>{where}</Badge></td>
              <td data-label="What it does" className="small">{step.description || '—'}</td>
              <td data-label="On">{step.on ? <Badge tone="good">On</Badge> : <Badge tone="bad">Off</Badge>}</td>
            </tr>
          })}</tbody>
        </table></div>
      : <Empty>No active university workflow.</Empty>}
  </section>
}

function Universities({ data, steps }) {
  const [search, setSearch] = useState('')
  const list = Array.isArray(data.universities) ? data.universities : []
  const query = search.trim().toLocaleLowerCase('en-AU')
  const shown = list.filter(u => !query || String(u.name ?? '').toLocaleLowerCase('en-AU').includes(query))
  return <section className="card stack" aria-labelledby="wf-unis">
    <h2 id="wf-unis">University runs, last {num(data.days)} {Number(data.days) === 1 ? 'day' : 'days'}</h2>
    {list.length > 0 && <label>Find a university<input type="search" value={search} onChange={event => setSearch(event.target.value)}/></label>}
    {shown.length
      ? <div className="table-wrap"><table className="grid compact" aria-label="University runs">
          <thead><tr><th>University</th><th>Runs</th><th>Last run</th><th>Started</th><th>Stage</th><th>Result</th></tr></thead>
          <tbody>{shown.map(u => <tr key={u.provider_id} data-provider={u.provider_id}>
            <td data-label="University"><strong>{u.name || 'Unnamed provider'}</strong></td>
            <td data-label="Runs" className="small">{num(u.runs)}: {num(u.done)} done, {num(u.stopped)} stopped, {num(u.open)} open</td>
            <td data-label="Last run">{u.last ? <><Badge tone={stateTone(u.last.state)}>{words(u.last.state)}</Badge> <span className="small">{triggerLabel(u.last.trigger)}</span></> : '—'}</td>
            <td data-label="Started" className="small">{when(u.last?.started_at)}{u.last?.ended_at ? ` to ${when(u.last.ended_at)}` : ''}</td>
            <td data-label="Stage" className="small">{runStage(u.last, steps)}</td>
            <td data-label="Result" className="small wrap">{reasonText(u.last?.reason) || (u.last?.state === 'done' ? 'Completed' : '—')}</td>
          </tr>)}</tbody>
        </table></div>
      : <Empty>{list.length ? 'No university matches.' : 'No university run in this time.'}</Empty>}
  </section>
}

function Scheduled({ jobs }) {
  return <section className="card stack" aria-labelledby="wf-scheduled">
    <h2 id="wf-scheduled">Still on a Supabase schedule ({num(jobs.length)})</h2>
    <p className="muted small">Every job still switched on in the Supabase scheduler, with its catalogue label and area.</p>
    {jobs.length
      ? <ul className="plain stack tight">{jobs.map(job => <li key={job.job} className="small"><strong>{job.label}</strong>
          <span className="muted"> · {job.area} · <span className="mono">{job.schedule}</span></span></li>)}</ul>
      : <Empty>No job is switched on.</Empty>}
  </section>
}

function Retiring({ jobs }) {
  const [filter, setFilter] = useState('all')
  const [search, setSearch] = useState('')
  const counts = retireCounts(jobs)
  const query = search.trim().toLocaleLowerCase('en-AU')
  const shown = sortRetiring(jobs).filter(job => (filter === 'all' || retireState(job).key === filter) && jobMatches(job, query))
  return <section className="card stack" aria-labelledby="wf-retiring">
    <h2 id="wf-retiring">Retiring Supabase jobs (D82)</h2>
    <p className="muted small">Each old lane is switched off, marked retiring with its replacement and retire date, then removed by a paste
      file for the Platform Admin once nothing has used it for the retention days. A job paused by a maintenance window and never
      restored is listed here too; until the register marks it, it shows as not marked retiring.</p>
    <div className="stats">
      <Stat label="Listed" value={num(counts.all)}/>
      <Stat label="Retiring" value={num(counts.retiring)}/>
      <Stat label="Off, not marked retiring" value={num(counts.unmarked)}/>
      <Stat label="Switched on again" value={num(counts.on)}/>
    </div>
    {counts.on > 0 && <p className="notice bad" role="alert">{num(counts.on)} {counts.on === 1 ? 'job marked retiring is' : 'jobs marked retiring are'} switched on.</p>}
    <div className="button-row" role="group" aria-label="Show">
      {retireFilters.map(f => <button type="button" key={f.key} className={`btn small-btn ${filter === f.key ? 'primary' : ''}`} aria-pressed={filter === f.key}
        onClick={() => setFilter(f.key)}>{f.label} ({num(counts[f.key])})</button>)}
    </div>
    <label>Find a job<input type="search" value={search} onChange={event => setSearch(event.target.value)}/></label>
    {shown.length
      ? <div className="table-wrap"><table className="grid compact" aria-label="Retiring jobs">
          <thead><tr><th>Job</th><th>State</th><th>Reason</th><th>Replaced by</th><th>Retire after</th></tr></thead>
          <tbody>{shown.map(job => {
            const state = retireState(job)
            const paused = job.paused_at ? `Paused ${when(job.paused_at)} (maintenance window ${job.window}), never restored.` : ''
            return <tr key={job.job} data-job={job.job}>
              <td data-label="Job"><strong className="wrap">{job.job}</strong>{job.area && <div className="muted small">{job.area}</div>}</td>
              <td data-label="State"><Badge tone={state.tone}>{state.label}</Badge></td>
              <td data-label="Reason" className="small wrap">{job.active ? 'Marked retiring, but switched on in the scheduler now.' : [paused, job.note && !(paused && /^switched off$/i.test(job.note)) ? words(job.note) : ''].filter(Boolean).join(' ') || '—'}</td>
              <td data-label="Replaced by" className="small wrap">{job.replaced_by || 'Not recorded yet'}</td>
              <td data-label="Retire after" className="small">{day(job.retire_after)}</td>
            </tr>
          })}</tbody>
        </table></div>
      : <Empty>No job matches.</Empty>}
  </section>
}

export default function Workflow({ screen }) {
  const read = useRpc(screen.reads[0])
  const data = read.data
  const steps = Array.isArray(data?.steps) ? data.steps : []
  const where = steps.reduce((acc, s) => ({ ...acc, [s.runs_where]: (acc[s.runs_where] ?? 0) + 1 }), {})
  return <section className="stack" data-screen-body={screen.id}>
    <ScreenHead title={screen.title} summary={screen.summary} ms={read.ms} loading={read.loading} onReload={read.reload}/>
    <ReadProblem error={read.error} contract={screen.contract} onRetry={read.reload}/>
    {data && <>
      <div className="stats">
        <Stat label="Steps in the database" value={num(where.database ?? 0)}/>
        <Stat label="Steps in the fetcher" value={num(where.fetcher ?? 0)}/>
        <Stat label="Steps in the reader container" value={num(where.reader_container ?? 0)}/>
        <Stat label="Universities run" value={num(data.universities?.length ?? 0)} note={`last ${num(data.days)} days`}/>
      </div>
      {data.observed_at && <p className="muted small">Read {when(data.observed_at)} (Melbourne time).</p>}
      <Steps template={data.template} steps={steps}/>
      <Universities data={data} steps={steps}/>
      <Retiring jobs={Array.isArray(data.retiring) ? data.retiring : []}/>
      <Scheduled jobs={Array.isArray(data.scheduled) ? data.scheduled : []}/>
    </>}
  </section>
}
