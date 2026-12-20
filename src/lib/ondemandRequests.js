// CF-247 Run now and Admit now (S3-Build QA-1 17:09 items 1 and 2, COORD-S1 UI-20): the requests a screen has started and not yet seen settle, kept for
// the browser session above the panels, so closing a Universities row (or leaving the page) and opening it again finds the same request instead of
// letting a second one start; and a status tracker that applies replies in order and never reopens a request once it has settled.
const open = new Map()
/** The unsettled request started for this action and scope, or null. */
export const kept = (key) => open.get(key) ?? null
/** Keep a started request until it settles. */
export const keep = (key, id) => { if (key && id) open.set(key, id) }
/** Forget a request once it has settled (only the same request: a newer one is kept). */
export const release = (key, id) => { if (key && open.get(key) === id) open.delete(key) }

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
