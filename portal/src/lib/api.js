import { supabase } from './supabase.js'
import { ApiError, toApiError } from './apiErrors.js'

export { ApiError, toApiError }

export async function rpc(name, args) {
  const { data, error } = args === undefined ? await supabase.rpc(name) : await supabase.rpc(name, args)
  if (error) throw toApiError(error)
  return data
}

// s1531 (Step 2): a read that a newer one can cancel (AbortController), so a slow search never overwrites a newer one
export async function rpcAbortable(name, args, signal) {
  let req = args === undefined ? supabase.rpc(name) : supabase.rpc(name, args)
  if (signal && typeof req.abortSignal === 'function') req = req.abortSignal(signal)
  const { data, error } = await req
  if (error) throw toApiError(error)
  return data
}
