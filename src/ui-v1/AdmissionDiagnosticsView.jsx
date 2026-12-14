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
import{CLASS,age,identity,toCsv}from'./admissionDiagnostics.js'

const read=async args=>{const{data,error}=await supabase.rpc('admin_course_delivery_v1',{p_section:'diagnostics',p_args:args});if(error)throw error;return data}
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
      <dt>Queued for</dt><dd>{s.unresolved?<StatusChip tone="warning" label="Unresolved course"/>:s.queued_code}</dd>
      <dt>Decided for</dt><dd data-diag-resolved data-identity={identity(s)}>{(s.resolved_codes||[]).length?(s.resolved_codes||[]).join(', '):'no decision yet'}{identity(s)==='differs'&&<StatusChip tone="warning" label="Another course"/>}</dd>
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
  // s1950: a search freezes its window (from, until); Next and Previous move by the last row shown (time, trace), so each row of the
  // cohort is shown once however many arrive meanwhile. cursors[i] is the cursor that opened page i.
  const[win,setWin]=useState(null),[cursors,setCursors]=useState([null]),[cohort,setCohort]=useState(null)
  const listArgs=(filters,w,cur,limit)=>{const args={view:'list',...filters,...(w?{from:w.from,until:w.until}:{}),...(cur?{after_at:cur.at,after_trace:cur.trace}:{}),...(limit?{limit}:{})}
    delete args.offset;Object.keys(args).forEach(k=>args[k]===''&&delete args[k]);return args}
  const load=useCallback(async(filters,w=null,cur=null)=>{setBusy(true);setErr('')
    try{const data=await read(listArgs(filters,w,cur));setList(data);if(!w)setWin({from:data.from,until:data.until})}catch(e){setErr(plainError(e))}finally{setBusy(false)}},[])
  const exportCohort=async kind=>{setBusy(true);setErr('')
    try{const all=[];let cur=null
      for(;;){const data=await read(listArgs(f,win,cur,200));const r=data.rows||[];all.push(...r);if(!r.length||all.length>=data.total)break;cur=r[r.length-1]}
      const out={from:win?.from,until:win?.until,filters:f,total:all.length,rows:all}
      kind==='csv'?save('admission-cohort.csv',toCsv(all),'text/csv'):save('admission-cohort.json',JSON.stringify(out,null,2),'application/json')}
    catch(e){setErr(plainError(e))}finally{setBusy(false)}}
  const traceCohort=async(after=0)=>{setBusy(true);setErr('')
    try{const args={view:'cohort',field:f.field,reason:f.reason,from:win?.from,until:win?.until,after_id:after||''};Object.keys(args).forEach(k=>(args[k]===''||args[k]==null)&&delete args[k])
      setCohort(await read(args))}catch(e){setErr(plainError(e))}finally{setBusy(false)}}
  const loadSummary=useCallback(async()=>{try{setSum(await read({view:'summary'}))}catch(e){setErr(plainError(e))}},[])
  useEffect(()=>{loadSummary();load(f)},[])// eslint-disable-line react-hooks/exhaustive-deps
  const apply=next=>{const n={...f,...next,offset:0};setF(n);setCursors([null]);setCohort(null);load(n)}
  const page_to=i=>{const n={...f,offset:i*page};setF(n);load(n,win,cursors[i])}
  const classes=sum?.classes||[]
  const opts=key=>[...new Set(classes.map(c=>c[key]).filter(Boolean))].sort()
  if(!sum&&!list)return err?<p className="ui-fr-error" role="alert">{err}</p>:<Loading label="Loading admission diagnostics…"/>
  const rows=list?.rows||[],page=list?.limit||sum?.page_size||50,pageNo=Math.round(f.offset/page)
  return <section className="ui-card ui-pe-panel" data-admission-diagnostics>
    <SectionTitle icon={Stethoscope} title="Admission diagnostics"
      subtitle={`Why each course field was or was not admitted, from capture to the website and Zoho. As of ${fmtDateTime(sum?.as_of)} · release ${sum?.release?.migration_head||'unknown'}`}
      action={<div className="ui-sd-actions"><Button compact onClick={()=>{loadSummary();apply({})}} disabled={busy}><RefreshCw size={14}/>Refresh</Button></div>}/>
    {err&&<p className="ui-fr-error" role="alert">{err}</p>}
    {sum&&<>
      <p className="ui-pe-sub">Sources and how fresh they are</p>
      <div className="ui-tablewrap"><table className="ui-table" data-diag-sources><thead><tr><th>Source</th><th>Latest</th><th>Kept</th></tr></thead>
        <tbody>{(sum.sources||[]).map(s=><tr key={s.source}><td>{s.source}</td><td>{s.latest?fmtDateTime(s.latest):<StatusChip tone="warning" label="Not recorded"/>}</td><td>{s.retention}</td></tr>)}</tbody></table></div>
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
        <Button compact onClick={()=>exportCohort('csv')} disabled={busy||!rows.length}><Download size={13}/>Export cohort CSV</Button>
        <Button compact onClick={()=>exportCohort('json')} disabled={busy||!rows.length}><Download size={13}/>Export cohort JSON</Button>
        <Button compact onClick={()=>traceCohort(0)} disabled={busy||!win}><Stethoscope size={13}/>Trace cohort</Button></div>
    </div>
    {list&&<p className="ui-pe-note" data-diag-total>{fmtNumber(list.total)} attempts from {fmtDateTime(list.from)} to {fmtDateTime(list.until)} (fixed until you search again); showing {rows.length?f.offset+1:0} to {f.offset+rows.length}. Export takes the whole cohort, not just this page.</p>}
    {cohort&&<div data-diag-cohort>
      <p className="ui-pe-sub">Where each key stopped (first failed check), {fmtNumber(cohort.size)} keys{cohort.filters?.field?` · ${cohort.filters.field}`:''}{cohort.filters?.reason?` · ${cohort.filters.reason}`:''}; {fmtNumber(cohort.repeated)} offered more than once</p>
      <div className="ui-tablewrap"><table className="ui-table" data-diag-cohort-why><thead><tr><th>First failed check</th><th>Why</th><th className="ui-num">Keys</th><th className="ui-num">Repeated</th><th></th></tr></thead>
        <tbody>{(cohort.by_why||[]).map((w,i)=><tr key={i} data-first-failed={w.first_failed}><td>{w.first_failed}</td><td>{w.why}</td><td className="ui-num">{fmtNumber(w.count)}</td><td className="ui-num">{fmtNumber(w.repeated)}</td>
          <td><Button compact onClick={()=>setTrace(w.example)}>Example</Button></td></tr>)}</tbody></table></div>
      <div className="ui-sd-actions"><Button compact disabled={busy||!cohort.size||cohort.size<cohort.limit} onClick={()=>traceCohort(cohort.next_after_id)}>Next part</Button>
        <Button compact onClick={()=>save('admission-cohort-trace.json',JSON.stringify(cohort,null,2),'application/json')}><Download size={13}/>Export trace JSON</Button></div>
    </div>}
    <div className="ui-tablewrap"><table className="ui-table" data-diag-list><thead><tr><th>Trace</th><th>Path</th><th>Field</th><th>Course</th><th>State</th><th>Reason</th><th>Owner</th><th className="ui-num">Attempts</th><th>Updated</th></tr></thead>
      <tbody>{rows.map(r=><tr key={r.trace} data-trace={r.trace}><td><button type="button" className="ui-pe-code" onClick={()=>setTrace(r.trace)}>{r.trace}</button></td><td>{r.writer}</td><td>{r.field}</td>
        <td>{r.unresolved?<StatusChip tone="warning" label="Unresolved"/>:r.queued_code}</td><td>{r.state}</td><td>{r.reason||'—'}</td><td>{r.owner}</td><td className="ui-num">{r.attempts}</td><td>{fmtDateTime(r.at)}</td></tr>)}</tbody></table></div>
    <div className="ui-sd-actions">
      <Button compact disabled={busy||pageNo===0} onClick={()=>page_to(pageNo-1)}>Previous</Button>
      <Button compact disabled={busy||!list||!rows.length||f.offset+rows.length>=list.total} onClick={()=>{const last=rows[rows.length-1];setCursors(c=>{const n=c.slice(0,pageNo+1);n[pageNo+1]={at:last.at,trace:last.trace};return n});const n={...f,offset:(pageNo+1)*page};setF(n);load(n,win,{at:last.at,trace:last.trace})}}>Next</Button>
    </div>
  </section>
}
