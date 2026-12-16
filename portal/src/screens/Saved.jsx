import React, { useEffect, useState } from 'react'
import { useSaved } from '../lib/saved.js'
import { basket } from '../lib/basket.js'
import { durationText, durationInYears, money, dateText, initials, placeText, NOT_RECORDED } from '../lib/format.js'
import { PageHead, StudyInBar, LoadState, Pill, ViewToggle, RegBadge, ProviderLine } from '../components/ui.jsx'
import { usePortal } from '../lib/portal.jsx'
import { lengthOrBlank, primaryFeeAmount, primaryFeeNote, lowestAnnualFee, nextIntakeShown, FEE_YEAR_NOT_STATED, feeAmountShown } from '../lib/courseDetailFormat.js'
import { CourseRow, ListHead } from '../components/CourseRow.jsx'
import { DetailDrawer } from '../components/DetailDrawer.jsx'
import { ExtLink } from '../components/ExtLink.jsx'
import { DetailsButton } from '../components/CourseDetails.jsx'
import { compareStore } from '../lib/compare.js'
import { useCourseDetails } from '../lib/courseDetail.js'
import { entryForMarket, entryLine, englishLine } from '../lib/courseDetailFormat.js'
import { ProviderLogo } from '../components/ProviderLogo.jsx'
import { Caution } from '../components/CourseNotes.jsx'
import { useCourseNotes } from '../lib/courseNotes.js'

const DELIVERY = { on_campus: 'On campus', online: 'Online', blended: 'Blended', on_campus_and_online: 'On campus and online' }

// s1222: the one annual tuition fee (portal.primary_fee_v1) where the list returns it, otherwise the stored fee.
// s1967: a first-year fee (no per_year amount) is shown with its amount, labelled "first year", with no course total.
const feeOf = c => (c.primary_fee && feeAmountShown(c.primary_fee) ? c.primary_fee : c.fee)

function feeCells(c) {
  const f = feeOf(c), shown = feeAmountShown(f)
  if (!shown) return { year: [NOT_RECORDED, 'Ask the provider'], total: [NOT_RECORDED, null] }
  if (shown.firstYear) return { year: [money(shown.amount, f.currency), f.year ? `first year · ${f.year} fee` : `first year · ${FEE_YEAR_NOT_STATED}`], total: [NOT_RECORDED, 'First-year fee only'] }
  const per = money(f.per_year, f.currency)
  const years = durationInYears(c.duration_value, c.duration_unit)
  const total = years ? money(Math.round(Number(f.per_year) * years), f.currency) : null
  return {
    year: [per, f.year ? `per year · ${f.year} fee` : `per year · ${FEE_YEAR_NOT_STATED}`],  // PR-D D3: a fee with no year says so
    total: total ? [`about ${total}`, `${durationText(c.duration_value, c.duration_unit)} at ${per}`] : [NOT_RECORDED, 'Duration not recorded'],
  }
}

export default function Saved() {
  const saved = useSaved(true)
  const [picked, setPicked] = useState(() => compareStore.read())  // s1480 (FB-3.3-01): ticks are kept in this tab across screens
  const [openCourse, setOpenCourse] = useState(null)
  const { view, setView, studyIn, market, markets } = usePortal()
  const marketName = market ? (markets.find(m => m.code === market)?.name || market) : ''
  const max = saved.compareMax || 0
  // s1480: trim the kept ticks only once the saved list has loaded (an empty list while loading would clear them)
  useEffect(() => { if (!saved.loading && !saved.error) setPicked(p => compareStore.keep(p, saved.ids, max)) }, [saved.items, saved.loading, max]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { compareStore.write(picked) }, [picked])

  // s1356: the Study in tabs apply here too (they were shown but did nothing): only the chosen destination's saved courses are listed, compared and put in a proposal.
  const shown = studyIn ? saved.items.filter(i => i.country_code === studyIn) : saved.items
  const chosen = shown.filter(i => picked.includes(i.course_id))
  const startProposal = () => { basket.addMany(chosen.length ? chosen : shown); location.hash = '#/proposals/new' }
  const flip = id => setPicked(p => compareStore.flip(p, id, max))
  const showCompare = () => { const t = document.getElementById('compare-table'); if (t) { t.scrollIntoView({ behavior: 'smooth', block: 'start' }); t.focus({ preventScroll: true }) } }
  const lowest = lowestAnnualFee(chosen.map(feeOf))
  // s1480 (Mockup v2 G21): the published academic entry and English requirements of the compared courses, from the Course details read
  const detailOf = useCourseDetails(chosen.map(c => c.course_id))
  const notesFor = useCourseNotes(shown.map(c => c.course_id))  // s1791: counsellor cautions, read only, course ids only
  const fromDetail = (c, pick) => { const d = detailOf(c.course_id); return d.loading ? <small className="muted">Loading…</small> : d.error ? <small className="muted">Not available</small> : pick(d.data || {}) }
  const entryCell = b => { const lines = entryForMarket(b.entry_requirements || [], market).map(entryLine); return lines.length
    ? <>{lines.slice(0, 2).map((l, n) => <span key={n}><strong>{l.grade || l.kind}</strong>{l.main && <small>{l.main}</small>}</span>)}{lines.length > 2 && <small>+{lines.length - 2} more in Course details</small>}</>
    : <><strong>{NOT_RECORDED}</strong><small>Check with provider</small></> }
  const englishCell = b => { const lines = (b.english_requirements || []).map(englishLine); return lines.length
    ? <>{lines.slice(0, 2).map((l, n) => <span key={n}><strong>{l.test}{l.overall ? ` ${l.overall}` : ''}</strong>{l.parts && <small>{l.parts}</small>}</span>)}</>
    : <><strong>{NOT_RECORDED}</strong><small>Check with provider</small></> }

  const tick = c => (
    <label className="check"><input type="checkbox" checked={picked.includes(c.course_id)} disabled={!picked.includes(c.course_id) && picked.length >= max} onChange={() => flip(c.course_id)} /><span className="sr">Compare {c.title}</span></label>
  )
  const actions = c => (
    <>
      <DetailsButton open={openCourse?.course_id === c.course_id} id={`drawer-${c.course_id}`} onClick={() => setOpenCourse(c)} />
      <ExtLink className="btn" href={c.course_url}>Course page ↗</ExtLink>
      <button type="button" className="btn" disabled={saved.busy === c.course_id} onClick={() => saved.toggle(c.course_id, false)}>Remove</button>
    </>
  )

  const rows = [
    ['Tuition per year', c => { const [a, b] = feeCells(c).year; return <><strong>{a}</strong>{lowest && Number(feeOf(c)?.per_year) === lowest && <Pill tone="green">Lowest per year</Pill>}{b && <small>{b}</small>}</> }],
    ['Total course cost', c => { const [a, b] = feeCells(c).total; return <><strong>{a}</strong>{b && <small>{b}</small>}</> }],
    ['Course code', c => <strong>{c.regulator?.code ? `${c.regulator.label} ${c.regulator.code}` : (c.course_code || NOT_RECORDED)}</strong>],  // s1480: the national course code (CRICOS, NZQA, MTCU)
    ['Duration', c => <strong>{durationText(c.duration_value, c.duration_unit)}</strong>],
    ['Level', c => <strong>{c.level || NOT_RECORDED}</strong>],
    ['Delivery', c => <strong>{DELIVERY[c.delivery_mode] || NOT_RECORDED}</strong>],
    ['State and campus', c => <strong>{placeText(c) || NOT_RECORDED}</strong>],
    ['Next intake', c => c.next_intake ? <><strong>{nextIntakeShown(c.next_intake) || NOT_RECORDED}</strong>{c.next_intake.start_date && c.next_intake.label && <small>Starts {dateText(c.next_intake.start_date, 'day')}</small>}</> : <><strong>{NOT_RECORDED}</strong><small>No open intake on file</small></>],
    [market ? `Academic entry (published, ${marketName || market})` : 'Academic entry (published)', c => fromDetail(c, entryCell)],
    ['English (published)', c => fromDetail(c, englishCell)],
    ['Last checked', c => <strong>{dateText(c.last_verified_at) || NOT_RECORDED}</strong>],
  ]

  return (
    <div className="stack-lg">
      <PageHead title="Course Comparison" sub={max ? `Your saved courses. Compare up to ${max} side by side.` : 'Your saved courses.'} />
      <StudyInBar />
      <LoadState loading={saved.loading} error={saved.error} onRetry={saved.refresh} what="your saved courses" />
      {saved.message && <div className="notice bad" role="alert">{saved.message} <button type="button" className="link-inline" onClick={saved.clearMessage}>Dismiss</button></div>}
      {!saved.loading && !saved.error && (
        <>
          <p className="count"><strong>{shown.length}</strong> saved{studyIn && saved.items.length !== shown.length ? ` in this destination (${saved.items.length} in all)` : ''}{saved.savedMax ? ` of up to ${saved.savedMax}` : ''}</p>
          {saved.items.length === 0 && (
            <div className="empty"><strong>Nothing saved yet.</strong><p className="muted">Save a course from the Courses screen and it will be listed here, ready to compare.</p><a className="btn primary" href="#/courses">Find a course</a></div>
          )}
          {saved.items.length > 0 && shown.length === 0 && <div className="empty"><strong>Nothing saved for this destination.</strong><p className="muted">Choose All to see every saved course.</p></div>}
          {saved.items.length > 0 && <div className="count-row"><span /><ViewToggle value={view} onChange={setView} /></div>}
          {chosen.length > 0 && (
            // s1480 (FB-3.3-01): the comparison sits under the shortlist, so the ticked count and a way to reach it stay at the top
            <div className="notice compare-bar" role="status">
              <span>Comparing <strong>{chosen.length}</strong> of {max}{chosen.length < 2 ? '. Tick one more to compare side by side' : ''}.</span>
              <span className="actions">
                <button type="button" className="btn small primary" onClick={showCompare}>See the comparison</button>
                <button type="button" className="btn small" onClick={() => setPicked(p => p.filter(id => !chosen.some(c => c.course_id === id)))}>Clear ticks</button>
              </span>
            </div>
          )}
          {view === 'list' ? (
            <div className="list" role="list">
              <ListHead />
              {shown.map(c => (
                <CourseRow key={c.course_id} c={c} level={c.level} place={placeText(c)} length={lengthOrBlank(c.duration_value, c.duration_unit)}
                  fee={primaryFeeAmount(feeOf(c)) || ''} lead={tick(c)} notes={notesFor(c.course_id)}>
                  {actions(c)}
                </CourseRow>
              ))}
            </div>
          ) : (
            <div className="card-grid">
              {shown.map(c => (
                <article key={c.course_id} className="card course saved-card">
                  <header className="course-head">
                    <div className="saved-row">
                      {tick(c)}
                      <ProviderLogo courseId={c.course_id} name={c.provider_name} />
                      <div className="saved-main">
                        <div className="title-row"><h3>{c.title}</h3><RegBadge r={c.regulator} /></div>
                        <ProviderLine name={c.provider_name} />
                      </div>
                    </div>
                  </header>
                  <div className="tags">
                    {!c.active && <Pill tone="amber">No longer offered</Pill>}
                    {c.active && !c.published && <Pill tone="amber">Not published</Pill>}
                    {c.level && <Pill>{c.level}</Pill>}
                    {placeText(c) && <Pill>{placeText(c, ', ', true)}</Pill>}
                    {lengthOrBlank(c.duration_value, c.duration_unit) && <Pill>{lengthOrBlank(c.duration_value, c.duration_unit)}</Pill>}
                  </div>
                  {primaryFeeAmount(feeOf(c)) && <p className="fee-line"><strong>{primaryFeeAmount(feeOf(c))}</strong> <span className="muted small">{primaryFeeNote(feeOf(c))}</span></p>}
                  <Caution lines={[...notesFor(c.course_id).fee, ...notesFor(c.course_id).intake, ...notesFor(c.course_id).link]} className="small" />
                  <div className="actions">{actions(c)}</div>
                </article>
              ))}
            </div>
          )}
          {saved.items.length > 1 && <p className="muted small">Tick up to {max} courses to compare them.</p>}
          {saved.items.length > 0 && <div className="actions"><button type="button" className="btn primary" onClick={startProposal}>{chosen.length ? `Create a proposal from the ${chosen.length} ticked` : 'Create a proposal from my saved courses'}</button></div>}
          {chosen.length > 0 && (
            <>
              <p className="count">Comparing <strong>{chosen.length}</strong> of {max}</p>
              <div className="table-wrap" id="compare-table" tabIndex={-1} aria-label="Side-by-side comparison">
                <table className="compare">
                  <thead><tr><th scope="col" className="corner">Compare</th>{chosen.map(c => (
                    <th scope="col" key={c.course_id}>
                      <ProviderLogo courseId={c.course_id} name={c.provider_name} size="sm" /><span>{c.title}<small>{c.provider_name}</small></span>
                      <button type="button" className="btn small compare-out" aria-label={`Take ${c.title} out of the comparison`} onClick={() => flip(c.course_id)}>Take out</button>
                    </th>
                  ))}</tr></thead>
                  <tbody>{rows.map(([label, cell]) => <tr key={label}><th scope="row">{label}</th>{chosen.map(c => <td key={c.course_id}>{cell(c)}</td>)}</tr>)}</tbody>
                </table>
              </div>
              <p className="muted small">“Not recorded” means we have not captured it yet. The total is the yearly fee over the course length and is marked “about”. Entry requirements and English scores for the student’s country are in Course details.</p>
            </>
          )}
        </>
      )}
      <DetailDrawer course={openCourse} onClose={() => setOpenCourse(null)} />
    </div>
  )
}
