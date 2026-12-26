// UI-Untether-Cleanup (25 Dec 2026, COORD-S1 releases 183 §2 and 185 §3): the scholarship settings that a live check or task still reads, shown on
// Models & services › Services & limits › Firecrawl. They were on Scholarships › Finding & reading, which is retired. S1-Build's read of 25 Dec 05:27:
// firecrawl_cap and firecrawl_reserve are read by the notices and the health check; the other three by the Find scholarships task. The remaining rows of
// pipeline.scholarship_layer_settings are read only by retired jobs and are not drawn; their values are unchanged.
// Labels, help, values and ranges come from the database. Read: admin_scholarship_layer_read(2). Write: admin_scholarship_layer_write (Platform Admin, with a reason).
import{shownWords}from'./lib/shown-words.js'
import React,{useEffect,useState}from'react'
import{RefreshCw}from'lucide-react'
import{supabase}from'./lib/supabase'
import Card from'./Card'
import{Button,Empty,Loading,fmtDateTime,fmtNumber}from'./ui-kit'
import{plainError}from'./lib/errors'

export const SCHOLARSHIP_LIMITS_READ=['firecrawl_cap','firecrawl_reserve','discover_limit','candidate_read_limit','read_limit']
const ask=t=>{const r=window.prompt(`${t}\n\nReason (kept in the log):`);return r&&r.trim().length>=4?r.trim():null}

export default function ScholarshipLimits({onError}){
  return <Card id="services.scholarship-limits" title="Scholarship limits" subtitle="The Firecrawl credits scholarships may use, and how many universities and pages one Find scholarships run takes." data-scholarship-limits>
    <Body onError={onError}/>
  </Card>
}

function Body({onError}){
  const[d,setD]=useState(null),[failed,setFailed]=useState(''),[busy,setBusy]=useState(false),[vals,setVals]=useState({})
  const load=async()=>{setFailed('');try{const{data,error}=await supabase.rpc('admin_scholarship_layer_read',{p_layer:2});if(error)throw error;setD(data||{});setVals({})}catch(e){setFailed(plainError(e))}}
  useEffect(()=>{load()},[])
  const save=async(s,value)=>{const reason=ask(`Change "${s.label}" from ${s.value} to ${value}?`);if(!reason)return
    setBusy(true);try{const{error}=await supabase.rpc('admin_scholarship_layer_write',{p_action:'setting',p_args:{key:s.key,value,reason}});if(error)throw error;await load()}catch(e){onError?.(plainError(e))}finally{setBusy(false)}}
  if(failed&&!d)return <><Empty text={`Scholarship limits could not be loaded: ${failed}`}/><Button compact onClick={load}><RefreshCw size={14}/>Try again</Button></>
  if(!d)return <Loading label="Loading scholarship limits…"/>
  const can=Boolean(d.can_manage)&&!busy,fc=d.firecrawl,rows=SCHOLARSHIP_LIMITS_READ.map(k=>(d.settings||[]).find(s=>s.key===k)).filter(Boolean)
  return <div data-anchor="sch-credits">
    {!d.can_manage&&<p className="l3v-note">You can view this. Only a Platform Admin can change it.</p>}
    {fc?.cap!=null&&fc.used!=null&&<p className="l3v-note" data-scholarship-credits><strong>{fmtNumber(fc.used)}</strong> of {fmtNumber(fc.cap)} scholarship credits used, {fmtNumber(Math.max(0,Number(fc.cap)-Number(fc.used)))} left.</p>}
    <div className="cf-table-wrap"><table className="cf-table sch-limits"><thead><tr><th>Setting</th><th>Value</th><th>Last change</th></tr></thead><tbody>
      {rows.length?rows.map(s=>{const v=vals[s.key]??String(s.value);return <tr key={s.key} data-scholarship-limit={s.key}><td><strong>{shownWords(s.label)}</strong><small className="sl-sub">{shownWords(s.help)}</small></td>
        <td data-label="Value"><span className="sl-val tn-val"><input aria-label={s.label} inputMode="numeric" value={v} disabled={!can} onChange={e=>setVals(x=>({...x,[s.key]:e.target.value}))}/><small>{s.unit} ({fmtNumber(s.min)} to {fmtNumber(s.max)})</small>
          {can&&v!==String(s.value)&&<Button compact variant="primary" onClick={()=>save(s,v)}>Save</Button>}</span></td>
        <td data-label="Last change"><small>{shownWords(s.reason||'—')}{s.updated_at?` · ${fmtDateTime(s.updated_at)}`:''}</small></td></tr>}):<tr><td colSpan={3} className="cf-empty-cell">No scholarship limits are registered.</td></tr>}
    </tbody></table></div>
  </div>
}
