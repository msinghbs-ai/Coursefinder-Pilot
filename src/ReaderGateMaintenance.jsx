// CF-247 s2003 UI-ReaderGateMaintenance, part 1 (v7.4.3, Platform Admin approval by name, admin PR 3498): Layer 2/3 › Reader & gate maintenance.
// One view across a maintenance cohort (for example the AU53 board): each university's course-level fields for the reporting year, the first failed
// stage of every open key by category, who owns it, whether a configuration draft could address it, the active module version, the rule layers and
// when the gap controller last checked it. Reads public.admin_reader_gate_maintenance_v1 (Pipeline Operator role or above, checked on the server).
// The cohort list comes from the database. A failed summary never hides a university: picking one reads that university alone.
// CF-247 s2020 (PC-V743-FIELD-OWNERS): approved names Field Configuration, Field Profile, Extraction Rules, Acceptance Rules, Protected Checks,
// Configuration Review, Activation and Admission Results; Protected Checks are shown on their own.
// CF-247 s2019 (PC-V743-CONFIG-FIRST item 8): with one university and one field picked, the field's effective configuration is shown beside the table
// (public.admin_reader_gate_field_config_v1): the active mapping content and D74 rules fingerprint, versions with their qualifications, every rule
// the field reads with the layer it is inherited from, the latest failed comparisons, read recovery and module activations and rollbacks.
import React,{useEffect,useMemo,useRef,useState}from'react'
import{supabase}from'./lib/supabase'
import{Button,StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'

const CATEGORY_LABEL={missing_evidence:'Missing evidence',reader_interpretation:'Reader interpretation',gate_interpretation:'Gate interpretation',
  identity_conflict:'Identity conflict',unsupported_capability:'Unsupported capability',protected_hold:'Protected hold',publication_failure:'Publication failure',
  technical_failure:'Technical failure',dependency:'Waiting on another field',unread:'Not read yet',absent_on_page:'Not on the page',not_offered:'Not offered',
  filled:'Filled',unclassified:'Unclassified'}
const STATE_LABEL={complete:'Complete',configuration_gap:'Configuration gap',blocked_elsewhere:'Blocked elsewhere',no_record:'No record'}
const STATE_TONE={complete:'green',configuration_gap:'warning',blocked_elsewhere:'neutral',no_record:'neutral'}
const n=v=>v==null?'—':fmtNumber(v)
const rpc=async(name,args)=>{const{data,error}=await supabase.rpc(name,args);if(error)throw error;return data}

export default function ReaderGateMaintenance({onError}){
  const[cohort,setCohort]=useState(''),[provider,setProvider]=useState(''),[field,setField]=useState('')
  const[d,setD]=useState(null),[err,setErr]=useState(''),[busy,setBusy]=useState(false),[members,setMembers]=useState([]),[cohorts,setCohorts]=useState([])
  const seq=useRef(0)
  // the cohorts and members come from their own light read, so a failed summary never hides a university
  const loadMembers=async c=>{const m=await rpc('admin_reader_gate_maintenance_members_v1',{p_cohort:c||null});setCohorts(m?.cohorts||[]);setMembers(m?.members||[]);return m}
  const load=async(c=cohort,p=provider,f=field)=>{
    const my=++seq.current;setBusy(true);setErr('')
    try{
      const r=await rpc('admin_reader_gate_maintenance_v1',{p_cohort:c,p_provider:p||null,p_field:f||null,p_year:null})
      if(my===seq.current)setD(r)
    }catch(e){if(my===seq.current){setD(null);setErr(e?.message||'The maintenance read failed.');onError?.(e)}}
    finally{if(my===seq.current)setBusy(false)}
  }
  const start=async c=>{
    try{const m=await loadMembers(c);const first=c||m?.cohorts?.[0]?.cohort||'';if(!c&&first){setCohort(first);await loadMembers(first)}if(first)load(first,'',field)}
    catch(e){setErr(e?.message||'The cohort list could not be read.');onError?.(e)}
  }
  useEffect(()=>{start('')},[])
  const rows=d?.rows||[]
  const totals=useMemo(()=>{const t={};for(const r of rows)for(const[k,v]of Object.entries(r.open_by_category||{}))t[k]=(t[k]||0)+(v.open||0);return t},[rows])
  const[fieldList,setFieldList]=useState([])
  useEffect(()=>{if(rows.length&&!field)setFieldList([...new Set(rows.map(r=>r.field))].sort())},[rows])
  const fields=fieldList
  const[cfg,setCfg]=useState(null),[cfgErr,setCfgErr]=useState('')
  const loadCfg=async(p,f)=>{setCfg(null);setCfgErr('');if(!p||!f)return
    try{setCfg(await rpc('admin_reader_gate_field_config_v1',{p_provider:p,p_field:f,p_year:null}))}catch(e){setCfgErr(e?.message||'The field configuration could not be read.')}}
  const pick=(p,f)=>{setProvider(p);setField(f);load(cohort,p,f);loadCfg(p,f)}
  const short=v=>v?String(v).slice(0,12):'—'
  const show=v=>v==null?'—':typeof v==='string'?v:JSON.stringify(v)
  return<section className="m-panel rgm" aria-label="Reader and gate maintenance" data-testid="reader-gate-maintenance">
    <h3>Reader &amp; gate maintenance</h3>
    <p>Each university in the cohort, field by field, for the reporting year: where every open course stopped first, who owns that step, and how many a reader or gate configuration change could address. Protected gates (identity, audience, year, fee basis, locks) are never changed by configuration.</p>
    <div className="rgm-filters">
      <label><span>Cohort</span><select className="fv-input" value={cohort} disabled={busy} onChange={e=>{setCohort(e.target.value);setProvider('');start(e.target.value)}}>
        {!cohorts.length&&<option value="">No cohort set</option>}
        {cohorts.map(c=><option key={c.cohort} value={c.cohort}>{c.cohort} ({n(c.members)})</option>)}</select></label>
      <label><span>University</span><select className="fv-input" value={provider} disabled={busy} onChange={e=>pick(e.target.value,field)} data-rgm-provider>
        <option value="">All in the cohort</option>
        {members.map(m=><option key={m.code} value={m.provider_id||''} disabled={m.match_state!=='matched'}>{m.provider_name||m.code} ({m.code}){m.match_state!=='matched'?` · ${m.match_state.replace('_',' ')}`:''}</option>)}</select></label>
      <label><span>Field</span><select className="fv-input" value={field} disabled={busy} onChange={e=>pick(provider,e.target.value)} data-rgm-field>
        <option value="">All fields</option>{fields.map(f=><option key={f} value={f}>{f}</option>)}</select></label>
      <Button compact disabled={busy} onClick={()=>load()}>Refresh</Button>
    </div>
    {err&&<p role="alert">{err} {provider?'':'Pick one university to read it on its own.'}</p>}
    {busy&&<p role="status">Reading…</p>}
    {d&&<>
      <p className="rgm-summary" data-rgm-summary>{n(d.members_matched)} of {n(d.members_total)} universities matched · year {d.year}
        {d.unclassified_open?<> · <StatusChip tone="danger" label={`${n(d.unclassified_open)} rows with unclassified keys`}/></>:null}</p>
      {(d.members||[]).some(m=>m.match_state!=='matched')&&<p className="rgm-unmatched" data-rgm-unmatched>Not matched to one active university: {(d.members||[]).filter(m=>m.match_state!=='matched').map(m=>`${m.code} (${m.match_state.replace('_',' ')})`).join(', ')}</p>}
      <p className="rgm-totals">{Object.entries(totals).sort((a,b)=>b[1]-a[1]).map(([k,v])=><span key={k}><StatusChip tone={k==='unclassified'?'danger':'neutral'} label={`${CATEGORY_LABEL[k]||k} ${n(v)}`}/> </span>)}</p>
      <div className="intake-table-scroll"><table className="cf-table">
        <thead><tr><th>University</th><th>Field</th><th>State</th><th>Open by first failed stage (owner)</th><th>Configuration could address</th><th>Resolved</th><th>Active module version</th><th>Rules (university · global)</th><th>Last checked</th></tr></thead>
        <tbody>{rows.map(r=><tr key={`${r.provider_id}:${r.field}`} data-rgm-row={`${r.code}:${r.field}`}>
          <td><button type="button" className="cf-link" onClick={()=>pick(r.provider_id,'')}>{r.provider}</button> <span className="m-muted">{r.code}</span></td>
          <td><button type="button" className="cf-link" onClick={()=>pick(provider,r.field)}>{r.field}</button></td>
          <td><StatusChip tone={STATE_TONE[r.state]||'neutral'} label={STATE_LABEL[r.state]||r.state}/></td>
          <td>{Object.keys(r.open_by_category||{}).length?<ul className="rgm-cats">{Object.entries(r.open_by_category).sort((a,b)=>b[1].open-a[1].open).map(([k,v])=><li key={k}>{CATEGORY_LABEL[k]||k}: {n(v.open)} <span className="m-muted">({v.owner})</span></li>)}</ul>:'—'}</td>
          <td>{n(r.draftable_open)}</td>
          <td>{n(r.resolved)} of {n(r.keys)}</td>
          <td>{r.module_active_version==null?'—':`v${r.module_active_version}`}</td>
          <td>{n(r.rules?.provider)} · {n(r.rules?.global)}</td>
          <td>{r.last_checked?fmtDateTime(r.last_checked):'—'}</td>
        </tr>)}</tbody>
      </table></div>
      {cfgErr&&<p role="alert">{cfgErr}</p>}
      {cfg&&<div className="rgm-field-config" aria-label="Field Configuration" data-rgm-field-config>
        <h4>Field Configuration · Field Profile: {cfg.field} · year {cfg.year}</h4>
        <p data-rgm-effective>Module {cfg.module||'— (default mapping)'} · active version {cfg.effective?.version!=null?`v${cfg.effective.version}`:'—'} · content {short(cfg.effective?.content_sha)}
          {cfg.effective?.d74_field?<> · D74 rules fingerprint {short(cfg.effective?.field_sha)}</>:null} · digest {short(cfg.effective?.digest)}</p>
        <p className="m-muted">Configuration Review: every version, its qualification and whether its content equals the active one. Activation stays on the existing authorised routes.</p>
        <table className="cf-table" data-rgm-versions><thead><tr><th>Version</th><th>State</th><th>Active for</th><th>Same content as active</th><th>Qualifications</th></tr></thead>
          <tbody>{(cfg.versions||[]).map(v=><tr key={v.version}><td>v{v.version}</td><td>{v.state}</td><td>{(v.active_for||[]).join(', ')||'—'}</td>
            <td>{v.same_content_as_active?'Yes':'No'}</td><td>{(v.qualifications||[]).map((q,i)=><div key={i}>{q.module} {q.verdict||''} {q.saved_at?fmtDateTime(q.saved_at):''}</div>)}</td></tr>)}</tbody></table>
        {['extraction','acceptance'].map(role=><React.Fragment key={role}><h5>{role==='extraction'?'Extraction Rules':'Acceptance Rules'}</h5>
          <table className="cf-table" data-rgm-rules={role}><thead><tr><th>Rule</th><th>Inherited from</th><th>Effective value</th></tr></thead>
          <tbody>{(cfg.rules||[]).filter(r=>(r.role||'extraction')===role).map(r=><tr key={`${r.field}.${r.key}`}><td>{r.label} <span className="m-muted">{r.field}.{r.key}</span></td><td>{r.source}</td><td className="rgm-value">{show(r.value)}</td></tr>)}</tbody></table></React.Fragment>)}
        <h5>Protected Checks</h5><ul data-rgm-protected>{(cfg.protected_checks||[]).map((p,i)=><li key={i}>{p}</li>)}</ul>
        <p data-rgm-admission>Admission Results: {(cfg.admission_results||[]).map(x=>`${x.reason} ${n(x.rows)}${x.receipts?` (${n(x.receipts)} receipts)`:''}`).join(' · ')||'none yet'}</p>
        <p data-rgm-failed>Latest failed comparisons: {(cfg.failed_comparisons?.d74||[]).map(x=>`${x.reason} ${n(x.rows)}`).join(' · ')||'none'}
          {Object.keys(cfg.failed_comparisons?.gap_controller||{}).length?<> · open keys {Object.entries(cfg.failed_comparisons.gap_controller).map(([k,v])=>`${k} ${n(v)}`).join(' · ')}</>:null}</p>
        <p data-rgm-recovery>Read recovery: {Object.entries(cfg.recovery||{}).map(([k,v])=>`${k} ${n(v)}`).join(' · ')||'none yet'}</p>
        <p data-rgm-activations>Activation and rollback: {(cfg.activations||[]).map(a=>`${a.action} v${a.version}${a.previous_version?` (from v${a.previous_version})`:''} ${a.at?fmtDateTime(a.at):''}`).join(' · ')||'none'}</p>
      </div>}
      <p className="m-muted">Read {d.computed_at?fmtDateTime(d.computed_at):''}. Changing a reader or gate rule stays on the existing audited routes; this view only reads.</p>
    </>}
  </section>
}
