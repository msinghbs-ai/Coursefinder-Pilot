// Catalogue › Courses › Archived courses (CF-247 s2146 UI-CourseArchive; COORD-S1 release 123 and its addendum, Platform Admin 22 Dec 2026 04:14
// and 04:34; release 114b / UI-32). Courses are archived the way providers are: a course that is not active is unpublished and hidden from the
// lists, search, Wix, Zoho and the website, coverage does not count it (its count is shown beside the totals), and its pending Layer 4 items are
// closed with the outcome "course archived" and listed here against it. Restore brings it back and reopens those items.
// Read: public.admin_course_archive_read_v1. Restore: public.admin_course_restore_v1. Archive: the course drawer (Archive course…,
// public.admin_course_archive_v1), or the service route security.course_archive_service_v1 for courses a university no longer advertises.
import React,{useEffect,useState}from'react'
import{Archive,RotateCcw,Search,X}from'lucide-react'
import{supabase}from'./lib/supabase'
import{Button,Loading,Pager,StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'
import{plainError}from'./lib/errors'

const LIMIT=50
const errText=e=>plainError(e)
export const COURSE_ARCHIVE_SOURCE={university_sync:'Not advertised by the university',coordination:'Archived by coordination',manual:'Archived by hand',register_sync:'Left the register',status_change:'Status changed',not_recorded:'Not active (no archive record)'}
export const COURSE_ARCHIVE_REASONS=['No longer advertised on the university\'s own site','Replaced by a newer course','Duplicate record','Other']

export default function CourseArchiveView({onError,navigate}){
  const[query,setQuery]=useState(''),[q,setQ]=useState(''),[source,setSource]=useState(''),[offset,setOffset]=useState(0)
  const[data,setData]=useState(null),[busy,setBusy]=useState(false),[working,setWorking]=useState(''),[note,setNote]=useState(''),[picked,setPicked]=useState(new Set()),[open,setOpen]=useState('')
  useEffect(()=>{const t=setTimeout(()=>setQ(query.trim()),280);return()=>clearTimeout(t)},[query])
  useEffect(()=>{setOffset(0);setPicked(new Set())},[q,source])
  const load=async()=>{setBusy(true);try{const{data:d,error}=await supabase.rpc('admin_course_archive_read_v1',{p_query:q||null,p_source:source||null,p_limit:LIMIT,p_offset:offset});if(error)throw error;setData(d)}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  useEffect(()=>{load()},[q,source,offset])
  const restore=async(ids,label)=>{setWorking(ids.length===1?ids[0]:'bulk');setNote('');try{
      const{data:res,error}=await supabase.rpc('admin_course_restore_v1',{p_course_ids:ids,p_note:'Restored by hand'});if(error)throw error
      const skipped=(res?.skipped||[]).length
      setNote(`${label||`${fmtNumber(res?.restored||0)} restored`}${res?.layer4_reopened?`; ${fmtNumber(res.layer4_reopened)} Layer 4 item${res.layer4_reopened===1?'':'s'} reopened`:''}${skipped?`; ${fmtNumber(skipped)} left as they were (their provider is archived, or a hand lock keeps them)`:''}. They return to search after the next rebuild (a few minutes).`)
      setPicked(new Set());await load()}catch(e){onError?.(errText(e))}finally{setWorking('')}}
  const c=data?.counts||{},rows=data?.rows||[],can=Boolean(data?.can_manage),bySource=c.by_source||{}
  const restorable=r=>r.provider_status==='active'
  const pageIds=rows.filter(restorable).map(r=>r.id),allPicked=pageIds.length>0&&pageIds.every(id=>picked.has(id))
  const toggle=id=>setPicked(s=>{const n=new Set(s);n.has(id)?n.delete(id):n.add(id);return n})
  return <div className="m-page-stack"><section className="m-panel ar-review" data-course-archive>
    <div className="m-workspace-head"><div><h2>Archived courses</h2><p>A course the university no longer advertises, or that left the register, is archived, not held in Layer 4. It is unpublished and hidden from the lists, search, Wix, Zoho and the website; coverage and completeness do not count it (the archived count is shown beside the totals); and its pending Layer 4 items are closed with the outcome "course archived" and listed here. Restore brings a course back as it was and reopens those items. To archive one course, open it and choose Archive course….</p></div>
      <div className="m-result-count"><strong>{fmtNumber(c.archived||0)}</strong><span>archived · {fmtNumber(c.layer4_closed||0)} Layer 4 items closed</span></div></div>
    <div className="ar-tabs" role="tablist" aria-label="Why archived">
      <button role="tab" aria-selected={!source} className={!source?'active':''} onClick={()=>setSource('')}>All ({fmtNumber(c.archived||0)})</button>
      {Object.entries(COURSE_ARCHIVE_SOURCE).filter(([k])=>Number(bySource[k])>0).map(([k,l])=><button key={k} role="tab" aria-selected={source===k} className={source===k?'active':''} onClick={()=>setSource(k)} data-archive-source={k}>{l} ({fmtNumber(bySource[k])})</button>)}
    </div>
    <label className="m-searchbox"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Search course, code or provider" aria-label="Search archived courses"/></label>
    {can&&<div className="ar-bulk" data-bulk-restore><span>{picked.size?`${fmtNumber(picked.size)} selected`:'Tick courses to restore several at once'}</span>{picked.size>0&&<><Button compact variant="primary" onClick={()=>restore([...picked])} disabled={working==='bulk'}><RotateCcw size={13}/>{working==='bulk'?'Restoring…':`Restore ${fmtNumber(picked.size)}`}</Button><Button compact onClick={()=>setPicked(new Set())}>Clear</Button></>}</div>}
    {note&&<p role="status" className="ar-why">{note}</p>}
    {busy&&!data?<Loading label="Loading archived courses…"/>:<div className="cf-table-wrap"><table className="cf-table">
      <thead><tr>{can&&<th className="ar-check"><input type="checkbox" aria-label="Select all on this page" checked={allPicked} onChange={()=>setPicked(s=>{const n=new Set(s);pageIds.forEach(id=>allPicked?n.delete(id):n.add(id));return n})}/></th>}<th>Course</th><th>Provider</th><th>Why</th><th>When</th><th>Layer 4 closed</th><th></th></tr></thead>
      <tbody>{rows.length===0?<tr><td colSpan={7}>{busy?'Loading…':'No archived course matches.'}</td></tr>:rows.map(r=><React.Fragment key={r.id}><tr data-archived-course={r.id}>
          {can&&<td className="ar-check">{restorable(r)?<input type="checkbox" aria-label={`Select ${r.title}`} checked={picked.has(r.id)} onChange={()=>toggle(r.id)}/>:null}</td>}
          <td><button type="button" className="m-link" onClick={()=>navigate?.('courses',{tab:'list',id:r.id})}><strong>{r.title}</strong></button>{r.code?<span className="l3v-code"> {r.code}</span>:null}</td>
          <td>{r.provider}{r.provider_status!=='active'?<span className="ar-why"> (provider archived)</span>:null}</td>
          <td><StatusChip value="archived" tone="warning" label={COURSE_ARCHIVE_SOURCE[r.source]||'Archived'}/> <span className="ar-why">{r.reason||''}</span></td>
          <td className="ar-why">{r.at?fmtDateTime(r.at):'—'}{r.by?` · ${r.by}`:''}</td>
          <td>{(r.layer4||[]).length?<Button compact onClick={()=>setOpen(open===r.id?'':r.id)} aria-expanded={open===r.id} data-layer4-closed={r.id}>{fmtNumber(r.layer4.length)} item{r.layer4.length===1?'':'s'}</Button>:<span className="ar-why">None</span>}</td>
          <td>{can&&restorable(r)&&<Button compact onClick={()=>restore([r.id],`${r.title} restored`)} disabled={working===r.id}><RotateCcw size={13}/>{working===r.id?'Restoring…':'Restore'}</Button>}</td></tr>
        {open===r.id&&<tr className="ar-layer4"><td colSpan={7}><ul data-layer4-list>{r.layer4.map(i=><li key={i.id}><StatusChip value="superseded" tone="neutral" label="Course archived"/> {i.field_code||'review'} · closed {fmtDateTime(i.closed_at)}</li>)}</ul></td></tr>}</React.Fragment>)}</tbody>
    </table></div>}
    {Number(data?.total)>LIMIT&&<Pager offset={offset} limit={LIMIT} total={Number(data.total)} onOffset={setOffset}/>}
  </section></div>
}

// The course drawer: archiving shows what happens first (hidden everywhere, Layer 4 items closed as "course archived", not counted), then asks
// for one of a few reasons. Restore reopens the items.
export function CourseArchiveChecklist({courseId,busy:outerBusy,onDone,onError}){
  const[open,setOpen]=useState(false),[prev,setPrev]=useState(null),[reason,setReason]=useState(COURSE_ARCHIVE_REASONS[0]),[busy,setBusy]=useState(false)
  const load=async()=>{setOpen(true);setPrev(null);try{const{data,error}=await supabase.rpc('admin_course_archive_v1',{p_course_ids:[courseId],p_preview:true});if(error)throw error;setPrev(data)}catch(e){onError?.(errText(e));setOpen(false)}}
  const go=async()=>{setBusy(true);try{const{error}=await supabase.rpc('admin_course_archive_v1',{p_course_ids:[courseId],p_reason:reason,p_preview:false});if(error)throw error;setOpen(false);onDone?.()}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  if(!open)return <Button compact variant="danger" onClick={load} disabled={outerBusy}><Archive size={13}/>Archive course…</Button>
  const one=prev?.courses?.[0]
  return <div className="re-archive" data-course-archive-checklist role="group" aria-label="Archive this course">
    <strong>Archive {one?.title||'this course'}?</strong>
    {!prev?<Loading label="Checking what archiving changes…"/>:<ul>{(prev.effects||[]).map((t,i)=><li key={i}>{t}</li>)}<li data-archive-item="layer4"><b>{fmtNumber(prev.layer4_to_close||0)}</b> pending Layer 4 item{Number(prev.layer4_to_close)===1?'':'s'} will be closed as "course archived".</li>{one&&one.will!=='archive'&&<li data-archive-item="skip">This course is left as it is ({one.will==='skip_locked'?'its status is locked by hand':one.will==='skip_not_active'?'it is not active':'not found'}).</li>}</ul>}
    <label>Reason <select className="fv-input" value={reason} onChange={e=>setReason(e.target.value)} aria-label="Reason for archiving">{COURSE_ARCHIVE_REASONS.map(r=><option key={r}>{r}</option>)}</select></label>
    <div className="re-archive-actions"><Button compact variant="danger" onClick={go} disabled={busy||!prev||one?.will!=='archive'}><Archive size={13}/>{busy?'Archiving…':'Archive course'}</Button><Button compact onClick={()=>setOpen(false)} disabled={busy}><X size={13}/>Cancel</Button></div>
    <small className="l3v-code">It can be restored from Courses › Archived courses; restoring reopens its Layer 4 items.</small>
  </div>
}
