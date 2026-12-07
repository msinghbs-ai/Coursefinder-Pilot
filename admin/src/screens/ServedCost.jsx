import React, { useState } from 'react'
import { Empty, ReadProblem, Stat } from '../components/ui.jsx'
import { useRpc } from '../lib/api.js'
import { num, when } from '../lib/format.js'

// Home › Served, cost and accuracy (s1782; COORD-20261207-313 U-5 and U-6). Read live from public.admin_served_and_cost_v1:
// admitted rows that are not served on the website, by university; cost per admitted row over the cost window, by university; and the accuracy
// audit, which says "not measured" until an independent re-read sample exists. Nothing here is typed in; every figure comes from the read.

function usd(value) {
  return value === null || value === undefined ? '—' : `US$${Number(value).toLocaleString('en-AU', { minimumFractionDigits: 2, maximumFractionDigits: 4 })}`
}

function words(value) {
  const label = String(value ?? '').replace(/[_-]+/g, ' ').trim()
  return label ? label[0].toUpperCase() + label.slice(1) : '—'
}

function Table({ columns, rows, empty }) {
  if (!rows?.length) return <Empty>{empty}</Empty>
  return <div className="table-wrap"><table className="grid compact">
    <thead><tr>{columns.map(([label]) => <th key={label} scope="col">{label}</th>)}</tr></thead>
    <tbody>{rows.map((row, index) => <tr key={row.provider_id ?? `row-${index}`}>
      {columns.map(([label, read]) => <td key={label} data-label={label}>{read(row)}</td>)}</tr>)}</tbody>
  </table></div>
}

export function ServedCost({ name }) {
  const [page, setPage] = useState(1)
  const read = useRpc(name, { p_page: page })
  const d = read.data
  const served = d?.served
  const cost = d?.cost
  const notServed = served?.universities?.filter(row => row.admitted > row.showing) ?? []
  const pages = cost ? Math.max(1, Math.ceil((cost.totals?.universities ?? 0) / (cost.page_size || 1))) : 1
  return <section className="stack" data-served-cost>
    <ReadProblem error={read.error} onRetry={read.reload}/>
    {d && <>
      <section className="card stack">
        <h2>Admitted but not served</h2>
        <div className="stats">
          <Stat label="Admitted rows" value={num(served.totals.admitted)} note={`${num(served.totals.universities)} universities`}/>
          <Stat label="Showing on the website" value={num(served.totals.showing)}/>
          <Stat label="Not served" value={num(served.totals.admitted - served.totals.showing)}
            note={`${num(served.totals.not_published)} not published · ${num(served.totals.not_found)} not found · ${num(served.totals.not_checked)} not checked`}/>
        </div>
        <p className="muted small">Rows admitted through the governed writer, as the write validator last saw them on the website. Publishing a university stays the Platform Admin's switch.</p>
        <Table empty="Every admitted row is showing on the website." rows={notServed} columns={[
          ['University', row => row.provider],
          ['Admitted', row => num(row.admitted)],
          ['Not published', row => num(row.not_published)],
          ['Not found', row => num(row.not_found)],
          ['Not checked', row => num(row.not_checked)],
          ['Fields not served', row => (row.fields ?? []).filter(field => field.not_served > 0).map(field => `${words(field.field)} ${num(field.not_served)}`).join(', ') || '—'],
        ]}/>
      </section>
      <section className="card stack">
        <h2>Cost per admitted row</h2>
        <div className="stats">
          <Stat label={`Last ${num(cost.window_days)} days`} value={usd(cost.totals.usd_per_row)} note="per admitted row"/>
          <Stat label="Firecrawl" value={usd(cost.totals.firecrawl_usd)} note={`${num(cost.totals.credits)} credits at ${usd(cost.usd_per_credit)} each`}/>
          <Stat label="AI" value={usd(cost.totals.ai_usd)} note="whole platform; not split by university"/>
          <Stat label="Rows admitted" value={num(cost.totals.rows_admitted)} note={`${num(cost.totals.rows_tier1_only)} at universities that spent no credits (Tier 1)`}/>
        </div>
        <p className="notice" role="status">{num(cost.totals.credits_without_rows)} credits went to {num(cost.totals.universities_spending_without_rows)} universities
          and providers that admitted no row in these {num(cost.window_days)} days.</p>
        <Table empty="No credits spent and no rows admitted in this window." rows={cost.universities} columns={[
          ['University', row => row.provider],
          ['Tier', row => row.tier === 'tier1' ? 'Tier 1 ($0)' : 'Tier 2 (paid)'],
          ['Credits', row => num(row.credits)],
          ['Firecrawl', row => usd(row.firecrawl_usd)],
          ['Rows admitted', row => num(row.rows)],
          ['Per row', row => row.usd_per_row === null ? 'No row admitted' : usd(row.usd_per_row)],
        ]}/>
        {pages > 1 && <div className="button-row">
          <button type="button" className="btn" disabled={page <= 1 || read.loading} onClick={() => setPage(value => value - 1)}>Previous</button>
          <span className="small">Page {num(page)} of {num(pages)} · {num(cost.totals.universities)} universities and providers, most credits first</span>
          <button type="button" className="btn" disabled={page >= pages || read.loading} onClick={() => setPage(value => value + 1)}>Next</button>
        </div>}
      </section>
      <section className="card stack">
        <h2>Accuracy audit</h2>
        <p>{d.accuracy?.measured ? '' : `Not measured yet. ${d.accuracy?.reason ?? ''}`}</p>
      </section>
      <p className="muted small">Read {when(d.observed_at)} (Sydney time).</p>
    </>}
  </section>
}
