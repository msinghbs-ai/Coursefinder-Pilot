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
// CF-247 s2032 (MAINT-08): Configuration Review, grouped. The service's immutable review snapshot (public.admin_reader_gate_review_v1) shows, for each
// university and field, the active module version beside the newest draft, its parent, its changed mapping keys (before and after), its author and its
// qualification. Only drafts the service marks reviewable can be ticked (src/lib/review-selection.js); a failed, expired, stale or own draft is shown and
// never selectable. Activation (public.admin_reader_gate_review_activate_v1, Platform Admin) re-reads the snapshot and refuses the whole request on any change.
// CF-247 s2050 (PC-V743-ACCEPT-2352): every service field row is shown, including the intakes and deadline rows of one shared module draft, with the fields
// that draft serves; the totals count field rows and distinct drafts; a shared or conflicting draft is never selectable. With a field picked, the
// all-fields review is read too, so a draft shared with another field stays unselectable in the filtered view.
// CF-247 s2053 (PC-V743-ACCEPT-0023): that review must match the filtered one's scope; a filtered row is selectable only when it lists the same draft.
// CF-247 s2057: selection is made only in the all-fields review; a field-filtered view is for inspection.
import React,{useEffect,useMemo,useRef,useState}from'react'
import{supabase}from'./lib/supabase'
import{reviewSelection}from'./lib/review-selection'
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
  // MAINT-08 grouped review: its own read, discarded when a newer scope was asked for
  const[panel,setPanel]=useState(null),[panelErr,setPanelErr]=useState(''),[panelBusy,setPanelBusy]=useState(false)
  const[picked,setPicked]=useState([]),[actReason,setActReason]=useState(''),[actMsg,setActMsg]=useState('')
  const[sharedFields,setSharedFields]=useState(null)  // CF-247 s2050: review id -> every field it serves (all-fields review), for a filtered view
  const pseq=useRef(0)
  const loadPanel=async(c=cohort,p=provider,f=field)=>{
    const my=++pseq.current;setPanelBusy(true);setPanelErr('');setPicked([]);setSharedFields(null)
    try{const r=await rpc('admin_reader_gate_review_v1',{p_cohort:c,p_provider:p||null,p_field:f||null,p_year:null})
      // CF-247 s2050: with a field picked, the all-fields review names every field of each draft (a failed read leaves the filtered view unselectable)
      let all=null
      // CF-247 s2053: the all-fields review must be for the same cohort, university and year as the filtered one; its full rows are kept by review ID
      if(f){try{const a=await rpc('admin_reader_gate_review_v1',{p_cohort:c,p_provider:p||null,p_field:null,p_year:null})
        if(!a?.scope?.field&&a?.scope?.cohort===r?.scope?.cohort&&(a?.scope?.provider||'')===(r?.scope?.provider||'')&&a?.scope?.year===r?.scope?.year&&Array.isArray(a?.rows)){
          all=new Map();for(const x of a.rows){if(!all.has(x.id))all.set(x.id,[]);all.get(x.id).push(x)}}}catch{all=null}}
      if(my===pseq.current){setPanel(r?{...r,scope:{...r.scope,seq:my}}:null);setSharedFields(all)}}
    catch(e){if(my===pseq.current){setPanel(null);setPanelErr(e?.message||'The review could not be read.')}}
    finally{if(my===pseq.current)setPanelBusy(false)}
  }
  useEffect(()=>{if(d&&cohort)loadPanel(cohort,provider,field)},[d])
  const review=useMemo(()=>{if(!panel||!d)return null
    const scope={cohort,provider,field,year:panel.scope?.year,seq:panel.scope?.seq}
    return reviewSelection({d,members,scope,panel,now:Date.now(),selected:picked,busy:busy||panelBusy,error:panelErr||err||null,sharedFields})},[panel,d,members,picked,busy,panelBusy,panelErr,err,cohort,provider,field,sharedFields])
  // CF-247 s2050: summary rows with no review row (no draft) are not review rows; every review row the service returned is shown
  const reviewRows=(review?.rows||[]).filter(x=>(panel?.rows||[]).some(y=>y.provider_id===x.row.provider_id&&y.field===x.row.field))
  const draftFields=id=>[...new Set([...(panel?.rows||[]).filter(y=>y.id===id).map(y=>y.field),...((sharedFields&&sharedFields.get(id))||[]).map(y=>y?.field)].filter(Boolean))].sort()
  const serviceRows=(panel?.rows||[]).length,distinctDrafts=new Set((panel?.rows||[]).map(y=>y.id)).size
  const notShown=serviceRows-reviewRows.length
  const activate=async()=>{setActMsg('')
    try{const r=await rpc('admin_reader_gate_review_activate_v1',{p_cohort:cohort,p_provider:provider||null,p_field:field||null,p_year:null,
        p_snapshot:panel.snapshot,p_review_ids:review.reviewIds,p_reason:actReason})
      setActMsg(`Activated ${r?.count??0}: ${(r?.activated||[]).map(a=>`${a.code} ${a.field} v${a.version} (from v${a.previous_version??'—'})`).join(', ')}`)
      setActReason('');load();loadPanel()}
    catch(e){setActMsg(e?.message||'The activation was refused.');loadPanel()}}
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
      <div className="rgm-review" aria-label="Configuration Review" data-rgm-review>
        <h4>Configuration Review · grouped</h4>
        <p className="m-muted">Active module version beside the newest draft for each university and field in this scope. Only a draft built on the active version, qualified for its module on the current reader build, unexpired, with no rule of the field changed since and nothing paused can be ticked. Activation is the Platform Admin's; the whole group is refused if the review changed after it was shown.</p>
        {panelErr&&<p role="alert">{panelErr}</p>}
        {panelBusy&&<p role="status">Reading the review…</p>}
        {review&&review.reason&&<p role="status" data-rgm-review-state>{review.reason==='stale_scope'?'The review is for another scope; read again.':'The review is not available while the summary reads.'}</p>}
        {review&&!review.reason&&<>
          <p data-rgm-review-snapshot>Snapshot {String(panel.snapshot||'').slice(0,12)} · reader build {panel.image||'—'} · {serviceRows} field row{serviceRows===1?'':'s'} · {distinctDrafts} distinct draft{distinctDrafts===1?'':'s'} · {reviewRows.filter(x=>!x.reason).length} selectable</p>
          {notShown>0&&<p role="alert" data-rgm-review-not-shown>{notShown} field row{notShown===1?'':'s'} from the service could not be matched to this summary; read again.</p>}
          {panel.summary?.drafts_by_reason&&<p className="m-muted" data-rgm-review-why>Why drafts are not selectable (s2037, by distinct draft): {Object.entries(panel.summary.drafts_by_reason).map(([k,v])=>`${k.replace(/_/g,' ')} ${v}`).join(' · ')}</p>}
          <table className="cf-table" data-rgm-review-rows><thead><tr><th>Select</th><th>University</th><th>Field</th><th>Fields of this draft</th><th>Active</th><th>Draft</th><th>Changes</th><th>Author · reason</th><th>Review</th></tr></thead>
            <tbody>{reviewRows.map(x=>{const p=(panel.rows||[]).find(y=>y.provider_id===x.row.provider_id&&y.field===x.row.field)||{}
              return<tr key={`${x.row.provider_id}:${x.row.field}`} data-rgm-review-row={`${x.row.code}:${x.row.field}`}>
              <td>{x.token?<input type="checkbox" aria-label={`Select ${x.row.code} ${x.row.field}`} checked={x.selected} onChange={e=>setPicked(s=>e.target.checked?[...s,x.token]:s.filter(t=>t!==x.token))}/>:'—'}</td>
              <td>{x.row.provider} <span className="m-muted">{x.row.code}</span></td><td>{x.row.field}</td>
              <td data-rgm-review-fields>{p.module?<span className="m-muted">{p.module} module · </span>:null}{draftFields(p.id).join(', ')||'—'}</td>
              <td>v{p.active?.version} <span className="m-muted">{String(p.active?.digest||'').slice(0,8)}</span></td>
              <td>v{p.draft?.version} {p.draft?.state} <span className="m-muted">{String(p.draft?.digest||'').slice(0,8)}</span></td>
              <td>{(p.draft?.diff||[]).map(c=><div key={c.path}>{c.path}</div>)}</td>
              <td>{p.draft?.author||'—'}{p.draft?.reason?<> · {p.draft.reason}</>:null}</td>
              <td>{x.reason?<StatusChip tone="neutral" label={({excluded:'Held: guard, pause or legacy admission',unqualified:'Not qualified on this build',stale_or_incomplete_diff:'Not built on the active version',
                  shared_draft:'Shared by several fields: not selectable here',conflicting_review:'Conflicting review identity',shared_unknown:'Fields of this draft unknown: read again',
                  filtered_view:'Select from the all-fields review',
                  missing_or_ambiguous_review:'Review row missing'})[x.reason]||x.reason}/>
                :<StatusChip tone="green" label={`Qualified by ${p.qualification?.reviewer||'—'}`}/>}
                {p.blocking?<div className="m-muted" data-rgm-review-blocking>{p.blocking.replace(/_/g,' ')}</div>:p.guard&&p.guard!=='clear'?<div className="m-muted">{p.guard.replace(/_/g,' ')}</div>:null}</td></tr>})}</tbody></table>
          <div className="rgm-review-act"><label><span>Reason</span><input className="fv-input" value={actReason} onChange={e=>setActReason(e.target.value)} data-rgm-review-reason/></label>
            <Button compact disabled={!review.reviewIds.length||!actReason.trim()||busy||panelBusy} onClick={activate} data-rgm-review-activate>Activate {review.reviewIds.length} selected</Button>
            {review.dropped>0&&<span className="m-muted"> {review.dropped} earlier selection{review.dropped===1?'':'s'} no longer apply.</span>}</div>
          {actMsg&&<p role="status" data-rgm-review-result>{actMsg}</p>}
        </>}
      </div>
      <p className="m-muted">Read {d.computed_at?fmtDateTime(d.computed_at):''}. Changing a reader or gate rule stays on the existing audited routes; this view only reads.</p>
    </>}
  </section>
}
