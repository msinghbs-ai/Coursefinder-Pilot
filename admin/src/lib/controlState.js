import { useEffect, useState } from 'react'
import { rpc } from './api.js'
import { controlledObjects } from './controls.js'

// Contract C5: the state (active, retiring, retired) of each object a control drives, from pipeline.component_register.
// Until C5 is released, `state` is null and controls show; the database's own role checks remain the safeguard.
export function useControlState() {
  const [s, setS] = useState({ state: null, live: false, loading: true })
  useEffect(() => {
    let live = true
    rpc('admin_control_state_v1', { p_objects: controlledObjects() })
      .then(r => {
        if (!live) return
        const rows = Array.isArray(r?.objects) ? r.objects : []
        setS({ state: Object.fromEntries(rows.map(o => [o.name, o.state])), live: true, loading: false })
      })
      // Not released yet: controls show. Released but failing: controls hide until it answers (never show a control the register can't vouch for).
      .catch(e => { if (live) setS({ state: e?.kind === 'missing' ? null : 'unavailable', live: false, loading: false }) })
    return () => { live = false }
  }, [])
  return s
}
