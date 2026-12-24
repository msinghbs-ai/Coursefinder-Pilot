// CF-247 Course descriptions, the complete capability (Platform Admin 6 Nov 2026 09:44 §2, §5). No new dashboard: this is the reviewer help inside the
// existing Layer 4 › Inbox (the Course description / University description pill) and the operator view inside the existing Enrich fields screen.
// Everything here reads public.admin_course_description_queue (read only). A person still decides every description in the Inbox; nothing here admits,
// decides or changes a setting, and an AI reading waiting in Layer 4 is never counted as admitted or published.
import React,{useEffect,useState}from'react'
import'./layer4-inbox.css'
import{supabase}from'./lib/supabase'
import{hrefFor}from'./nav-map'
import{Button,Empty,Loading}from'./ui-kit'
import{fmtNumber}from'./lib/format.js'
import{plainError}from'./lib/errors'
import{CD_HOLD,cdHoldKey,cdChoices}from'./lib/cdesc-hold.js'
export{cdChoices}

export const cdQueue=async(action,args)=>{const{data,error}=await supabase.rpc('admin_course_description_queue',{p_action:action,p_args:args||{}});if(error)throw new Error(error.message);return data||{}}

// the limits the checks apply, as the server last said them (the card line states a reading's size against them)
let LIMITS=null
export const cdLimits=()=>LIMITS
export const setCdLimits=l=>{if(l&&typeof l==='object')LIMITS=l}

// Reason classes: one tap fills the reason with a tag the trust-policy sample report counts (identity, support, marketing, fragment, other).
export const CD_REJECT=[['[identity] ','Wrong course'],['[support] ','Not supported by the page'],['[marketing] ','Marketing wording'],['[fragment] ','Fragment or unfinished'],['[other] ','Other']]
export const CD_APPROVE=['Checked against the page']
export const isCourseDescription=d=>d?.field_code==='course_description_first_read'

export function ReasonChips({choice,onPick}){
  const list=choice==='reject'?CD_REJECT:choice==='approve'?CD_APPROVE.map(t=>['',t]):[]
  if(!list.length)return null
  return <div className="l4i-cd-chips" role="group" aria-label="Quick reasons" data-l4-cd-reasons>{list.map(([tag,t])=><button type="button" key={t} onClick={()=>onPick(`${tag}${t}`)}>{t}</button>)}</div>
}

// "2 sentences, 183 characters (limits 1 to 4 sentences, 80 to 700 characters)", the rewrite note and any change in the rules since it was proposed
// objective review-pack flags (C-DESC, 8 Nov 2026): they say what to look at first; none of them decides anything
const PACK_FLAG={same_words_elsewhere:'same words as another course',claim_word:'uses a claim word (the page quote has it)',marketing_word:'uses a marketing word (the page quote has it)',money_or_year:'names a price or a year'}
export function ChecksLine({d}){
  const c=d?.proposed?.checks,L=cdLimits(),re=d?.reask,now=d?.rules_now,pk=d?.pack
  if(!c&&!re&&!now&&!pk)return null
  return <p className="l4i-why" data-l4-cd-checks><small>
    {c&&<>Checks: {fmtNumber(c.sentences)} sentence{Number(c.sentences)===1?'':'s'}, {fmtNumber(c.chars)} characters{L?` (limits ${L.min_sentences} to ${L.max_sentences} sentences, ${L.min_chars} to ${L.max_chars} characters)`:''}. Every sentence is supported by its quote from the page.</>}
    {re&&<> The AI was asked once more because the first answer broke the {re.first?.rule==='sentence_count'?'sentence':'length'} limit ({fmtNumber(re.first?.sentences)} sentences, {fmtNumber(re.first?.chars)} characters); this is the rewrite{re.error?' (the re-ask failed, so this is the first answer)':''}.</>}
    {now&&now.ok===false&&<strong> Since it was proposed, it no longer passes: {String(now.rule||'').replace(/_/g,' ')}.</strong>}
    {pk&&<span data-l4-cd-flags> {(pk.flags||[]).length?<>Look at first: {(pk.flags||[]).map(f=>PACK_FLAG[f]||f).join('; ')}{Number(pk.same_words_on_other_courses)>0?` (${fmtNumber(pk.same_words_on_other_courses)} other)`:''}.</>:'No flag: nothing here asks for extra care, still check it against the page.'}{Number(pk.held_readings_this_decision_can_free)>0?` Deciding this lets up to ${fmtNumber(pk.held_readings_this_decision_can_free)} held readings of this university join the queue.`:''}</span>}
  </small></p>
}

// state for the Inbox: the summary of the pending course descriptions and the ready-first queue (the AER queue's pattern)
export function useCdQueue(on,pid){
  const[sum,setSum]=useState(null),[mode,setMode]=useState(''),[list,setList]=useState(null),[off,setOff]=useState(0),[err,setErr]=useState(''),[cap,setCap]=useState(null)
  const loadSum=()=>{if(!on){setSum(null);setCap(null);return}
    cdQueue('capacity').then(setCap).catch(()=>setCap(null));cdQueue('summary',{provider_id:pid||undefined,recheck:!!pid}).then(d=>{setCdLimits(d?.limits);setSum(d);setErr('')}).catch(e=>{setSum(null);setErr(plainError(e))})}
  const loadList=(o=off)=>{if(!on||!mode){setList(null);return}setList(null);(mode==='pack'?cdQueue('pack',{provider_id:pid||undefined,offset:o}):cdQueue('items',{provider_id:pid||undefined,offset:o,sample:mode==='sample'})).then(setList).catch(e=>{setList({items:[],total:0});setErr(plainError(e))})}
  useEffect(()=>{setMode('');setOff(0);loadSum()},[on,pid])
  useEffect(()=>{setOff(0);loadList(0)},[mode,on,pid])
  return{sum,cap,mode,setMode,list,off,setOff,loadSum,loadList,err}
}

export function CdPanel({q,showProvider}){
  const s=q.sum
  if(!s)return q.err?null:null
  const by=s.by_class||{},ready=Number(by.ready||0),fails=Number(by.fails_now||0),stale=Number(s.pending||0)-ready-fails
  if(!Number(s.pending)&&!Number(s.admitted_by_person)&&!Number(s.admitted_by_machine))return null
  return <div className="l4i-cd" data-l4-cd-summary>
    <p className="l4i-aer-sum"><small><strong>Course descriptions:</strong> {fmtNumber(s.pending)} waiting for a person · <strong>{fmtNumber(ready)} ready to decide</strong>{fails?` · ${fmtNumber(fails)} no longer pass the checks`:''}{stale>0?` · ${fmtNumber(stale)} stale (the course or its page changed)`:''}
      {s.provider_id?'':' (checks re-run for the oldest only)'} · admitted by a person {fmtNumber(s.admitted_by_person)}{Number(s.admitted_by_machine)>0?` · admitted by the machine rule ${fmtNumber(s.admitted_by_machine)}`:''} · published to the website {fmtNumber(s.published_to_the_website)}{Number(s.waiting_behind_provider_cap)?` · ${fmtNumber(s.waiting_behind_provider_cap)} more wait behind the first ten of their university`:''}. A reading waiting here is not admitted and not published.</small></p>
    {q.cap&&q.cap.pending!=null&&<p className="l4i-aer-sum" data-l4-cd-capacity><small><strong>Review capacity:</strong> about {fmtNumber(q.cap.minutes_an_item)} minute{Number(q.cap.minutes_an_item)===1?'':'s'} an item ({q.cap.pace_basis==='measured'?'measured':'Layer 4 default, not yet measured for descriptions'}) · {fmtNumber(q.cap.hours_to_clear_waiting)} reviewer hours for the {fmtNumber(q.cap.pending)} waiting{Number(q.cap.held_first_readings_behind_the_provider_cap)>0?`, ${fmtNumber(q.cap.hours_to_clear_waiting_and_held)} once the ${fmtNumber(q.cap.held_first_readings_behind_the_provider_cap)} held readings join`:''} · to clear within {fmtNumber(q.cap.target_days)} days: {fmtNumber(q.cap.items_a_day_needed_incl_arrivals)} decisions a day (about {fmtNumber(q.cap.reviewer_hours_a_day_needed)} hours), with {fmtNumber(q.cap.arriving_a_day)} arriving a day · decided in the last {fmtNumber(q.cap.window_days)} days: {fmtNumber(q.cap.decided_in_window)}{q.cap.back_pressure?.on?` · new readings ${q.cap.back_pressure.new_readings_paused?'paused':'run'} (limit ${fmtNumber(q.cap.back_pressure.global_max)})`:''}.</small></p>}
    {(ready>0||Number(s.pending)>0)&&<div className="l4i-view" role="group" aria-label="Order" data-l4-cd-order>
      <button type="button" className={q.mode==='ready'?'on':''} aria-pressed={q.mode==='ready'} onClick={()=>q.setMode(q.mode==='ready'?'':'ready')} data-l4-cd-ready>Ready to decide ({fmtNumber(ready)})</button>
      <button type="button" className={q.mode==='pack'?'on':''} aria-pressed={q.mode==='pack'} onClick={()=>q.setMode(q.mode==='pack'?'':'pack')} data-l4-cd-pack>Review pack (by university)</button>
      <button type="button" className={q.mode==='sample'?'on':''} aria-pressed={q.mode==='sample'} onClick={()=>q.setMode(q.mode==='sample'?'':'sample')} data-l4-cd-sample>Trust-policy sample</button>
      {q.mode&&<button type="button" onClick={()=>q.setMode('')} data-l4-cd-all>All waiting</button>}</div>}
  </div>
}

export function CdList({q,sum,render}){
  const l=q.list
  if(!l)return <Loading compact/>
  const items=l.items||[],step=Number(l.limit||25)
  return <div data-l4-cd-list>
    {items.length===0?<Empty text={q.mode==='sample'?'No description of the sample is waiting for a person.':'Nothing is ready to decide here.'}/>:items.map(render)}
    {(q.off>0||Number(l.total)>items.length)&&q.off>=0&&<div className="l4i-pager" data-l4-cd-pager>
      <Button compact disabled={q.off===0} onClick={()=>{const o=Math.max(0,q.off-step);q.setOff(o);q.loadList(o)}}>Previous</Button>
      <small>{fmtNumber(items.length?q.off+1:q.off)}–{fmtNumber(q.off+items.length)} of {fmtNumber(l.total)}{q.mode==='sample'?' in the sample':q.mode==='pack'?' in the pack':' ready'}{q.mode==='pack'?', university by university':', oldest first'}</small>
      <Button compact disabled={q.off+items.length>=Number(l.total)} onClick={()=>{const o=q.off+step;q.setOff(o);q.loadList(o)}}>Next</Button></div>}
  </div>
}

// CF-247 UI-Untether-Cleanup: the operator view of this lane (held reasons, claim words, sample) left with the retired field fill folds; the items
// themselves are decided here, in Layer 4 Review.

// ---- s664 (CF-247 S1-Courses, Platform Admin 18 Nov 2026): "Why this is held & recommended action" on a Layer 4 course description card ----------
// Every hold reason of the machine rule cdesc-machine-v2 in plain English, with what to do. The raw rule code is never shown; the facts behind it are
// (how the page was matched and how firmly, whether every quote is on the page, the sentence count against the limit).
const BASIS={cricos_code:'the course\'s own CRICOS code on the page',nzqa_code:'the course\'s own NZQA code on the page',exact_title:'the exact course title',degree_name:'the degree name only',title_level:'the title and level',field_award:'the field and award',adapter_title:'the reader\'s title'}
const FOUND={ai_match:'an AI match',cricos_code_on_page:'its CRICOS code on the page'}
export function CdWhy({d}){
  const m=d?.machine||null,b=d?.binding||null,lim=d?.limits||{},key=cdHoldKey(m?.reason_code,d),h=CD_HOLD[key]||CD_HOLD.other
  const n=Array.isArray(d?.proposed?.sentences)?d.proposed.sentences.length:null,max=Number(lim.max_sentences)||2
  const score=b&&b.score!=null?Number(b.score):null,ru=b&&b.runner_up!=null?Number(b.runner_up):null
  const quoteOk=key!=='quote_mismatch'
  return <div className="l4i-cd-why" role="note" data-l4-cd-why={key}>
    <p><strong>Why this is held: {h.title}.</strong> {h.why}</p>
    <ul className="l4i-plain">
      <li data-l4-cd-why-match>Page match: {b?<>found by {FOUND[b.basis]||String(b.basis||'no recorded method').replace(/_/g,' ')}{score!=null?`, score ${score.toFixed(2)}`:''}{ru!=null?` against ${ru.toFixed(2)} for the next page`:''}; proved by {BASIS[b.identity_basis]||'no recorded proof'}.</>:'no bound page recorded.'}</li>
      <li data-l4-cd-why-quotes>Quote check: {quoteOk?'every sentence is on the stored page in the words it quotes.':'at least one sentence is not supported by its quote.'}</li>
      {n!=null&&<li data-l4-cd-why-count>Sentence count: {n} of at most {max}{n>max?' (over the limit)':''}.</li>}
    </ul>
    <p><strong>Recommended action:</strong> {h.action}</p>
  </div>
}
