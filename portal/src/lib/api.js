import { supabase } from './supabase.js'
import { ApiError, toApiError } from './apiErrors.js'

export { ApiError, toApiError }

export async function rpc(name, args) {
  const { data, error } = args === undefined ? await supabase.rpc(name) : await supabase.rpc(name, args)
  if (error) throw toApiError(error)
  return data
}

// s1531 (Step 2): a read that a newer one can cancel (AbortController), so a slow search never overwrites a newer one
// s1798 (Wave 3 item 7, FB-11E.C02-02): a read stopped by the statement time limit is tried once more (a cold cache is the usual cause),
// unless a newer read has replaced it; a second time-out is shown in plain words (apiErrors 'timeout')
export async function rpcAbortable(name, args, signal) {
  const once = async () => {
    let req = args === undefined ? supabase.rpc(name) : supabase.rpc(name, args)
    if (signal && typeof req.abortSignal === 'function') req = req.abortSignal(signal)
    const { data, error } = await req
    if (error) throw toApiError(error)
    return data
  }
  try { return await once() } catch (e) {
    if (e.kind !== 'timeout' || signal?.aborted) throw e
    return once()
  }
}
