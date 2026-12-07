import { useEffect, useState } from 'react'
import { rpc } from './api.js'
import { groupNotes, EMPTY_NOTES } from './courseNotesFormat.js'

// CF-247 s1791: counsellor caution notes for the courses on screen, read from public.portal_course_notes_v1 (read only).
// The read carries course ids only: never a student's details, and the notes never go into a search request (P1 to P3).
// Each course is read once per page load and kept. Until the read is live (S1-Build), nothing is shown and nothing breaks.
const FN = 'portal_course_notes_v1'
const kept = new Map()      // course_id -> { fee, intake, link }
let argName = 'course_ids'  // the plan's argument name; p_course_ids is tried once if the read is not found under it
let off = false             // the read is not live on this page load

const rowsOf = r => Array.isArray(r) ? r : Array.isArray(r?.notes) ? r.notes : Array.isArray(r?.rows) ? r.rows : []

async function readNotes(ids) {
  try {
    return await rpc(FN, { [argName]: ids })
  } catch (e) {
    // s1791a: the read takes at most a set number of courses a call (setting currency.portal_max_courses, kept in the database,
    // so no number here); a list over it comes back as an input error and is read again in two halves
    if (e.kind === 'input' && ids.length > 1) {
      const half = Math.ceil(ids.length / 2)
      const [a, b] = await Promise.all([readNotes(ids.slice(0, half)), readNotes(ids.slice(half))])
      return [...rowsOf(a), ...rowsOf(b)]
    }
    if (e.kind !== 'missing') throw e
    if (argName === 'course_ids') {
      try { const r = await rpc(FN, { p_course_ids: ids }); argName = 'p_course_ids'; return r } catch (e2) { if (e2.kind !== 'missing') throw e2 }
    }
    off = true
    return []
  }
}

export function useCourseNotes(ids) {
  const list = [...new Set((ids || []).filter(Boolean))]
  const key = list.join(',')
  const [, bump] = useState(0)
  useEffect(() => {
    if (off) return undefined
    const need = list.filter(id => !kept.has(id))
    if (need.length === 0) return undefined
    let live = true
    for (const id of need) kept.set(id, EMPTY_NOTES)
    readNotes(need)
      .then(reply => { const g = groupNotes(reply); for (const id of need) kept.set(id, g[id] || EMPTY_NOTES) })
      .catch(() => { for (const id of need) kept.delete(id) })  // a failed read shows no notes and is tried again on the next page
      .finally(() => { if (live) bump(n => n + 1) })
    return () => { live = false }
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  return id => kept.get(id) || EMPTY_NOTES
}
