import React, { useMemo, useState } from 'react'
import { useRpc } from '../lib/api.js'
import { ScreenHead, ReadProblem, Empty, Badge, Stat } from '../components/ui.jsx'
import { num } from '../lib/format.js'
import { groupBranches, filterBranches, branchAddress, KIND_LABEL } from '../lib/branchesView.js'

// Portal › Branches & teams (design v1.1 B08), read-only first. Live read: public.portal_branches_v1 (s1523, s1526; 15 to 45 ms), the active
// branches with address and phones. Adding, editing, archiving and membership wait on contract C10 (admin_portal_branches_v1).
export default function Branches({ screen }) {
  const r = useRpc('portal_branches_v1', { p_args: {} })
  const [q, setQ] = useState('')
  const all = Array.isArray(r.data?.branches) ? r.data.branches : []
  const groups = useMemo(() => groupBranches(filterBranches(all, q)), [all, q])
  const countries = new Set(all.map(b => b.country_code)).size

  return (
    <section className="stack" data-screen-body="branches">
      <ScreenHead title={screen.title} summary={screen.summary} ms={r.data ? r.ms : null} loading={r.loading} onReload={r.reload} />
      <ReadProblem error={r.error} onRetry={r.reload} />
      {r.data && (
        <>
          <div className="stats">
            <Stat label="Active branches" value={num(all.length)} />
            <Stat label="Countries" value={num(countries)} />
            <Stat label="Head offices" value={num(all.filter(b => b.head_office).length)} />
          </div>
          <p className="notice">Read only for now. Adding, editing and archiving branches, and who belongs to each, come with contract C10.</p>
          <div className="toolbar">
            <label className="grow"><span className="sr">Find a branch</span>
              <input type="search" placeholder="Find by name, city or code" value={q} onChange={e => setQ(e.target.value)} /></label>
          </div>
          {groups.length === 0 ? <Empty>No branch matches.</Empty> : groups.map(g => (
            <div className="card" key={g.country_code} data-country={g.country_code}>
              <h3>{g.country_name} <span className="muted small">· {g.items.length}</span></h3>
              <div className="table-wrap">
                <table className="grid compact" data-table="branches">
                  <thead><tr><th>Branch</th><th>Kind</th><th>Address</th><th>Phone</th></tr></thead>
                  <tbody>{g.items.map(b => (
                    <tr key={b.id}>
                      <td data-label="Branch" className="wrap"><strong>{b.name}</strong>{b.head_office && <Badge tone="info">Head office</Badge>}<div className="muted small">{b.code}</div></td>
                      <td data-label="Kind">{KIND_LABEL[b.kind] || b.kind || '—'}</td>
                      <td data-label="Address" className="wrap">{branchAddress(b) || '—'}</td>
                      <td data-label="Phone">{[b.phone, b.mobile].filter(Boolean).join(' · ') || '—'}</td>
                    </tr>))}</tbody>
                </table>
              </div>
            </div>
          ))}
        </>
      )}
    </section>
  )
}
