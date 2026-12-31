import { useCallback, useEffect, useState } from 'react'
import { rpc } from './api.js'

// Portal-ReportMissingValue: the person's own reports and the report categories, both from public.counsellor_feedback_list_v1. "mine" is always asked
// for, so a Curator who opens the Portal also sees only their own. Read again after a report is sent.
export function useMyReports({ courseId, limit, offset = 0, enabled = true }) {
  const [s, setS] = useState({ loading: true, error: '', items: [], categories: [], total: 0 })
  const [run, setRun] = useState(0)
  useEffect(() => {
    if (!enabled) return undefined
    let live = true
    setS(x => ({ ...x, loading: true, error: '' }))
    rpc('counsellor_feedback_list_v1', { p_args: { scope: 'mine', course_id: courseId || undefined, limit, offset } })
      .then(r => { if (live) setS({ loading: false, error: '', items: r?.items || [], categories: r?.categories || [], total: Number(r?.total) || 0 }) })
      .catch(e => { if (live) setS(x => ({ ...x, loading: false, error: e.message })) })
    return () => { live = false }
  }, [courseId, limit, offset, enabled, run])
  return { ...s, reload: useCallback(() => setRun(n => n + 1), []) }
}
