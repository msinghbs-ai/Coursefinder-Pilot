// CF-247 Admit now, the on-demand admission tool (COORD-S1 UI-11 to UI-18; Platform Admin 20 Dec 2026 13:19 to 15:14). It is permanent and is kept at
// the UNTETHER-01 cutover (MANDATE-ONDEMAND-V743 §4). It is called from this button and from the on-demand API only.
// Admit now writes the basic fields (official link, fees, intakes), and the application deadline when it is ticked (AdmitNow-Field-Deadline, COORD-S1
// UI-23 §2; S1-Build s2092), for whole universities, every university ("All"), or pasted course codes, through the existing writers, beside Run now: Admission › Data delivery (the card). On Reader workbench › Universities it is step 7 of the one-university panel (UniversityOnDemand.jsx, s2399).
// No reason box. The server checks every rule again (public.admin_basic_admit_now_v1, Pipeline Operator and above), returns the request at once and
// works it in chunks; this panel re-reads public.admit_now_status_v1 and shows, per university and field: filled, replaced, held with the reason,
// unchanged, failed and the receipts written; for fees and intakes also how many items the fresh read returned (COORD-S1 UI-16). Nothing is counted on the screen that the server did not count.
import React,{useEffect,useRef,useState}from'react'
import{CheckCheck,RefreshCw}from'lucide-react'
import{supabase}from'./lib/supabase'
import{plainError}from'./lib/errors'
import{held,joining,kept,release,reserve,scopeOf,statusTracker}from'./lib/ondemandRequests'
import{parseList}from'./lib/settings-list.js'
import ProviderListPicker from'./ProviderListPicker'
import{Button,SectionTitle,StatusChip,fmtNumber,fmtDateTime,humanLabel}from'./ui-kit'

export const ADMIT_NOW_RANK=4 // fixed: role rule (Pipeline Operator and above, COORD-S1 UI-11)
export const ADMIT_NOW_FIELDS=['links','fees','intakes'] // fixed: the three basic fields, the default choice and what a request without fields means (COORD-S1 UI-11)
// fixed: every field Admit now takes (s2092 request check), in its order. Deadline is offered, never ticked by default; a request that asks for it
// always names its fields, so all four are never sent as an omission (QA-1 21 Dec 01:08; COORD-S1 UI-23 §2)
export const ADMIT_NOW_SUPPORTED=[...ADMIT_NOW_FIELDS,'deadline']
// s2399 UI-University-OnDemand: the one-university panel offers every field the server names (admin_university_ondemand_v1 'view' › admit_fields); the card keeps its four
export const FIELD_LABELS={links:'Official link',fees:'Fees',intakes:'Intakes',deadline:'Application deadline',english:'English',entry_wording:'Entry text',aer:'Entry marks by country',description:'Description',delivery:'Delivery mode',campus:'Campuses',scholarships:'Scholarships',university:'University profile'}
const labelOf=f=>FIELD_LABELS[f]||humanLabel(f)
const WATCH_MS=10000 // fixed: how often an open request is re-read (screen refresh, not an operating value)
const reasonWords=r=>humanLabel(String(r??'').toLowerCase())
const call=async(name,args)=>{const{data,error}=await supabase.rpc(name,args);if(error)throw error;return data}

/** The request the server takes: exactly one scope (universities, "all", or courses) and the fields chosen. Fields are left out only when the choice is
 * exactly the three basic fields (what the server reads an omission as); any other choice, and every choice with the deadline, names them. */
export function admitNowRequest({scope,ids=[],codes='',fields=ADMIT_NOW_FIELDS}){
  const f=ADMIT_NOW_SUPPORTED.filter(x=>fields.includes(x))
  const basic=f.length===ADMIT_NOW_FIELDS.length&&ADMIT_NOW_FIELDS.every(x=>f.includes(x))
  const base=basic?{}:{fields:f}
  if(scope==='all')return{universities:'all',...base}
  if(scope==='courses')return{courses:parseList(codes),...base}
  return{universities:ids,...base}
}

/** The per-university, per-field rows of a status answer (UI-14 shape). */
export function admitNowRows(status,order=ADMIT_NOW_SUPPORTED){
  return(status?.universities||[]).flatMap(u=>order.filter(f=>u[f]).map(f=>{const x=u[f]||{}
    // a reason whose count the server does not know (null) is still shown, as "count not known"
    const reasons=Object.entries(x.held||{}).filter(([,n])=>n===null||n===undefined||Number(n)>0)
    // QA-1 15:09 item 4 and 17:09 item 3: a figure the server did not give is not known, never zero: an absent or null held map, or one unknown reason,
    // makes the held total not known; only an explicitly empty map, or reasons all counted, give a number
    const held=x.held==null||typeof x.held!=='object'||reasons.some(([,n])=>n===null||n===undefined)?null:reasons.reduce((a,[,n])=>a+Number(n),0)
    return{university:u.name||u.provider_id,providerId:u.provider_id,field:f,courses:u.courses??null,state:u.state,phase:u.phase,receipts:u.receipts??null,
      read:x.read??null,filled:x.filled??null,newlyCovered:typeof x.newly_covered==='number'?x.newly_covered:null,newlyCoveredSent:Object.prototype.hasOwnProperty.call(x,'newly_covered'),replaced:x.replaced??null,unchanged:x.unchanged??null,failed:x.failed??null,notOnPage:typeof x.not_on_this_page==='number'?x.not_on_this_page:null,reasons,held}}))
}
// QA 21 Dec 03:27: the words for the fields a request writes, from the choice itself (never the basic three when only some are ticked)
const FIELD_WORDS={links:'the official link',fees:'fees',intakes:'intakes',deadline:'the application deadline',english:'English scores',entry_wording:'the entry text',aer:'entry marks by country',description:'the description',delivery:'the delivery mode',campus:'campuses',scholarships:'scholarships',university:'the university profile'}
export function admitNowFieldsPhrase(fields,order=ADMIT_NOW_SUPPORTED){
  const w=order.filter(f=>fields.includes(f)).map(f=>FIELD_WORDS[f]||labelOf(f))
  return w.length<2?(w[0]||''):`${w.slice(0,-1).join(', ')} and ${w[w.length-1]}`
}
// S3-Build QA 21 Dec 06:27 (release 89 §2, s2096; COORD-S1 UI-18 §2, UI-23 §2): how far each ticked field reaches when courses are chosen, from the
// server's scope rules. Links and the application deadline are written for the chosen courses only, and so is the replacement of an intake's date;
// fees, and intake dates filled where empty, are admitted for every course of each chosen course's university. The fresh read (fees, intakes and
// the deadline) covers the whole university and writes nothing by itself. Both the scope note and the "this request writes" line come from this.
const COURSE_REACH={links:{chosen:'the official link'},fees:{university:'fees'},intakes:{chosen:"the replacement of an intake's date",university:'intake dates filled where empty'},deadline:{chosen:'the application deadline'}} // fixed: the server's per-field course scope (s2092, s2096)
const FRESH_READ=['fees','intakes','deadline'] // fixed: the fields admitted after the fresh read in the reader container
const listWords=w=>w.length<2?(w[0]||''):`${w.slice(0,-1).join(', ')} and ${w[w.length-1]}`
export function admitNowReach({scope,fields,fixed=false,order=ADMIT_NOW_SUPPORTED}){
  const f=order.filter(x=>fields.includes(x))
  if(!f.length)return{fields:f,chosen:[],university:[],read:false,writes:'Tick at least one field.'}
  const what=admitNowFieldsPhrase(f,order)
  if(fixed||scope!=='courses'){
    const where=fixed?'for every course of this university':scope==='all'?'for every active university':'for every course of the chosen universities'
    return{fields:f,chosen:[],university:[],read:f.some(x=>FRESH_READ.includes(x)),writes:`This request writes ${what} ${where}; no other field is written.`}
  }
  const chosen=f.map(x=>COURSE_REACH[x].chosen).filter(Boolean),university=f.map(x=>COURSE_REACH[x].university).filter(Boolean)
  const parts=[chosen.length&&`${listWords(chosen)} for the chosen courses only`,university.length&&`${listWords(university)} for every course of their universities`].filter(Boolean)
  return{fields:f,chosen,university,read:f.some(x=>FRESH_READ.includes(x)),writes:`This request writes ${parts.join(', and ')}; no other field is written.`}
}
const known=n=>n===null||n===undefined?'not known':fmtNumber(n)
// QA-1 23:05: singular for exactly one, plural for zero, several or a count not known
const counted=(n,one,many)=>`${known(n)} ${Number(n)===1?one:many}`

const stateTone=s=>s==='done'?'success':s==='failed'?'danger':'warn'
const stateLabel=s=>s==='done'?'Finished':s==='failed'?'Failed':'Running'

function Status({status,order}){
  const rows=admitNowRows(status,order),unis=status?.universities||[]
  return<div className="m-page-stack" data-admit-now-result={status.request_id} data-admit-now-state={status.state}>
    <p>Request <code>{String(status.request_id).slice(0,8)}</code>: <StatusChip value={status.state} tone={stateTone(status.state)} label={stateLabel(status.state)}/>
      {status.requested_at&&<small className="sl-sub"> started {fmtDateTime(status.requested_at)}</small>}
      {status.finished_at&&<small className="sl-sub">, finished {fmtDateTime(status.finished_at)}</small>}</p>
    {(status.refused||[]).length>0&&<p className="fr-error" role="alert" data-admit-now-refused>Not matched: {status.refused.map(x=>`${x.value}: ${reasonWords(x.reason)}`).join('; ')}</p>}
    {unis.length>1&&<p className="sl-sub" data-admit-now-progress>{fmtNumber(unis.filter(u=>u.state==='done'||u.state==='failed').length)} of {fmtNumber(unis.length)} universities finished.</p>}
    {rows.length>0&&<div className="cf-table-wrap"><table className="cf-table admit-now-fields" data-admit-now-fields><thead><tr>
      <th>University</th><th>Field</th><th className="num">Read</th><th className="num">Filled</th>{rows.some(x=>x.newlyCoveredSent)&&<th className="num" data-admit-now-newly-head>Newly covered</th>}<th className="num">Replaced</th><th>Held (reason)</th><th className="num">Unchanged</th><th className="num">Failed</th>{rows.some(x=>x.notOnPage!=null)&&<th className="num">Not on the page</th>}</tr></thead>
      <tbody>{rows.map((x,i)=><tr key={`${x.providerId}|${x.field}|${i}`} data-admit-now-field={x.field}>
        {/* the university's line (courses, state, receipts) is on its first row, whichever fields were asked for; the server counts receipts by university, not by field */}
        <td data-label="University">{x.university}{(i===0||rows[i-1].providerId!==x.providerId)&&<small className="sl-sub" data-admit-now-university-line> {x.courses==null?'':`${counted(x.courses,'course','courses')}, `}{humanLabel(x.state)}{x.phase?` (${labelOf(x.phase)})`:''}, {x.receipts==null?'receipts not known':counted(x.receipts,'receipt','receipts')} for the university</small>}</td>
        <td data-label="Field">{labelOf(x.field)}</td><td className="num" data-label="Read">{x.field==='links'?'—':known(x.read)}</td><td className="num" data-label="Filled">{known(x.filled)}</td>{rows.some(y=>y.newlyCoveredSent)&&<td className="num" data-label="Newly covered" data-admit-now-newly={x.newlyCovered==null?'unknown':x.newlyCovered}>{known(x.newlyCovered)}</td>}<td className="num" data-label="Replaced">{known(x.replaced)}</td>
        <td data-label="Held (reason)" data-admit-now-held={x.held===null?'unknown':x.held}>{x.held===null?'count not known':fmtNumber(x.held)}{x.reasons.length>0&&<ul className="sd-desc admit-now-reasons">{x.reasons.map(([why,n])=><li key={why}>{reasonWords(why)}: {n===null||n===undefined?'count not known':fmtNumber(n)}</li>)}</ul>}</td>
        <td className="num" data-label="Unchanged">{known(x.unchanged)}</td><td className="num" data-label="Failed">{known(x.failed)}</td>{rows.some(y=>y.notOnPage!=null)&&<td className="num" data-label="Not on the page">{known(x.notOnPage)}</td>}</tr>)}</tbody></table></div>}
    {status.state==='running'&&<p className="sl-sub">The universities are worked through in turn, in chunks of courses; fees and intakes wait for the fresh read; the figures update as each step finishes.</p>}
  </div>
}

/** The Admit now panel: the scope (fixed to one university), the fields, the button and the result. `route` (s2399, the one-university panel) gives the
 * server's own field list with what each reads with (ready false: not switched on there), the start, the status read and the newest earlier call. */
export function AdmitNowPanel({rank,providerIds:initial=[],fixed=false,onError,route=null}){
  const key=`admit|${fixed?(initial[0]||''):'card'}`
  const order=route?route.fields.map(f=>f.field):ADMIT_NOW_SUPPORTED,notReady=route?route.fields.filter(f=>f.ready===false).map(f=>f.field):[]
  const initialFields=route?route.fields.filter(f=>f.ready===true||f.field==='links').map(f=>f.field):ADMIT_NOW_FIELDS
  // QA-1 21 Dec 00:09 item 1 (COORD-S1 UI-22): a panel that finds this action's reservation (a start pending, or a request not yet seen settle) opens
  // with the scope that request was submitted with, kept immutably with the reservation, not with the defaults
  const[given]=useState(()=>scopeOf(key))
  const[scope,setScope]=useState(fixed?'universities':(given?.scope??'universities')),[ids,setIds]=useState(fixed?initial:(given?.ids??initial))
  const[codes,setCodes]=useState(fixed?'':(given?.codes??'')),[fields,setFields]=useState(given?.fields??initialFields)
  const[busy,setBusy]=useState(false),[err,setErr]=useState(''),[status,setStatus]=useState(null),[statusErr,setStatusErr]=useState('')
  const fail=e=>{const m=plainError(e);setErr(m);onError?.(m)}
  const ready=fields.length>0&&(scope==='all'||(scope==='courses'?parseList(codes).length>0:ids.length>0))
  // QA-1 16:08: the started request is kept the moment the server returns it, so a failed status read never loses it or lets a second press start
  // another; a reply for any other request is dropped; only the status read is retried.
  // QA-1 17:09 items 1 and 2: reads are applied in order and a settled request stays settled (statusTracker); the started request is kept for the
  // session above the panel (ondemandRequests), so closing a Universities row and opening it again finds it, and no second one starts
  const tracker=useRef(null);if(!tracker.current)tracker.current=statusTracker()
  // QA-1 22:11 item 2: a panel closed while its start is still pending does nothing more; the panel opened again joins that start
  const alive=useRef(true);useEffect(()=>{alive.current=true;return()=>{alive.current=false}},[])
  const settledState=s=>s?.found!==false&&s?.state&&s.state!=='running'
  // QA-1 22:11 item 1: only this request's own settled answer settles it; another request's answer is dropped and the poll goes on
  const check=async id=>{const r=await tracker.current.read(id,()=>route?route.read(id):call('admit_now_status_v1',{p_request:id}),s=>s?.request_id===id&&settledState(s))
    if(!r||!alive.current)return
    if(r.kind==='error'){setStatusErr(plainError(r.error));return}
    const s=r.value;if(s?.found===false||s?.request_id!==id)return
    setStatus(s);setStatusErr('');if(settledState(s))release(key,id)}
  const begin=started=>{tracker.current.start(started.request_id)
    setStatus({request_id:started.request_id,state:'running',refused:started.refused||[],universities:[],started:true})
    return check(started.request_id)}
  const follow=id=>begin({request_id:id})
  useEffect(()=>{const id=kept(key);if(id){follow(id);return}
    const p=joining(key);if(!p){if(route?.last)follow(route.last);return}
    setBusy(true);p.then(s=>{if(alive.current)return begin(s)},e=>{if(alive.current)fail(e)}).finally(()=>{if(alive.current)setBusy(false)})},[])// eslint-disable-line react-hooks/exhaustive-deps
  const admit=async()=>{if(busy||(status&&status.state==='running')||held(key))return;setBusy(true);setErr('');setStatusErr('')
    const submitted={scope:fixed?'universities':scope,ids,codes,fields}
    const p=reserve(key,()=>route?route.start(submitted.fields):call('admin_basic_admit_now_v1',{p_request:admitNowRequest(submitted)}),s=>s?.request_id,submitted)
    if(!p){setBusy(false);return}
    try{const started=await p;if(alive.current)await begin(started)}
    catch(e){if(alive.current)fail(e)}finally{if(alive.current)setBusy(false)}}
  useEffect(()=>{if(!status||status.state!=='running')return undefined
    const t=setInterval(()=>{check(status.request_id)},WATCH_MS)
    return()=>clearInterval(t)},[status?.request_id,status?.state])// eslint-disable-line react-hooks/exhaustive-deps
  const startOver=()=>{if(status?.request_id)release(key,status.request_id);tracker.current.stop();setStatus(null);setStatusErr('')}
  // QA-1 22:11 visual: a finished result belongs to the scope it was asked for; changing the scope clears it (the scope is locked while one runs)
  const rescope=f=>v=>{if(status&&status.state!=='running')startOver();f(v)}
  if(rank<ADMIT_NOW_RANK)return null
  // QA-1 21 Dec 00:09 item 2: a change of fields clears a finished result too, as a change of universities or courses does
  const reach=admitNowReach({scope:fixed?'universities':scope,fields,fixed,order})
  const toggle=f=>rescope(setFields)(cur=>cur.includes(f)?cur.filter(x=>x!==f):order.filter(x=>x===f||cur.includes(x)))
  return<div className="m-page-stack admit-now-panel" data-admit-now-panel data-admit-now-rank={rank}>
    {!fixed&&<fieldset className="m-page-stack" disabled={busy||status?.state==='running'} data-admit-now-scope>
      <legend>Which courses</legend>
      <div className="sd-actions" style={{flexWrap:'wrap',gap:'6px 18px'}}>
        <label><input type="radio" name="admit-now-scope" checked={scope==='universities'} onChange={()=>rescope(setScope)('universities')}/> Chosen universities (every course)</label>
        <label><input type="radio" name="admit-now-scope" checked={scope==='all'} onChange={()=>rescope(setScope)('all')} data-admit-now-all/> All universities</label>
        <label><input type="radio" name="admit-now-scope" checked={scope==='courses'} onChange={()=>rescope(setScope)('courses')} data-admit-now-courses/> Chosen courses (pasted codes)</label>
      </div>
      {scope==='universities'&&<ProviderListPicker label="Universities" value={ids.join(', ')} onChange={v=>rescope(setIds)(parseList(v))} emptyText="Choose one or more universities"/>}
      {scope==='courses'&&<label className="m-page-stack"><span>Course codes or ids, one a line or separated by commas (for example CRICOS course codes)</span>
        <textarea rows={3} value={codes} onChange={e=>rescope(setCodes)(e.target.value)} data-admit-now-codes/></label>}
      {scope==='all'&&<p className="sl-sub">Every active university is queued and worked through in turn.</p>}
      {scope==='courses'&&<div className="sl-sub" data-admit-now-course-scope={reach.fields.join(',')}>
        {!reach.fields.length&&<p>Tick at least one field to see which courses it reaches.</p>}
        {reach.chosen.length>0&&<p data-admit-now-reach-chosen>Limited to the chosen courses: {listWords(reach.chosen)}.</p>}
        {reach.university.length>0&&<p data-admit-now-reach-university>Admitted for every course of each chosen course's university, not only the chosen ones: {listWords(reach.university)}.</p>}
        {reach.read&&<p data-admit-now-reach-read>The fresh read in the reader container covers each chosen course's whole university; it writes nothing by itself.</p>}
      </div>}
    </fieldset>}
    <fieldset disabled={busy||status?.state==='running'} data-admit-now-field-choice>
      <legend>Fields</legend>
      <div className="sd-actions" style={{flexWrap:'wrap',gap:'6px 18px'}}>{order.map(f=><label key={f} data-admit-now-field-option={f} data-admit-now-not-ready={notReady.includes(f)||undefined}><input type="checkbox" checked={fields.includes(f)} disabled={notReady.includes(f)} onChange={()=>toggle(f)}/> {labelOf(f)}{notReady.includes(f)&&<small className="sl-sub"> (not switched on here)</small>}</label>)}</div>
      <p className="sl-sub" role="status" data-admit-now-writes={reach.fields.join(',')}>{reach.writes}</p>
      {route?<p className="sl-sub" data-admit-now-route-help>Every value is read from the university's own stored pages and checked before it is written: a proved value fills an empty field or replaces a different one; what cannot be proved is held with its reason. A locked field is never changed. A field that is not switched on here needs its settings first (steps 3 to 6).</p>:<>
      <p className="sl-sub">Links run first: the course's bound page (proved by its CRICOS code or exact title) fills an empty link or replaces a different one. Fees and intakes: the university's stored pages are read again in the reader container with its current mapping and rules, then admitted: a fee for the same year replaces the old one; an intake's proved date replaces a different date of the same intake or fills an empty one, and the calendar fills empty dates. A university whose field is not switched on is held. A locked field is never changed; every write keeps the old value in its receipt.</p>
      <p className="sl-sub" data-admit-now-deadline-help>Application deadline (not ticked unless you choose it): after the same fresh read, the closing date the reader container proved fills an empty date or replaces a different one; a date proved anywhere else is held. A deadline is never used as a start date.</p>
      </>}
    </fieldset>
    <div className="sd-actions">
      <Button compact variant="primary" disabled={!ready||busy||status?.state==='running'} onClick={admit} data-admit-now-btn>{busy?<RefreshCw size={13}/>:<CheckCheck size={13}/>} Admit now</Button>
      {status&&status.state!=='running'&&<Button compact onClick={startOver}>New request</Button>}
    </div>
    {err&&<p className="fr-error" role="alert">{err}</p>}
    {statusErr&&status&&<p className="fr-error" role="alert" data-admit-now-status-error>Request <code>{String(status.request_id)}</code> was started, but its status could not be read: {statusErr}
      {' '}<Button compact onClick={()=>check(status.request_id)} data-admit-now-status-retry><RefreshCw size={13}/> Check status again</Button></p>}
    {status&&<Status status={status} order={order}/>}
  </div>
}

/** Admission › Data delivery: the Admit now card, beside Run now. */
export function AdmitNowCard({rank,onError}){
  if(rank<ADMIT_NOW_RANK)return null
  return<section className="m-panel" data-admit-now-card>
    <SectionTitle icon={CheckCheck} title="Admit now" subtitle="Write the fields you tick below (the official link, fees and intakes are ticked at first; the application deadline only when you tick it), for chosen universities, all universities or pasted course codes, from their bound pages and the reader containers' proven values. Each field shows what was filled, replaced, held and why, and unchanged."/>
    <AdmitNowPanel rank={rank} onError={onError}/>
  </section>
}
