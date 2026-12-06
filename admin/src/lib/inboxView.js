// Control plane › Requests inbox (Platform Admin 4 Dec 2026 13:12): data gaps that Portal and Admin users report on catalogue items,
// collected in one inbox. The Platform Admin resolves each by an edit or by issuing an on-demand job (or declines it, or marks it a duplicate);
// the reporter is told. Backend: contract C15 (admin_inbox_v1, admin_inbox_act_v1). Pure rules only (no browser or network code).
export const STATUS_LABEL = { open: 'Open', in_progress: 'In progress', resolved: 'Resolved', declined: 'Declined', duplicate: 'Duplicate' }
export const STATUS_TONE = { open: 'warn', in_progress: 'info', resolved: 'good', declined: 'muted', duplicate: 'muted' }
export const GAP_LABEL = { missing: 'Missing', wrong: 'Wrong', outdated: 'Out of date' }
export const ENTITY_LABEL = { course: 'Course', provider: 'Provider', scholarship: 'Scholarship' }

export const ACTIONS = {
  resolve_edit: { label: 'Resolved by an edit', needs: ['reason'], tone: 'primary' },
  resolve_ondemand: { label: 'Issue an on-demand job', needs: ['reason'], tone: '' },
  decline: { label: 'Decline', needs: ['reason'], tone: '' },
  duplicate: { label: 'Mark as duplicate', needs: ['reason', 'of_id'], tone: '' },
  reopen: { label: 'Reopen', needs: ['reason'], tone: '' },
}

// What an item offers, by its status. The server checks each again (Platform Admin only) and writes the audit and the reporter's notice.
export function actionsFor(item) {
  switch (item?.status) {
    case 'open': return ['resolve_edit', 'resolve_ondemand', 'decline', 'duplicate']
    case 'in_progress': return ['resolve_edit', 'decline']
    case 'resolved': case 'declined': case 'duplicate': return ['reopen']
    default: return []
  }
}

export const reasonOk = text => String(text || '').trim().length >= 4
export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

export function actProblems(action, { reason = '', of_id: ofId = '' } = {}) {
  const out = []
  if (!reasonOk(reason)) out.push('Give a reason (at least 4 characters); the reporter sees it.')
  if (action === 'duplicate' && !UUID_RE.test(String(ofId).trim())) out.push('Give the id of the request this one repeats.')
  return out
}

// Age in whole days, for sorting and the "waiting" column.
export const ageDays = (iso, now = Date.now()) => (iso ? Math.max(0, Math.floor((now - new Date(iso).getTime()) / 86400000)) : null)
