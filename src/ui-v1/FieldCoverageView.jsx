import './ui-kit.css'
// Every field, every country (v2.15.303, CF-247). Platform Admin, 21 Oct 2026 07:30: "Platform needs to keep working and cross checking on
// missing data fields ... rest of every fields should have cross check and mechanism to enrich the data ongoing. Work only or queue should
// fill them with checks. Also coverage menu should details all data fields filled together not the top 7 ... need to have same attributes
// completeness across the board." Choices: "Stored pages + AI, small reads", "When page changes, or 60 days", "All on Coverage; queue for
// readable ones".
// Shows the field register (15 course and 9 provider fields) by country against each field's target, the cross-check differences (held value against
// a newer page reading) and the delivery wording. Reads and writes: public.admin_field_coverage('overview' | 'findings' | 'finding_decide' |
// 'target_set' | 'wording_list' | 'wording_set' | 'wording_off').
// CF-247 UI-Untether-Cleanup (UNTETHER-01 §6): Stalled fields, Fill the gaps (standing queue) and the Provider descriptions figures are retired with
// the jobs they drove; a field below its target links to Admission › Data delivery › Run now.
// v2.15.305 (Platform Admin, 21 Oct 2026 "Keep two, fix reader"): blended is a mix inside one course (hours or a share each way); on campus
// and online is a choice of modes; a university's own wording is set in Delivery wording (PIM Admin and above, with a reason).
import React,{useEffect,useMemo,useState}from'react'
import{CheckCircle2,GitCompare,ListChecks,RefreshCw}from'lucide-react'
import{api,supabase}from'../lib/supabase'
import Card from'../Card'
import FieldSources from'../FieldSources' // UI-Untether-Cleanup: which sources Course description and Entry requirements are read from
import{Button,Empty,Loading}from'./kit.jsx'
import{fmtNumber,fmtDateTime}from'../lib/format.js'
import{plainError}from'../lib/errors'
import{hrefFor,canOpen}from'../nav-map'
import{countryName,targetCountries,useLookups}from'../lib/lookups.js' // s930: the country order from the database
import SnapshotStamp from'../SnapshotStamp' // CF-247 W35: every country's figures come from a cached snapshot; one university's are read live

const errText=e=>plainError(e) // v2.15.341 (UI audit Phase 0): one plain reading, no internals
const call=async(action,args)=>{const{data,error}=await supabase.rpc('admin_field_coverage',{p_action:action,p_args:args||{}});if(error)throw error;return data}
export const READER_LABEL={register:'Register',coverage:'Coverage pipeline',enrich:'Field fill (retired)',none:'No reader yet'}
const pct=(n,t)=>t?Math.round(n/t*1000)/10:null
const fmtPct=v=>v==null?'—':`${v}%`

// COORD-S1 UI-19 (20 Dec 2026): the fold Settings › Pipeline settings › Field targets and checks (Coverage › Attributes is retired).
export default function FieldCoverage({rank=0,country='',provider=null,onError}){
  const[data,setData]=useState(null),[busy,setBusy]=useState(false)
  const scope={...(country?{country}:{}),...(provider?{provider:provider.id}:{})}
  const load=()=>{setBusy(true);call('overview',scope).then(setData).catch(e=>onError?.(errText(e))).finally(()=>setBusy(false))}
  useEffect(()=>{load()},[country,provider?.id])
  if(!data)return <section className="ui-card"><Loading label="Loading every field…"/></section>
  return <div className="ui-stack" data-field-coverage>
    <FieldMatrix data={data} rank={rank} busy={busy} onReload={load} onSaved={setData} onError={onError}/>
    <CrossCheck data={data} scope={scope} rank={rank} onDecided={load} onError={onError}/>
    <DeliveryWording onError={onError}/>
    <FieldSources/>
  </div>
}

function FieldMatrix({data,rank,busy,onReload,onSaved,onError}){
  const reg=data.register||[]
  const lk=useLookups(),target=targetCountries(lk).map(c=>c.code) // s930 (S1-Dynamic-Lookups): target countries first, in the database's order
  const countries=useMemo(()=>{const s=new Set([...(data.courses_by_country||[]),...(data.providers_by_country||[])].map(r=>r.country));return target.filter(c=>s.has(c)).concat([...s].filter(c=>!target.includes(c)).sort())},[data,target.join()])
  const cell=useMemo(()=>{const m={};for(const r of[...(data.courses_by_country||[]),...(data.providers_by_country||[])]){m[`${r.field}|${r.country}`]=r}return m},[data])
  const all=f=>{const rows=countries.map(c=>cell[`${f}|${c}`]).filter(Boolean);const t=rows.reduce((a,r)=>a+Number(r.total||0),0),n=rows.reduce((a,r)=>a+Number(r.filled||0),0);return{t,n}}
  const[edit,setEdit]=useState(null),[reason,setReason]=useState(''),[saving,setSaving]=useState(false)
  const save=async()=>{setSaving(true);try{onSaved(await call('target_set',{field:edit.field,target_pct:Number(edit.value),reason:reason.trim()}));setEdit(null);setReason('')}catch(e){onError?.(errText(e))}finally{setSaving(false)}}
  const groups=[['course','Course fields (share of active courses)'],['provider','Provider fields (share of providers with active courses)']]
  return <Card id="coverage.fields" title="Every field by country" icon={CheckCircle2}
    subtitle="Every course and provider field the platform holds, with the same target in every country. Australia gets most course fields from its register (CRICOS); New Zealand and Canada get them from each provider's website, so the same fields are filled there by readers, on demand (Admission › Data delivery › Run now)."
    meta={<Button compact className="ui-btn ui-btn-sm" title="Refresh" aria-label="Refresh every field" onClick={onReload} disabled={busy}><RefreshCw size={14}/></Button>}>
    <p className="ui-sd-desc">Course figures are recounted every hour{data.computed_at?` (last ${fmtDateTime(data.computed_at)})`:''}; provider figures are {data.snapshot?.source==='snapshot'?`counted every ${data.snapshot.refresh_every_minutes} minutes`:'counted when this opens'}. Below target is marked. Select a field in the attribute table further down to list its courses.</p>
    <SnapshotStamp meta={data.snapshot} label="Provider figures counted" what="field-coverage"/>
    {groups.map(([level,title])=><div className="ui-tablewrap" key={level}><table className="ui-table ui-table ui-fc-matrix" data-field-matrix={level}>
      <thead><tr><th>{title}</th><th>Filled by</th>{countries.map(c=><th key={c} className="ui-num">{countryName(lk,c)}</th>)}<th className="ui-num">All</th><th className="ui-num">Target</th></tr></thead>
      <tbody>{reg.filter(f=>f.level===level).map(f=>{const a=all(f.field),ap=pct(a.n,a.t);return <tr key={f.field} data-field={f.field}>
        <td><strong>{f.label}</strong><small>{f.group}</small></td>
        <td><small title={f.fills}>{READER_LABEL[f.reader]||f.reader}</small><small className="ui-fc-fills">{f.fills}</small></td>
        {countries.map(c=>{const r=cell[`${f.field}|${c}`];if(!r||!Number(r.total))return <td key={c} className="ui-num"><span className="ui-cc-zero" title={f.field==='registered_tuition'?'A CRICOS value: Australia only':''}>–</span></td>
          const p=pct(Number(r.filled||0),Number(r.total||0)),low=p<Number(f.target_pct)
          return <td key={c} className={`ui-num${low?' ui-fc-low':''}`} data-below-target={low||undefined}><strong>{fmtPct(p)}</strong>
            <small>{fmtNumber(r.filled)} of {fmtNumber(r.total)}{Number(r.in_queue)?` · ${fmtNumber(r.in_queue)} queued`:''}{Number(r.not_stated)?` · ${fmtNumber(r.not_stated)} not stated`:''}</small>
            {/* a field below target links to the on-demand run (its own role floor and server checks apply) */}
            {low&&canOpen('delivery',rank)&&<a className="ui-link ui-fc-fill" href={hrefFor('delivery')} data-fill-link={`${c}|${f.field}`}>Run now</a>}</td>})}
        <td className="ui-num"><strong>{fmtPct(ap)}</strong></td>
        <td className="ui-num">{edit?.field===f.field?<span className="ui-fc-target-edit"><input type="number" min="0" max="100" value={edit.value} onChange={e=>setEdit({...edit,value:e.target.value})} aria-label={`Target for ${f.label}`}/>%
            <input value={reason} onChange={e=>setReason(e.target.value)} placeholder="Reason" aria-label="Reason for the target"/>
            <Button compact onClick={save} disabled={saving||reason.trim().length<4}>Save</Button><Button compact onClick={()=>setEdit(null)}>Cancel</Button></span>
          :<>{fmtPct(Number(f.target_pct))}{data.can_manage&&<button type="button" className="ui-link" onClick={()=>setEdit({field:f.field,value:f.target_pct})} aria-label={`Change the target for ${f.label}`}>Change</button>}</>}</td>
      </tr>})}</tbody></table></div>)}
  </Card>
}

function CrossCheck({data,scope,rank,onDecided,onError}){
  const counts=useMemo(()=>{const m={};for(const r of data.crosscheck||[]){m[r.field]=m[r.field]||{};m[r.field][r.state]=Number(r.n||0)}return m},[data])
  const[field,setField]=useState(''),[items,setItems]=useState(null),[offset,setOffset]=useState(0),[busy,setBusy]=useState(0)
  const load=()=>call('findings',{...scope,field,limit:25,offset}).then(r=>setItems(r?.items||[])).catch(e=>onError?.(errText(e)))
  useEffect(()=>{load()},[field,offset,scope.country,scope.provider])
  const decide=async(id,decision)=>{setBusy(id);try{await call('finding_decide',{id,decision,reason:decision==='accept'?'Page value taken on Coverage':'Held value kept on Coverage'});await load();onDecided?.()}catch(e){onError?.(errText(e))}finally{setBusy(0)}}
  const show=v=>v?.name||(v?.mode?MODE[v.mode]||v.mode:null)||(v?.value!=null?`${Number(v.value)} ${v.unit||''}`:'—')
  const LABEL={duration:'Duration',level:'Study level',delivery:'Delivery mode'}
  const open=Object.values(counts).reduce((a,s)=>a+Number(s.open||0),0)
  return <Card id="coverage.crosscheck" title="Cross-check differences" icon={GitCompare}
    subtitle="The cross-check compared the held duration, study level and delivery mode with the latest reading of the course page. A difference is listed here with the page's words; nothing is overwritten. Keep the held value, or take the page value (it is then locked as entered by hand). In Australia the held value is usually the register's."
    meta={<span className="ui-chip ">{fmtNumber(open)} open</span>} data-crosscheck>
    <div className="ui-filterbar"><span>Field</span>{[['','All'],['duration','Duration'],['level','Study level'],['delivery','Delivery mode']].map(([k,l])=><button key={k||'all'} className={field===k?'active':''} onClick={()=>{setOffset(0);setField(k)}}>{l}{k&&counts[k]?.open?` (${fmtNumber(counts[k].open)})`:''}</button>)}</div>
    {items==null?<Loading compact/>:items.length===0?<Empty text="No open differences."/>:<div className="ui-tablewrap"><table className="ui-table"><thead><tr><th>Course</th><th>Field</th><th>Held</th><th>Course page</th><th>Page words</th>{data.can_decide&&<th/>}</tr></thead>
      <tbody>{items.map(r=><tr key={r.id}><td><button className="ui-dq-entity-link" onClick={()=>{location.hash=`#courses?id=${encodeURIComponent(r.course_id)}`}}><strong>{r.course}</strong></button><small>{r.provider} · {r.country}</small></td>
        <td>{LABEL[r.field]||r.field}</td><td>{show(r.held_value)}</td><td><strong>{show(r.page_value)}</strong></td><td><small>{r.quote}</small></td>
        {data.can_decide&&<td className="ui-fc-decide"><Button compact onClick={()=>decide(r.id,'dismiss')} disabled={busy===r.id}>Keep held</Button><Button compact onClick={()=>decide(r.id,'accept')} disabled={busy===r.id}>Take page value</Button></td>}</tr>)}</tbody></table></div>}
    <footer className="ui-dq-pager"><button disabled={offset===0} onClick={()=>setOffset(Math.max(0,offset-25))}>Previous</button><span>{fmtNumber(offset+1)}–{fmtNumber(offset+(items?.length||0))}</span><button disabled={(items?.length||0)<25} onClick={()=>setOffset(offset+25)}>Next</button></footer>
  </Card>
}

export const MODE={on_campus:'On campus',online:'Online',blended:'Blended (a mix in one course)',on_campus_and_online:'On campus or online (a choice)'}
function DeliveryWording({onError}){
  const[d,setD]=useState(null),[f,setF]=useState({phrase:'',mode:'on_campus',provider:null,reason:''}),[busy,setBusy]=useState(false),[note,setNote]=useState(''),[q,setQ]=useState(''),[hits,setHits]=useState([])
  useEffect(()=>{if(q.trim().length<2){setHits([]);return}let live=true;const t=setTimeout(()=>api.catalogueFilterPage({kind:'provider',query:q,limit:8}).then(x=>live&&setHits(x?.items||[])).catch(()=>{}),250);return()=>{live=false;clearTimeout(t)}},[q])
  const load=()=>call('wording_list').then(setD).catch(e=>onError?.(errText(e)))
  useEffect(()=>{load()},[])
  const save=async(action,args)=>{setBusy(true);setNote('');try{const r=await call(action,args);setD(r);setNote(`Saved. Cross-check: ${fmtNumber(r?.crosscheck?.resolved||0)} difference(s) closed, ${fmtNumber(r?.crosscheck?.new||0)} new.`);setF({...f,phrase:'',reason:''})}catch(e){onError?.(errText(e))}finally{setBusy(false)}}
  return <Card id="coverage.delivery-wording" title="Delivery wording" icon={ListChecks}
    subtitle="Blended means every student mixes campus and online study inside one course (for example 70% face to face and 30% online, or online with block weeks on campus). On campus or online means the page offers a choice of modes. Where a university uses its own phrase for a mode, add it here; it is applied before the reader, for that university or for every university. Online offered to domestic students only is read as on campus."
    meta={<span className="ui-chip ">{fmtNumber((d?.items||[]).filter(x=>x.active).length)} phrase(s)</span>} data-delivery-wording>
    {!d?<Loading compact/>:<>
    {(d.items||[]).length===0?<Empty text="No phrases yet."/>:<div className="ui-tablewrap"><table className="ui-table"><thead><tr><th>Phrase on the page</th><th>Means</th><th>University</th><th>Why</th>{d.can_edit&&<th/>}</tr></thead>
      <tbody>{d.items.map(x=><tr key={x.id} className={x.active?'':'ui-muted'}><td><strong>{x.phrase}</strong>{!x.active&&<small>Switched off</small>}</td><td>{MODE[x.mode]||x.mode}</td><td>{x.provider}</td><td><small>{x.reason}</small></td>
        {d.can_edit&&<td>{x.active&&<Button compact disabled={busy||f.reason.trim().length<4} title="Needs a reason below" onClick={()=>save('wording_off',{id:x.id,reason:f.reason.trim()})}>Switch off</Button>}</td>}</tr>)}</tbody></table></div>}
    {d.can_edit&&<div className="ui-fc-actions" data-wording-form>
      <input value={f.phrase} onChange={e=>setF({...f,phrase:e.target.value})} placeholder="Phrase as the page writes it" aria-label="Phrase"/>
      <select value={f.mode} onChange={e=>setF({...f,mode:e.target.value})} aria-label="Mode it means">{Object.entries(MODE).map(([k,l])=><option key={k} value={k}>{l}</option>)}</select>
      {f.provider?<span className="ui-chip">{f.provider.label}<button type="button" aria-label="Every university" onClick={()=>setF({...f,provider:null})}>×</button></span>
        :<span className="ui-ef-unis"><input value={q} onChange={e=>setQ(e.target.value)} placeholder="University (blank = every university)" aria-label="University"/>
          {hits.length>0&&<span className="ui-ef-hits">{hits.map(h=><button type="button" key={h.value} onClick={()=>{setF({...f,provider:{value:h.value,label:h.label}});setQ('');setHits([])}}>{h.label}</button>)}</span>}</span>}
      <input value={f.reason} onChange={e=>setF({...f,reason:e.target.value})} placeholder="Reason" aria-label="Reason"/>
      <Button compact disabled={busy||f.phrase.trim().length<3||f.reason.trim().length<4} onClick={()=>save('wording_set',{phrase:f.phrase,mode:f.mode,provider_id:f.provider?.value||null,reason:f.reason.trim()})}>Add phrase</Button>
    </div>}
    {note&&<p className="ui-sd-desc" role="status">{note}</p>}</>}
  </Card>
}
