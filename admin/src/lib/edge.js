import { useCallback, useEffect, useState } from 'react'
import { FunctionsFetchError, FunctionsHttpError } from '@supabase/supabase-js'
import { supabase } from './supabase.js'
import { ApiError } from './apiErrors.js'
import { edgeText } from './accessView.js'

// Calls to the edge function admin-user-management (users, invitations, resets, the email template sync and test). The browser sends
// only the signed-in person's own token; the function checks the Platform Admin role itself (s568).
// Until the function accepts calls from the new Admin's address (contract C12: add it to the function's allowed origins), the browser
// refuses the answer before it arrives, which supabase-js reports as FunctionsFetchError. That is shown as "not switched on yet".
const now = () => (typeof performance !== 'undefined' ? performance.now() : Date.now())

export async function edgeTimed(body) {
  const t0 = now()
  const { data, error } = await supabase.functions.invoke('admin-user-management', { body })
  const ms = Math.round(now() - t0)
  if (error) {
    let e
    if (error instanceof FunctionsFetchError) {
      e = new ApiError('missing', 'The user service does not accept calls from the new Admin yet.', 'C12')
    } else if (error instanceof FunctionsHttpError && error.context) {
      let payload = null
      try { payload = await error.context.clone().json() } catch { payload = null }
      const code = String(payload?.error || '')
      const status = Number(error.context.status || 0)
      e = new ApiError(status === 401 || status === 403 ? 'access' : 'input', edgeText(code || error.message), code)
    } else {
      e = new ApiError('failed', 'Something went wrong on our side. Please try again in a moment.')
    }
    e.ms = ms
    throw e
  }
  if (data?.error) { const e = new ApiError('input', edgeText(data.error), String(data.error)); e.ms = ms; throw e }
  return { data, ms }
}

export const edge = async body => (await edgeTimed(body)).data

export function useEdge(body, enabled = true) {
  const key = JSON.stringify(body)
  const [state, setState] = useState({ loading: enabled, data: null, ms: null, error: null })
  const [tick, setTick] = useState(0)
  useEffect(() => {
    if (!enabled) { setState({ loading: false, data: null, ms: null, error: null }); return undefined }
    let live = true
    setState(s => ({ ...s, loading: true, error: null }))
    edgeTimed(body)
      .then(r => { if (live) setState({ loading: false, data: r.data, ms: r.ms, error: null }) })
      .catch(e => { if (live) setState({ loading: false, data: null, ms: e.ms ?? null, error: e }) })
    return () => { live = false }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key, enabled, tick])
  const reload = useCallback(() => setTick(n => n + 1), [])
  return { ...state, reload }
}
