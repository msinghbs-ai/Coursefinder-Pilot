// CF-247 Run now and Admit now (S3-Build QA-1 17:09 items 1 and 2, COORD-S1 UI-20): the requests a screen has started and not yet seen settle, kept for
// the browser session above the panels, so closing a Universities row (or leaving the page) and opening it again finds the same request instead of
// letting a second one start; and a status tracker that applies replies in order and never reopens a request once it has settled.
// QA-1 22:11 item 2: an action and scope is reserved synchronously, before the start call is sent, so a second mount (a row closed and opened again
// before the first answer) joins the pending start and follows its id instead of sending another; only the matching reservation is ever cleared.
// QA-1 21 Dec 00:09 item 1 (COORD-S1 UI-22): the reservation also keeps an immutable copy of the scope that was submitted (universities or course
// codes, and fields or steps), so a panel that joins it shows what the request asked for, not the defaults.
const open = new Map() // key → { id: the started request, or null while the start is pending; pending: the start's promise, or null once answered; scope }
const freeze = (v) => { if (v && typeof v === 'object') { Object.values(v).forEach(freeze); Object.freeze(v) } return v }
const copy = (v) => (v === undefined ? null : JSON.parse(JSON.stringify(v)))
/** The unsettled request started for this action and scope, or null (also null while its start is still pending). */
export const kept = (key) => open.get(key)?.id ?? null
/** The start still pending for this action and scope (a promise of the server's answer), or null. */
export const joining = (key) => open.get(key)?.pending ?? null
/** Whether this action and scope has a reservation: a start pending or a request not yet settled. */
export const held = (key) => Boolean(key) && open.has(key)
/** A fresh copy of the scope submitted with this action's reservation (the stored copy never changes), or null when nothing is held. */
export const scopeOf = (key) => { const e = open.get(key); return e && e.scope ? copy(e.scope) : null }
/** Keep a started request until it settles (the submitted scope already held for this key is kept with it). */
export const keep = (key, id, scope) => { if (key && id) open.set(key, { id, pending: null, scope: scope === undefined ? (open.get(key)?.scope ?? null) : freeze(copy(scope)) }) }
/** Forget a request once it has settled (only the same request: a newer one is kept). */
export const release = (key, id) => { if (key && id && open.get(key)?.id === id) open.delete(key) }
/**
 * Reserve this action and scope and send the start (start() is called at once, in the same tick). Returns the start's promise, or null when the key is
 * already held (the caller sends nothing). The scope submitted is kept, frozen, with the reservation until it is cleared. On an answer with an id the reservation keeps that id; on a failure, or an answer with no id, only this
 * reservation is cleared.
 */
export function reserve(key, start, idOf, scope = null) {
  if (!key || open.has(key)) return null
  const entry = { id: null, pending: null, scope: freeze(copy(scope)) }
  open.set(key, entry)
  entry.pending = (async () => start())().then(
    (started) => {
      const id = idOf(started)
      if (open.get(key) === entry) { if (id) { entry.id = id; entry.pending = null } else open.delete(key) }
      return started
    },
    (error) => { if (open.get(key) === entry) open.delete(key); throw error },
  )
  return entry.pending
}

/**
 * One status tracker per panel. Each read gets a number; a reply (an answer or an error) is applied only when it is the newest one applied so far for
 * the current request, and nothing is applied for a request once a settled answer has been applied for it: a late "running" or a late error after
 * settlement can neither restore polling, raise a retry alert nor disable New request.
 */
export function statusTracker() {
  let seq = 0, applied = 0, current = null, settled = null
  return {
    start(id) { current = id; settled = null; applied = seq },
    stop() { current = null; settled = null; applied = seq },
    get current() { return current },
    /** read(id, fetch, isFinal) → { kind: 'answer', value } | { kind: 'error', error } | null (dropped) */
    async read(id, fetch, isFinal) {
      const n = ++seq
      try {
        const value = await fetch()
        if (id !== current || settled === id || n < applied) return null
        applied = n
        if (isFinal(value)) settled = id
        return { kind: 'answer', value }
      } catch (error) {
        if (id !== current || settled === id || n < applied) return null
        applied = n
        return { kind: 'error', error }
      }
    },
  }
}
