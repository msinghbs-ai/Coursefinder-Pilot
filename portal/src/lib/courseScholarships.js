import { useEffect, useState } from 'react'
import { rpc } from './api.js'

// s1845 (COORD-20261208-464, D-FB-SCHOL): "Scholarships at this university" in Course details. The server read portal_course_scholarships_v1 picks
// the provider's published scholarships mapped to the course (its level, field and course scopes) and open to an intake year the course has; the
// list size is the database's setting. Read when the details open; nothing is sent but the course id.
export { SCHOLARSHIP_STATUS, scholarshipStatus, scholarshipsNote, scholarshipYear } from './courseScholarshipsFormat.js'

export function useCourseScholarships(courseId, enabled = true) {
  const [s, setS] = useState({ loading: Boolean(courseId && enabled), data: null, error: '' })
  useEffect(() => {
    if (!courseId || !enabled) return undefined
    let live = true
    setS({ loading: true, data: null, error: '' })
    rpc('portal_course_scholarships_v1', { p_course_id: courseId })
      .then(d => { if (live) setS({ loading: false, data: d || null, error: '' }) })
      .catch(e => { if (live) setS({ loading: false, data: null, error: e.message || 'Not available' }) })
    return () => { live = false }
  }, [courseId, enabled])
  return s
}
