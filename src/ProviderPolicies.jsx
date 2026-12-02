// Coverage › Attributes › English policies and academic calendars (Decision 227, 2 Oct 2026).
// The coverage-sweep worker reads each university's English language policy and academic calendar and parses them
// (no AI). An English policy gives a default requirement for undergraduate and postgraduate coursework courses and may
// name courses with their own requirement. Nothing reaches the catalogue until a Platform Admin approves the policy;
// approval adds the requirement only to courses that have none, and holds back research degrees, double degrees and
// courses the policy names. A default that most course pages disagree with cannot be approved.
// Read/write: public.admin_provider_policies_read (Pipeline Operator and above) / admin_provider_policy_decide
// (Platform Admin).
// v2.15.155 (3 Oct 2026, Platform Admin 00:57): tick several and Approve selected or Reject selected
// (public.admin_provider_policy_decide_bulk); approving one document closes the university's other waiting documents of the
// same family: English groups and defaults are separate, and calendars close other waiting calendars.
import React,{useEffect,useState}from'react'
import OfferingRules from'./OfferingRules'
import{CalendarDays,Check,ExternalLink,Languages,RefreshCw,X}from'lucide-react'
import{supabase}from'./lib/supabase'
import{Button,Loading,SectionTitle,StatusChip}from'./ui-kit'
import{fmtDateTime,fmtNumber}from'./lib/format.js'
import{MONTHS}from'./RecordEditor'
import{plainError}from'./lib/errors'
import{GroupBinding,EnglishStatus}from'./EnglishGroups'

const errText=e=>plainError(e) // v2.15.341 (UI audit Phase 0): one plain reading, no internals
export const POLICY_OUTCOME={write:'Will be added',agrees:'Already the same',differs:'Different score on record (not changed)',other_value:'Other tests on record (not changed)',
  set_by_hand:'Set by hand (not changed)',in_review:'English review open (not changed)',waiting:'Waiting for the course page or the AI check',held:'Held back'}
export const POLICY_CAVEAT={level_not_stated:'The policy does not say which study levels this applies to',higher_unlisted:'Some courses need higher scores that the policy does not list',
  exceptions_unlisted:'The policy has exceptions it does not name',course_groups:'The policy also sets scores by course group'}
const LEVEL={undergraduate:'Undergraduate',postgraduate:'Postgraduate coursework'}
const TEST={IELTS:'IELTS',PTE:'PTE',TOEFL_IBT:'TOEFL iBT',CAE:'Cambridge'}
const minBand=c=>{const v=Object.values(c||{}).map(Number).filter(n=>!Number.isNaN(n));return v.length?Math.min(...v):null}
export function describeReq(r){const b=minBand(r.component_scores);return `${TEST[r.test_code]||r.test_code} ${fmtNumber(Number(r.overall_score))}${b!=null?` (no band below ${fmtNumber(b)})`:''}`}
// agreement with the scores course pages already gave (the approval gate: at least 10 compared, more differ than agree)
export function agreement(plan){const a=Number(plan?.agrees||0),d=Number(plan?.differs||0);return{a,d,blocked:a+d>=10&&d>a}}
const periodName=p=>p.replace(/^(\w)/,m=>m.toUpperCase()).replace('_',' ')
// v2.15.164 (Platform Admin, 3 Oct 2026 12:41): two intakes at most and the raw value captured beside them. Intake 1 is
// pre-filled from Trimester 1 (or Semester 1 when there is no trimester; otherwise the first period); Intake 2 from the
// second period of the same kind only when its month differs, else left empty. On Approve each intake's month is written
// to every period of that rank the calendar names (semester 1, trimester 1, term 1 …), so a course page is answered
// whatever it calls its periods; only intakes with a month are applied.
const KINDS=['trimester','semester','term','session','study_period','teaching_period']
const kindOf=per=>KINDS.find(k=>String(per||'').startsWith(k))||''
const rankOf=per=>Number(String(per||'').match(/(\d)$/)?.[1]||0)
const suggestIntakes=x=>{const ps=x.periods||[];const kind=KINDS.find(k=>ps.some(q=>q.period===`${k} 1`&&q.months?.[0]))||kindOf(ps[0]?.period)
  const m1=ps.find(q=>q.period===`${kind} 1`)?.months?.[0]||ps[0]?.months?.[0]||'';const m2=ps.find(q=>q.period===`${kind} 2`)?.months?.[0]||''
  return[m1?String(m1):'',m2&&String(m2)!==String(m1)?String(m2):'']}

function PlanRows({id}){
  const[rows,setRows]=useState(null),[err,setErr]=useState('')
  useEffect(()=>{supabase.rpc('admin_provider_policies_read',{p_kind:'english_policy',p_id:id}).then(({data,error})=>error?setErr(errText(error)):setRows(data?.rows||[]))},[id])
  if(err)return <p className="fr-error" role="alert">{err}</p>
  if(!rows)return <Loading label="Loading courses…"/>
  return <div className="cf-table-wrap"><table className="cf-table" data-policy-rows><thead><tr><th>Course</th><th>Level</th><th>IELTS from the policy</th><th>IELTS on record</th><th>On approval</th></tr></thead>
    <tbody>{rows.map(r=><tr key={r.course_id} data-outcome={r.outcome}>
      <td>{r.title}</td><td>{r.study_level||'—'}</td><td>{r.ielts!=null?fmtNumber(Number(r.ielts)):'—'}</td><td>{r.existing?.IELTS!=null?fmtNumber(Number(r.existing.IELTS)):'—'}</td>
      <td><StatusChip value={r.outcome} tone={r.outcome==='write'?'success':r.outcome==='differs'?'warning':'neutral'} label={r.outcome==='held'?`Held back: ${r.reason}`:(POLICY_OUTCOME[r.outcome]||r.outcome)}/></td>
    </tr>)}</tbody></table></div>
}

const COUNTRY_NAME={AU:'Australia',NZ:'New Zealand',CA:'Canada'}
export default function ProviderPolicies({country='',provider=null}={}){
  const[kind,setKind]=useState('english_policy'),[data,setData]=useState(null),[err,setErr]=useState(''),[busy,setBusy]=useState(false),[open,setOpen]=useState(null),[show,setShow]=useState('waiting'),[sel,setSel]=useState(()=>new Set()),[note,setNote]=useState('')
  // v2.15.162 (Platform Admin, 3 Oct 2026 12:05): each study period is its own column with the suggested month as an input;
  // Approve applies the months as shown, edited or not. Edited months are saved by hand (admin_provider_calendar_set) and the
  // parsed document is closed, so what the course pages get is always what the Platform Admin saw.
  const[months,setMonths]=useState({})
  // v2.15.166 (Platform Admin, 3 Oct 2026 13:50): "Start months by hand" is folded into this list. A university whose
  // course pages name study periods but whose calendar page gave no months (or has none in StudySearch) is a row of the
  // same shape — Intake 1, Intake 2, the periods its pages name — with the calendar page address to fill in; Approve saves
  // the months by hand (admin_provider_calendar_set) and the job answers its waiting reviews. One list, one shape.
  const[byHand,setByHand]=useState(null),[urls,setUrls]=useState({})
  const intakeOf=(x,i)=>{const e=months[x.id]?.[i];return e!==undefined?e:suggestIntakes(x)[i-1]}
  const edited=x=>{const sg=suggestIntakes(x);return [1,2].some(i=>{const e=months[x.id]?.[i];return e!==undefined&&e!==sg[i-1]})}
  const approveCalendar=async x=>{
    const intakes=[1,2].map(i=>({rank:i,month:intakeOf(x,i)})).filter(q=>q.month)
    if(!intakes.length){setErr('Give a month for Intake 1.');return}
    const kinds=[...new Set((x.periods||[]).map(q=>kindOf(q.period)).filter(Boolean))];if(!kinds.length)kinds.push('semester')
    const periods=intakes.flatMap(q=>kinds.map(k=>({period:`${k} ${q.rank}`,month:q.month})))
    const url=x.byhand?(urls[x.provider_id]??x.url??''):x.url
    if(x.byhand&&!/^https?:\/\//.test(url||'')){setErr('Give the calendar page address.');return}
    const text=`Approve the academic calendar for ${x.provider}: ${intakes.map(q=>`Intake ${q.rank} in ${MONTHS[Number(q.month)-1]}`).join(', ')}${intakes.length<2?' (no Intake 2)':''}? Course pages naming ${kinds.map(k=>periodName(k)).join(' or ')} 1${intakes.length>1?' or 2':''} get these months; waiting intake reviews are answered within 10 minutes; courses with intakes already are not changed.`
    if(!window.confirm(text))return
    setBusy(true);setErr('')
    try{
      if(x.byhand){const{error:e0}=await supabase.rpc('admin_provider_calendar_set',{p_provider_id:x.provider_id,p_periods:periods,p_url:url,p_note:'Months set by a Platform Admin on the Academic calendars list (no months found on the calendar page)'});if(e0)throw e0}
      else if(edited(x)){
        const{error:e1}=await supabase.rpc('admin_provider_calendar_set',{p_provider_id:x.provider_id,p_periods:periods,p_url:x.url,p_note:'Months set by a Platform Admin on the Academic calendars list'});if(e1)throw e1
        const{error:e2}=await supabase.rpc('admin_provider_policy_decide',{p_id:x.id,p_action:'reject',p_note:'Replaced by the months entered on the Academic calendars list'});if(e2)throw e2
      }else{const{error}=await supabase.rpc('admin_provider_policy_decide',{p_id:x.id,p_action:'approve',p_note:null});if(error)throw error}
      setSel(new Set());await load()}catch(e){setErr(errText(e))}finally{setBusy(false)}}
  const load=async(k=kind)=>{setErr('');if(k==='intake_offering'){setData({});return}try{const{data:d,error}=await supabase.rpc('admin_provider_policies_read',{p_kind:k,p_id:null});if(error)throw error;setData(d)
      if(k==='intake_calendar'){const{data:h,error:e2}=await supabase.rpc('admin_semester_intakes_read');if(e2)throw e2;setByHand(h)}}catch(e){setErr(errText(e))}}
  useEffect(()=>{setData(null);setOpen(null);setSel(new Set());setNote('');load(kind)},[kind])
  const decide=async(x,action)=>{
    const add=Number(x.plan?.write||0)
    const text=action==='approve'?(kind==='english_policy'?`Approve the English policy for ${x.provider}? ${fmtNumber(add)} courses with no English requirement get it within 10 minutes; courses that already have one are not changed.`:`Approve the academic calendar for ${x.provider}? Its start months are recorded for turning semester names into months.`):`Reject this ${kind==='english_policy'?'English policy':'calendar'} for ${x.provider}? Nothing is written.`
    if(!window.confirm(text))return
    setBusy(true);setErr('')
    try{const{error}=await supabase.rpc('admin_provider_policy_decide',{p_id:x.id,p_action:action,p_note:null});if(error)throw error;setSel(new Set());await load()}catch(e){setErr(errText(e))}finally{setBusy(false)}}
  const decideMany=async(rows,action)=>{
    const ids=rows.map(x=>x.id);if(!ids.length)return
    const add=rows.reduce((a,x)=>a+Number(x.plan?.write||0),0),unis=new Set(rows.map(x=>x.provider_id)).size
    const what=kind==='english_policy'?'English policies':'academic calendars'
    const text=action==='approve'?`Approve ${fmtNumber(ids.length)} ${what} for ${fmtNumber(unis)} universities?${kind==='english_policy'?` Up to ${fmtNumber(add)} courses with no English requirement get one within 10 minutes; courses that already have one are not changed.`:''} Approval closes other waiting documents for the same university only within the same family: English group policies, English default policies or academic calendars.`:`Reject ${fmtNumber(ids.length)} ${what}? Nothing is written.`
    if(!window.confirm(text))return
    setBusy(true);setErr('');setNote('')
    try{const{data:r,error}=await supabase.rpc('admin_provider_policy_decide_bulk',{p_ids:ids,p_action:action,p_note:null});if(error)throw error
      const sk=r?.skipped||[]
      setNote(`${action==='approve'?'Approved':'Rejected'} ${fmtNumber(r?.done||0)}.${sk.length?` Not ${action==='approve'?'approved':'rejected'}: ${fmtNumber(sk.length)} (${[...new Set(sk.map(x=>x.reason))].join('; ')}).`:''}`)
      setSel(new Set());await load()}catch(e){setErr(errText(e))}finally{setBusy(false)}}
  // CF-247 s1534: university-wide course start rules (missing intakes Step 1 v3) are read and decided by their own view
  if(kind==='intake_offering')return <section className="m-panel fs-panel" data-provider-policies>
    <SectionTitle icon={CalendarDays} title="Course start rules" subtitle="When each university says its courses start, read from its own site. A Platform Admin approves each rule; approval adds intakes only to courses in scope that have none."/>
    <div className="pp-kind" role="group" aria-label="Document type">
      <Button compact variant={kind==='english_policy'?'primary':undefined} aria-pressed={kind==='english_policy'} onClick={()=>setKind('english_policy')}><Languages size={13}/>English policies</Button>
      <Button compact variant={kind==='intake_calendar'?'primary':undefined} aria-pressed={kind==='intake_calendar'} onClick={()=>setKind('intake_calendar')}><CalendarDays size={13}/>Academic calendars</Button>
      <Button compact variant={kind==='intake_offering'?'primary':undefined} aria-pressed={kind==='intake_offering'} onClick={()=>setKind('intake_offering')}><CalendarDays size={13}/>Course start rules</Button>
    </div>
    <OfferingRules country={country} provider={provider}/>
  </section>
  if(!data)return <section className="m-panel fs-panel" data-provider-policies>{err?<p className="fr-error" role="alert">{err}</p>:<Loading label="Loading policies…"/>}</section>
  const t=data.totals||{},can=Boolean(data.can_decide)&&!busy
  const proposed=new Set((data.proposals||[]).filter(x=>x.status==='proposed').map(x=>x.provider_id))
  const handRows=kind==='intake_calendar'?(byHand?.providers||[]).filter(p=>!proposed.has(p.provider_id)).map(p=>({id:`byhand:${p.provider_id}`,provider_id:p.provider_id,provider:p.provider,country:p.country,url:p.calendar_url||'',status:'proposed',byhand:true,reviews:Number(p.reviews||0),sample:p.sample,periods:(p.periods||[]).map(per=>({period:per,months:p.months?.[per]?[p.months[per]]:[]}))})):[]
  const all=(data.proposals||[]).concat(handRows).filter(x=>(!country||!x.country||x.country===country)&&(!provider||x.provider_id===provider.id))
  const list=all.filter(x=>show==='all'||(show==='waiting'?x.status==='proposed':x.status!=='proposed'))
  const where=provider?provider.name:country?(COUNTRY_NAME[country]||country):''
  const nv=t.no_values_by_style||{}
  const english=kind==='english_policy'
  const approvable=x=>x.status==='proposed'&&!(english&&agreement(x.plan).blocked)
  const waitingShown=list.filter(x=>x.status==='proposed')
  const chosen=waitingShown.filter(x=>sel.has(x.id))
  const toggle=id=>setSel(s=>{const n=new Set(s);n.has(id)?n.delete(id):n.add(id);return n})
  const bulk=Boolean(data.can_decide)&&waitingShown.length>0
  return <section className="m-panel fs-panel" data-provider-policies>
    <SectionTitle icon={english?Languages:CalendarDays} title={english?'English policies':'Academic calendars'}
      subtitle={english?'Each university\'s English language policy, read from its own site and parsed by rule first, with an AI check for pages the rules cannot read. A Platform Admin approves each one; approval gives its default score to undergraduate and postgraduate coursework courses that have none, and holds back research degrees, double degrees and courses the policy names. A policy that gives scores by faculty or course group reaches courses only after a Platform Admin also binds each group.':'When each study period (Semester 1, Trimester 2, Term 3) starts at each university, read from its academic calendar. It is used for one thing only: a course page that gives its start as a study period ("starts in Semester 1") rather than a month is turned into that month. A course\'s start months still come from its own page; a calendar never adds a start to a course whose page does not name one. A Platform Admin approves each calendar. A university whose calendar page gave no months is listed too, with its intakes to enter by hand.'}
      action={<Button compact onClick={()=>load()} disabled={busy}><RefreshCw size={14}/>Refresh</Button>}/>
    <div className="pp-kind" role="group" aria-label="Document type">
      <Button compact variant={kind==='english_policy'?'primary':undefined} aria-pressed={kind==='english_policy'} onClick={()=>setKind('english_policy')}><Languages size={13}/>English policies</Button>
      <Button compact variant={kind==='intake_calendar'?'primary':undefined} aria-pressed={kind==='intake_calendar'} onClick={()=>setKind('intake_calendar')}><CalendarDays size={13}/>Academic calendars</Button>
      <Button compact variant={kind==='intake_offering'?'primary':undefined} aria-pressed={kind==='intake_offering'} onClick={()=>setKind('intake_offering')}><CalendarDays size={13}/>Course start rules</Button>
    </div>
    {err&&<p className="fr-error" role="alert">{err}</p>}
    {english&&<EnglishStatus can={Boolean(data.can_decide)}/>}
    {where&&<p className="sd-desc fs-scope" data-policy-scope>Showing {fmtNumber(all.length)} for <strong>{where}</strong>, as chosen above.</p>}
    <dl className="fs-totals">
      <div><dt>Universities with a document found</dt><dd>{fmtNumber(t.providers_found||0)}</dd></div>
      <div><dt>Documents read</dt><dd>{fmtNumber(t.documents_read||0)} of {fmtNumber(t.documents_found||0)}</dd></div>
      <div><dt>Waiting for approval</dt><dd>{fmtNumber((data.proposals||[]).filter(x=>x.status==='proposed').length)}</dd></div>
      <div><dt>Read, nothing usable</dt><dd title={Object.entries(nv).map(([k,n])=>`${k}: ${n}`).join(' · ')}>{fmtNumber(Object.values(nv).reduce((a,n)=>a+Number(n),0))}</dd></div>
    </dl>
    {english&&(nv.bands||nv.by_faculty||nv.course_specific)?<p className="sd-desc" data-policy-not-usable>Not usable as a default: {[nv.bands&&`${fmtNumber(nv.bands)} set scores by English band`,nv.by_faculty&&`${fmtNumber(nv.by_faculty)} by faculty`,nv.course_specific&&`${fmtNumber(nv.course_specific)} send you to each course page`].filter(Boolean).join(', ')}. Those courses keep getting English from their own pages.</p>:null}
    <div className="fs-bar"><label><small>Show</small><select className="fv-filter" value={show} onChange={e=>setShow(e.target.value)} aria-label="Show policies">
      <option value="waiting">Waiting ({fmtNumber(all.filter(x=>x.status==='proposed').length)})</option><option value="decided">Decided ({fmtNumber(all.filter(x=>x.status!=='proposed').length)})</option><option value="all">All ({fmtNumber(all.length)})</option></select></label></div>
    {bulk&&<div className="sd-actions pp-bulk" data-policy-bulk>
      <Button compact onClick={()=>setSel(new Set(waitingShown.filter(approvable).map(x=>x.id)))} disabled={busy}>Select all that can be approved ({fmtNumber(waitingShown.filter(approvable).length)})</Button>
      {chosen.length>0&&<Button compact onClick={()=>setSel(new Set())} disabled={busy}>Clear ({fmtNumber(chosen.length)})</Button>}
      <Button compact variant="primary" onClick={()=>decideMany(chosen.filter(approvable),'approve')} disabled={busy||!chosen.filter(approvable).length}><Check size={13}/>Approve selected ({fmtNumber(chosen.filter(approvable).length)}){english&&chosen.length?` · up to ${fmtNumber(chosen.filter(approvable).reduce((a,x)=>a+Number(x.plan?.write||0),0))} courses`:''}</Button>
      <Button compact onClick={()=>decideMany(chosen,'reject')} disabled={busy||!chosen.length}><X size={13}/>Reject selected ({fmtNumber(chosen.length)})</Button>
    </div>}
    {note&&<p className="sd-desc" role="status" data-policy-bulk-result>{note}</p>}
    {!list.length?<p className="sd-desc">{show==='waiting'?'Nothing is waiting for approval.':'Nothing here yet.'}</p>:
    <div className="cf-table-wrap"><table className="cf-table" data-policy-list><thead><tr>
      {bulk&&<th aria-label="Choose"/>}<th>University</th>{english?<th>What the policy says</th>:<><th>Intake 1</th><th>Intake 2</th><th>Raw value captured</th></>}{english&&<><th>Course pages</th><th>Will be added</th></>}<th>Decision</th></tr></thead>
      <tbody>{list.map(x=>{const ag=agreement(x.plan);return <React.Fragment key={x.id}><tr data-policy={x.id}>
        {bulk&&<td>{x.status==='proposed'&&!x.byhand&&<input type="checkbox" aria-label={`Choose ${x.provider}`} checked={sel.has(x.id)} onChange={()=>toggle(x.id)} disabled={busy}/>}</td>}
        <td>{english?<button type="button" className="cf-link fs-open" onClick={()=>setOpen(open===x.id?null:x.id)} aria-expanded={open===x.id}>{x.provider}</button>:<a href={`#providers?id=${x.provider_id}`} className="cf-link" data-provider-link title="Open the university in StudySearch">{x.provider}</a>}
          <a href={x.url} target="_blank" rel="noreferrer" className="cf-link" aria-label="Open the document"><ExternalLink size={12}/></a>
          {!english&&<div className="sd-desc">{x.url&&<><a href={x.url} target="_blank" rel="noreferrer" className="cf-link">Calendar page ↗</a> · </>}<a href={`#providers?id=${x.provider_id}`} className="cf-link">University in StudySearch</a></div>}
          {x.byhand&&<div className="sd-desc" data-byhand>{fmtNumber(x.reviews)} intake reviews waiting · no months found on its calendar page{x.sample?` · pages say "${String(x.sample).slice(0,80)}"`:''}
            {can&&<input className="fv-input" type="url" placeholder="Calendar page address https://" value={urls[x.provider_id]??x.url} onChange={e=>setUrls(u=>({...u,[x.provider_id]:e.target.value}))} aria-label={`${x.provider} calendar page`} disabled={busy}/>}</div>}
          {english&&<button type="button" className="m-link-button fs-review" onClick={()=>setOpen(open===x.id?null:x.id)}>{open===x.id?'Hide courses':'Review courses'}</button>}</td>
        {english&&<td>{Object.entries(x.defaults||{}).map(([lv,reqs])=><div key={lv} data-policy-default={lv}><strong>{LEVEL[lv]||lv}:</strong> {(reqs||[]).filter(r=>r.test_code==='IELTS').map(describeReq).join('; ')}</div>)}
            {Number(x.named_requirements||0)>0&&<div className="sd-desc">{fmtNumber(x.named_requirements)} courses named with their own score</div>}
            {Number(x.group_count||0)>0&&<div className="sd-desc" data-group-count>{fmtNumber(x.group_count)} course groups · {fmtNumber(x.bound_groups||0)} bound to courses</div>}
            {(x.caveats||[]).map(c=><div key={c} className="pp-caveat" data-caveat={c}>{POLICY_CAVEAT[c]||c}</div>)}</td>}
        {!english&&[1,2].map(i=><td key={i} data-intake={i}>{x.status==='proposed'&&can?<select className="fv-input" aria-label={`${x.provider} intake ${i} month`} value={intakeOf(x,i)} onChange={e=>setMonths(m=>({...m,[x.id]:{...(m[x.id]||{}),[i]:e.target.value}}))} disabled={busy}><option value="">Not an intake</option>{MONTHS.map((m,j)=><option key={m} value={j+1}>{m}</option>)}</select>:(intakeOf(x,i)?MONTHS[Number(intakeOf(x,i))-1]:'—')}</td>)}
        {!english&&<td data-raw>{x.byhand?<small className="sd-desc">On its course pages: {(x.periods||[]).map(q=>periodName(q.period)).join(', ')||'—'}</small>:(x.periods||[]).map(q=><div key={q.period}><small className="sd-desc">{periodName(q.period)}: {(q.months||[]).map(m=>MONTHS[m-1]).join(', ')||'—'}{q.months?.length>1?' (several dates found)':''}</small></div>)||'—'}</td>}
        {english&&<><td data-agreement>{ag.a+ag.d?`${fmtNumber(ag.a)} agree · ${fmtNumber(ag.d)} differ`:'None to compare'}{ag.blocked&&<div className="pp-caveat" data-blocked>Does not match most course pages, so it cannot be approved</div>}</td>
          <td>{fmtNumber(x.plan?.write||0)}{x.apply_summary?.written!=null&&<small className="sd-desc"> · {fmtNumber(x.apply_summary.written)} added</small>}</td></>}
        <td>{x.status!=='proposed'?<><StatusChip value={x.status} tone={x.status==='approved'?'success':'neutral'} label={x.status==='approved'?'Approved':'Rejected'}/>{x.decided_at&&<small className="sd-desc">{fmtDateTime(x.decided_at)}</small>}</>
          :can?<div className="sd-actions"><Button compact variant="primary" disabled={english&&ag.blocked} title={english&&ag.blocked?'Most course pages give a different score, so this document cannot be approved. Reject it, or approve another document of this university.':undefined} onClick={()=>english?decide(x,'approve'):approveCalendar(x)}><Check size={13}/>{x.byhand?'Save months':!english&&edited(x)?'Approve as edited':'Approve'}</Button>{!x.byhand&&<Button compact onClick={()=>decide(x,'reject')}><X size={13}/>Reject</Button>}</div>
          :<StatusChip value="pending" tone="warning" label="Waiting for a Platform Admin"/>}</td>
      </tr>{open===x.id&&<tr className="fs-detail"><td colSpan={bulk?6:5}>{english&&Number(x.group_count||0)>0&&<GroupBinding id={x.id} canBind={Boolean(data.can_decide)&&x.status!=='rejected'} onDone={()=>load()}/>}<PlanRows id={x.id}/></td></tr>}</React.Fragment>})}</tbody></table></div>}
  </section>
}
