// CF-247 s1902 (field check ledger, Platform Admin approval 11 Dec 2026): Layer 2/3 > Universities > Field checks. Per university, the course fields
// checked in the window and what the last check found: new, changed, same, absent on page, held, no page. Read only:
// public.admin_field_check_report_v1 (Curator and above). The window defaults to the setting field_check.report_window_hours; fields come from the ledger.
import React,{useEffect,useState}from'react'
import{supabase}from'./lib/supabase'
import{fmtDateTime,fmtNumber}from'./lib/format'
const COLS=[['checked','Checked'],['new','New'],['changed','Changed'],['same','Same'],['absent','Absent on page'],['held','Held'],['no_page','No page'],['open_requests','Open requests'],['contract_breaches','Contract breaches']]
const WINDOWS=[['','Default window'],['6','6 hours'],['24','24 hours'],['168','7 days']]
const when=t=>fmtDateTime(t)
export default function FieldCheckReport({onError}){
  const[hours,setHours]=useState(''),[field,setField]=useState(''),[d,setD]=useState(null),[busy,setBusy]=useState(false)
  useEffect(()=>{let live=true;setBusy(true)
    supabase.rpc('admin_field_check_report_v1',{p_hours:hours?Number(hours):null,p_field:field||null})
      .then(({data,error})=>{if(!live)return;setBusy(false);if(error){onError?.(error);return}setD(data)})
      .catch(e=>{if(live){setBusy(false);onError?.(e)}})
    return()=>{live=false}},[hours,field])
  const t=d?.totals||{},rows=d?.universities||[]
  return <div className="m-page-stack" data-field-check-report>
    <p className="sd-desc">Every check of a course field (D74, the validator, Layer 4 and the reader) updates one row per course, field and year. <strong>Same</strong> is a value re-confirmed by its page; <strong>Absent on page</strong> means the university's page prints no value for the year (the reader records the years it prints instead); <strong>Held</strong> carries its reason; <strong>No page</strong> means the course has no bound official page. <strong>Open requests</strong> are what the university's UniFinder lane still has to bring (held, no page or a broken field contract); a request closes when a later check finds the value or shows it absent on the page.</p>
    <div className="pg-views" role="toolbar" aria-label="Field checks window">
      {WINDOWS.map(([k,l])=><button key={k||'default'} type="button" className={`pg-view${hours===k?' is-on':''}`} aria-pressed={hours===k} data-field-check-window={k||'default'} onClick={()=>setHours(k)}>{l}</button>)}
      <select aria-label="Field" value={field} data-field-check-field onChange={e=>setField(e.target.value)}><option value="">All fields</option>{(d?.fields||[]).map(f=><option key={f} value={f}>{f.replaceAll('_',' ')}</option>)}</select>
    </div>
    {d&&<p className="sd-desc" data-field-check-since>Since {when(d.since)}: {fmtNumber(Number(t.checked||0))} course fields checked at {Number(t.universities||0)} universities{Number(d.writer_errors||0)>0?` · ${d.writer_errors} ledger write errors (see pipeline.field_check_ledger_errors)`:''}.</p>}
    {busy&&!d?<p className="sd-desc">Loading field checks…</p>:<div className="cf-table-wrap"><table className="cf-table" data-field-check-table>
      <thead><tr><th>University</th><th>Courses</th>{COLS.map(([k,l])=><th key={k}>{l}</th>)}<th>Last checked</th></tr></thead>
      <tbody>{rows.length?rows.map(r=><tr key={r.provider_id||r.university} data-field-check-row={r.provider_id||''}><td>{r.university}</td><td>{r.courses}</td>{COLS.map(([k])=><td key={k}>{fmtNumber(Number(r[k]||0))}</td>)}<td>{when(r.last_checked)}</td></tr>)
        :<tr><td colSpan={COLS.length+3}>No course field was checked in this window.</td></tr>}</tbody>
    </table></div>}
  </div>
}
