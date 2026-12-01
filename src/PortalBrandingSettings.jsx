// CF-247 s1529 (S1 consolidated prompt 2 Dec 2026, Step 3; Platform Admin 05:2x "Extend existing settings"): Settings › Portal UI & Branding.
// Platform Admin only. Every value is a governed Portal setting (toolset portal); this screen keeps changes as a draft, shows them in a live
// mini-preview, and Publish writes each through the existing settings write with a reason (ranges, kinds and the Settings audit unchanged).
// The Portal reads its settings at sign-in, so a published change reaches it on its next load with no redeploy. Nothing is written here.
import React,{useCallback,useEffect,useMemo,useState}from'react'
import{supabase}from'./lib/supabase'
import{plainError}from'./lib/errors'
import{fmtDateTime}from'./lib/format.js'
import'./settings.css'

const SECTIONS=[
 {key:'brand',title:'Brand identity & header',help:'Logos, colours, the announcement bar and header links.'},
 {key:'footer',title:'Footer & disclaimers',help:'Footer text and links, the Portal disclaimer, the accuracy notice and the proposal PDF disclaimer.'},
 {key:'display',title:'Display & behaviour',help:'Match % pill, course code badges, fee display, country order, default view, destination tabs and themes.'},
]
const CHOICES={fee_display:[['per_year','Per year'],['total','Total'],['both','Both']],default_view:[['cards','Cards'],['list','List']]}
const call=async(action,args={})=>{const{data,error}=await supabase.rpc('admin_portal_settings_v1',{p_action:action,p_args:args});if(error)throw error;return data}
const shown=s=>s.draft!==undefined&&s.draft!==null?s.draft:s.value
const same=(a,b)=>JSON.stringify(a)===JSON.stringify(b)

function LinksEditor({value,onChange}){
 const list=Array.isArray(value)?value:[]
 return <div className="pb-links">{list.map((l,i)=><div key={i} className="pb-link-row">
   <input aria-label="Link label" value={l.label||''} onChange={e=>onChange(list.map((x,n)=>n===i?{...x,label:e.target.value}:x))}/>
   <input aria-label="Link address" placeholder="https://" value={l.url||''} onChange={e=>onChange(list.map((x,n)=>n===i?{...x,url:e.target.value}:x))}/>
   <button type="button" className="btn small" onClick={()=>onChange(list.filter((_,n)=>n!==i))}>Remove</button></div>)}
  <button type="button" className="btn small" onClick={()=>onChange([...list,{label:'',url:'https://'}])}>+ Add link</button></div>
}

function Field({s,onDraft,onUpload,busy}){
 const v=shown(s), changed=s.draft!==undefined&&s.draft!==null&&!same(s.draft,s.value)
 let input
 if(s.kind==='boolean')input=<label className="pb-toggle"><input type="checkbox" checked={Boolean(v)} onChange={e=>onDraft(s.key,e.target.checked)}/><span>{v?'On':'Off'}</span></label>
 else if(CHOICES[s.key])input=<div className="pb-seg" role="group" aria-label={s.label}>{CHOICES[s.key].map(([c,l])=><button key={c} type="button" aria-pressed={v===c} onClick={()=>onDraft(s.key,c)}>{l}</button>)}</div>
 else if(s.key==='header_links'||s.key==='footer_links')input=<LinksEditor value={v} onChange={x=>onDraft(s.key,x)}/>
 else if(s.kind==='list')input=<input aria-label={s.label} value={(Array.isArray(v)?v:[]).join(', ')} onChange={e=>onDraft(s.key,e.target.value.split(',').map(x=>x.trim()).filter(Boolean))}/>
 else if(/^brand_color/.test(s.key))input=<span className="pb-colour"><input type="color" aria-label={s.label} value={String(v||'')} onChange={e=>onDraft(s.key,e.target.value.toUpperCase())}/><code>{String(v)}</code></span>
 else if(/^brand_(logo|favicon)/.test(s.key))input=<span className="pb-logo"><img src={String(v)} alt="" onError={e=>{e.currentTarget.style.visibility='hidden'}}/><input aria-label={s.label} value={String(v||'')} onChange={e=>onDraft(s.key,e.target.value)}/>
   <label className="btn small">Upload…<input type="file" accept="image/png,image/jpeg,image/webp,image/x-icon" hidden disabled={busy} onChange={e=>e.target.files?.[0]&&onUpload(s.key,e.target.files[0])}/></label></span>
 else if(String(v||'').length>60||/disclaimer|notice|footer_text/.test(s.key))input=<textarea rows={2} aria-label={s.label} value={String(v||'')} onChange={e=>onDraft(s.key,e.target.value)}/>
 else input=<input aria-label={s.label} value={String(v||'')} onChange={e=>onDraft(s.key,e.target.value)}/>
 return <div className={`pb-field${changed?' changed':''}`} data-setting={s.key}><div className="pb-label"><strong>{s.label.replace(/^[^:]+:\s*/,'')}</strong>{changed&&<span className="pb-draft">Draft</span>}<small>{s.help}</small></div><div className="pb-input">{input}</div></div>
}

function Preview({get}){
 const primary=get('brand_color_primary'),dark=get('brand_color_dark')  // the draft or published values; nothing written here
 const fee=get('fee_display')
 return <aside className="pb-preview" aria-label="Live mini-preview">
  <div className="pb-pv-bar" style={{background:dark,borderBottomColor:primary}}><img src={get('brand_logo_url')} alt="" /><span>Live mini-preview · draft</span></div>
  {get('announcement_on')&&<div className="pb-pv-ann">{get('announcement_text')}</div>}
  <div className="pb-pv-body">
   <div className="pb-pv-tabs">{(get('destination_tabs')?.length?get('destination_tabs'):['All destinations']).map(t=><span key={t}>{t}</span>)}</div>
   <div className="pb-pv-card">{get('match_pill')&&<span className="pb-pv-pill" style={{background:primary}}>98%</span>}
    <strong>Bachelor of Nursing</strong>{get('cricos_badges')&&<span className="pb-pv-code">CRICOS 0100321</span>}<span className="muted">Example University</span>
    <span>{fee==='total'?'A$115,800 total':fee==='both'?'A$38,600 a year · A$115,800 total':'A$38,600 a year'}</span></div>
   {get('disclaimer_banner_on')&&<p className="pb-pv-note">{get('disclaimer_banner_text')}</p>}
   <p className="pb-pv-note">{get('accuracy_notice')}</p>
   <p className="muted small">Default view: {get('default_view')==='list'?'List':'Cards'} · Student countries first: {(get('priority_source_countries')||[]).join(', ')||'none'}</p>
  </div>
  <div className="pb-pv-foot" style={{borderTopColor:primary}}>{get('footer_text')}{(get('footer_links')||[]).map((l,i)=><a key={i} href={l.url} target="_blank" rel="noreferrer">{l.label}</a>)}</div>
 </aside>
}

export default function PortalBrandingSettings({onError}){
 const[data,setData]=useState(null),[busy,setBusy]=useState(false),[reason,setReason]=useState(''),[note,setNote]=useState(null)
 const load=useCallback(()=>call('get').then(setData).catch(e=>onError?.(plainError(e))),[onError])
 useEffect(()=>{load()},[load])
 const settings=data?.settings||[]
 const byKey=useMemo(()=>Object.fromEntries(settings.map(s=>[s.key,s])),[settings])
 const get=k=>byKey[k]?shown(byKey[k]):undefined
 const pending=settings.filter(s=>s.draft!==undefined&&s.draft!==null&&!same(s.draft,s.value))
 const run=async(fn,ok)=>{setBusy(true);setNote(null);try{const r=await fn();await load();if(ok)setNote({tone:'ok',text:ok(r)})}catch(e){setNote({tone:'bad',text:plainError(e)})}finally{setBusy(false)}}
 const onDraft=(key,value)=>{setData(d=>({...d,settings:d.settings.map(s=>s.key===key?{...s,draft:value}:s)}));call('draft_set',{key,value}).catch(e=>setNote({tone:'bad',text:plainError(e)}))}
 const onUpload=(key,file)=>run(async()=>{
   const ext=(file.name.split('.').pop()||'png').toLowerCase().replace(/[^a-z0-9]/g,'')
   const path=`${key}/${Date.now()}.${ext}`
   const up=await supabase.storage.from('portal-brand').upload(path,file,{contentType:file.type,upsert:false,cacheControl:'31536000'})
   if(up.error)throw up.error
   const url=supabase.storage.from('portal-brand').getPublicUrl(path).data.publicUrl
   await call('draft_set',{key,value:url})
 },()=>'Uploaded. It is in the draft until you publish.')
 if(!data)return <p className="muted" role="status">Loading the Portal settings…</p>
 return <div className="pb-wrap" data-portal-branding>
  <p className="l3v-note">Changes are kept as a draft. Publish asks for a reason; each value goes through the Settings audit, and the Portal shows it on its next load.</p>
  <div className="pb-split">
   <div className="pb-groups">{SECTIONS.map(sec=><section key={sec.key} className="pb-group" aria-labelledby={`pb-${sec.key}`}>
     <header><h3 id={`pb-${sec.key}`}>{sec.title}</h3><button type="button" className="btn small" disabled={busy} onClick={()=>run(()=>call('reset_section',{section:sec.key}),r=>`${r.drafted} settings drafted back to their starting values. Publish to apply.`)}>Reset section</button></header>
     <p className="muted small">{sec.help}</p>
     {settings.filter(s=>s.section===sec.key).map(s=><Field key={s.key} s={s} onDraft={onDraft} onUpload={onUpload} busy={busy}/>)}
    </section>)}
    <section className="pb-group" aria-labelledby="pb-audit"><header><h3 id="pb-audit">Audit log</h3></header>
     {(data.audit||[]).length===0?<p className="muted small">Nothing published from this screen yet.</p>:<ul className="pb-audit">{data.audit.map((a,i)=><li key={i}><strong>{fmtDateTime(a.at)}</strong> · {a.by} · {a.target}{a.detail?.reason?` · “${a.detail.reason}”`:''}<small>{(a.detail?.changes||[]).map(c=>c.key).join(', ')}</small></li>)}</ul>}
    </section>
   </div>
   <Preview get={get}/>
  </div>
  <div className="pb-publish" role="region" aria-label="Draft and publish">
   <span className={`pb-badge${pending.length?' on':''}`}>{pending.length?`Draft · ${pending.length} unpublished ${pending.length===1?'change':'changes'}`:'Published · no draft'}</span>
   {note&&<span className={`pb-note ${note.tone}`} role="status">{note.text}</span>}
   <span className="pb-spacer"/>
   <input aria-label="Reason for this change" placeholder="Reason for this change (required)" value={reason} onChange={e=>setReason(e.target.value)}/>
   <button type="button" className="btn" disabled={busy||!pending.length} onClick={()=>run(()=>call('draft_discard'),()=>'Draft discarded.')}>Discard draft</button>
   <button type="button" className="btn primary" disabled={busy||!pending.length||reason.trim().length<4} onClick={()=>run(()=>call('publish',{reason}),r=>`Published ${r.published} ${r.published===1?'change':'changes'}. The Portal shows them on its next load.`).then(()=>setReason(''))}>Publish</button>
  </div>
 </div>
}
