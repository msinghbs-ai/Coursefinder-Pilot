// Pure display rules for screen 3 (Jobs, burst and spend), kept apart from the JSX so a spec can run them.

// P4 label: p_reader_version = <route>@<build>:<chat tag>-<purpose>. Live labels vary ("page-meta-v1", "page-meta-v1:desc-diag",
// "fields-v1@s1588:fi-uow-identity-v1"), and some jobs carry the tag in pilot_tag instead. Parsed only for display; contract C3 returns
// the chat tag and build from the server, and those win when present.
export function parseLabel(readerVersion) {
  const text = String(readerVersion || '')
  const [head, tail = ''] = text.split(':')
  const [route, build = ''] = head.split('@')
  const t = tail.match(/^([a-z0-9]+)-(.+)$/i)
  return { route, build, chat: t ? t[1].toLowerCase() : '', purpose: t ? t[2] : tail }
}

// The chat from a pilot_tag such as "aer-entry-tables" or "s1-stage6-c1-20261204": its first part.
export const tagChat = tag => (String(tag || '').match(/^([a-z0-9]+)-/i)?.[1] || '').toLowerCase()

const CHAT_NAMES = { fi: 'Fees & Intakes', aer: 'AER & Scholarships', desc: 'Descriptions', eng: 'English', s1: 'S1-Build' } // labels only (P4 tags)
export const chatName = tag => CHAT_NAMES[String(tag || '').toLowerCase()] || (tag ? String(tag) : 'Unlabelled')

export function progress(job) {
  const total = Number(job.items) || 0
  const done = Number(job.items_done) || 0
  const failed = Number(job.items_failed) || 0
  return { total, done, failed, share: total ? Math.min(1, (done + failed) / total) : 0 }
}

