import { createClient } from '@supabase/supabase-js'
import { cleanEnv, describeKey } from './keyInfo.js'

// Public values, set as Cloudflare build variables (Worker studysearch-admin). The new Admin holds only these two public values and no privileged key.
// Pasted values often carry a trailing space, a new line or quote marks; none of those belong in a header, so they are removed (keyInfo.js).
export const supabaseUrl = cleanEnv(import.meta.env.VITE_SUPABASE_URL).replace(/\/+$/, '')
const rawKey = cleanEnv(import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY)

export const keyInfo = describeKey(rawKey)
// A secret key must never run in a browser: it is refused here rather than sent.
export const configured = Boolean(supabaseUrl && rawKey) && keyInfo.kind !== 'secret'

export const supabase = createClient(supabaseUrl || 'http://localhost', configured ? rawKey : 'missing', {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, storageKey: 'studysearch-admin-auth' },
})

// Who is signed in and their role rank: the same small read the current Admin and the Portal use (public.admin_read 'context' -> public.ui_context()).
// Roles are managed in the current Admin (Users and Roles) until that screen moves here.
export async function readContext() {
  const { data, error } = await supabase.rpc('admin_read', { p_operation: 'context', p_args: {} })
  if (error) throw error
  return data
}
