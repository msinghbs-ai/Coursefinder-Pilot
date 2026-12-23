// Settings › Engine control (CF-247 s1888; APPROVED BY NAME, Platform Admin 10 Dec 2026 22:47 AEDT, "Engine control screen"). Platform Admin only.
// One row per scheduler target (pipeline.rollup_targets) with its group, priority, schedule, pause state, last run and status, runs, deferrals and
// failures in the last 24 hours, and the rows written where the platform records them (pipeline.d74_write_runs). Controls on each target: Run now
// (the next scheduler minute runs it once, through the same call path as a scheduled run), Pause / Resume, Priority up / down (never across the
// protected band, rollup.protected_priority_max) and Restart (stops only a run that has held its target too long; nothing else is touched).
// The whole-engine mode (Normal, Catch-up, Yearly refresh) is the setting engine.mode, changed here through the settings write with a reason.
// Universities in the D74 pickers: Kick (a gap re-check and the D74 ticks for that university, run by the engine-kick target) and Pause (held in
// the D74 pickers). Every value is read live: public.admin_engine_control_v1(); writes: public.admin_engine_control_write_v1(action, args) and
// admin_toolsets_write('setting'). Every change needs a reason and is logged (pipeline.admin_control_events, area engine).
import{shownWords}from'./lib/shown-words.js' // CF-247 UI-V743-Wording (release 148 item 3): server text in today's words
import React,{useEffect,useMemo,useState}from'react'
import{ArrowDown,ArrowUp,Gauge,Pause,Play,RefreshCw,RotateCcw,Zap}from'lucide-react'
import{supabase}from'./lib/supabase'
import Card from'./Card'
import{Button,Empty,Loading,StatusChip,fmtDateTime}from'./ui-kit'
import{fmtNumber}from'./lib/format.js'
import{plainError}from'./lib/errors'

const errText=e=>plainError(e)
const read=async()=>{const{data,error}=await supabase.rpc('admin_engine_control_v1');if(error)throw error;return data||{}}
const write=async(action,args)=>{const{data,error}=await supabase.rpc('admin_engine_control_write_v1',{p_action:action,p_args:args});if(error)throw error;return data||{}}
const REASON_MIN=10
const ms=v=>v==null?'—':Number(v)>=1000?`${(Number(v)/1000).toFixed(1)} s`:`${fmtNumber(Number(v))} ms`
const lastRun=t=>t.last_run||(t.last_status?{status:t.last_status,tick_at:t.last_finished_at||t.last_started_at,ms:t.last_ms}:null)

export default function EngineControl({onError}){
  const[d,setD]=useState(null),[failed,setFailed]=useState(''),[msg,setMsg]=useState(''),[busy,setBusy]=useState(false)
  const load=()=>read().then(x=>{setD(x);setFailed('')}).catch(e=>{setFailed(errText(e));onError?.(errText(e))})
  useEffect(()=>{load()},[])
  const act=async(action,args,done)=>{setBusy(true);setMsg('');try{const r=await write(action,args);setMsg(done(r));await load()}catch(e){setMsg('');onError?.(errText(e));setFailed(errText(e))}finally{setBusy(false)}}
  if(!d)return <section className="m-panel" data-engine-control>{failed?<p className="fr-error" role="alert">{failed}</p>:<Loading label="Loading the engine…"/>}</section>
  return <div className="m-page-stack" data-engine-control>
    <EngineMode d={d} busy={busy} setBusy={setBusy} onDone={m=>{setMsg(m);load()}} onError={e=>{onError?.(e);setFailed(e)}}/>
    {msg&&<p className="sd-desc" role="status" data-engine-message>{msg}</p>}
    {failed&&<p className="fr-error" role="alert">{failed}</p>}
    <Targets d={d} busy={busy} act={act} onRefresh={load}/>
    <Universities d={d} busy={busy} act={act}/>
    <Recent d={d}/>
  </div>
}

function EngineMode({d,busy,setBusy,onDone,onError}){
  const m=d.mode||{},modes=d.modes||[]
  const[v,setV]=useState(String(m.value??0)),[reason,setReason]=useState('')
  useEffect(()=>{setV(String(m.value??0))},[m.value])
  const now=modes.find(x=>Number(x.value)===Number(m.value))
  const can=Number(v)!==Number(m.value)&&reason.trim().length>=REASON_MIN&&!busy
  const save=async()=>{const to=modes.find(x=>String(x.value)===v);if(!window.confirm(`Switch the engine to ${to?.label||v}?`))return
    setBusy(true);try{const{error}=await supabase.rpc('admin_toolsets_write',{p_action:'setting',p_args:{toolset:'pipeline',key:m.key||'engine.mode',value:Number(v),reason:reason.trim()}});if(error)throw error
      setReason('');onDone(`Engine mode is now ${to?.label||v}.`)}catch(e){onError(errText(e))}finally{setBusy(false)}}
  return <Card id="engine.mode" title="Engine control" icon={Gauge} defaultOpen data-engine-mode={String(m.value??'')}
    meta={<><StatusChip value={d.scheduler_on?'on':'off'} tone={d.scheduler_on?'success':'warning'} label={d.scheduler_on?'Scheduler on':'Scheduler off'}/> <StatusChip value="mode" tone={Number(m.value)?'info':'neutral'} label={`Mode: ${now?.label||m.value}`}/></>}
    subtitle="Run the engine by hand: change its mode, run or hold a scheduler target, and kick or hold a university. Every change needs a reason and is logged with the value before and after; nothing here changes catalogue data directly.">
    <p className="sd-desc" data-engine-mode-help>{m.help}</p>
    <div className="dq-table-wrap"><table className="dq-table" data-engine-modes><thead><tr><th>Mode</th><th>What it does</th><th>Targets that start first</th></tr></thead>
      <tbody>{modes.map(x=><tr key={x.value} className={Number(x.value)===Number(m.value)?'is-selected':''} data-engine-mode-option={x.value}>
        <td><strong>{shownWords(x.label)}</strong>{Number(x.value)===Number(m.value)&&<small> · now</small>}</td><td>{shownWords(x.help)}</td><td><small>{(x.targets||[]).join(', ')||'—'}</small></td></tr>)}</tbody></table></div>
    <p className="sd-desc"><small>Last changed {fmtDateTime(m.updated_at)}{m.reason?` · ${m.reason}`:''}{m.yearly_refresh_since?` · Yearly refresh since ${fmtDateTime(m.yearly_refresh_since)}`:''}. The mode is also on Settings › Settings (section Engine control).</small></p>
    <div className="fc-actions">
      <select value={v} onChange={e=>setV(e.target.value)} aria-label="Engine mode">{modes.map(x=><option key={x.value} value={x.value}>{shownWords(x.label)}</option>)}</select>
      <input value={reason} onChange={e=>setReason(e.target.value)} placeholder={`Reason (at least ${REASON_MIN} characters)`} aria-label="Reason to change the engine mode"/>
      <Button compact variant="primary" onClick={save} disabled={!can} data-engine-mode-save>Change mode</Button>
    </div>
  </Card>
}

function Targets({d,busy,act,onRefresh}){
  const[q,setQ]=useState(''),[reason,setReason]=useState('')
  const ts=d.targets||[]
  const shown=useMemo(()=>{const s=q.trim().toLowerCase();return s?ts.filter(t=>`${t.target_code} ${t.note||''} ${t.group||''}`.toLowerCase().includes(s)):ts},[q,ts])
  const ok=reason.trim().length>=REASON_MIN&&!busy
  const go=(action,t,label)=>act(action,{target:t.target_code,reason:reason.trim()},r=>{
    if(action==='restart')return r.finding==='stuck_run_stopped'?`${t.target_code}: the stuck run was stopped (held ${r.held_seconds} s); it runs again at its next due minute.`:r.finding==='running_within_limit'?`${t.target_code} is running (${r.held_seconds} s, under the ${r.limit_seconds} s limit): nothing was stopped.`:`${t.target_code} is not running: nothing to restart.`
    if(action==='run_now')return `${t.target_code} runs at the next scheduler minute${r.scheduler_on===false?' (the scheduler is off: it will wait)':''}.`
    return `${t.target_code}: ${label}.`})
  return <Card id="engine.targets" title="Scheduler targets" icon={RefreshCw} defaultOpen meta={<span>{fmtNumber(ts.length)} targets · protected priorities 0 to {d.protected_priority_max}</span>}
    subtitle={`Every target the scheduler runs, in priority order (lower runs first). Run now runs a target once at the next scheduler minute, the same way as its schedule. Pause holds it off its schedule; Resume puts it back (a due minute missed while paused runs once). Priority up and down move it one step; a protected target (priority ${d.protected_priority_max} or lower) stays protected, and another never moves into the protected band. Restart stops a run only when it has held its target for more than ${fmtNumber(d.restart_stuck_after_seconds)} seconds; its unfinished work is rolled back. Counts are for the last 24 hours; rows written are shown where the platform records them.`}
    data-engine-targets>
    <div className="fc-actions">
      <input value={reason} onChange={e=>setReason(e.target.value)} placeholder={`Reason for the change (at least ${REASON_MIN} characters)`} aria-label="Reason for a target change" data-engine-target-reason/>
      <input value={q} onChange={e=>setQ(e.target.value)} placeholder="Find a target" aria-label="Find a target"/>
      <Button compact onClick={onRefresh} disabled={busy}><RefreshCw size={14}/>Refresh</Button>
    </div>
    {!ok&&<small className="sd-desc">Type a reason of at least {REASON_MIN} characters to switch on the controls.</small>}
    {shown.length===0?<Empty text="No target matches."/>:<div className="dq-table-wrap"><table className="dq-table" data-engine-target-list><thead><tr>
      <th>Target</th><th>Group</th><th className="num">Priority</th><th>Schedule</th><th>State</th><th>Last run</th><th className="num">Runs 24 h</th><th className="num">Deferred 24 h</th><th className="num">Rows written 24 h</th><th/></tr></thead>
      <tbody>{shown.map(t=>{const lr=lastRun(t);return <tr key={t.target_code} data-engine-target={t.target_code}>
        <td><strong>{t.target_code}</strong>{t.note&&<small>{t.note}</small>}</td>
        <td>{t.group}</td>
        <td className="num">{t.priority}{t.protected&&<small> protected</small>}{t.first_in_mode&&<small> first in mode</small>}</td>
        <td><code>{t.schedule}</code></td>
        <td>{!t.enabled?<StatusChip value="off" tone="neutral" label="Off (owner)"/>:t.paused?<StatusChip value="paused" tone="warning" label="Paused"/>:<StatusChip value="on" tone="success" label={t.mode==='shadow'?'Shadow':'On'}/>}
          {t.run_requested_at&&<small data-engine-run-queued> Run now queued {fmtDateTime(t.run_requested_at)}</small>}</td>
        <td>{lr?<><StatusChip value={lr.status} label={lr.status}/><small>{fmtDateTime(lr.tick_at)} · {ms(lr.ms)}</small></>:'—'}{t.last_error&&t.last_status==='failed'&&<small className="fr-error">{t.last_error}</small>}</td>
        <td className="num">{fmtNumber(t.runs_24h)}{t.failed_24h>0&&<small> {fmtNumber(t.failed_24h)} failed</small>}</td>
        <td className="num">{fmtNumber(t.deferred_24h)}</td>
        <td className="num">{t.rows_written_24h==null?<small>not recorded</small>:fmtNumber(Number(t.rows_written_24h))}</td>
        <td style={{display:'flex',gap:6,flexWrap:'wrap',justifyContent:'flex-end'}}>
          <Button compact onClick={()=>go('run_now',t,'run queued')} disabled={!ok||!t.enabled||t.mode!=='live'||Boolean(t.run_requested_at)} data-engine-run-now><Play size={13}/>Run now</Button>
          {t.paused?<Button compact onClick={()=>go('resume',t,'resumed')} disabled={!ok} data-engine-resume><Play size={13}/>Resume</Button>
            :<Button compact onClick={()=>go('pause',t,'paused')} disabled={!ok} data-engine-pause><Pause size={13}/>Pause</Button>}
          <Button compact onClick={()=>go('priority_up',t,'priority raised')} disabled={!ok} aria-label={`Priority up: ${t.target_code}`} data-engine-priority-up><ArrowUp size={13}/></Button>
          <Button compact onClick={()=>go('priority_down',t,'priority lowered')} disabled={!ok} aria-label={`Priority down: ${t.target_code}`} data-engine-priority-down><ArrowDown size={13}/></Button>
          <Button compact onClick={()=>{if(window.confirm(`Restart ${t.target_code}? A run that has held it too long is stopped and its unfinished work rolled back.`))go('restart',t,'restart checked')}} disabled={!ok} data-engine-restart><RotateCcw size={13}/>Restart</Button>
        </td></tr>})}</tbody></table></div>}
  </Card>
}

function Universities({d,busy,act}){
  const[q,setQ]=useState(''),[reason,setReason]=useState('')
  const ps=d.providers||[]
  const shown=useMemo(()=>{const s=q.trim().toLowerCase();return s?ps.filter(p=>`${p.name} ${p.country||''}`.toLowerCase().includes(s)):ps},[q,ps])
  const ok=reason.trim().length>=REASON_MIN&&!busy
  const go=(action,p,done)=>act(action,{provider_id:p.provider_id,reason:reason.trim()},()=>`${p.name}: ${done}.`)
  const kickSummary=r=>{if(!r)return'';if(r.error)return`error: ${r.error}`;const x=r.d74||{};return Object.entries(x).map(([k,v])=>`${k.replace('_',' ')} ${v?.busy?'busy':`${fmtNumber(v?.jobs||0)} job(s), ${fmtNumber(v?.batches||0)} batch(es)`}`).join(' · ')+(r.gap?` · gaps closed ${fmtNumber(r.gap.closed||0)}, requeued ${fmtNumber(r.gap.requeued||0)}`:'')}
  return <Card id="engine.universities" title="Universities" icon={Zap} defaultOpen meta={<span>{fmtNumber(ps.length)} universities · reporting year {d.reporting_year}</span>}
    subtitle="The universities the D74 pickers take, with any other university held here. Kick runs, within a minute, a gap re-check for the university and the D74 intake, fee and English, closing-date and duration ticks focused on it (the engine-kick target). Pause holds the university out of the D74 pickers until Resume; what is already written stays."
    data-engine-universities>
    <div className="fc-actions">
      <input value={reason} onChange={e=>setReason(e.target.value)} placeholder={`Reason for the change (at least ${REASON_MIN} characters)`} aria-label="Reason for a university change" data-engine-provider-reason/>
      <input value={q} onChange={e=>setQ(e.target.value)} placeholder="Find a university" aria-label="Find a university"/>
    </div>
    {shown.length===0?<Empty text="No university matches."/>:<div className="dq-table-wrap"><table className="dq-table" data-engine-provider-list><thead><tr>
      <th>University</th><th>State</th><th>Last D74 batch</th><th>Last kick</th><th/></tr></thead>
      <tbody>{shown.map(p=><tr key={p.provider_id} data-engine-provider={p.provider_id}>
        <td><strong>{p.name}</strong><small>{p.country}{p.in_d74?'':' · not in the D74 pickers'}</small></td>
        <td>{p.paused?<StatusChip value="paused" tone="warning" label="Paused"/>:<StatusChip value="on" tone="success" label="On"/>}{p.kick_requested_at&&<small data-engine-kick-queued> Kick queued {fmtDateTime(p.kick_requested_at)}</small>}</td>
        <td>{p.last_batch_at?fmtDateTime(p.last_batch_at):'—'}</td>
        <td>{p.last_kick_finished_at?<><small>{fmtDateTime(p.last_kick_finished_at)}</small><small>{kickSummary(p.last_kick_result)}</small></>:'—'}</td>
        <td style={{display:'flex',gap:6,flexWrap:'wrap',justifyContent:'flex-end'}}>
          <Button compact onClick={()=>go('provider_kick',p,'kick queued for the next minute')} disabled={!ok||p.paused||Boolean(p.kick_requested_at)} data-engine-kick><Zap size={13}/>Kick</Button>
          {p.paused?<Button compact onClick={()=>go('provider_resume',p,'resumed')} disabled={!ok} data-engine-provider-resume><Play size={13}/>Resume</Button>
            :<Button compact onClick={()=>go('provider_pause',p,'paused in the D74 pickers')} disabled={!ok} data-engine-provider-pause><Pause size={13}/>Pause university</Button>}
        </td></tr>)}</tbody></table></div>}
  </Card>
}

function Recent({d}){
  const rs=d.recent||[]
  return <Card id="engine.recent" title="Recent engine changes" icon={RotateCcw} subtitle="Every change made here, and every kick the engine ran, newest first (the last 50)." data-engine-recent>
    {rs.length===0?<Empty text="No engine change yet."/>:<ul className="m-plain-list">{rs.map((c,i)=><li key={i}><small>{fmtDateTime(c.at)}</small> <strong>{c.action}</strong> {c.target}{c.reason?` · ${c.reason}`:''}</li>)}</ul>}
  </Card>
}
