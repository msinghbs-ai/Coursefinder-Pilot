import React, { useState } from 'react'
import { useRpc } from '../lib/api.js'
import { ScreenHead, ReadProblem, Empty, Badge } from '../components/ui.jsx'
import { num } from '../lib/format.js'
import { pilotHref } from '../lib/pilotAdmin.js'

// CF-247 s1948 step 2 (UI-AdminCatalogueOperationsParity): native Catalogue lists on contract C6 (public.admin_catalogue_v1), which calls the
// same page and detail reads as the current Admin. Search, paging and a read-only detail. Filters, layouts and edits not yet built here stay in
// the current Admin, linked from the screen, so nothing is lost while this screen is partial. It reads only. The columns are the current
// Admin's default columns (src/catalogue-columns.js), by the same keys.
const KINDS = {
  courses: { list: 'courses_page', detail: 'course_detail', sort: 'course', find: 'Find by course, provider, CRICOS or course code',
    cols: [['canonical_title', 'Course'], ['course_code', 'Course code / CRICOS'], ['provider_name', 'Provider'], ['level_name', 'Study level'], ['intl_fee_amount', 'International fee'], ['last_admitted_at', 'Last data admitted']] },
  providers: { list: 'providers_page', detail: 'provider_detail', sort: 'provider', find: 'Find by provider name, CRICOS code or location',
    cols: [['canonical_name', 'Provider'], ['country_code', 'Country'], ['provider_type_name', 'Type'], ['subdivision_name', 'State / Region'], ['course_count', 'Courses'], ['lifecycle_status', 'Lifecycle']] },
  scholarships: { list: 'scholarships_page', detail: 'scholarship_detail', sort: 'scholarship', find: 'Find by scholarship or provider',
    cols: [['name', 'Scholarship'], ['provider_name', 'Provider'], ['value_label', 'Value'], ['status', 'Status']] },
}
const PAGE = 25  // fixed: rows asked for on one page of the list; the server's own page limit still applies
const rowsOf = d => (Array.isArray(d) ? d : d?.items ?? d?.rows ?? d?.data ?? [])
const show = v => (v == null || v === '' ? '—' : typeof v === 'object' ? JSON.stringify(v) : String(v))
const pick = (row, key) => row?.[key]

export default function Catalogue({ screen }) {
  const k = KINDS[screen.id]
  const [q, setQ] = useState('')
  const [query, setQuery] = useState('')
  const [offset, setOffset] = useState(0)
  const [openId, setOpenId] = useState(null)
  const list = useRpc('admin_catalogue_v1', { p_kind: k.list, p_args: { limit: PAGE, offset, query: query || null, sort: k.sort, direction: 'asc' } })
  const detail = useRpc('admin_catalogue_v1', { p_kind: k.detail, p_args: { id: openId } }, Boolean(openId))
  const rows = rowsOf(list.data)
  const total = Number(list.data?.total ?? rows.length)
  const pilot = pilotHref(screen.id)
  const search = e => { e.preventDefault(); setQuery(q.trim()); setOffset(0); setOpenId(null) }

  return (
    <section className="stack" data-screen-body={screen.id} data-catalogue={screen.id}>
      <ScreenHead title={screen.title} summary={screen.summary} ms={list.data ? list.ms : null} loading={list.loading} onReload={list.reload} />
      <div className="card" data-parity="partial">
        <p className="small"><Badge tone="info">Native, partial</Badge> Search, paging and details are here. Filters, layouts and edits are still in the current Admin
          {pilot && <> (<a href={pilot} target="_blank" rel="noopener noreferrer" data-interim-link={screen.id}>open {screen.title} there</a>)</>}.</p>
      </div>
      <form className="toolbar" onSubmit={search} role="search">
        <label className="grow"><span className="sr">Find</span>
          <input type="search" placeholder={k.find} value={q} onChange={e => setQ(e.target.value)} data-catalogue-find /></label>
        <button type="submit" className="btn">Search</button>
      </form>
      <ReadProblem error={list.error} contract="C6" onRetry={list.reload} />
      {list.data && (
        <>
          <p className="muted small" data-catalogue-total>{num(total)} found; showing {rows.length ? offset + 1 : 0} to {offset + rows.length}.</p>
          {!rows.length ? <Empty>Nothing matches.</Empty> : (
            <div className="table-wrap"><table className="table" data-catalogue-list>
              <thead><tr>{k.cols.map(([key, label]) => <th key={key}>{label}</th>)}</tr></thead>
              <tbody>{rows.map(r => (
                <tr key={r.id} data-row={r.id} className={r.id === openId ? 'selected' : undefined}>
                  {k.cols.map(([key], i) => <td key={key}>{i === 0
                    ? <button type="button" className="linkish" onClick={() => setOpenId(r.id === openId ? null : r.id)} aria-expanded={r.id === openId}>{show(pick(r, key))}</button>
                    : show(pick(r, key))}</td>)}
                </tr>))}</tbody>
            </table></div>
          )}
          <div className="toolbar">
            <button type="button" className="btn" disabled={list.loading || offset === 0} onClick={() => { setOffset(Math.max(0, offset - PAGE)); setOpenId(null) }}>Previous</button>
            <button type="button" className="btn" disabled={list.loading || offset + rows.length >= total} onClick={() => { setOffset(offset + PAGE); setOpenId(null) }}>Next</button>
          </div>
        </>
      )}
      {openId && (
        <div className="card stack" data-catalogue-detail={openId}>
          <ReadProblem error={detail.error} contract="C6" onRetry={detail.reload} />
          {detail.loading && <p className="muted">Loading the details…</p>}
          {detail.data && (
            <dl className="kv">{Object.entries(detail.data).filter(([, v]) => v == null || typeof v !== 'object').slice(0, 40).map(([key, v]) => (
              <React.Fragment key={key}><dt>{key.replace(/_/g, ' ')}</dt><dd>{show(v)}</dd></React.Fragment>))}</dl>
          )}
        </div>
      )}
    </section>
  )
}
