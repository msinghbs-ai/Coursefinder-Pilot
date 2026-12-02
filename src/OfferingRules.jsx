// CF-247 s1534 (2 Dec 2026, S1-Build; missing intakes Step 1 v3, brief §7.3, §7.4): Provider policies › Course start rules.
// A university-wide statement of when its courses start (for example "undergraduate and postgraduate coursework degrees for international students
// commence in Semester 1 and Semester 2"), found on its own site with its quote, the periods it names and its explicit scope. A Platform Admin approves
// or rejects each one (public.admin_intake_offering_decide_v1). Approval adds one intake per named period to the in-scope courses that have none and are
// not locked; the approved calendar dates them. Read: public.admin_intake_offering_rules_read_v1 (Pipeline Operator and above).
import React,{useEffect,useRef,useState}from'react'
import{supabase}from'./lib/supabase'
import{Button,StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'

const LEVELS={undergraduate:'Undergraduate',postgraduate:'Postgraduate coursework',all:'All coursework'}
const n=v=>v==null?'—':fmtNumber(v)

export default function OfferingRules({country='',provider=null}={}){
  const[d,setD]=useState(null),[err,setErr]=useState(''),[busy,setBusy]=useState(false),[note,setNote]=useState(''),[show,setShow]=useState('waiting')
  const lock=useRef(false)
  const run=async fn=>{if(lock.current)return;lock.current=true;setBusy(true);setErr('')
    try{await fn()}catch(e){setErr(e?.message||'Request failed.')}finally{lock.current=false;setBusy(false)}}
  const load=()=>run(async()=>{const{data,error}=await supabase.rpc('admin_intake_offering_rules_read_v1',{});if(error)throw error;setD(data)})
  useEffect(()=>{load()},[])
  const decide=(x,action)=>{
    const text=action==='approve'?`Approve this start rule for ${x.provider}? ${n(x.plan?.write)} courses with no intake get ${(x.periods||[]).join(' and ')} (dated from the approved calendar). Locked courses are not changed.`:`Reject this start rule for ${x.provider}?`
    if(!window.confirm(text))return
    run(async()=>{const{data,error}=await supabase.rpc('admin_intake_offering_decide_v1',{p_id:x.id,p_action:action,p_note:null});if(error)throw error
      const a=data?.applied||{};setNote(action==='approve'?`Approved. Admitted ${n(a.admitted||0)}; locked ${n(a.locked||0)}; already had an intake ${n(a.has_intake||0)}; out of scope ${n(a.out_of_scope||0)}.`:'Rejected.')
      const r=await supabase.rpc('admin_intake_offering_rules_read_v1',{});if(r.error)throw r.error;setD(r.data)})}
  if(!d)return<section className="m-panel fs-panel" data-offering-rules>{err?<p className="fr-error" role="alert">{err}</p>:<p role="status">Loading course start rules…</p>}</section>
  const all=(d.rules||[]).filter(x=>(!country||x.country===country)&&(!provider||x.provider_id===provider.id))
  const list=all.filter(x=>show==='all'||(show==='waiting'?x.status==='proposed':x.status!=='proposed'))
  const can=Boolean(d.can_decide)&&!busy
  return<section className="m-panel fs-panel" data-offering-rules>
    <p className="sd-desc">University-wide statements of when courses start, read from each university's own site with the quote, the periods named and an explicit scope.
      Approval adds one intake per period to courses in scope that have none; the approved academic calendar gives the dates. Locked courses are never changed, and 5% of the courses admitted go to Layer 4 for an audit.</p>
    <div className="fs-bar"><label><small>Show</small><select className="fv-filter" value={show} onChange={e=>setShow(e.target.value)} aria-label="Show start rules">
      <option value="waiting">Waiting ({n(all.filter(x=>x.status==='proposed').length)})</option><option value="decided">Decided ({n(all.filter(x=>x.status!=='proposed').length)})</option><option value="all">All ({n(all.length)})</option></select></label>
      <Button compact onClick={load} disabled={busy}>Refresh</Button></div>
    {err&&<p className="fr-error" role="alert">{err}</p>}{note&&<p className="sd-desc" role="status">{note}</p>}
    {!list.length?<p className="sd-desc">{show==='waiting'?'Nothing is waiting for approval.':'Nothing here yet.'}</p>:
    <div className="cf-table-wrap"><table className="cf-table" data-offering-list><thead><tr><th>University</th><th>What the page says</th><th>Periods</th><th>Scope</th><th>Will be added</th><th>Decision</th></tr></thead>
      <tbody>{list.map(x=><tr key={x.id} data-offering={x.id}>
        <td><a className="cf-link" href={`#providers?id=${x.provider_id}`}>{x.provider}</a><div className="sd-desc"><a className="cf-link" href={x.url} target="_blank" rel="noreferrer">Source page ↗</a></div></td>
        <td><blockquote className="intake-evidence">{x.quote}</blockquote></td>
        <td>{(x.periods||[]).join(', ')}</td>
        <td>{(x.levels||[]).map(l=>LEVELS[l]||l).join(', ')} · {x.audience==='all'?'all students':'international students'}{x.campus?.length?` · ${x.campus.join(', ')} campus`:''}</td>
        <td>{n(x.plan?.write)}{x.apply_summary?.admitted!=null&&<small className="sd-desc"> · {n(x.apply_summary.admitted)} admitted</small>}</td>
        <td>{x.status!=='proposed'?<><StatusChip tone={x.status==='approved'?'success':'neutral'} label={x.status==='approved'?'Approved':x.status==='rejected'?'Rejected':'Closed'}/>{x.decided_at&&<small className="sd-desc">{fmtDateTime(x.decided_at)}</small>}</>
          :can?<div className="sd-actions"><Button compact variant="primary" onClick={()=>decide(x,'approve')}>Approve</Button><Button compact onClick={()=>decide(x,'reject')}>Reject</Button></div>
          :<StatusChip tone="warning" label="Waiting for a Platform Admin"/>}</td></tr>)}</tbody></table></div>}
  </section>
}
