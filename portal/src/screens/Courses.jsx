import React, { useEffect, useMemo, useState } from 'react'
import { rpc } from '../lib/api.js'
import { usePortal } from '../lib/portal.jsx'
import { useSaved } from '../lib/saved.js'
import { basket } from '../lib/basket.js'
import { placeText, initials } from '../lib/format.js'
import { lengthOrBlank, primaryFeeAmount, primaryFeeNote, orderIntakes } from '../lib/courseDetailFormat.js'
import { PageHead, StudyInBar, Pill, ViewToggle, RegBadge, IntlBadge, ProviderLine, DescSnippet } from '../components/ui.jsx'
import { CourseRow, ListHead } from '../components/CourseRow.jsx'
import { DetailDrawer } from '../components/DetailDrawer.jsx'
import { StudentStrip } from '../components/StudentStrip.jsx'
import { ExtLink } from '../components/ExtLink.jsx'
import { DetailsButton } from '../components/CourseDetails.jsx'
import { SEARCH_HELP } from '../copy.js'
import { searchFunction, normaliseReply, chipLabel, unresolvedText, unresolvedChoices, resolveChoice, canShowMore, groupAlternatives, PERSONAL_DETAILS_NOTICE, SEARCH_V2 } from '../lib/search.js'

// Plain-English course search. The search itself is catalogue.portal_course_search_v1 (S1-Build), called through
// public.portal_course_search_v1(p_args jsonb). Until it is live this screen says so and never crashes. The response shape is
// in the portal design document ("Course search contract"). A value the function leaves out is "Not recorded", never a guess.
const FN = 'portal_course_search_v1'  // s1474: the rollback default; the Portal setting search_function_version chooses v2 (lib/search.js)

const readList = (params, key, fallback) => { try { const v = JSON.parse(params.get(key) || ''); return Array.isArray(v) ? v : fallback } catch { return fallback } }
function writeHash(q, parts) {
  const u = new URLSearchParams()
  if (q) u.set('q', q)
  if (parts.provider) { u.set('provider', parts.provider); if (parts.providerName) u.set('providerName', parts.providerName) }
  if (parts.drop?.length) u.set('drop', JSON.stringify(parts.drop))
  if (parts.relax?.length) u.set('relax', JSON.stringify(parts.relax))
  if (parts.sort) u.set('sort', parts.sort)
  location.hash = `#/courses${u.toString() ? `?${u}` : ''}`
}

function normaliseRelaxations(r) {
  if (Array.isArray(r?.relaxations)) return r.relaxations
  if (r?.relaxation) return [r.relaxation]
  return []
}

// s1222: a concise card. Only values the platform holds are shown ("Not recorded" stays inside Course details); the fee is the one
// annual tuition fee (portal.primary_fee_v1); the national course code sits beside the title; the Course page link sits next to
// Course details, which opens the right-hand drawer.
// s1480 (Mockup v2 G11): every intake the card holds, in date order (s1472), shown as "Intakes: Mar 2027 · Jul 2027 · Nov 2027", at most this many then "+N"
const CARD_INTAKES = 3  // fixed: a layout limit on the card, not an operational value (the full list is in Course details)
function facts(c) {
  const place = placeText(c)  // s1275: the city, or "Multiple campuses" when no one campus can be named
  const intakes = Array.isArray(c.intakes) && c.intakes.length ? c.intakes : c.next_intake ? [c.next_intake] : []
  const shown = orderIntakes(intakes).map(i => i.label || i.start_date ? i.shown : '').filter(Boolean)
  const intake = shown[0] || ''  // s1472 (FB-8A.04): the earliest intake (the list view's column)
  const intakeLine = shown.length ? `${shown.slice(0, CARD_INTAKES).join(' · ')}${shown.length > CARD_INTAKES ? ` +${shown.length - CARD_INTAKES}` : ''}` : ''
  return { place, cardPlace: placeText(c, ', ', true), intake, intakeLine, intakeCount: shown.length, length: lengthOrBlank(c.duration_value, c.duration_unit), fee: primaryFeeAmount(c.fee) }
}

function SaveButtons({ c, canSave, saved, busy, onToggle }) {
  const [inBasket, setInBasket] = useState(() => basket.has(c.course_id))
  if (!canSave) return null
  return (
    <>
      <button type="button" className={`btn${saved ? ' on' : ''}`} aria-pressed={saved} disabled={busy} onClick={() => onToggle(c.course_id, !saved)}>{saved ? '♥ Saved' : '♡ Save'}</button>
      <button type="button" className={`btn${inBasket ? ' on' : ''}`} aria-pressed={inBasket} onClick={() => { if (inBasket) basket.remove(c.course_id); else basket.add(c); setInBasket(!inBasket) }}>{inBasket ? '✓ In proposal' : '+ Add to proposal'}</button>
    </>
  )
}

function CourseCard({ c, near, onOpen, openId, ...save }) {
  const f = facts(c)
  const score = Number(c.topic_score)
  return (
    <article className="card course">
      {/* s1480 (Mockup v2 G7, G9, G10, G11): an initials tile beside the title, the place city first, every intake in date order, and the
          international-availability note as a tag rather than a squeezed column */}
      <header className="course-head">
        <span className="logo-tile sm" aria-hidden="true">{initials(c.provider_name)}</span>
        <div className="course-title">
          <div className="title-row"><h3>{c.title}</h3><RegBadge r={c.regulator} /></div>
          <ProviderLine name={c.provider_name} />
        </div>
      </header>
      <DescSnippet c={c} />
      <div className="tags">
        {c.level && <Pill>{c.level}</Pill>}{f.cardPlace && <Pill>{f.cardPlace}</Pill>}{f.length && <Pill>{f.length}</Pill>}
        {f.intakeLine && <Pill tone="blue">{f.intakeCount > 1 ? 'Intakes' : 'Intake'}: {f.intakeLine}</Pill>}
        {c.topic_match && <Pill tone="teal">Topic match{Number.isFinite(score) && score > 0 ? ` ${Math.round(score <= 1 ? score * 100 : score)}%` : ''}</Pill>}
        {near && c.miss_text && !(Array.isArray(c.unmet) && c.unmet.length) && <Pill tone="amber">{c.miss_text}</Pill>}
        <IntlBadge c={c} />
      </div>
      {f.fee && <p className="fee-line"><strong>{f.fee}</strong> <span className="muted small">{primaryFeeNote(c.fee)}</span></p>}
      {Array.isArray(c.why) && c.why.length > 0 && <p className="why"><strong>Why it matched:</strong> {c.why.join(' · ')}</p>}
      {/* s1480 (Mockup v2 G13): one green line per filter the course meets, in the chips' words */}
      {!near && Array.isArray(c.metLabels) && c.metLabels.length > 0 && <ul className="meets" aria-label="Matches">{c.metLabels.map(l => <li key={l}>{l}</li>)}</ul>}
      {near && Array.isArray(c.unmet) && c.unmet.length > 0 && <ul className="unmet">{c.unmet.map(u => <li key={u}>Does not meet: {u}</li>)}</ul>}
      <div className="actions">
        <DetailsButton open={openId === c.course_id} id={`drawer-${c.course_id}`} onClick={() => onOpen(c)} />
        <ExtLink className="btn" href={c.course_url}>Course page ↗</ExtLink>
        <SaveButtons c={c} {...save} />
      </div>
    </article>
  )
}

function Results({ items, view, near, onOpen, openId, saveFor }) {
  if (view === 'list') {
    return (
      <div className="list" role="list">
        <ListHead />
        {items.map(c => { const f = facts(c); return (
          <CourseRow key={c.course_id} c={c} level={c.level} place={f.place} length={f.length} fee={f.fee ? `${f.fee}${c.fee?.year ? ` (${c.fee.year})` : ''}` : ''}
            lead={<>{near && c.miss_text ? <Pill tone="amber">{c.miss_text}</Pill> : null}<IntlBadge c={c} /></>}>
            <DetailsButton open={openId === c.course_id} id={`drawer-${c.course_id}`} onClick={() => onOpen(c)} />
            <ExtLink className="btn" href={c.course_url}>Course page ↗</ExtLink>
            <SaveButtons c={c} {...saveFor(c)} />
          </CourseRow>
        ) })}
      </div>
    )
  }
  return <div className="card-grid">{items.map(c => <CourseCard key={c.course_id} c={c} near={near} onOpen={onOpen} openId={openId} {...saveFor(c)} />)}</div>
}

export default function Courses({ params, access }) {
  const { studyIn, view, setView, settings, loading: settingsLoading } = usePortal()
  const fn = searchFunction(settings) === SEARCH_V2 ? SEARCH_V2 : FN
  const [openCourse, setOpenCourse] = useState(null)
  const q = params.get('q') || ''
  const provider = params.get('provider') || ''
  const providerName = params.get('providerName') || ''
  const drop = useMemo(() => readList(params, 'drop', []), [params])
  const relax = useMemo(() => readList(params, 'relax', []), [params])
  const sort = params.get('sort') || ''
  const [text, setText] = useState(q)
  const [state, setState] = useState({ loading: false, error: '', unavailable: false, data: null })
  const [more, setMore] = useState({ items: [], busy: false, error: '' })  // s1477: further pages of exact matches (v2)
  const canSave = access.kind === 'counsellor'
  const saved = useSaved(canSave)
  useEffect(() => setText(q), [q])

  const ready = Boolean(q.trim() || provider)
  useEffect(() => {
    if (!ready) { setState({ loading: false, error: '', unavailable: false, data: null }); return undefined }
    // s1476: wait for the Portal settings, so one search goes to the search they choose (never a v1 call first, which would also skip the S6c guard)
    if (settingsLoading) return undefined
    let live = true
    setState(s => ({ ...s, loading: true, error: '' }))
    setMore({ items: [], busy: false, error: '' })
    const sortArg = fn === SEARCH_V2 && sort ? { sort } : {}  // v1 takes no sort
    rpc(fn, { p_args: { q, countries: studyIn ? [studyIn] : [], provider_id: provider || null, removed: drop, relax, ...sortArg } })
      .then(data => { if (live) setState({ loading: false, error: '', unavailable: false, data }) })
      .catch(e => { if (live) setState({ loading: false, error: e.message, unavailable: e.kind === 'missing', data: null }) })
    return () => { live = false }
  }, [ready, q, provider, studyIn, drop, relax, fn, sort, settingsLoading])

  const d = state.data
  const r = normaliseReply(d, fn)  // s1474: one view of a v1 or v2 reply
  const chips = r ? r.understood : []
  const exact = r ? [...r.exact, ...more.items] : []
  const near = r ? r.alternatives : []
  const relaxations = normaliseRelaxations(d)
  const submit = e => { e.preventDefault(); writeHash(text.trim(), { provider, providerName, drop: [], relax: [], sort }) }
  const removeChip = key => writeHash(q, { provider, providerName, drop: [...new Set([...drop, key])], relax, sort })
  const clearAll = () => writeHash(q, { provider, providerName, drop: chips.filter(c => c.removable).map(c => c.key), relax, sort })
  const applyRelax = x => writeHash(q, { provider, providerName, drop, relax: [...relax.filter(y => y.key !== x.key), { key: x.key, to: x.to }], sort })
  const chooseSort = code => writeHash(q, { provider, providerName, drop, relax, sort: code })
  const choose = (u, value) => writeHash(resolveChoice(q, u.word, value), { provider, providerName, drop, relax, sort })
  function showMore() {
    setMore(m => ({ ...m, busy: true, error: '' }))
    const sortArg = sort ? { sort } : {}
    rpc(fn, { p_args: { q, countries: studyIn ? [studyIn] : [], provider_id: provider || null, removed: drop, relax, ...sortArg, offset: exact.length } })
      .then(data => { const next = normaliseReply(data, fn); setMore(m => ({ items: [...m.items, ...(next ? next.exact : [])], busy: false, error: '' })) })
      .catch(e => setMore(m => ({ ...m, busy: false, error: e.message })))
  }
  const clearProvider = () => writeHash(q, { drop, relax, sort })
  const saveFor = c => ({ canSave, saved: saved.ids.has(c.course_id), busy: saved.busy === c.course_id, onToggle: saved.toggle })

  return (
    <div className="stack-lg">
      <PageHead title="Courses" sub="Search in plain English, then adjust the filters it found." />
      <StudyInBar />
      <section className="hero" aria-labelledby="find-h">
        <h2 id="find-h">Find a course</h2>
        <p className="hero-sub">Filters come from your words and you can remove any of them. Topic words only change the order.</p>
        <form className="searchbar" onSubmit={submit}>
          <input aria-label="Describe the course you want" placeholder="For example: Bachelor of Nursing in Melbourne under $40,000 per year" value={text} onChange={e => setText(e.target.value)} />
          <button className="btn accent">Search</button>
        </form>
        <p className="muted small search-help">{SEARCH_HELP}</p>
        {(provider || chips.length > 0) && (
          <div className="understood">
            <span className="understood-k">Understood as</span>
            {provider && <span className="chip-x">Provider: {providerName || 'chosen provider'}<button type="button" aria-label="Remove the provider filter" onClick={clearProvider}>×</button></span>}
            {chips.map(c => (
              <span key={c.key} className={`chip-x${c.kind === 'topic' || c.kind === 'ranking' ? ' topic' : ''}`}>
                {chipLabel(c)}
                {c.removable !== false && <button type="button" aria-label={`Remove ${c.label}`} onClick={() => removeChip(c.key)}>×</button>}
              </span>
            ))}
            {chips.some(c => c.removable !== false) && <button type="button" className="btn small" onClick={clearAll}>Clear all</button>}
          </div>
        )}
      </section>
      <StudentStrip />

      {!ready && <div className="empty"><strong>Describe the course you want.</strong><p className="muted">Name a level, a place, a budget or a topic, for example “Master of Data Science in Sydney”.</p></div>}
      {ready && state.loading && <p className="muted" role="status">Searching…</p>}
      {r && !state.loading && r.removedKinds.length > 0 && <p className="notice" role="status">{PERSONAL_DETAILS_NOTICE}</p>}
      {r && !state.loading && r.unresolved.map((u, n) => unresolvedText(u) && (
        <div key={n} className="notice" role="status">
          <p>{unresolvedText(u)}</p>
          {unresolvedChoices(u).length > 0 && <div className="actions">{unresolvedChoices(u).map(c => <button type="button" key={c.value} className="btn small" onClick={() => choose(u, c.value)}>{c.label}</button>)}</div>}
        </div>
      ))}
      {/* s1480 (Mockup v2 G4): one result band: the statement (and the match count under it), Sort and Cards/List together */}
      {r && !state.loading && (r.statement || r.sorts.length > 0 || exact.length > 0 || near.length > 0) && (
        <div className="statement-row result-band">
          <div className="rb-text">
            {r.statement && <p className="statement">{r.statement}</p>}
            {exact.length > 0 && <p className={`count${r.statement ? ' sub' : ''}`}><strong>{exact.length.toLocaleString('en-AU')}</strong>{r.exactTotal > exact.length ? ` of ${r.exactTotal.toLocaleString('en-AU')}` : ''} {exact.length === 1 ? 'course matches' : 'courses match'} every filter{r.version === 'v1' || r.ranking === 'meaning' ? ', ranked by meaning' : ''}</p>}
          </div>
          <div className="rb-controls">
            {r.sorts.length > 0 && (
              <label className="sort">Sort <select aria-label="Sort" value={sort || r.sort || r.sorts[0].code} onChange={e => chooseSort(e.target.value)}>
                {r.sorts.map(o => <option key={o.code} value={o.code}>{o.label}</option>)}
              </select></label>
            )}
            {(exact.length > 0 || near.length > 0) && <ViewToggle value={view} onChange={setView} />}
          </div>
        </div>
      )}
      {ready && state.unavailable && (
        <div className="notice" role="status">
          <strong>Course search is not switched on yet.</strong>
          <p>The search function is still being finished by the platform team, so nothing has been searched. Your words are kept{q ? <>: “{q}”</> : ''}. You can browse <a href="#/providers">Universities &amp; Providers</a> and <a href="#/scholarships">Scholarships</a> in the meantime.</p>
        </div>
      )}
      {ready && state.error && !state.unavailable && <div className="notice bad" role="alert">{state.error}</div>}
      {saved.message && <div className="notice bad" role="alert">{saved.message} <button type="button" className="link-inline" onClick={saved.clearMessage}>Dismiss</button></div>}
      {canSave && basket.count() > 0 && <div className="notice" role="status"><strong>{basket.count()} {basket.count() === 1 ? 'course' : 'courses'} picked for a proposal.</strong> <a href="#/proposals/new">Start the proposal</a></div>}

      {d && !state.loading && (
        <>
          {exact.length === 0 && (
            <div className="relax" role="region" aria-label="No exact matches">
              <h2>0 courses match every filter</h2>
              <p>{d.relax_text || 'Nothing matches all of the filters above. Here is what you can change, and what each change would show.'}</p>
              {relaxations.length > 0 && <div className="actions">{relaxations.map((r, n) => <button type="button" key={`${r.key}-${r.to}`} className={n === 0 ? 'btn primary' : 'btn'} onClick={() => applyRelax(r)}>{r.label}{Number.isFinite(Number(r.would_return)) ? ` · shows ${r.would_return} ${Number(r.would_return) === 1 ? 'course' : 'courses'}` : ''}</button>)}</div>}
              {relaxations.some(r => r.note) && <p className="small">{relaxations.find(r => r.note).note} Nothing changes until you choose.</p>}
            </div>
          )}
          {r.exactTotal > exact.length && exact.length > 0 && !canShowMore(r, exact.length) && <p className="muted small">Showing the best {exact.length}. Add a filter to narrow the rest.</p>}
          <Results items={exact} view={view} onOpen={setOpenCourse} openId={openCourse?.course_id} saveFor={saveFor} />
          {canShowMore(r, exact.length) && (
            <div className="actions"><button type="button" className="btn" disabled={more.busy} onClick={showMore}>{more.busy ? 'Loading…' : `Show more (${exact.length} of ${r.exactTotal.toLocaleString('en-AU')} shown)`}</button>{more.error && <span role="alert"> {more.error}</span>}</div>
          )}
          {near.length > 0 && (
            // s1474 (D-PUX-6): alternatives are always labelled, kept apart from exact matches and collapsed unless the setting says otherwise;
            // each says which of the person's filters it misses
            <details className="altbox" open={r.alternativesOpen}>
              <summary><span className="count">Not exact matches: <strong>{r.alternativesTotal}</strong> {r.alternativesTotal === 1 ? 'course misses' : 'courses miss'} one of your filters</span> <span className="btn small"><span className="when-closed">Show</span><span className="when-open">Hide</span></span></summary>
              {groupAlternatives(near, r.groups).map(g => (
                <div key={g.key || 'rest'} className="alt-group">
                  {g.label && <h3>{g.label}{g.count !== null ? ` (${g.count})` : ''}</h3>}
                  <Results items={g.items} view={view} near onOpen={setOpenCourse} openId={openCourse?.course_id} saveFor={saveFor} />
                </div>
              ))}
            </details>
          )}
          {exact.length === 0 && near.length === 0 && relaxations.length === 0 && <div className="empty"><strong>No courses found.</strong><p className="muted">Try fewer words, or remove a filter above.</p></div>}
        </>
      )}
      <DetailDrawer course={openCourse} onClose={() => setOpenCourse(null)} />
    </div>
  )
}
