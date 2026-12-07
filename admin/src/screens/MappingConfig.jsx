import React, { useEffect, useState } from 'react'
import { Badge, Empty, ReadProblem } from '../components/ui.jsx'
import { rpc, useRpc } from '../lib/api.js'
import { when } from '../lib/format.js'
import { controlById, controlVisible } from '../lib/controls.js'
import { bandRows, bandsValue, calendarForm, calendarValue, checkText, parseJson, patternsForm, patternsValue, pretty } from '../lib/mappingConfigView.js'

// Universities & mappings › Configuration (s1781; COORD-20261207-360 item 3; C92). One university's mapping, read live by version from
// public.admin_mapping_config_v1. A PIM Admin edits one section at a time (calendar, fee bands, patterns, page view or any other) and saves it
// as a new DRAFT version with a reason (control mapping.config.save). Saving never qualifies or activates anything.

const minReason = 8 // fixed: the reason rule of admin_mapping_config_save_v1, shown so the form agrees with the database
const structured = ['calendar', 'fee_bands', 'patterns']

function SaveBar({ provider, baseVersion, section, value, disabled, onSaved }) {
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState(null)
  const [error, setError] = useState(null)
  const ready = !disabled && !busy && [...reason.trim()].length >= minReason
  async function save() {
    if (!ready) return
    setBusy(true); setError(null); setResult(null)
    try {
      const saved = await rpc(controlById('mapping.config.save').via.rpc, {
        p_provider: provider, p_base_version: baseVersion, p_section: section, p_value: value, p_reason: reason.trim(),
      })
      if (saved?.ok !== true || !saved.version) { setError({ message: 'The draft was not confirmed as saved. Reload and check the versions.' }); return }
      setResult(saved); setReason(''); onSaved(saved.version)
    } catch (failure) { setError(failure) } finally { setBusy(false) }
  }
  return <div className="stack" data-control="mapping.config.save" data-section={section}>
    <label>Reason for this change<input value={reason} disabled={disabled || busy} onChange={event => setReason(event.target.value)}/></label>
    <div><button type="button" className="btn primary" disabled={!ready} onClick={save}>{busy ? 'Saving…' : 'Save as a new draft'}</button></div>
    {result && <p className="notice ok" role="status">Saved as draft v{result.version}. {checkText(result.check)}</p>}
    <ReadProblem error={error}/>
  </div>
}

function Field({ label, value, onChange, disabled, type = 'text' }) {
  return <label>{label}<input type={type} value={value ?? ''} disabled={disabled} onChange={event => onChange(event.target.value)}/></label>
}

function RowList({ rows, setRows, blank, disabled, render, addLabel }) {
  return <div className="stack">
    {rows.length === 0 && <Empty>None yet.</Empty>}
    {rows.map((row, index) => <fieldset key={index} className="card stack">
      {render(row, patch => setRows(rows.map((item, i) => i === index ? { ...item, ...patch } : item)))}
      {!disabled && <div><button type="button" className="btn" onClick={() => setRows(rows.filter((_, i) => i !== index))}>Remove</button></div>}
    </fieldset>)}
    {!disabled && <div><button type="button" className="btn" onClick={() => setRows([...rows, { ...blank }])}>{addLabel}</button></div>}
  </div>
}

function CalendarSection({ calendar, canEdit, save }) {
  const [form, setForm] = useState(() => calendarForm(calendar))
  useEffect(() => setForm(calendarForm(calendar)), [calendar])
  const set = patch => setForm(value => ({ ...value, ...patch }))
  return <div className="stack">
    <Field label="Year" value={form.year} disabled={!canEdit} onChange={year => set({ year })}/>
    <label className="inline"><input type="checkbox" checked={form.defaultIntakes} disabled={!canEdit}
      onChange={event => set({ defaultIntakes: event.target.checked })}/> Use the calendar's start dates as intakes when a course page lists none (default intakes)</label>
    <Field label="Calendar evidence id" value={form.evidenceId} disabled={!canEdit} onChange={evidenceId => set({ evidenceId })}/>
    <Field label="Calendar source page" value={form.source} disabled={!canEdit} onChange={source => set({ source })}/>
    {Array.isArray(calendar?.evidence) && <p className="muted small wrap">Evidence held: {calendar.evidence.map(item => item?.id).filter(Boolean).join(', ')}</p>}
    <h4>Periods</h4>
    <RowList rows={form.periods} setRows={periods => set({ periods })} blank={{ name: '', date: '', quote: '' }} disabled={!canEdit} addLabel="Add a period"
      render={(row, patch) => <>
        <Field label="Period" value={row.name} disabled={!canEdit} onChange={name => patch({ name })}/>
        <Field label="Start date" type="date" value={row.date} disabled={!canEdit} onChange={date => patch({ date })}/>
        <Field label="Quote from the calendar" value={row.quote} disabled={!canEdit} onChange={quote => patch({ quote })}/>
      </>}/>
    <h4>Months named on course pages</h4>
    <RowList rows={form.months} setRows={months => set({ months })} blank={{ month: '', period: '' }} disabled={!canEdit} addLabel="Add a month"
      render={(row, patch) => <>
        <Field label="Month" value={row.month} disabled={!canEdit} onChange={month => patch({ month })}/>
        <Field label="Period (or periods, separated by commas)" value={row.period} disabled={!canEdit} onChange={period => patch({ period })}/>
      </>}/>
    {save(calendarValue(calendar, form))}
  </div>
}

function FeeBandsSection({ bands, canEdit, save }) {
  const [rows, setRows] = useState(() => bandRows(bands))
  useEffect(() => setRows(bandRows(bands)), [bands])
  return <div className="stack">
    <RowList rows={rows} setRows={setRows} disabled={!canEdit} addLabel="Add a fee band"
      blank={{ band: '', titlesRe: '', levels: '', amount: '', period: '', periodsPerYear: '', quote: '', evidenceId: '', extra: null }}
      render={(row, patch) => <>
        <Field label="Band" value={row.band} disabled={!canEdit} onChange={band => patch({ band })}/>
        <Field label="Course titles (pattern)" value={row.titlesRe} disabled={!canEdit} onChange={titlesRe => patch({ titlesRe })}/>
        <Field label="Study levels (separated by commas)" value={row.levels} disabled={!canEdit} onChange={levels => patch({ levels })}/>
        <Field label="Amount" value={row.amount} disabled={!canEdit} onChange={amount => patch({ amount })}/>
        <Field label="Period of the amount" value={row.period} disabled={!canEdit} onChange={period => patch({ period })}/>
        <Field label="Periods a year" value={row.periodsPerYear} disabled={!canEdit} onChange={periodsPerYear => patch({ periodsPerYear })}/>
        <Field label="Quote from the fee page" value={row.quote} disabled={!canEdit} onChange={quote => patch({ quote })}/>
        <Field label="Fee evidence id" value={row.evidenceId} disabled={!canEdit} onChange={evidenceId => patch({ evidenceId })}/>
      </>}/>
    {save(bandsValue(rows))}
  </div>
}

function PatternsSection({ patterns, canEdit, save }) {
  const [form, setForm] = useState(() => patternsForm(patterns))
  useEffect(() => setForm(patternsForm(patterns)), [patterns])
  return <div className="stack">
    <h4>Intake patterns</h4>
    <RowList rows={form.intakes} setRows={intakes => setForm(value => ({ ...value, intakes }))} disabled={!canEdit} addLabel="Add an intake pattern"
      blank={{ re: '', kind: '', period: '', extra: null }}
      render={(row, patch) => <>
        <label>Pattern<textarea rows={2} value={row.re} disabled={!canEdit} onChange={event => patch({ re: event.target.value })}/></label>
        <Field label="Kind" value={row.kind} disabled={!canEdit} onChange={kind => patch({ kind })}/>
        <Field label="Calendar period" value={row.period} disabled={!canEdit} onChange={period => patch({ period })}/>
      </>}/>
    <h4>Fee and other text patterns</h4>
    <RowList rows={form.texts} setRows={texts => setForm(value => ({ ...value, texts }))} disabled={!canEdit} addLabel="Add a text pattern"
      blank={{ key: '', value: '' }}
      render={(row, patch) => <>
        <Field label="Name (for example fee, fee_year_block, fee_page_year)" value={row.key} disabled={!canEdit} onChange={key => patch({ key })}/>
        <label>Pattern<textarea rows={2} value={row.value} disabled={!canEdit} onChange={event => patch({ value: event.target.value })}/></label>
      </>}/>
    {save(patternsValue(patterns, form))}
  </div>
}

function JsonSection({ name, value, canEdit, save }) {
  const [text, setText] = useState(() => pretty(value))
  useEffect(() => setText(pretty(value)), [value])
  const parsed = parseJson(text)
  return <div className="stack">
    <label>{name} (JSON; empty removes the section)<textarea rows={8} className="mono" value={text} disabled={!canEdit} onChange={event => setText(event.target.value)}/></label>
    {!parsed.ok && <p className="notice bad" role="alert">Not valid JSON: {parsed.error}</p>}
    {save(parsed.ok ? parsed.value : undefined, !parsed.ok)}
  </div>
}

export function MappingConfig({ provider, access, controls, onChanged }) {
  const [version, setVersion] = useState(null)
  const [extra, setExtra] = useState('')
  const read = useRpc('admin_mapping_config_v1', { p_provider: provider.provider_id, p_version: version })
  const d = read.data
  const mapping = d?.mapping ?? {}
  const isLatest = d && (d.version ?? 0) === d.latest_version
  const canEdit = Boolean(isLatest) && controlVisible('mapping.config.save', access, controls.state)
  const others = Object.keys(mapping).filter(key => !structured.includes(key))
  const save = section => (value, invalid = false) => <SaveBar provider={provider.provider_id} baseVersion={d?.latest_version ?? 0} section={section}
    value={value ?? null} disabled={!canEdit || invalid || value === undefined}
    onSaved={() => { setVersion(null); read.reload(); onChanged() }}/>
  return <div className="card stack" data-mapping-config>
    <h3>Configuration</h3>
    <ReadProblem error={read.error} onRetry={read.reload}/>
    {d && <>
      <label>Version<select value={d.version ?? ''} onChange={event => setVersion(event.target.value ? Number(event.target.value) : null)}>
        {(d.versions ?? []).map(v => <option key={v.version} value={v.version}>v{v.version} · {v.state}{v.version === d.latest_version ? ' (latest)' : ''}</option>)}
        {!(d.versions ?? []).length && <option value="">No version yet</option>}
      </select></label>
      {d.version && <p className="small">v{d.version} <Badge tone={d.state === 'active' ? 'good' : 'neutral'}>{d.state}</Badge> · by {d.created_by || '—'} · {when(d.created_at)}{d.reason ? ` · ${d.reason}` : ''}</p>}
      <p className="small">{checkText(d.check)}</p>
      {!isLatest && <p className="muted small">This is an earlier version. Choose the latest version to change it; every change starts from the latest.</p>}
      {isLatest && !canEdit && <p className="muted small">Saving a draft needs the PIM Admin role.</p>}
      <p className="muted small">Each save makes a new draft version with your reason. It is tested by the platform's own qualification; it is never qualified or switched on from here.</p>
      <details open><summary>Calendar</summary><CalendarSection calendar={mapping.calendar} canEdit={canEdit} save={save('calendar')}/></details>
      <details><summary>Fee bands</summary><FeeBandsSection bands={mapping.fee_bands} canEdit={canEdit} save={save('fee_bands')}/></details>
      <details><summary>Intake and fee patterns</summary><PatternsSection patterns={mapping.patterns} canEdit={canEdit} save={save('patterns')}/></details>
      {others.map(key => <details key={key}><summary>{key === 'page_view' ? 'Page view' : key}</summary>
        <JsonSection name={key} value={mapping[key]} canEdit={canEdit} save={save(key)}/></details>)}
      {canEdit && <details><summary>Add a section</summary>
        <label>Section name<input value={extra} onChange={event => setExtra(event.target.value.trim())}/></label>
        {extra && /^[a-z][a-z0-9_]*$/.test(extra) && !Object.hasOwn(mapping, extra)
          ? <JsonSection name={extra} value={null} canEdit={canEdit} save={save(extra)}/>
          : extra ? <p className="muted small">Use a new name in lower case, for example fee_schedule.</p> : null}
      </details>}
    </>}
  </div>
}
