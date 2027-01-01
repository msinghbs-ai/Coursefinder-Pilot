import React, {useCallback, useEffect, useRef, useState} from 'react'
import {supabase} from '../../lib/supabase'
import {cx} from './styles.js'
import {num, when} from './coverage.js'
import {REASONS} from './reasons.js'
import {COUNTS, PAGE, canAdd, courseHref, loadCourses, reasonLabel} from './courses.js'

const TIMEOUT_MS = 30000  // fixed: browser wait for one page of courses
const FIND_MS = 350  // fixed: pause after the last letter before the server is asked

// A number that opens its courses. Zero opens nothing.
export function GapNumber({n, open}) {
  if (!n || !open) return <>{num(n)}</>
  return <button type="button" className={cx('gap-number')} aria-label={num(n) + ', show these courses'} onClick={e => { e.stopPropagation(); open() }}>{num(n)}</button>
}

// UI-CoverageToCourses: the courses behind the number that was clicked. `shown` is that number on the screen now (null while it is being read).
export function CourseList({pick, setPick, title, fieldLabel, year, shown, refresh, refreshing}) {
  const [find, setFind] = useState(''), [asked, setAsked] = useState(''), [offset, setOffset] = useState(0)
  const [state, setState] = useState({busy: true, error: '', list: null})
  const run = useRef(0), told = useRef('')
  useEffect(() => { const t = setTimeout(() => { setAsked(find); setOffset(0) }, find ? FIND_MS : 0); return () => clearTimeout(t) }, [find])
  const read = useCallback(async () => {
    const mine = ++run.current
    setState(s => ({...s, busy: true, error: ''}))
    try {
      const list = await loadCourses(supabase, pick, {find: asked, offset}, AbortSignal.timeout(TIMEOUT_MS))
      if (run.current !== mine) return
      // the last course of the last page was filled in: go back to the page before
      if (!list.items.length && list.total > 0 && offset > 0) { setOffset(Math.floor((list.total - 1) / PAGE) * PAGE); return }
      setState({busy: false, error: '', list})
    } catch (error) {
      if (run.current === mine) setState(s => ({...s, busy: false, error: error?.code === '42501' ? 'Your session does not have access to these courses.' : 'The courses could not be read.'}))
    }
  }, [pick, asked, offset])
  useEffect(() => { read(); return () => { run.current += 1 } }, [read])
  // a value is added in the course's own tab: read again when the person comes back
  useEffect(() => {
    const back = () => { if (document.visibilityState === 'visible') read() }
    document.addEventListener('visibilitychange', back)
    return () => document.removeEventListener('visibilitychange', back)
  }, [read])

  const {list} = state, differs = Boolean(list) && !state.busy && !asked && !refreshing && shown !== null && list.total !== shown
  // values changed after the number was counted: read the numbers again, once for each new total
  useEffect(() => {
    const key = JSON.stringify([pick, list?.total])
    if (!differs || told.current === key) return
    told.current = key
    refresh()
  }, [differs, list?.total, pick, refresh])

  const add = canAdd(list, pick.field), pages = list ? Math.max(1, Math.ceil(list.total / PAGE)) : 1
  return <div data-course-list>
    <h3 className={cx('provider-title')}>{title}</h3>
    <p className={cx('meta')}>{fieldLabel} · {COUNTS[pick.count]} · {pick.scope === 'international' ? 'courses open to international students' : 'all university courses'} · {year}</p>
    <div className={cx('list-tools')}>
      {pick.count === 'missing' && <label><span>Reason</span><select value={pick.reason || ''} onChange={e => { setOffset(0); setPick({...pick, reason: e.target.value || null}) }}>
        <option value="">All reasons</option>{REASONS.map(r => <option key={r.key} value={r.key}>{r.label}</option>)}</select></label>}
      <label><span>Find a course</span><input type="search" value={find} placeholder="Title or code" onChange={e => setFind(e.target.value)}/></label>
    </div>
    {state.error && <p className={cx('why-note')} role="alert">{state.error}<button type="button" className={cx('text-btn')} onClick={read}>Try again</button></p>}
    {!state.error && <p className={cx('list-total')} role="status" data-list-total>{!list ? 'Reading the courses…' : <><strong>{num(list.total)}</strong> {list.total === 1 ? 'course' : 'courses'}{state.busy ? ' · reading again…' : ''}</>}</p>}
    {differs && <p className={cx('why-note')} role="status" data-list-moved>Values changed since the number was counted: it says {num(shown)} and the list has {num(list.total)}.<button type="button" className={cx('text-btn')} onClick={refresh}>Read the numbers again</button></p>}
    {list && !list.total && !state.busy && <p>{asked ? 'No course on this list matches.' : 'No course is on this list now.'}</p>}
    <ul className={cx('course-lines')}>{(list?.items || []).map(c => <li key={c.course_id} data-course-line={c.course_id}>
      <a href={courseHref(c.course_id)} target="_blank" rel="noopener">{c.course}</a>
      <span className={cx('meta')}>{c.code || 'No code'}{(!pick.providers || pick.providers.length > 1) && ' · ' + c.provider}</span>
      <span>{reasonLabel(c.reason)}{c.check_again && ' · check again, a newer copy is stored'}{c.waits_for_person && ' · waits for a person in Layer 4'}</span>
      <span className={cx('meta')}>{c.page_url ? <a href={c.page_url} target="_blank" rel="noopener noreferrer">Page {c.checked_at ? 'checked' : 'stored'}</a> : c.page_stored ? 'A page is stored' : 'No page is stored'}
        {(c.checked_at || c.page_captured_at) && ' · ' + when(c.checked_at || c.page_captured_at)}</span>
      {add && <a className={cx('btn')} href={courseHref(c.course_id, pick.field)} target="_blank" rel="noopener" data-add-value>{c.reason === 'value_held' ? 'Open the value' : 'Add the value'}</a>}
    </li>)}</ul>
    {list && list.total > PAGE && <div className={cx('list-pages')}><button type="button" className={cx('btn')} disabled={state.busy || offset === 0} onClick={() => setOffset(offset - PAGE)}>Previous</button>
      <span>Page {num(offset / PAGE + 1)} of {num(pages)}</span><button type="button" className={cx('btn')} disabled={state.busy || offset + PAGE >= list.total} onClick={() => setOffset(offset + PAGE)}>Next</button></div>}
    {pick.field === 'scholarships' && <p className={cx('meta')}>A scholarship belongs to a university, not to one course: it is added under Scholarships.</p>}
    <p className={cx('meta')}>A course opens in a new tab. This list is read again when you come back.</p>
  </div>
}
