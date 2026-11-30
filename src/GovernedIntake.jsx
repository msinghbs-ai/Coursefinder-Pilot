// CF-247 s1388 (Platform Admin 29 Nov 2026 23:24 and 23:27 AEDT, PC-20261129-GDAM-FULL-FIELD-EXPANSION): governed data admission (GDAM) inside the
// existing Data Delivery panel. It is not another dashboard, tab or queue. It draws public.admin_data_intake_status_v1: by domain, the records received,
// waiting for qualification, verifying, validated (proved on stored copies), admitted by the domain's existing writer, published, raised as a genuine
// Layer 4 exception, compared, held and rejected; the active producer capabilities (never a token); and the most recent records with their reason,
// evidence and writer. Domains, labels and figures come from the database (s930): nothing is typed here. Read only: no control changes anything.
// s1470 (Platform Admin PC-20261130-1621-ORDERED-OUTCOME): the s1406 read-back, in the same panel and the same read (its `readback` key). It keeps four
// facts apart: a module is REGISTERED, a RECEIPT is logged, an ADMISSION is an active record (it can still wait for a Layer 4 decision) and PUBLICATION is
// the provider switch, the course and the consumer document, each shown with its own status and never read as another.
import React,{useEffect,useState}from'react'
import{StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'
import{plainError}from'./lib/errors'
import{hrefFor}from'./nav-map'
import ProducerAccess from'./ProducerAccess' // s1492: Platform Admin producer access (its own reads and actions)

const STAGE_TONE={published:'success',proposed:'info',admitted:'success',validated:'info',review:'warning',compared:'info',held:'warning',rejected:'danger',waiting_qualification:'neutral',received:'neutral',verifying:'neutral'}
const stageWord=s=>({waiting_qualification:'Waiting for qualification',validated:'Validated, admission rules deciding',review:'Layer 4 exception'}[s]||String(s||'').replaceAll('_',' ').replace(/^./,c=>c.toUpperCase()))
const COLS=[['received','Received'],['waiting_qualification','Waiting for qualification'],['verifying','Verifying'],['validated','Validated'],['admitted','Admitted'],['published','Published'],['review','Layer 4 exception'],['compared','Compared'],['held','Held'],['rejected','Rejected']]

// s1470: the read-back. Stage counts arrive as "submitter/domain/stage" keys; every figure and word below is read from the database.
const RB_STAGES=['received','held','rejected','compared','proposed','admitted','published']
const sumStage=(stages,...names)=>Object.entries(stages||{}).reduce((n,[k,v])=>names.includes(k.slice(k.lastIndexOf('/')+1))?n+Number(v||0):n,0)
const pubTone=v=>v==='published'?'success':'neutral'
const pubWord=v=>v?String(v).replaceAll('_',' ').replace(/^./,c=>c.toUpperCase()):'Not held'
function ReadBack({rb}){
  if(!rb)return null
  const stages=rb.stages||{},modules=rb.modules||[],traces=rb.traces||[],lin=rb.lineage||{},l4=rb.layer4||{}
  const receipts=Number(rb.receipts||0),native=Number(rb.native_receipts||0),admitted=sumStage(stages,'admitted','published'),published=sumStage(stages,'published')
  const pairs=[...new Set(Object.keys(stages).map(k=>k.slice(0,k.lastIndexOf('/'))))].sort()
  const seen=[...new Set(Object.keys(stages).map(k=>k.slice(k.lastIndexOf('/')+1)))]
  const cols=[...RB_STAGES.filter(c=>seen.includes(c)),...seen.filter(c=>!RB_STAGES.includes(c)).sort()]
  const faults=Object.entries(lin.faults||{})
  return <div data-dd-gdam-readback="known">
    <h5>Read-back: what the database holds for each receipt</h5>
    <p className="sl-sub">Four facts, kept apart. A module is <strong>registered</strong>; a <strong>receipt</strong> is a submission the platform logged; an <strong>admission</strong> is an active record, which can still wait for a Layer 4 decision; <strong>publication</strong> is whether the course is published for consumers, shown below as the provider switch, the course and the consumer document, each with its own status. Read at {fmtDateTime(rb.checked_at)}.</p>
    <ul data-dd-gdam-facts>
      <li data-dd-gdam-fact="registered"><strong>Registered native modules:</strong> {modules.length?modules.map(m=><span key={m.module_key}>{m.module_key} ({m.layer}, {(m.domains||[]).join(', ')}, {m.enabled?'enabled':'not enabled'}) </span>):'none'}</li>
      <li data-dd-gdam-fact="receipts"><strong>Receipts:</strong> {fmtNumber(receipts)} logged: {fmtNumber(native)} from a registered native module, {fmtNumber(Math.max(0,receipts-native))} structured producer submissions.</li>
      <li data-dd-gdam-fact="admitted"><strong>Admitted (an active record exists):</strong> {fmtNumber(admitted)}. Of the receipts with an active record, {fmtNumber(Number(l4.pending||0))} wait for a Layer 4 decision and {fmtNumber(Number(l4.decided||0))} have one.</li>
      <li data-dd-gdam-fact="published"><strong>Published for consumers:</strong> {fmtNumber(published)} of {fmtNumber(receipts)} receipts.</li>
      <li data-dd-gdam-fact="lineage"><strong>Layer 1 register lineage:</strong> {fmtNumber(Number(lin.current||0))} current and {fmtNumber(Number(lin.superseded||0))} superseded observations; {faults.length?<>faults: {faults.map(([k,v])=>`${k.replaceAll('_',' ')} ${fmtNumber(Number(v))}`).join(', ')}</>:'no faults'}; {fmtNumber(Number(lin.duplicate_current||0))} duplicate current.</li>
    </ul>
    {pairs.length>0&&<table className="cf-table" data-dd-gdam-stages>
      <thead><tr><th>Producer / domain</th>{cols.map(c=><th key={c}>{stageWord(c)}</th>)}</tr></thead>
      <tbody>{pairs.map(pr=><tr key={pr} data-dd-gdam-pair={pr}><td data-label="Producer / domain">{pr}</td>{cols.map(c=><td key={c} data-label={stageWord(c)}>{fmtNumber(Number(stages[`${pr}/${c}`]||0))}</td>)}</tr>)}</tbody></table>}
    {traces.length>0&&<details data-dd-gdam-traces><summary>Newest {fmtNumber(traces.length)} of {fmtNumber(receipts)} receipts traced to publication</summary>
      <table className="cf-table">
        <thead><tr><th>Updated</th><th>Producer and domain</th><th>Course</th><th>Stage reached</th><th>Module</th><th>Layer 4</th><th>Provider switch</th><th>Course</th><th>Consumer document</th></tr></thead>
        <tbody>{traces.map(t=><tr key={t.item_id} data-dd-gdam-trace={t.stage}>
          <td data-label="Updated">{fmtDateTime(t.updated_at)}</td>
          <td data-label="Producer and domain">{t.submitter}<br/><small>{t.domain}</small></td>
          <td data-label="Course">{t.course_id?<a className="cf-link" href={hrefFor('courses','',{id:t.course_id})}>{t.course_code||'Course'}</a>:'-'}<br/><small>{t.provider}</small></td>
          <td data-label="Stage reached"><StatusChip tone={STAGE_TONE[t.stage]||'neutral'} label={stageWord(t.stage)}/><br/><small>{t.reason}</small>{t.canonical_rows>0&&<><br/><small>{fmtNumber(t.canonical_rows)} active record{t.canonical_rows===1?'':'s'}</small></>}</td>
          <td data-label="Module"><small>{t.native?'Registered native module':t.module_registered?'Registered module':'Structured producer, not a native module'}</small></td>
          <td data-label="Layer 4"><small>{t.layer4_status?pubWord(t.layer4_status):'No item'}</small></td>
          <td data-label="Provider switch"><StatusChip tone={pubTone(t.provider_status)} label={pubWord(t.provider_status)}/></td>
          <td data-label="Course"><StatusChip tone={pubTone(t.course_status)} label={pubWord(t.course_status)}/></td>
          <td data-label="Consumer document"><StatusChip tone={pubTone(t.document_status)} label={pubWord(t.document_status)}/>{t.document_status&&t.document_refreshed_after_receipt===false&&<><br/><small>not refreshed since the receipt</small></>}</td>
        </tr>)}</tbody></table></details>}
  </div>
}

export default function GovernedIntake({rpc,rank=0}){
  const[o,setO]=useState(null),[err,setErr]=useState('')
  useEffect(()=>{let live=true;if(rank<3)return
    Promise.resolve(rpc('admin_data_intake_status_v1',{})).then(({data,error})=>{if(!live)return;if(error)setErr(plainError(error));else setO(data)}).catch(e=>{if(live)setErr(plainError(e))})
    return()=>{live=false}},[rank])
  if(rank<3)return null
  const head=<h4>Governed data admission (GDAM): producer submissions</h4>
  if(err)return <section className="dd-recognition" data-dd-gdam="unknown">{head}<p className="sl-sub">Not measured: {err}</p></section>
  if(!o)return <section className="dd-recognition" data-dd-gdam="loading">{head}<p className="sl-sub">Loading…</p></section>
  const domains=o.domains||[],producers=o.producers||[],recent=o.recent||[]
  return <section className="dd-recognition" data-dd-gdam="known">{head}
    <p className="sl-sub">Authorised producers submit candidates with quotes; each quote is proved on the platform&rsquo;s stored copy of the course page, then the field&rsquo;s existing writer admits it when every rule passes (identity, bound page, value in the quote, manual locks, no overwrite). Layer 4 sees only genuine exceptions. A domain opens for automatic admission when its adapter is qualified and released in Settings &rsaquo; Pipeline settings (structured_intake.released_domains). Read at {fmtDateTime(o.at)}.</p>
    <table className="cf-table" data-dd-gdam-domains>
      <thead><tr><th>Domain</th><th>Writer</th>{COLS.map(([k,l])=><th key={k}>{l}</th>)}</tr></thead>
      <tbody>{domains.map(d=><tr key={d.domain} data-dd-gdam-domain={d.domain}>
        <td data-label="Domain"><strong>{d.label}</strong> <StatusChip tone={d.open?'success':'neutral'} label={d.open?'Open':'Held for qualification'}/></td>
        <td data-label="Writer"><small>{d.writer}</small></td>
        {COLS.map(([k,l])=><td key={k} data-label={l} data-dd-gdam-count={k}>{fmtNumber(Number(d[k]||0))}</td>)}
      </tr>)}</tbody></table>
    <p className="sl-sub" data-dd-gdam-producers>{producers.length?<>Active producer access: {producers.map(p=><span key={p.capability_id}>{p.submitter} ({p.country}, {fmtNumber(p.providers)} provider{p.providers===1?'':'s'}, {(p.domains||[]).join(', ')}; expires {fmtDateTime(p.expires_at)}{p.rotated?', rotated by its holder':''}{p.last_used_at?`; last used ${fmtDateTime(p.last_used_at)}`:''}) </span>)}</>:'No producer holds active access now.'}</p>
    {rank>=6&&<ProducerAccess rpc={rpc}/>}
    <ReadBack rb={o.readback}/>
    {recent.length>0&&<details data-dd-gdam-recent><summary>Most recent records ({fmtNumber(recent.length)})</summary>
      <table className="cf-table">
        <thead><tr><th>Updated</th><th>Producer and batch</th><th>Domain</th><th>Course</th><th>Status</th><th>Reason</th><th>Evidence</th></tr></thead>
        <tbody>{recent.map(r=><tr key={r.item_id} data-dd-gdam-item={r.stage}>
          <td data-label="Updated">{fmtDateTime(r.updated_at)}<br/><small>received {fmtDateTime(r.received_at)}</small></td>
          <td data-label="Producer and batch">{r.submitter}<br/><small>{r.batch}</small></td>
          <td data-label="Domain">{r.domain}</td>
          <td data-label="Course">{r.course_id?<a className="cf-link" href={hrefFor('courses','',{id:r.course_id})}>{r.course_code||'Course'}</a>:'-'}<br/><small>{r.provider}</small></td>
          <td data-label="Status"><StatusChip tone={STAGE_TONE[r.stage]||'neutral'} label={stageWord(r.stage)}/>{r.published&&<> <StatusChip tone="success" label="Published"/></>}</td>
          <td data-label="Reason"><small>{r.reason}</small>{r.writer&&<><br/><small>{r.writer} ({r.extractor})</small></>}</td>
          <td data-label="Evidence"><small>{(r.evidence_ids||[]).length?`${fmtNumber(r.evidence_ids.length)} stored cop${r.evidence_ids.length===1?'y':'ies'}`:'none'}</small>{r.review_item_id&&<><br/><a className="cf-link" href={hrefFor('layer4','inbox')} title={r.review_item_id}>Layer 4 Inbox</a></>}</td>
        </tr>)}</tbody></table></details>}
  </section>
}
