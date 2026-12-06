// Access to the new Admin follows the database role rank (security.current_role_rank via public.admin_read 'context'), the same roles as the
// current Admin. Ranks today: viewer 1, counsellor 2, curator 3, pipeline_operator 4, pim_admin 5, platform_admin 6.
// The database enforces every rule again on each call; these only decide what the screen shows.
export const ADMIN_ENTRY_RANK = 3      // fixed: role rule, not an operating value (curator and above use the Admin; below that, the Portal)
export const PIM_ADMIN_RANK = 5        // fixed: role rule (reads of mappings and jobs need PIM Admin, as their RPCs check)
export const PLATFORM_ADMIN_RANK = 6   // fixed: role rule (activate, roll back, approve: Platform Admin only, D19)

export function adminAccess(context) {
  const rank = Number(context?.role_rank || 0)
  const base = { rank, role: String(context?.role || ''), isPlatformAdmin: rank >= PLATFORM_ADMIN_RANK }
  if (!context?.authenticated || rank < ADMIN_ENTRY_RANK) return { ...base, allowed: false, label: 'No access', isPlatformAdmin: false }
  return { ...base, allowed: true, label: roleLabel(context.role) }
}

export const canSee = (access, minRank) => Boolean(access?.allowed) && Number(access.rank) >= Number(minRank || ADMIN_ENTRY_RANK)

function roleLabel(code) {
  const text = String(code || '').replace(/[_-]+/g, ' ').trim()
  if (!text) return 'Signed in'
  if (/^pim admin$/i.test(text)) return 'PIM Admin'
  return text.replace(/\b\w/g, c => c.toUpperCase())
}
