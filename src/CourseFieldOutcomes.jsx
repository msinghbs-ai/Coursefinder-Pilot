// v7.2 PR-D D6 (Platform Admin 9 Dec 2026 17:45; PR-A A10; Rule 0 item 8: one recorded outcome for every course and field). Course detail
// shows, for each field of the course with no value, the outcome recorded for it: settled ("2027 fee not yet published", "Not offered (under
// review)", "Not for international students", "Not stated on the university's page") or still being worked on, with the reason, when it is
// looked at again and the source document. Read only: public.admin_course_field_outcomes_v1 (Curator and above). Labels and meanings come from
// the database (pipeline.field_absence_classes); the words for the closure outcomes are the Portal's (portal/src/lib/courseDetailFormat.js).
import React,{useEffect,useState}from'react'
import{supabase}from'./lib/supabase'
import{plainError}from'./lib/errors'
import{fmtDate}from'./lib/format.js'

const WORDS={
  not_published_for_year:o=>`${o.year?`${o.year} fee`:'Fee for the year'} not yet published`,
  not_offered:()=>'Not offered (under review)',
  not_for_international:()=>'Not for international students',
  online_only_own_page:()=>'Not for international students (under review)',
  not_on_this_page:()=>"Not stated on the university's page",
  explicitly_not_stated:()=>"Not stated on the university's page",
}
export const outcomeWords=o=>(WORDS[o?.outcome]?WORDS[o.outcome](o):o?.label||String(o?.outcome||'').replace(/_/g,' '))
const fieldWords=f=>String(f||'').replace(/_/g,' ').replace(/^./,c=>c.toUpperCase())

export default function CourseFieldOutcomes({courseId}){
  const[d,setD]=useState(null),[err,setErr]=useState('')
  useEffect(()=>{if(!courseId)return undefined;let live=true;setD(null);setErr('')
    supabase.rpc('admin_course_field_outcomes_v1',{p_course_id:courseId}).then(({data,error})=>{if(!live)return;if(error)setErr(plainError(error));else setD(data||{outcomes:[]})})
    return()=>{live=false}},[courseId])
  const rows=Array.isArray(d?.outcomes)?d.outcomes:[]
  if(err)return <section className="m-detail-section cf-section" data-course-outcomes="error"><div className="cf-section-title"><h3>Fields with no value</h3></div><p className="m-help">The recorded outcomes could not be read just now: {err}</p></section>
  if(!d||rows.length===0)return null
  return <section className="m-detail-section cf-section" data-course-outcomes>
    <div className="cf-section-title"><h3>Fields with no value</h3></div>
    <p className="m-help">The outcome recorded for each field of this course that has no value. Settled outcomes are shown on the Portal; the rest are still being worked on by the engine.</p>
    <div className="m-record-list">{rows.map(o=><div className="m-record cf-record" key={o.field} data-outcome={o.outcome} data-settled={o.settled?'yes':'no'}>
      <span className="cf-record-label">{fieldWords(o.field)}</span>
      <span className="cf-record-value"><strong>{outcomeWords(o)}</strong>{o.settled?'':o.under_review?' · waiting in Layer 4':' · being worked on'}{o.reason?` · ${o.reason}`:''}</span>
      <span className="cf-record-value">{[o.recorded_at?`Recorded ${fmtDate(o.recorded_at)}`:null,o.next_eligible_at&&!o.settled?`looked at again from ${fmtDate(o.next_eligible_at)}`:null].filter(Boolean).join(' · ')}
        {o.source_url&&<> · <a className="cf-link" href={o.source_url} target="_blank" rel="noopener noreferrer">Source document</a></>}</span>
    </div>)}</div>
  </section>
}
