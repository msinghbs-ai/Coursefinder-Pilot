// CF-247 s2399 UI-University-OnDemand (Platform Admin, approved by name PA-2027-01-02-2216; COORD-S1 release 737). Reader workbench › Universities, one
// panel on a university's row, from finding its pages to its live values, in eight steps (the last two, Admit and the result, share one block). It takes the place of the row's Run now and Admit now buttons;
// the two cards on Admission › Data delivery stay. The steps, their figures and what a person may do come from public.admin_university_ondemand_v1
// ('view'); nothing is counted here that the server did not count. What each step calls: 1 and 2 public.admin_ondemand_run_v1 (RunNow.jsx), 4 the same
// entry ('test', 'test_result'), 6 public.admin_mapping_modules_v1 ('activate', unchanged), 7 and 8 the entry ('admit') and
// public.admit_now_university_status_v1 (AdmitNow.jsx). There is no way to pass a version here, and nothing switches on by itself.
import React,{useEffect,useRef,useState}from'react'
import{ListChecks,RefreshCw,FlaskConical}from'lucide-react'
import{supabase}from'./lib/supabase'
import{plainError}from'./lib/errors'
import{held,joining,kept,release,reserve,statusTracker}from'./lib/ondemandRequests'
import{RunNowPanel}from'./RunNow'
import{AdmitNowPanel,FIELD_LABELS}from'./AdmitNow'
import{ReasonAction}from'./ProviderOnboarding'
import{Button,Loading,SectionTitle,StatusChip,fmtDate,fmtDateTime,fmtNumber,humanLabel}from'./ui-kit'

export const UNIVERSITY_ONDEMAND_RANK=4 // fixed: role rule (Pipeline Operator and above, as Run now and Admit now)
export const FIND_STEPS=['uniscout','website_discover'] // fixed: step 1 of the order (UI-UNIVERSITY-ONDEMAND.md)
export const CAPTURE_STEPS=['fetch'] // fixed: step 2, the planned pages that are not stored
const WATCH_MS=10000 // fixed: how often a running test is re-read (screen refresh, not an operating value)
const call=async(name,args)=>{const{data,error}=await supabase.rpc(name,args);if(error)throw error;return data}
const entry=(action,args)=>call('admin_university_ondemand_v1',{p_action:action,p_args:args})
const fieldName=f=>FIELD_LABELS[f]||humanLabel(f)
const words=r=>humanLabel(String(r??'').toLowerCase())

/** What one line of step 3 stands at, in words: [tone, label]. A version is never called passed unless the server recorded it. */
export function settingState(s){
  if(!s?.saved)return s?.on_version?['success','On']:['neutral','No settings saved']
  if(s.checked?.passed)return['info','Passed, not switched on']
  if(s.checked&&!s.checked.passed)return['danger','Did not pass']
  if(s.tested)return s.tested.state==='done'?['warn','Tested, waits for the check']:s.tested.state==='failed'||s.tested.state==='refused'?['danger','Test stopped']:['warn','Test running']
  return['warn','Saved, not tested']
}
/** The bundle report (admit_now_university_status_v1) in the shape the Admit now panel reads. */
export function bundleStatus(b,{providerId,name}){
  if(!b?.found)return{request_id:b?.bundle,found:false}
  const fields=b.fields||{},done=n=>Number(n?.filled||0)+Number(n?.replaced||0)
  return{request_id:b.bundle,found:true,state:b.settled?'done':'running',requested_at:b.created_at,refused:[],
    universities:[{provider_id:providerId,name,courses:null,state:b.settled?'done':'running',phase:null,receipts:Object.values(fields).reduce((a,x)=>a+done(x),0),...fields}]}
}

function Step({n,title,chip,children}){
  return<section className="uod-step" data-university-step={n}><h4 className="sl-h4"><span className="uod-n" aria-hidden>{n}</span> {title} {chip}</h4>{children}</section>
}
function Facts({list}){return<dl className="ui-kv">{list.filter(Boolean).map(([k,v])=><div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}</dl>}

function valueText(x){const v=(x.values||[]).filter(y=>y!=null).join(', ');return`${v}${x.period?` (${humanLabel(x.period)})`:''}`}
function TestResult({r}){
  const fields=Object.entries(r.fields||{})
  return<div className="m-page-stack" data-university-test-result data-university-test-settled={String(Boolean(r.settled))}>
    <p role="status"><StatusChip value={r.settled?'done':'running'} tone={r.settled?'success':'warn'} label={r.settled?'Test finished':'Test running'}/> {r.jobs?.[0]?.version?`Version ${r.jobs[0].version}: `:''}{fmtNumber(r.read)} of {fmtNumber(r.pages)} pages read{Number(r.failed)>0?`, ${fmtNumber(r.failed)} could not be read`:''}.
      {(r.jobs||[]).filter(j=>j.why).map(j=><small key={j.job} className="sl-sub"> {words(j.why)}.</small>)}</p>
    {(r.settled||r.read>0)&&<>
      {fields.length>0?<ul className="sd-desc" data-university-test-fields>{fields.map(([f,x])=><li key={f} data-university-test-field={f}><strong>{fieldName(f)}</strong>: a value on {fmtNumber(x.pages)} {Number(x.pages)===1?'page':'pages'}{Number(x.not_proved)>0?`, and on ${fmtNumber(x.not_proved)} more that still needs a second proof`:''}</li>)}</ul>
        :<p>No value was found on any page.</p>}
      <p data-university-test-nothing={r.nothing_found}>{fmtNumber(r.nothing_found)} {Number(r.nothing_found)===1?'page':'pages'} where these settings found nothing.</p>
      {(r.lines||[]).length>0&&<details><summary>Page by page</summary>
        <ul className="uod-pages">{r.lines.map(p=><li key={p.evidence_id} data-university-test-page={p.evidence_id}><strong>{p.course||'No course tied to this page'}</strong>
          {p.status!=='ok'?<span> could not be read</span>:!p.found?.length?<span> nothing found</span>:<ul>{p.found.map((x,i)=><li key={`${x.field}|${i}`}>{fieldName(x.field)}: <strong>{valueText(x)}</strong>{x.quote&&<small className="sl-sub"> “{x.quote}”</small>}</li>)}</ul>}
          {' '}<a className="cf-link" href={p.url} target="_blank" rel="noreferrer">page</a></li>)}</ul>
        {Number(r.listed)<Number(r.read)+Number(r.failed)&&<p className="sl-sub">{fmtNumber(r.listed)} pages are listed, those without a value first; the counts cover every page.</p>}</details>}
    </>}
  </div>
}

/** Step 4: one saved version, read on every stored course page. Writes nothing in the catalogue and switches nothing on. */
function TestStep({view,providerId,onDone}){
  const key=`university-test|${providerId}`
  const versions=view.versions||[]
  const[version,setVersion]=useState(()=>String(versions[0]?.version??'')),[busy,setBusy]=useState(false),[err,setErr]=useState(''),[result,setResult]=useState(null),[jobs,setJobs]=useState(null)
  const tracker=useRef(null);if(!tracker.current)tracker.current=statusTracker()
  const alive=useRef(true);useEffect(()=>{alive.current=true;return()=>{alive.current=false}},[])
  const check=async(list,tell=true)=>{const id=list.join(',')
    const r=await tracker.current.read(id,()=>entry('test_result',{provider_id:providerId,jobs:list}),v=>Boolean(v?.settled))
    if(!r||!alive.current)return
    if(r.kind==='error'){setErr(plainError(r.error));return}
    setErr('');setResult(r.value);if(r.value?.settled){release(key,id);if(tell)onDone?.()}}
  const follow=(list,tell)=>{tracker.current.start(list.join(','));setJobs(list);setResult(null);return check(list,tell)}
  const begin=s=>{if(!s?.jobs?.length){setErr(s?.why==='NO_STORED_COURSE_PAGE'?'This university has no stored course page yet. Capture its pages first (step 2).':'Nothing was sent to the reader.');return}
    return follow(s.jobs,true)}
  useEffect(()=>{const id=kept(key);if(id){follow(id.split(','),true);return}
    const p=joining(key);if(!p)return
    setBusy(true);p.then(s=>{if(alive.current)return begin(s)},e=>{if(alive.current)setErr(plainError(e))}).finally(()=>{if(alive.current)setBusy(false)})},[])// eslint-disable-line react-hooks/exhaustive-deps
  const running=Boolean(jobs)&&!result?.settled
  useEffect(()=>{if(!running)return undefined
    const t=setInterval(()=>check(jobs),WATCH_MS);return()=>clearInterval(t)},[jobs,running])// eslint-disable-line react-hooks/exhaustive-deps
  const test=async()=>{if(busy||running||held(key))return;setBusy(true);setErr('')
    const p=reserve(key,()=>entry('test',{provider_id:providerId,version:Number(version)}),s=>s?.jobs?.length?s.jobs.join(','):null,{version})
    if(!p){setBusy(false);return}
    try{const s=await p;if(alive.current)await begin(s)}catch(e){if(alive.current)setErr(plainError(e))}finally{if(alive.current)setBusy(false)}}
  const chosen=versions.find(v=>String(v.version)===version)
  if(!versions.length)return<p className="adp-note">No settings are saved for this university yet. Build them in the Reader workbench first.</p>
  return<div className="m-page-stack">
    <div className="sd-actions" style={{flexWrap:'wrap'}}>
      <label>Saved version <select value={version} disabled={busy||running} onChange={e=>setVersion(e.target.value)} data-university-test-version>{versions.map(v=><option key={v.version} value={v.version}>{`${v.version} (${humanLabel(v.state)}), ${fmtDate(v.at)}`}</option>)}</select></label>
      <Button compact variant="primary" disabled={!view.can?.test||busy||running||!version} onClick={test} data-university-test-btn>{busy||running?<RefreshCw size={13}/>:<FlaskConical size={13}/>} Test {chosen?.state==='draft'?'this draft':'this version'}</Button>
    </div>
    <p className="sl-sub">{chosen?.fields?.length?`It reads: ${chosen.fields.map(fieldName).join(', ')}. `:''}The test reads every stored course page of this university for {view.year}. It writes nothing and switches nothing on.</p>
    {!view.can?.test&&<p className="sl-sub" data-university-test-role>Testing settings is for the PIM Admin and above.</p>}
    {err&&<p className="fr-error" role="alert">{err}{jobs&&<>{' '}<Button compact onClick={()=>check(jobs)}>Check again</Button></>}</p>}
    {running&&!result&&<Loading compact label="Waiting for the reader…"/>}
    {result&&<TestResult r={result}/>}
    {(view.tests||[]).length>0&&<details><summary>Earlier tests</summary><ul className="sd-desc">{view.tests.map(t=><li key={t.job}>Version {t.version}, {fmtDateTime(t.at)}: {fmtNumber(t.pages)} pages, {humanLabel(t.state)} <Button compact disabled={busy||running} onClick={()=>follow([t.job],false)} data-university-test-show={t.job}>Show</Button></li>)}</ul></details>}
  </div>
}

/** Step 6: the existing switch, with its reason; the database checks the role and the version again. */
function SwitchOn({line,providerId,onDone}){
  const[msg,setMsg]=useState(null),[oldReader,setOldReader]=useState(false)
  const go=async reason=>{setMsg(null)
    try{const r=await call('admin_mapping_modules_v1',{p_action:'activate',p_args:{provider_id:providerId,module:line.module,version:line.saved.version,reason,switch_off_legacy:oldReader}})
      if(r?.activated){onDone?.();return}
      if(/legacy/i.test(r?.refused||''))setOldReader(true)
      setMsg(/legacy/i.test(r?.refused||'')?'The old reader still writes this field. Press again to switch it off in the same step.':`Not switched on: ${r?.refused||'the database refused it'}.`);throw new Error('refused')
    }catch(e){if(e.message!=='refused')setMsg(plainError(e));throw e}}
  return<li data-university-switch={line.field}>{fieldName(line.field)}, version {line.saved.version}: <ReasonAction label={oldReader?'Switch on, old reader off':'Switch on'} variant="primary" confirm="Switch on" testid={`university-switch-${line.field}`} onDo={go}/>{msg&&<p className="fr-error" role="alert">{msg}</p>}</li>
}

export function UniversityOnDemandPanel({rank,providerId,name,onClose,onError}){
  const[view,setView]=useState(null),[err,setErr]=useState(''),[more,setMore]=useState({})
  const alive=useRef(true),seq=useRef(0);useEffect(()=>{alive.current=true;return()=>{alive.current=false}},[])
  const load=async()=>{const n=++seq.current;try{const v=await entry('view',{provider_id:providerId});if(alive.current&&n===seq.current){setView(v);setErr('')}}catch(e){if(alive.current&&n===seq.current)setErr(plainError(e))}}
  useEffect(()=>{if(rank>=UNIVERSITY_ONDEMAND_RANK)load()},[providerId])// eslint-disable-line react-hooks/exhaustive-deps
  if(rank<UNIVERSITY_ONDEMAND_RANK)return null
  const f=view?.find,c=view?.capture,settings=view?.settings||[],rules=(view?.rules||[]).filter(r=>r.on_since||r.draft)
  const waiting=settings.filter(s=>s.saved&&s.tested?.state==='done'&&!s.checked),answered=settings.filter(s=>s.saved&&s.checked),ready=settings.filter(s=>s.may_switch_on),draftRules=rules.filter(r=>r.draft)
  const who=(view?.reviewers||[]).map(humanLabel).join(', ')
  const opener=(k,label)=><Button compact aria-expanded={Boolean(more[k])} onClick={()=>setMore(m=>({...m,[k]:!m[k]}))} data-university-open={k}>{more[k]?'Close':label}</Button>
  return<div className="adp-row-body university-ondemand" role="region" aria-label={`On demand: ${name}`} data-university-ondemand-panel={providerId}>
    <SectionTitle icon={ListChecks} title={`On demand: ${name}`} subtitle="From finding its pages to its live values. Each step shows where it stands now; nothing runs or switches on until you press it." action={<div className="sd-actions"><Button compact onClick={load} data-university-reload><RefreshCw size={13}/> Read again</Button><Button compact onClick={onClose}>Close</Button></div>}/>
    {err&&<p className="fr-error" role="alert" data-university-error>{err} <Button compact onClick={load}>Try again</Button></p>}
    {!view&&!err&&<Loading label={`Reading ${name}…`}/>}
    {view&&<>
      <Step n={1} title="Find pages (UniScout)" chip={<StatusChip value={f.map?.state||'none'} tone={f.map?.state==='done'?'success':'warn'} label={f.map?(f.map.state==='done'?`Site map of ${fmtDate(f.map.at)}`:'Site map not finished'):'No site map yet'}/>}>
        <Facts list={[['Addresses on the site map',f.map?.addresses==null?'not known':fmtNumber(f.map.addresses)],['Active courses open to international students',fmtNumber(f.courses)],['Courses without a page',fmtNumber(f.courses_without_page)]]}/>
        {f.map?.refused&&<p className="sl-sub">The last map was refused: {words(f.map.refused)}.</p>}
        {(f.roles||[]).length>0?<ul className="sd-desc" data-university-roles>{f.roles.map(r=><li key={r.role} data-university-role={r.role}>{humanLabel(r.role)}: {fmtNumber(r.found)} found, {fmtNumber(r.stored)} stored{Number(r.missing)>0?`, ${fmtNumber(r.missing)} missing`:''}{Number(r.failed)>0?`, ${fmtNumber(r.failed)} could not be fetched`:''}</li>)}</ul>:<p className="sl-sub">No page is listed for this university yet.</p>}
        {opener('find','Find its pages')}
        {more.find&&<RunNowPanel rank={rank} providerIds={[providerId]} fixed only={FIND_STEPS} onError={onError} onSettled={load}/>}
      </Step>
      <Step n={2} title="Capture what is missing" chip={<StatusChip value={Number(c.missing)>0?'missing':'done'} tone={Number(c.missing)>0?'warn':'success'} label={Number(c.missing)>0?`${fmtNumber(c.missing)} missing`:'Nothing missing'}/>}>
        <p>{fmtNumber(c.pages)} pages are stored{c.pages>0?`, read between ${fmtDate(c.oldest)} and ${fmtDate(c.newest)}`:''}. Stored pages are always used first; only the missing ones are fetched. The preview shows the credits before anything runs.</p>
        {opener('capture','Capture the missing pages')}
        {more.capture&&<RunNowPanel rank={rank} providerIds={[providerId]} fixed only={CAPTURE_STEPS} onError={onError} onSettled={load}/>}
      </Step>
      <Step n={3} title="Settings (UniFinder)">
        <ul className="uod-lines" data-university-settings>{settings.map(s=>{const[tone,label]=settingState(s);return<li key={s.field} data-university-setting={s.field}><strong>{fieldName(s.field)}</strong> <StatusChip value={label} tone={tone} label={label}/>
          <small className="sl-sub"> {[s.on_version?`on: version ${s.on_version}, since ${fmtDate(s.on_since)}`:'nothing is on',s.saved?`newest saved: version ${s.saved.version}, ${fmtDate(s.saved.at)}`:'',s.tested?`tested ${fmtDate(s.tested.at)} on ${fmtNumber(s.tested.pages)} pages`:''].filter(Boolean).join(' · ')}</small></li>})}
        {rules.map(r=><li key={r.rule} data-university-rule={r.field}><strong>{fieldName(r.field)}</strong> <StatusChip value={r.on_since?'on':'draft'} tone={r.on_since?'success':'warn'} label={r.on_since?'On':'Draft'}/>
          <small className="sl-sub"> {[r.on_since?`on since ${fmtDate(r.on_since)}`:'',r.draft?`a draft of ${fmtDate(r.draft.at)}`:''].filter(Boolean).join(' · ')}</small></li>)}</ul>
      </Step>
      <Step n={4} title="Test"><TestStep view={view} providerId={providerId} onDone={load}/></Step>
      <Step n={5} title="Check">
        {answered.length+waiting.length+draftRules.length===0?<p>Nothing waits for a check.</p>:<ul className="sd-desc" data-university-checks>
          {answered.map(s=><li key={s.field} data-university-check={s.field}>{fieldName(s.field)}, version {s.saved.version}: {s.checked.passed?'passed':'did not pass'}{s.checked.cases!=null?`, ${fmtNumber(s.checked.matched)} of ${fmtNumber(s.checked.cases)} checked pages right`:''}, {fmtDate(s.checked.at)}{s.checked.why?`. ${s.checked.why}`:''}</li>)}
          {waiting.map(s=><li key={s.field} data-university-check-waits={s.field}>{fieldName(s.field)}, version {s.saved.version}: tested, waits for the independent check{who?` (${who})`:''}</li>)}
          {draftRules.map(r=><li key={r.rule} data-university-check-rule={r.field}>{fieldName(r.field)}, draft of {fmtDate(r.draft.at)}: {r.draft.reviewed?`read by ${r.draft.reviewer||'a reviewer'}, ${fmtDate(r.draft.reviewed_at)}`:`waits for the independent check${who?` (${who})`:''}`}</li>)}</ul>}
        <p className="sl-sub">The check is made by someone other than the author. It cannot be given here.</p>
      </Step>
      <Step n={6} title="Switch on">
        {ready.length===0?<p>No tested and passed version waits to be switched on.</p>:view.can?.switch_on?<ul className="sd-desc">{ready.map(s=><SwitchOn key={`${s.field}|${s.saved.version}`} line={s} providerId={providerId} onDone={load}/>)}</ul>
          :<p data-university-switch-role>{ready.map(s=>`${fieldName(s.field)}, version ${s.saved.version}`).join('; ')}: a Platform Admin switches {ready.length===1?'it':'them'} on.</p>}
      </Step>
      <Step n={7} title="Admit, and the result">
        <div data-admit-now-row-panel={providerId} role="region" aria-label={`Admit now: ${name}`}>
          <AdmitNowPanel key={view.provider_id} rank={rank} providerIds={[providerId]} fixed onError={onError} route={{fields:view.admit_fields||[],last:view.last_admit?.bundle||null,
            start:async fields=>{const r=await entry('admit',{provider_id:providerId,fields});return{request_id:r.bundle,refused:[]}},
            read:async id=>bundleStatus(await call('admit_now_university_status_v1',{p_bundle:id}),{providerId,name})}}/>
        </div>
      </Step>
      <details onToggle={e=>{if(e.currentTarget.open)setMore(m=>({...m,steps:true}))}} data-university-more><summary>Run chosen steps of the whole workflow</summary>
        {more.steps&&<div data-run-now-row-panel={providerId} role="region" aria-label={`Run now: ${name}`}><RunNowPanel rank={rank} providerIds={[providerId]} fixed onError={onError} onSettled={load}/></div>}</details>
    </>}
  </div>
}

/** Reader workbench › Universities: the button on a university's row. */
export function UniversityOnDemandButton({rank,providerId,name,open,onToggle}){
  if(rank<UNIVERSITY_ONDEMAND_RANK)return null
  return<Button compact aria-expanded={open} onClick={onToggle} data-university-ondemand-row={providerId} title={`${name}: find pages, capture, test, switch on and admit`}><ListChecks size={13}/> On demand</Button>
}
