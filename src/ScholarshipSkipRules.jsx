// UI-Untether-Cleanup (27 Dec 2026, COORD-S1 release 320 lane line (c)): the address rules that decide which found pages are never read as scholarships
// (v2.15.248, Platform Admin bugs 11/10-5 Fix 3). Find scholarships now still applies them each time it records the pages it found
// (security.scholarship_candidate_skip_v1), so they keep a screen until scholarship finding has its own Untether-Cutover step. They were on
// Scholarships › Finding & reading, which is retired. A rule never skips an address that mentions a scholarship, bursary, stipend or grant.
// Read: admin_scholarship_skip_rules('read'). Write: 'add' and 'set_active' (Platform Admin, with a reason; the server checks the role and logs it).
import React,{useEffect,useState}from'react'
import{Plus,RefreshCw}from'lucide-react'
import{supabase}from'./lib/supabase'
import Card from'./Card'
import{Button,Empty,Loading,fmtNumber}from'./ui-kit'
import{plainError}from'./lib/errors'

const ask=t=>{const r=window.prompt(`${t}\n\nReason (kept in the log):`);return r&&r.trim().length>=4?r.trim():null}

export default function ScholarshipSkipRules({onError}){
  return <Card id="services.scholarship-skip-rules" title="Scholarship pages skipped before reading" subtitle="Find scholarships does not read a page whose address matches a rule here, so no credit is spent on it. A rule never skips an address that mentions a scholarship, bursary, stipend or grant." data-scholarship-skip-rules>
    <Body onError={onError}/>
  </Card>
}

function Body({onError}){
  const[d,setD]=useState(null),[failed,setFailed]=useState(''),[busy,setBusy]=useState(false),[pat,setPat]=useState(''),[label,setLabel]=useState('')
  const rpc=async(action,args)=>{const{data,error}=await supabase.rpc('admin_scholarship_skip_rules',{p_action:action,p_args:args||{}});if(error)throw error;setD(data||{})}
  const load=async()=>{setFailed('');try{await rpc('read')}catch(e){setFailed(plainError(e))}}
  useEffect(()=>{load()},[])
  const save=async(action,args)=>{setBusy(true);try{await rpc(action,args);return true}catch(e){onError?.(plainError(e));return false}finally{setBusy(false)}}
  if(failed&&!d)return <><Empty text={`The skip rules could not be loaded: ${failed}`}/><Button compact onClick={load}><RefreshCw size={14}/>Try again</Button></>
  if(!d)return <Loading label="Loading skip rules…"/>
  const can=Boolean(d.can_manage)&&!busy,rules=d.rules||[]
  const add=async e=>{e.preventDefault();const why=ask(`Skip pages whose address matches ${pat.trim()}?`);if(why&&await save('add',{pattern:pat.trim(),label:label.trim(),reason:why})){setPat('');setLabel('')}}
  return <div data-anchor="sch-skip">
    {!d.can_manage&&<p className="l3v-note">You can view this. Only a Platform Admin can change it.</p>}
    <div className="cf-table-wrap"><table className="cf-table sch-limits"><thead><tr><th>Rule</th><th>Address pattern</th><th className="num">Pages skipped</th><th>On</th></tr></thead><tbody>
      {rules.length?rules.map(r=><tr key={r.id} data-skip-rule={r.id}><td><strong>{r.label}</strong></td>
        <td data-label="Address"><code className="sch-pattern">{r.pattern}</code></td><td className="num" data-label="Skipped">{fmtNumber(r.skipped)}</td>
        <td data-label="On"><label className="sch-switch"><input type="checkbox" aria-label={`Rule ${r.label} ${r.pattern} on`} checked={Boolean(r.active)} disabled={!can} onChange={()=>{const why=ask(`${r.active?'Switch off':'Switch on'} the rule "${r.label}"?`);if(why)save('set_active',{id:r.id,active:!r.active,reason:why})}}/></label></td></tr>)
        :<tr><td colSpan={4} className="cf-empty-cell">No skip rule is set.</td></tr>}
    </tbody></table></div>
    {d.can_manage&&<form className="sc-add sch-skip-add" onSubmit={add} data-skip-add>
      <input className="fv-input" value={label} disabled={busy} onChange={e=>setLabel(e.target.value)} placeholder="What these pages are (e.g. Course page)" aria-label="Rule name"/>
      <input className="fv-input" value={pat} disabled={busy} onChange={e=>setPat(e.target.value)} placeholder="Address pattern, e.g. /study/course/" aria-label="Address pattern"/>
      <Button compact type="submit" disabled={busy||pat.trim().length<3}><Plus size={14}/>Add rule</Button></form>}
  </div>
}
