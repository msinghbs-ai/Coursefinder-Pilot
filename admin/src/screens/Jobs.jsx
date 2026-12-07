import React, { useMemo, useState } from 'react'
import { useRpc } from '../lib/api.js'
import { ScreenHead, ReadProblem, Empty, Badge, Stat } from '../components/ui.jsx'
import { when, ago, num, usd, duration } from '../lib/format.js'
import { parseLabel, tagChat, chatName, progress } from '../lib/jobView.js'

// Screen 3 (v7.2 flow page): Jobs, burst and spend. Read-only. Contract C3 public.admin_jobs_overview_v1: the reader container jobs
// (pipeline.ondemand_job_status, the rows svc_ondemand_jobs_v1 returns to the service), with each job's chat label, pauses and cost,
// container spend and Firecrawl use. No control here: submitting and stopping jobs stay with the chats and S1 (P11).

const STATE_TONE = { running: 'info', queued: 'neutral', submitted: 'neutral', done: 'good', finished: 'good', failed: 'bad', refused: 'bad', cancelled: 'muted', paused: 'warn' }

export default function Jobs({ screen }) {
  const r = useRpc('admin_jobs_overview_v1', { p_args: {} })
  const [chat, setChat] = useState('')
  const jobs = useMemo(() => (Array.isArray(r.data?.jobs) ? r.data.jobs : []).map(j => {
    const p = parseLabel(j.reader_version)
    return { ...j, chat: (j.chat_tag || p.chat || tagChat(j.pilot_tag) || '').toLowerCase(), route: j.route || p.route, build: j.build || p.build, purpose: j.purpose || p.purpose || j.pilot_tag || '' }
  }), [r.data])
  const chats = useMemo(() => [...new Set(jobs.map(j => j.chat))].sort(), [jobs])
  const shown = chat ? jobs.filter(j => j.chat === chat) : jobs
  const running = jobs.filter(j => j.state === 'running')
  const spend = r.data?.spend || {}
  const slots = r.data?.slots || {}
  const fc = r.data?.firecrawl || null

  return (
    <section className="stack" data-screen-body="jobs">
      <ScreenHead title={screen.title} summary={screen.summary} ms={r.data ? r.ms : null} loading={r.loading} onReload={r.reload} />
      <ReadProblem error={r.error} contract="C3" onRetry={r.reload} />
      {r.data && (
        <>
          <div className="stats">
            <Stat label="Running now" value={`${num(running.length)}${slots.limit_at_once ? ` of ${num(slots.limit_at_once)}` : ''}`} note="container jobs at once" />
            <Stat label="Container spend today" value={usd(spend.today_usd)} note={spend.daily_alert_usd ? `alert at ${usd(spend.daily_alert_usd)}` : null} />
            <Stat label="Last 7 days" value={usd(spend.last_7d_usd)} />
            {fc && <Stat label="Firecrawl this month" value={`${num(fc.credits_used)}${fc.plan_credits ? ` of ${num(fc.plan_credits)}` : ''}`} note={fc.refresh_on ? `refreshes ${fc.refresh_on}` : null} />}
          </div>

          {Array.isArray(spend.by_chat) && spend.by_chat.length > 0 && (
            <div className="card">
              <h3>By chat</h3>
              <div className="table-wrap"><table className="grid compact"><thead><tr><th>Chat</th><th>Jobs</th><th>Items</th><th>Container US$</th><th>Firecrawl credits</th></tr></thead>
                <tbody>{spend.by_chat.map(c => <tr key={c.chat_tag || 'none'}><td data-label="Chat">{chatName(c.chat_tag)}</td><td data-label="Jobs">{num(c.jobs)}</td><td data-label="Items">{num(c.items)}</td><td data-label="Container US$">{usd(c.usd)}</td><td data-label="Firecrawl credits">{num(c.firecrawl_credits)}</td></tr>)}</tbody></table></div>
            </div>
          )}

          <div className="toolbar">
            <label>Chat<select value={chat} onChange={e => setChat(e.target.value)}>
              <option value="">All chats</option>{chats.map(c => <option key={c || 'none'} value={c}>{chatName(c)}</option>)}</select></label>
            <span className="muted small grow-right">As at {when(r.data.generated_at)}</span>
          </div>

          {shown.length === 0 ? <Empty>No jobs.</Empty> : (
            <div className="table-wrap">
              <table className="grid" data-table="jobs">
                <thead><tr><th>Job</th><th>Chat and purpose</th><th>Route and build</th><th>State</th><th>Progress</th><th>Pauses</th><th>Time</th><th>Cost</th></tr></thead>
                <tbody>
                  {shown.map(j => {
                    const p = progress(j)
                    const stale = j.state === 'running' && j.heartbeat_stale === true // the server decides staleness from its own setting (G2)
                    return (
                      <tr key={j.job_id}>
                        <td data-label="Job" className="mono">{String(j.job_id).slice(0, 8)}<div className="muted small">{when(j.submitted_at)}</div></td>
                        <td data-label="Chat and purpose"><strong>{chatName(j.chat)}</strong>{j.purpose && <div className="muted small">{j.purpose}</div>}{j.reason && <div className="muted small clamp">{j.reason}</div>}</td>
                        <td data-label="Route and build">{j.route || '—'}<div className="muted small mono">{j.build ? String(j.build).slice(0, 12) : '—'}</div></td>
                        <td data-label="State"><Badge tone={STATE_TONE[j.state] || 'neutral'}>{j.state || '—'}</Badge>{j.refused && <div className="small tone-bad">{j.refused}</div>}
                          {j.state === 'running' && <div className={`small ${stale ? 'tone-warn' : 'muted'}`}>heartbeat {ago(j.heartbeat_at)}</div>}</td>
                        <td data-label="Progress">
                          <div className="bar" role="progressbar" aria-valuemin={0} aria-valuemax={p.total} aria-valuenow={p.done + p.failed}><span style={{ width: `${Math.round(p.share * 100)}%` }} /></div>
                          <div className="small">{num(p.done)} of {num(p.total)}{p.failed ? <span className="tone-bad"> · {num(p.failed)} failed</span> : null}{j.items_running ? ` · ${num(j.items_running)} running` : ''}</div>
                        </td>
                        <td data-label="Pauses">{j.gaps_over_60s === undefined || j.gaps_over_60s === null ? '—' : <>{num(j.gaps_over_60s)} over 60 s{j.longest_gap_s ? <div className="muted small">longest {num(j.longest_gap_s)} s</div> : null}</>}</td>
                        <td data-label="Time">{duration(j.wall_ms)}{j.finished_at && <div className="muted small">ended {when(j.finished_at)}</div>}</td>
                        <td data-label="Cost">{usd(j.actual_usd ?? j.estimated_usd)}{j.actual_usd === undefined || j.actual_usd === null ? <div className="muted small">estimate</div> : null}</td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}

          {fc && Array.isArray(fc.by_purpose) && fc.by_purpose.length > 0 && (
            <div className="card">
              <h3>Firecrawl by purpose this month</h3>
              <ul className="history">{fc.by_purpose.map(x => <li key={x.purpose}><strong>{x.purpose}</strong>: {num(x.credits)} credits{x.calls ? `, ${num(x.calls)} calls` : ''}</li>)}</ul>
            </div>
          )}
        </>
      )}
      <OnDemandRequests/>
    </section>
  )
}

// s1795 (on-demand flow 6.5): the Platform Admin's on-demand requests (Run now), with each run's stage and the result once it has settled
function OnDemandRequests() {
  const r = useRpc('admin_ondemand_requests_v1', {})
  const requests = Array.isArray(r.data?.requests) ? r.data.requests : null
  return (
    <section className="card stack" aria-labelledby="ondemand-requests" data-ondemand-requests>
      <h3 id="ondemand-requests">On-demand runs</h3>
      <ReadProblem error={r.error} onRetry={r.reload}/>
      {requests && (requests.length === 0
        ? <Empty>No on-demand runs yet. Run now is on University funnel and Maintenance &amp; freshness.</Empty>
        : <div className="table-wrap"><table className="grid compact" aria-label="On-demand runs">
            <thead><tr><th>Asked</th><th>Universities</th><th>Steps</th><th>State</th><th>Runs</th><th>Admitted</th><th>Held</th><th>Notes closed</th><th>Container</th></tr></thead>
            <tbody>{requests.map(q => <tr key={q.request}>
              <td>{when(q.requested_at)}</td>
              <td>{(q.universities || []).map(u => u.name).join(', ')}</td>
              <td>{(q.steps || []).join(', ')}</td>
              <td><Badge tone={q.state === 'closed' ? 'good' : 'info'}>{q.state === 'closed' ? 'Finished' : 'Running'}</Badge></td>
              <td>{(q.runs || []).map(run => `${run.state}${run.stage ? ` · ${run.stage}` : ''}`).join('; ') || '—'}</td>
              <td>{q.result ? num(q.result.admitted?.cycle_rows) : '—'}</td>
              <td>{q.result ? num(q.result.held?.cycle_rows) : '—'}</td>
              <td>{q.result ? num(q.result.notes?.closed) : '—'}</td>
              <td>{q.result ? `${num(q.result.cost?.container_items)} items · ${num(q.result.cost?.container_minutes)} min` : '—'}</td>
            </tr>)}</tbody>
          </table></div>)}
    </section>
  )
}
