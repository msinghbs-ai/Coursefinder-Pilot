import { useEffect, useState } from 'react'
import { rpc } from './api.js'

// s1527: the country fit for the courses on screen, read once per country and page of results
export function useMatchSignals(courseIds, country) {
  const [map, setMap] = useState({})
  const key = `${country || ''}|${courseIds.join(',')}`
  useEffect(() => {
    let live = true
    if (!country || courseIds.length === 0) { setMap({}); return undefined }
    rpc('portal_match_signals_v1', { p_args: { course_ids: courseIds, country } })
      .then(r => { if (!live) return; const m = {}; for (const it of r?.items || []) m[it.course_id] = it.outcome; setMap(m) })
      .catch(() => { if (live) setMap({}) })
    return () => { live = false }
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  return map
}
