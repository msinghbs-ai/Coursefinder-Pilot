// Access › Users & roles: pure display rules (no browser or network code, so a spec can run them directly).
// The list and every action come from the edge function admin-user-management (Platform Admin only, checked on the server again);
// these rules only decide what the screen offers. They follow the server's own refusals (s568, s51), so a button is not offered
// for something the server would refuse.
import { ADMIN_ENTRY_RANK, PLATFORM_ADMIN_RANK } from './access.js'

export const SYSTEM_EMAIL = /\.invalid$/i // the system account (same rule as the edge function)
export const STATUS_LABEL = { active: 'Active', invited: 'Invitation open', disabled: 'Disabled' }
export const STATUS_TONE = { active: 'good', invited: 'info', disabled: 'bad' }

export function userStatus(u) {
  if (u?.disabled) return 'disabled'
  if (!u?.email_confirmed_at && !u?.last_sign_in_at) return 'invited'
  return 'active'
}

export const userRank = u => Number(u?.effective_role?.rank ?? -99)

// Which app a role works in. Curator and above use the Admin. Viewer, Counsellor, Subagent and Partner Manager use the Portal
// (Subagent and Partner Manager carry negative ranks with Portal access as a Counsellor). The DOT submitter has neither (endpoint only).
export function appFor(role) {
  const code = String(role?.code || role?.role_code || '')
  const rank = Number(role?.rank ?? -99)
  if (rank >= ADMIN_ENTRY_RANK) return 'Admin'
  if (['viewer', 'counsellor', 'subagent', 'partner_manager'].includes(code)) return 'Portal'
  if (code === 'dot_submitter') return 'Upload endpoint'
  return '—'
}

// Roles as the screen offers them: highest first.
export const roleOptions = roles => (Array.isArray(roles) ? [...roles] : []).sort((a, b) => Number(b.rank) - Number(a.rank))

export function filterUsers(users, { q = '', role = '', status = '' } = {}) {
  const f = String(q).trim().toLowerCase()
  return (Array.isArray(users) ? users : []).filter(u => {
    if (f && !String(u.email || '').toLowerCase().includes(f)) return false
    if (role && !(u.roles || []).some(r => r.role_code === role && r.active !== false)) return false
    if (status && userStatus(u) !== status) return false
    return true
  })
}

export function summarise(users) {
  const list = Array.isArray(users) ? users : []
  const out = { total: list.length, active: 0, invited: 0, disabled: 0, admin: 0, portal: 0 }
  for (const u of list) {
    out[userStatus(u)] += 1
    const app = u.effective_role ? appFor(u.effective_role) : '—'
    if (app === 'Admin') out.admin += 1
    else if (app === 'Portal') out.portal += 1
  }
  return out
}

// What a row may offer (the server checks each again). Never on your own account, a Platform Admin or the system account.
export function rowActions(u, meId) {
  const status = userStatus(u)
  const protectedAccount = u?.id === meId || userRank(u) >= PLATFORM_ADMIN_RANK || SYSTEM_EMAIL.test(String(u?.email || ''))
  return {
    roles: !protectedAccount,
    disable: !protectedAccount && status !== 'disabled',
    enable: !protectedAccount && status === 'disabled',
    reset: !protectedAccount && status === 'active',
    resend: !protectedAccount && status === 'invited',
    remove: !protectedAccount,
  }
}

export const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
export const PASSWORD_MIN = 12 // fixed: the edge function's own rule (password_minimum_12_characters)
export const ROLES_MAX = 6     // fixed: the edge function keeps at most six roles per person

// A date picked on screen (yyyy-mm-dd) ends at the close of that day in the browser's time; empty means no end date.
export function expiryIso(dateText) {
  const t = String(dateText || '').trim()
  if (!t) return null
  const d = new Date(`${t}T23:59:59`)
  return Number.isNaN(d.getTime()) ? null : d.toISOString()
}

export function inviteProblems({ email = '', roles = [], mode = 'invite', password = '', expires = '' } = {}) {
  const out = []
  if (!EMAIL_RE.test(String(email).trim())) out.push('Enter a valid email address.')
  if (!roles.length) out.push('Choose at least one role.')
  if (roles.length > ROLES_MAX) out.push(`Choose at most ${ROLES_MAX} roles.`)
  if (mode === 'password' && String(password).length < PASSWORD_MIN) out.push(`The password needs at least ${PASSWORD_MIN} characters.`)
  if (expires) { const iso = expiryIso(expires); if (!iso || new Date(iso).getTime() <= Date.now()) out.push('The end date must be in the future.') }
  return out
}

export const sameRoles = (a, b) => [...(a || [])].sort().join(',') === [...(b || [])].sort().join(',')

export const EVENT_LABEL = {
  user_invited: 'Invited', user_created: 'Created', roles_replaced: 'Roles changed', user_disabled: 'Disabled',
  user_enabled: 'Enabled', password_reset_sent: 'Password reset sent', user_deleted: 'Deleted',
}
export const eventLabel = action => EVENT_LABEL[action] || String(action || '').replace(/_/g, ' ')

// The edge function's error codes in plain words. Anything else is shown as the server wrote it (it is not a database message).
const EDGE_TEXT = {
  platform_admin_role_required: 'Only the Platform Admin can manage users.',
  authentication_required: 'Your sign-in has ended. Sign in again.',
  valid_email_required: 'Enter a valid email address.',
  at_least_one_role_required: 'Choose at least one role.',
  password_minimum_12_characters: `The password needs at least ${PASSWORD_MIN} characters.`,
  expiry_must_be_future: 'The end date must be in the future.',
  delete_not_allowed: 'This account cannot be deleted (a Platform Admin, your own account or the system account).',
  target_user_not_found: 'That account no longer exists. Reload the list.',
  unsupported_action: 'The user service does not offer this action.',
}
export const edgeText = code => EDGE_TEXT[code] || String(code || 'The user service did not complete this.').replace(/_/g, ' ')

// Name and branch (Platform Admin 4 Dec 13:12). Contract C13 adds `profile` { first_name, last_name, display_name, branch_id } to each
// listed person and `profile_fields: true` to the list; until then the name is the invitation's full_name, if the list carries it.
export const fullNameOf = f => [String(f?.firstName || '').trim(), String(f?.lastName || '').trim()].filter(Boolean).join(' ').replace(/\s+/g, ' ').slice(0, 120)
export function personName(u) {
  const p = u?.profile || {}
  const joined = [p.first_name, p.last_name].map(x => String(x || '').trim()).filter(Boolean).join(' ')
  return String(p.display_name || joined || u?.full_name || '').trim()
}
export const profileSupported = listData => listData?.profile_fields === true
