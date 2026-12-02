// CF-247 s1534 (2 Dec 2026, S1-Build; missing intakes Step 1 v3, brief §7.5): Layer 2/3 › Operations › Process results › "Missing intakes by reason".
// Read only: public.admin_intakes_absence_summary_v1 (Curator and above). Classes of the courses whose intakes were skipped, the evidence-location
// queue by state and location, the probe results of the last 24 hours by reason code, the day's Firecrawl credits, and the 15-provider pilot.
// Proposed start rules are decided on Provider policies › Course start rules (Platform Admin).
import React,{useEffect,useRef,useState}from'react'
import{supabase}from'./lib/supabase'
import{Button,StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'

export const ABSENCE_CLASS={
  provider_data_elsewhere:'The university publishes intakes elsewhere',
  provider_source_unread:'The university\'s calendar is not read yet',
  true_absence:'Calendar read, nothing to locate yet',
  extraction_refinement:'The page names no start month',
  source_policy_narrow:'No allowed source',
  unclassified:'Another reason (for example a wrong course page)',
}
export const REASON_CODE={
  proposed:'Start rule proposed',no_source:'No source found',robots_blocked:'Blocked by robots.txt',http_403:'Refused (403)',
  http_429_or_timeout:'Rate limit or time-out',identity_unresolved:'No verified website',parser_miss:'Read, no start pattern',
  locked_field:'Locked by hand',layer4_pending:'Waiting in Layer 4',zero_progress_stall:'Stopped by the time limit',
  lease_expired:'Lease expired',fencing_rejected:'Result refused (lease lost)',build_or_ci_error:'Worker error',
}
const n=v=>v==null?'—':fmtNumber(v)
const label=v=>String(v||'—').replaceAll('_',' ')

export default function MissingIntakesCard(){
  const[d,setD]=useState(null),[err,setErr]=useState(''),[busy,setBusy]=useState(false)
  const lock=useRef(false)
  const load=async()=>{if(lock.current)return;lock.current=true;setBusy(true);setErr('')
    try{const{data,error}=await supabase.rpc('admin_intakes_absence_summary_v1',{});if(error)throw error;setD(data)}
    catch(e){setErr(e?.message||'Request failed. Check access and refresh.')}finally{lock.current=false;setBusy(false)}}
  useEffect(()=>{load()},[])
  if(!d)return<section className="intake-course" aria-label="Missing intakes by reason">{err?<p role="alert">{err}</p>:<p role="status">Loading missing intakes…</p>}</section>
  const classes=Object.entries(d.classes||{}).sort((a,b)=>Number(b[1]?.courses||0)-Number(a[1]?.courses||0))
  const runs=Object.entries(d.runs_24h||{}).sort((a,b)=>Number(b[1])-Number(a[1]))
  return<section className="intake-course mi-card" aria-label="Missing intakes by reason" data-testid="missing-intakes-card">
    <h3>Missing intakes by reason</h3>
    <p>Courses whose own page does not say when they start, grouped by why. The platform looks for where each university publishes its start pattern
      (an international apply page, an admissions page, a handbook or its calendar) and proposes a university-wide rule with its quote. Nothing is admitted until a
      Platform Admin approves the rule on Provider policies › Course start rules; locked courses are never changed. Computed {fmtDateTime(d.computed_at)}.</p>
    <div className="intake-actions"><Button compact disabled={busy} onClick={load}>Refresh</Button></div>
    <div className="intake-table-scroll"><table className="cf-table" data-mi-classes>
      <thead><tr><th>Reason</th><th>Courses</th><th>Universities</th></tr></thead>
      <tbody>{classes.map(([k,v])=><tr key={k} data-class={k}><td>{ABSENCE_CLASS[k]||label(k)}</td><td>{n(v?.courses)}</td><td>{n(v?.providers)}</td></tr>)}</tbody></table></div>
    <h4>Where the start pattern is published (queue)</h4>
    <div className="intake-table-scroll"><table className="cf-table" data-mi-queue>
      <thead><tr><th>State</th><th>Location</th><th>Outcome</th><th>Universities</th></tr></thead>
      <tbody>{(d.queue||[]).map((q,i)=><tr key={i}><td>{label(q.state)}</td><td>{label(q.evidence_location)}</td><td>{label(q.outcome)}</td><td>{n(q.providers)}</td></tr>)}</tbody></table></div>
    <p>Evidence in the last 24 hours: {n(d.events_24h)} · waiting to be released: {n(d.unprocessed_events)} · Firecrawl credits today: {n(Number(d.fc_credits_today||0))}</p>
    {runs.length>0&&<><h4>Probe results in the last 24 hours</h4>
      <p className="mi-runs">{runs.map(([k,v])=><span key={k} data-reason={k}><StatusChip tone={k==='proposed'?'green':'neutral'} label={`${REASON_CODE[k]||label(k)} ${n(v)}`}/> </span>)}</p></>}
    <h4>Pilot: 15 universities</h4>
    <div className="intake-table-scroll"><table className="cf-table" data-mi-pilot>
      <thead><tr><th>University</th><th>State</th><th>Location</th><th>Outcome</th><th>Tries</th><th>Rules proposed</th><th>Courses admitted</th></tr></thead>
      <tbody>{(d.pilot||[]).map(p=><tr key={p.provider_id}><td><a className="cf-link" href={`#providers?id=${p.provider_id}`}>{p.name}</a></td><td>{label(p.state)}</td>
        <td>{label(p.evidence_location)}</td><td>{label(p.outcome)}</td><td>{n(p.attempts)}</td><td>{n(p.proposals)}</td><td>{n(p.admitted)}</td></tr>)}</tbody></table></div>
    {err&&<p role="alert">{err}</p>}
  </section>
}
