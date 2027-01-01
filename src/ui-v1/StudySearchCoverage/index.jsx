import React, {useCallback, useEffect, useRef, useState} from 'react'
import {supabase} from '../../lib/supabase'
import Dashboard from './dashboard.jsx'
import {readDashboard, OPERATIONAL_RANK} from './report.js'
import {when} from './coverage.js'
import {loadReasons, matchReasons} from './reasons.js'
import {loadClaims} from './claims.js'
import {cx} from './styles.js'

// CF-247 s1946 UI-CoverageCompleteness (Platform Admin, 13 Dec 2026 19:53, PC-COVERAGE-20261213-01): Coverage & completeness is Course coverage.
// The provider coverage dashboard: coverage for everyone who can open the page; reader status and hourly admissions for the operational rank
// (enforced by public.admin_course_delivery_v1).
// UI-CoverageCompletenessSimplification (Platform Admin direction, 20 Dec 2026; COORD-S1 release 71; spec Amendment 5): Course coverage only. Every
// registered field, Pipeline and field ETA, Completeness score and daily trend, Admission diagnostics and Link refresh are retired from this
// screen, with their frontend code; nothing else is read when the page opens.

const READERS_RANK = 3  // the server's own rank for the list of missing readers (admin_reader_gap_queue_v1)
const TIMEOUT_MS = 30000  // fixed: browser wait for the coverage report reads

export default function StudySearchCoverage({rank, onError}) {
  const [report, setReport] = useState(null)
  const [warning, setWarning] = useState('')
  const [success, setSuccess] = useState('')
  const [busy, setBusy] = useState(true)
  const [panel, show] = useState(null)
  // CF-247 s2146 (release 123 addendum): archived courses per provider, shown beside the totals and never added to them
  const [archived, setArchived] = useState({})
  // UI-CompletenessReasons (release 474): read only when Why missing or a provider's details are opened, and again after each refresh
  const [why, setWhy] = useState({state: 'idle'})
  const whyRun = useRef(0)
  // UI-UniversityClaims (release 474): null until read, and again null if a read fails, so an old claim never stays on the screen
  const [claims, setClaims] = useState(null)
  const active = useRef(null)
  const operational = Number(rank) >= OPERATIONAL_RANK

  const refresh = useCallback(async () => {
    if (active.current) return
    const controller = new AbortController()
    active.current = controller
    const timer = setTimeout(() => controller.abort(), TIMEOUT_MS)
    setBusy(true)
    setSuccess('')
    setWarning('')
    try {
      const result = await readDashboard(supabase, controller.signal, rank)
      if (active.current !== controller) return
      if (controller.signal.aborted) throw new Error('Timeout')
      whyRun.current += 1
      setWhy({state: 'idle'})
      setReport(old => ({...result, previous: old?.rows[0].yr === result.rows[0].yr ? old.rows : null}))
      supabase.rpc('admin_course_archive_counts_v1').then(({data}) => setArchived(data?.by_provider || {}), () => {})
      loadClaims(supabase, AbortSignal.timeout(TIMEOUT_MS)).then(setClaims, () => setClaims(null))
      setSuccess(result.operational ? 'Coverage, readers and hourly activity updated.' : 'Coverage updated.')
    } catch (error) {
      if (active.current !== controller) return
      if (error?.denied) {
        setReport(null)  // a lost permission clears the protected figures
        setWarning('Your session does not have access to this report.')
      } else {
        setWarning('Refresh incomplete. Retry in a moment.')
      }
    } finally {
      clearTimeout(timer)
      if (active.current === controller) {
        active.current = null
        setBusy(false)
      }
    }
  }, [rank])

  useEffect(() => {
    refresh()
    return () => {
      const previous = active.current
      active.current = null
      previous?.abort()
    }
  }, [refresh])

  useEffect(() => {
    if (!success) return
    const timer = setTimeout(() => setSuccess(''), 4000)
    return () => clearTimeout(timer)
  }, [success])

  const readWhy = useCallback(async () => {
    if (!report || why.state !== 'idle') return
    const run = ++whyRun.current
    setWhy({state: 'loading'})
    try {
      // A value written between the two reads moves a count. Then read both again, together, once.
      let current = report, reasons = await loadReasons(supabase, AbortSignal.timeout(TIMEOUT_MS))
      if (whyRun.current !== run) return
      if (!matchReasons(current.rows, reasons)) {
        const signal = AbortSignal.timeout(TIMEOUT_MS)
        const [again, second] = await Promise.all([readDashboard(supabase, signal, rank), loadReasons(supabase, signal)])
        if (whyRun.current !== run) return
        current = again
        reasons = second
        setReport(old => ({...again, previous: old?.previous || null}))
      }
      setWhy(matchReasons(current.rows, reasons) ? {state: 'ready', reasons} : {state: 'moved'})
    } catch (error) {
      if (whyRun.current !== run) return
      setWhy({state: ['42501', 'PGRST301', 'PGRST303'].includes(error?.code) ? 'denied' : 'failed'})
    }
  }, [report, why.state, rank])

  const names = report?.operational ? ['Coverage', 'Readers', 'Hourly activity'] : ['Coverage']
  return <div className="m-page-stack" data-coverage-courses>
    <div className={cx('sscRoot')}>
      {report ? <Dashboard app={{
        ...report, readers: Number(rank) >= READERS_RANK, archived, claims, why, readWhy, retryWhy: () => setWhy({state: 'idle'}), panel, show, refresh, ready: true,
        status: warning ? 'Previous result' : 'Coverage',
        measurement: names.map((name, i) => name + ' · ' + when(report.times[i])).join(' | '),
        busy: busy ? 'Refreshing' : '', warning: warning && warning + ' The last successful report is shown.',
        setWarning, success
      }}/> : <div className={cx('loadingBox')}>
        <h2>Course coverage</h2>
        <p role={warning ? 'alert' : 'status'}>{warning || (operational ? 'Reading course coverage, reader status and hourly activity…' : 'Reading course coverage…')}</p>
        {!busy && <div className={cx('actions')}><button type="button" className={cx('btn primary')} onClick={refresh}>Retry</button></div>}
      </div>}
    </div>
  </div>
}
