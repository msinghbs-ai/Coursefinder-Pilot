import { useEffect, useState } from 'react'
import { rpc } from './api.js'

// The Course details read (portal_course_detail_v1, s1214). The words and formats are in courseDetailFormat.js.
export function useCourseDetail(courseId, enabled) {
  const [s, setS] = useState({ loading: false, error: '', unavailable: false, gone: false, data: null })
  useEffect(() => {
    if (!enabled || !courseId) return undefined
    let live = true
    setS({ loading: true, error: '', unavailable: false, gone: false, data: null })
    ;(prefetched(courseId) || rpc('portal_course_detail_v1', { p_course_id: courseId })).then(d => d || rpc('portal_course_detail_v1', { p_course_id: courseId }))
      .then(data => { if (live) setS({ loading: false, error: '', unavailable: false, gone: false, data }) })
      .catch(e => { if (live) setS({ loading: false, error: e.kind === 'notfound' ? '' : e.message, unavailable: e.kind === 'missing', gone: e.kind === 'notfound', data: null }) })
    return () => { live = false }
  }, [courseId, enabled])
  return s
}

// s1480 (Mockup v2 G21): the Course details read for the few courses ticked for comparison (at most compare_courses_max), so the comparison can
// show the published academic entry and English requirements. Each course is read once per page load and kept; nothing new is asked of the server.
const kept = new Map()
export function useCourseDetails(ids) {
  const key = (ids || []).join(',')
  const [, bump] = useState(0)
  useEffect(() => {
    let live = true
    for (const id of ids || []) {
      if (kept.has(id)) continue
      kept.set(id, { loading: true })
      rpc('portal_course_detail_v1', { p_course_id: id })
        .then(data => { kept.set(id, { data }) })
        .catch(e => { kept.set(id, { error: e.message || 'Not available' }) })
        .finally(() => { if (live) bump(n => n + 1) })
    }
    return () => { live = false }
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  return id => kept.get(id) || { loading: true }
}

// s1531 (Step 2): Course details read ahead when the pointer rests on a course for 100 ms; useCourseDetail uses it when it is there
const ahead = new Map()
export function prefetchCourseDetail(id) {
  if (!id || ahead.has(id)) return
  ahead.set(id, rpc('portal_course_detail_v1', { p_course_id: id }).catch(() => { ahead.delete(id); return null }))
}
export const prefetched = id => ahead.get(id) || null
