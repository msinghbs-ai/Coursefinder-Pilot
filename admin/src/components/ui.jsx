import React from 'react'

// The 1.5 s target is a design rule of this lane (D38 rule 2), shown beside each screen's load time so a release check can read it off the page.
export const LOAD_TARGET_MS = 1500 // fixed: the lane's design target, shown for checking; it limits nothing

export function LoadTime({ ms, loading }) {
  if (loading) return <span className="load-time" data-load-ms="">Loading…</span>
  if (ms === null || ms === undefined) return null
  const slow = ms > LOAD_TARGET_MS
  return <span className={`load-time ${slow ? 'slow' : 'ok'}`} data-load-ms={ms} title={`Target under ${LOAD_TARGET_MS / 1000} s`}>Data in {(ms / 1000).toFixed(2)} s</span>
}

export function ScreenHead({ title, summary, ms, loading, onReload, children }) {
  return (
    <header className="screen-head">
      <div className="screen-title">
        <h1>{title}</h1>
        {summary && <p className="muted">{summary}</p>}
      </div>
      <div className="screen-tools">
        {children}
        <LoadTime ms={ms} loading={loading} />
        {onReload && <button className="btn small-btn" onClick={onReload} disabled={loading}>Refresh</button>}
      </div>
    </header>
  )
}

// What a screen shows when its read fails. A screen built ahead of its backend says so plainly (kind 'missing').
export function ReadProblem({ error, contract, onRetry }) {
  if (!error) return null
  if (error.kind === 'missing') {
    return (
      <div className="notice" role="status" data-backend-missing>
        <strong>Not switched on yet.</strong> This screen is built; its data read{contract ? ` (contract ${contract})` : ''} is waiting for S1-Build to release it.
      </div>
    )
  }
  return (
    <div className="notice bad" role="alert">
      {error.message} {onRetry && <button className="link inline" onClick={onRetry}>Try again</button>}
    </div>
  )
}

export function Empty({ children }) { return <p className="muted empty">{children}</p> }

export function Badge({ tone = 'neutral', children, title }) { return <span className={`badge ${tone}`} title={title}>{children}</span> }

export function Stat({ label, value, note }) {
  return <div className="stat"><span className="stat-label">{label}</span><strong className="stat-value">{value}</strong>{note && <span className="stat-note">{note}</span>}</div>
}
