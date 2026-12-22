// COORD-S1 release 62 (UI-OnDemandRunNow; Platform Admin 20 Dec 2026 11:20 "approve (remove the reason requirement) … make sure it uses container
// route"); UI spec Amendment 4; design v7.4.3 on-demand amendment. The on-demand run of the second admin's RunNow (admin/src/components/RunNow.jsx,
// s1795), mounted in the live admin: Admission › Data delivery ("Run now" card, one or more universities) and Reader workbench › Universities (a row
// action, that university chosen). Preview first, then Run; no reason box. The database checks every rule again (public.admin_ondemand_run_v1):
// the stored-only steps for Pipeline Operator and above, the fetch and AI steps for the Platform Admin only. The result shows each university's fields:
// admitted, held with the reason, unchanged and failed, with their receipts, as public.admin_ondemand_requests_v1 returns them.
import React,{useEffect,useRef,useState}from'react'
import{Play,Eye,RefreshCw}from'lucide-react'
import{supabase}from'./lib/supabase'
import{plainError}from'./lib/errors'
import{held,joining,kept,release,reserve,scopeOf,statusTracker}from'./lib/ondemandRequests'
import{parseList}from'./lib/settings-list.js'
import ProviderListPicker,{useProviderNames}from'./ProviderListPicker'
import{Button,SectionTitle,StatusChip,fmtNumber,fmtDateTime,humanLabel}from'./ui-kit'

export const RUN_NOW_PREVIEW_RANK=4 // fixed: role rule (Pipeline Operator and above preview and run the stored-only steps; design v7.4.3)
export const RUN_NOW_SPEND_RANK=6   // fixed: role rule (only the Platform Admin chooses a step that fetches or calls AI)
// fixed: role rule (design v7.4.3 "Who and what"): the steps that read only stored pages; every other step fetches or calls AI. The preview's own
// stored_only_steps list, when the server gives one, takes its place.
export const STORED_ONLY_STEPS=['read','admit','validate','publish','report']
const WATCH_MS=15000 // fixed: how often an open result re-reads the request (screen refresh, not an operating value)

const STEP_LABELS={uniscout:'Find the university\'s pages',website_discover:'Discover and map the site',plan:'Plan the fetch list',fetch:'Capture pages (international view)',
  read:'Read the stored pages (reader container)',admit:'Prove and admit',validate:'Check the consumer read-back',publish:'Publish',report:'Report',currency_validator:'Currency validator'}
export const stepLabel=k=>STEP_LABELS[k]||humanLabel(k)
// a held or step reason as words (the server's reason codes are upper or snake case)
const reasonWords=r=>humanLabel(String(r??'').toLowerCase())
const call=async(name,args)=>{const{data,error}=await supabase.rpc(name,args);if(error)throw error;return data}
/** A university's name as text: the server's name, else the picker's looked-up name, else the id (release 69 §7: never an object on screen). */
export function uniName(names,id,given){const n=names?.[id];return String(given||(n&&typeof n==='object'?n.name:n)||id||'University')}

/** The steps a person of this rank may choose, from what the preview offers (report is always kept by the server and not offered). */
export function choosableSteps(available,rank,storedOnly=STORED_ONLY_STEPS){
  return(available||[]).filter(k=>k!=='report'&&(rank>=RUN_NOW_SPEND_RANK||storedOnly.includes(k)))
}
/** Whether this rank may run this choice: the Platform Admin any choice; below, only a named choice of stored-only steps. */
export function mayRun(steps,rank,storedOnly=STORED_ONLY_STEPS){
  // release 69 §7: an empty choice is no step, never the whole workflow; null (the Platform Admin's whole-workflow choice) is the only whole run
  if(Array.isArray(steps)&&steps.length===0)return false
  if(rank>=RUN_NOW_SPEND_RANK)return true
  return rank>=RUN_NOW_PREVIEW_RANK&&Array.isArray(steps)&&steps.length>0&&steps.every(k=>storedOnly.includes(k))
}

/**
 * The per-field result of a request, as rows: university, field, admitted, held (with each reason), unchanged, failed and receipts. It reads the result
 * by university (result.universities[].fields) or for the whole request (result.fields or result.by_field); a field's held count is a number or its
 * reasons ({reason: n}). Nothing is counted on the screen that the server did not count.
 */
export function fieldRows(result,names={}){
  if(!result||typeof result!=='object')return[]
  const one=(uni,field,x)=>{
    const reasons=x?.held_by_reason||(x?.held&&typeof x.held==='object'?x.held:null)
    // a reason whose count the server does not give makes the held total not known (never zero)
    const held=typeof x?.held==='number'?x.held:reasons?(Object.values(reasons).some(n=>n===null||n===undefined)?null:Object.values(reasons).reduce((a,n)=>a+Number(n),0)):null
    const receipts=Array.isArray(x?.receipts)?x.receipts:[]
    // UI-26 §3 (release 92 §2): the server's count of courses that had no value of this field before; absent until the server sends it
    return{university:uni,field,admitted:x?.admitted??null,newlyCovered:typeof x?.newly_covered==='number'?x.newly_covered:null,newlyCoveredSent:x!=null&&Object.prototype.hasOwnProperty.call(x,'newly_covered'),held,reasons:reasons?Object.entries(reasons):[],unchanged:x?.unchanged??null,failed:x?.failed??null,
      receipts,receiptCount:typeof x?.receipts==='number'?x.receipts:receipts.length}
  }
  const unis=Array.isArray(result.universities)?result.universities:[]
  if(unis.some(u=>u?.fields))return unis.flatMap(u=>Object.entries(u.fields||{}).map(([f,x])=>one(uniName(names,u.provider_id,u.name),f,x)))
  const whole=result.fields||result.by_field
  return whole&&typeof whole==='object'?Object.entries(whole).map(([f,x])=>one(null,f,x)):[]
}

/** A receipt address as the server gives it (UI-RunNowReceiptLinks, COORD-S1 UI-25 §2): an in-app address (#...) or an https address, else none. The
 * screen never builds an address from an id. */
export const receiptAddress=v=>typeof v==='string'&&(/^#[a-z0-9-]/i.test(v)||/^https:\/\//i.test(v))?v:null
function Receipts({row}){
  if(!row.receiptCount)return<span className="sl-sub">None</span>
  if(!row.receipts.length)return<span>{fmtNumber(row.receiptCount)}</span>
  return<ul className="run-now-receipts" data-run-now-receipts>{row.receipts.map((r,i)=>{const id=String(r?.receipt_id||r?.id||r?.trace||r||'')
    // release 69 §7: the full receipt id, so it can be found; UI-25 §2: the receipt and its trace open the addresses the server gives (receipt_href,
    // trace_href); a receipt without an address shows its full id, as before
    const at=receiptAddress(r?.receipt_href)??receiptAddress(r?.href),trace=receiptAddress(r?.trace_href)
    return<li key={id||i}>{at?<a className="cf-link" href={at} data-run-now-receipt={id} data-run-now-receipt-link>{id||'receipt'}</a>:<code data-run-now-receipt={id}>{id}</code>}
      {trace&&<>{' '}<a className="cf-link" href={trace} data-run-now-trace={id}>trace</a></>}</li>})}</ul>
}

function Result({request,names}){
  // s2078: while the request runs, the live per-field figures (by_university); once settled, the result's
  const rows=fieldRows(request?.result||(Array.isArray(request?.by_university)?{universities:request.by_university}:null),names),r=request?.result
  return<div className="m-page-stack" data-run-now-result={request.request} data-run-now-state={request.state}>
    <p>Request <code>{String(request.request).slice(0,8)}</code>: <StatusChip value={request.state==='closed'?'finished':'running'} tone={request.state==='closed'?'good':'warn'} label={request.state==='closed'?'Finished':'Running'}/>
      {request.requested_at&&<small className="sl-sub"> started {fmtDateTime(request.requested_at)}</small>}</p>
    {(request.refused||[]).length>0&&<p className="fr-error" role="alert" data-run-now-refused>Refused: {request.refused.map(x=>`${uniName(names,x.provider_id,x.name)}: ${x.refused}`).join('; ')}</p>}
    {(request.runs||[]).length>0&&<ul className="sd-desc" data-run-now-runs>{request.runs.map(run=><li key={run.run_id}>
      {uniName(names,run.provider_id,run.name)}: {run.joined?'joined the open run':'run'} {String(run.run_id).slice(0,8)}, {humanLabel(run.state)}{run.stage?`, ${stepLabel(run.stage)}`:''}
      {run.last_step?` (last: ${stepLabel(run.last_step.step)} ${run.last_step.status||''}${run.last_step.reason?`, ${reasonWords(run.last_step.reason)}`:''}, ${fmtNumber(run.last_step.n_out)} out, ${fmtDateTime(run.last_step.at)})`:''}</li>)}</ul>}
    {rows.length>0?<div className="cf-table-wrap"><table className="cf-table run-now-fields" data-run-now-fields><thead><tr>
      {rows.some(x=>x.university)&&<th>University</th>}<th>Field</th><th className="num">Admitted</th>{rows.some(x=>x.newlyCoveredSent)&&<th className="num" data-run-now-newly-head>Newly covered</th>}<th>Held (reason)</th><th className="num">Unchanged</th><th className="num">Failed</th><th>Receipts</th></tr></thead>
      <tbody>{rows.map((x,i)=><tr key={`${x.university}|${x.field}|${i}`} data-run-now-field={x.field}>
        {rows.some(y=>y.university)&&<td data-label="University">{x.university}</td>}<td data-label="Field">{humanLabel(x.field)}</td><td className="num" data-label="Admitted">{x.admitted==null?'—':fmtNumber(x.admitted)}</td>
        {rows.some(y=>y.newlyCoveredSent)&&<td className="num" data-label="Newly covered" data-run-now-newly={x.newlyCovered==null?'unknown':x.newlyCovered}>{x.newlyCovered==null?'not known':fmtNumber(x.newlyCovered)}</td>}
        <td data-label="Held (reason)">{x.held==null&&!x.reasons.length?'—':<>{x.held==null?'count not known':fmtNumber(x.held)}{x.reasons.length>0&&<ul className="sd-desc run-now-reasons">{x.reasons.map(([why,n])=><li key={why}>{reasonWords(why)}: {n===null||n===undefined?'count not known':fmtNumber(n)}</li>)}</ul>}</>}</td>
        <td className="num" data-label="Unchanged">{x.unchanged==null?'—':fmtNumber(x.unchanged)}</td><td className="num" data-label="Failed">{x.failed==null?'—':fmtNumber(x.failed)}</td><td data-label="Receipts"><Receipts row={x}/></td></tr>)}</tbody></table></div>
      :r?<p className="sl-sub" data-run-now-no-fields>The run finished without a per-field result{r.admitted||r.held?`: ${fmtNumber(r.admitted?.cycle_rows)} rows admitted, ${fmtNumber(r.held?.cycle_rows)} held`:''}.</p>
      :<p className="sl-sub">The result shows here when the run has finished.</p>}
  </div>
}

function Preview({preview,names}){
  const t=preview?.totals||{}
  return<div className="m-page-stack" data-run-now-preview>
    <dl className="ui-kv" aria-label="What this run would do">
      <div><dt>Courses in scope</dt><dd>{fmtNumber(t.courses)}</dd></div>
      <div><dt>Pages to capture</dt><dd>{fmtNumber(t.pages_to_capture)}</dd></div>
      <div><dt>Reader container items</dt><dd>{fmtNumber(t.container_items)}</dd></div>
      <div><dt>Page-capture credits (at most)</dt><dd>{fmtNumber(t.firecrawl_credits_max)}</dd></div>
      <div><dt>AI calls</dt><dd>{fmtNumber(t.ai_calls)}</dd></div>
    </dl>
    {(preview?.universities||[]).map(u=><p key={u.provider_id} data-run-now-university={u.provider_id}><strong>{uniName(names,u.provider_id,u.name)}</strong>: {u.action}
      {u.open_run?` (the open run: ${u.open_run.stage?stepLabel(u.open_run.stage):(u.open_run.state||'not started')}, started ${fmtDateTime(u.open_run.started_at)})`:''}. {fmtNumber(u.courses)} courses, {fmtNumber(u.courses_with_official_link)} with an official link.
      {u.notes&&<small className="sl-sub"> {u.notes}</small>}</p>)}
    {(preview?.will_not_do||[]).length>0&&<details><summary>What it never does</summary><ul className="sd-desc">{preview.will_not_do.map(l=><li key={l}>{l}</li>)}</ul></details>}
  </div>
}

/** The Run now panel: universities (fixed for a row action), steps, Preview, Run and the result. */
export function RunNowPanel({rank,providerIds:initial=[],fixed=false,onError}){
  const key=`run|${fixed?(initial[0]||''):'card'}`
  // QA-1 21 Dec 00:09 item 1 (COORD-S1 UI-22): a panel that finds this action's reservation opens with the universities and steps that request was
  // submitted with (kept immutably with the reservation), shown read-only while it is unsettled; a new run after it needs a fresh preview
  const[given]=useState(()=>scopeOf(key))
  const[ids,setIds]=useState(fixed?initial:(given?.ids??initial)),[steps,setSteps]=useState(given?given.steps:undefined),[preview,setPreview]=useState(null),[busy,setBusy]=useState(''),[err,setErr]=useState('')
  const[request,setRequest]=useState(null),[statusErr,setStatusErr]=useState('')
  // QA-1 16:08: the started request is kept as soon as the server returns it; a reply for another request is dropped; only the status read is retried.
  // QA-1 17:09 items 1 and 2: reads are applied in order, a closed request stays closed, and the request is kept for the session above the panel
  const tracker=useRef(null);if(!tracker.current)tracker.current=statusTracker()
  // QA-1 22:11 item 2: a panel closed while its start is still pending does nothing more; the panel opened again joins that start (starting)
  const alive=useRef(true);useEffect(()=>{alive.current=true;return()=>{alive.current=false}},[])
  const[starting,setStarting]=useState(false)
  const names=useProviderNames(ids)
  // QA-1 21 Dec 01:08 (COORD-S1 UI-23 §1): the steps the last successful preview offered for these universities and this rank. Clearing every step drops
  // the preview (and so the permission to run) but keeps these choices on screen, so a step can be chosen again; a fresh preview is still needed to run
  const[offered,setOffered]=useState(null)
  const storedOnly=Array.isArray(preview?.stored_only_steps)?preview.stored_only_steps:(offered?.storedOnly||STORED_ONLY_STEPS)
  // with no preview, a request held for this panel shows the steps it was submitted with; otherwise the last offered steps
  const available=preview?choosableSteps(preview.available_steps,rank,storedOnly):((request||starting)&&Array.isArray(steps)?steps:(offered?.steps||[]))
  // below the Platform Admin the choice starts as every stored-only step; the Platform Admin starts from the whole workflow
  const chosen=steps===undefined?(rank>=RUN_NOW_SPEND_RANK?null:available):steps
  const fail=e=>{const m=plainError(e);setErr(m);onError?.(m)}
  // release 69 §7: null is the whole workflow; an empty list is no step and is never sent as the whole workflow
  const ask=steps=>call('admin_ondemand_run_v1',{p_scope:{provider_ids:ids},p_steps:steps,p_mode:'preview'})
  // release 69 §7: a scope token, so a preview answered for an earlier choice of universities or steps is dropped
  const token=useRef(0)
  const runPreview=async(next=steps)=>{if(!ids.length)return;const mine=++token.current;setErr('')
    if(Array.isArray(next)&&next.length===0){setPreview(null);setBusy('');return}
    setBusy('preview')
    const offer=p=>{const own=Array.isArray(p?.stored_only_steps)?p.stored_only_steps:STORED_ONLY_STEPS;setOffered({steps:choosableSteps(p?.available_steps,rank,own),storedOnly:own})}
    const setP=p=>{if(mine===token.current){setPreview(p);if(p)offer(p)}}
    try{
      if(next===undefined&&rank<RUN_NOW_SPEND_RANK){
        // the first preview learns the workflow's steps (a preview records nothing); below the Platform Admin the choice is then every stored-only step
        const first=await ask(null),own=Array.isArray(first?.stored_only_steps)?first.stored_only_steps:STORED_ONLY_STEPS
        const list=choosableSteps(first?.available_steps,rank,own)
        if(mine!==token.current)return
        offer(first);setSteps(list);setP(list.length?await ask(list):null)
        if(!list.length&&mine===token.current)setErr('This university\'s workflow has no step that reads only stored pages.')
      }else setP(await ask(next===undefined?null:next))
    }catch(e){if(mine===token.current){setPreview(null);fail(e)}}finally{if(mine===token.current)setBusy('')}}
  // QA-1 15:09 item 3: a preview dropped by a new choice also clears its busy mark, so Preview is never left disabled
  // a change of universities (not the first render, whose scope may be the one restored above) drops the preview, the result and the step choice
  const shownIds=useRef(ids.join(','))
  useEffect(()=>{if(ids.join(',')===shownIds.current)return;shownIds.current=ids.join(',');token.current++;setPreview(null);setOffered(null);setRequest(null);setStatusErr('');tracker.current.stop();setSteps(undefined);setBusy(b=>b==='preview'?'':b)},[ids.join(',')])// eslint-disable-line react-hooks/exhaustive-deps
  // a request this action started for this scope and has not seen close is found again (after the row was closed, or the page left)
  useEffect(()=>{const id=kept(key);if(id){begin({request:id,state:'open'});return}
    const p=joining(key);if(!p)return
    setStarting(true);p.then(s=>{if(alive.current)return begin(s)},e=>{if(alive.current)fail(e)}).finally(()=>{if(alive.current)setStarting(false)})},[])// eslint-disable-line react-hooks/exhaustive-deps
  useEffect(()=>{if(fixed&&ids.length&&!held(key))runPreview(undefined)},[])// eslint-disable-line react-hooks/exhaustive-deps
  const toggle=k=>{const cur=new Set(chosen||[]);cur.has(k)?cur.delete(k):cur.add(k);const next=available.filter(x=>cur.has(x));setSteps(next);runPreview(next)}
  const closed=v=>v?.requests?.[0]?.request!=null&&v.requests[0].state==='closed'
  const check=async id=>{const res=await tracker.current.read(id,()=>call('admin_ondemand_requests_v1',{p_request:id}),v=>closed(v)&&v.requests[0].request===id)
    if(!res||!alive.current)return
    if(res.kind==='error'){setStatusErr(plainError(res.error));return}
    const r=res.value?.requests?.[0]
    if(r&&r.request===id){setRequest(r);setStatusErr('');if(r.state==='closed')release(key,id)}}
  const begin=started=>{tracker.current.start(started.request)
    setRequest({request:started.request,state:started.state==='closed'?'closed':'open',runs:[],refused:started.refused||[]})
    return check(started.request)}
  const run=async()=>{if(busy||starting||request||held(key))return
    if(Array.isArray(chosen)&&chosen.length===0)return
    setBusy('run');setErr('');setStatusErr('')
    const p=reserve(key,()=>call('admin_ondemand_run_v1',{p_scope:{provider_ids:ids},p_steps:chosen,p_mode:'run'}),s=>s?.request,{ids,steps:chosen})
    if(!p){setBusy('');return}
    try{const started=await p;if(alive.current)await begin(started)}
    catch(e){if(alive.current)fail(e)}finally{if(alive.current)setBusy('')}}
  useEffect(()=>{if(!request||request.state==='closed')return undefined
    const t=setInterval(()=>{check(request.request)},WATCH_MS)
    return()=>clearInterval(t)},[request?.request,request?.state])// eslint-disable-line react-hooks/exhaustive-deps
  const startOver=()=>{if(request?.request)release(key,request.request);tracker.current.stop();token.current++;setRequest(null);setPreview(null);setStatusErr('')}
  const open=Boolean(request)&&request.state!=='closed'
  if(rank<RUN_NOW_PREVIEW_RANK)return null
  // release 69 §7: the server's preview decides too (can_run false keeps Run off)
  const canRun=mayRun(chosen,rank,storedOnly)&&Boolean(preview)&&preview?.can_run!==false&&!busy&&!starting
  return<div className="m-page-stack run-now-panel" data-run-now-panel data-run-now-rank={rank}>
    {!fixed&&<fieldset className="run-now-unis-lock" style={{border:0,padding:0,margin:0,minWidth:0}} disabled={busy==='run'||starting||open} data-run-now-scope-lock><label className="run-now-unis"><span>Universities</span><ProviderListPicker label="Universities" value={ids.join(', ')} onChange={v=>setIds(parseList(v))} emptyText="Choose one or more universities"/></label></fieldset>}
    <fieldset className="m-page-stack" disabled={Boolean(busy)||starting||Boolean(request)} data-run-now-steps>
      <legend>Steps</legend>
      {rank>=RUN_NOW_SPEND_RANK&&<label><input type="radio" name="run-now-whole" checked={chosen===null} onChange={()=>{setSteps(null);runPreview(null)}}/> Whole workflow and the currency validator</label>}
      {available.length>0?<div className="sd-actions" style={{flexWrap:'wrap',gap:'6px 18px'}}>{available.map(k=><label key={k} data-run-now-step={k}><input type="checkbox" checked={(chosen||[]).includes(k)} onChange={()=>toggle(k)}/> {stepLabel(k)}{!storedOnly.includes(k)&&<small className="sl-sub">&nbsp;(fetches or uses AI)</small>}</label>)}</div>
        :<p className="sl-sub">{ids.length?'Preview to see the steps this university\'s workflow has.':'Choose a university first.'}</p>}
      {rank<RUN_NOW_SPEND_RANK&&<p className="sl-sub" data-run-now-stored-only>You can run the steps that read only stored pages. Finding and capturing pages and AI steps are for the Platform Admin.</p>}
      {Array.isArray(chosen)&&chosen.length===0&&available.length>0&&<p className="sl-sub" data-run-now-no-step>Choose at least one step to preview and run.</p>}
    </fieldset>
    {preview&&preview.can_run===false&&<p className="fr-error" role="alert" data-run-now-cannot-run>This choice cannot be run from your account{preview.reason?`: ${reasonWords(preview.reason)}`:''}. Preview only.</p>}
    <div className="sd-actions">
      <Button compact disabled={!ids.length||Boolean(busy)||starting||Boolean(request)||(Array.isArray(steps)&&steps.length===0)} onClick={()=>runPreview()} data-run-now-preview-btn>{busy==='preview'?<RefreshCw size={13}/>:<Eye size={13}/>} Preview</Button>
      <Button compact variant="primary" disabled={!canRun||Boolean(request)} onClick={run} data-run-now-run-btn>{busy==='run'||starting?<RefreshCw size={13}/>:<Play size={13}/>} Run</Button>
      {request&&request.state==='closed'&&<Button compact onClick={startOver} data-run-now-new>New request</Button>}
    </div>
    {statusErr&&request&&<p className="fr-error" role="alert" data-run-now-status-error>Request <code>{String(request.request)}</code> was started, but its status could not be read: {statusErr}
      {' '}<Button compact onClick={()=>check(request.request)} data-run-now-status-retry><RefreshCw size={13}/> Check status again</Button></p>}
    {preview&&!request&&<Preview preview={preview} names={names}/>}
    {err&&<p className="fr-error" role="alert">{err}</p>}
    {request&&<Result request={request} names={names}/>}
  </div>
}

/** Admission › Data delivery: the Run now card, above the folds. */
export function RunNowCard({rank,onError}){
  if(rank<RUN_NOW_PREVIEW_RANK)return null
  return<section className="m-panel" data-run-now-card>
    <SectionTitle icon={Play} title="Run now" subtitle="Run one or more universities now from their stored pages: read them in the reader container, prove and admit, check the read-back and publish. Preview first. Each field's result shows what was admitted, what was held and why, and the receipts."/>
    <RunNowPanel rank={rank} onError={onError}/>
  </section>
}

/** Reader workbench › Universities: the Run now action on a university row (the button in the row head; the panel below it, that university chosen). */
export function RunNowRowButton({rank,providerId,name,open,onToggle}){
  if(rank<RUN_NOW_PREVIEW_RANK)return null
  return<Button compact aria-expanded={open} onClick={onToggle} data-run-now-row={providerId} title={`Run ${name} now from its stored pages`}><Play size={13}/> Run now</Button>
}
export function RunNowRowPanel({rank,providerId,name,onClose,onError}){
  if(rank<RUN_NOW_PREVIEW_RANK)return null
  return<div className="adp-row-body run-now-row" role="region" aria-label={`Run now: ${name}`} data-run-now-row-panel={providerId}>
    <SectionTitle title={`Run now: ${name}`} subtitle="From its stored pages: preview, then run. Each field's result shows what was admitted, held and why, and the receipts." action={<Button compact onClick={onClose}>Close</Button>}/>
    <RunNowPanel rank={rank} providerIds={[providerId]} fixed onError={onError}/>
  </div>
}
