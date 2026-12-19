import React, {lazy, Suspense, useCallback, useEffect, useRef, useState} from 'react'
import {supabase} from '../../lib/supabase'
import Dashboard from './dashboard.jsx'
import {readDashboard, comparableCoverage, OPERATIONAL_RANK} from './report.js'
import {when} from './coverage.js'
import {cx} from './styles.js'
import {Loading} from '../kit.jsx'

// CF-247 s1946 UI-CoverageCompleteness (Platform Admin, 13 Dec 2026 19:53, PC-COVERAGE-20261213-01): Coverage & completeness > Courses.
// One screen: the provider coverage dashboard leads (coverage for everyone who can open the page; reader status and hourly admissions
// for the operational rank, enforced by public.admin_course_delivery_v1). The features with no equivalent in the dashboard follow it once
// each: every registered field (readiness, 0 to N bands, targets, trends, action links), pipeline and field ETA, the course completeness
// score and daily trend, and link refresh. Attributes (its own tab) is unchanged.
const CoverageTelemetry = lazy(() => import('../CoverageTelemetryView'))
const PipelineEta = lazy(() => import('../PipelineEtaView'))
const LinkRefresh = lazy(() => import('../LinkRefreshView'))
const CompletenessTrend = lazy(() => import('../CourseCoverageView').then(m => ({default: m.CompletenessTrend})))
// CF-247 s1947 Engine-AdmissionObservability: Admission diagnostics for the operational rank (the server refuses the read below it).
const AdmissionDiagnostics = lazy(() => import('../AdmissionDiagnosticsView'))

const TIMEOUT_MS = 30000  // fixed: browser wait for the three report reads

function Section({id, title, help, children}) {
  const [opened, setOpened] = useState(false)
  return <details className="m-admin-advanced" data-coverage-section={id} onToggle={event => setOpened(event.currentTarget.open)}>
    <summary>{title}</summary>
    {help && <p className="sd-desc">{help}</p>}
    {opened && <Suspense fallback={<Loading label={'Loading ' + title.toLowerCase() + '…'}/>}>{children}</Suspense>}
  </details>
}

export default function StudySearchCoverage({rank, onError}) {
  const [report, setReport] = useState(null)
  const [warning, setWarning] = useState('')
  const [success, setSuccess] = useState('')
  const [busy, setBusy] = useState(true)
  const [panel, show] = useState(null)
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
      // A timed-out optional RPC may have left a complete coverage response. An obsolete
      // request is already fenced by active.current; do not throw away that verified coverage.
      setReport(old => {
        const prior = old?.rank === Number(rank) ? old.rows : null
        const comparable = comparableCoverage(prior, result.rows)
        return {...result, rank: Number(rank), previous: comparable ? prior : null, cohortChanged: !!prior && !comparable}
      })
      setSuccess('Coverage updated.')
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

  // A rank change hides the old snapshot synchronously, even before the next effect/read settles.
  const visible = report?.rank === Number(rank) ? report : null
  const names = operational ? ['Coverage', 'Readers', 'Hourly activity'] : ['Coverage']
  const measurement = visible ? names.map((name, i) => name + ' · ' + (visible.times[i] ? when(visible.times[i]) : 'Unavailable')).join(' | ') : ''
  return <div key={Number(rank)} className="m-page-stack" data-coverage-courses>
    <div className={cx('sscRoot')}>
      {visible ? <Dashboard key={Number(rank)} app={{
        ...visible, panel, show, refresh, ready: true,
        status: warning ? 'Previous result' : 'Coverage',
        measurement, requestedOperational: operational,
        busy: busy ? 'Refreshing' : '', warning: warning && warning + ' The last successful report is shown.',
        setWarning, success
      }}/> : <div className={cx('loadingBox')}>
        <h2>Course coverage</h2>
        <p role={warning ? 'alert' : 'status'}>{warning || (operational ? 'Reading course coverage, reader status and hourly activity…' : 'Reading course coverage…')}</p>
        {!busy && <div className={cx('actions')}><button type="button" className={cx('btn primary')} onClick={refresh}>Retry</button></div>}
      </div>}
    </div>
    <Section id="fields" title="Every registered field"
      help="Every field in the field register, for every course and provider in every country: readiness by country, courses by fields admitted, each field against its target, and its trend.">
      <CoverageTelemetry onError={onError}/>
    </Section>
    <Section id="eta" title="Pipeline and field ETA"
      help="Each field: admitted now, still in the pipeline, still needing a source, how fast it is filling and when it should be complete, by country or by university.">
      <PipelineEta onError={onError}/>
    </Section>
    <Section id="trend" title="Completeness score and daily trend"
      help="The course completeness score, the share accounted for and fully complete courses, with one row per day.">
      <CompletenessTrend/>
    </Section>
    {operational && visible && <Section id="diagnostics" title="Admission diagnostics"
      help="Why a course field was or was not admitted: sources and freshness, exception classes with owner and retry condition, a search across both writer paths, and one trace from capture to the website and Zoho. Exports are redacted.">
      <AdmissionDiagnostics/>
    </Section>}
    <Section id="link-refresh" title="Link refresh"
      help="When official course links are checked again, and which comes first. Changing the schedule needs the same permission as before.">
      <LinkRefresh/>
    </Section>
  </div>
}
