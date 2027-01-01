import React from 'react'
import {cx} from './styles.js'
import {GapNumber} from './courseList.jsx'
import {fields, num, rate, sum, when} from './coverage.js'
import {REASONS, notRecorded, whyFor} from './reasons.js'

// UI-CompletenessReasons (release 474): the four totals above the provider table, and the seven-field table in a provider's details.
function Unread({why, retry, refresh}) {
  if (why.state === 'moved') return <p className={cx('why-note')} role="status">Values changed while the reasons were being read, so they no longer match the missing totals.{refresh && <button type="button" className={cx('text-btn')} onClick={refresh}>Refresh</button>}</p>
  if (why.state === 'denied') return <p className={cx('why-note')} role="alert">Your session does not have access to the reasons.</p>
  if (why.state === 'failed') return <p className={cx('why-note')} role="alert">The reasons could not be read. The missing totals are not affected.{retry && <button type="button" className={cx('text-btn')} onClick={retry}>Try again</button>}</p>
  return <p className={cx('why-note')} role="status">Reading the reasons…</p>
}

export function WhyStrip({why, totals, headers, reason, setReason, retry, refresh}) {
  if (!totals) return <div className={cx('why')} data-why-missing={why.state}><Unread why={why} retry={retry} refresh={refresh}/></div>
  const all = sum(totals.missing), chosen = REASONS.find(x => x.key === reason)
  const again = sum(totals.not_published_check_again), againBy = headers.map((h, i) => [h, totals.not_published_check_again[i]]).filter(x => x[1] > 0).sort((a, b) => b[1] - a[1]), stored = sum(totals.not_fetched_page_stored), waiting = sum(totals.not_fetched)
  const silent = headers.filter((_, i) => !why.reasons.recorded[i])
  return <div className={cx('why')} data-why-missing="ready">
    <div className={cx('why-cards')} role="group" aria-label="Reason">{REASONS.map(x => <button type="button" key={x.key} aria-pressed={x.key === reason} onClick={() => setReason(x.key)}>
      <span>{x.label}</span><strong>{num(sum(totals[x.key]))}</strong><small>{rate(sum(totals[x.key]), all)} of {num(all)} missing values</small>
      {x.key === 'not_fetched' && stored > 0 && <small data-why-beside>{num(stored)} with a page stored</small>}{x.key === 'not_published' && again > 0 && <small data-why-beside>{num(again)} to check again</small>}</button>)}</div>
    <p className={cx('why-note')}><b>{chosen.label}.</b> {chosen.meaning}
      {reason === 'not_published' && totals.oldest && <> Oldest check: {when(totals.oldest)}.</>}
      {reason === 'not_published' && again > 0 && <> <b>{num(again)}</b> to check again, because a newer copy of the page is stored: {againBy.map(([h, n]) => h + ' ' + num(n)).join(', ')}.</>}
      {reason === 'not_published' && silent.length > 0 && <> Not recorded yet for {silent.join(', ')}: their missing values are under Not found yet.</>}
      {reason === 'not_fetched' && <> <b>{num(waiting - stored)}</b> have no page stored; <b>{num(stored)}</b> have a page stored and no value proven from it.</>}</p>
  </div>
}

export function WhyTable({why, row, open}) {
  const w = why.state === 'ready' ? whyFor(why.reasons, row) : null
  if (!w) return <Unread why={why}/>
  return <><div className={cx('detail-table')} data-why-table><table className={cx('why-table')}><thead><tr><th>Field</th><th>Missing</th>{REASONS.map(x => <th key={x.key}>{x.label}</th>)}</tr></thead>
    <tbody>{fields.map((f, i) => <tr key={f}><th>{f}</th><td><GapNumber n={w.missing[i]} open={open && (() => open(i, 'missing'))}/></td>{REASONS.map(x => <td key={x.key}>{notRecorded(why.reasons, x.key, i) ? <span title="Not recorded for this field">—</span> : <GapNumber n={w[x.key][i]} open={open && (() => open(i, 'missing', x.key))}/>}
      {x.key === 'not_published' && w.not_published_check_again[i] > 0 && <small>check again: {num(w.not_published_check_again[i])}</small>}
      {x.key === 'not_fetched' && w.not_fetched[i] > 0 && <small>page stored: {num(w.not_fetched_page_stored[i])}</small>}</td>)}</tr>)}</tbody></table></div>
    <p className={cx('meta')}>The four reasons add up to Missing. A dash means the platform does not record that reason for the field yet. Counted {when(why.reasons.measured_at)}.</p></>
}
