// CF-247 Course Catalogue columns (Platform Admin mandate 5 Nov 2026 17:31; decision 19:14 §3): the Columns control, the person's saved layout
// and the cells of the new columns. The layout (visible columns, order, widths, sort, direction) is kept on the server per person
// (public.admin_table_layout), so it follows them to another device or browser. This browser keeps a copy as the fallback when the server cannot be
// reached; the older browser-only preferences (screen state, cf-colw:course widths) are read, never removed.
import { shownWords } from './lib/shown-words.js' // CF-247 UI-V743-Navigation (UI-5): registry labels stay as in the database; Reader is drawn
import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { ArrowDown, ArrowUp, Columns3, RotateCcw, Search, Undo2, X } from 'lucide-react'
import { supabase } from './lib/supabase'
import { StatusChip, fmtDate, fmtDateTime, fmtNumber, fmtTime } from './ui-kit'
import { ADAPTER_STATES, EMPTY_REASON_LABELS, STUDY_LOAD_LABELS, COURSE_COLUMNS, COURSE_SCREEN, DEFAULT_LIMITS, FIELD_STATES, fieldWords, GROUPS, PROVIDER_SCREEN, citySummary, clampWidth, columnOf, defaultLayout, groupHeading, intakeName, intakeSummary, minWidthOf, monthName, moveColumn, normaliseLayout, qualityOf, registryOf, toggleColumn } from './catalogue-columns'
import { fmtDuration } from './lib/format.js'
import './catalogue-columns.css'
import { CompletenessBar, courseCompleteness } from './CompletenessBar'

const LOCAL = 'coursefinder:pim:catalogue-layout:v1:'
const readLocal = (user, screen) => { try { return JSON.parse(localStorage.getItem(LOCAL + user + ':' + screen) || 'null') } catch { return null } }
const writeLocal = (user, layout, screen) => { try { localStorage.setItem(LOCAL + user + ':' + screen, JSON.stringify(layout)) } catch { /* private window */ } }
const readOldWidths = screen => { try { return JSON.parse(localStorage.getItem(screen === COURSE_SCREEN ? 'cf-colw:course' : 'cf-colw:provider') || '{}') || {} } catch { return {} } }
const SAVE_AFTER_MS = 700 // UI debounce while a person drags or ticks: one save for a burst of changes
const timeOf = v => fmtTime(v, '') // the shared en-AU format: Melbourne clock time

/** The person's catalogue layout for one screen (Courses, or from 9 Nov 2026 Providers; each is kept on its own): server first, then this browser's copy, then the default. */
export function useCourseLayout(userId, screen = COURSE_SCREEN) {
  const [layout, setLayout] = useState(() => defaultLayout(screen))
  const [limits, setLimits] = useState(DEFAULT_LIMITS)
  const [source, setSource] = useState('default') // default | local | server
  const [ack, setAck] = useState(null) // { tone, text }
  const [hasPrevious, setHasPrevious] = useState(false)
  const [loaded, setLoaded] = useState(false)
  // recovery switches (Settings › Pipeline settings › Course catalogue): server layouts off keeps layouts in this browser; new sorts off hides two sorts
  const [serverOn, setServerOn] = useState(true), [newSorts, setNewSorts] = useState(true)
  const serverRef = useRef(true)
  const timer = useRef(0), latest = useRef(layout)
  useEffect(() => { latest.current = layout }, [layout])
  useEffect(() => {
    if (!userId) return
    let live = true
    const local = readLocal(userId, screen)
    // the browser-only widths each table kept before layouts (cf-colw:course, cf-colw:provider) are read, never removed, and still apply
    const start = local ? normaliseLayout(local, DEFAULT_LIMITS, screen) : { ...defaultLayout(screen), widths: normaliseLayout({ ...defaultLayout(screen), widths: readOldWidths(screen) }, DEFAULT_LIMITS, screen).widths }
    setLayout(start); setSource(local ? 'local' : 'default')
    supabase.rpc('admin_table_layout', { p_action: 'read', p_args: { screen } }).then(({ data, error }) => {
      if (!live) return
      if (error || !data || typeof data !== 'object' || Array.isArray(data)) { setLoaded(true); return }
      const lim = { ...DEFAULT_LIMITS, ...(data.limits || {}) }
      setLimits(lim); setHasPrevious(Boolean(data.has_previous))
      if (data.server_layouts === false) { serverRef.current = false; setServerOn(false) }
      if (data.new_sorts === false) setNewSorts(false)
      if (data.layout) { setLayout(normaliseLayout(data.layout, lim, screen)); setSource('server') }
      setLoaded(true)
    }).catch(() => live && setLoaded(true))
    return () => { live = false; clearTimeout(timer.current) }
  }, [userId, screen])
  const persist = next => {
    clearTimeout(timer.current)
    timer.current = setTimeout(async () => {
      if (!serverRef.current) { setAck({ tone: 'warning', text: 'Saved in this browser only: server layouts are switched off (Settings › Pipeline settings › Course catalogue)' }); return }
      try {
        const { data, error } = await supabase.rpc('admin_table_layout', { p_action: 'save', p_args: { screen, layout: next } })
        if (error || !data?.saved) throw error || new Error('not saved')
        setSource('server'); setHasPrevious(Boolean(data.has_previous))
        setAck({ tone: 'success', text: `Layout saved to your account at ${timeOf(data.saved_at)}` })
      } catch (e) { setAck({ tone: 'warning', text: `Saved in this browser only: ${e?.message || 'the server did not answer'}` }) }
    }, SAVE_AFTER_MS)
  }
  const update = patch => {
    const next = normaliseLayout({ ...latest.current, ...(typeof patch === 'function' ? patch(latest.current) : patch) }, limits, screen)
    setLayout(next); latest.current = next
    if (userId) writeLocal(userId, next, screen)
    setAck({ tone: 'info', text: 'Saving…' }); persist(next)
  }
  const reset = async () => {
    clearTimeout(timer.current)
    const next = defaultLayout(screen); setLayout(next); latest.current = next
    if (userId) writeLocal(userId, next, screen)
    if (!serverRef.current) { setAck({ tone: 'warning', text: 'Default layout restored in this browser (server layouts are switched off)' }); return }
    try {
      const { data, error } = await supabase.rpc('admin_table_layout', { p_action: 'reset', p_args: { screen } })
      if (error || !data?.reset) throw error || new Error('not reset')
      setHasPrevious(Boolean(data.has_previous)); setSource('default'); setAck({ tone: 'success', text: 'Default layout restored. Your last saved layout can be brought back.' })
    } catch (e) { setAck({ tone: 'warning', text: `Default layout shown in this browser only: ${e?.message || 'the server did not answer'}` }) }
  }
  const restore = async () => {
    try {
      const { data, error } = await supabase.rpc('admin_table_layout', { p_action: 'restore', p_args: { screen } })
      if (error || !data?.restored) throw error || new Error('nothing to restore')
      const next = normaliseLayout(data.layout, limits, screen); setLayout(next); latest.current = next
      if (userId) writeLocal(userId, next, screen)
      setHasPrevious(Boolean(data.has_previous)); setSource('server'); setAck({ tone: 'success', text: `Last saved layout restored at ${timeOf(data.saved_at)}` })
    } catch (e) { setAck({ tone: 'warning', text: `Could not restore: ${e?.message || 'the server did not answer'}` }) }
  }
  return { layout, limits, source, ack, hasPrevious: hasPrevious && serverOn, loaded, update, reset, restore, serverOn, newSorts }
}

/** Columns control: search, four groups, a count, show and hide, move up and down, Reset to default, Restore last saved. */
export function ColumnsControl({ layout, limits, hasPrevious, onChange, onReset, onRestore, ack, screen = COURSE_SCREEN, hide = () => false }) {
  const [open, setOpen] = useState(false), [q, setQ] = useState('')
  const ref = useRef(null), searchRef = useRef(null), panelRef = useRef(null)
  // CF-247 s2146: the panel opens below its button; when a page has tabs above the bar, its height is cut to the room left on screen so its last
  // checkbox is never below the window (the phone layout, position fixed, keeps its own height)
  useLayoutEffect(() => { const p = panelRef.current; if (!open || !p) return
    if (getComputedStyle(p).position !== 'absolute') { p.style.maxHeight = ''; return }
    const room = Math.floor(window.innerHeight - p.getBoundingClientRect().top - 12); p.style.maxHeight = room >= 200 ? `min(70vh, 640px, ${room}px)` : '' }, [open])
  useEffect(() => { if (!open) return; const close = e => { if (ref.current && !ref.current.contains(e.target)) setOpen(false) }; const esc = e => { if (e.key === 'Escape') setOpen(false) }; addEventListener('mousedown', close); addEventListener('keydown', esc); setTimeout(() => searchRef.current?.focus(), 0); return () => { removeEventListener('mousedown', close); removeEventListener('keydown', esc) } }, [open])
  const REG = registryOf(screen).filter(c => !hide(c.key)), TOTAL = REG.length
  const shown = layout.columns.filter(k => !hide(k)), full = shown.length >= (limits.max_columns || DEFAULT_LIMITS.max_columns)
  const match = c => !q || `${shownWords(c.label)} ${c.label} ${c.group}`.toLowerCase().includes(q.toLowerCase())
  const move = (key, by) => {
    // a column the person cannot see (Adapter below Platform Admin) is stepped over, so every press moves a visible column
    let cols = layout.columns; const before = cols.filter(k => !hide(k)).join()
    for (let n = 0; n < cols.length; n++) { cols = moveColumn(cols, key, by); if (cols.filter(k => !hide(k)).join() !== before) break }
    onChange({ columns: cols }); requestAnimationFrame(() => document.querySelector(`[data-col-move="${key}:${by}"]`)?.focus()) }
  return <div className="ccol-columns" ref={ref}>
    <button type="button" className="m-secondary compact" aria-expanded={open} aria-haspopup="dialog" data-columns-toggle onClick={() => setOpen(x => !x)}><Columns3 size={14} />Columns <span className="ccol-count" data-columns-count>{shown.length} of {TOTAL}</span></button>
    {open && <div className="ccol-panel" ref={panelRef} role="dialog" aria-label="Choose columns" data-columns-panel>
      <div className="ccol-panel-head"><strong>Columns</strong><span>{shown.length} of {TOTAL} shown{full ? ' (the most a layout can show)' : ''}</span><button type="button" className="ccol-icon" aria-label="Close columns" onClick={() => setOpen(false)}><X size={14} /></button></div>
      {/* the acknowledgement also inside the panel: on a phone the panel covers the bar while it is open (v2.15.486 acceptance) */}
      {ack && <span className={`ccol-ack tone-${ack.tone}`} data-layout-ack-panel={ack.tone} aria-hidden="true">{ack.text}</span>}
      <label className="ccol-search"><Search size={14} /><input ref={searchRef} value={q} onChange={e => setQ(e.target.value)} placeholder="Search columns…" aria-label="Search columns" /></label>
      <div className="ccol-order" aria-label="Shown columns, in order">
        <small>Shown, in order</small>
        <ol>{shown.filter(k => match(columnOf(k, screen))).map(k => { const c = columnOf(k, screen), i = shown.indexOf(k); return <li key={k} data-col-order={k}><span>{shownWords(c.label)}</span>
          <button type="button" className="ccol-icon" data-col-move={`${k}:-1`} aria-label={`Move ${shownWords(c.label)} left`} disabled={i === 0} onClick={() => move(k, -1)}><ArrowUp size={13} /></button>
          <button type="button" className="ccol-icon" data-col-move={`${k}:1`} aria-label={`Move ${shownWords(c.label)} right`} disabled={i === shown.length - 1} onClick={() => move(k, 1)}><ArrowDown size={13} /></button></li> })}</ol>
      </div>
      {GROUPS.map(g => { const cols = REG.filter(c => c.group === g && match(c)); if (!cols.length) return null; return <fieldset key={g} className="ccol-group" data-columns-group={g}>
        <legend>{shownWords(groupHeading(screen, g))} <small>{cols.filter(c => shown.includes(c.key)).length} of {REG.filter(c => c.group === g).length}</small></legend>
        {cols.map(c => <label key={c.key} className="ccol-option"><input type="checkbox" checked={shown.includes(c.key)} disabled={c.alwaysVisible || (!shown.includes(c.key) && full)} onChange={e => onChange({ columns: toggleColumn(layout.columns, c.key, e.target.checked, limits, screen) })} data-col-toggle={c.key} />{shownWords(c.label)}{c.alwaysVisible && <small> (always shown)</small>}{c.sortKey && <small> · sorts</small>}</label>)}
      </fieldset> })}
      {!REG.some(match) && <p className="ccol-empty">No column matches “{q}”.</p>}
      <div className="ccol-actions"><button type="button" className="m-secondary compact" onClick={onReset} data-columns-reset><RotateCcw size={13} />Reset to default</button><button type="button" className="m-secondary compact" onClick={onRestore} disabled={!hasPrevious} data-columns-restore><Undo2 size={13} />Restore last saved</button></div>
    </div>}
  </div>
}

export function FieldState({ fs }) {
  if (!fs) return <span className="ccol-unknown" data-field-state="unknown" title="No field state is held for this course">Unknown</span>
  const [label, tone] = FIELD_STATES[fs.state] || ['Unknown', 'neutral']
  return <span data-field-state={fs.state}><StatusChip tone={tone} label={label} title={[fs.reason && `Reason: ${fs.reason}`, fs.flag && `Flag: ${fs.flag}`].filter(Boolean).join(' · ') || undefined} /></span>
}
const Unknown = ({ title }) => <span className="ccol-unknown" title={title || 'No trustworthy record of this'}>Unknown</span>

function Cities({ row, prefer = '' }) {
  const [open, setOpen] = useState(false)
  const s = citySummary(row.cities, prefer)
  if (!s.names.length) return row.city_names ? <span>{row.city_names}</span> : <span className="ccol-unknown" title="No campus city held for this course">No campus city</span>
  if (s.names.length === 1) return <span data-cities="1">{s.names[0]}</span>
  return <span className="ccol-cities" data-cities={s.names.length}><button type="button" className="ccol-link" aria-expanded={open} onClick={e => { e.stopPropagation(); setOpen(x => !x) }}>{s.short}</button>{open && <ul onClick={e => e.stopPropagation()}>{s.names.map(n => <li key={n}>{n}</li>)}</ul>}</span>
}
// Intakes as the website builds them (active intakes; month from the label by the website's rule). Nothing is filled in: an intake with no
// month, year or date says so; a course with no intake shows its field state.
function Expand({ short, items, attr }) {
  const [open, setOpen] = useState(false)
  if (items.length <= 1) return <span {...attr}>{short}</span>
  return <span className="ccol-cities" {...attr}><button type="button" className="ccol-link" aria-expanded={open} onClick={e => { e.stopPropagation(); setOpen(x => !x) }}>{short}</button>{open && <ul onClick={e => e.stopPropagation()}>{items.map((n, i) => <li key={i}>{n}</li>)}</ul>}</span>
}
const intakeLine = i => [intakeName(i), i.start_date ? `starts ${fmtDate(i.start_date)}` : null, i.application_deadline ? `apply by ${fmtDate(i.application_deadline)}` : i.deadline_kind === 'rolling' ? 'rolling applications' : null].filter(Boolean).join(' · ')
function intakeCell(key, row) {
  const list = Array.isArray(row.intakes) ? row.intakes : []
  const fs = row.field_states || {}
  if (!list.length) return key === 'deadline' ? <FieldState fs={fs.deadline} /> : <FieldState fs={fs.intakes} />
  const many = (vals, attr) => { const u = [...new Set(vals)]; return u.length ? <Expand short={u.length > 1 ? `${u[0]} +${u.length - 1}` : u[0]} items={u} attr={attr} /> : null }
  if (key === 'intakes') { const s = intakeSummary(list); return <Expand short={s.short} items={list.map(intakeLine)} attr={{ 'data-intakes': list.length }} /> }
  if (key === 'intake_month') return many(list.map(i => monthName(i.month)).filter(Boolean), { 'data-intake-month': '' }) || <span className="ccol-unknown" title="The intakes held name no month">Not held</span>
  if (key === 'intake_year') return many(list.map(i => i.year).filter(Boolean).map(String), { 'data-intake-year': '' }) || <span className="ccol-unknown" title="The intakes held name no year">Not held</span>
  if (key === 'commencement_date') return many(list.filter(i => i.start_date).sort((a, b) => String(a.start_date).localeCompare(String(b.start_date))).map(i => fmtDate(i.start_date)), { 'data-commencement': '' }) || <span className="ccol-unknown" title="No exact start date is held: only the intake month or label">Not held</span>
  if (key === 'deadline') {
    const dated = list.filter(i => i.application_deadline).sort((a, b) => String(a.application_deadline).localeCompare(String(b.application_deadline))).map(i => fmtDate(i.application_deadline))
    if (dated.length) return many(dated, { 'data-deadline': '' })
    if (list.some(i => i.deadline_kind === 'rolling')) return <span title={list.find(i => i.deadline_text)?.deadline_text || 'Applications are rolling'}>Rolling</span>
    return <FieldState fs={fs.deadline} />
  }
  return undefined
}
function Published({ row }) {
  const p = row.published
  if (!p || !p.website_at) return <span className="ccol-unknown" title="This course has no item in the website feed">Not in the website feed</span>
  const z = p.zoho_at ? `Zoho feed: ${p.zoho_removed ? 'withdrawn' : 'last changed'} ${fmtDateTime(p.zoho_at)}` : 'Zoho feed: no item'
  return <span title={`Website feed: the course's item was ${p.website_removed ? 'withdrawn' : 'last added or changed'} at ${fmtDateTime(p.website_at)} (an unchanged re-check is not counted).\n${z}`} data-published={p.website_removed ? 'withdrawn' : 'published'}>{p.website_removed ? 'Withdrawn ' : ''}{fmtDateTime(p.website_at)}</span>
}
function Campuses({ row }) {
  const [open, setOpen] = useState(false)
  const list = Array.isArray(row.cities) ? row.cities : []
  const n = Number(row.campus_count ?? list.length) || 0
  if (!n) return <span className="ccol-unknown">No campus linked</span>
  return <span className="ccol-cities"><button type="button" className="ccol-link" aria-expanded={open} onClick={e => { e.stopPropagation(); setOpen(x => !x) }}>{n === 1 ? (list[0]?.campus || '1 campus') : `${n} campuses`}</button>{open && <ul onClick={e => e.stopPropagation()}>{list.map((c, i) => <li key={i}>{c.campus}{c.city ? ` · ${c.city}` : ''}{c.subdivision_code ? ` (${c.subdivision_code})` : ''}</li>)}</ul>}</span>
}
function Adapter({ row, navigate }) {
  const a = row.adapter
  if (!a) return <Unknown title="Reader status not loaded" />
  const [label, tone] = ADAPTER_STATES[a.state] || ['Unknown', 'neutral']
  return <span className="ccol-adapter" data-adapter-state={a.state}><StatusChip tone={tone} label={label} title={a.reason} />{a.state !== 'not_configured' && navigate && <button type="button" className="ccol-link" onClick={e => { e.stopPropagation(); navigate('layer2', { tab: 'builder', provider: row.provider_id }) }}>Open reader</button>}</span>
}
const SOURCE_WORDS = { ai_stored: 'AI reader (stored page)', ai_title: 'AI reader (title)', adapter: 'Reader', institution_rule: 'Institution rule', provider_facts: 'Provider facts', scraper: 'Page reader',
  adapter_overwrite: 'Reader overwrite', layer2_admission: 'Layer 2 admission', layer4_approval: 'Layer 4 approval', intake_dates: 'Intake dates', manual: 'Set by hand', enrich_fields: 'field fill' }
function admissionTitle(la) {
  if (!la) return 'No admission record: shown as Unknown'
  const s = v => v == null ? '—' : (typeof v === 'string' ? v : JSON.stringify(v)).slice(0, 160)
  return [`Field: ${la.field}`, `Admitted: ${fmtDateTime(la.at)}`, `Source: ${SOURCE_WORDS[la.source] || la.source}`, la.rule && `Rule: ${la.rule}`, `Previous value: ${s(la.before)}`, `New value: ${s(la.after)}`, la.evidence_id && `Evidence: ${la.evidence_id}`].filter(Boolean).join('\n')
}
// 12 Nov 2026 (Platform Admin 20:50): the course description itself as wrapped text (five lines, then Show all when it does not fit), with when the description
// reader wrote the text held now (none for a description set or edited by hand). A course with no description shows its field state as before.
function DescriptionText({ row }) {
  const [open, setOpen] = useState(false), [cut, setCut] = useState(false), ref = useRef(null)
  const t = typeof row.description_text === 'string' ? row.description_text.trim() : ''
  useEffect(() => { const e = ref.current; if (!e || open) return; const check = () => setCut(e.scrollHeight > e.clientHeight + 1); check()
    if (typeof ResizeObserver === 'undefined') return; const o = new ResizeObserver(check); o.observe(e); return () => o.disconnect() }, [t, open])
  if (!t) return <FieldState fs={(row.field_states || {}).description} />
  const at = row.description_updated_at
  return <span className={`ccol-cdesc${open ? ' ccol-cdesc-open' : ''}`} data-description-text={t.length}>
    <span className="ccol-cdesc-text" ref={ref}>{t}</span>
    {(cut || open) && <button type="button" className="ccol-link ccol-cdesc-more" aria-expanded={open} onClick={e => { e.stopPropagation(); setOpen(x => !x) }}>{open ? 'Show less' : 'Show all'}</button>}
    <small className="ccol-cdesc-meta">{at ? `Written by the reader ${fmtDateTime(at)}` : 'Set or edited by hand (no reader record for this text)'}</small>
  </span>
}
const FS = { duration: 'duration', delivery_mode: 'delivery', english: 'english', academic_entry: 'academic_entry', description: 'description', official_url: 'official_url', intl_fee_year: 'provider_tuition' }

/** Cells of the columns this change adds. Existing columns keep their own cells. */
export function renderCourseCell(key, row, { navigate, prefer = '' } = {}) {
  const fs = row.field_states || {}
  switch (key) {
    case 'country_name': return row.country_name || '—'
    case 'city_names': return <Cities row={row} prefer={prefer} />
    case 'campus_count': return <Campuses row={row} />
    case 'duration': return row.duration_value != null ? (fmtDuration(row.duration_value, row.duration_unit) || `${Number(row.duration_value)} ${row.duration_unit || ''}`.trim()) : <FieldState fs={fs.duration} /> // REQ-97
    case 'delivery_mode': return row.delivery_mode ? String(row.delivery_mode).replaceAll('_', ' ') : <FieldState fs={fs.delivery} />
    // 18 Nov 2026 (Platform Admin 07:03): the study load as the API v3 gives it; the empty reason as a badge, so a blank left on purpose reads differently from a gap
    case 'study_load': return row.study_load ? <span data-study-load={row.study_load}>{STUDY_LOAD_LABELS[row.study_load] || String(row.study_load).replaceAll('_', ' ')}</span> : <span className="ccol-unknown" data-study-load="">Not held</span>
    case 'completeness_score_v2': return <CompletenessBar pct={courseCompleteness(row.completeness_score_v2)} title="Share of six signals held: registration, structure, fee, intake, English requirement and description" />
    case 'empty_reason_code': return row.empty_reason_code ? <span data-empty-reason={row.empty_reason_code}><StatusChip tone={row.empty_reason_code === 'pending_extraction' ? 'info' : row.empty_reason_code === 'source_unavailable' ? 'warning' : 'neutral'} label={EMPTY_REASON_LABELS[row.empty_reason_code] || String(row.empty_reason_code).replaceAll('_', ' ')} title="Empty on purpose: the reason recorded for this course's empty values" /></span> : <span className="ccol-unknown" data-empty-reason="" title="No reason is recorded: an empty value here is a gap still to fill">No reason recorded</span>
    case 'intl_fee_year': return row.intl_fee_year ? String(row.intl_fee_year) : <FieldState fs={fs.provider_tuition} />
    case 'intakes': case 'intake_month': case 'intake_year': case 'commencement_date': case 'deadline': return intakeCell(key, row)
    case 'english': case 'academic_entry': return <FieldState fs={fs[FS[key]]} />
    case 'description': return <DescriptionText row={row} />
    case 'last_published_at': return <Published row={row} />
    case 'official_url': return row.course_url ? <a className="ccol-link" href={row.course_url} target="_blank" rel="noreferrer" onClick={e => e.stopPropagation()} title={row.course_url}>Open page</a> : <FieldState fs={fs.official_url} />
    case 'has_scholarship': return row.has_scholarship == null ? <Unknown /> : row.has_scholarship ? 'Linked' : 'None linked'
    case 'adapter_state': return <Adapter row={row} navigate={navigate} />
    case 'adapter_last_read_at': return row.adapter?.last_read_at ? fmtDateTime(row.adapter.last_read_at) : <span className="ccol-unknown">Not read by a reader</span>
    case 'adapter_result': return row.adapter?.result ? <span className="m-cell-clip" title={row.adapter.result}>{row.adapter.result}</span> : '—'
    case 'page_stored': return !row.page ? <span className="ccol-unknown">No course page</span> : row.page.stored ? <StatusChip tone="success" label="Stored" /> : <StatusChip tone="warning" label="Not stored" title={row.page.read_status || undefined} />
    case 'source_identity': return !row.page ? '—' : <span title={`Page ${row.page.status || ''} · read ${row.page.read_status || 'not yet'}`}>{String(row.page.identity || row.page.status || '—').replaceAll('_', ' ')}</span>
    case 'layer4_status': return row.layer4_open == null ? <Unknown /> : row.layer4_open ? <StatusChip tone="violet" label={`${fmtNumber(row.layer4_open)} open`} /> : 'None open'
    case 'enrichment_status': { const e = row.enrichment; if (!e) return <Unknown />; return <span title="Field items: filled, waiting for review, failed, pending">{fmtNumber(e.filled)} filled · {fmtNumber(e.review)} review · {fmtNumber(e.failed)} failed{e.pending ? ` · ${fmtNumber(e.pending)} pending` : ''}</span> }
    case 'last_admitted_field': return row.last_admitted ? <span title={admissionTitle(row.last_admitted)}>{String(row.last_admitted.field).replaceAll('_', ' ')} · {SOURCE_WORDS[row.last_admitted.source] || row.last_admitted.source}</span> : <Unknown title={admissionTitle(null)} />
    case 'created_at': return row.created_at ? fmtDate(row.created_at) : <Unknown />
    case 'last_modified_at': { const v = row.last_modified_at ?? row.updated_at; return v ? <span data-modified title={`The course record itself, as its writers recorded it: ${fmtDateTime(v)}. Values held in other tables (fees, intakes, English requirements) change Last data admitted, not this.`}>{fmtDateTime(v)}</span> : <Unknown title="No change of the course record is recorded" /> }
    case 'last_admitted_at': return row.last_admitted_at ? <span data-admitted data-at={row.last_admitted_at} title={admissionTitle(row.last_admitted)}>{fmtDateTime(row.last_admitted_at)}</span> : <span data-admitted="unknown"><Unknown title={admissionTitle(null)} /></span>
    case 'lifecycle_status': return row.lifecycle_status ? <StatusChip value={row.lifecycle_status} /> : '—'
    case 'publication_status': return row.publication_status ? <StatusChip value={row.publication_status} /> : '—'
    default: return undefined
  }
}
export const NEW_CELL_KEYS = new Set(['completeness_score_v2', 'country_name', 'city_names', 'campus_count', 'duration', 'delivery_mode', 'study_load', 'empty_reason_code', 'intl_fee_year', 'intakes', 'intake_month', 'intake_year', 'commencement_date', 'last_published_at', 'deadline', 'english', 'academic_entry', 'description', 'official_url', 'has_scholarship',
  'adapter_state', 'adapter_last_read_at', 'adapter_result', 'page_stored', 'source_identity', 'layer4_status', 'enrichment_status', 'last_admitted_field', 'created_at', 'last_modified_at', 'last_admitted_at', 'lifecycle_status', 'publication_status'])

/** The table columns for the person's layout, in their order, with their widths' limits. */
export const NEW_SORTS = new Set(['admitted', 'adapter'])
export function useCourseTableColumns(layout, limits, { navigate, hide = () => false, newSorts = true, prefer = '' } = {}) {
  return useMemo(() => layout.columns.filter(k => !hide(k)).map(k => { const c = columnOf(k); return { key: k, label: shownWords(c.header), width: c.width, sortKey: (c.sortKey && (newSorts || !NEW_SORTS.has(c.sortKey)) ? c.sortKey : undefined), minWidth: minWidthOf(k, limits), ...(NEW_CELL_KEYS.has(k) ? { render: r => renderCourseCell(k, r, { navigate, prefer }) } : {}) } }), [layout.columns.join(','), limits, navigate, hide, newSorts, prefer])
}
export { clampWidth }


// ---------------------------------------------------------------------------------------------------------------------------------------------
// CF-247 Provider Catalogue columns (Platform Admin directive 9 Nov 2026). The cells of the Provider columns this change adds. Every fact comes from
// the providers_page item (security.admin_providers_page_v3): registration, scholarships, entry_coverage and pdesc (security.provider_catalogue_facts_v1).
// Where the platform holds no trustworthy record the cell says Unknown, never a guess. The catalogue description's state, the Website feed's state and
// the Zoho feed's state are three separate facts: a description in the catalogue does not mean it is published to either consumer.
const PD = row => (row && row.pdesc && typeof row.pdesc === 'object' ? row.pdesc : null)
const ADMISSION = { admitted: ['Admitted', 'success'], declined: ['Declined', 'danger'], held: ['Held', 'warning'], pending: ['Pending', 'info'], none: ['No description read', 'neutral'], unrecorded: ['Admitted: no record', 'warning'] }
const ADMISSION_WHY = { admitted: 'The description in the catalogue was admitted by the machine rule or by a Layer 4 approval.', declined: 'The reader\'s proposal was declined. See the reason.', held: 'The reader\'s proposal is held. See the reason and the next retry.',
  pending: 'A read is queued or running, or its proposal is awaiting a Layer 4 decision.', none: 'No description read has been recorded for this provider.', unrecorded: 'A description is held, but the platform has no admission record for that text (written before admissions were recorded, or changed since). Shown as recorded, not as admitted.' }
const SOURCE_TIER = { stored: 'Stored page', direct: 'Direct page read', firecrawl: 'Firecrawl page read', registry_factual: 'Registry facts (written from verified register facts)' }
const READER = { queued: 'Queued', reading: 'Reading', proposed: 'Proposed, awaiting decision', held: 'Held', rejected: 'Rejected', admitted: 'Admitted', verified: 'Verified', dead_letter: 'Gave up' }
const FEED = { matched: ['Matched', 'success'], pending: ['Pending', 'info'], missing: ['Missing', 'warning'], not_applicable: ['Not applicable', 'neutral'] }
const FEED_WHY = {
  website: { matched: 'The Website feed holds this exact description.', pending: 'The Website feed has an item for this provider, but its description differs from the catalogue (or the catalogue has none yet).', missing: 'The Website feed serves this provider but has no item yet.', not_applicable: 'Not applicable: not served by the Website feed (for example, no courses).' },
  zoho: { matched: 'The Zoho feed holds this exact description.', pending: 'The Zoho feed has an item for this provider, but its description differs from the catalogue (or the catalogue has none yet).', missing: 'The Zoho feed serves this provider but has no item yet.', not_applicable: 'Not applicable: not served by the Zoho feed (for example, no courses).' },
}
const CANONICAL = { none: ['No description', 'neutral', 'The catalogue holds no description for this provider.'], published: ['Published (active)', 'success', 'The catalogue holds a description and the provider is active and published, so the consumers are meant to serve it.'], unpublished: ['Held back', 'warning', 'The catalogue holds a description, but the provider is unpublished or not active, so consumers do not serve it.'] }
const MISMATCH = { none: ['None', 'neutral'], website: ['Website differs', 'warning'], zoho: ['Zoho differs', 'warning'], both: ['Website and Zoho differ', 'danger'] }
// The dispositions pipeline.aer_provider_coverage can hold (its CHECK): report words, not admission statuses
const COVERAGE_WORDS = { not_discovered: 'Not discovered', source_held: 'Source held', reader_failed: 'Reader failed', awaiting_layer4: 'Awaiting Layer 4', active_verified: 'Active and verified', course_only: 'Course requirements only',
  source_not_published_evidenced: 'Source not published (evidenced)', not_applicable_evidenced: 'Not applicable (evidenced)' }
const count = v => (v == null ? 'Unknown' : fmtNumber(v))
const words = v => (v == null || v === '' ? '' : String(v).replaceAll('_', ' ').replace(/^./, c => c.toUpperCase()))
const UnknownFact = ({ why }) => <Unknown title={why} />
const dt = v => fmtDateTime(v)
function Chip({ map, value, attr, why }) { const [label, tone] = map[value] || [words(value), 'neutral']; return <span {...attr}><StatusChip tone={tone} label={label} title={why} /></span> }

/** The description with its full text one tap away: a preview in the cell, the whole text inline when opened and always in the tooltip. */
function DescriptionCell({ row }) {
  const [open, setOpen] = useState(false)
  const text = typeof row.pdesc?.text === 'string' ? row.pdesc.text.trim() : ''
  if (!PD(row)) return <UnknownFact why="The page did not return the description facts for this provider" />
  if (!text) return <span className="ccol-unknown" data-description="missing" title="The catalogue holds no description for this provider">No description</span>
  const short = text.length > 140 ? text.slice(0, 140).trimEnd() + '…' : text
  return <span className="ccol-desc" data-description="filled" title={text}>
    <span data-description-text>{open ? text : short}</span>
    {text.length > 140 && <button type="button" className="ccol-link" aria-expanded={open} onClick={e => { e.stopPropagation(); setOpen(x => !x) }}>{open ? 'Show less' : 'Show full text'}</button>}
  </span>
}
function Evidence({ row }) {
  const d = PD(row)
  if (!d) return <UnknownFact />
  const url = d.source_url && /^https?:\/\//i.test(d.source_url) ? d.source_url : null
  let host = ''; try { host = url ? new URL(url).hostname.replace(/^www\./, '') : '' } catch { host = url || '' }
  if (!d.evidence_id && !url) return d.description_filled ? <UnknownFact why="No evidence or source address is recorded for the description held" /> : <span>—</span>
  return <span className="ccol-evidence">
    {d.evidence_id && <span data-evidence-id={d.evidence_id} title={`Evidence ${d.evidence_id}`}>{String(d.evidence_id).slice(0, 8)}</span>}
    {url && <a className="ccol-link" href={url} target="_blank" rel="noreferrer" title={url} onClick={e => e.stopPropagation()}>{host || 'Open source'}</a>}
  </span>
}
const Clip = ({ text, empty = '—' }) => (text ? <span className="m-cell-clip" title={text}>{text}</span> : <span>{empty}</span>)

/** Cells of the Provider columns this change adds. Existing Provider columns keep their own cells. */
export function renderProviderCell(key, row) {
  const d = PD(row)
  switch (key) {
    case 'registration': { const r = row.registration; return r ? <span data-registration title={`${r.scheme} ${r.code}${r.status ? ` · ${r.status}` : ''}${r.checked_at ? ` · checked ${dt(r.checked_at)}` : ''}`}>{r.scheme} {r.code}</span> : <UnknownFact why="No registration identity is held for this provider" /> }
    case 'scholarship_count': { const s = row.scholarships; return s ? <span data-scholarships={s.total} title={`${fmtNumber(s.total)} scholarship record(s), ${fmtNumber(s.published)} published`}>{fmtNumber(s.total)}{s.total ? <small> · {fmtNumber(s.published)} published</small> : null}</span> : <UnknownFact /> }
    case 'entry_coverage': { const c = row.entry_coverage; if (!c) return <UnknownFact why="This provider is not in the entry requirements coverage table, so its coverage is not known" />
      return <span data-coverage={c.disposition} title={[`Discovery: ${words(c.discovery) || '—'}`, `Extraction: ${words(c.extraction) || '—'}`, `Admission: ${words(c.admission) || '—'}`, `Active matrix entries: ${count(c.matrix_active)}`, `Active course requirements: ${count(c.course_requirements_active)}`, c.as_at && `As at ${dt(c.as_at)}`].filter(Boolean).join('\n')}>{COVERAGE_WORDS[c.disposition] || words(c.disposition) || 'Unknown'}{c.matrix_active != null || c.course_requirements_active != null ? <small> · {count(c.matrix_active)} matrix · {count(c.course_requirements_active)} course</small> : null}</span> }
    case 'admission_state': return d ? <Chip map={ADMISSION} value={d.admission_state} why={ADMISSION_WHY[d.admission_state]} attr={{ 'data-admission': d.admission_state }} /> : <UnknownFact />
    case 'description_quality': { if (!d) return <UnknownFact />
      const q = qualityOf(d.quality)
      return d.quality ? <span data-quality={d.quality}><StatusChip tone={q.tone} label={q.label} title={q.why} /></span> : <span data-quality="unknown"><Unknown title="The level of an enriched description depends on the Website and Zoho feeds, which were not read for this row" /></span> }
    case 'missing_fields': { if (!d || !Array.isArray(d.missing_fields)) return <UnknownFact />
      const all = fieldWords(d.missing_fields)
      if (!all.length) return <span data-missing-fields="0" className="ccol-muted">None</span>
      return <span data-missing-fields={all.length} title={`Provider fields with no value (information only; the reader fills the description only): ${all.join(', ')}`}>{all.length > 3 ? `${all.slice(0, 3).join(', ')} +${all.length - 3}` : all.join(', ')}</span> }
    case 'description_filled': return d ? <span data-filled={d.description_filled ? 'yes' : 'no'}><StatusChip tone={d.description_filled ? 'success' : 'warning'} label={d.description_filled ? 'Filled' : 'Missing'} /></span> : <UnknownFact />
    case 'description_text': return <DescriptionCell row={row} />
    case 'description_source': { if (!d) return <UnknownFact />
      if (d.source_tier === 'unknown') return <span data-source="unknown"><Unknown title="The description was admitted but the way it was read was not recorded" /></span>
      if (!d.source_tier) return d.description_filled ? <span data-source="unknown"><Unknown title="No source is recorded for the description held" /></span> : <span>—</span>
      return <span data-source={d.source_tier} title={SOURCE_TIER[d.source_tier] || d.source_tier}>{SOURCE_TIER[d.source_tier]?.split(' (')[0] || words(d.source_tier)}</span> }
    case 'description_evidence': return <Evidence row={row} />
    case 'description_admitted_at': { if (!d) return <UnknownFact />
      if (!d.description_filled) return <span>—</span>
      return d.admitted_at ? <span data-admitted-at={d.admitted_at} title={`${dt(d.admitted_at)}${d.admitted_by ? ` · admitted by ${d.admitted_by === 'machine' ? 'the machine rule' : 'a Layer 4 decision'}` : ''}`}>{dt(d.admitted_at)}</span> : <UnknownFact why="The description is held but no admission time is recorded" /> }
    case 'reader_status': { if (!d) return <UnknownFact />
      if (!d.reader_state) return <span data-reader="none" className="ccol-muted" title="No description read has been recorded">Not read</span>
      if (d.reader_state === 'proposed' && d.l4_status === 'pending') return <span data-reader="awaiting_layer4" title="The reader proposed a description and a Layer 4 decision is still to be made">Awaiting Layer 4</span>
      return <span data-reader={d.reader_state} title={[d.reader_rule && `Rule: ${d.reader_rule}`, d.reader_via && `Read by: ${d.reader_via}`, d.reader_tries != null && `Tries: ${d.reader_tries}`, d.reader_updated_at && `Updated ${dt(d.reader_updated_at)}`].filter(Boolean).join('\n') || undefined}>{READER[d.reader_state] || words(d.reader_state)}</span> }
    case 'last_read_ok_at': return !d ? <UnknownFact /> : d.last_read_ok_at ? <span data-last-read={d.last_read_ok_at}>{dt(d.last_read_ok_at)}</span> : <span className="ccol-muted" title="No page read that kept evidence is recorded">Never read</span>
    case 'hold_reason': return !d ? <UnknownFact /> : <Clip text={d.hold_reason} />
    case 'next_retry_at': return !d ? <UnknownFact /> : d.next_retry_at ? <span data-next-retry={d.next_retry_at}>{dt(d.next_retry_at)}</span> : <span>—</span>
    case 'layer4_status': { if (!d) return <UnknownFact />
      if (!d.l4_status) return <span className="ccol-muted" title="No Layer 4 item is linked to this provider's description">No item</span>
      const tone = d.l4_status === 'approved' ? 'success' : d.l4_status === 'pending' ? 'violet' : 'neutral'
      return <span data-layer4={d.l4_status}><StatusChip tone={tone} label={d.l4_status === 'pending' ? 'Awaiting Layer 4' : words(d.l4_status)} title={[d.l4_at && `Decided ${dt(d.l4_at)}`, d.l4_actor && `By: ${d.l4_actor}`].filter(Boolean).join('\n') || undefined} /></span> }
    case 'canonical_status': { if (!d) return <UnknownFact />; const [label, tone, why] = CANONICAL[d.canonical_status] || [words(d.canonical_status), 'neutral']; return <span data-canonical={d.canonical_status}><StatusChip tone={tone} label={label} title={why} /></span> }
    case 'website_state': return d && d.website_state != null ? <Chip map={FEED} value={d.website_state} why={FEED_WHY.website[d.website_state]} attr={{ 'data-website': d.website_state }} /> : <UnknownFact />
    case 'zoho_state': return d && d.zoho_state != null ? <Chip map={FEED} value={d.zoho_state} why={FEED_WHY.zoho[d.zoho_state]} attr={{ 'data-zoho': d.zoho_state }} /> : <UnknownFact />
    case 'mismatch': return d && d.mismatch != null ? <Chip map={MISMATCH} value={d.mismatch} why="Compares the catalogue's description with what the Website feed and the Zoho feed hold, for the consumers that serve this provider." attr={{ 'data-mismatch': d.mismatch }} /> : <UnknownFact />
    case 'last_modified_at': { const v = row.last_modified_at ?? row.updated_at; return v ? <span data-modified title={`The provider record itself, as its writers recorded it: ${dt(v)}. Descriptions, evidence and feed items live in other tables and do not change this.`}>{dt(v)}</span> : <UnknownFact why="No change of the provider record is recorded" /> }
    default: return undefined
  }
}
export const PROVIDER_NEW_CELL_KEYS = new Set(['description_quality', 'missing_fields', 'registration', 'scholarship_count', 'entry_coverage', 'admission_state', 'description_filled', 'description_text', 'description_source', 'description_evidence', 'description_admitted_at', 'reader_status', 'last_read_ok_at', 'hold_reason', 'next_retry_at', 'layer4_status', 'canonical_status', 'website_state', 'zoho_state', 'mismatch', 'last_modified_at'])
// layer4_status and last_modified_at also exist on the Course screen, with their own cells: the Provider screen never uses those
/** The Provider table's columns for the person's layout, in their order. `overrides` are the cells that need the screen's state (Type, Published, Scholarship search, Adapter); every other
 *  existing column keeps the shared table's own cell. Built on each render, so an override always sees the latest state. */
export function providerTableColumns(layout, limits, { overrides = {}, hide = () => false } = {}) {
  return layout.columns.filter(k => !hide(k)).map(k => {
    const c = columnOf(k, PROVIDER_SCREEN), o = overrides[k]
    const col = { key: k, label: shownWords(c.header), width: c.width, sortKey: c.sortKey || undefined, minWidth: minWidthOf(k, limits, PROVIDER_SCREEN) }
    if (o) return { ...col, ...o, key: k, label: o.label || col.label, sortKey: c.sortKey || undefined }
    if (PROVIDER_NEW_CELL_KEYS.has(k)) col.render = r => renderProviderCell(k, r)
    return col
  })
}
