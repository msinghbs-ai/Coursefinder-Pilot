// CF-247 s1492 (Platform Admin 30 Nov 2026 23:3x AEDT, Admin issue 1293, comment 7278535643): Producer access, Platform Admin (rank 6) only. Lists every producer
// capability from public.admin_data_intake_capabilities_v1 (state, scope, uses, rotation; never a token or its hash), issues one through the existing
// public.admin_data_intake_capability_issue_v3 (DOT: issue_v2, the route that function itself accepts) and revokes through
// public.admin_data_intake_capability_revoke_v1, each with a reason. A new token is shown once on this screen, kept only in this component's memory
// until dismissed, and never stored; it goes to its holder by a secret channel. Producers, domains, limits and providers come from the database.
import React,{useEffect,useState,useCallback}from'react'
import{StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'
import{plainError}from'./lib/errors'
import{useLookups}from'./lib/lookups'

const CAP_TONE={active:'success',expired:'neutral',revoked:'danger'}
const capWord=s=>({active:'Active',expired:'Expired',revoked:'Revoked'}[s]||String(s||''))
export default function ProducerAccess({rpc}){
  const lk=useLookups()
  const[d,setD]=useState(null),[err,setErr]=useState(''),[busy,setBusy]=useState(false),[msg,setMsg]=useState('')
  const[f,setF]=useState({submitter:'',country:'',providers:[],domains:[],pkg:'',hours:'',reason:''}),[q,setQ]=useState('')
  const[issued,setIssued]=useState(null),[rev,setRev]=useState({})
  const load=useCallback((cc)=>Promise.resolve(rpc('admin_data_intake_capabilities_v1',{p_country:cc||null})).then(({data,error})=>{if(error)setErr(plainError(error));else{setErr('');setD(data)}}).catch(e=>setErr(plainError(e))),[rpc])
  useEffect(()=>{load(f.country)},[f.country])
  const set=(k,v)=>setF(x=>({...x,[k]:v}))
  const dot=f.submitter==='dot'
  const domainChoices=d?(dot?(d.dot_route?.domains||[]):(d.domains||[])):[]
  const maxProv=dot?Number(d?.dot_route?.providers||1):Number(d?.limits?.max_providers||0)
  const toggle=(k,v)=>setF(x=>{const has=x[k].includes(v);const next=has?x[k].filter(y=>y!==v):[...x[k],v];return{...x,[k]:k==='providers'&&next.length>maxProv?x[k]:next}})
  const provs=(d?.providers||[]).filter(p=>!q||String(p.name).toLowerCase().includes(q.toLowerCase()))
  const ready=f.submitter&&f.country&&f.providers.length>0&&f.domains.length>0&&f.pkg&&Number(f.hours)>0&&f.reason.trim().length>=8&&!busy
  const issue=async()=>{setBusy(true);setMsg('')
    const args=dot?{p_submitter:'dot',p_country:f.country,p_provider_id:f.providers[0],p_domains:f.domains,p_course_ids:null,p_package:f.pkg,p_any_package:true,p_hours:Number(f.hours),p_reason:f.reason.trim()}
                  :{p_submitter:f.submitter,p_country:f.country,p_provider_ids:f.providers,p_domains:f.domains,p_package:f.pkg,p_hours:Number(f.hours),p_reason:f.reason.trim()}
    try{const{data,error}=await rpc(dot?'admin_data_intake_capability_issue_v2':'admin_data_intake_capability_issue_v3',args)
      if(error)setMsg(plainError(error));else{setIssued(data);setF(x=>({...x,providers:[],pkg:'',reason:''}));load(f.country)}}
    catch(e){setMsg(plainError(e))}finally{setBusy(false)}}
  const revoke=async(id)=>{const reason=String(rev[id]||'').trim();if(reason.length<8){setMsg('A reason of at least 8 characters is needed to revoke.');return}
    setBusy(true);setMsg('')
    try{const{data,error}=await rpc('admin_data_intake_capability_revoke_v1',{p_capability_id:id,p_reason:reason})
      if(error)setMsg(plainError(error));else{setMsg(data?.revoked?'Revoked. The holder can no longer submit with it, and its rotation chain stops.':'Nothing changed: it was already revoked.');setRev(x=>({...x,[id]:''}));load(f.country)}}
    catch(e){setMsg(plainError(e))}finally{setBusy(false)}}
  const copy=()=>{try{navigator.clipboard.writeText(issued.token);setMsg('Token copied. Pass it to the holder by a secret channel only.')}catch{setMsg('Copy is not available here; select the token and copy it.')}}
  const caps=d?.capabilities||[]
  return <details className="dd-producer-access" data-dd-producer-access={d?'known':err?'unknown':'loading'}>
    <summary>Producer access (Platform Admin): {d?`${fmtNumber(caps.filter(c=>c.state==='active').length)} active of ${fmtNumber(caps.length)}`:err?'not measured':'loading…'}</summary>
    <p className="sl-sub">A producer (DOT or an S3 chat) needs a capability to submit evidence through the governed intake. Issue one only for a producer that has a package ready, scoped to its providers and domains, for the fewest hours that will do. The token is shown once, here, and is not stored; give it to the holder by a secret channel, never by email, GitHub or a log. The holder renews it by rotation before it expires; an expired or revoked capability cannot be renewed.</p>
    {err&&<p className="sl-sub" data-dd-producer-error>Not measured: {err}</p>}
    {msg&&<p className="sl-sub" role="status" data-dd-producer-msg>{msg}</p>}
    {issued&&<div className="dd-producer-issued" data-dd-producer-issued role="alert">
      <p><strong>New capability for {issued.submitter} ({issued.country}).</strong> Expires {fmtDateTime(issued.expires_at)}{issued.rotate_from?<>; the holder may rotate it from {fmtDateTime(issued.rotate_from)}</>:null}. This token is shown only now:</p>
      <p><code data-dd-producer-token style={{wordBreak:'break-all'}}>{issued.token}</code></p>
      <p><button type="button" className="cf-btn compact" onClick={copy}>Copy token</button> <button type="button" className="cf-btn compact" onClick={()=>{setIssued(null);setMsg('')}}>I have passed it on: hide the token</button></p>
    </div>}
    {caps.length>0?<table className="cf-table" data-dd-producer-caps>
      <thead><tr><th>Producer</th><th>State</th><th>Scope</th><th>Issued</th><th>Expires</th><th>Uses</th><th>Revoke</th></tr></thead>
      <tbody>{caps.map(c=><tr key={c.id} data-dd-producer-cap={c.state}>
        <td data-label="Producer"><strong>{c.submitter}</strong><br/><small title={c.id}>{String(c.id).slice(0,8)}{c.rotated_from?' (rotated)':''}</small></td>
        <td data-label="State"><StatusChip tone={CAP_TONE[c.state]||'neutral'} label={capWord(c.state)}/>{c.revoke_reason&&<><br/><small>{c.revoke_reason}</small></>}</td>
        <td data-label="Scope"><small>{c.country}; {(c.providers||[]).map(p=>p.name).join(', ')}<br/>{(c.domains||[]).join(', ')}; package {c.package}{c.any_package?'.*':''}{c.claimed_courses?`; ${fmtNumber(c.claimed_courses)} claimed courses`:''}</small></td>
        <td data-label="Issued"><small>{fmtDateTime(c.issued_at)}{c.issued_by?` by ${c.issued_by}`:''}<br/>{c.issue_reason}</small></td>
        <td data-label="Expires"><small>{fmtDateTime(c.expires_at)}{c.revoked_at?<><br/>revoked {fmtDateTime(c.revoked_at)}</>:null}</small></td>
        <td data-label="Uses"><small>{fmtNumber(Number(c.uses||0))}{c.last_used_at?<><br/>last {fmtDateTime(c.last_used_at)}</>:null}</small></td>
        <td data-label="Revoke">{c.state==='active'?<span><input className="fv-input" aria-label={`Reason to revoke ${c.submitter} ${String(c.id).slice(0,8)}`} placeholder="Reason" value={rev[c.id]||''} onChange={e=>setRev(x=>({...x,[c.id]:e.target.value}))}/> <button type="button" className="cf-btn compact" disabled={busy||String(rev[c.id]||'').trim().length<8} onClick={()=>revoke(c.id)}>Revoke</button></span>:<small>-</small>}</td>
      </tr>)}</tbody></table>:d&&<p className="sl-sub" data-dd-producer-none>No producer capability has been issued.</p>}
    {d&&<fieldset className="dd-producer-issue" data-dd-producer-form>
      <legend>Issue a capability</legend>
      <label className="cf-field-stack"><span className="cf-field-label">Producer</span>
        <select className="fv-input" value={f.submitter} onChange={e=>setF(x=>({...x,submitter:e.target.value,providers:[],domains:[]}))}>
          <option value="">Choose a producer</option>{(d.producers||[]).map(p=><option key={p} value={p}>{p}</option>)}</select></label>
      <label className="cf-field-stack"><span className="cf-field-label">Country</span>
        <select className="fv-input" value={f.country} onChange={e=>setF(x=>({...x,country:e.target.value,providers:[]}))}>
          <option value="">Choose a country</option>{(lk.countries||[]).map(c=><option key={c.code} value={c.code}>{c.name} ({c.code})</option>)}</select></label>
      {f.country&&<div className="cf-field-stack" data-dd-producer-providers><span className="cf-field-label">Providers ({fmtNumber(f.providers.length)} of at most {fmtNumber(maxProv)} chosen; {fmtNumber((d.providers||[]).length)} active in {f.country})</span>
        <input className="fv-input" placeholder="Search providers" value={q} onChange={e=>setQ(e.target.value)} aria-label="Search providers"/>
        <div style={{maxHeight:'14rem',overflowY:'auto'}}>{provs.map(p=><label key={p.id} style={{display:'block'}}><input type="checkbox" checked={f.providers.includes(p.id)} disabled={!f.providers.includes(p.id)&&f.providers.length>=maxProv} onChange={()=>toggle('providers',p.id)}/> {p.name}</label>)}</div></div>}
      {f.submitter&&<div className="cf-field-stack" data-dd-producer-domains><span className="cf-field-label">Domains</span>
        {domainChoices.map(x=><label key={x} style={{display:'inline-block',marginRight:'1rem'}}><input type="checkbox" checked={f.domains.includes(x)} onChange={()=>toggle('domains',x)}/> {x.replaceAll('_',' ')}</label>)}</div>}
      <label className="cf-field-stack"><span className="cf-field-label">Package prefix (lower-case letters, digits, dot, dash or underscore)</span>
        <input className="fv-input" value={f.pkg} onChange={e=>set('pkg',e.target.value.toLowerCase())} placeholder="for example s3-aer-rm1-au"/></label>
      <label className="cf-field-stack"><span className="cf-field-label">Hours (1 to {fmtNumber(Number(d.limits?.max_hours||0))})</span>
        <input className="fv-input" type="number" min={1} max={Number(d.limits?.max_hours||1)} value={f.hours} onChange={e=>set('hours',e.target.value)}/></label>
      <label className="cf-field-stack"><span className="cf-field-label">Reason (who it is for and why; at least 8 characters)</span>
        <input className="fv-input" value={f.reason} onChange={e=>set('reason',e.target.value)}/></label>
      <p><button type="button" className="cf-btn compact" disabled={!ready} onClick={issue} data-dd-producer-issue>{busy?'Issuing…':'Issue capability'}</button></p>
    </fieldset>}
  </details>
}
