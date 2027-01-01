import React, { useState } from 'react'
import { useMyReports } from '../lib/reports.js'
import { ReportItem } from '../components/ReportValue.jsx'
import { LoadState, PageHead } from '../components/ui.jsx'

const PAGE = 20  // fixed: rows of one screen page

// Portal-ReportMissingValue: every report the person has sent, newest first, with what the data team did about each. Paged on the server.
export default function Reports() {
  const [offset, setOffset] = useState(0)
  const m = useMyReports({ limit: PAGE, offset })
  return (
    <div className="stack-lg" data-my-reports>
      <PageHead title="My reports" sub="Missing or wrong values you have reported, and what the data team did about each." />
      <LoadState loading={m.loading && !m.items.length} error={m.error} onRetry={m.reload} what="your reports" />
      {!m.loading && !m.error && m.total === 0 && offset === 0 && <div className="empty"><strong>No reports yet</strong><p className="muted">Open the details of a course and choose Report a missing or wrong value.</p><a className="btn" href="#/courses">Find a course</a></div>}
      {m.items.length > 0 && <ul className="report-list">{m.items.map(r => <ReportItem key={r.id} r={r} categories={m.categories} showCourse />)}</ul>}
      {(offset > 0 || m.total > offset + PAGE) && (
        <div className="actions">
          <button type="button" className="btn" disabled={m.loading || offset === 0} onClick={() => setOffset(Math.max(0, offset - PAGE))}>Newer</button>
          <button type="button" className="btn" disabled={m.loading || m.total <= offset + PAGE} onClick={() => setOffset(offset + PAGE)}>Older</button>
        </div>
      )}
    </div>
  )
}
