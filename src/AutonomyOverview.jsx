import React, { useEffect, useState } from 'react'
import { supabase } from './lib/supabase'
import { Button, Empty, Loading, Metric, SectionTitle, fmtDate, fmtDateTime, fmtNumber, fmtShare } from './ui-kit'
import './autonomy.css'

const unavailable = 'Not available yet'

export function AutonomyUnavailable() {
  return <section className="m-panel aut-panel" role="status"><Empty text={unavailable}/></section>
}

function counts(part, total) {
  return `${fmtNumber(part)} of ${fmtNumber(total)}`
}

function readOverview(data) {
  if (data?.as_of && Array.isArray(data.admission_by_country) && Array.isArray(data.admission_by_field) &&
    Array.isArray(data.runs_by_state) && (!data.spend_today || Array.isArray(data.spend_today.by_request_source))) {
    return data
  }
  // s1691 returns Brain counts. Its exception count is usable before the other Overview figures are added.
  if (Number.isSafeInteger(data?.classes) && Number.isSafeInteger(data?.exceptions)) {
    return { open_exceptions: data.exceptions }
  }
  return null
}

function Figures({ title, help, rows, empty = unavailable }) {
  return <section className="m-panel aut-panel">
    <SectionTitle level={2} title={title} subtitle={help}/>
    {rows?.length ? <dl className="aut-figures">
      {rows.map(({ key, label, value }) => <div key={key}>
        <dt>{label}</dt>
        <dd>{value}</dd>
      </div>)}
    </dl> : <Empty text={rows ? empty : unavailable}/>}
  </section>
}

export default function AutonomyOverview() {
  const [result, setResult] = useState({ state: 'loading' })
  const [reload, setReload] = useState(0)

  useEffect(() => {
    const controller = new AbortController()
    async function load() {
      try {
        const { data, error } = await supabase.rpc('admin_brain_overview_v1').abortSignal(controller.signal)
        if (controller.signal.aborted) return
        if (error?.code === 'PGRST202') setResult({ state: 'unavailable' })
        else {
          const overview = error ? null : readOverview(data)
          setResult(overview ? { state: 'ready', data: overview } : { state: 'failed' })
        }
      } catch {
        if (!controller.signal.aborted) setResult({ state: 'failed' })
      }
    }
    load()
    return () => controller.abort()
  }, [reload])

  function retry() {
    setResult({ state: 'loading' })
    setReload(value => value + 1)
  }

  if (result.state === 'unavailable') return <AutonomyUnavailable/>
  if (result.state === 'loading') return <section className="m-panel aut-panel" role="status"><Loading label="Reading the overview…"/></section>
  if (result.state === 'failed') return <section className="m-panel aut-panel">
    <p role="alert">Could not read the overview.</p>
    <Button onClick={retry}>Try again</Button>
  </section>

  const { as_of: asOf, admission_by_country: countries, admission_by_field: fields, runs_by_state: runs,
    spend_today: spend, engine_writes: writes, stalls_found: stalls, open_exceptions: exceptions,
    activity_window: activityWindow } = result.data
  const windowLabel = activityWindow?.from && activityWindow?.to
    ? `${fmtDateTime(activityWindow.from)} to ${fmtDateTime(activityWindow.to)}`
    : undefined
  return <div className="m-page-stack" data-autonomy-overview>
    <section className="m-panel aut-panel">
      <SectionTitle level={2} title="Activity" subtitle={asOf && `Updated ${fmtDateTime(asOf)}`}/>
      <div className="cf-metric-grid">
        <Metric label="Engine share of writes" value={writes ? fmtShare(writes.engine, writes.total, 'No writes') : unavailable}
          detail={writes && `${counts(writes.engine, writes.total)} writes`}/>
        <Metric label="Stalls found" value={stalls ? `${fmtNumber(stalls.platform)} by the platform` : unavailable}
          detail={stalls && `${fmtNumber(stalls.chat)} by chats`}/>
        <Metric label="Open exceptions" value={exceptions ?? unavailable}/>
      </div>
      {windowLabel && <p className="aut-note">Writes and stalls counted from {windowLabel}.</p>}
    </section>
    <div className="aut-grid">
      <Figures title="Universities on automated admission"
        help="Each university is counted once if automatic admission is on for any field."
        rows={countries?.map(row => ({ key: row.country_code, label: row.country_name, value: counts(row.universities_on, row.universities_total) }))}
        empty="No universities in scope."/>
      <Figures title="Automated admission by field"
        help="A university can appear under more than one field."
        rows={fields?.map(row => ({ key: `${row.country_code}:${row.module}`, label: `${row.country_name} · ${row.module_label}`, value: fmtNumber(row.universities_on) }))}
        empty="No fields have automatic admission on."/>
      <Figures title="Engine runs by status"
        help="Counts live university runs."
        rows={runs?.map(row => ({ key: row.state, label: row.state_label, value: fmtNumber(row.runs) }))}
        empty="No university runs yet."/>
      <Figures title="Spend today"
        help={spend && `Credits used by completed on-demand crawls on ${fmtDate(spend.date)} (Sydney time).`}
        rows={spend && [
          { key: 'total', label: 'Firecrawl credits used', value: fmtNumber(spend.credits_used) },
          ...(spend.credits_cap == null ? [] : [{ key: 'cap', label: 'Daily credit cap', value: fmtNumber(spend.credits_cap) }]),
          ...spend.by_request_source.map(row => ({
            key: `source:${row.requested_via}`, label: row.source_label, value: fmtNumber(row.credits_used),
          })),
        ]}/>
    </div>
  </div>
}
