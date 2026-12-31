// UI-Untether-Cleanup (28 Dec 2026, COORD-S1 lane answer (f) of 00:24, release 324): Field sources keeps a screen while a field still reads it, and goes only
// with the Untether-Cutover step that moves those two fields. It was on the retired Fill course fields fold. Shown on Settings › Pipeline settings ›
// Field targets and checks.
// Read today by Course detail › Fill description (description) and by the entry requirement reads (entry_requirements). The server changes the sources only of
// the fields it lists as fillable, so Entry requirements is shown and not changed here. The other rows of pipeline.field_source_rules belong to the retired
// field fill and are not drawn; their values are unchanged.
// Read: admin_enrich_fields('fields'). Write: admin_enrich_fields('rule_set') (Platform Admin, with a reason; the server checks the role and logs it).
import React,{useEffect,useState}from'react'
import{ListOrdered,RefreshCw}from'lucide-react'
import{supabase}from'./lib/supabase'
import Card from'./Card'
import{Button,Empty,Loading}from'./ui-kit'
import{plainError}from'./lib/errors'
import{countryName,useLookups}from'./lib/lookups.js'

// fixed: the two fields a kept screen still reads through this table, and their names where the server's list does not hold them
export const FIELD_SOURCES_READ={description:'Course description',entry_requirements:'Entry requirements'}
const SOURCE_LABEL={adapter:'Reader (stored page)',institution_rule:'Institution rule',ai_stored:'AI reads the stored page',ai_title:'AI from title and level',scraper:'New read (scraper)',ai_city:'AI region of the campus city'}
const call=async(action,args)=>{const{data,error}=await supabase.rpc('admin_enrich_fields',{p_action:action,p_args:args||{}});if(error)throw error;return data}

export default function FieldSources(){
  return <Card id="coverage.field-sources" title="Field sources" icon={ListOrdered} subtitle="Which sources Course description and Entry requirements are read from, in order. A country's own row replaces All countries for that country." data-field-sources>
    <Body/>
  </Card>
}

function Body(){
  const lk=useLookups(),name=c=>c==='ALL'?'All countries':countryName(lk,c)
  const[meta,setMeta]=useState(null),[failed,setFailed]=useState(''),[edit,setEdit]=useState(null),[reason,setReason]=useState(''),[busy,setBusy]=useState(false),[err,setErr]=useState('')
  const load=async()=>{setFailed('');try{setMeta(await call('fields')||{})}catch(e){setFailed(plainError(e))}}
  useEffect(()=>{load()},[])
  if(failed&&!meta)return <><Empty text={`Field sources could not be loaded: ${failed}`}/><Button compact onClick={load}><RefreshCw size={14}/>Try again</Button></>
  if(!meta)return <Loading label="Loading field sources…"/>
  const rules=meta.rules||[],listed=f=>(meta.fields||[]).find(x=>x.field===f),rule=(c,f)=>rules.find(r=>r.country===c&&r.field===f)
  const rows=Object.keys(FIELD_SOURCES_READ).flatMap(f=>rules.filter(r=>r.field===f).sort((a,b)=>(a.country==='ALL'?0:1)-(b.country==='ALL'?0:1)||a.country.localeCompare(b.country)))
  const pick=(c,f)=>{setErr('');setEdit({country:c,field:f,sources:[...((rule(c,f)||rule('ALL',f))?.sources||[])]})}
  const toggle=s=>setEdit(x=>({...x,sources:x.sources.includes(s)?x.sources.filter(y=>y!==s):[...x.sources,s]}))
  const first=s=>setEdit(x=>({...x,sources:[s,...x.sources.filter(y=>y!==s)]}))
  const save=async()=>{setBusy(true);setErr('');try{await call('rule_set',{country:edit.country,field:edit.field,sources:edit.sources,reason:reason.trim()});setEdit(null);setReason('');await load()}catch(e){setErr(plainError(e))}finally{setBusy(false)}}
  return <div>
    {!meta.can_manage&&<p className="l3v-note">You can view this. Only a Platform Admin can change it.</p>}
    <div className="cf-table-wrap"><table className="cf-table sch-limits"><thead><tr><th>Field</th><th>Country</th><th>Sources, in order</th><th/></tr></thead><tbody>
      {rows.length?rows.map(r=><tr key={`${r.field}|${r.country}`} data-source-rule={`${r.field}|${r.country}`}><td><strong>{listed(r.field)?.label||FIELD_SOURCES_READ[r.field]}</strong></td>
        <td data-label="Country">{name(r.country)}</td><td data-label="Sources"><span>{(r.sources||[]).length?r.sources.map((s,i)=><span key={s} className="ef-src">{i+1}. {SOURCE_LABEL[s]||s}</span>):'None'}</span></td>
        <td>{!listed(r.field)?<small className="sl-sub">Shown only: not changed here</small>:meta.can_manage&&<Button compact onClick={()=>pick(r.country,r.field)}>Change</Button>}</td></tr>)
        :<tr><td colSpan={4} className="cf-empty-cell">No field source is set.</td></tr>}
    </tbody></table></div>
    {edit&&<div className="ef-edit" data-source-edit={edit.field}>
      <div className="ef-row"><span className="ef-k">{listed(edit.field)?.label} for</span><select className="fv-filter" aria-label="Country" value={edit.country} onChange={e=>pick(e.target.value,edit.field)}>
        <option value="ALL">All countries</option>{(meta.countries||[]).map(c=><option key={c} value={c}>{name(c)}</option>)}</select></div>
      {(listed(edit.field)?.allowed||[]).map(s=>{const at=edit.sources.indexOf(s);return <div key={s} className="ef-row"><label className="rs-check"><input type="checkbox" checked={at>=0} onChange={()=>toggle(s)}/>{SOURCE_LABEL[s]||s}</label>
        {at>=0&&edit.sources.length>1&&<><small className="sl-sub">number {at+1}</small>{at>0&&<Button compact onClick={()=>first(s)} aria-label={`Use ${SOURCE_LABEL[s]||s} first`}>Use first</Button>}</>}</div>})}
      {edit.sources.length===0&&<p className="l3v-note">With no source ticked, this field is not read for {name(edit.country)}.</p>}
      <div className="ef-actions"><input className="fv-input" aria-label="Reason" placeholder="Reason (kept in the log)" value={reason} onChange={e=>setReason(e.target.value)}/>
        <Button compact variant="primary" disabled={busy||reason.trim().length<4} onClick={save}>Save</Button><Button compact onClick={()=>{setEdit(null);setErr('')}}>Cancel</Button></div>
      {err&&<small className="fr-error" role="alert">{err}</small>}
    </div>}
  </div>
}
