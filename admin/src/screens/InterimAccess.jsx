import React from 'react'
import { ScreenHead, Badge } from '../components/ui.jsx'
import { PILOT_ROUTES, pilotHref } from '../lib/pilotAdmin.js'

// CF-247 s1948 UI-AdminCatalogueOperationsParity: a destination registered here whose own screen is not built yet. The Shell renders this only
// for a person whose role may open the destination. It offers one plain link to the matching screen of the current Admin, which checks the role
// again on its own server, and nothing else: no data is read here and no control is shown. A destination with no matching screen anywhere says so.
export default function InterimAccess({ screen }) {
  const p = PILOT_ROUTES[screen.id]
  const href = pilotHref(screen.id)
  return (
    <section className="stack" data-screen-body={screen.id} data-interim-access={screen.id}>
      <ScreenHead title={screen.title} summary={screen.summary} />
      <div className="card stack" data-parity="interim">
        <p><Badge tone="warn">Interim access</Badge> <Badge tone="muted">Not built here yet</Badge></p>
        {href ? (
          <>
            <p>This screen is not built in the new Admin yet. Its work is done in the current Admin, which stays in use alongside this one.</p>
            <p>
              <a className="btn primary" href={href} target="_blank" rel="noopener noreferrer" data-interim-link={screen.id}>
                Open {p.label} in the current Admin
              </a>
            </p>
            <p className="muted small">It opens in a new tab and asks you to sign in there if needed. The current Admin checks your role again before it shows anything.</p>
          </>
        ) : (
          <p data-interim-unavailable={screen.id}>
            This screen is not available yet in either Admin. There is no matching screen in the current Admin; it will be built here.
          </p>
        )}
      </div>
    </section>
  )
}
