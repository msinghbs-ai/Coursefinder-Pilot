// CF-247 s1799 (Platform Admin 7 Dec 2026 21:53 via COORD-20261207-413): "If source country is selected all global qualifications should
// be displayed in admin ui view." Students in India, Nepal and elsewhere often hold IB, Cambridge, Pearson or AP qualifications, so when a
// student's country is chosen, the screens that show a provider's entry requirements for that country (Course detail blade, Provider
// entry matrix, Layer 4 entry-requirement review) also show the provider's global qualifications from
// public.admin_aer_global_qualifications_v1: each one applies, is not yet confirmed for the country (amber), or is greyed out with the
// reason the provider limits it to other countries. Labels come from ref.aer_qualifications through the read (s930: no list in the code).
// Read only; every StudySearch role sees it.
// CF-247 s1860 (S1BUILD-20261208-045 for COORD-20261208-472 item 3): the same read also gives the university's own entry statements for the
// country, e.g. Federation's own guide: "Not offered to students from India" for its Diplomas. On an open course that it answers it comes first,
// with the quote and source; the provider's other statements follow, greyed with the reason when held or when they do not cover the course.
import React,{useEffect,useState}from'react'
import{supabase}from'./lib/supabase'
import'./global-qualifications.css'
import{APPLIES,groupRows,levelsText,minimumText,splitStatements,statementNote,subjectsText}from'./lib/global-qualifications.js'

export default function GlobalQualifications({providerId,country,courseId=null,heading='Global qualifications'}){
  const[s,setS]=useState({data:null,err:null,done:false})
  useEffect(()=>{
    if(!providerId||!country){setS({data:null,err:null,done:false});return}
    let on=true;setS(x=>({...x,done:false}))
    Promise.resolve(supabase.rpc('admin_aer_global_qualifications_v1',{p_provider:providerId,p_country:country,p_course:courseId||null}))
      .then(({data,error})=>{if(!on)return;if(error)throw error;setS({data,err:null,done:true})})
      .catch(err=>{if(on)setS({data:null,err,done:true})})
    return()=>{on=false}
  },[providerId,country,courseId])
  if(!providerId||!country)return null
  const rows=s.data?.rows||[],g=groupRows(rows),cn=s.data?.country_name||country,st=splitStatements(s.data)
  const link=u=>u&&/^https?:\/\//i.test(u)?<a className="gq-src" href={u} target="_blank" rel="noopener noreferrer">Source</a>:null
  return <section className="gq" data-global-quals={country} aria-label={`${heading} for a student from ${cn}`}>
    <h4 className="gq-head">{heading} <small>for a student from {cn}</small></h4>
    {!s.done?<small className="gq-note">Loading…</small>
      :s.err?<small className="gq-note" data-global-quals-error>Could not read the global qualifications.</small>
      :<>
      {st.course&&<div className="gq-stmt gq-stmt-course" role="note" data-gq-course-statement={st.course.kind}>
        <strong>{st.course.label}</strong>
        {st.course.quote&&<q className="gq-quote">{st.course.quote}</q>}
        {link(st.course.source_url)}
      </div>}
      {st.list.length>0&&<ul className="gq-list" data-gq-statements>{st.list.map(x=>{const note=statementNote(x);return <li key={x.id} className={`gq-row gq-stmt${note?' gq-off':''}`} data-gq-statement={x.kind} data-gq-status={x.status}>
          <span className="gq-name"><strong>{x.label}</strong>{levelsText(x)?<small> · {levelsText(x)}</small>:null}</span>
          {x.quote&&<q className="gq-quote">{x.quote}</q>}
          {note&&<small className="gq-why" data-gq-reason>{note}</small>}
          {link(x.source_url)}
        </li>})}</ul>}
      {!rows.length?(st.course?null:<p className="gq-note" data-global-quals-none>No global qualifications published.{Number(s.data?.course_rows_elsewhere||0)>0?` ${s.data.course_rows_elsewhere} are recorded on single courses; open a course to see them.`:''}</p>)
      :<ul className="gq-list">{['yes','listed','unconfirmed','no'].flatMap(k=>g[k].map(r=><li key={r.id} className={`gq-row gq-${APPLIES[k].tone}`} data-gq-applies={k} data-gq-code={r.code}>
          <span className="gq-name"><strong>{r.label}</strong>{r.level?<small> · {r.level}</small>:null}{r.course_label?<small> · {r.course_label}</small>:null}
            {r.status==='proposed'&&<small className="gq-chip">Waiting in Layer 4</small>}</span>
          <b className="gq-min">{minimumText(r)}</b>
          {subjectsText(r.subject_minimums)&&<small className="gq-sub">Subjects: {subjectsText(r.subject_minimums)}</small>}
          {k!=='yes'&&<small className="gq-why" data-gq-reason>{APPLIES[k].label}{r.reason?`: ${r.reason}`:''}</small>}
          {r.source_url&&/^https?:\/\//i.test(r.source_url)&&<a className="gq-src" href={r.source_url} target="_blank" rel="noopener noreferrer" title={r.quote||''}>Source</a>}
        </li>))}</ul>}
      </>}
  </section>
}
