// v2.15.269 (CF-247, Platform Admin 13 Oct 2026 21:43: "Bring all controls to UI"): every job size, re-read and retry time, onboarding rule
// and policy table is on this page (SettingsRegister.jsx); the matcher, search and read sizes moved there from sections 2 and 3.
// Settings (v2.15.160, Decision 238; Platform Admin 3 Oct 2026 09:26: "All these hardcoded values … need to be reflected
// in UI; UI needs to provide complete control"). One page, a section per pipeline step. Every number a Platform Admin
// has asked to change by migration this week is here: matcher and search throughput, page reading,
// Firecrawl budget, and which page identities admit each attribute per country. A number applies at
// once and writes an audit row. Prompts and rules are listed with their version and hash; they change as versions,
// tested on the holdout and switched on separately, never edited in place here. v2.15.252: Layer 3 section removed (retired).
// Read: public.admin_pipeline_settings_read() (Pipeline Operator and above); write: admin_pipeline_settings_write(key,
// value) (Platform Admin) — migrations 20261003001200 (cron helper), 20261003001210 (read), 20261003001230 (write).
import React,{Suspense,lazy,useEffect,useState}from'react'
import{Save,Sliders}from'lucide-react'
import{supabase}from'./lib/supabase'
import{Button,Loading,SectionTitle,fmtDateTime}from'./ui-kit'
import{fmtNumber}from'./lib/format.js'
import SettingsRegister from'./SettingsRegister'
import KeyControls from'./ui-v1/KeyControls.jsx' // v1.2 Slice 2: the most-changed limits and switches first
import InstitutionTypeRules from'./InstitutionTypeRules'
import{plainError}from'./lib/errors'
// COORD-S1 UI-19 (20 Dec 2026): the three controls of the retired Coverage › Attributes tab (field targets, cross-check decisions, delivery wording),
// moved unchanged: the same component, reads, writes, role checks and help text. They load only when the fold is opened.
const FieldCoverage=lazy(()=>import('./ui-v1/FieldCoverageView.jsx'))

const errText=e=>plainError(e) // v2.15.341 (UI audit Phase 0): one plain reading, no internals
const ATTRS=[['official_url','Official page'],['english','English'],['intakes','Intakes'],['tuition','Tuition']]
const IDENTITIES=[['cricos_code','CRICOS code'],['nzqa_code','NZQA code'],['exact_title','Exact title'],['title_level','Title with level'],['field_award','Field and award'],['degree_name','Degree name'],['manual','Page bound by a person'],['host_page','University page'],['adapter_code','Reader code'],['adapter_title','Reader title']]

function NumberRow({label,help,value,min,max,step=1,unit,can,onSave,busy,confirm}){
  const[v,setV]=useState(value==null?'':String(value))
  useEffect(()=>{setV(value==null?'':String(value))},[value])
  const n=Number(v),changed=v!==''&&n!==Number(value),valid=Number.isFinite(n)&&n>=min&&n<=max
  return <div className="ps-row" data-setting={label}><div className="ps-row-text"><strong>{label}</strong>{help&&<small>{help}</small>}</div>
    <div className="ps-row-edit">{can?<><input className="fv-input ps-input" type="number" min={min} max={max} step={step} value={v} onChange={e=>setV(e.target.value)} aria-label={label}/>{unit&&<span className="ps-unit">{unit}</span>}
      <Button compact variant="primary" disabled={busy||!changed||!valid} onClick={()=>{if(!confirm||window.confirm(confirm.replace('{v}',fmtNumber(n))))onSave(n)}}><Save size={13}/>Save</Button>
      {changed&&!valid&&<small className="fr-error">Between {fmtNumber(min)} and {fmtNumber(max)}.</small>}</>
      :<strong className="ps-value">{value==null?'—':fmtNumber(Number(value))}{unit?` ${unit}`:''}</strong>}</div></div>
}

export default function PipelineSettings({rank=0,onError}){
  const[fieldChecks,setFieldChecks]=useState(false)
  const[s,setS]=useState(null),[err,setErr]=useState(''),[busy,setBusy]=useState(false),[saved,setSaved]=useState(''),[advN,setAdvN]=useState(null)
  const load=async()=>{setErr('');const{data,error}=await supabase.rpc('admin_pipeline_settings_read');if(error)throw error;setS(data)}
  useEffect(()=>{load().catch(e=>{setErr(errText(e));onError?.(errText(e))})},[])
  const write=async(key,value,label)=>{setBusy(true);setSaved('');setErr('');try{const{data,error}=await supabase.rpc('admin_pipeline_settings_write',{p_key:key,p_value:value});if(error)throw error;setS(data);setSaved(`Saved: ${label||key}.`)}catch(e){setErr(errText(e))}finally{setBusy(false)}}
  if(!s)return <section className="m-panel" data-pipeline-settings>{err?<p className="fr-error" role="alert">{err}</p>:<Loading label="Loading settings…"/>}</section>
  const can=Boolean(s.can_change)&&!busy,cp=s.course_pages||{},rd=s.reading||{},bg=s.budgets||{},ids=s.identity||{}
  const fcLeft=Math.max(0,Number(bg.firecrawl_monthly_limit||0)-Number(bg.firecrawl_used_this_month||0))
  return <div className="m-page-stack" data-pipeline-settings>
    <KeyControls/>
    <style>{`.ps-row{display:grid;grid-template-columns:minmax(0,1.4fr) minmax(0,1fr);gap:10px;align-items:center;padding:9px 0;border-top:1px solid var(--cf-slate-100)}.ps-row:first-of-type{border-top:0}.ps-row-text{display:grid;gap:2px}.ps-row-text small{color:var(--cf-slate-500)}.ps-row-edit{display:flex;gap:8px;align-items:center;flex-wrap:wrap;justify-content:flex-end}.ps-input{width:120px}.ps-unit{color:var(--cf-slate-500);font-size:var(--cf-fs-xs)}.ps-value{font-size:var(--cf-fs-md)}.ps-id-table{width:100%;border-collapse:collapse;font-size:var(--cf-fs-sm)}.ps-id-table th,.ps-id-table td{padding:6px 8px;border-top:1px solid var(--cf-slate-100);text-align:left;vertical-align:top}.ps-id-table label{display:inline-flex;gap:4px;align-items:center;margin-right:10px;white-space:nowrap}.ps-profiles td code{font-size:11px}.ps-note{color:var(--cf-slate-500);font-size:var(--cf-fs-xs);margin:4px 0 0}@media (max-width:720px){.ps-id-table label{min-height:32px;align-items:center}.ps-id-table .cf-link{min-height:32px;padding:0 6px}}`}</style>
    {!s.can_change&&<p className="l3v-note">You can see every setting. Only a Platform Admin can change one.</p>}
    {saved&&<p className="sd-desc" role="status">{saved}</p>}{err&&<p className="fr-error" role="alert">{err}</p>}

    <section className="m-panel" data-settings-section="course_pages">
      <SectionTitle icon={Sliders} title="2 · Find the course page" subtitle={`Queued now: ${fmtNumber(Number(cp.queued?.matcher_ready||0))} for the AI matcher, ${fmtNumber(Number(cp.queued?.matcher_never_offered||0))} courses never offered, ${fmtNumber(Number(cp.queued?.searches_queued||0))} searches waiting. Priority countries: ${(cp.priority_countries||[]).join(', ')||'none'}.`}/>
      <NumberRow label="Course-page search cap, credits a month" help="Searches wait when the cap would be passed; they resume when it is raised or the month ends." value={cp.search_monthly_credit_cap} min={1000} max={500000} step={1000} unit="credits" can={can} busy={busy} confirm="Set the course-page search cap to {v} credits a month?" onSave={v=>write('course_pages.search_monthly_credit_cap',v,'search cap')}/>
    </section>

    {/* v2.15.269: job sizes (matcher, searches, reads) are in the settings register below, with every other job */}
    <section className="m-panel" data-settings-section="reading">
      <SectionTitle icon={Sliders} title="3 · Read the page" subtitle={`${fmtNumber(Number(rd.pages_waiting||0))} bound pages waiting to be read. Direct fetch first (free); a blocked or script-drawn page is read once through Firecrawl (1 credit). robots.txt is respected.`}/>
    </section>

    <section className="m-panel" data-settings-section="identity">
      <SectionTitle icon={Sliders} title="4 · Identify the page" subtitle="Which proofs on a page admit each attribute, per country. A page that shows none of the ticked proofs for an attribute is rejected for it. Every change is logged with its date; the decisions behind the current setting are kept on the row."/>
      <div className="cf-table-wrap"><table className="ps-id-table"><thead><tr><th>Country</th>{ATTRS.map(([k,l])=><th key={k}>{l}</th>)}</tr></thead><tbody>
        {Object.entries(ids).sort().map(([cc,row])=><tr key={cc} data-identity-country={cc}><td><strong>{cc}</strong><div className="ps-note">{row.currency}{row.active?'':' · off'}</div>
          {/* v2.15.334 (NZ brief C3): the international fee floor per country; below it a fee is quarantined to Layer 4 */}
          <div className="ps-note" data-fee-floor={cc}>Fee floor: {row.min_annual_international==null?'none':`${row.currency} ${fmtNumber(Number(row.min_annual_international))} a year`}{can&&<> <button type="button" className="cf-link" data-fee-floor-edit={cc} onClick={()=>{const v=window.prompt(`${cc}: international fee floor in ${row.currency} a year (a fee below it goes to Layer 4 review). Empty for no floor.`,row.min_annual_international==null?'':String(row.min_annual_international));if(v===null)return;const n=v.trim()===''?null:Number(v);if(n!==null&&!(n>0)){return}if(window.confirm(`${cc}: set the fee floor to ${n==null?'none':`${row.currency} ${fmtNumber(n)}`}?`))write('fee.floor',{country:cc,value:n},`${cc} fee floor`)}}>change</button></>}</div></td>
          {ATTRS.map(([attr])=>{const cur=row.identities?.[attr]||[];return <td key={attr}>{IDENTITIES.map(([id,label])=>{const on=cur.includes(id);const relevant=['manual','host_page','adapter_code','adapter_title'].includes(id)||(cc==='AU'?['cricos_code','exact_title','title_level'].includes(id):cc==='NZ'?id!=='field_award':id!=='nzqa_code'&&id!=='degree_name');if(!relevant&&!on)return null;return <label key={id}><input type="checkbox" checked={on} disabled={!can} aria-label={`${cc} ${attr} ${label}`} onChange={e=>{const next=e.target.checked?[...cur,id]:cur.filter(x=>x!==id);if(window.confirm(`${cc}: ${e.target.checked?'admit':'stop admitting'} ${ATTRS.find(a=>a[0]===attr)[1].toLowerCase()} by ${label.toLowerCase()}?`))write('identity.attribute',{country:cc,attribute:attr,identities:next},`${cc} ${attr}`)}}/>{label}</label>})}</td>})}
        </tr>)}</tbody></table></div>
    </section>

    {/* v2.15.276 (Decision 258): institution type rules */}
    <InstitutionTypeRules onError={onError}/>

    {/* v2.15.252 (Platform Admin, 12 Oct 2026): "5 · Extract values (Layer 3)" removed — Layer 3 is retired; adapters admit the values. */}
    <section className="m-panel" data-settings-section="budgets">
      <SectionTitle icon={Sliders} title="9 · Budgets" subtitle={`Firecrawl this month: ${fmtNumber(Number(bg.firecrawl_used_this_month||0))} of ${fmtNumber(Number(bg.firecrawl_monthly_limit||0))} credits used, ${fmtNumber(fcLeft)} left. OpenRouter balance: ${bg.openrouter?.remaining_usd!=null?`US$${Number(bg.openrouter.remaining_usd).toFixed(2)} (seen ${fmtDateTime(bg.openrouter.observed_at)})`:'not read yet'}.`}/>
      <NumberRow label="Firecrawl monthly limit" help="Credits the pipeline may use this calendar month, across page reads, searches, maps and extraction. Changed on Scrapers & fetchers › Firecrawl until that record's control moves here." value={bg.firecrawl_monthly_limit} min={1000} max={2000000} unit="credits" can={false} busy={busy} onSave={()=>{}}/>
      <NumberRow label="Firecrawl safety reserve" help="The pipeline stops when this many credits are left, so the account never runs dry. Changed on Scrapers & fetchers › Firecrawl." value={bg.firecrawl_stop_at_remaining} min={0} max={100000} unit="credits" can={false} busy={busy} onSave={()=>{}}/>
      {bg.firecrawl_by_purpose&&<p className="ps-note">By purpose: {Object.entries(bg.firecrawl_by_purpose).sort((a,b)=>b[1]-a[1]).map(([k,v])=>`${k} ${fmtNumber(Number(v))}`).join(' · ')}</p>}
    </section>

    <details className="ps-advanced" data-fold="field-targets-checks" data-field-targets-checks onToggle={e=>{if(e.currentTarget.open)setFieldChecks(true)}}>
      <summary><strong>Field targets and checks</strong> <small>every field's target by country, cross-check differences, and delivery wording</small></summary>
      {fieldChecks&&<Suspense fallback={<Loading label="Loading every field…"/>}><FieldCoverage part="measures" rank={rank} onError={onError}/></Suspense>}
    </details>

    <details className="ps-advanced" data-advanced-keys><summary><strong>Advanced System Keys</strong> <small data-advanced-count>{advN==null?'':`(${fmtNumber(advN)})`}</small> <small>every low-level setting, searchable by name or key</small></summary>
      <SettingsRegister onError={onError} onCount={setAdvN}/>
    </details>

    <section className="m-panel" data-settings-section="changes">
      <SectionTitle icon={Sliders} title="Recent changes" subtitle="Every change made here, on Automations or by a recorded migration."/>
      {(s.recent_changes||[]).length?<ul className="m-plain-list">{s.recent_changes.map((c,i)=><li key={i}><small>{fmtDateTime(c.at)}</small> <strong>{c.area} · {c.action}</strong> {c.target}</li>)}</ul>:<p className="sd-desc">No changes recorded yet.</p>}
    </section>
  </div>
}
