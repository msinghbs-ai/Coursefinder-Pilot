import React from 'react'
import { SCREENS } from '../lib/screens.js'
import { canSee } from '../lib/access.js'
import { ScreenHead, Badge } from '../components/ui.jsx'

// v7.2 PR-D D5 (Platform Admin 9 Dec 2026 17:45; Rule 0 item 2): one home for configuration. Everything about a university, a course or a
// field is a row in the database, changed here, never in code. This page lists the screens of the Configuration section from the screen
// register (lib/screens.js), each with what it holds and whether it is live; a screen goes live only when its read is live.
const STATE = { built: ['good', 'Live'], ready: ['info', 'Next to build'], contract: ['warn', 'Waiting for its read'], planned: ['muted', 'Planned'] }

export default function Configuration({ screen, access }) {
  const homes = SCREENS.filter(s => s.section === screen.section && s.id !== screen.id)
  return (
    <section className="stack" data-screen-body="configuration">
      <ScreenHead title={screen.title} summary={screen.summary} />
      <div className="card">
        <p>Universities, courses and fields are configured here, as rows in the database: adapters and their mappings, reader rules, sources and their editions, jobs and the university workflow. A change applies at the engine's next run, with a reason recorded against your account. Code changes only for screens and the general engine.</p>
      </div>
      <ul className="config-homes" data-config-homes>
        {homes.map(s => {
          const [tone, word] = STATE[s.state] || STATE.planned
          const open = canSee(access, s.minRank)
          return (
            <li key={s.id} className="card" data-config-home={s.id}>
              <h3>{open ? <a href={`#${s.path}`}>{s.label}</a> : s.label} <Badge tone={tone}>{word}</Badge></h3>
              <p className="muted">{s.summary}</p>
              {s.state !== 'built' && s.from && s.from !== '—' && <p className="muted small">Until it is live: {s.from} in the current Admin.</p>}
              {!open && <p className="muted small">Opens for a higher role than yours.</p>}
            </li>
          )
        })}
      </ul>
    </section>
  )
}
