// CF-247 s1388 (Platform Admin 29 Nov 2026 23:24 and 23:27 AEDT, PC-20261129-GDAM-FULL-FIELD-EXPANSION): governed data admission (GDAM) inside the
// existing Data Delivery panel. It is not another dashboard, tab or queue. It draws public.admin_data_intake_status_v1: by domain, the records received,
// waiting for qualification, verifying, validated (proved on stored copies), admitted by the domain's existing writer, published, raised as a genuine
// Layer 4 exception, compared, held and rejected; the active producer capabilities (never a token); and the most recent records with their reason,
// evidence and writer. Domains, labels and figures come from the database (s930): nothing is typed here. Read only: no control changes anything.
import React,{useEffect,useState}from'react'
import{StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'
import{plainError}from'./lib/errors'
import{hrefFor}from'./nav-map'

const STAGE_TONE={admitted:'success',validated:'info',review:'warning',compared:'info',held:'warning',rejected:'danger',waiting_qualification:'neutral',received:'neutral',verifying:'neutral'}
const stageWord=s=>({waiting_qualification:'Waiting for qualification',validated:'Validated, admission rules deciding',review:'Layer 4 exception'}[s]||String(s||'').replaceAll('_',' ').replace(/^./,c=>c.toUpperCase()))
const COLS=[['received','Received'],['waiting_qualification','Waiting for qualification'],['verifying','Verifying'],['validated','Validated'],['admitted','Admitted'],['published','Published'],['review','Layer 4 exception'],['compared','Compared'],['held','Held'],['rejected','Rejected']]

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
