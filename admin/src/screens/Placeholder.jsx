import React from 'react'
import { ScreenHead } from '../components/ui.jsx'

// A screen that is registered but not built yet. It reads nothing and shows no control.
export default function Placeholder({ screen }) {
  const note = screen.state === 'contract'
    ? `Its data read (contract ${screen.contract}: ${screen.reads.join(', ')}) is with Coordination for S1-Build. The screen is built once that read is released.`
    : 'Built when its backend from the v7.2 additions lands. Until then the current Admin is used.'
  return (
    <section className="stack" data-screen-body={screen.id}>
      <ScreenHead title={screen.title} summary={screen.summary} />
      <div className="card"><p className="muted">{note}</p></div>
    </section>
  )
}
