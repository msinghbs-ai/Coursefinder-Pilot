import './ui-kit.css'
// Coverage & completeness › Courses › Admission diagnostics (CF-247 s1947 Engine-AdmissionObservability, Platform Admin named approval
// 13 Dec 2026 21:45; F-OPS.07 part 2). One place to find why a course field was or was not admitted, without SQL: the sources and how fresh
// they are, every exception class with its count, oldest age, owner and retry condition, a searchable list of attempts on both writer paths
// (fast path and bulk), and one trace from capture to consumer with the queued and resolved course side by side and the signals that are
// missing. Read: public.admin_course_delivery_v1('diagnostics', args), rank 6 enforced on the server. Filter choices come from the live
// summary. Quotes and page text are never returned; exports carry the same redacted rows.
import React,{useCallback,useEffect,useState}from'react'
import{Download,RefreshCw,Search,Stethoscope}from'lucide-react'
import{supabase}from'../lib/supabase'
import{Button,Loading,SectionTitle,StatusChip}from'./kit.jsx'
import{fmtDateTime,fmtNumber}from'../lib/format.js'
import{plainError}from'../lib/errors'

const CLASS={admitted:'Admitted',unchanged:'Already held',policy_hold:'Policy hold',evidence:'Evidence or configuration',identity:'Course identity',
  no_offer:'No row offered',unfinished:'Unfinished',failure:'Failure',unclassified:'Unclassified'}
const age=s=>s==null?'unknown':s<3600?`${Math.round(s/60)} min`:s<172800?`${Math.round(s/3600)} h`:`${Math.round(s/86400)} days`
const read=async args=>{const{data,error}=await supabase.rpc('admin_course_delivery_v1',{p_section:'diagnostics',p_args:args});if(error)throw error;return data}
const csvCell=v=>{const s=v==null?'':typeof v==='object'?JSON.stringify(v):String(v);return /[",\n]/.test(s)?`"${s.replace(/"/g,'""')}"`:s}
export const toCsv=rows=>{const keys=[...new Set(rows.flatMap(r=>Object.keys(r)))];return [keys.join(','),...rows.map(r=>keys.map(k=>csvCell(r[k])).join(','))].join('\n')}
const save=(name,text,type)=>{const url=URL.createObjectURL(new Blob([text],{type}));const a=document.createElement('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000)}

function Trace({id,onClose}){
  const[t,setT]=useState(null),[err,setErr]=useState('')
  useEffect(()=>{let live=true;setT(null);setErr('');read({view:'trace',trace:id}).then(d=>live&&setT(d)).catch(e=>live&&setErr(plainError(e)));return()=>{live=false}},[id])
  if(err)return <p className="ui-fr-error" role="alert">{err}</p>
  if(!t)return <Loading label="Loading trace…"/>
  if(!t.found)return <p className="ui-sd-desc" data-diag-trace-missing>Trace {id} was not found.</p>
  const s=t.scope||{},o=t.owner||{}
  return <div className="ui-card" data-diag-trace={id}>
    <SectionTitle icon={Stethoscope} title={`Trace ${id}`} subtitle={`${t.writer==='bulk'?'Bulk path':'Fast path'} · ${s.field||''} ${s.year||''} · as of ${fmtDateTime(t.as_of)}`}
      action={<div className="ui-sd-actions"><Button compact onClick={()=>save(`admission-trace-${id.replace(':','-')}.json`,JSON.stringify(t,null,2),'application/json')}><Download size={14}/>Export trace</Button><Button compact onClick={onClose}>Close</Button></div>}/>
    <dl className="ui-pe-meta" data-diag-identity>
      <dt>Queued for</dt><dd>{s.unresolved?<StatusChip tone="warn">Unresolved course</StatusChip>:s.queued_code}</dd>
      <dt>Decided for</dt><dd data-diag-resolved>{(s.resolved_codes||[]).length?(s.resolved_codes||[]).join(', '):'no decision yet'}</dd>
      <dt>Now</dt><dd>{t.current?.state} · {t.current?.reason||'—'}{t.current?.attempts!=null?` · ${t.current.attempts} attempts`:''}</dd>
      <dt>Owner</dt><dd data-diag-owner>{o.owner} · {CLASS[o.class]||o.class}</dd>
      <dt>Why</dt><dd>{o.explanation}</dd>
      <dt>Retry when</dt><dd>{o.retry}</dd>
    </dl>
    <div className="ui-tablewrap"><table className="ui-table" data-diag-timeline><thead><tr><th>When</th><th>Stage</th><th>Detail</th></tr></thead>
      <tbody>{(t.timeline||[]).map((e,i)=>{const{stage,at,...rest}=e;return <tr key={i} data-stage={stage}><td>{at?fmtDateTime(at):'—'}</td><td>{stage}</td>
        <td className="ui-pe-code">{Object.entries(rest).filter(([,v])=>v!=null&&v!=='').map(([k,v])=>`${k}: ${typeof v==='object'?JSON.stringify(v):v}`).join(' · ')}</td></tr>})}</tbody></table></div>
    {(t.gaps||[]).length>0&&<div data-diag-gaps><p className="ui-pe-sub">Missing or limited signals</p><ul className="ui-pe-list">{t.gaps.map(g=><li key={g}>{g}</li>)}</ul></div>}
  </div>
}

export default function AdmissionDiagnostics(){
  const[sum,setSum]=useState(null),[list,setList]=useState(null),[err,setErr]=useState(''),[busy,setBusy]=useState(false),[trace,setTrace]=useState('')
  const[f,setF]=useState({course:'',field:'',class:'',owner:'',reason:'',writer:'any',offset:0})
  const load=useCallback(async(filters)=>{setBusy(true);setErr('')
    try{const args={view:'list',...filters};Object.keys(args).forEach(k=>args[k]===''&&delete args[k]);setList(await read(args))}catch(e){setErr(plainError(e))}finally{setBusy(false)}},[])
  const loadSummary=useCallback(async()=>{try{setSum(await read({view:'summary'}))}catch(e){setErr(plainError(e))}},[])
  useEffect(()=>{loadSummary();load(f)},[])// eslint-disable-line react-hooks/exhaustive-deps
  const apply=next=>{const n={...f,...next,offset:next.offset??0};setF(n);load(n)}
  const classes=sum?.classes||[]
  const opts=key=>[...new Set(classes.map(c=>c[key]).filter(Boolean))].sort()
  if(!sum&&!list)return err?<p className="ui-fr-error" role="alert">{err}</p>:<Loading label="Loading admission diagnostics…"/>
  const rows=list?.rows||[],page=list?.limit||sum?.page_size||50
  return <section className="ui-card ui-pe-panel" data-admission-diagnostics>
    <SectionTitle icon={Stethoscope} title="Admission diagnostics"
      subtitle={`Why each course field was or was not admitted, from capture to the website and Zoho. As of ${fmtDateTime(sum?.as_of)} · release ${sum?.release?.migration_head||'unknown'}`}
      action={<div className="ui-sd-actions"><Button compact onClick={()=>{loadSummary();load(f)}} disabled={busy}><RefreshCw size={14}/>Refresh</Button></div>}/>
    {err&&<p className="ui-fr-error" role="alert">{err}</p>}
    {sum&&<>
      <p className="ui-pe-sub">Sources and how fresh they are</p>
      <div className="ui-tablewrap"><table className="ui-table" data-diag-sources><thead><tr><th>Source</th><th>Latest</th><th>Kept</th></tr></thead>
        <tbody>{(sum.sources||[]).map(s=><tr key={s.source}><td>{s.source}</td><td>{s.latest?fmtDateTime(s.latest):<StatusChip tone="warn">Not recorded</StatusChip>}</td><td>{s.retention}</td></tr>)}</tbody></table></div>
      <p className="ui-pe-note" data-diag-unresolved>{fmtNumber(sum.unresolved)} queued proofs have no course yet (unresolved identity); they are counted below, never dropped.
        {(sum.scheduler_failures||[]).length>0&&` Scheduler failures in the last 24 hours (independent run log): ${sum.scheduler_failures.map(x=>`${x.job} ${fmtNumber(x.count)}`).join(', ')}.`}</p>
      <p className="ui-pe-sub">Exception classes</p>
      <div className="ui-tablewrap"><table className="ui-table" data-diag-classes><thead><tr><th>Class</th><th>Reason</th><th>Field</th><th>Path</th><th className="ui-num">Count</th><th>Oldest</th><th>Owner</th><th>Retry when</th><th></th></tr></thead>
        <tbody>{classes.slice(0,40).map((c,i)=><tr key={i} data-class={c.class}><td>{CLASS[c.class]||c.class}</td><td title={c.explanation}>{c.reason}</td><td>{c.field}</td><td>{c.writer}</td>
          <td className="ui-num">{fmtNumber(c.count)}</td><td>{age(c.oldest_age_s)}</td><td>{c.owner}</td><td>{c.retry}</td>
          <td><Button compact onClick={()=>setTrace(c.example)}>Example</Button></td></tr>)}</tbody></table></div>
    </>}
    {trace&&<Trace id={trace} onClose={()=>setTrace('')}/>}
    <p className="ui-pe-sub">Search attempts</p>
    <div className="ui-cl-form" data-diag-filters>
      <label><small>Course code</small><input className="ui-fv-input" value={f.course} onChange={e=>setF({...f,course:e.target.value})} onKeyDown={e=>e.key==='Enter'&&apply({})} aria-label="Course code"/></label>
      <label><small>Field</small><select className="ui-fv-input" value={f.field} onChange={e=>apply({field:e.target.value})} aria-label="Field"><option value="">All fields</option>{opts('field').map(x=><option key={x}>{x}</option>)}</select></label>
      <label><small>Class</small><select className="ui-fv-input" value={f.class} onChange={e=>apply({class:e.target.value})} aria-label="Class"><option value="">All classes</option>{opts('class').map(x=><option key={x} value={x}>{CLASS[x]||x}</option>)}</select></label>
      <label><small>Owner</small><select className="ui-fv-input" value={f.owner} onChange={e=>apply({owner:e.target.value})} aria-label="Owner"><option value="">All owners</option>{opts('owner').map(x=><option key={x}>{x}</option>)}</select></label>
      <label><small>Reason</small><select className="ui-fv-input" value={f.reason} onChange={e=>apply({reason:e.target.value})} aria-label="Reason"><option value="">All reasons</option>{opts('reason').map(x=><option key={x}>{x}</option>)}</select></label>
      <label><small>Path</small><select className="ui-fv-input" value={f.writer} onChange={e=>apply({writer:e.target.value})} aria-label="Writer path"><option value="any">Both paths</option><option value="fast">Fast path</option><option value="bulk">Bulk</option></select></label>
      <div className="ui-re-foot"><Button compact variant="primary" onClick={()=>apply({})} disabled={busy}><Search size={13}/>Search</Button>
        <Button compact onClick={()=>save('admission-attempts.csv',toCsv(rows),'text/csv')} disabled={!rows.length}><Download size={13}/>Export CSV</Button>
        <Button compact onClick={()=>save('admission-attempts.json',JSON.stringify(list,null,2),'application/json')} disabled={!rows.length}><Download size={13}/>Export JSON</Button></div>
    </div>
    {list&&<p className="ui-pe-note" data-diag-total>{fmtNumber(list.total)} attempts from {fmtDateTime(list.from)} to {fmtDateTime(list.until)}; showing {rows.length?f.offset+1:0} to {f.offset+rows.length}.</p>}
    <div className="ui-tablewrap"><table className="ui-table" data-diag-list><thead><tr><th>Trace</th><th>Path</th><th>Field</th><th>Course</th><th>State</th><th>Reason</th><th>Owner</th><th className="ui-num">Attempts</th><th>Updated</th></tr></thead>
      <tbody>{rows.map(r=><tr key={r.trace} data-trace={r.trace}><td><button type="button" className="ui-pe-code" onClick={()=>setTrace(r.trace)}>{r.trace}</button></td><td>{r.writer}</td><td>{r.field}</td>
        <td>{r.unresolved?<StatusChip tone="warn">Unresolved</StatusChip>:r.queued_code}</td><td>{r.state}</td><td>{r.reason||'—'}</td><td>{r.owner}</td><td className="ui-num">{r.attempts}</td><td>{fmtDateTime(r.at)}</td></tr>)}</tbody></table></div>
    <div className="ui-sd-actions">
      <Button compact disabled={busy||f.offset===0} onClick={()=>apply({offset:Math.max(0,f.offset-page)})}>Previous</Button>
      <Button compact disabled={busy||!list||f.offset+rows.length>=list.total} onClick={()=>apply({offset:f.offset+page})}>Next</Button>
    </div>
  </section>
}
