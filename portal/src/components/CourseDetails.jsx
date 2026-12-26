import React, { useEffect, useState } from 'react'
import { usePortal } from '../lib/portal.jsx'
import { useCourseDetail } from '../lib/courseDetail.js'
import { rpc } from '../lib/api.js'
import { feeLabel, feeAmount, feeAudience, entryLine, entryForMarket, englishLine, outcomeValue, intakeText, orderIntakes, deliveryText, durationText, matrixLine, groupByScope, primaryFeeAmount, primaryFeeNote, careerNote, sourceText, feeIsPerPeriod, feeYearText, outcomesFor } from '../lib/courseDetailFormat.js'
import { dateText, stateShort, money, cityText, awardValue, NOT_RECORDED, NOT_PUBLISHED } from '../lib/format.js'
import { ExtLink } from './ExtLink.jsx'
import { Caution } from './CourseNotes.jsx'
import { useCourseNotes } from '../lib/courseNotes.js'
import { useCourseScholarships, scholarshipStatus, scholarshipsNote, scholarshipYear, scholarshipsForCountry, minimumScore, countryRule, PASSPORT_NOTE } from '../lib/courseScholarships.js'
import { Pill, Select, MarketOptions, PinCountry, QuickCountries } from './ui.jsx'

// Course details (Courses, Saved courses, Entry Requirements). Since s1222 it opens in the right-hand drawer (DetailDrawer.jsx), and
// it reads the course when it is opened. "Not recorded" is said here, inside the details, never on the concise cards.
export const DetailsButton = ({ open, onClick, id }) => (
  <button type="button" className={`btn${open ? ' open' : ''}`} aria-expanded={Boolean(open)} aria-haspopup="dialog" aria-controls={id} onClick={onClick}>Course details</button>
)

const Section = ({ title, note, children }) => (
  <section className="d-sec"><h4>{title}</h4>{note && <p className="muted small">{note}</p>}{children}</section>
)
const None = ({ what }) => <p className="muted">{what || NOT_RECORDED}</p>

export function CourseDetails({ id, courseId }) {
  const { market, markets, setMarket, priority } = usePortal()
  const d = useCourseDetail(courseId, true)
  const notes = useCourseNotes([courseId])(courseId)  // s1791: counsellor cautions, read only
  const body = d.data
  return (
    <div className="details" id={id} role="region" aria-label="Course details" aria-live="polite">
      {d.loading && <p className="muted" role="status">Loading the course details…</p>}
      {d.error && <div className="notice bad" role="alert">{d.unavailable ? 'Course details are not switched on yet.' : d.error}</div>}
      {d.gone && <div className="notice" role="status">This course is no longer listed, so its details are not shown.</div>}
      {body && <Body body={body} courseId={courseId} notes={notes} market={market} markets={markets} priority={priority} setMarket={setMarket} />}
    </div>
  )
}

function Body({ body, courseId, notes, market, markets, priority, setMarket }) {
  const campuses = body.campuses || [], fees = body.fees || [], intakes = orderIntakes(body.intakes || [])  // s1472 (FB-8A.04): date order
  const english = (body.english_requirements || []).map(englishLine)
  const outcomes = body.career_outcomes || []
  const primary = body.primary_fee || (body.annual_tuition ? { per_year: body.annual_tuition.amount, currency: body.annual_tuition.currency } : null)
  const marketName = markets.find(m => m.code === market)?.name
  // PR-D D1: the provider's latest international or general tuition line printed for a period other than a year, when no yearly fee is held
  const printed = primaryFeeAmount(primary) ? null : fees.filter(f => f.fee_type === 'provider_current_tuition' && f.audience !== 'domestic' && feeIsPerPeriod(f))
    .map(f => ({ ...f, year: f.year }))[0] || null  // the read sends the latest year first
  // PR-D D6: the outcome recorded for a field with no value, with its source document
  const out = body.field_outcomes || []
  const feeOutcomes = primaryFeeAmount(primary) || printed ? [] : outcomesFor(out, 'fees')
  const courseOutcomes = outcomesFor(out, 'course').filter(o => !(o.code === 'online_only_own_page' && body.open_to_international === false))
  // a field the course does hold a value for never shows an outcome (the outcome row may lag the value by a run)
  const held = { Description: Boolean(body.description), Duration: Number(body.duration_value) > 0, Delivery: Boolean(body.delivery_mode), Campus: campuses.length > 0,
    'Entry requirements': (body.entry_requirements || []).length > 0 || (body.entry_matrix || []).length > 0, Level: Boolean(body.level?.name), 'Field of study': Boolean(body.field) }
  const otherOutcomes = [...outcomesFor(out, 'overview'), ...outcomesFor(out, 'campus'), ...outcomesFor(out, 'entry'), ...outcomesFor(out, 'other')].filter(o => !held[o.field])
  return (
    <div className="d-grid">
      <Section title="Overview">
        {/* PR-D D6: a course-level closure outcome (not offered, or not for international students) is said first, with its source */}
        {courseOutcomes.length > 0 && <div className="notice" role="note" data-course-outcome><Outcomes rows={courseOutcomes} /></div>}
        {body.description ? <p className="d-text">{body.description}</p> : <None />}
        <dl className="d-facts">
          <div><dt>Level</dt><dd>{body.level?.name || NOT_RECORDED}</dd></div>
          <div><dt>Field</dt><dd>{body.field || NOT_RECORDED}</dd></div>
          <div><dt>Length</dt><dd>{durationText(body.duration_value, body.duration_unit)}</dd></div>
          <div><dt>Delivery</dt><dd>{deliveryText(body.delivery_mode)}</dd></div>
          <div><dt>{body.regulator?.label ? `${body.regulator.label} code` : 'Course code'}</dt><dd>{body.regulator?.code || body.course_code || NOT_RECORDED}</dd></div>
        </dl>
      </Section>

      {/* s1480 (FB-3.5): a campus city stored in capitals reads in title case, as on the cards (cityText) */}
      <Section title="Campuses and delivery">
        {campuses.length === 0 ? <None /> : <ul className="d-list">{campuses.map((k, n) => (
          <li key={k.campus_id || n}><strong>{k.name}</strong>{[k.city, stateShort(k.state_code)].filter(Boolean).length > 0 && <span className="muted">{[cityText(k.city), stateShort(k.state_code)].filter(Boolean).join(', ')}</span>}
            <div className="tags">{k.delivery_mode && <Pill>{deliveryText(k.delivery_mode)}</Pill>}{k.is_primary && <Pill tone="teal">Main campus</Pill>}</div></li>
        ))}</ul>}
        {body.open_to_international === false && <p className="muted small">This course is not open to international students.</p>}
      </Section>

      <Section title="Fees" note="One tuition fee: the provider's fee for the latest year it is held, as the provider prints it. Different lines are not added together.">
        {primaryFeeAmount(primary) ? (
          <ul className="d-list"><li><span className="d-k">Tuition per year (provider) · {feeYearText(primary)}</span><strong className="d-v">{primaryFeeAmount(primary)}</strong><span className="muted small">{primaryFeeNote(primary)}</span></li></ul>
        ) : printed ? (
          /* PR-D D1: no yearly fee, but the provider prints its tuition for another period: shown as printed, never converted */
          <ul className="d-list" data-fee-printed><li><span className="d-k">Tuition (provider) · {feeYearText(printed)}</span><strong className="d-v">{feeAmount(printed)}</strong><span className="muted small">{primaryFeeNote(printed)}</span></li></ul>
        ) : feeOutcomes.length ? null : <None what="Annual tuition fee: Not recorded" />}
        <Outcomes rows={feeOutcomes} />
        <Caution lines={notes?.fee} />
        {fees.length > 0 && (
          <details className="d-more"><summary>Other recorded fee lines ({fees.length})</summary><FeeList rows={fees} regulator={body.regulator} /></details>
        )}
      </Section>

      <Section title="Intakes and deadlines">
        {intakes.length === 0 ? (outcomesFor(out, 'intakes').length ? <Outcomes rows={outcomesFor(out, 'intakes')} /> : <None what="No upcoming intake recorded" />) : <ul className="d-list">{intakes.map((i, n) => (
          <li key={n}><strong>{i.shown}</strong>
            <span className="muted">{i.start_date ? `starts ${dateText(i.start_date, 'day')}` : 'start date not recorded'} · {i.application_deadline ? `apply by ${dateText(i.application_deadline, 'day')}` : 'deadline not recorded'}{i.campus ? ` · ${i.campus}` : ''}</span></li>
        ))}</ul>}
        <Caution lines={notes?.intake} />
      </Section>

      <EntrySection body={body} market={market} markets={markets} priority={priority} setMarket={setMarket} marketName={marketName} />

      <Section title="English language requirements">
        {english.length === 0 ? (outcomesFor(out, 'english').length ? <Outcomes rows={outcomesFor(out, 'english')} /> : <None />) : <ul className="d-list">{english.map((e, n) => <li key={n}><strong>{e.test}</strong>{e.overall && <Pill tone="teal">{e.overall}</Pill>}{e.parts && <div className="muted small">{e.parts}</div>}{e.source && <div className="muted small">{e.source}</div>}</li>)}</ul>}
      </Section>

      <ScholarshipsSection courseId={courseId || body.course_id} market={market} marketName={marketName} />

      <Section title="Career outcomes" note={careerNote(outcomes, body.provider?.name)}>
        {outcomes.length === 0 ? <None /> : <OutcomeList rows={outcomes} />}
      </Section>

      {/* PR-D D6: outcomes recorded for the course's other fields with no value (duration, delivery, campus ...) */}
      {otherOutcomes.length > 0 && (
        <Section title="Not held, and why" note="What the university's own pages say about details this course does not have.">
          <Outcomes rows={otherOutcomes} named />
        </Section>
      )}

      <Section title="Official source">
        <div className="actions">
          <ExtLink className="btn" href={body.official_url}>Open the official course page</ExtLink>
          <ExtLink className="btn" href={body.provider_website}>Open the provider website</ExtLink>
        </div>
        {!body.official_url && <None what="The official course page is not recorded" />}
        <Caution lines={notes?.link} />
        {!body.provider_website && <None what="Provider website: Not recorded" />}
        <p className="muted small">Last checked {dateText(body.last_checked, 'day') || NOT_RECORDED}. Confirm fees and entry requirements with the provider before advising a student.</p>
      </Section>
    </div>
  )
}

// s1222: academic entry requirements in one place. The student's country picks the provider's rows for that country (this course,
// this study level, every course at the provider) through portal_entry_matrix_v1, so the chosen country is never cut off; rows that name
// no country apply to everyone; the course's own requirement lines follow.
function EntrySection({ body, market, markets, priority, setMarket, marketName }) {
  const [state, setState] = useState({ loading: false, rows: [], countryRows: 0, providerHas: true, error: '' })
  const [all, setAll] = useState(false)
  useEffect(() => {
    if (!market) { setState({ loading: false, rows: [], countryRows: 0, providerHas: true, error: '' }); return undefined }
    let live = true
    setState(s => ({ ...s, loading: true, error: '' }))
    rpc('portal_entry_matrix_v1', { p_args: { course_id: body.course_id, source_country: market } })
      .then(r => { if (live) setState({ loading: false, rows: (r?.rows || []).map(matrixLine), countryRows: Number(r?.country_rows) || 0, providerHas: r?.provider_has_matrix !== false, error: '' }) })
      .catch(e => { if (live) setState({ loading: false, rows: [], countryRows: 0, providerHas: true, error: e.message }) })
    return () => { live = false }
  }, [market, body.course_id])

  const detailRows = (body.entry_matrix || []).map(matrixLine)
  const everyCountry = detailRows.filter(l => !l.countryCode)
  const shown = market ? state.rows : (all ? detailRows : everyCountry)
  const courseLines = entryForMarket(body.entry_requirements || [], market).map(entryLine)
  const total = Number(body.entry_matrix_total) || detailRows.length
  const provider = body.provider?.name || 'This provider'
  return (
    <Section title="Academic entry requirements" note={market ? `For students from ${marketName || 'the chosen country'}, with anything that applies to every country.` : 'Choose the student’s country of education to see the provider’s requirement for that country.'}>
      {/* s1480 (Mockup v2 G17, P2A-07): the quick-select countries as chips above the full list; the same student country as the Courses strip */}
      <QuickCountries markets={markets} priority={priority} value={market} onPick={setMarket} label="Student’s country of education, quick select" />
      <Select label="Student’s country of education" value={market} onChange={setMarket}>
        <option value="">Not chosen</option>
        <MarketOptions markets={markets} priority={priority} />
      </Select>
      <PinCountry code={market} />
      {market && state.loading && <p className="muted" role="status">Loading the requirements for {marketName || 'that country'}…</p>}
      {market && state.error && <div className="notice bad" role="alert">{state.error}</div>}
      {market && !state.loading && !state.error && state.countryRows === 0 && (
        <div className="notice" role="status">{provider} has no entry requirement recorded for {marketName || 'this country'}{state.providerHas ? '' : ' (no country-by-country table is recorded for this provider yet)'}.{shown.length || courseLines.length ? ' What applies to every country is shown below.' : ''}</div>
      )}
      {shown.length > 0 && groupByScope(shown).map(g => (
        <div key={g.key} className="d-group">
          <h5>{g.label}</h5>
          <ul className="d-list d-matrix">{g.rows.map((m, n) => <MatrixItem key={n} m={m} />)}</ul>
        </div>
      ))}
      {!market && detailRows.length > everyCountry.length && (
        <div className="actions"><button type="button" className="btn" onClick={() => setAll(a => !a)}>{all ? 'Show only what applies to every country' : `Show all ${detailRows.length} country rows`}</button></div>
      )}
      {!market && all && total > detailRows.length && <p className="muted small">Showing {detailRows.length} of {total} rows recorded for this provider. Choose the student’s country to see that country’s rows in full.</p>}
      {courseLines.length > 0 && (
        <div className="d-group">
          <h5>Course requirement lines</h5>
          <ul className="d-list">{courseLines.map((e, n) => <EntryItem key={n} e={e} />)}</ul>
        </div>
      )}
      {!market && shown.length === 0 && courseLines.length === 0 && detailRows.length === 0 && <None />}
    </Section>
  )
}

function MatrixItem({ m }) {
  return (
    <li>
      <span className="d-k">{m.country}</span>
      <div>{m.qualification || NOT_RECORDED}{m.grade && <> <Pill tone="teal">{m.grade}</Pill></>}{m.band && <> <Pill>{m.band}</Pill></>}</div>
      {(m.scale || m.level) && <div className="muted small">{[m.scale && `Scale: ${m.scale}`, m.level].filter(Boolean).join(' · ')}</div>}
      {m.conditions && <div className="muted small">{m.conditions}</div>}
      <div className="muted small">{m.asAt ? `Checked ${dateText(m.asAt, 'day')}` : ''} {m.url && <ExtLink className="textlink" href={m.url}>Source</ExtLink>}</div>
    </li>
  )
}

// PR-D D6: recorded outcomes ("2027 fee not yet published", "Not stated on the university's page" ...), each with its source document
function Outcomes({ rows, named = false }) {
  if (!rows?.length) return null
  return <ul className="d-list d-outcomes">{rows.map((o, n) => (
    <li key={n} data-outcome={o.code}>{named && <span className="d-k">{o.field}</span>}<span>{o.text}</span>
      {o.url ? <> <ExtLink className="textlink small" href={o.url}>Source document</ExtLink></> : null}
      {o.recorded && <span className="muted small"> · recorded {dateText(o.recorded, 'day')}</span>}</li>
  ))}</ul>
}

function FeeList({ rows, regulator }) {
  return <ul className="d-list">{rows.map((f, n) => (
    <li key={n}><span className="d-k">{feeLabel(f, regulator)}{f.year ? ` · ${f.year}` : ''}{feeAudience(f) ? ` · ${feeAudience(f)}` : ''}{f.campus ? ` · ${f.campus}` : ''}</span><strong className="d-v">{feeAmount(f)}</strong>
      {sourceText(f.source, f.last_checked) && <div className="muted small">{sourceText(f.source, f.last_checked)}</div>}</li>
  ))}</ul>
}

function EntryItem({ e }) {
  return (
    <li><span className="d-k">{e.kind}{e.countryName ? ` · ${e.countryName}` : ''}</span>
      <div>{e.main || NOT_RECORDED}{e.grade && <> <Pill tone="teal">{e.grade}</Pill></>}</div>
      <div className="muted small">{e.asAt ? `Checked ${dateText(e.asAt, 'day')}` : ''} {e.url && <ExtLink className="textlink" href={e.url}>Source</ExtLink>}</div></li>
  )
}

// s1845 (COORD-20261208-464, D-FB-SCHOL): the provider's published scholarships that fit this course's level and intake, open now first. Each says its
// value, eligible intake, closing date and the provider's page; the full list is on the Scholarships screen.
// Portal-StudentCountryScholarships (Platform Admin, 27 Dec 2026 10:17): with the student's country of education chosen (the choice under Academic entry
// requirements), the list is for that country: each line says its country rule and minimum score, and those for other countries are counted and can be opened.
function ScholarshipsSection({ courseId, market, marketName }) {
  const s = useCourseScholarships(courseId, market)
  const [openOther, setOpenOther] = useState(false)
  useEffect(() => { setOpenOther(false) }, [courseId, market])
  const r = s.data, items = r?.items || []
  const c = market && r ? scholarshipsForCountry(r) : null
  const list = c ? c.list : items
  const who = marketName || 'the chosen country'
  return (
    <Section title="Scholarships at this university" note={r ? scholarshipsNote(r) : null}>
      {s.loading && <p className="muted small" role="status">Loading scholarships…</p>}
      {s.error && <p className="muted small">Scholarships are not available just now.</p>}
      {c && items.length > 0 && <p className="small" data-schol-country={market}><strong>For students from {who}.</strong> {PASSPORT_NOTE}</p>}
      {r && items.length === 0 && <None what="No scholarship is recorded for this course's level and intake. Check the provider's scholarships page." />}
      {c && items.length > 0 && list.length === 0 && <None what={`No scholarship recorded for this course is open to students from ${who}.`} />}
      {list.length > 0 && <ul className="d-list schol-list">{list.map(x => <ScholarshipItem key={x.id} x={x} market={market} marketName={who} />)}</ul>}
      {c && c.otherTotal > 0 && (
        <div className="schol-other" data-schol-other={c.otherTotal}>
          <p className="muted small">{c.otherTotal === 1 ? '1 scholarship is left out because it is' : `${c.otherTotal} scholarships are left out because they are`} limited to other countries.</p>
          {c.other.length > 0 && <button type="button" className="btn" aria-expanded={openOther} onClick={() => setOpenOther(o => !o)}>{openOther ? 'Hide' : 'Show'} {c.other.length === 1 ? 'it' : 'them'}</button>}
          {openOther && <ul className="d-list schol-list">{c.other.map(x => <ScholarshipItem key={x.id} x={x} market={market} marketName={who} />)}</ul>}
          {openOther && c.other.length < c.otherTotal && <p className="muted small">Showing {c.other.length} of {c.otherTotal}.</p>}
        </div>
      )}
      {r && Number(r.provider_total) > 0 && <p className="small"><a className="textlink" href="#/scholarships">See all scholarships on the Scholarships screen</a></p>}
    </Section>
  )
}

function ScholarshipItem({ x, market, marketName }) {
  const [tone, word] = scholarshipStatus(x.status)
  const closes = dateText(x.application_close_date, x.application_close_precision)
  const yr = scholarshipYear(x)  // PR-D D2: an earlier year's scholarship carries its year
  const rule = market ? countryRule(x, marketName) : null, min = market ? minimumScore(x) : null
  return (
    <li data-schol-fit={market ? x.fit : undefined}><div><strong>{x.name}</strong> <Pill tone={tone}>{word}</Pill>{yr && <> <span title={yr.title} data-schol-year={yr.earlier ? 'earlier' : 'current'}><Pill tone={yr.tone}>{yr.text}</Pill></span></>}{rule && <> <Pill tone={rule.tone}>{rule.word}</Pill></>}</div>
      {rule?.line && <div className="small">{rule.line}</div>}
      <div className="muted small">{[`Value: ${awardValue(x)}`, `Eligible intake: ${x.study_start_label || NOT_RECORDED}`, `Applications close: ${closes || NOT_PUBLISHED}`, min?.text].filter(Boolean).join(' · ')}</div>
      {min?.words.length > 0 && <details className="small"><summary>Minimum score in the university’s words</summary>{min.words.map((w, n) => <p key={n} className="muted">{w}</p>)}</details>}
      {x.source_url ? <ExtLink className="textlink small" href={x.source_url}>Provider scholarship page</ExtLink> : <span className="muted small">Provider page not recorded</span>}
    </li>
  )
}

function OutcomeList({ rows }) {
  return <ul className="d-list">{rows.map((o, n) => (
    <li key={n}><span className="d-k">{o.metric}</span><strong className="d-v">{outcomeValue(o)}</strong>
      {Number.isFinite(Number(o.national_benchmark)) && o.national_benchmark !== null && <div className="muted small">National figure {outcomeValue({ ...o, value: o.national_benchmark })}</div>}</li>
  ))}</ul>
}

export { money }
