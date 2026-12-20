// Layer 2 › Adapters (v2.15.200, CF-247 Decision 254). Platform Admin, 6 Oct 2026 15:25: "Adapters Lifecycle needs to
// managed in better UI experience. Where they are created, should have qualify and admit and then toggle on/off for
// editing and reruns, if they are switched off what are the consequences. they should have schedule to run - which is
// read pages from Evidence or Fire crawler if the page hash changes? Adapter can be visually created as well. Try to
// combine then in a single UI experience." 15:31 "Under Layer2 ... anything cascading action or information produces like
// English fees would be bounded at same place." 15:38: Coverage › Universities retired into this screen.
//
// One collapsed row per university with an adapter or in the Firecrawl targets (public.admin_adapters 'list'). Opening a
// row reads that university in full (admin_adapters 'detail') and holds everything about it: coverage, the switch and its
// consequences, Qualify and Admit as tasks, the adapter builder and editor, the read schedule, central pages, the fee
// range, hosted courses, the Firecrawl target, history and the course table. Tick rows (or tick every row the filters
// show) to Qualify, Admit, read pages again, switch on or off, or set the read cycle for many at once.
// Rules kept: Qualify only measures. Admit is its own deliberate step (Platform Admin, with a reason) and admits only the
// fields an adapter passed in its latest Qualify. Values entered or locked by hand are never changed. Thresholds and the
// read-cycle bounds come from the database, not from this file.
import React,{useEffect,useMemo,useRef,useState}from'react'
import{RefreshCw,ChevronRight,CheckCircle2,XCircle,Power,CalendarClock}from'lucide-react'
import{supabase}from'./lib/supabase'
import JobButton from'./JobButton'
import Card,{useCardOpen,rememberOpen}from'./Card'
import{Button,Empty,Loading,SectionTitle,fmtDate,fmtDateTime,fmtNumber}from'./ui-kit'
import{Pill,Coverage,PolicyCell,AttachPage,CourseTable,FeeRangeCell,FeeRangeSettings,HostedPanel,AwardLinkSettings,RereadPanel,FeeRangePanel,ADAPTER,FIELD,SourcePill}from'./UniversitiesCoverage'
import{AdapterEditor,AdapterEvaluation,FirecrawlRuns,FirecrawlTargets}from'./FirecrawlWork'
import{STEP,STOP,Journey,ReasonAction}from'./ProviderOnboarding'
import{StatusChip}from'./ui-kit'
import{hrefFor}from'./nav-map'
import{RunNowRowButton,RunNowRowPanel}from'./RunNow' // COORD-S1 release 62, Amendment 4
import{AdmitNowRowButton,AdmitNowRowPanel}from'./AdmitNow' // CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-11 to UI-15; temporary)
import'./layer23.css'
import{plainError}from'./lib/errors'
// v2.15.300 (Platform Admin, 20 Oct 2026, Layer 2/3 "Operations first"): with merged, this is Layer 2/3 › Universities: the Adapters rows plus
// every university in onboarding (public.admin_layer23('universities')), each with its journey stage, why it stopped, its Inbox items and
// Retry or Stop; the old Onboarding tab's list. Read-only explanations (how an adapter goes live, what each university needs next, the
// page-fee dry run) are left out: the Inbox and Operations carry what needs doing.
const needsPerson=o=>o?.status==='stopped'&&['nothing_ready','approve_central'].includes(o?.stop_reason)
const stepOf=o=>!o?null:needsPerson(o)?[o.stop_reason==='approve_central'?'Approve central pages':'Needs a person','warning']:(o.status==='scholarships'&&STEP[o.phase])||STEP[o.status]||[o.status,'neutral']
function StageCell({row}){const o=row.onboarding,st=stepOf(o)
  return <span className="adp-chips l23-stage" data-uni-stage={o?.status||'none'}>{st?<StatusChip value={o.status} tone={st[1]} label={st[0]}/>:<small className="sl-sub">Not in onboarding</small>}
    {o?.status==='stopped'&&STOP[o.stop_reason]&&!needsPerson(o)&&<small className="l23-stop">{STOP[o.stop_reason][0]}</small>}
    {Number(row.inbox)>0&&<a className="cf-link l23-inbox-link" href={hrefFor('layer4','inbox',{provider:row.provider_id})} data-uni-inbox={row.inbox}>{fmtNumber(row.inbox)} in Inbox →</a>}</span>}

const errText=e=>plainError(e) // v2.15.341 (UI audit Phase 0): one plain reading, no internals
const ask=t=>{const r=window.prompt(`${t}\n\nReason (kept in the log):`);return r&&r.trim().length>=4?r.trim():null}
const QFIELDS=['intakes','english','fee','delivery']
const KIND_LABEL={qualify_adapters:'Qualify',admit_qualified:'Admit',reread_pages:'Read pages again',firecrawl_run:'Firecrawl run',adapter_apply:'Apply the reader',central_page_read:'Central page'}
const STATE_TONE={queued:'neutral',running:'info',paused:'warning',done:'success',failed:'danger',cancelled:'neutral'}
const ACTION_LABEL={uni_adapter_admit:'Admission changed',uni_adapter_exclude:'Course excluded',uni_adapter_request:'Improvement asked',uni_adapter_request_answer:'Request answered',uni_adapter_switch:'Switched',uni_adapter_read_cycle:'Read cycle set',
  uni_adapter_save:'Reader saved',uni_adapter_apply:'Reader applied',uni_adapter_preview:'Reader previewed',job_start:'Task started'}
const COUNTRY={AU:'Australia',NZ:'New Zealand',CA:'Canada'}
const share=v=>`${Math.round(Number(v||0)*100)}%`

// What switching off does, in plain words. Shown next to the switch and in the bulk bar.
const OFF_EFFECT='Switched off, the reader is not applied to pages read from now on: the general reader reads them instead, and nothing the reader reads is admitted. Values it already admitted stay in the catalogue. Values entered or locked by hand are never changed. Its settings are kept, so it can be edited, tested and switched on again.'
const ON_EFFECT='Switched on, the reader is applied to every page of this university read from now on (and when you press Apply or Read pages again). What it reads is admitted only for the fields admitted below, and only after a deliberate Admit.'

// A block inside an open row. Closed by default; whether a kind of block is open is remembered for the browser session
// (the same for every university), and its content is read only while it is open.
function Block({id,title,meta,initial=false,children,...rest}){
  const[open,setOpen]=useCardOpen(`adapters.block.${id}`,initial)
  return <section className={`adp-block${open?' is-open':''}`} data-ad-block={id} {...rest}>
    <button type="button" className="adp-row-name" aria-expanded={open} onClick={()=>setOpen(!open)}><ChevronRight size={14} className="cf-card-chev" style={{transform:open?'rotate(90deg)':undefined}} aria-hidden/><strong>{title}</strong>{meta&&<small className="sl-sub">{meta}</small>}</button>
    {open&&<div className="cf-card-body">{children}</div>}
  </section>
}

function AdapterPill({a}){const[l,t]=a?(ADAPTER[a.state]||[a.state,'neutral']):['No reader','neutral'];return <Pill tone={t}>{l}</Pill>}
function Fields({list,tone='success'}){return (list||[]).length?<span className="adp-chips">{list.map(f=><Pill key={f} tone={tone}>{FIELD[f]||f}</Pill>)}</span>:null}

// ---- one university, open --------------------------------------------------------------------------------------------
function Row({row,settings,can,canQualify,picked,onPick,open,onOpen,onChanged,onError,rangeOf,merged,canOnboard,lite,rank=0}){
  const[d,setD]=useState(null),[busy,setBusy]=useState(false),[runNow,setRunNow]=useState(false),[admitNow,setAdmitNow]=useState(false)
  const pid=row.provider_id
  const load=()=>supabase.rpc('admin_adapters',{p_action:'detail',p_args:{provider_id:pid}}).then(({data,error})=>{if(error)throw error;setD(data)}).catch(e=>onError?.(errText(e)))
  useEffect(()=>{if(open&&!lite)load()},[open,pid])
  const a=row.adapter,q=row.qualify,passing=q?.passing||[]
  const refresh=()=>{load();onChanged?.()}
  const switchOn=async on=>{const reason=ask(`${on?'Switch on':'Switch off'} the reader for ${row.name}?\n\n${on?ON_EFFECT:OFF_EFFECT}`);if(!reason)return
    setBusy(true);try{const{error}=await supabase.rpc('admin_adapters',{p_action:'set_on',p_args:{provider_ids:[pid],on,reason}});if(error)throw error;refresh()}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  const setCycle=async()=>{const cur=d?.schedule?.read_cycle_days
    const v=window.prompt(`Read the pages of ${row.name} again every how many days? ${settings.read_cycle_min} to ${settings.read_cycle_max}. Leave empty for the platform default (${settings.read_cycle_default} days).`,cur??'')
    if(v===null)return;const days=v.trim()===''?null:Number(v);if(days!==null&&!(Number.isInteger(days)&&days>=settings.read_cycle_min&&days<=settings.read_cycle_max)){onError?.(`The read cycle is ${settings.read_cycle_min} to ${settings.read_cycle_max} days, or empty for the default.`);return}
    const reason=ask(`Set the read cycle of ${row.name} to ${days??`the default (${settings.read_cycle_default})`} days? The next read of each page already read moves to its last read plus this cycle.`);if(!reason)return
    setBusy(true);try{const{error}=await supabase.rpc('admin_adapters',{p_action:'set_cycle',p_args:{provider_ids:[pid],days,reason}});if(error)throw error;refresh()}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  const target=async inc=>{const reason=ask(inc?`Add ${row.name} to the Firecrawl targets? Firecrawl may then be used for its pages (Read pages and Find pages runs).`:`Take ${row.name} out of the Firecrawl targets? Firecrawl will not be used for it. Pages are still read plainly where they can be.`);if(!reason)return
    setBusy(true);try{const{error}=await supabase.rpc('admin_firecrawl_write',{p_action:'target',p_args:{provider_id:pid,included:inc,reason}});if(error)throw error;refresh()}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  const u=d?{...d,provider_id:pid,name:row.name}:null
  const last=d?.qualifications?.[0]
  return <article className={`adp-row${open?' is-open':''}`} data-adapter-row={pid}>
    <div className="adp-row-head">
      <input type="checkbox" aria-label={`Tick ${row.name}`} checked={picked} onChange={()=>onPick(pid)}/>
      <button type="button" className="adp-row-name" aria-expanded={open} onClick={()=>onOpen(open?null:pid)}>
        <ChevronRight size={15} className="cf-card-chev" style={{transform:open?'rotate(90deg)':undefined}} aria-hidden/>
        <span><strong>{row.name}</strong><small className="sl-sub">{[row.country,row.state].filter(Boolean).join(' · ')}{row.university?'':' · not a university'}</small></span></button>
      {merged&&<StageCell row={row}/>}
      <span className="adp-chips"><AdapterPill a={a}/>{a?.state==='admitting'&&<Fields list={a.fields}/>}</span>
      <span className="adp-chips adp-hide-sm" title="Fields that passed in the latest Qualify">{q?(passing.length?<><small className="sl-sub">Passed:</small><Fields list={passing} tone="info"/></>:<small className="sl-sub">Qualify: nothing passed</small>):<small className="sl-sub">Not qualified yet</small>}{q&&<small className="sl-sub">{fmtDate(q.at)}</small>}</span>
      <span className="adp-hide-sm"><small className="sl-sub">{fmtNumber(row.pages_read)} of {fmtNumber(row.pages)} pages read{row.next_read?` · next read ${fmtDate(row.next_read)}`:''}</small>
        {row.target&&<Pill tone={row.target.included?'info':'neutral'}>{row.target.included?'Firecrawl target':'Not a Firecrawl target'}</Pill>}</span>
      {/* SS-020 step 4 (Decision 269, 3 Nov 2026): the one-click Build adapter (Decision 267) is a row action here; it was its own tab */}
      {merged&&<a className="cf-link adp-hide-sm" href={hrefFor('layer2','universities',{build:pid})} data-uni-build title="Reader readiness: readiness by field, one-click admit">Build</a>}
      {merged&&<a className="cf-link adp-hide-sm" href={hrefFor('layer2','builder',{provider:pid})} data-uni-builder title="Open in the Reader workbench">Builder</a>}
      {/* v2.15.306 Plan link: CF-247 UI-V743-Navigation retired the Enrichment plan screen (its address opens the Reader workbench) */}
      {/* COORD-S1 release 62 (Amendment 4): Run now, this university from its stored pages (Pipeline Operator and above; spend steps Platform Admin only) */}
      {merged&&<RunNowRowButton rank={rank} providerId={pid} name={row.name} open={runNow} onToggle={()=>setRunNow(!runNow)}/>}
      {/* CF-247 Throwaway-BasicAdmitNow (temporary): Admit now, this university's links, fees and intakes through the existing writers */}
      {merged&&<AdmitNowRowButton rank={rank} providerId={pid} name={row.name} open={admitNow} onToggle={()=>setAdmitNow(!admitNow)}/>}
      <Button compact onClick={()=>onOpen(open?null:pid)} aria-label={`${open?'Close':'Open'} ${row.name}`}>{open?'Close':'Open'}</Button>
    </div>
    {merged&&runNow&&<RunNowRowPanel rank={rank} providerId={pid} name={row.name} onClose={()=>setRunNow(false)} onError={onError}/>}
    {merged&&admitNow&&<AdmitNowRowPanel rank={rank} providerId={pid} name={row.name} onClose={()=>setAdmitNow(false)} onError={onError}/>}
    {open&&<div className="adp-row-body" data-adapter-detail={pid}>
      {merged&&row.onboarding&&<Onboarding row={row} can={canOnboard} onDone={onChanged} onError={onError}/>}
      {lite?<p className="adp-note">The reader, its pages and its courses are shown to Pipeline Operators and above.</p>:
      !d?<Loading label={`Loading ${row.name}…`}/>:<>
      <div className="adp-grid" data-adapter-coverage>
        <div><small className="sl-sub">Intakes</small><Coverage part={d.intakes} courses={d.courses}/></div>
        <div><small className="sl-sub">English</small><Coverage part={d.english} courses={d.courses}/></div>
        <div><small className="sl-sub">Fees</small><Coverage part={d.fee} courses={d.courses}/></div>
        <div><small className="sl-sub">Central English rule</small><PolicyCell p={d.english_policy} pages={d.central_pages} kind="english_policy"/></div>
        <div><small className="sl-sub">Key dates</small><PolicyCell p={d.calendar} pages={d.central_pages} kind="intake_calendar"/></div>
        <div><small className="sl-sub">Whole-course fees</small><FeeRangeCell r={rangeOf[pid]}/></div>
      </div>

      <Block id="switch" title="Switch, Qualify and Admit" meta={a?`${(ADAPTER[a.state]||[a.state])[0]}${a.state==='admitting'?`: ${(a.fields||[]).map(f=>FIELD[f]||f).join(', ')}`:''}`:'No reader yet: build one below'} data-adapter-lifecycle={pid}>
        {!a?<p className="adp-note">This university has no reader. Build one under <strong>Build and test the reader</strong>, save it switched on, then Qualify it here.</p>:<>
          <div className="adp-actions">
            <AdapterPill a={a}/>
            {can&&(a.state==='off'?<Button compact variant="primary" disabled={busy} onClick={()=>switchOn(true)} data-adapter-switch="on"><Power size={13}/> Switch on</Button>
              :<Button compact disabled={busy} onClick={()=>switchOn(false)} data-adapter-switch="off"><Power size={13}/> Switch off</Button>)}
          </div>
          <p className="adp-note" data-adapter-consequence>{a.state==='off'?OFF_EFFECT:ON_EFFECT}</p>
          <h4 className="sl-h4">1. Qualify (measures only, admits nothing)</h4>
          <p className="adp-note">A field passes when the reader reads it on at least {share(settings.min_read_share)} of the pages read and agrees with the catalogue on at least {share(settings.min_agree_share)} of the values both hold (settings on Models &amp; services › Firecrawl).</p>
          <JobButton kind="qualify_adapters" scope={pid} args={{provider_ids:[pid],adapter_state:'any'}} label="Qualify this reader" disabled={!canQualify||a.state==='off'}
            question={`Qualify the reader for ${row.name}? It measures what the reader reads on the stored pages against the admission rules. Nothing is admitted.`} onFinished={refresh}/>
          {a.state==='off'&&<small className="sl-sub">Switch the reader on to Qualify it.</small>}
          {last?<div className="cf-table-wrap"><table className="cf-table tm-table" data-adapter-qualify><thead><tr><th>Field</th><th>Result</th><th className="num">Read on</th><th className="num">Agrees</th><th>Why</th></tr></thead><tbody>
            {QFIELDS.map(f=>{const x=(last.fields||{})[f];if(!x)return null;return <tr key={f}><td>{FIELD[f]||f}</td><td><span className={`adp-field ${x.pass?'adp-pass':'adp-fail'}`}>{x.pass?<CheckCircle2 size={13}/>:<XCircle size={13}/>}{x.pass?'Passes':'Does not pass'}</span></td>
              <td className="num">{fmtNumber(x.read)} ({share(x.read_share)})</td><td className="num">{x.agree_share==null?'—':share(x.agree_share)}</td><td><small className="sl-sub">{x.why}</small></td></tr>})}
          </tbody></table><small className="sl-sub">Latest Qualify {fmtDateTime(last.at)} · {fmtNumber(last.pages_read)} pages read · {last.title}</small></div>:<p className="adp-note">Not qualified yet.</p>}
          <h4 className="sl-h4">2. Admit (the deliberate step)</h4>
          <p className="adp-note">Admits only the fields that passed in the latest Qualify{passing.length?` (${passing.map(f=>FIELD[f]||f).join(', ')})`:''}. Fields already admitted stay. Values entered or locked by hand are never changed.</p>
          <JobButton kind="admit_qualified" scope={pid} args={{provider_ids:[pid]}} label="Admit the passing fields" disabled={!can||a.state==='off'||!passing.some(f=>!(a.fields||[]).includes(f))}
            question={`Admit ${passing.filter(f=>!(a.fields||[]).includes(f)).map(f=>FIELD[f]||f).join(', ')} from the reader for ${row.name}? Values entered or locked by hand are never changed.`} onFinished={refresh}/>
          {!can&&<small className="sl-sub">A Platform Admin admits.</small>}
          {can&&a.state!=='off'&&passing.length>0&&!passing.some(f=>!(a.fields||[]).includes(f))&&<small className="sl-sub">Every passing field is already admitted.</small>}
        </>}
      </Block>

      <Block id="build" title="Build and test the reader" meta="Visual builder, settings, preview, Apply, what it read, exclusions">
        <AdapterEditor providerId={pid} onError={onError}/>
      </Block>

      <Block id="schedule" title="Read schedule" meta={`Every ${d.schedule?.read_cycle_days??settings.read_cycle_default} days${d.schedule?.read_cycle_days?'':' (default)'}${d.schedule?.next_read?` · next ${fmtDate(d.schedule.next_read)}`:''}`} data-adapter-schedule={pid}>
        <p className="adp-note">Each course page that has been read is read again on its cycle. A page whose content (hash) has not changed keeps its evidence. A changed page is stored as new evidence and the reader, when switched on, reads it. Pages a plain read cannot open go to Firecrawl only if the university is a Firecrawl target.</p>
        <div className="adp-grid">
          <div><small className="sl-sub">Read cycle</small><strong>{d.schedule?.read_cycle_days??settings.read_cycle_default} days</strong>{!d.schedule?.read_cycle_days&&<small className="sl-sub"> platform default</small>}</div>
          <div><small className="sl-sub">Next read</small><strong>{fmtDateTime(d.schedule?.next_read)}</strong></div>
          <div><small className="sl-sub">Last read</small><strong>{fmtDateTime(d.schedule?.last_read)}</strong></div>
          <div><small className="sl-sub">Due within 7 / 30 days</small><strong>{fmtNumber(d.schedule?.due_7_days)} / {fmtNumber(d.schedule?.due_30_days)}</strong></div>
        </div>
        <p className="adp-note">Pages by state: {Object.entries(d.schedule?.by_status||{}).map(([k,n])=>`${k.replace(/_/g,' ')} ${fmtNumber(n)}`).join(' · ')||'none'}</p>
        {can&&a&&<div className="adp-actions"><Button compact disabled={busy} onClick={setCycle}><CalendarClock size={13}/> Set the read cycle</Button></div>}
        <RereadPanel ids={[pid]} names={[row.name]} can={can} onDone={refresh} onError={onError}/>
      </Block>

      <Block id="central" title="Central pages (English, key dates)" meta={`${fmtNumber((d.central_pages||[]).length)} attached`}>
        {can&&<AttachPage u={u} onDone={refresh} onError={onError}/>}
        {(d.central_pages||[]).length>0?<ul className="tn-list uc-pages">{d.central_pages.map((p,i)=><li key={i}><Pill tone={p.status==='read'||p.status==='parsed'?'success':p.status==='found'?'warning':'neutral'}>{p.kind==='english_policy'?'English':'Key dates'} · {String(p.status).replace(/_/g,' ')}</Pill> <a className="cf-link" href={p.url} target="_blank" rel="noreferrer">{p.url}</a>{p.read_at&&<small className="sl-sub"> read {fmtDateTime(p.read_at)}</small>}{p.evidence_id&&<a className="cf-link" href={`#evidence?evidence_id=${encodeURIComponent(p.evidence_id)}`}> evidence</a>}</li>)}</ul>:<p className="adp-note">No central page attached.</p>}
        <p className="adp-note">A central page is read through Firecrawl and parsed into a proposal. Approve it in the <a className="cf-link" href="#layer-2-discovery?tab=builder">Reader workbench</a> (1.3), or across universities on <a className="cf-link" href="#layer-2-discovery?tab=universities">Reader workbench › Universities</a>. The central rule fills courses whose own page gives no value.</p>
      </Block>

      <Block id="fees" title="Fee range and rules" meta="Indicative whole-course fees">
        <FeeRangePanel u={u} can={can} onDone={onChanged} onError={onError}/>
      </Block>

      <Block id="hosted" title="Hosted courses" meta="Exit and nested awards, shared pages, double degrees">
        <HostedPanel u={u} can={can} onError={onError}/>
      </Block>

      <Block id="firecrawl" title="Firecrawl target" meta={row.target?(row.target.included?'In the targets':'Out of the targets'):'Not in the target list'}>
        <p className="adp-note">{row.target?.included?'Firecrawl may be used for this university: pages that refuse a plain read, and searching its site for missing course pages.':'Firecrawl is not used for this university. Its pages are read plainly where they can be.'}{row.target?.override_reason?` Set by hand: ${row.target.override_reason}.`:row.target?.rule_match?' Matched by the targets rule.':row.target?.rule_reason?` Not matched by the targets rule: ${row.target.rule_reason}.`:''}</p>
        {can&&<Button compact disabled={busy} onClick={()=>target(!row.target?.included)}>{row.target?.included?'Take out of the targets':'Add to the targets'}</Button>}
      </Block>

      <Block id="history" title="History" meta={`${fmtNumber((d.tasks||[]).length)} tasks · ${fmtNumber((d.log||[]).length)} changes`} data-adapter-history={pid}>
        {(d.tasks||[]).length>0?<div className="cf-table-wrap"><table className="cf-table"><thead><tr><th>Task</th><th>State</th><th>When</th></tr></thead><tbody>
          {d.tasks.map(j=><tr key={j.id}><td>{j.title}<small className="sl-sub">{KIND_LABEL[j.kind]||j.kind}</small></td><td><Pill tone={STATE_TONE[j.state]||'neutral'}>{j.state}</Pill></td><td>{fmtDateTime(j.finished_at||j.created_at)}</td></tr>)}
        </tbody></table></div>:<p className="adp-note">No tasks yet.</p>}
        {(d.log||[]).length>0&&<ul className="tm-events">{d.log.map((e,i)=><li key={i}><small className="sl-sub">{fmtDateTime(e.at)}{e.by?` · ${e.by}`:''}</small> {ACTION_LABEL[e.action]||e.action.replace(/_/g,' ')}{e.detail?.on!=null?` ${e.detail.on?'on':'off'}`:''}{e.detail?.days!==undefined?` ${e.detail.days??'default'}`:''}{e.detail?.fields?`: ${(e.detail.fields||[]).join(', ')}`:''}{e.detail?.reason?` · ${e.detail.reason}`:''}</li>)}</ul>}
        <p className="adp-note">Every task, with its full result, is also under <a className="cf-link" href="#scheduled-jobs?tab=jobs">Scheduled jobs › Jobs</a>. Running tasks are in the Task manager.</p>
      </Block>

      <Block id="courses" title="Courses" meta={`${fmtNumber(d.courses)} courses · ${fmtNumber(d.pages_read)} pages read`}>
        <CourseTable u={u} onError={onError}/>
        <p className="sl-sub uc-legend">Where a value came from: <SourcePill source="adapter"/> <SourcePill source="central"/> <SourcePill source="reader"/> <SourcePill source="hand"/> <SourcePill source="missing"/></p>
      </Block>
      </>}
    </div>}
  </article>
}

// v2.15.300: one university's onboarding in its row (from the old Onboarding tab): stage, why it stopped and what to do, Retry or Stop, journey
function Onboarding({row,can,onDone,onError}){
  const o=row.onboarding,stop=o.status==='stopped'?STOP[o.stop_reason]:null
  const act=async(action,reason)=>{try{const{error}=await supabase.rpc('admin_provider_onboarding',{p_action:action,p_args:{ids:[o.id],reason}});if(error)throw error;onDone?.()}catch(e){onError?.(errText(e));throw e}}
  return <Block id="journey" initial title="Onboarding" meta={`${(stepOf(o)||['—'])[0]}${o.updated_at?` · ${fmtDateTime(o.updated_at)}`:''}`} data-uni-onboarding={row.provider_id}>
    {o.note&&<p className="adp-note">{o.note}</p>}
    {stop&&<p className="adp-note" data-uni-stop-help><strong>{stop[0]}.</strong> What to do: {stop[1]}</p>}
    {can&&<div className="sd-actions">
      {o.status==='stopped'&&<ReasonAction label="Retry from the step that stopped" testid="uni-retry" onDo={r=>act('retry',r)}/>}
      {!['done','cancelled','stopped'].includes(o.status)&&<ReasonAction label="Stop onboarding" testid="uni-stop" onDo={r=>act('stop',r)}/>}
    </div>}
    <Journey id={o.id}/>
  </Block>
}

// ---- the many ticked -------------------------------------------------------------------------------------------------
function Bulk({ids,rows,settings,can,canQualify,onClear,onChanged,onError,canOnboard}){
  const[busy,setBusy]=useState(false),[reread,setReread]=useState(false)
  const withAdapter=rows.filter(r=>r.adapter).map(r=>r.provider_id)
  const on=rows.filter(r=>r.adapter&&r.adapter.state!=='off').map(r=>r.provider_id)
  const passing=rows.filter(r=>r.adapter&&r.adapter.state!=='off'&&(r.qualify?.passing||[]).some(f=>!(r.adapter.fields||[]).includes(f))).map(r=>r.provider_id)
  const call=async(action,args,question)=>{const reason=ask(question);if(!reason)return;setBusy(true);try{const{error}=await supabase.rpc('admin_adapters',{p_action:action,p_args:{...args,reason}});if(error)throw error;onChanged?.()}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  const cycle=()=>{const v=window.prompt(`Read the pages of the ${fmtNumber(withAdapter.length)} ticked universities with a reader again every how many days? ${settings.read_cycle_min} to ${settings.read_cycle_max}. Leave empty for the platform default (${settings.read_cycle_default} days).`,'')
    if(v===null)return;const days=v.trim()===''?null:Number(v);if(days!==null&&!(Number.isInteger(days)&&days>=settings.read_cycle_min&&days<=settings.read_cycle_max)){onError?.(`The read cycle is ${settings.read_cycle_min} to ${settings.read_cycle_max} days, or empty for the default.`);return}
    call('set_cycle',{provider_ids:withAdapter,days},`Set the read cycle of ${fmtNumber(withAdapter.length)} universities to ${days??`the default (${settings.read_cycle_default})`} days?`)}
  return <div className="adp-bulk" data-adapters-bulk>
    <strong>{fmtNumber(ids.length)} ticked</strong><small className="sl-sub">{fmtNumber(withAdapter.length)} with a reader · {fmtNumber(on.length)} switched on · {fmtNumber(passing.length)} with a passing field not yet admitted</small>
    <JobButton kind="qualify_adapters" scope="adapters" args={{provider_ids:on,adapter_state:'any'}} label={`Qualify ${fmtNumber(on.length)}`} disabled={!canQualify||on.length===0}
      question={`Qualify the ${fmtNumber(on.length)} ticked readers that are switched on? It measures only. Nothing is admitted.`} onFinished={onChanged}/>
    <JobButton kind="admit_qualified" scope="adapters" args={{provider_ids:passing}} label={`Admit ${fmtNumber(passing.length)}`} disabled={!can||passing.length===0} variant={undefined}
      question={`Admit the fields that passed in each reader's latest Qualify, for ${fmtNumber(passing.length)} readers? Fields already admitted stay. Values entered or locked by hand are never changed.`} onFinished={onChanged}/>
    {can&&<Button compact disabled={busy||withAdapter.length===0} onClick={()=>call('set_on',{provider_ids:withAdapter,on:true},`Switch on ${fmtNumber(withAdapter.length)} readers?\n\n${ON_EFFECT}`)}><Power size={13}/> Switch on</Button>}
    {can&&<Button compact disabled={busy||on.length===0} onClick={()=>call('set_on',{provider_ids:on,on:false},`Switch off ${fmtNumber(on.length)} readers?\n\n${OFF_EFFECT}`)}><Power size={13}/> Switch off</Button>}
    {can&&<Button compact disabled={busy||withAdapter.length===0} onClick={cycle}><CalendarClock size={13}/> Read cycle</Button>}
    <Button compact onClick={()=>setReread(!reread)} aria-expanded={reread}>Read pages again…</Button>
    {canOnboard&&(()=>{const st=rows.filter(r=>r.onboarding?.status==='stopped').map(r=>r.onboarding.id),go=rows.filter(r=>r.onboarding&&!['done','cancelled','stopped'].includes(r.onboarding.status)).map(r=>r.onboarding.id)
      const run=async(action,list,reason)=>{try{const{error}=await supabase.rpc('admin_provider_onboarding',{p_action:action,p_args:{ids:list,reason}});if(error)throw error;onChanged?.()}catch(e){onError?.(errText(e));throw e}}
      return <><ReasonAction label={`Retry onboarding (${fmtNumber(st.length)})`} testid="bulk-retry" disabled={!st.length} onDo={r=>run('retry',st,r)}/><ReasonAction label={`Stop onboarding (${fmtNumber(go.length)})`} testid="bulk-stop" disabled={!go.length} onDo={r=>run('stop',go,r)}/></>})()}
    <Button compact onClick={onClear}>Clear</Button>
    {reread&&<div style={{flexBasis:'100%'}}><RereadPanel ids={ids} names={rows.map(r=>r.name)} can={can} onClose={()=>setReread(false)} onDone={onChanged} onError={onError}/></div>}
  </div>
}

// ---- the screen ------------------------------------------------------------------------------------------------------
// Decision 255 (6 Oct 2026), Rule 2 (8 Oct 2026): a read-only measure of the page-fee rule. It changes nothing; a card that is closed reads nothing.
// CF-247 F-INT (Platform Admin 11 Nov 2026): the calendar status of each provider with intake rows waiting for a date. Read only.
const CAL_STATUS={approved_2027:['Approved 2027 calendar','good'],read_2027_not_approved:['2027 starts read, not approved','warn'],approved_earlier_edition:['Approved, earlier edition only','warn'],stored_no_2027:['Stored, no 2027 start read','warn'],read_failed:['Calendar found, read failed','bad'],none_found:['No calendar found','bad']}
const CAL_ORDER=['none_found','read_failed','stored_no_2027','approved_earlier_edition','read_2027_not_approved','approved_2027']
export function CalendarStatus({onError}){
  const[d,setD]=useState(null),[busy,setBusy]=useState(false),[only,setOnly]=useState('')
  const run=()=>{setBusy(true);supabase.rpc('admin_calendar_status_read',{p_args:{}}).then(({data,error})=>{if(error)throw error;setD(data)}).catch(e=>onError?.(errText(e))).finally(()=>setBusy(false))}
  useEffect(()=>{run()},[])
  if(!d)return <p className="adp-note">{busy?'Measuring…':'No status yet.'}</p>
  const rows=(d.rows||[]).filter(r=>!only||r.status===only)
  const label=s=>(CAL_STATUS[s]||[s])[0], tone=s=>(CAL_STATUS[s]||[s,'neutral'])[1]
  return <div data-calendar-status>
    <p className="adp-note">Course pages give the intake month; an approved academic calendar gives the day. A provider is listed while any of its intake rows waits for a date. Calendar re-read: {fmtNumber(d.reread?.per_run)} stored calendars an hour, {fmtNumber(d.reread?.waiting)} waiting (no Firecrawl).</p>
    <table className="m-table" data-calendar-status-totals><thead><tr><th>Status</th><th>Providers</th><th>Rows waiting</th></tr></thead><tbody>
      {CAL_ORDER.filter(s=>d.totals?.[s]).map(s=><tr key={s}><th scope="row"><button type="button" className="cf-link" aria-pressed={only===s} onClick={()=>setOnly(only===s?'':s)}>{label(s)}</button></th><td>{fmtNumber(d.totals[s].providers)}</td><td>{fmtNumber(d.totals[s].rows_waiting)}</td></tr>)}
    </tbody></table>
    <table className="m-table" data-calendar-status-rows><thead><tr><th>Provider</th><th>Status</th><th>Rows waiting</th><th>Calendars (read)</th><th>Latest check</th><th>First 2027 start read</th></tr></thead><tbody>
      {rows.map(r=><tr key={r.provider_id}><td>{r.provider}{r.country?` (${r.country})`:''}</td><td><span className={`cf-chip tone-${tone(r.status)}`}>{label(r.status)}</span></td><td>{fmtNumber(r.rows_waiting)}</td><td>{fmtNumber(r.sources)} ({fmtNumber(r.sources_read)})</td><td>{r.last_verdict?`${r.last_verdict}${r.last_reason?`: ${String(r.last_reason).replace(/_/g,' ')}`:''}`:'not checked'}{r.next_check_at?`, next ${String(r.next_check_at).slice(0,10)}`:''}</td><td>{r.first_next_start||'—'}</td></tr>)}
    </tbody></table>
  </div>
}

function FeeRulesReport({onError}){
  const[d,setD]=useState(null),[busy,setBusy]=useState(false)
  const run=()=>{setBusy(true);supabase.rpc('admin_fee_rules_report',{p_args:{}}).then(({data,error})=>{if(error)throw error;setD(data)}).catch(e=>onError?.(errText(e))).finally(()=>setBusy(false))}
  useEffect(()=>{run()},[])
  if(!d)return <p className="adp-note">{busy?'Measuring…':'No report yet.'}</p>
  const row=(k,v,t)=><tr key={k}><th scope="row">{k}</th><td>{fmtNumber(v)}</td><td>{t}</td></tr>
  return <div data-fee-rules-report>
    <p className="adp-note">Rule 2 (8 Oct 2026): the CRICOS registered fee is held until the provider's own course page gives an annual international fee with captured evidence; the page fee then wins with no review, whatever year it names. A page's fee is compared here with the CRICOS registered total divided by the course's duration; "Differs" means more than {share(d.tolerance)} apart. Nothing is written: both fees stay stored and the course uses the page fee. A fee entered or locked by hand keeps the earlier rule.</p>
    <table className="m-table"><tbody>
      {row('Compared',d.compared,'Courses with a page fee and a CRICOS total')}
      {row('Agree',d.agree,'Nothing to decide')}
      {row('Differ',d.differ,'')}
      {row('Page fee used',d.would_change,`${fmtNumber(d.page_higher)} higher, ${fmtNumber(d.page_lower)} lower than CRICOS; ${fmtNumber(d.gap_over_20)} differ by more than 20%`)}
      {row('Of which: possible half-year fee',d.suspected_half,'The page fee is about half of CRICOS a year (sometimes a per-semester fee). Shown for information; the page fee is used')}
      {row('CRICOS held: no captured evidence',d.kept_no_evidence,'The page fee has no evidence on record')}
      {row('CRICOS held: not the provider\'s own site',d.kept_other_site,'Read from a site shared by several providers (Rule 1)')}
      {row('Protected: entered or locked by hand',d.protected_by_hand,'Never overwritten')}
    </tbody></table>
    <h4>By university (most changes first)</h4>
    <table className="m-table"><thead><tr><th>University</th><th>Compared</th><th>Page fee used</th></tr></thead><tbody>
      {(d.by_provider||[]).map(r=><tr key={r.provider_id}><td>{r.provider}</td><td>{fmtNumber(r.compared)}</td><td>{fmtNumber(r.would_change)}</td></tr>)}
    </tbody></table>
    {(d.suspected_half_sample||[]).length>0&&<div data-fee-suspected-half>
      <h4>Suspected half-year fees</h4>
      <table className="m-table"><thead><tr><th>Course</th><th>University</th><th>Page fee</th><th>CRICOS a year</th></tr></thead><tbody>
        {d.suspected_half_sample.map(r=><tr key={r.course_id}><td>{r.title}</td><td>{r.provider}</td><td>{fmtNumber(r.page_fee)}</td><td>{fmtNumber(r.cricos_per_year)}</td></tr>)}
      </tbody></table>
    </div>}
    <h4>Largest gaps</h4>
    <table className="m-table"><thead><tr><th>Course</th><th>University</th><th>Page fee</th><th>Page year</th><th>CRICOS a year</th><th>Gap</th></tr></thead><tbody>
      {(d.sample||[]).map(r=><tr key={r.course_id}><td>{r.title}</td><td>{r.provider}</td><td>{fmtNumber(r.page_fee)}</td><td>{r.page_year}</td><td>{fmtNumber(r.cricos_per_year)}</td><td>{share(r.gap)}</td></tr>)}
    </tbody></table>
    <Button compact onClick={run} disabled={busy}>Measure again</Button>
  </div>
}

const FILTERS={country:'',state:'',kind:'university',adapter:'',qualify:'',target:'',q:'',stage:''}
const STAGE_FILTERS=[['','Any'],['working','In onboarding now'],['person','Needs a person'],['stopped','Stopped (other reasons)'],['inbox','Has Inbox items'],['done','Finished'],['none','Not in onboarding']]
function readFilters(){try{return{...FILTERS,...JSON.parse(window.sessionStorage.getItem('cf.adapters.filters')||'{}')}}catch{return FILTERS}}
// CF-247 decision W33 (30 Oct 2026): the list is read a page at a time from public.admin_layer23('universities_page'). The filters, the name search
// and the order (by name) are applied on the server, which also answers the counts (matched of total, the adapter tally) and the country and state
// choices. The page size and the most rows ticked at once are settings (Settings › Toolsets & limits › Pipeline, Onboarding), not numbers in this file.
const readPage=args=>supabase.rpc('admin_layer23',{p_action:'universities_page',p_args:args}).then(({data,error})=>{if(error)throw error;return data})

export default function AdaptersWorkspace({onError,merged=false,rank=6,routeParams}){
  const[data,setData]=useState(null),[list,setList]=useState([]),[busy,setBusy]=useState(false),[err,setErr]=useState(''),[f,setF]=useState(readFilters),[picked,setPicked]=useState([]),[open,setOpen]=useState(null),[fr,setFr]=useState(null)
  const[known,setKnown]=useState({}),[ticked,setTicked]=useState(null),[capped,setCapped]=useState(false),[ticking,setTicking]=useState(false)
  const seq=useRef(0)
  const fail=e=>{setErr(e);onError?.(e)}
  const remember=rs=>setKnown(k=>{const n={...k};for(const r of rs||[])n[r.provider_id]={...n[r.provider_id],...r};return n})
  // Reads the first page (or, after an action, as many rows as are shown now, page by page); a reply to an older read is ignored.
  const load=(more=false,keep=0)=>{const my=++seq.current;setBusy(true)
    const from=more?list.length:0
    const pages=async()=>{let out=[],head=null,off=from
      do{const d=await readPage({...f,offset:off});head=d;out=out.concat(d.adapters||[]);off+=Number(d.page_size)||((d.adapters||[]).length||1)}
      while(keep>out.length&&out.length+from<Number(head.matched)&&(head.adapters||[]).length>0)
      return{head,out}}
    pages().then(({head,out})=>{if(my!==seq.current)return;setData(head);setList(more?l=>l.concat(out):out);remember(out);setErr('')}).catch(e=>{if(my===seq.current)fail(errText(e))}).finally(()=>{if(my===seq.current)setBusy(false)})}
  const refresh=()=>{load(false,list.length);supabase.rpc('admin_provider_fee_range',{p_action:'read',p_args:{}}).then(({data,error})=>{if(error)throw error;setFr(data)}).catch(()=>{})}
  useEffect(()=>{supabase.rpc('admin_provider_fee_range',{p_action:'read',p_args:{}}).then(({data,error})=>{if(error)throw error;setFr(data)}).catch(()=>{})},[])
  useEffect(()=>{try{window.sessionStorage.setItem('cf.adapters.filters',JSON.stringify(f))}catch{}setTicked(null);setCapped(false);load()},[f])
  const set=(k,v)=>setF(x=>({...x,[k]:v,...(k==='country'?{state:''}:{})}))
  const rows=list
  const settings=data?.settings||{}
  const can=Boolean(data?.can_manage),canQualify=Boolean(data?.can_qualify),canOnboard=Boolean(merged&&data?.can_onboard)
  const rangeOf=useMemo(()=>Object.fromEntries((fr?.ranges||[]).map(r=>[r.provider_id,r])),[fr])
  const countries=data?.countries||[],states=data?.states||[]
  const matched=Number(data?.matched||0),total=Number(data?.total||0)
  const tally={admitting:0,testing:0,off:0,none:0,...(data?.tally||{})}
  // One university by its id (a link with ?provider=, the Firecrawl targets): its name is read from the server, then the list is filtered to it.
  const focus=async(id,block)=>{try{const r=known[id]||(await readPage({kind:'any',provider_id:id})).adapters?.[0];if(r){if(block)rememberOpen(`adapters.block.${block}`);setF({...FILTERS,kind:'any',q:r.name});setOpen(id)}}catch(e){fail(errText(e))}}
  // v2.15.300: a link with ?provider= (the Inbox, Operations) opens that university's row
  const want=routeParams?.get?.('provider')||''
  useEffect(()=>{if(want)focus(want)},[want])
  const pick=id=>setPicked(p=>p.includes(id)?p.filter(x=>x!==id):[...p,id])
  // Tick every row shown: every row the filters match (not only the rows read so far), read in short form from the server.
  const allTicked=Boolean(ticked&&ticked.length>0&&ticked.every(id=>picked.includes(id)))
  const tickAll=async()=>{if(allTicked){setPicked(picked.filter(id=>!ticked.includes(id)));return}
    setTicking(true);try{const d=await readPage({...f,mode:'ticks'});const rs=d?.ticks?.rows||[];remember(rs);const ids=rs.map(r=>r.provider_id);setTicked(ids);setCapped(Boolean(d?.ticks?.capped));setPicked(p=>[...new Set([...p,...ids])])}catch(e){fail(errText(e))}finally{setTicking(false)}}
  const pickedRows=useMemo(()=>picked.map(id=>known[id]).filter(Boolean),[known,picked])
  // From a link elsewhere on this screen (the Firecrawl targets, what each university needs next): show that one row, open, with its builder.
  const openRow=(id,block='build')=>focus(id,block)

  return <div className="m-page-stack" data-adapters-workspace>
    <section className="m-panel" data-adapters-list>
      <SectionTitle title={merged?'Universities':'Readers'} subtitle={merged?'One row per university with a reader, in the Firecrawl targets or in onboarding: where it is in its journey, its reader and what waits in the Inbox. Open a row for everything about it; Run now runs that university from its stored pages; Admit now writes its official links, fees and intakes now; tick rows to act on many.':'One row per university with a reader or in the Firecrawl targets. Open a row for everything about that university. Tick rows to act on many.'}
        action={<Button compact className="cf-icon-btn" title="Refresh" aria-label="Refresh" onClick={refresh} disabled={busy}><RefreshCw size={14}/></Button>}/>
      {err&&<div className="dq-alert"><span>{err}</span></div>}
      <div className="adp-filters" role="group" aria-label="Filter readers">
        <label><span>Country</span><select aria-label="Readers country" value={f.country} onChange={e=>set('country',e.target.value)}><option value="">All</option>{countries.map(c=><option key={c} value={c}>{COUNTRY[c]||c}</option>)}</select></label>
        <label><span>State or province</span><select aria-label="Readers state" value={f.state} onChange={e=>set('state',e.target.value)}><option value="">All</option>{states.map(s=><option key={s} value={s}>{s}</option>)}</select></label>
        <label><span>Provider kind</span><select aria-label="Provider kind" value={f.kind} onChange={e=>set('kind',e.target.value)}><option value="university">Universities</option><option value="any">Any provider</option></select></label>
        <label><span>Reader</span><select aria-label="Reader state" value={f.adapter} onChange={e=>set('adapter',e.target.value)}><option value="">Any</option><option value="admitting">Admitting</option><option value="testing">Testing (on, not admitting)</option><option value="off">Switched off</option><option value="none">No reader</option></select></label>
        <label><span>Latest Qualify</span><select aria-label="Latest Qualify" value={f.qualify} onChange={e=>set('qualify',e.target.value)}><option value="">Any</option><option value="waiting">Passed, not yet admitted</option><option value="passing">A field passed</option><option value="failing">Nothing passed</option><option value="never">Not qualified yet</option></select></label>
        <label><span>Firecrawl</span><select aria-label="Firecrawl target" value={f.target} onChange={e=>set('target',e.target.value)}><option value="">Any</option><option value="in">Target</option><option value="out">Not a target</option></select></label>
        {merged&&<label><span>Journey</span><select aria-label="Journey stage" value={f.stage} onChange={e=>set('stage',e.target.value)} data-uni-stage-filter>{STAGE_FILTERS.map(([k,l])=><option key={k} value={k}>{l}</option>)}</select></label>}
        <label><span>Find</span><input type="search" aria-label="Find a university" placeholder="Name…" value={f.q} onChange={e=>set('q',e.target.value)}/></label>
        <Button compact onClick={()=>setF(FILTERS)}>Reset</Button>
      </div>
      {!data?<Loading label="Loading readers…"/>:<>
        <p className="adp-note" data-adapters-tally>{fmtNumber(matched)} shown of {fmtNumber(total)} · admitting {fmtNumber(tally.admitting)} · testing {fmtNumber(tally.testing)} · switched off {fmtNumber(tally.off)} · no reader {fmtNumber(tally.none)}</p>
        <label className="tn-check"><input type="checkbox" checked={allTicked||ticking} disabled={ticking} onChange={tickAll} aria-label="Tick every row shown"/> Tick every row shown ({fmtNumber(matched)})</label>
        {capped&&<small className="sl-sub" data-adapters-tick-capped>Only the first {fmtNumber((ticked||[]).length)} by name were ticked (the most at once, a setting).</small>}
        {picked.length>0&&<Bulk ids={picked} rows={pickedRows} settings={settings} can={can} canQualify={canQualify} canOnboard={canOnboard} onClear={()=>{setPicked([]);setTicked(null);setCapped(false)}} onChanged={refresh} onError={fail}/>}
        <div className="adp-list" data-adapters-page-size={data.page_size}>
          {rows.map(r=><Row key={r.provider_id} row={r} settings={settings} can={can} canQualify={canQualify} picked={picked.includes(r.provider_id)} onPick={pick} open={open===r.provider_id} onOpen={setOpen} onChanged={refresh} onError={fail} rangeOf={rangeOf} merged={merged} canOnboard={canOnboard} lite={merged&&rank<4} rank={rank}/>)}
          {rows.length===0&&!busy&&<Empty text="No university matches these filters."/>}
        </div>
        {matched>rows.length&&<div className="adp-more"><Button compact disabled={busy} onClick={()=>load(true)} data-adapters-more>Show {fmtNumber(Math.min(Number(data.page_size)||matched-rows.length,matched-rows.length))} more ({fmtNumber(matched-rows.length)} left)</Button></div>}
        {data.as_at&&<small className="sl-sub">As at {fmtDateTime(data.as_at)}.</small>}
      </>}
    </section>

    {/* v2.15.213: the university list comes first; the dry run and settings sit below it. */}
    {!merged&&<Card id="adapters.how" title="How a reader goes from built to admitting" meta={<span>Build · Qualify · Admit · Schedule</span>} data-adapters-how>
      <ol className="tn-steps">
        <li><strong>Build</strong> the reader in its row (Build and test the reader): the visual builder picks each field on a stored page, Preview tries it on stored pages, Save keeps it, Apply reads the stored pages again with it.</li>
        <li><strong>Qualify</strong> it: a task that measures what it reads against the admission rules. It admits nothing.</li>
        <li><strong>Admit</strong> the fields that passed: a separate task, a Platform Admin with a reason. Values entered or locked by hand are never changed.</li>
        <li><strong>Schedule</strong>: every page read is read again on its cycle (platform default {fmtNumber(settings.read_cycle_default)} days, or the university's own). Only a changed page produces new evidence for the reader to read.</li>
        <li><strong>Switch off</strong> to stop it: {OFF_EFFECT}</li>
      </ol>
    </Card>}
    {(!merged||rank>=4)&&<>
    <Card id="adapters.firecrawl-runs" title="Firecrawl runs" subtitle="Read pages and Find pages for the Firecrawl targets, started as tasks." data-adapters-firecrawl-runs><FirecrawlRuns onError={fail}/></Card>
    <Card id="adapters.firecrawl-targets" title="Firecrawl targets and credits spent" subtitle="The universities Firecrawl is used for, and the credits spent this period." data-adapters-firecrawl-targets><FirecrawlTargets onError={fail} onOpen={openRow}/></Card>
    {!merged&&<Card id="adapters.next" title="What each university needs next" subtitle="Rules learnt from the first readers: find pages first, a reader for page data, start dates or English, or admitted as it is." data-adapters-next><AdapterEvaluation onPick={openRow} onError={fail}/></Card>}
    {!merged&&<Card id="adapters.fee-rules" title="Page fees against CRICOS (dry run)" subtitle="What the page-fee rules would change. Read only; nothing is applied." data-adapters-fee-rules><FeeRulesReport onError={fail}/></Card>}
    <Card id="adapters.calendar-status" title="Academic calendars by provider" subtitle="Which providers have a usable calendar to date their intakes, and why the rest are held. Read only." data-adapters-calendar-status><CalendarStatus onError={fail}/></Card>
    <Card id="adapters.settings" title="Fee range and award link settings" subtitle="Settings that apply to every university's fee range and hosted courses." data-adapters-settings>
      <FeeRangeSettings d={fr} can={can} onDone={load} onError={fail}/>
      <AwardLinkSettings can={can} onError={fail}/>
      <p className="adp-note">Qualify thresholds (read on {share(settings.min_read_share)} of pages, agree on {share(settings.min_agree_share)}) are Firecrawl settings on <a className="cf-link" href="#models-services">Platform settings › Models &amp; services</a>.</p>
    </Card>
    </>}
  </div>
}
