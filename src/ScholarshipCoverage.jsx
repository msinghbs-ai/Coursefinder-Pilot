// Scholarships › Coverage (v2.15.240, CF-247; Platform Admin, 11 Oct 2026: "how do I make sure the scholarships published on the
// platform are complete and correct ... present the mechanism in UI"; "all operational and configuration for scholarship available
// in UI with full control, like Providers Adapters; keep it simple and modern").
// Each provider is measured against its own scholarship listing page: what the page lists, which of those we hold and publish,
// what is missing, and our records the page does not list. Opening a provider shows each listed scholarship beside our record
// (value, who it is for, linked courses, why it is held) with the actions to publish, hold, confirm international or sign off.
// Scholarships published automatically are listed at the top for review. Settings and jobs are under "Settings and jobs".
// Read: admin_scholarship_coverage_read / admin_scholarship_coverage_provider. Write: admin_scholarship_coverage_write.
import React,{useEffect,useRef,useState}from'react'
import{CheckCircle2,ExternalLink,Eye,EyeOff,Plus,RefreshCw,Search,ShieldCheck,X}from'lucide-react'
import{supabase}from'./lib/supabase'
import{Button,Loading,StatusChip,fmtDateTime,fmtNumber}from'./ui-kit'
import ScholarshipLayer from'./ScholarshipLayer'
import{ProviderRuns}from'./ui-v1/ScholarshipJourneyView'
import{ProviderScholarshipAction,startProviderScans,useCanRunTasks}from'./ScholarshipActions'
import{plainError}from'./lib/errors'

const errText=e=>plainError(e) // v2.15.341 (UI audit Phase 0): one plain reading, no internals
const STATE={no_listing:['No listing page','neutral'],waiting:['Reading','info'],to_check:['To check','warning'],changed:['Changed since check','warning'],checked:['Checked','success']}
const PUB={published:['Published','success'],unpublished:['Not published','neutral'],withdrawn:['Withdrawn','warning']}
const HOLD_REASONS=['Not for international students','Not a scholarship (a sponsorship or general page)','Wrong provider','Value or details wrong on our record','Closed or no longer offered','Duplicate of another record']
function value(r){if(!r)return'—';if(r.value_type==='percentage'&&r.percentage!=null)return `${Number(r.percentage)}% of tuition${r.value_is_maximum?' (maximum)':''}`;if(r.value_type==='fixed_amount'&&r.amount!=null)return `${r.currency||''} ${fmtNumber(r.amount)}${r.value_is_maximum?' (maximum)':''}`.trim();return 'Not read'}
const COV_PAGE=50 // the most providers admin_scholarship_coverage_read returns in one page (s769)
const host=u=>{try{return new URL(u).hostname.replace(/^www\./,'')}catch{return u}}

export default function ScholarshipCoverage({rank=3,onError,navigate}){
  const[scope,setScope]=useState('watch'),[query,setQuery]=useState(''),[q,setQ]=useState(''),[data,setData]=useState(null),[busy,setBusy]=useState(false),[open,setOpen]=useState(null)
  // v2.15.244: tick providers and find their scholarships now (one task, Operators and above)
  const canRun=useCanRunTasks(),[picked,setPicked]=useState(new Set()),[starting,setStarting]=useState(false),[note,setNote]=useState(''),[fail,setFail]=useState('')
  // v2.15.247 (bugs 11/10-4): providers in a Find scholarships task waiting or running show "Finding…" until it finishes
  const[finding,setFinding]=useState(new Set())
  const readFinding=async()=>{try{const{data:d,error}=await supabase.rpc('admin_jobs',{p_action:'read',p_args:{}});if(error)throw error;const ids=new Set();for(const j of d?.jobs||[])if(j.kind==='scholarship_provider_scan')for(const id of (j.args?.providers||j.args?.provider_ids||[]))ids.add(String(id));setFinding(prev=>{if(prev.size&&!ids.size)load();return ids})}catch{}}
  useEffect(()=>{if(!canRun)return;readFinding();const t=setInterval(()=>{if(document.visibilityState==='visible')readFinding()},finding.size?8000:30000);return()=>clearInterval(t)},[canRun,finding.size])
  useEffect(()=>{const t=setTimeout(()=>setQ(query.trim()),280);return()=>clearTimeout(t)},[query])
  // v2.16.51 (s769, ref 8XEY7B): 50 providers a page; Previous and Next under the table page through the rest
  const[pageNo,setPageNo]=useState(0),pageRef=useRef(0)
  const load=async()=>{if(scope==='providers')return;setBusy(true);try{const{data:d,error}=await supabase.rpc('admin_scholarship_coverage_read',{p_scope:scope,p_query:q||null,p_limit:COV_PAGE,p_offset:pageRef.current*COV_PAGE});if(error)throw error;setData(d)}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  useEffect(()=>{pageRef.current=0;setPageNo(0);load()},[scope,q])
  const goPage=pg=>{pageRef.current=pg;setPageNo(pg);load()}
  const t=data?.totals||{},ap=data?.auto_publish||{},rows=data?.rows||[],total=Number(data?.total||0),from=total?pageNo*COV_PAGE+1:0,to=Math.min(total,pageNo*COV_PAGE+rows.length)
  return <div className="m-page-stack sc-cov" data-scholarship-coverage>
    <section className="m-panel">
      <div className="m-workspace-head"><div><h2>Coverage</h2><p>Each provider measured against its own scholarship listing page: what it lists, what we hold and publish, what is missing.</p></div>
        <Button compact onClick={load} disabled={busy}><RefreshCw size={14}/>Refresh</Button></div>
      <div className="sc-tiles">
        <div><small>Published</small><strong>{fmtNumber(t.published||0)}</strong><span>of {fmtNumber(t.active||0)} held</span></div>
        <div><small>Watch list</small><strong>{fmtNumber(t.watch||0)}</strong><span>providers</span></div>
        <div><small>With a listing page</small><strong>{fmtNumber(t.with_listing||0)}</strong><span>{t.suggested?`${fmtNumber(t.suggested)} suggested to confirm`:'providers'}</span></div>
        <div><small>Signed off</small><strong>{fmtNumber(t.checked||0)}</strong><span>providers</span></div>
      </div>
      <AutoPublished ap={ap} can={Boolean(data?.can_manage)} onError={onError} onChanged={load}/>
      <div className="sc-bar">
        <div className="ar-tabs" role="tablist" aria-label="Which providers">
          <button role="tab" aria-selected={scope==='watch'} className={scope==='watch'?'active':''} onClick={()=>setScope('watch')}>Watch list</button>
          <button role="tab" aria-selected={scope==='all'} className={scope==='all'?'active':''} onClick={()=>setScope('all')}>All with scholarships</button>
          <button role="tab" aria-selected={scope==='providers'} className={scope==='providers'?'active':''} onClick={()=>setScope('providers')} data-cov-tab-providers>All providers</button>
        </div>
        <label className="m-searchbox"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Search provider" aria-label="Search provider"/></label>
      </div>
      {canRun&&<div className="ar-bulk" data-cov-bulk><span>{picked.size?`${fmtNumber(picked.size)} selected`:'Tick providers to find their scholarships now'}</span>{picked.size>0&&<><Button compact variant="primary" disabled={starting||picked.size>50} onClick={async()=>{setStarting(true);setNote('');setFail('');try{const r=await startProviderScans([...picked],picked.size);if(r){setNote(`Started "${r.title}". The providers show Finding… until it finishes; progress is also in Scheduled jobs › Task manager.`);setPicked(new Set());await readFinding()}}catch(e){setFail(e.message||String(e))}finally{setStarting(false)}}}>{starting?'Starting…':`Find scholarships now (${fmtNumber(picked.size)})`}</Button><Button compact onClick={()=>setPicked(new Set())}>Clear</Button>{picked.size>50&&<small className="sc-sub">At most 50 in one task</small>}</>}</div>}
      {note&&<p role="status" className="sc-note" data-cov-note>{note} <a href="#scheduled-jobs?tab=tasks">Open Task manager</a></p>}
      {fail&&<p role="alert" className="sc-note sc-bad" data-cov-fail>Could not start: {fail}</p>}
      {scope==='providers'?<AllProviders query={q} open={open} setOpen={setOpen} onError={onError}/>:busy&&!data?<Loading label="Loading coverage…"/>:<div className="cf-table-wrap"><table className="cf-table sc-table">
        <thead><tr>{canRun&&<th className="ar-check"><input type="checkbox" aria-label="Select all providers shown" checked={rows.length>0&&rows.every(r=>picked.has(r.provider_id))} onChange={e=>setPicked(e.target.checked?new Set(rows.map(r=>r.provider_id)):new Set())}/></th>}<th>Provider</th><th className="num" title="Scholarships named on the provider's listing page">Listed</th><th className="num" title="Listed scholarships we hold a record for">Found</th><th className="num">Published</th><th className="num" title="Listed with no record of ours">Missing</th><th className="num" title="Our records the listing page does not name">Other records</th><th>State</th></tr></thead>
        <tbody>{rows.length===0?<tr><td colSpan={8}>{busy?'Loading…':'No providers match.'}</td></tr>:rows.map(r=>{const[sl,st]=STATE[r.state]||[r.state,'neutral'];return <tr key={r.provider_id} data-cov-row={r.provider_id} className={open===r.provider_id?'is-selected':''} onClick={()=>setOpen(r.provider_id)} style={{cursor:'pointer'}}>
          {canRun&&<td className="ar-check" onClick={e=>e.stopPropagation()}><input type="checkbox" aria-label={`Select ${r.name}`} checked={picked.has(r.provider_id)} onChange={()=>setPicked(x=>{const n=new Set(x);n.has(r.provider_id)?n.delete(r.provider_id):n.add(r.provider_id);return n})}/></td>}
          <td><strong>{r.name}</strong>{r.watch&&<span className="sc-dot" title="On the watch list"/>}{r.code&&<small className="sc-sub" data-cov-code> CRICOS {r.code}</small>}</td>
          <td className="num">{r.listing_pages?fmtNumber(r.listed):'—'}</td><td className="num">{r.listing_pages?fmtNumber(r.found):'—'}</td>
          <td className="num">{fmtNumber(r.records_published)}</td>
          <td className="num">{r.listing_pages&&r.missing?<b className="sc-bad">{fmtNumber(r.missing)}</b>:r.listing_pages?'0':'—'}</td>
          <td className="num">{fmtNumber(r.extra)}</td>
          <td>{finding.has(String(r.provider_id))?<StatusChip value="running" tone="info" label="Finding…"/>:<StatusChip value={r.state} tone={st} label={sl}/>}{r.suggested_pages&&!r.listing_pages?<small className="sc-sub"> suggestion</small>:null}</td></tr>})}</tbody>
      </table></div>}
      {scope!=='providers'&&total>COV_PAGE&&<div className="sc-pager" data-cov-pager><span>Showing {fmtNumber(from)}–{fmtNumber(to)} of {fmtNumber(total)} providers</span>
        <Button compact disabled={busy||pageNo===0} onClick={()=>goPage(pageNo-1)} data-cov-prev>Previous</Button>
        <Button compact disabled={busy||to>=total} onClick={()=>goPage(pageNo+1)} data-cov-next>Next</Button></div>}
    </section>
    {open&&<ProviderCoverage providerId={open} rank={rank} onClose={()=>setOpen(null)} onError={onError} onChanged={load}/>}
    {/* SS-020 step 4 (Decision 269, 3 Nov 2026): the "Settings and jobs" fold moved to Layer 2/3 › Scholarships (ScholarshipSettings below) */}
    <p className="sc-note" data-scholarship-controls-moved>Scholarship settings and jobs are on <a className="cf-link" href="#layer-2-discovery?tab=scholarships">Scholarships › Finding & reading</a>.</p>
  </div>
}

// CF-247 F-SCH (Platform Admin 13 Nov 2026 §5/§6): every provider in the scholarship population - classified universities and every provider with
// discovery, candidate pages, listings or scholarships - with its source, read, admission, publication and Layer 4 state, one disposition and the
// next action. A snapshot rebuilt after each hourly classification (pipeline.scholarship_provider_coverage). Read: admin_scholarship_provider_coverage.
const DISPOSITION={published:['Published','success'],admitted_not_published:['Admitted, not published','warning'],protected_hold:['Waiting for a reviewer','warning'],
  source_found_unprocessed:['Source found, not read yet','info'],evidence_insufficient:['Read, not proven','warning'],current_awards_ineligible_or_domestic:['Domestic only','neutral'],
  searched_none_evidenced:['Searched, none found','neutral'],website_unknown:['No official website','danger'],not_yet_attempted_or_vendor_failure:['Not searched yet','info']}
const FUNNEL=[['providers','Providers'],['searched','Searched'],['official_source','Official source found'],['candidate_pages','Pages found'],['pages_read','Pages read'],
  ['candidates_admitted','Admitted from pages'],['scholarships_published','Scholarships published'],['providers_published','Providers with published']]
function AllProviders({query,open,setOpen,onError}){
  const[f,setF]=useState({country:'',universities:'true',disposition:'',has_published:''}),[sort,setSort]=useState('provider'),[data,setData]=useState(null),[busy,setBusy]=useState(false)
  const load=async()=>{setBusy(true);try{const args={...f,query:query||null,sort,limit:500};const{data:d,error}=await supabase.rpc('admin_scholarship_provider_coverage',{p_args:args});if(error)throw error;setData(d)}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  useEffect(()=>{load()},[f,sort,query])
  const set=k=>e=>setF(x=>({...x,[k]:e.target.value})),fu=data?.funnel||{},ds=data?.dispositions||{},rows=data?.rows||[]
  return <div data-cov-providers>
    <div className="sc-cov-filters">
      <label><small>Country</small><select value={f.country} onChange={set('country')} aria-label="Country"><option value="">All countries</option>{(data?.countries||[]).map(c=><option key={c.code} value={c.code}>{c.code} ({fmtNumber(c.n)})</option>)}</select></label>
      <label><small>Providers</small><select value={f.universities} onChange={set('universities')} aria-label="Providers"><option value="true">Universities</option><option value="false">Other providers</option><option value="">All</option></select></label>
      <label><small>Published scholarships</small><select value={f.has_published} onChange={set('has_published')} aria-label="Published scholarships"><option value="">Any</option><option value="true">With published</option><option value="false">Without published</option></select></label>
      <label><small>State</small><select value={f.disposition} onChange={set('disposition')} aria-label="State"><option value="">All states</option>{Object.entries(DISPOSITION).map(([k,[l]])=><option key={k} value={k}>{l}{ds[k]!=null?` (${fmtNumber(ds[k])})`:''}</option>)}</select></label>
      <label><small>Sort</small><select value={sort} onChange={e=>setSort(e.target.value)} aria-label="Sort"><option value="provider">Provider</option><option value="country">Country</option><option value="published">Published</option><option value="candidates">Pages found</option><option value="discovered">Last searched</option><option value="retry">Next retry</option></select></label>
      <small className="sc-sub">{data?.refreshed_at?`Snapshot ${fmtDateTime(data.refreshed_at)}`:'Snapshot builds at the next hourly classification'}</small>
    </div>
    <div className="sc-funnel" data-cov-funnel>{FUNNEL.map(([k,l])=><div key={k}><small>{l}</small><strong>{fmtNumber(fu[k]||0)}</strong></div>)}</div>
    {busy&&!data?<Loading label="Loading providers…"/>:<div className="cf-table-wrap"><table className="cf-table sc-table">
      <thead><tr><th>Provider</th><th>Country</th><th>State</th><th className="num" title="Candidate pages found / read">Pages</th><th className="num">Admitted</th><th className="num">Published</th><th className="num" title="Layer 4 cases and AI reviews waiting">Layer 4</th><th>Last searched</th><th>Next action</th><th>Next retry</th></tr></thead>
      <tbody>{rows.length===0?<tr><td colSpan={10}>{busy?'Loading…':'No providers match.'}</td></tr>:rows.map(r=>{const[dl,dt]=DISPOSITION[r.disposition]||[r.disposition,'neutral'];return <tr key={r.provider_id} data-cov-provider={r.provider_id} className={open===r.provider_id?'is-selected':''} onClick={()=>setOpen(r.provider_id)} style={{cursor:'pointer'}}>
        <td><strong>{r.provider}</strong>{r.website&&<small className="sc-sub"> {host(r.website)}</small>}</td><td>{r.country}</td>
        <td><StatusChip value={r.disposition} tone={dt} label={dl}/></td>
        <td className="num">{fmtNumber(r.candidates)} / {fmtNumber(r.candidates_read)}</td><td className="num">{fmtNumber(r.scholarships_active)}</td><td className="num">{fmtNumber(r.scholarships_published)}</td>
        <td className="num">{r.layer4_open+r.ai_reviews_pending?<b className="sc-bad">{fmtNumber(r.layer4_open+r.ai_reviews_pending)}</b>:'0'}</td>
        <td>{r.discovered_at?fmtDateTime(r.discovered_at):'Never'}{r.discovery_status?<small className="sc-sub"> {r.discovery_status}</small>:null}</td>
        <td><small>{r.next_action}</small></td><td>{r.next_retry?fmtDateTime(r.next_retry):'—'}</td></tr>})}</tbody>
    </table></div>}
  </div>
}

// SS-020 step 4: the scholarship settings and jobs, shown on Layer 2/3 › Scholarships (same controls and role checks as on Coverage before)
export function ScholarshipSettings({rank,onError}){
  return <details className="m-panel sc-controls" data-scholarship-controls><summary>Settings and jobs</summary>
    <p className="sc-sub">Every scholarship job and setting: switch a job on or off, change how many it handles per run. Platform Admin.</p>
    <SkipRules onError={onError}/>
    {/* the Layer 2 jobs and settings are already on this tab (Reading scholarships), so only the publishing (Layer 4) controls are added */}
    <ScholarshipLayer layer={4} rank={rank} onError={onError} only="controls"/>
  </details>
}

function AutoPublished({ap,can,onError,onChanged}){
  const items=ap.recent||[],[show,setShow]=useState(false)
  if(!ap.on&&!items.length)return <p className="sc-note">Automatic publishing is off. Turn it on under Scholarships › Finding & reading › Settings and jobs.</p>
  return <div className="sc-auto" data-auto-published>
    <div><ShieldCheck size={16}/><span><strong>{fmtNumber(items.length)}</strong> published automatically in the last 3 days{ap.on?'':' (now switched off)'}. Each passed every check; hold any that is wrong.</span>
      {items.length>0&&<Button compact onClick={()=>setShow(s=>!s)}>{show?'Hide':'Review'}</Button>}</div>
    {show&&<ul>{items.map(i=><li key={i.id}><span><strong>{i.name}</strong> <small>{i.provider} · {i.value||'value not shown'} · {fmtNumber(i.courses)} courses · {fmtDateTime(i.at)}</small></span>
      {i.status==='published'?(can&&<HoldButton id={i.id} onError={onError} onDone={onChanged}/>):<StatusChip value={i.status} tone="warning" label={PUB[i.status]?.[0]||i.status}/>}</li>)}</ul>}
  </div>
}

function HoldButton({id,onError,onDone,compactLabel='Hold'}){
  const[pick,setPick]=useState(false),[busy,setBusy]=useState(false)
  const go=async reason=>{setBusy(true);try{const{error}=await supabase.rpc('admin_scholarship_coverage_write',{p_action:'hold',p_args:{scholarship_id:id,reason}});if(error)throw error;setPick(false);onDone?.()}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  if(!pick)return <Button compact onClick={e=>{e.stopPropagation();setPick(true)}} disabled={busy}>{compactLabel}</Button>
  return <select className="fv-input sc-pick" autoFocus aria-label="Why hold it" defaultValue="" onChange={e=>e.target.value&&go(e.target.value)} onBlur={()=>!busy&&setPick(false)}>
    <option value="" disabled>Why?</option>{HOLD_REASONS.map(r=><option key={r}>{r}</option>)}</select>
}

function ProviderCoverage({providerId,rank,onClose,onError,onChanged}){
  const[d,setD]=useState(null),[busy,setBusy]=useState(false),[url,setUrl]=useState('')
  const load=async()=>{try{const{data,error}=await supabase.rpc('admin_scholarship_coverage_provider',{p_provider_id:providerId});if(error)throw error;setD(data)}catch(e){onError?.(errText(e))}}
  useEffect(()=>{setD(null);load()},[providerId])
  const act=async(action,args)=>{setBusy(true);try{const{data,error}=await supabase.rpc('admin_scholarship_coverage_write',{p_action:action,p_args:{provider_id:providerId,...args}});if(error)throw error;if(data?.row)setD(data);else await load();onChanged?.()}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  if(!d)return <section className="m-panel"><Loading label="Loading provider…"/></section>
  const r=d.row||{},can=Boolean(d.can_manage)&&!busy,canWatch=Number(rank)>=5&&!busy
  const pages=d.listing_pages||[],real=pages.filter(p=>p.source!=='suggested'),sugg=pages.filter(p=>p.source==='suggested')
  return <section className="m-panel sc-provider" data-cov-provider={providerId}>
    <div className="m-workspace-head"><div><h2>{r.name}</h2><p>{real.length?`${fmtNumber(r.listed)} listed on its page · ${fmtNumber(r.found)} found · ${fmtNumber(r.published)} of those published · ${fmtNumber(r.missing)} missing`:'No listing page yet: add the page that lists its scholarships for international students.'}{r.checked_at?` · Signed off ${fmtDateTime(r.checked_at)}${r.checked_by?` by ${r.checked_by}`:''}`:''}</p></div>
      <div className="sc-actions">
        {canWatch&&<Button compact onClick={()=>act(r.watch?'unwatch':'watch',{})}>{r.watch?<><EyeOff size={14}/>Remove from watch list</>:<><Eye size={14}/>Watch</>}</Button>}
        {can&&real.length>0&&<Button compact onClick={()=>act('read_now',{})}><RefreshCw size={14}/>Read listing page again</Button>}
        {can&&real.length>0&&<Button compact variant="primary" onClick={()=>act('sign_off',{})}><CheckCircle2 size={14}/>Sign off</Button>}
        <Button compact onClick={onClose} aria-label="Close provider"><X size={14}/></Button>
      </div></div>
    <ProviderScholarshipAction providerId={providerId} name={r.name}/>
    <ProviderRuns providerId={providerId}/>

    <div className="sc-pages" data-listing-pages>
      {real.map(p=><div key={p.id} className="sc-page"><a href={p.url} target="_blank" rel="noreferrer" className="cf-link">{host(p.url)}{new URL(p.url).pathname} <ExternalLink size={11}/></a>
        <small>{p.status==='read'?`${fmtNumber(p.items)} scholarships named · read ${fmtDateTime(p.read_at)}`:p.status==='failed'?`Could not be read (${p.error||'error'})`:'Waiting to be read (within 15 minutes)'}{p.source==='manual'?' · entered by hand':' · found automatically'}</small>
        {can&&<Button compact onClick={()=>act('remove_listing',{id:p.id})}>Remove</Button>}</div>)}
      {sugg.map(p=><div key={p.id} className="sc-page sc-sugg"><span>Suggested: <a href={p.url} target="_blank" rel="noreferrer" className="cf-link">{host(p.url)}{new URL(p.url).pathname}</a></span><small>Several of its scholarship pages sit under this page.</small>
        {can&&<Button compact variant="primary" onClick={()=>act('use_suggested',{id:p.id})}>Use this page</Button>}</div>)}
      {can&&<form className="sc-add" onSubmit={e=>{e.preventDefault();if(url.trim())act('add_listing',{url:url.trim()}).then(()=>setUrl(''))}}>
        <input className="fv-input" value={url} onChange={e=>setUrl(e.target.value)} placeholder="https:// the provider's international scholarships page" aria-label="Listing page address"/>
        <Button compact type="submit" disabled={!/^https?:\/\/\S+\.\S+/.test(url.trim())}><Plus size={14}/>Add listing page</Button></form>}
    </div>

    {(d.listed||[]).length>0&&<Records title="On the provider's list" rows={d.listed} listed can={can} act={act} onError={onError} reload={()=>{load();onChanged?.()}}/>}
    {(d.extra||[]).length>0&&<Records title={real.length?'Our other records (not on its list)':'Our records'} rows={(d.extra||[]).map(x=>({record:x}))} can={can} act={act} onError={onError} reload={()=>{load();onChanged?.()}}/>}
  </section>
}

function Records({title,rows,listed=false,can,act,onError,reload}){
  return <div className="sc-records"><h3>{title}</h3><div className="cf-table-wrap"><table className="cf-table">
    <thead><tr>{listed&&<th>On its page</th>}<th>Our record</th><th>Value</th><th>Courses</th><th>Why not published</th><th></th></tr></thead>
    <tbody>{rows.map((x,i)=>{const s=x.record,[pl,pt]=s?PUB[s.status]||[s.status,'neutral']:['Missing','danger'];return <tr key={(s?.id||'')+i} data-cov-record={s?.id||'missing'}>
      {listed&&<td>{x.url?<a href={x.url} target="_blank" rel="noreferrer" className="cf-link">{x.name}</a>:x.name}</td>}
      <td>{s?<><StatusChip value={s.status} tone={pt} label={pl}/> <span className="sc-name">{s.name}</span></>:<StatusChip value="missing" tone="danger" label="Not found"/>}</td>
      <td>{s?value(s):'—'}</td>
      <td>{s?<>{fmtNumber(s.courses)}{s.all_courses?<small className="sc-sub"> · all courses (page names no restriction)</small>:(s.levels||[]).length?<small className="sc-sub"> · {(s.levels||[]).join(', ')}</small>:null}</>:'—'}</td>
      <td className="sc-why">{s?(s.status==='published'?'—':(s.reasons||[]).length?(s.reasons||[]).join('; '):'Passes every check'):'No record of ours yet; read the page again or add it by hand'}</td>
      <td className="sc-row-actions">{s&&can&&<>
        {s.status!=='published'&&s.publishable&&<Button compact variant="primary" onClick={()=>act('publish',{scholarship_id:s.id})}>Publish</Button>}
        {(s.reasons||[]).some(r=>/international/.test(r))&&listed&&<Button compact onClick={()=>act('confirm_international',{scholarship_id:s.id})} title="Listed on the provider's international scholarships page">International</Button>}
        {s.held?<Button compact onClick={()=>act('release',{scholarship_id:s.id})}>Release</Button>:<HoldButton id={s.id} onError={onError} onDone={reload} compactLabel={s.status==='published'?'Withdraw':'Hold'}/>}
      </>}</td></tr>})}</tbody></table></div></div>
}

// v2.15.248 (Platform Admin bugs 11/10-5, Fix 3): pages that are never scholarships (short courses, research papers, help pages)
// are skipped before they are read, by these address rules. A rule never skips an address that mentions a scholarship, bursary,
// stipend or grant. Platform Admins add rules or switch them off, with a reason; each skipped page shows the rule in its task.
function SkipRules({onError}){
  const[d,setD]=useState(null),[busy,setBusy]=useState(false),[pat,setPat]=useState(''),[label,setLabel]=useState('')
  const call=async(action,args)=>{setBusy(true);try{const{data,error}=await supabase.rpc('admin_scholarship_skip_rules',{p_action:action,p_args:args||{}});if(error)throw error;setD(data);return true}catch(e){onError?.(errText(e));return false}finally{setBusy(false)}}
  useEffect(()=>{call('read')},[])
  if(!d)return null
  const can=Boolean(d.can_manage)&&!busy
  const ask=q=>{const r=window.prompt(`${q}\n\nReason (kept in the log):`);return r&&r.trim().length>=4?r.trim():null}
  return <div className="sc-records" data-skip-rules><h3>Pages skipped before reading</h3>
    <p className="sc-sub">Addresses matching a rule are not read (no credit is spent). A rule never skips an address that mentions a scholarship, bursary, stipend or grant.</p>
    <div className="cf-table-wrap"><table className="cf-table"><thead><tr><th>Rule</th><th>Address pattern</th><th className="num">Pages skipped</th><th>On</th></tr></thead><tbody>
      {(d.rules||[]).map(r=><tr key={r.id} data-skip-rule={r.id}><td>{r.label}</td><td><code>{r.pattern}</code></td><td className="num">{fmtNumber(r.skipped)}</td>
        <td><input type="checkbox" aria-label={`Rule ${r.label} ${r.pattern} on`} checked={r.active} disabled={!can} onChange={()=>{const why=ask(`${r.active?'Switch off':'Switch on'} the rule "${r.label}"?`);if(why)call('set_active',{id:r.id,active:!r.active,reason:why})}}/></td></tr>)}
    </tbody></table></div>
    {can&&<form className="sc-add" onSubmit={async e=>{e.preventDefault();const why=ask(`Skip pages whose address matches ${pat}?`);if(why&&await call('add',{pattern:pat.trim(),label:label.trim(),reason:why})){setPat('');setLabel('')}}}>
      <input className="fv-input" value={label} onChange={e=>setLabel(e.target.value)} placeholder="What these pages are (e.g. Course page)" aria-label="Rule name"/>
      <input className="fv-input" value={pat} onChange={e=>setPat(e.target.value)} placeholder="Address pattern, e.g. /study/course/" aria-label="Address pattern"/>
      <Button compact type="submit" disabled={pat.trim().length<3}><Plus size={14}/>Add rule</Button></form>}
  </div>
}
