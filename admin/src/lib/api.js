import { useCallback, useEffect, useState } from 'react'
import { supabase } from './supabase.js'
import { ApiError, toApiError } from './apiErrors.js'

export { ApiError, toApiError }

const now = () => (typeof performance !== 'undefined' ? performance.now() : Date.now())

// Every call is timed, so each screen can show how long its data took (target: under 1.5 s, D38 rule 2).
export async function rpcTimed(name, args) {
  const t0 = now()
  const { data, error } = args === undefined ? await supabase.rpc(name) : await supabase.rpc(name, args)
  const ms = Math.round(now() - t0)
  if (error) { const e = toApiError(error); e.ms = ms; throw e }
  return { data, ms }
}

export async function rpc(name, args) { return (await rpcTimed(name, args)).data }

// One screen read: data, load time, error and a retry. `enabled` false skips the call (for example, a role that can't read it).
export function useRpc(name, args, enabled = true) {
  const key = JSON.stringify(args ?? null)
  const [state, setState] = useState({ loading: enabled, data: null, ms: null, error: null })
  const [tick, setTick] = useState(0)
  useEffect(() => {
    if (!enabled) { setState({ loading: false, data: null, ms: null, error: null }); return undefined }
    let live = true
    setState(s => ({ ...s, loading: true, error: null }))
    rpcTimed(name, args)
      .then(r => { if (live) setState({ loading: false, data: r.data, ms: r.ms, error: null }) })
      .catch(e => { if (live) setState({ loading: false, data: null, ms: e.ms ?? null, error: e }) })
    return () => { live = false }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [name, key, enabled, tick])
  const reload = useCallback(() => setTick(n => n + 1), [])
  return { ...state, reload }
}
