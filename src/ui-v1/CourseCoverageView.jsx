import './ui-kit.css'
import React,{useEffect,useMemo,useState}from'react'
import{AlertTriangle,ChevronLeft,ChevronRight,CircleGauge,Layers,ListChecks,RefreshCw,Table2}from'lucide-react'
import{adminRead}from'../lib/supabase'
import{fmtNumber,fmtDate,fmtDateTime,fmtPercent,fmtShare}from'../lib/format.js'
import{Metric,Button}from'./kit.jsx'

// CF-247 complete coverage: every active course is accounted for, attribute by attribute (Decision 213: every country,
// filtered by country and by university; the hourly build ranks provider tiers within each country).
// Server: admin_read('course_coverage' | 'course_coverage_courses'), rebuilt hourly (security.course_coverage_build_v1,
// security.course_completeness_build_v1). R12: completeness states per attribute and the course completeness score
// (migration 20260929190000_cf247_coverage_completeness_states).
// Pipeline stages use one blue ordinal ramp (validated light, ordinal: steps 250/350/450/550/700; = --cf-seq-1..5).
export const COVERAGE_STAGES=[
  {key:'admitted',label:'Admitted',states:['admitted'],color:'var(--color-ramp-1)'},
  // v2.15.303: the fill queue (standing Fill the gaps queue and Enrich fields tasks) is work in progress too
  {key:'progress',label:'Found or queued, awaiting admission or review',states:['candidate','in_review','awaiting_l3','in_queue'],color:'var(--color-ramp-2)'},
  {key:'read',label:'Page read, not published',states:['not_on_page'],color:'var(--color-ramp-3)'},
  {key:'found',label:'Page found or site blocked',states:['page_found','blocked'],color:'var(--color-ramp-4)'},
  {key:'unreached',label:'Course page not found yet, or no reader yet',states:['site_known','no_website','missing_l1','no_reader'],color:'var(--color-ramp-5)'},
]
// The nine completeness states (Design Reference §3). `built` marks the states the hourly build produces today;
// the others are always shown, as 0, so a gap is visible rather than hidden.
export const COMPLETENESS_STATES=[
  {key:'present',label:'Present',hint:'An admitted value is held',color:'var(--color-success)',built:true},
  {key:'source_null',label:'Source says nothing',hint:'The source was read and does not publish this',color:'var(--color-text-muted)',built:true},
  {key:'ambiguous',label:'Ambiguous',hint:'A value was found and awaits a decision (Layer 3 or Layer 4)',color:'var(--color-warning)',built:true},
  {key:'not_yet_enriched',label:'Not yet enriched',hint:'The source has not been read yet',color:'var(--color-border)',built:true},
  {key:'stale',label:'Stale',hint:'Held, but past its refresh cycle',color:'var(--color-warning)'},
  {key:'rejected',label:'Rejected',hint:'A found value was rejected',color:'var(--color-danger)'},
  {key:'suppressed',label:'Suppressed',hint:'Held but withheld from publication',color:'var(--color-info)'},
  {key:'not_applicable',label:'Not applicable',hint:'Does not apply to this course',color:'var(--color-border-strong)'},
  {key:'zero',label:'Zero',hint:'The source states zero (for example no fee)',color:'var(--color-ramp-4)'},
]
const CSTATE=Object.fromEntries(COMPLETENESS_STATES.map(s=>[s.key,s]))
const STATE_LABEL={admitted:'Admitted',candidate:'Found on verified page (awaiting admission)',in_review:'In human review (Layer 4)',awaiting_l3:'Awaiting AI check (Layer 3)',not_on_page:'Page read, not published',
  blocked:'Site blocked',page_found:'Page found, not read',site_known:'Site known, page not found',no_website:'No website known',missing_l1:'Missing in the register',
  in_queue:'In the fill queue (Enrich fields)',no_reader:'No reader yet'}
// v2.15.132 (att-wide-table): short column headings; the full wording is on hover and in the legend.
const STATE_SHORT={admitted:'Admitted',candidate:'Awaiting admission',in_review:'Person',awaiting_l3:'AI check',not_on_page:'Not published',blocked:'Blocked',page_found:'Not read',site_known:'No page',no_website:'No site',missing_l1:'Not in register',in_queue:'Queued',no_reader:'No reader'}
const STATE_ORDER=['admitted','candidate','in_review','awaiting_l3','in_queue','not_on_page','blocked','page_found','site_known','no_website','missing_l1','no_reader']
const ATTR={official_url:{label:'Official course page',layer:'Layer 2'},provider_tuition:{label:'Provider tuition (fee year)',layer:'Layer 2'},
  english:{label:'English requirements',layer:'Layer 2'},intakes:{label:'Intakes / start dates',layer:'Layer 2'},
  registered_tuition:{label:'Registered tuition (register)',layer:'Layer 1'},
  // SS-016 UR-11 (Platform Admin 1 Nov 2026 22:01): academic entry requirements have a reader (the AER programme). CF-247 AER Phase B (mandate
  // 2 Nov 2026 §13): the AER measures are counted per provider in the Academic entry requirements panel on this page (AerCoverage.jsx).
  // v2.15.303 (Platform Admin 21 Oct 2026: "all data fields ... not the top 7"): every course field of the field register. Duration and
  // campus are register values in Australia only; elsewhere the Enrich fields queue fills them like the rest.
  duration:{label:'Duration',layer:'Register (AU) · Enrich fields'},campus:{label:'Campus linked',layer:'Register (AU) · Enrich fields'},
  level:{label:'Study level',layer:'Register · Enrich fields'},field_of_study:{label:'Field of study',layer:'Register (AU) · Enrich fields'},
  delivery:{label:'Delivery mode',layer:'Register · Enrich fields'},campus_city:{label:'Campus city',layer:'Enrich fields'},
  international:{label:'Open to international students',layer:'Register (AU) · Enrich fields'},deadline:{label:'Application deadline',layer:'Enrich fields (AI reads the stored course page)'},
  academic_entry:{label:'Academic entry requirements',layer:'AER programme: measured by provider below (Academic entry requirements)'},description:{label:'Course description',layer:'Enrich fields (AI reads the stored course page; Layer 4 first)'}}
const TIERS=[['','All providers'],['top_10','Top 10'],['top_11_40','11–40'],['top_41_100','41–100'],['rest','All others']]
const COUNTRY_NAME={AU:'Australia',NZ:'New Zealand',CA:'Canada'}
const PAGE=50
// v2.15.210 (Platform Admin, 6 Oct 2026): the 80% coverage target is measured per field, not once for the whole catalogue.
export const COVERAGE_TARGET=80
export const TARGET_FIELDS=[['intakes','Intakes / start dates'],['english','English requirements'],['fee','Provider tuition (fee year)']]
export const FIELD_SOURCES=[['adapter','Adapter','var(--color-primary-hover)'],['central','Central page','var(--color-success)'],['reader','Page reader','var(--color-info)'],['hand','Entered by hand','var(--color-warning)'],['other','Other source','var(--color-text-muted)']]

// CF-247 W34 (Platform Admin 30 Oct 2026 06:53): the totals come from a snapshot rebuilt after each hourly build (job
// course-coverage-snapshot). Say when it was built and last checked, and mark it stale; course lists opened from here stay live.
export function SnapshotNote({snapshot}){
  if(!snapshot)return null
  const live=snapshot.source==='live'
  return <p className={`ui-cc-snapshot${snapshot.stale?' is-stale':''}`} data-coverage-snapshot={live?'live':'snapshot'} data-stale={snapshot.stale?'true':'false'}>
    {live?'Totals counted just now (no snapshot yet).':`Totals from the snapshot built ${fmtDateTime(snapshot.generated_at)}, last checked against the hourly build ${fmtDateTime(snapshot.checked_at)}.`} Course lists opened from these totals are always live.
    {snapshot.stale&&<strong data-snapshot-stale> Stale: not checked for more than {fmtNumber(snapshot.stale_after_minutes)} minutes, so these numbers may be behind.</strong>}
  </p>
}

// v2.15.112: view 'courses' (course completeness) or 'attributes' (attribute completeness and pipeline stage); both
// kept by default for older callers. Platform Admin 30 Sep 2026: separate course and attribute completion in tabs.
export function CoverageView({view='all',onScope,belowFilters}={}){
  const[tier,setTier]=useState(''),[data,setData]=useState(null),[busy,setBusy]=useState(true),[error,setError]=useState('')
  // Decision 213: country and university filters (opens on all countries)
  const[country,setCountry]=useState(''),[provider,setProvider]=useState(null),[pq,setPq]=useState(''),[found,setFound]=useState([])
  const scope=()=>({...(tier?{tier}:{}),...(country?{country}:{}),...(provider?{provider:provider.id}:{})})
  const[pick,setPick]=useState(null),[list,setList]=useState(null),[offset,setOffset]=useState(0),[listBusy,setListBusy]=useState(false),[tip,setTip]=useState(null)
  const load=()=>{setBusy(true);setError('');adminRead('course_coverage',scope()).then(setData).catch(e=>setError(e.message||String(e))).finally(()=>setBusy(false))}
  useEffect(()=>{setPick(null);load()},[tier,country,provider])
  // Decision 217: panels below (fee schedules) follow the same country and university
  useEffect(()=>{onScope?.({country,provider})},[country,provider])
  useEffect(()=>{if(pq.trim().length<2){setFound([]);return}let live=true;const t=setTimeout(()=>adminRead('course_coverage_providers',{query:pq.trim(),...(country?{country}:{})}).then(d=>live&&setFound(Array.isArray(d)?d:[])).catch(()=>{}),250);return()=>{live=false;clearTimeout(t)}},[pq,country])
  useEffect(()=>{
    if(!pick){setList(null);return}
    setListBusy(true)
    const filter=pick.cstate?{completeness_state:pick.cstate}:{state:pick.state}
    adminRead('course_coverage_courses',{attribute:pick.attribute,...filter,...scope(),tier:tier||null,limit:PAGE,offset})
      .then(setList).catch(e=>setError(e.message||String(e))).finally(()=>setListBusy(false))
  },[pick,offset])
  const attrs=data?.attributes||[]
  const cstates=data?.completeness_states||[]
  const score=data?.completeness||null
  const l2=attrs.filter(a=>ATTR[a.attribute]?.layer==='Layer 2')
  const trend=useMemo(()=>{const m=new Map();for(const t of data?.trend||[]){if(!m.has(t.date))m.set(t.date,{});m.get(t.date)[t.attribute]=t}return[...m.entries()]},[data])
  const scoreByDate=useMemo(()=>Object.fromEntries((score?.trend||[]).map(t=>[t.date,t])),[score])
  const fieldRows=useMemo(()=>TARGET_FIELDS.map(([key,label])=>{const rows=(data?.field_sources||[]).filter(r=>r.field===key),by=Object.fromEntries(rows.map(r=>[r.source,Number(r.courses||0)])),total=rows.reduce((a,r)=>a+Number(r.courses||0),0),held=total-(by.missing||0)
    return{key,label,by,total,held,pct:total?held/total*100:null,gap:Math.max(0,Math.ceil(total*COVERAGE_TARGET/100)-held)}}),[data])
  const pickLabel=pick?(pick.cstate?CSTATE[pick.cstate]?.label:STATE_LABEL[pick.state]):''
  const choose=p=>{setOffset(0);setPick(p)}
  const maxBand=Math.max(1,...(score?.by_admitted||[]).map(b=>Number(b.courses||0)))

  return <div className="ui-cc-wrap">
    {/* v2.15.131 (cc-counts-consistency): say what is counted here, as other screens count different sets. */}
    <p className="ui-cc-scope" data-count-scope>Counts here cover <strong>{fmtNumber(data?.courses||0)} active courses</strong> {provider?`at ${provider.name}`:country?`in ${COUNTRY_NAME[country]||country}`:'in every country'}, recounted every hour. Layer 1 values come from each country's register (CRICOS in Australia, NZQA in New Zealand).</p>
    <SnapshotNote snapshot={data?.snapshot}/>
    <section className="ui-filterbar ui-cc-where" aria-label="Country and university">
      <label><span>Country</span><select className="ui-filterbar" value={country} onChange={e=>{setCountry(e.target.value);setProvider(null);setPq('')}} aria-label="Coverage country">
        <option value="">All countries</option>{(data?.countries||[]).map(c=><option key={c.code} value={c.code}>{COUNTRY_NAME[c.code]||c.code} ({fmtNumber(c.courses)})</option>)}</select></label>
      <div className="ui-cc-provider"><span>University or provider</span>{provider?<span className="ui-cc-chosen" data-provider-filter><strong>{provider.name}</strong><button type="button" className="ui-link" onClick={()=>{setProvider(null);setPq('')}}>Clear</button></span>
        :<><input className="ui-au-search" type="search" value={pq} onChange={e=>setPq(e.target.value)} placeholder="Type 2+ letters…" aria-label="Find a university or provider"/>
          {found.length>0&&<ul className="ui-cc-found" role="listbox">{found.map(f=><li key={f.id}><button type="button" onClick={()=>{setProvider({id:f.id,name:f.name});setFound([])}}>{f.name} <small>{f.country} · {fmtNumber(f.courses)} courses</small></button></li>)}</ul>}</>}</div>
    </section>
    <section className="ui-filterbar" aria-label="Provider tier">
      <span>Provider tier</span>
      {TIERS.map(([k,l])=><button key={k||'all'} className={tier===k?'active':''} onClick={()=>setTier(k)}>{l}</button>)}
      <Button compact className="ui-btn ui-btn-sm ui-cc-refresh" title="Refresh" aria-label="Refresh" onClick={load} disabled={busy}><RefreshCw size={14}/></Button>
    </section>
    {error&&<div className="ui-dq-alert"><AlertTriangle size={16}/><span>{error}</span></div>}
    {/* v2.15.303: every field by country, the standing queue and the cross-check follow the same country and university */}
    {typeof belowFilters==='function'?belowFilters({country,provider}):belowFilters}

    {view!=='courses'&&<>
    <section className="ui-metrics ui-cc-kpis">
      {l2.map(a=>{const n=Number(a.states?.admitted||0),t=Number(a.total||0);return <Metric key={a.attribute} label={ATTR[a.attribute].label} value={fmtShare(n,t)} detail={`${fmtNumber(n)} of ${fmtNumber(t)} admitted`}/>})}
    </section>
    </>}

    {view!=='courses'&&<>
    <section className="ui-cc-panel" data-field-target>
      <header><div><h2><CircleGauge size={14}/> Coverage against the {COVERAGE_TARGET}% target, by field</h2><p>Intakes, English and fees are each measured on their own: the share of active courses that hold an admitted value. The coloured part shows who supplied it; the line marks {COVERAGE_TARGET}%.</p></div>
        <small>{data?.field_sources_at?`Updated ${fmtDateTime(data.field_sources_at)} · rebuilt hourly`:''}</small></header>
      <div className="ui-cc-legend">{FIELD_SOURCES.map(([k,l,c])=><span key={k}><i style={{background:c}}/>{l}</span>)}</div>
      <div className="ui-cc-bars">
        {busy&&!data?<div className="ui-dq-skeleton ui-domain"/>:fieldRows.map(f=><div className="ui-cc-bar-row" key={f.key}>
          <div className="ui-cc-bar-label"><strong>{f.label}</strong><small>{f.pct==null?'No courses':f.pct>=COVERAGE_TARGET?'Target met':`${fmtNumber(f.gap)} courses short of target`}</small></div>
          <div className="ui-cc-target-wrap"><div className="ui-cc-bar" role="img" aria-label={`${f.label}: ${f.pct==null?'no courses':fmtPercent(f.pct)} held. ${FIELD_SOURCES.map(([k,l])=>`${l} ${fmtNumber(f.by[k]||0)}`).join(', ')}`}>
            {FIELD_SOURCES.map(([k,l,c])=>{const n=f.by[k]||0;if(!n||!f.total)return null;return <span key={k} title={`${l}: ${fmtNumber(n)} courses`} style={{width:`${n/f.total*100}%`,background:c}}/>})}</div>
            <i className="ui-cc-target" style={{left:`${COVERAGE_TARGET}%`}} title={`${COVERAGE_TARGET}% target`}/></div>
          <div className="ui-cc-bar-value">{f.pct==null?'—':fmtPercent(f.pct)}</div>
        </div>)}
      </div>
      <div className="ui-tablewrap"><table className="ui-table ui-table"><thead><tr><th>Field</th>{FIELD_SOURCES.map(([k,l])=><th key={k} className="ui-num">{l}</th>)}<th className="ui-num">Held</th><th className="ui-num">Missing</th><th className="ui-num">To reach {COVERAGE_TARGET}%</th></tr></thead>
        <tbody>{fieldRows.map(f=><tr key={f.key}><td><strong>{f.label}</strong></td>{FIELD_SOURCES.map(([k])=><td key={k} className="ui-num">{f.by[k]?fmtNumber(f.by[k]):<span className="ui-cc-zero">–</span>}</td>)}
          <td className="ui-num"><strong>{fmtNumber(f.held)}</strong> <small>{f.pct==null?'':fmtPercent(f.pct)}</small></td><td className="ui-num">{fmtNumber(f.by.missing||0)}</td><td className="ui-num">{f.gap?`${fmtNumber(f.gap)} more`:'Met'}</td></tr>)}</tbody></table></div>
    </section>
    </>}

    {view!=='courses'&&<>
    <section className="ui-cc-panel">
      <header><div><h2><Table2 size={14}/> Completeness by attribute</h2><p>Every course, one completeness state per attribute. Select a count to list those courses. States the hourly build does not record yet show as –.</p></div>
        <small>{score?.computed_at?`Updated ${fmtDateTime(score.computed_at)} · rebuilt hourly`:''}</small></header>
      <div className="ui-cc-legend">{COMPLETENESS_STATES.filter(s=>s.built).map(s=><span key={s.key} title={s.hint}><i style={{background:s.color}}/>{s.label}</span>)}</div>
      <div className="ui-cc-bars" onMouseLeave={()=>setTip(null)}>
        {busy&&!data?<div className="ui-dq-skeleton ui-domain"/>:cstates.map(a=>{const total=Number(a.total||0);return <div className="ui-cc-bar-row" key={a.attribute}>
          <div className="ui-cc-bar-label"><strong>{ATTR[a.attribute]?.label||a.attribute}</strong><small>{ATTR[a.attribute]?.layer}</small></div>
          <div className="ui-cc-bar" role="img" aria-label={`${ATTR[a.attribute]?.label}: ${COMPLETENESS_STATES.map(s=>`${s.label} ${fmtNumber(a.states?.[s.key]||0)}`).join(', ')}`}>
            {COMPLETENESS_STATES.map(s=>{const n=Number(a.states?.[s.key]||0);if(!n)return null;return <span key={s.key} style={{width:`${n/total*100}%`,background:s.color}}
              onMouseMove={e=>setTip({x:e.clientX,y:e.clientY,attr:ATTR[a.attribute]?.label,stage:s.label,n,total})}/>})}
          </div>
          <div className="ui-cc-bar-value">{fmtShare(Number(a.states?.present||0),total)}</div>
        </div>})}
      </div>
      <div className="ui-tablewrap"><table className="ui-table ui-table ui-cc-states"><thead><tr><th>Attribute</th>{COMPLETENESS_STATES.map(s=><th key={s.key} className="ui-num" title={s.built?s.hint:`${s.hint}. Not recorded by the hourly build yet.`}>{s.label}</th>)}<th className="ui-num">Total</th></tr></thead>
        <tbody>{cstates.map(a=><tr key={a.attribute}><td><strong>{ATTR[a.attribute]?.label||a.attribute}</strong><small>{ATTR[a.attribute]?.layer}</small></td>
          {COMPLETENESS_STATES.map(s=>{const n=Number(a.states?.[s.key]||0);return <td key={s.key} className="ui-num">{n?<button className={`ui-cc-count ${pick?.attribute===a.attribute&&pick?.cstate===s.key?'active':''}`} onClick={()=>choose({attribute:a.attribute,cstate:s.key})}>{fmtNumber(n)}</button>:<span className="ui-cc-zero">–</span>}</td>})}
          <td className="ui-num"><strong>{fmtNumber(a.total)}</strong></td></tr>)}</tbody></table></div>
    </section>
    </>}

    {/* v2.16.42: Courses by attributes admitted (7 hardcoded attributes) moved to Coverage now as Courses by fields admitted, 0 of N to N of N (CoverageTelemetry.jsx) */}

    {view!=='courses'&&<>
    <section className="ui-cc-panel">
      <header><div><h2>Coverage by pipeline stage</h2><p>Where each attribute is in the pipeline. The panel above says whether a course has a value; this one says how far the work to get it has gone. Hover a segment for counts; select a count in the table to list the courses.</p></div>
        <small>{data?.computed_at?`Updated ${fmtDateTime(data.computed_at)} · rebuilt hourly`:''}</small></header>
      <div className="ui-cc-legend">{COVERAGE_STAGES.map(s=><span key={s.key}><i style={{background:s.color}}/>{s.label}</span>)}</div>
      <div className="ui-cc-bars" onMouseLeave={()=>setTip(null)}>
        {busy&&!data?<div className="ui-dq-skeleton ui-domain"/>:attrs.map(a=>{
          const total=Number(a.total||0)
          return <div className="ui-cc-bar-row" key={a.attribute}>
            <div className="ui-cc-bar-label"><strong>{ATTR[a.attribute]?.label||a.attribute}</strong><small>{ATTR[a.attribute]?.layer}</small></div>
            <div className="ui-cc-bar" role="img" aria-label={`${ATTR[a.attribute]?.label}: ${COVERAGE_STAGES.map(s=>`${s.label} ${stageCount(a,s)}`).join(', ')}`}>
              {COVERAGE_STAGES.map(s=>{const n=stageCount(a,s);if(!n)return null;return <span key={s.key} style={{width:`${n/total*100}%`,background:s.color}}
                onMouseMove={e=>setTip({x:e.clientX,y:e.clientY,attr:ATTR[a.attribute]?.label,stage:s.label,n,total})}/>})}
            </div>
            <div className="ui-cc-bar-value">{fmtShare(Number(a.states?.admitted||0),total)}</div>
          </div>})}
      </div>
      {tip&&<div className="ui-cc-tip" style={{left:tip.x+12,top:tip.y+12}}><strong>{tip.attr}</strong><span>{tip.stage}</span><b>{fmtNumber(tip.n)} courses · {fmtShare(tip.n,tip.total)}</b></div>}
      <div className="ui-tablewrap"><table className="ui-table ui-table"><thead><tr><th>Attribute</th>{STATE_ORDER.map(s=><th key={s} className="ui-num" title={STATE_LABEL[s]}>{STATE_SHORT[s]||STATE_LABEL[s]}</th>)}<th className="ui-num">Total</th></tr></thead>
        <tbody>{attrs.map(a=><tr key={a.attribute}><td><strong>{ATTR[a.attribute]?.label||a.attribute}</strong><small>{ATTR[a.attribute]?.layer}</small></td>
          {STATE_ORDER.map(s=>{const n=Number(a.states?.[s]||0);return <td key={s} className="ui-num">{n?<button className={`ui-cc-count ${pick?.attribute===a.attribute&&pick?.state===s?'active':''}`} onClick={()=>choose({attribute:a.attribute,state:s})}>{fmtNumber(n)}</button>:<span className="ui-cc-zero">–</span>}</td>})}
          <td className="ui-num"><strong>{fmtNumber(a.total)}</strong></td></tr>)}</tbody></table></div>
    </section>
    </>}

    {view!=='courses'&&<>
    {pick&&<section className="ui-cc-panel">
      <header><div><h2>{ATTR[pick.attribute]?.label} · {pickLabel}</h2><p>{fmtNumber(list?.total)} courses{tier?` · ${TIERS.find(t=>t[0]===tier)?.[1]}`:''}</p></div><Button compact onClick={()=>setPick(null)}>Close</Button></header>
      {listBusy?<div className="ui-dq-skeleton-list">{Array.from({length:5}).map((_,i)=><div className="ui-dq-skeleton ui-row" key={i}/>)}</div>:
      <div className="ui-tablewrap"><table className="ui-table"><thead><tr><th>Course</th><th>CRICOS</th><th>Provider</th><th>Tier</th><th className="ui-num">Course completeness</th></tr></thead><tbody>
        {(list?.items||[]).map(r=><tr key={r.course_id}><td><button className="ui-dq-entity-link" onClick={()=>{location.hash=`#courses?id=${encodeURIComponent(r.course_id)}`}}><strong>{r.title}</strong></button></td><td>{r.cricos||'—'}</td><td>{r.provider_name}</td><td>{TIERS.find(t=>t[0]===r.tier)?.[1]}</td><td className="ui-num">{fmtPercent(r.completeness)}</td></tr>)}
      </tbody></table></div>}
      <footer className="ui-dq-pager"><button disabled={offset===0||listBusy} onClick={()=>setOffset(Math.max(0,offset-PAGE))}><ChevronLeft size={15}/>Previous</button><span>{fmtNumber(Math.min(offset+1,list?.total||0))}–{fmtNumber(Math.min(offset+PAGE,list?.total||0))} of {fmtNumber(list?.total)}</span><button disabled={offset+PAGE>=(list?.total||0)||listBusy} onClick={()=>setOffset(offset+PAGE)}>Next<ChevronRight size={15}/></button></footer>
    </section>}
    </>}

  </div>
}

function stageCount(a,s){return s.states.reduce((t,k)=>t+Number(a.states?.[k]||0),0)}

// CF-247 s1946 (UI-CoverageCompleteness): the course completeness score and the daily trend, moved out of CoverageView's former Courses
// branch so Coverage & completeness > Courses shows them once, beside the provider dashboard. Same read (admin_read course_coverage) and the
// same figures; CoverageView now serves the Attributes tab only.
export function CompletenessTrend(){
  const[data,setData]=useState(null),[error,setError]=useState('')
  useEffect(()=>{adminRead('course_coverage',{}).then(setData).catch(e=>setError(e.message||String(e)))},[])
  const tier=''
  const attrs=data?.attributes||[]
  const score=data?.completeness||null
  const l2=attrs.filter(a=>ATTR[a.attribute]?.layer==='Layer 2')
  const trend=useMemo(()=>{const m=new Map();for(const t of data?.trend||[]){if(!m.has(t.date))m.set(t.date,{});m.get(t.date)[t.attribute]=t}return[...m.entries()]},[data])
  const scoreByDate=useMemo(()=>Object.fromEntries((score?.trend||[]).map(t=>[t.date,t])),[score])
  if(error)return <div className="ui-dq-alert"><AlertTriangle size={16}/><span>{error}</span></div>
  return <div className="ui-cc-wrap" data-completeness-trend>
    <SnapshotNote snapshot={data?.snapshot}/>
    <section className="ui-metrics ui-cc-score" aria-label="Course completeness">
      <Metric icon={CircleGauge} tone="info" label="Course completeness score" value={score?fmtPercent(score.completeness):'—'}
        detail={score?`Average share of a course's ${fmtNumber(score.attributes||7)} attributes that are admitted`:'Rebuilt hourly'}/>
      <Metric icon={ListChecks} tone="success" label="Accounted for" value={score?fmtPercent(score.accounted_pct):'—'}
        detail="Admitted, awaiting a decision, or the source says nothing"/>
      <Metric icon={Layers} tone="violet" label="Fully complete courses" value={score?fmtNumber(score.fully_complete):'—'}
        detail={score?`${fmtShare(score.fully_complete,score.courses)} of ${fmtNumber(score.courses)} courses have every attribute the platform can read`:''}/>
      <Metric label="Courses accounted for" value={fmtNumber(data?.courses)} detail={`${fmtNumber(data?.providers)} providers · every course has a state for every attribute`}/>
    </section>
    <section className="ui-cc-panel">
      <header><div><h2>Daily trend</h2><p>Course completeness score and admitted share per Layer 2 attribute, one row per day (kept from 29 Sep 2026){tier?'. The score columns are for all providers.':'.'}</p></div></header>
      {/* v2.15.341 (UI audit Phase 0): the count read 0 from 20 to 24 Oct 2026 because three attributes nothing reads yet (deadline, academic entry, description) joined the matrix on 20 Oct and were counted as missing; from 24 Oct a course is fully complete when every attribute the platform can read is admitted. The completeness score still counts the unread attributes. */}
      <p className="ui-cc-note" data-fully-complete-note>Fully complete counts the attributes the platform can read. The 20–24 Oct rows show 0 because three attributes with no reader yet (application deadline, academic entry requirements, description) were added on 20 Oct and counted as missing until 24 Oct; the completeness score still counts them.</p>
      <div className="ui-tablewrap"><table className="ui-table ui-table"><thead><tr><th>Date</th><th className="ui-num">Completeness</th><th className="ui-num">Accounted for</th><th className="ui-num">Fully complete</th>{l2.map(a=><th key={a.attribute}>{ATTR[a.attribute].label}</th>)}</tr></thead>
        <tbody>{trend.slice().reverse().map(([d,row])=>{const sc=scoreByDate[d];return <tr key={d}><td><strong>{fmtDate(d)}</strong></td>
          <td className="ui-num">{sc?fmtPercent(sc.completeness):'—'}</td><td className="ui-num">{sc?fmtPercent(sc.accounted_pct):'—'}</td><td className="ui-num">{sc?fmtNumber(sc.fully_complete):'—'}</td>
          {l2.map(a=>{const r=row[a.attribute];return <td key={a.attribute}>{r?<><strong>{fmtShare(Number(r.admitted||0),Number(r.total||0))}</strong><small>{fmtNumber(r.admitted||0)} courses</small></>:'—'}</td>})}</tr>})}</tbody></table></div>
    </section>
  </div>
}
