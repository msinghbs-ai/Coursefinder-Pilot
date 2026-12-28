// CF-247 v2.15.298 (Platform Admin, 20 Oct 2026 07:02: "anything that needs attention or intervention should come to Layer 4, define its
// return path"; 07:40 choices: by university, all stopped onboarding cases, courses not on the site at the bottom, websites down after 30
// days). Layer 4 › Inbox: everything that needs a person, grouped by university, from public.admin_layer4_inbox. Each item says why it is
// here and what each choice does next; choices that open another screen link to it. Design: admin repo docs/platform/LAYER4-INBOX-DESIGN.md.
// v2.15.300 (Platform Admin, 20 Oct 2026, "Old Layer 4 tabs now", "Counsellor reports tab"): the Review queue, AI could not decide, Websites to
// find and Coverage › Counsellor reports retired; their addresses open this Inbox on their kind (?kind=), a university opens with ?provider=,
// counsellor reports are closed here (Fixed, Not changed), and Decided lists the decisions taken here (who, when, choice, reason).
// CF-247 P1 (Platform Admin, 2 Nov 2026 10:28): a provider description item (kind provider_description) shows the proposed description, every
// sentence with its quote from the official page and the page itself; it is approved as read or rejected (never edited).
// CF-247 s802/s803 (Platform Admin 20 Nov 2026 05:52): that rule is replaced. University and Course description cards open Edit & Approve
// (src/DescriptionEditAdmit.jsx): Approve As-Is admits the machine text as read; Save Edit & Admit admits a person's text as human input,
// locked and listed in Data & Governance › Human Edits & Periodic Audit. Held universities (no machine text) are opened for writing here.
// CF-247 Workstream C (3 Nov 2026): a course description (field_code course_description_first_read, a provider's first ones) is shown and decided
// the same way, labelled Course description.
// CF-247 A1-A3 (Platform Admin, 30 Oct 2026 06:53): an AER item (kind aer_review) shows its source, stored copy, completeness and rows with their
// quotes (public.layer4_aer_review_read). The Platform Admin approves it, rejects it, or approves it except the ticked rows, with one reason;
// one item at a time, never in bulk. Curators read it here and keep correcting active rows in Catalogue › Entry requirements.
import React,{useEffect,useMemo,useRef,useState}from'react'
import{AlertTriangle,ArrowRight,ExternalLink,Inbox,RefreshCw,Search}from'lucide-react'
import{supabase}from'./lib/supabase'
import{hrefFor,roleName}from'./nav-map'
import{Button,Empty,Loading,Metric,StatusChip,fmtDate,fmtNumber}from'./ui-kit'
import'./layer4-inbox.css'
import{ReviewReadinessLine}from'./ui-v1/AerCoverageView'
import{GroupBar,GroupList,recordNavigation}from'./Layer4Groups' // CF-247 mandate 16:32 §7: the three choices
import{ItemLifecycle}from'./Layer4ItemLifecycle' // CF-247 decision 12:24: action lifecycle, times and acknowledgement on every card
import Layer4Journey from'./Layer4Journey' // CF-247 s1272 (DR-19): processing journey and diagnosis fold on every card
import{layer4DeepLinkCursor}from'./layer4-deep-link'
import AerCourseLinks from'./AerCourseLinks' // CF-247 F-AER.08 step 3: course links of a university's entry tables
import Layer4HoldReasons from'./Layer4HoldReasons' // CF-247 s831: why AER items are held, and the audit sample
import Layer4Grid from'./Layer4Grid' // CF-247 UI/UX audit Phase 5 (18 Nov 2026): the review grid, saved views and the quote/value drawer
import{CdList,CdPanel,CdWhy,ChecksLine,ReasonChips,cdChoices,isCourseDescription,useCdQueue}from'./CourseDescriptionPanel' // CF-247 course descriptions (6 Nov 2026): reconcile, ready first, the sample
import Layer4RuleGroups from'./Layer4RuleGroups'
import{settleFor}from'./Layer4SettleBox' // s892: Preview & Settle Batch on a By university rule group // CF-247 S1-UX s826: Waiting, grouped by rule (left panel; the cards and their action bars are unchanged)
import DescriptionEditAdmit,{CardHold,HeldUniversities}from'./DescriptionEditAdmit' // CF-247 s802/s803: Edit & Approve, held universities; s838: CardHold
import Layer4Focus,{AerRecoveryAction}from'./Layer4Focus' // CF-247 s837: the default view, Waiting grouped by rule (whole queue) and one focused card
import{defaultKind,holdLabelOf,orderChoices,plainHold,holdHintOf,lockable,rereadAction,statusWord,descPartOf,DESC_PART}from'./lib/l4-rules.js'
import Layer4DecisionBar,{AiBudgetLine,RejectReasonChips,useVerifiedCount}from'./Layer4DecisionBar' // s931 (Decision 279): Yes / No / Resubmit to Review with AI
import Layer4PrimaryFilters from'./Layer4PrimaryFilters' // s931: the primary filter row
import Layer4AdvancedFilters from'./Layer4AdvancedFilters' // s931: Advanced filters (N)
import ReportedIssues from'./ReportedIssues' // CF-247 s1285 (Reported data issues R3): one view of Admin, Portal and Zoho reports

const rpc=async(action,args)=>{const{data,error}=await supabase.rpc('admin_layer4_inbox',{p_action:action,p_args:args||{}});if(error)throw new Error(error.message);return data||{}}
// SS-016 role simulation (1 Nov 2026): the rank a choice needs, as public.admin_layer4_inbox decides it: its own rank, else rank 4
// (coalesce((v_c->>'rank')::int, 4)); a choice that opens another screen decides nothing here. A Curator was offered choices the server refuses.
const needs=c=>c.link?0:Number(c.rank||4)
const days=t=>t?Math.max(0,Math.floor((Date.now()-new Date(t).getTime())/86400000)):0
const linkFor=(link,it)=>link==='builder'?hrefFor('layer2','builder',{provider:it.provider_id}):link==='course'?hrefFor('courses','',{id:it.detail?.course_id||(it.detail?.entity==='course'?it.detail?.key:'')}):'#'
const aerRead=id=>supabase.rpc('layer4_aer_review_read',{p_review_item_id:id}).then(({data,error})=>{if(error)throw new Error(error.message);return data||{}})
// CF-247 RMIT settlement (12:16 §5, §8): the reviewer-ready AER queue and a university's AER summary (read only; stored classes)
const aerQueue=args=>supabase.rpc('admin_layer4_aer_queue',{p_args:args||{}}).then(({data,error})=>{if(error)throw new Error(error.message);return data})
// UR-04 (1 Nov 2026): items are read page by page from a stable position (kind order, created, kind, ref), not by offset, so a decision or a
// new arrival never hides or repeats an item; the position is kept for this browser tab so returning from a destination screen resumes it
const POS='l4i-pos'
const readPos=()=>{try{return JSON.parse(sessionStorage.getItem(POS)||'null')}catch{return null}}
const keyOf=it=>it?{after_o:it.o,after_at:it.created_at,after_kind:it.kind,after_ref:it.ref}:null
const urlOf=v=>typeof v==='string'?v:Array.isArray(v)?urlOf(v[0]):v&&typeof v==='object'?(v.url||v.course_url||''):''
// CF-247 Layer 4 Inbox performance (Platform Admin 4 Nov 2026 06:53 §1; admin 2026-11-04-layer4-inbox-paging-contract.md): page sizes come from
// the server (settings layer4.inbox_page_size, layer4.inbox_universities_page_size, layer4.inbox_detail_parallel); the sizes below are only used
// when the server does not send them. Expensive detail (an AER item's rows, a kind hook's detail) is read when its card comes on screen, at
// most a set number at once.
const pageOf=(sum,k,d)=>Number(sum?.paging?.[k])||d
let lazyMax=3,lazyRun=0;const lazyQ=[]
const lazyNext=()=>{while(lazyRun<lazyMax&&lazyQ.length){const[f,ok,no]=lazyQ.shift();lazyRun++;Promise.resolve().then(f).then(ok,no).finally(()=>{lazyRun--;lazyNext()})}}
const lazy=f=>new Promise((ok,no)=>{lazyQ.push([f,ok,no]);lazyNext()})
// the nearest scrolling ancestor is the observer's root, so the 400px margin applies inside the shell's own scroll area (a viewport root ignores it)
function scroller(el){for(let n=el.parentElement;n;n=n.parentElement){const o=getComputedStyle(n).overflowY;if(o==='auto'||o==='scroll')return n}return null}
function useOnScreen(ref){const[on,setOn]=useState(false)
  useEffect(()=>{if(on)return;const el=ref.current;if(!el||typeof IntersectionObserver==='undefined'){setOn(true);return}
    const o=new IntersectionObserver(es=>{if(es.some(e=>e.isIntersecting)){setOn(true);o.disconnect()}},{root:scroller(el),rootMargin:'400px 0px'});o.observe(el);return()=>o.disconnect()},[on])
  return on}
// AER decision 06:58 §2: the university and the kind pill chosen are kept for this browser tab (paging, refresh, decisions, coming back)
const SEL='l4i-sel'
const readSel=()=>{try{return JSON.parse(sessionStorage.getItem(SEL)||'null')}catch{return null}}

export default function Layer4Inbox({onError,routeParams}){
  const want=routeParams?.get?.('kind')||'',wantProvider=routeParams?.get?.('provider')||'',wantView=routeParams?.get?.('view')||'',wantRef=routeParams?.get?.('ref')||'',wantAt=routeParams?.get?.('review_at')||'' // v2.15.343: the Dashboard opens the Inbox by kind (?view=kind)
  const[grp,setGrp]=useState(''),[gtick,setGtick]=useState(0)
  const[sum,setSum]=useState(null),[view,setView]=useState(wantProvider?'university':want&&wantView!=='focus'?'kind':['kind','grid','decided','university','focus'].includes(wantView)?wantView:'focus') /* v2.16.39: ?view=grid and ?view=decided open those views (Evidence links here); s837: the default is focus (Waiting, grouped by rule) */,[kind,setKind]=useState(want),q='' /* s1090: the one University box is on the primary row; the second list search is gone */
  const[unis,setUnis]=useState(null),[offset,setOffset]=useState(0),[pick,setPick]=useState(null),[items,setItems]=useState(null),[note,setNote]=useState('')
  const[cur,setCur]=useState(null),[stack,setStack]=useState([]),restored=useRef(readPos()),hold=useRef(true)
  const linkedPosition=useRef('')
  const sel0=useRef(!want&&!wantProvider&&(!wantView||wantView==='university')?readSel():null) // s837: also when By university is named
  const[uk,setUk]=useState(sel0.current?.uk||'') // a university's kind pill: that university's waiting items of that kind only
  const posKey=`${view}|${kind}|${pick?.provider_id||''}|${uk}`
  const kinds=sum?.kinds||{},order=useMemo(()=>Object.entries(kinds).sort((a,b)=>a[1].order-b[1].order).map(([k])=>k),[sum])
  const UPAGE=pageOf(sum,'universities',50),IPAGE=pageOf(sum,'items',200)
  if(sum?.paging?.detail_parallel)lazyMax=Number(sum.paging.detail_parallel)||lazyMax
  const loadSum=()=>rpc('summary').then(setSum).catch(e=>onError?.(e.message))
  const loadUnis=(o=offset)=>{if(!sum)return;setUnis(null);rpc('universities',{kind,q,limit:UPAGE,offset:o}).then(d=>{setUnis(d);if(view==='university'&&!(d.items||[]).length)setItems({items:[],total:0});if(view==='university'&&!pick&&d.items?.[0]){const s=sel0.current;sel0.current=null
    setPick(wantProvider?(d.items.find(u=>u.provider_id===wantProvider)||{provider_id:wantProvider,name:'University'}):s?.pick?.provider_id?s.pick:d.items[0])}}).catch(e=>onError?.(e.message))}
  const loadItems=(c=cur)=>{if(view==='group'||view==='grid'||view==='focus'){setItems(null);return}if(view==='decided'){setItems(null);rpc('decided',{limit:100}).then(setItems).catch(e=>onError?.(e.message));return}if(view==='kind'&&!kind){setItems(null);return}if(view==='university'&&!pick){setItems(null);return}if(!sum)return;setItems(null)
    rpc('items',{...(view==='kind'?{kind}:{provider_id:pick.provider_id,...((uk||kind)?{kind:uk||kind}:{})}),limit:IPAGE,...(c||{})}).then(setItems).catch(e=>{setItems({items:[],total:0,error:e.message});onError?.(e.message)})}  // s1090: a failed read ends in a message, never an endless Loading
  const choose=(u,k)=>{setPick(u);setUk(k||'');setNote('')}
  useEffect(()=>{loadSum()},[])
  // UR-09 (1 Nov 2026): an address that names another kind or university on this screen opens it, without a reload
  const asked=useRef({want,wantProvider})
  useEffect(()=>{const was=asked.current;asked.current={want,wantProvider};if(was.want===want&&was.wantProvider===wantProvider)return
    // SS-016 acceptance (1 Nov 2026 21:20): Back to an address of the same kind left the university list on screen; the view follows the address too
    if(wantProvider&&(wantProvider!==pick?.provider_id||view!=='university'||want!==kind)){setView('university');setPick({provider_id:wantProvider,name:'University'});setKind(want);setUk('');setNote('')}
    else if(want&&!wantProvider&&(want!==kind||view!=='kind')){setView('kind');setKind(want);setNote('')}},[want,wantProvider])
  const first=useRef(true)
  useEffect(()=>{if(!sum)return;setOffset(0);if(first.current)first.current=false;else{setPick(null);setUk('')};loadUnis(0)},[kind,q,!sum])
  useEffect(()=>{if(view!=='university'||!pick)return;try{sessionStorage.setItem(SEL,JSON.stringify({pick:{provider_id:pick.provider_id,name:pick.name,country:pick.country},uk}))}catch{}},[pick?.provider_id,uk,view])
  useEffect(()=>{if(!sum)return;let c=null,s=[];const r=restored.current
    const linkKey=`${wantProvider}|${want}|${wantRef}|${wantAt}`
    const direct=wantRef&&wantAt&&want&&kind===want&&view==='university'&&pick?.provider_id===wantProvider&&linkedPosition.current!==linkKey?layer4DeepLinkCursor(sum.kinds,want,wantRef,wantAt):null
    if(direct){c=direct;linkedPosition.current=linkKey;restored.current=null}
    else if(r&&r.key===posKey){c=r.cur||null;s=r.stack||[]}else if(r&&!(view==='university'&&!pick))restored.current=null  // kept while the same list is shown
    hold.current=true
    setCur(c);setStack(s);loadItems(c)},[pick?.provider_id,view,kind,uk,!sum,wantRef,wantAt])
  // the position is saved only from the render after it was set, never from the render that is still restoring it
  useEffect(()=>{if(hold.current){hold.current=false;return}if(view==='university'&&!pick)return;try{sessionStorage.setItem(POS,JSON.stringify({key:posKey,cur,stack}))}catch{}},[posKey,cur,stack])
  // Provider description Run & Validate links to the existing decision, without creating another approval path.
  useEffect(()=>{if(!wantRef||!items?.items)return;const item=items.items.find(x=>String(x.ref)===wantRef);if(!item)return
    const frame=requestAnimationFrame(()=>goToCard(wantRef));return()=>cancelAnimationFrame(frame)},[wantRef,items])
  const page=c=>{setCur(c);loadItems(c)}
  const next=()=>{restored.current=null;const l=items?.items||[];if(!l.length)return;setStack([...stack,cur]);page(keyOf(l[l.length-1]))}
  const prev=()=>{restored.current=null;const s=[...stack];const c=s.length?s.pop():null;setStack(s);page(c)}
  // CF-247 RMIT settlement (Platform Admin 4 Nov 2026 12:16 §5, §8): a university's AER position from stored classes (public.admin_layer4_aer_queue),
  // and its review-ready AER items first, decided one at a time through the Inbox's own decide action
  const[aerSum,setAerSum]=useState(null),[readyFirst,setReadyFirst]=useState(true),[ready,setReady]=useState(null),[readyOff,setReadyOff]=useState(0)
  const aerPid=view==='university'&&pick&&(uk==='aer_review'||Number(pick.by_kind?.aer_review)>0)?pick.provider_id:null
  const loadAer=()=>{if(!aerPid){setAerSum(null);return}aerQueue({summary_provider_id:aerPid}).then(d=>setAerSum(d&&typeof d==='object'&&!Array.isArray(d)&&d.pending!=null?d:null)).catch(()=>setAerSum(null))}
  useEffect(()=>{loadAer()},[aerPid])
  const showReady=uk==='aer_review'&&readyFirst&&Number(aerSum?.review_ready)>0
  const loadReady=(o=readyOff)=>{if(!showReady)return;setReady(null);aerQueue({provider_id:aerPid,offset:o}).then(d=>setReady(Array.isArray(d?.items)?d:{items:[]})).catch(e=>onError?.(e.message))}
  useEffect(()=>{setReadyOff(0);if(showReady)loadReady(0)},[showReady,aerPid])
  // CF-247 course descriptions (Platform Admin 6 Nov 2026 §2): the pending course descriptions reconciled, ready ones first and the trust-policy sample,
  // decided one at a time through this Inbox's own decide action (read only here; a person admits every description)
  const cdOn=(view==='university'&&!!pick&&uk==='provider_description')||(view==='kind'&&kind==='provider_description')
  const cdq=useCdQueue(cdOn,view==='university'&&pick&&uk==='provider_description'?pick.provider_id:null),showCd=cdOn&&!!cdq.mode
  const decided=r=>{setNote(outcomeText(r));loadSum();loadItems(cur);loadAer();if(cdOn){cdq.loadSum();if(cdq.mode)cdq.loadList()}if(showReady)loadReady();if(view==='university')rpc('universities',{kind,q,limit:UPAGE,offset}).then(setUnis).catch(()=>{})}
  // s837: the focused view opens on a queue (descriptions first when any wait)
  useEffect(()=>{if(view==='focus'&&sum&&!kind){const k=defaultKind(sum.by_kind,sum.kinds);if(k)setKind(k)}},[view,!sum])
  const[others,setOthers]=useState(false)
  // s931 (Decision 279): the primary row's state (Module / Field part, University, Destination and Source country, Decision bucket) and the focus view's live total
  const[part,setPart]=useState(''),[uni,setUni]=useState(null),[dest,setDest]=useState(''),[src,setSrc]=useState(''),[bucket,setBucket]=useState('all'),[ftotal,setFtotal]=useState(null),[split,setSplit]=useState(null)
  const loadSplit=()=>{if(!(Number(sum?.by_kind?.provider_description?.n)>0)){setSplit(null);return}rpc('rule_groups',{kind:'provider_description'}).then(d=>{let c=0,u=0;for(const g of d.groups||[]){if(descPartOf(g)==='course')c+=Number(g.n)||0;else u+=Number(g.n)||0}setSplit({course:c,university:u})}).catch(()=>setSplit(null))}
  useEffect(()=>{loadSplit()},[sum])
  // s932 (live check 21 Nov 2026 14:10): with no part chosen, the description queue is named by what it holds (only course descriptions: Course description)
  const effPart=kind==='provider_description'&&!part&&split?(Number(split.course)>0&&!Number(split.university)?'course':Number(split.university)>0&&!Number(split.course)?'university':''):part
  if(!sum)return <Loading label="Reading what needs a person…"/>
  const bk=sum.by_kind||{},focus=view==='focus',showOthers=others||!focus
  // s1090: one University filter follows the whole screen: the summary tiles read the chosen university's own counts (its by_kind), the hold reasons and the items follow it too
  const scope=view==='university'?pick:uni,scoped=!!scope?.provider_id&&scope.by_kind&&typeof scope.by_kind==='object'
  const scopedN=scoped?(kind?Number(scope.by_kind[kind])||0:Object.values(scope.by_kind).reduce((a,b)=>a+(Number(b)||0),0)):0
  const nothingText=kind?`No university has a waiting ${(kinds[kind]?.label||kind).toLowerCase()} item.`:'Nothing waits for a person.'
  return <div className="l4i" data-l4-inbox>
    <section className="l4i-tiles">
      {scoped?<><Metric label={`Waiting at ${scope.name}`} value={fmtNumber(scopedN)} detail={kind?(kinds[kind]?.label||kind):'every queue'} icon={Inbox}/>
        <Metric label="Oldest waiting" value={scope.oldest?`${fmtNumber(days(scope.oldest))} d`:'—'} tone={scope.oldest&&days(scope.oldest)>Number(sum.target_days)?'warning':'success'} detail={`Target ${fmtNumber(sum.target_days)} days`} icon={AlertTriangle}/></>
      :<><Metric label="Waiting for a person" value={fmtNumber(sum.total)} detail={`${fmtNumber(sum.universities)} universities`} icon={Inbox}/>
      <Metric label={`Older than ${sum.target_days} days`} value={fmtNumber(sum.late)} tone={Number(sum.late)?'warning':'success'} detail="Oldest first within each university" icon={AlertTriangle}/></>}
    </section>
    {/* SS-020 step 4 (Decision 269, 3 Nov 2026): review readiness header line, moved from Coverage › Attributes */}
    <ReviewReadinessLine/>
    <ReportedIssues rank={sum.rank}/>
    {!focus&&<GroupBar active={view==='group'?grp:''} onPick={g=>{setGrp(g);setView('group');setNote('')}} refresh={gtick} total={sum.total}/>}
    {/* s931 (Decision 279, §4.1 and §5.1): the primary row and Advanced filters (N) replace the kind toolbar and the view row, in place */}
    <Layer4PrimaryFilters kinds={kinds} order={order} kind={kind} part={effPart} split={split} total={sum.total} showAll={!focus}
      countOf={k=>focus&&k===kind&&ftotal!=null&&!effPart?ftotal:Number(bk[k]?.n)||0}
      onKind={(k,pt)=>{setKind(k);setPart(pt||'');if(k!=='aer_review')setSrc('');setNote('')}}
      provider={view==='university'?(pick?{provider_id:pick.provider_id,name:pick.name}:null):uni} onProvider={u=>{if(view==='university'){if(u)choose(u,'');else setPick(null)}else setUni(u)}}
      country={dest} onCountry={setDest} source={src} onSource={setSrc}
      bucket={bucket} onBucket={b=>{setBucket(b);if(b==='info'){setGrp('D');setView('group')}else if(view==='group'){setView('focus')}setNote('')}}/>
    <div className="l4i-bar">
      <Layer4AdvancedFilters open={others} onToggle={()=>setOthers(v=>!v)} view={view} onView={v=>{setView(v);if(v==='group'&&!grp)setGrp('C');setNote('')}}
        aerOrder={view==='university'&&uk==='aer_review'&&Number(aerSum?.review_ready)>0} readyFirst={readyFirst} onReadyFirst={setReadyFirst} readyCount={fmtNumber(Number(aerSum?.review_ready)||0)}
        onClear={k=>{if(k==='view'||k==='all'){setView('focus');setBucket(b=>b==='info'?'all':b)}if(k==='aer'||k==='all')setReadyFirst(true)}}/>
      <Button compact onClick={()=>{loadSum();loadUnis(offset);loadItems(cur)}}><RefreshCw size={14}/>Refresh</Button>
    </div>
    {note&&<p className="l4i-note" role="status">{note}</p>}
    {kind==='aer_review'&&(view==='university'||view==='kind'||focus)&&<Layer4HoldReasons kinds={kinds} targetDays={sum.target_days} providerId={scope?.provider_id||''} country={dest} rank={sum.rank} onError={onError} onDecided={r=>{setNote(outcomeText(r));loadSum()}} renderItem={(it,done)=><Item it={it} k={kinds[it.kind]||{label:it.kind,choices:[]}} showProvider rank={sum.rank} onDone={done} onError={onError} onRefresh={loadSum}/>}/>}
    {focus?<Layer4Focus kinds={kinds} kind={kind} part={effPart} providerId={uni?.provider_id||''} country={dest} sourceCountry={kind==='aer_review'?src:''} bucket={bucket} onTotal={setFtotal} rank={sum.rank} onError={onError} onOtherView={v=>{setView(v);setNote('')}} onDecided={r=>{if(!r?.batch)setNote(outcomeText(r));else setNote(`Batch: ${r.admitted} admitted${r.failed?`, ${r.failed} not admitted`:''}.`);loadSum();loadSplit()}}
      renderItem={(it,done,hold,hkey)=><Item key={`${it.kind}:${it.ref}`} it={it} k={kinds[it.kind]||{label:it.kind,choices:[]}} showProvider rank={sum.rank} holdLabel={hold} holdKey={hkey} onDone={done} onError={onError} onRefresh={loadSum}/>}/>:
    view==='grid'?<Layer4Grid kinds={kinds} targetDays={sum.target_days} providerId={uni?.provider_id||''} sourceCountry={src} rank={sum.rank} onError={onError} onDecided={r=>{setNote(outcomeText(r));loadSum()}} renderItem={(it,done)=><Item it={it} k={kinds[it.kind]||{label:it.kind,choices:[]}} showProvider rank={sum.rank} onDone={done} onError={onError} onRefresh={loadSum}/>}/>:
    view==='group'?<GroupList group={grp} refresh={gtick} renderItem={it=><Item it={it} k={kinds[it.kind]||{label:it.kind,choices:[]}} showProvider rank={sum.rank} onDone={r=>{decided(r);setGtick(x=>x+1)}} onError={onError} onRefresh={()=>{loadSum();setGtick(x=>x+1)}}/>}/>:
    view==='decided'?<Decided items={items} kinds={kinds}/>:view==='kind'&&!kind?<Empty text="Choose a kind above to see its items across every university."/>:
    <div className={view==='university'?'l4i-split':''}>
      {view==='university'&&<aside className="l4i-unis" aria-label="Universities">
        {!unis?<Loading compact/>:(unis.items||[]).length===0?<Empty text={nothingText}/>:<>
          {/* AER decision 06:58 §2: the name shows every kind; a kind pill shows only that university's waiting items of that kind */}
          <ul>{unis.items.map(u=>{const on=pick?.provider_id===u.provider_id;return <li key={u.provider_id||'platform'} className={on?'on':''} data-l4-uni={u.name}>
            <button type="button" className={`l4i-uni-name${on&&!uk?' on':''}`} onClick={()=>choose(u,'')} data-l4-uni-name={u.name}>
              <strong>{u.name}</strong><small>{u.country||''}{u.courses!=null?` · ${fmtNumber(u.courses)} courses`:''}</small>
              {u.late&&<span className="l4i-late">{days(u.oldest)} d</span>}</button>
            <span className="l4i-uni-kinds">{Object.entries(u.by_kind||{}).sort((a,b)=>(kinds[a[0]]?.order||99)-(kinds[b[0]]?.order||99)).map(([k,n])=><button type="button" key={k} className={on&&uk===k?'on':''} onClick={()=>choose(u,k)} data-l4-pill={k} aria-pressed={on&&uk===k} aria-label={`${kinds[k]?.label||k}: ${n} waiting at ${u.name}`}>{kinds[k]?.label||k} {fmtNumber(n)}</button>)}</span></li>})}</ul>
          {Number(unis.total)>UPAGE&&<div className="l4i-pager"><Button compact disabled={offset===0} onClick={()=>{const o=Math.max(0,offset-UPAGE);setOffset(o);loadUnis(o)}}>Previous</Button><small>{offset+1}–{Math.min(offset+UPAGE,unis.total)} of {fmtNumber(unis.total)}</small><Button compact disabled={offset+UPAGE>=unis.total} onClick={()=>{const o=offset+UPAGE;setOffset(o);loadUnis(o)}}>Next</Button></div>}
        </>}
      </aside>}
      <section className="l4i-items" aria-label="Items">
        {view==='university'&&pick&&<header className="l4i-items-head"><h3>{pick.name}</h3>
          {/* AER decision 06:58 §2: the exact number of waiting review items shown (never the university's course count or an AER read's row count) */}
          <small data-l4-pending>{pick.country?`${pick.country} · `:''}{items&&view==='university'?`${fmtNumber(Number(items.total)||0)} waiting ${uk?(kinds[uk]?.label||uk):'review items'}${uk==='aer_review'?' (each read lists its own requirement rows)':''}`:'…'}</small>
          {uk&&<Button compact onClick={()=>choose(pick,'')} data-l4-all-kinds>All kinds</Button>}
          {aerSum&&<p className="l4i-aer-sum" data-l4-aer-summary><small>Entry requirements (AER): {fmtNumber(aerSum.pending)} pending · <strong>{fmtNumber(aerSum.review_ready)} ready to decide</strong> · {fmtNumber(aerSum.technically_held)} technically held · {fmtNumber(aerSum.human_input_required)} need evidence or input{Number(aerSum.stale)?` · ${fmtNumber(aerSum.stale)} stale`:''} · {fmtNumber(aerSum.human_input_open)} human input open · admitted: {fmtNumber(aerSum.admitted_courses)} course{Number(aerSum.admitted_courses)===1?'':'s'}{Number(aerSum.admitted_matrix_rows)?`, ${fmtNumber(aerSum.admitted_matrix_rows)} matrix rows`:''} · {fmtNumber(aerSum.unresolved)} unresolved</small>
            {uk!=='aer_review'&&Number(pick.by_kind?.aer_review)>0&&<> <button type="button" className="l4i-linkish" onClick={()=>choose(pick,'aer_review')} data-l4-aer-summary-open>Show the AER items</button></>}</p>}
          {cdOn&&<CdPanel q={cdq}/>}</header>}
        {view==='kind'&&cdOn&&<CdPanel q={cdq}/>}
        {view==='kind'&&kind==='provider_description'&&<HeldUniversities rank={sum.rank} onOpened={()=>{setNote('Opened for writing: the university waits in this list as a University description card with no machine text; write it in Edit & Approve.');loadSum();loadItems(cur)}}/>}
        {showCd?<CdList q={cdq} render={it=><Item key={`${it.kind}:${it.ref}`} it={it} k={kinds[it.kind]||{label:it.kind,choices:[]}} showProvider={!cdq.sum?.provider_id} rank={sum.rank} onDone={decided} onError={onError} onRefresh={()=>{loadSum();cdq.loadSum();cdq.loadList()}}/>}/>:
        showReady?<div data-l4-aer-ready>{!ready?<Loading compact/>:(ready.items||[]).length===0?<Empty text="Nothing is ready to decide here."/>:
          ready.items.map(it=><Item key={`${it.kind}:${it.ref}`} it={it} k={kinds[it.kind]||{label:it.kind,choices:[]}} showProvider={false} rank={sum.rank} onDone={decided} onError={onError} onRefresh={()=>{loadSum();loadReady(readyOff)}}/>)}
          {ready&&Number(aerSum?.review_ready)>(ready.items||[]).length&&<div className="l4i-pager" data-l4-ready-pager><Button compact disabled={readyOff===0} onClick={()=>{const o=Math.max(0,readyOff-Number(ready.limit||25));setReadyOff(o);loadReady(o)}}>Previous</Button>
            <small>{fmtNumber(readyOff+1)}–{fmtNumber(readyOff+(ready.items||[]).length)} of {fmtNumber(aerSum.review_ready)} ready, oldest first</small>
            <Button compact disabled={readyOff+(ready.items||[]).length>=Number(aerSum.review_ready)} onClick={()=>{const o=readyOff+Number(ready.limit||25);setReadyOff(o);loadReady(o)}}>Next</Button></div>}</div>:
        view==='university'&&!pick?(!unis?<Loading compact/>:<Empty text={(unis.items||[]).length===0?nothingText:'Choose a university on the left to see its items.'}/>):
        !items?<Loading compact/>:items.error?<p className="l4i-err" role="alert" data-l4-items-error>{items.error}</p>:(items.items||[]).length===0?<Empty text="Nothing left here."/>:
          <Layer4RuleGroups items={items.items} renderSettle={pv=>settleFor(pv,kinds,r=>{setNote(`Batch: ${r.admitted} settled${r.failed?`, ${r.failed} not settled`:''}.`);loadSum();loadUnis(offset);loadItems(cur)})} render={it=><Item key={`${it.kind}:${it.ref}`} it={it} k={kinds[it.kind]||{label:it.kind,choices:[]}} showProvider={view==='kind'} rank={sum.rank} onDone={decided} onError={onError} onRefresh={()=>{loadSum();loadItems(cur)}}/>}/>}
        {!showReady&&!showCd&&items&&view!=='decided'&&(cur||items.more===true||Number(items.total)>(items.items||[]).length)&&(()=>{const b=Number(items.before||0),n=(items.items||[]).length,t=Number(items.total||0)
          return <div className="l4i-pager" data-l4-pager><Button compact disabled={!cur} onClick={prev} data-l4-prev>Previous</Button>
            <small data-l4-range>{n?`${fmtNumber(b+1)}–${fmtNumber(b+n)}`:'0'} of {fmtNumber(t)}, oldest first</small>
            <Button compact disabled={items.more===undefined?b+n>=t:!items.more} onClick={next} data-l4-next>Next</Button></div>})()}
      </section>
    </div>}
  </div>
}

function Item({it,k,showProvider,rank,onDone,onError,onRefresh,holdLabel='',holdKey=''}){
  const[open,setOpen]=useState(null),[reason,setReason]=useState(''),[value,setValue]=useState(''),[busy,setBusy]=useState(false),[err,setErr]=useState(''),[lock,setLock]=useState(false),[aiUsed,setAiUsed]=useState(false)
  const d=it.detail||{}
  const[ack,setAck]=useState(null),[rev,setRev]=useState(0) // CF-247 decision 12:24 §4: the server's acknowledgement of the last decision here
  // hotfix D1 (24 Oct 2026): a course-link row that holds a fee (identity re-verification quarantine, fee floor) has no new page to use;
  // "Enter another address" binds a person's page (https:// on the provider's own site), which is read again and re-admits the fee
  const fee=isFeeItem(it)
  // SS-016 (1 Nov 2026): a fee check (provider_current_tuition_validation) shows the proposed fee and is admitted or not; an address is refused
  const feeCheck=isFeeCheck(it)
  const aerItem=it.kind==='aer_review',[aer,setAer]=useState(null),box=useRef(null),seen=useOnScreen(box)
  useEffect(()=>{if(aerItem&&seen)lazy(()=>aerRead(it.ref)).then(setAer).catch(e=>setAer({error:e.message}))},[it.ref,seen])
  // a kind hook's detail (a registered kind, or recovery on a built-in kind): read when the card is on screen; its actions say which of the
  // hook's choices this person may take on this item
  const hooked=k.detail===true&&!!(k.hook||k.extension),[hd,setHd]=useState(null),[follow,setFollow]=useState('')
  useEffect(()=>{if(hooked&&seen)lazy(()=>rpc('detail',{items:[{kind:it.kind,ref:it.ref}]})).then(d=>setHd(d.items?.[0]?.hook_detail||{})).catch(e=>setHd({error:e.message}))},[it.ref,seen,rev])
  const allowed=hd&&!hd.error&&Array.isArray(hd.actions)?Object.fromEntries(hd.actions.map(a=>[a.key,a.allowed===true])):null
  const hookOk=c=>!c.hook||!hooked||(!!hd&&!hd.error&&(!allowed||allowed[c.key]===true))
  const aerWaiting=(aer?.rows||[]).filter(r=>r.status==='proposed')
  // E13 (Platform Admin 2 Nov 2026 05:18): a course entry read the completeness gate holds cannot be approved; when the only problem is rows
  // about another programme, Approve except is allowed once every one of them is ticked (the server checks the same)
  const gate=aer?.kind==='course_entry_first_read'?aer.completeness_gate:null,held=gate?.complete===false
  // D-R3 (Platform Admin 2 Nov 2026 23:24): a matrix run the whole-read gate holds cannot be approved; Approve except opens only when every problem
  // is a waiting row that can be left out (except_fixable). The course gate also holds dropped minimums no row covers (never released by leaving rows out)
  // and rows that are not requirements or are domestic routes stored for everyone (released by leaving them out). The server checks the same.
  const mgate=aer&&aer.kind!=='course_entry_first_read'&&aer.status==='pending'?aer.completeness_gate:null,mheld=mgate?.complete===false
  const otherIds=(gate?.other_programme||[]).map(o=>o.id),exceptOnly=held&&!(Number(gate.rows_cut)>0)&&!(gate.shared_page||[]).length&&!(gate.drops_uncovered||[]).length
  const flagIds=[...(gate?.not_requirement||[]),...(gate?.audience||[]),...(mgate?.flagged||[])].map(o=>o.id).filter(Boolean)
  const exceptOpen=exceptOnly||(mheld&&mgate.except_fixable===true)
  const gated=c=>(held||mheld)&&(c.key==='approve'||(c.key==='approve_except'&&!exceptOpen))
  const choices=(k.choices||[]).filter(c=>!(fee&&c.key==='use')).filter(c=>!(feeCheck&&c.key==='enter')).filter(c=>!((fee||feeCheck)&&c.key==='refuse')).map(c=>feeCheck&&FEE_CHECK[c.key]?{...c,...FEE_CHECK[c.key]}:c)
    .map(c=>it.kind==='provider_description'&&c.key==='reject'?{...c,returns:'Rejects this proposal; another read requires eligible evidence and existing retry/approval rules.'}:c).filter(hookOk)
  const cdChoiceList=it.kind==='provider_description'?cdChoices(choices.filter(c=>c.key!=='edit_approve'),isCourseDescription(d)):choices // s664: the course description card's four decisions
  // s802/s803: Edit & Approve opens the editor (its two buttons decide); a held university opened for writing has no machine text, so it opens there
  const editKind=it.kind==='provider_description'&&choices.some(c=>c.key==='edit_approve'),noText=it.kind==='provider_description'&&!String(d.proposed?.description||'').trim()
  const[editing,setEditing]=useState(noText||editKind) // s821: a description card opens with its one action bar
  const choose=c=>{setErr('');if(c.link){recordNavigation(it.kind,it.ref,c.key);window.location.hash=linkFor(c.link,it).replace(/^#/,'');return}setOpen(c);setLock(false);setReason(c.reason||'');setValue(c.input==='url'&&it.kind==='course_link'&&!fee?urlOf(d.proposed):c.input==='url'&&it.kind==='conjoint_first_run'?(d.proposed?.parent_url||''):(c.input==='courses'||c.input==='rows')?'[]':'')}
  // hotfix 26 Oct 2026: a university's first run (no page published / conjoint rule) shows its sample; "has a page" ticks courses from it
  const firstRun=it.kind==='no_page_first_run'||it.kind==='conjoint_first_run'
  const sample=Array.isArray(d.proposed?.sample)?d.proposed.sample:[]
  const ticked=(()=>{try{return JSON.parse(value||'[]')}catch{return[]}})()
  const tick=id=>setValue(JSON.stringify(ticked.includes(id)?ticked.filter(x=>x!==id):[...ticked,id]))
  // a kind hook may answer ok false with what it still needs: shown as the next step, the choice stays open
  // s931: Resubmit of an AER card calls its existing re-read from the stored copy ($0); a lockable Yes sends the person's lock choice (D4)
  const go=async()=>{setBusy(true);setErr('');try{if(open.aerReread){const r=await rpc('aer_det_reread',{refs:[it.ref],reason});if(!(Number(r?.superseded)>0))throw new Error('Not done: the item changed since it was read');setOpen(null);onDone?.({kind:it.kind,ref:it.ref,outcome:'queued',headline:'Resubmitted: the deterministic reader reads the stored copy again ($0); it comes back here for Yes or No'});return}
    const r=await rpc('decide',{kind:it.kind,ref:it.ref,choice:open.key,reason,value,...(lockable(it.kind,open.key)?{set_manual_lock:lock}:{})});setAck(r?.ack||null);setRev(v=>v+1);if(r&&r.ok===false){setFollow(r.request||'More is needed before this can go ahead.');return}setFollow('');setOpen(null);onDone?.(r)}catch(e){setErr(e.message)}finally{setBusy(false)}}
  // s931 fix 1 (Platform Admin 21 Nov 2026 12:28): Approve all verified for provider shows and fills the provider's own verified count (the count decide checks)
  const cdCourse=it.kind==='provider_description'&&isCourseDescription(d),verified=useVerifiedCount(it.ref,cdCourse&&seen)
  useEffect(()=>{if(open?.key==='approve_provider'&&verified&&!verified.error){setValue(String(Number(verified.eligible)||0));if(!reason)setReason(`All verified for provider (${Number(verified.eligible)||0})`)}},[open?.key,verified])
  const cdChoiceShown=cdChoiceList.map(c=>c.key==='approve_provider'&&verified&&!verified.error?{...c,label:`Approve all verified for provider (${fmtNumber(Number(verified.eligible)||0)})`,disabledWhy:Number(verified.eligible)?'':'No waiting description of this provider passes the quote check yet'}:c)
  const ra=aerItem?rereadAction(it):null,aerResubmit=ra&&ra.key==='aer_det_reread'?{key:'aer_det_reread',label:ra.label,returns:ra.why,rank:6,aerReread:true}:null
  const hint=holdHintOf(holdKey||(cdCourse&&d?.machine?.reason_code?`cd:${d.machine.reason_code}`:''))
  const fieldLine=cdCourse?'Course description':it.kind==='provider_description'?'University description':aerItem?(aer?.kind==='course_entry_first_read'?'Course entry requirements':'University-wide entry table'):d.field_code?String(d.field_code).replace(/_/g,' '):k.label
  const hide=c=>noText||(editKind&&editing&&(c.key==='approve'||c.key==='reject'))
  const editBtn=editKind&&!editing?<button type="button" disabled={rank<4} title={rank<4?`Needs ${roleName(4)} (rank 4) or above`:'Edit the text before admitting it, or approve it as read'} onClick={()=>{setOpen(null);setEditing(true)}} data-l4-choice="edit_approve">Edit &amp; Approve</button>:null
  const which=open?(open.aerReread?'resubmit':['reject','refuse','no_page','closed','not_scholarship','report_not_changed','archive','archive_course','reject_evidence'].includes(open.key)?'no':['reread','release','rebuild','retry','search_again'].includes(open.key)?'resubmit':'other'):''
  // s1075: a hook's long detail sections sit behind one compact Technical detail toggle; the summary stays open on the card
  const hookSection=list=>list.map((x,n)=><details key={x.key||n} data-l4-section={x.key} open={x.key==='summary'||undefined}><summary>{x.title||String(x.key||'').replace(/_/g,' ')}</summary>
        {x.body&&typeof x.body==='object'?(Array.isArray(x.body)?<HookValue v={x.body}/>:<dl className="l4i-dl">{Object.entries(x.body).map(([a,b])=><React.Fragment key={a}><dt>{a.replace(/_/g,' ')}</dt><dd><HookValue v={b} label={a}/></dd></React.Fragment>)}</dl>):<p className="l4i-why"><small>{String(x.body??'')}</small></p>}</details>)
  return <article ref={box} className={`l4i-item${it.late?' late':''}`} data-l4-item={it.kind} data-l4-ref={it.ref}>
    {/* Z1 entity (§5.2): module, provider, subject, code, created date and age; the field in plain words. The reference is under Technical detail. */}
    <header data-l4-zone="entity"><StatusChip value={it.kind} tone={it.late?'warning':'info'} label={cdCourse?DESC_PART.course:it.kind==='provider_description'?DESC_PART.university:k.label}/>{showProvider&&it.provider&&<strong className="l4i-prov">{it.provider}</strong>}{it.subject&&<span className="l4i-subj">{it.subject}</span>}{d.course_code&&<span className="l4i-code" title={d.code_label==="Course code"?"Course code":"CRICOS code"} data-l4-code>{d.code_label||"CRICOS"} {d.course_code}</span>}<small>{fmtDate(it.created_at)} · {days(it.created_at)} days</small></header>
    <p className="l4z-field" data-l4-field><small>Field: {fieldLine}</small></p>
    {/* Z4 why (§5.2): the plain hold reason and its hint */}
    {!(editKind&&editing)&&<CardHold it={it} label={holdLabelOf(it,holdLabel)}/>}
    <details className="l4z-hint" data-l4-hint><summary aria-label={`Hint: ${hint.title}`}>(i) Hint</summary><p><strong>{hint.title}.</strong> What it means: {hint.means}{hint.example?` Example: ${hint.example}`:''} {hint.yes} {hint.no}</p></details>
    {it.reread&&!aerResubmit&&<AerRecoveryAction it={it} rank={rank} onDone={r=>onDone?.(r)} onError={onError}/>}{/* s870: never a dead-end card; s931: a rereadable card's re-read is its Resubmit */}
    {/* Z2 values (§5.2): the proposed value beside what is live, or the kind's own rows */}
    <div className="l4z-values" data-l4-zone="values">
    {(fee||feeCheck)&&<dl className="l4i-dl" data-l4-fee><dt>{fee?'Fee held back':'Proposed fee'}</dt><dd data-l4-fee-proposed>{feeText(d.proposed)}</dd>{feeText(d.before)!=='—'&&<><dt>Fee we hold</dt><dd data-l4-fee-held>{feeText(d.before)}</dd></>}</dl>}
    {it.kind==='course_link'&&!fee&&!feeCheck&&(urlOf(d.before)||urlOf(d.proposed))&&<dl className="l4i-dl"><dt>Page we hold</dt><dd data-l4-held><PageLink u={urlOf(d.before)} title={it.subject}/></dd><dt>New page</dt><dd data-l4-new><PageLink u={urlOf(d.proposed)} title={it.subject}/></dd></dl>}
    {fee&&<p className="l4i-why" data-l4-fee-item><small>A held fee: enter the course's own page (https://, on the university's website) and it is read again, or keep the page we hold.</small></p>}
    {it.kind==='counsellor_report'&&<dl className="l4i-dl" data-l4-report>{d.issue&&<><dt>Issue</dt><dd>{String(d.issue).replace(/_/g,' ')}</dd></>}{d.field&&<><dt>Field</dt><dd>{d.field}</dd></>}{d.suggested_value&&<><dt>Suggested</dt><dd>{d.suggested_value}</dd></>}{d.source_url&&<><dt>Source</dt><dd><a href={d.source_url} target="_blank" rel="noreferrer">{d.source_url} <ExternalLink size={11}/></a></dd></>}{d.reporter&&<><dt>Reported by</dt><dd>{[d.reporter.name,d.reporter.email].filter(Boolean).join(' · ')}</dd></>}</dl>}
    {firstRun&&<div className="l4i-dl" data-l4-first-run>
      <p><small>{it.kind==='no_page_first_run'?`${d.before?.courses_proposed??sample.length} course(s) found no page after the AI page match. Check the sample against the university's website.`:`${d.before?.conjoint_courses_without_page??sample.length} conjoint or double degree(s) without a page of their own.`}</small></p>
      {it.kind==='conjoint_first_run'&&d.proposed?.parent_url&&<p><small>Conjoint page found: <PageLink u={d.proposed.parent_url}/></small></p>}
      {sample.length>0&&<ul className="l4i-sample" data-l4-sample>{sample.map(x=><li key={x.course_id}>{open?.input==='courses'?<label><input type="checkbox" checked={ticked.includes(x.course_id)} onChange={()=>tick(x.course_id)} data-l4-sample-tick={x.course_code||x.code||x.course_id}/> {x.title}{x.code?` (${x.code})`:''} has its own page</label>:<>{x.title}{x.code?` (${x.code})`:''}</>}</li>)}</ul>}
    </div>}
    {aerItem&&<AerRows aer={aer} rank={rank} ticking={open?.input==='rows'} ticked={ticked} tick={tick}/>}
    {hooked&&(!hd?<Loading compact/>:hd.error?<p className="l4i-err" role="alert">{hd.error}</p>:Array.isArray(hd.sections)&&hd.sections.length>0&&<div className="l4i-hook" data-l4-hook-detail>
      {hookSection(hd.sections.filter(x=>x.key==='summary'))}
      {hd.sections.some(x=>x.key!=='summary')&&<details className="l4z-fold l4z-tech l4i-more" data-l4-fold="more-detail"><summary>Technical detail ({hd.sections.filter(x=>x.key!=='summary').length} more section{hd.sections.filter(x=>x.key!=='summary').length===1?'':'s'})</summary>{hookSection(hd.sections.filter(x=>x.key!=='summary'))}</details>}</div>)}
    {it.kind==='provider_description'&&<div className="l4z-desc" data-l4-description>{/* CF-247 P1 (Platform Admin 2 Nov 2026 10:28): the proposed description, each sentence with the page's own words */}
      <dl className="l4i-dl l4z-pair"><dt>Proposed value</dt><dd data-l4-description-text><strong>{d.proposed?.description}</strong></dd><dt>Live value now</dt><dd data-l4-live>{d.before?.description||'— none held'}</dd></dl>
      <ol className="l4i-sample">{(Array.isArray(d.proposed?.sentences)?d.proposed.sentences:[]).map((x,i)=><li key={i}>{x.text}<details className="l4i-quote" data-l4-quote><summary>Page quote</summary><small><q>{x.quote}</q></small></details></li>)}</ol>
    </div>}
    {it.kind==='provider_description'&&isCourseDescription(d)&&<CdWhy d={d}/>}
    {it.kind==='provider_description'&&isCourseDescription(d)&&<ChecksLine d={d}/>}
    {it.kind==='provider_departure'&&d.note&&<p className="l4i-why" data-l4-departure><small>{d.note}</small></p>}
    {it.kind==='held_scholarship'&&<dl className="l4i-dl">{d.url&&<><dt>Page</dt><dd><a href={d.url} target="_blank" rel="noreferrer">{d.url} <ExternalLink size={11}/></a></dd></>}{it.suggestion&&<><dt>AI re-check</dt><dd>{it.suggestion}</dd></>}{(d.audience_quote||d.value_quote)&&<><dt>Page quotes</dt><dd><details className="l4i-quote" data-l4-quote><summary>Who and value quotes</summary>{d.audience_quote&&<p><b>Who:</b> <q>{d.audience_quote}</q></p>}{d.value_quote&&<p><b>Value:</b> <q>{d.value_quote}</q></p>}</details></dd></>}</dl>}
    </div>
    {/* Z3 source (§5.2): the official address, the stored copy and its date */}
    {(d.evidence_id||d.course_id||d.proposed?.source_url)&&!aerItem&&<p className="l4i-evid" data-l4-zone="source" data-l4-evidence><small>
      {d.proposed?.source_url&&it.kind==='provider_description'?<>Official source <a href={d.proposed.source_url} target="_blank" rel="noreferrer">{d.proposed.source_url} <ExternalLink size={11}/></a> · </>:null}
      {d.evidence_id?<><a href={hrefFor('evidence','',{evidence_id:d.evidence_id})} data-l4-evidence-link>Stored copy</a>{d.captured_at?` saved ${fmtDate(d.captured_at)}`:''}{d.newer_copy?<em className="l4i-match warn" data-l4-newer> a newer copy of this page exists</em>:''}{d.source_url?<> · <a href={d.source_url} target="_blank" rel="noreferrer">source <ExternalLink size={11}/></a></>:null}</>:'No stored copy is linked to this item'}
      {d.course_id&&<> · <a href={hrefFor('courses','',{id:d.course_id})} data-l4-open-record>Open the course record</a></>}</small></p>}
    {editKind&&editing&&<DescriptionEditAdmit it={it} d={d} isCourse={isCourseDescription(d)} rank={rank} holdLabel={holdLabel} onDone={r=>{setEditing(false);setRev(v=>v+1);onDone?.(r)}} onCancel={()=>setEditing(false)} reject={(()=>{const c=cdChoiceList.find(x=>x.key==='reject');if(!c||noText)return null;const low=rank<needs(c);return <button type="button" className={`l4i-reject${open?.key===c.key?' on':''}`} disabled={low} title={low?`Needs ${roleName(needs(c))} (rank ${needs(c)}) or above`:c.returns} onClick={()=>choose(c)} data-l4-choice="reject">{c.label}</button>})()}/>}
    {/* Z5 decide (§4.2, §5.3): Yes (Approve), No (Reject), Resubmit to Review with AI and More options; each the queue's own server choice */}
    <Layer4DecisionBar kind={it.kind} choices={orderChoices(cdChoiceShown)} rank={rank} open={open} needs={needs} gated={c=>gated(c)||(c.key==='approve_provider'&&!!c.disabledWhy)} onChoose={choose} extraResubmit={aerResubmit} before={editBtn} hidden={hide}/>
    {(()=>{const by={};for(const c of [...choices,...(aerResubmit?[aerResubmit]:[])])if(rank<needs(c))(by[needs(c)]||=[]).push(c.label)
      return Object.keys(by).length?<p className="l4i-why" data-l4-handoff><small>{Object.entries(by).map(([n,l])=>`${l.join(', ')}: ${roleName(n)} (rank ${n}) or above decides; ask a ${roleName(n)}.`).join(' ')}</small></p>:null})()}
    {open&&<div className="l4i-confirm" data-l4-confirm-for={which}>
      <p className="l4i-next"><strong>What happens next:</strong> {open.returns}</p>
      {which==='resubmit'&&<p className="l4i-next" data-l4-resubmit-note><small>Queued for another read. It comes back here for Yes or No; nothing it returns is admitted on its own.</small></p>}
      {which==='resubmit'&&!open.aerReread&&<AiBudgetLine onState={s=>setAiUsed(!!s?.used)}/>}
      {which==='resubmit'&&open.aerReread&&<p className="l4i-next" data-l4-ai-budget="none"><small>No AI and no Firecrawl: the deterministic reader reads the stored copy ($0).</small></p>}
      {open.input==='url'&&<input value={value} onChange={e=>setValue(e.target.value)} placeholder="https://…" aria-label="Web address"/>}
      {open.input==='provider'&&<input value={value} onChange={e=>setValue(e.target.value)} placeholder="Successor: its exact name, or its CRICOS or NZQA code" aria-label="Successor provider"/>}
      {open.input==='count'&&<input value={value} onChange={e=>setValue(e.target.value.replace(/[^0-9]/g,''))} inputMode="numeric" placeholder="The provider's verified count" aria-label="Confirm the count" data-l4-cd-count/>}
      {open.key==='approve_provider'&&verified&&!verified.error&&<p className="l4i-next" data-l4-verified><small>{fmtNumber(Number(verified.eligible)||0)} waiting course description{Number(verified.eligible)===1?'':'s'} of {verified.provider||'this provider'} pass the quote check on the course's own page; all of them are admitted as read.</small></p>}
      {open.input==='text'&&<textarea value={value} onChange={e=>setValue(e.target.value)} rows={3} placeholder="What is missing or correct" aria-label="Details" data-l4-text/>}
      {open.input==='scholarship'&&<input value={value} onChange={e=>setValue(e.target.value)} placeholder="The published scholarship's id (same university)" aria-label="Published scholarship" data-l4-duplicate-of/>}
      {open.input==='rows'&&exceptOpen&&flagIds.length>0&&<p className="l4i-next" data-l4-aer-flag-needed>{flagIds.every(id=>ticked.includes(id))?'Every row that cannot be admitted as read is ticked.':`Tick the ${flagIds.length===1?'row':`${flagIds.length} rows`} marked "cannot be admitted as read" to leave ${flagIds.length===1?'it':'them'} out.`}</p>}
      {open.input==='rows'&&exceptOnly&&otherIds.length>0&&<p className="l4i-next" data-l4-aer-other-needed>{otherIds.every(id=>ticked.includes(id))?'Every row about another programme is ticked.':`Tick the ${otherIds.length===1?'row':`${otherIds.length} rows`} about another programme to leave ${otherIds.length===1?'it':'them'} out.`}</p>}
      {open.input==='rows'&&<p className="l4i-next" data-l4-aer-except-count>{ticked.length===0?'Tick the rows to leave out.':ticked.length>=aerWaiting.length?'Every row is ticked: use Reject the read instead.':`Leaving out ${ticked.length} of ${aerWaiting.length} rows; the other ${aerWaiting.length-ticked.length} become active once the checks pass.`}</p>}
      {which==='no'&&<RejectReasonChips onPick={setReason}/>}
      {isCourseDescription(d)&&<ReasonChips choice={open.key} onPick={setReason}/>}
      {lockable(it.kind,open.key)&&<label className="l4d-lock" data-l4-lock><input type="checkbox" checked={lock} onChange={e=>setLock(e.target.checked)}/> Lock this value (no automation overwrites it)</label>}
      <input value={reason} onChange={e=>setReason(e.target.value)} placeholder="Why (kept with the decision)" aria-label="Reason"/>
      <Button compact variant="primary" disabled={busy||reason.trim().length<(aerItem?5:4)||(which==='resubmit'&&aiUsed&&!open.aerReread)||(open.input==='rows'&&(ticked.length===0||ticked.length>=aerWaiting.length||(exceptOnly&&!otherIds.every(id=>ticked.includes(id)))||(exceptOpen&&!flagIds.every(id=>ticked.includes(id)))))||(open.input==='url'&&!urlOk(value,fee))||(open.input==='provider'&&value.trim().length<3)||(open.input==='courses'&&ticked.length===0)} onClick={go} data-l4-confirm>{busy?'Saving…':['url','text','provider','scholarship'].includes(open.input)?'Save Edit & Admit':open.label}</Button>{/* s873: an entered value is saved and admitted through the same decision */}
      <Button compact onClick={()=>{setOpen(null);setFollow('')}}>Cancel</Button>
      {follow&&<p className="l4i-next" role="status" data-l4-request>{follow}</p>}
      {err&&<p className="l4i-err" role="alert">{err}</p>}
    </div>}
    {/* Z6 folds (§5.2), closed: progress and history, evidence and course links, technical detail */}
    <ItemLifecycle kind={it.kind} refId={it.ref} ack={ack} seen={seen} onSettled={()=>{setRev(v=>v+1);onRefresh?.()}}/>
    {/* CF-247 s1272 (DR-19): where processing stopped, why, and what can be done: the card's own decisions are the authorised actions */}
    <Layer4Journey kind={it.kind} refId={it.ref} actions={orderChoices(cdChoiceShown).map(c=>({label:c.label,need:needs(c),allowed:rank>=needs(c)&&!gated(c)}))}/>
    {aerItem&&aer&&!aer.error&&aer.provider_id&&(aer.rows||[]).some(r=>r.course)&&<details className="l4z-fold" data-l4-fold="evidence"><summary>Evidence and course links</summary><AerCourseLinks providerId={aer.provider_id} rank={rank} onDecided={()=>lazy(()=>aerRead(it.ref)).then(setAer).catch(()=>{})}/></details>}
    <details className="l4z-fold l4z-tech" data-l4-fold="technical"><summary>Technical detail</summary><p className="l4i-why"><small><span data-l4-refshow title={it.ref}>Ref {String(it.ref).slice(0,8)}</span>{holdKey?<> · rule <code data-l4-rule-key>{holdKey}</code></>:null}{it.why?<> · {it.why}</>:null}</small></p></details>
  </article>
}

// CF-247 RMIT settlement (Platform Admin 4 Nov 2026 12:16 §7): a hook's detail values read as text, never raw JSON. A recovery case
// ({count, first}) reads as a sentence with an expandable list of the related items, each linked to its card when that card is on this page.
const goToCard=ref=>{const el=typeof document!=='undefined'?document.querySelector(`[data-l4-ref="${ref}"]`):null;if(el){el.scrollIntoView({behavior:'smooth',block:'start'});return true}return false}
const plain=v=>v===null||v===undefined||v===''?'—':typeof v==='boolean'?(v?'yes':'no'):String(v)
function Related({items}){const[gone,setGone]=useState('')
  return <ul className="l4i-related" data-l4-related>{items.map((r,n)=>{const ref=r.ref||r.id||r.item_id,name=r.subject||r.title||r.name||(ref?`Ref ${String(ref).slice(0,8)}`:plain(r))
    return <li key={ref||n}>{ref?<button type="button" className="l4i-linkish" onClick={()=>{if(!goToCard(ref))setGone(ref)}} data-l4-related-ref={ref}>{name}</button>:name}
      {gone===ref&&<small> · on another page of this list (Ref {String(ref).slice(0,8)})</small>}</li>})}</ul>}
export function HookValue({v,label}){
  if(v===null||v===undefined||typeof v!=='object')return <>{plain(v)}</>
  if(Array.isArray(v)){if(!v.length)return <>none</>
    if(v.every(x=>x===null||typeof x!=='object'))return <ul className="l4i-plain">{v.map((x,n)=><li key={n}>{plain(x)}</li>)}</ul>
    if(v.some(x=>x&&(x.ref||x.item_id)))return <details className="l4i-case-list"><summary>{v.length} related item{v.length===1?'':'s'}</summary><Related items={v}/></details>
    return <ul className="l4i-plain" data-l4-value-list>{v.map((x,n)=><li key={n}>{x&&typeof x==='object'?<>{[x.kind&&String(x.kind).replace(/_/g,' '),x.country,x.level,x.qualification,x.audience,x.min_grade,x.min_score!=null?`${x.min_score}${x.basis?` (${x.basis})`:''}`:null,x.owner,x.scope].filter(Boolean).join(' · ')||Object.entries(x).filter(([k])=>k!=='quote'&&k!=='id').map(([k,y])=>`${k.replace(/_/g,' ')}: ${plain(y&&typeof y==='object'?'…':y)}`).join(' · ')}{x.quote&&<> <q>{x.quote}</q></>}</>:plain(x)}</li>)}</ul>}
  if('count' in v&&'first' in v){const n=Number(v.count)||0,first=Array.isArray(v.first)?v.first:[]
    return <div data-l4-case><span>{n===0?'No other waiting read':`${n} other waiting read${n===1?'':'s'}`}{label?'':''}</span>
      {first.length>0&&<details className="l4i-case-list"><summary>Show {first.length===n?'them':`the first ${first.length}`}</summary><Related items={first}/></details>}</div>}
  if(v.ref||v.item_id)return <Related items={[v]}/>
  return <dl className="l4i-dl l4i-dl-nested">{Object.entries(v).map(([a,b])=><React.Fragment key={a}><dt>{a.replace(/_/g,' ')}</dt><dd><HookValue v={b} label={a}/></dd></React.Fragment>)}</dl>}

// CF-247 A1: the rows of an AER item, each with its quote; ticked rows are left out by "Approve except…" (Platform Admin, A3)
const ROW_STATUS={proposed:statusWord('proposed'),active:statusWord('active'),inactive:'Withdrawn',superseded:statusWord('superseded'),unverified:'Quarantined'} // s931 §5.6: Waiting for your decision · Live · Replaced by a newer read
export const isExcluded=r=>r?.status==='inactive'&&/^excluded by /.test(r?.status_reason||'')
function AerRows({aer,rank,ticking,ticked,tick}){
  if(!aer)return <Loading compact/>
  if(aer.error)return <p className="l4i-err" role="alert">{aer.error}</p>
  const L=aer.lineage||{},c=L.completeness||{},rows=aer.rows||[],course=aer.kind==='course_entry_first_read'
  const gate=aer.status==='pending'?aer.completeness_gate:null,other=Object.fromEntries((gate?.other_programme||[]).map(o=>[o.id,o.names]))
  const flag=Object.fromEntries([...(gate?.not_requirement||[]).map(o=>[o.id,'not an entry requirement']),...(gate?.audience||[]).map(o=>[o.id,`a domestic route stored for ${o.audience}`]),...(gate?.flagged||[]).map(o=>[o.id,o.why])])
  const sup=aer.supersedes,rule=course?'E13':'D-R3'
  return <div className="l4i-aer" data-l4-aer>
    <dl className="l4i-dl" data-l4-aer-lineage>
      <dt>Source</dt><dd>{L.source_url?<a href={L.source_url} target="_blank" rel="noreferrer">{L.source_url} <ExternalLink size={11}/></a>:'—'}</dd>
      <dt>Stored copy</dt><dd>{aer.evidence_id?<a href={hrefFor('evidence','',{evidence_id:aer.evidence_id})} data-l4-aer-evidence>Open the stored copy</a>:'—'}{(L.content_hash||(L.row_content_hashes||[])[0])&&<small> · {String(L.content_hash||L.row_content_hashes[0]).slice(0,12)}</small>}</dd>
      {!course&&<><dt>Read</dt><dd data-l4-aer-read>{L.run_id?String(L.run_id).slice(0,8):'—'}{c.status?` · completeness ${c.status}${c.matched!=null?` (${c.matched} matched)`:''}`:''}{L.rows_dropped!=null?` · ${L.rows_dropped} not kept`:''}</dd></>}
    </dl>
    {gate&&gate.complete===false&&<p className="l4i-why" data-l4-aer-e13-counts><small>{/* AER decision 06:58 §3: waiting rows and dropped requirements, counted apart */}
      {fmtNumber(rows.filter(r=>r.status==='proposed').length)} waiting row{rows.filter(r=>r.status==='proposed').length===1?'':'s'} · {fmtNumber((gate.drops_uncovered||[]).length+Number(gate.rows_cut||0))} dropped requirement{(gate.drops_uncovered||[]).length+Number(gate.rows_cut||0)===1?'':'s'}{aer.evidence_id?<> · <a href={hrefFor('evidence','',{evidence_id:aer.evidence_id})}>stored copy</a></>:null}</small></p>}
    {gate&&(gate.complete===false?<div className="l4i-why" role="note" data-l4-aer-gate="held"><strong>Held: this read is incomplete, so it cannot be approved ({rule})</strong>
      <ul>{(gate.reasons||[]).map((w,n)=><li key={n}>{w.charAt(0).toUpperCase()+w.slice(1)}.</li>)}</ul></div>
      /* s2230 (release 385 §4): a pass that left printed rows out names them, never a bare pass */
      :(gate.gaps||[]).length?<div className="l4i-why" role="note" data-l4-aer-gate="complete-with-gaps"><strong>Passed, with {fmtNumber((gate.dropped_lost||[]).length)} printed row{(gate.dropped_lost||[]).length===1?'':'s'} not taken{(gate.countries_missing||[]).length?` and ${fmtNumber((gate.countries_missing||[]).length)} countr${(gate.countries_missing||[]).length===1?'y':'ies'} with no row`:''} ({rule})</strong>
        <ul>{gate.gaps.map((w,n)=><li key={n}>{String(w).charAt(0).toUpperCase()+String(w).slice(1)}.</li>)}</ul>
        <small>These are named gaps: they are recorded with the decision and stay unwritten. The rows that pass every rule can be approved.</small></div>
      :<p className="l4i-why" data-l4-aer-gate="complete"><small>{course?'Read whole: no requirement was cut and no row is about another programme.':gate.no_table?'Read whole: no row was read and none was dropped. Open the stored copy to confirm the page publishes no table.':'Read whole: every published row is accounted for.'}</small></p>)}
    {sup&&<div className="l4i-why" role="note" data-l4-aer-supersedes={sup.review_item_id}><strong>Replaces an earlier read (D-R2), Ref {String(sup.review_item_id).slice(0,8)}</strong>
      <small> · {(sup.added||[]).length} added · {(sup.removed||[]).length} removed · {sup.unchanged??0} unchanged{sup.reason?` · ${sup.reason}`:''}</small>
      <ul>{(sup.added||[]).map((r,n)=><li key={`a${n}`} data-l4-aer-diff="added">Added: {r.kind&&String(r.kind).replace(/_/g,' ')}{r.score!=null?` · ${r.score} (${r.basis||'no basis'})`:''} <q>{r.quote}</q></li>)}
        {(sup.removed||[]).map((r,n)=><li key={`r${n}`} data-l4-aer-diff="removed">Removed: {r.kind&&String(r.kind).replace(/_/g,' ')}{r.score!=null?` · ${r.score} (${r.basis||'no basis'})`:''} <q>{r.quote}</q></li>)}</ul></div>}
    {aer.superseded_by&&<p className="l4i-why" data-l4-aer-superseded-by><small>Replaced by a corrected read (D-R2), Ref {String(aer.superseded_by.review_item_id).slice(0,8)}.</small></p>}
    {rank<6&&<p className="l4i-why" data-l4-aer-pa-only><small>AER items are admitted or rejected by the Platform Admin (decision A3). Curators correct active rows in Catalogue › Entry requirements.</small></p>}
    <ul className="l4i-sample l4i-aer-rows" data-l4-aer-rows>{rows.map(r=>{const label=course?[r.kind&&String(r.kind).replace(/_/g,' '),r.description].filter(Boolean).join(': '):[r.course,r.country,r.level,r.qualification].filter(Boolean).join(' · ')
      const min=[r.min_grade,r.scale&&r.scale!=='none'?r.scale:null,r.score!=null?`${r.score} (${r.basis||'no basis'})`:null,r.band?`band ${r.band}`:null].filter(Boolean).join(' · ')
      const body=<><strong>{label||'—'}</strong>{min&&<small> · {min}</small>}<span className="l4i-aer-status" data-l4-aer-status={isExcluded(r)?'excluded':r.status}>{isExcluded(r)?'Excluded in Layer 4':ROW_STATUS[r.status]||r.status}</span>{other[r.id]&&<span className="l4i-aer-status" data-l4-aer-other={r.id}>About another programme: {other[r.id]}</span>}{flag[r.id]&&<span className="l4i-aer-status" data-l4-aer-flag={r.id}>Cannot be admitted as read: {flag[r.id]}</span>}{r.quote&&<details className="l4i-quote" data-l4-quote><summary>Page quote</summary><q>{r.quote}</q></details>}</>
      return <li key={r.id} data-l4-aer-row={r.id} title={r.status_reason||undefined}>{ticking&&r.status==='proposed'?<label><input type="checkbox" checked={ticked.includes(r.id)} onChange={()=>tick(r.id)} data-l4-aer-tick={r.id} aria-label={`Leave out ${label}`}/> {body}</label>:body}</li>})}</ul>
    {aer.decision&&<p className="l4i-why" data-l4-aer-decision><small>Decided: {aer.decision.action==='edit_and_approve'?'approved except':aer.decision.action} · {aer.decision.reason}{Array.isArray(aer.decision.exclude_row_ids)?` · ${aer.decision.exclude_row_ids.length} row(s) left out`:''}</small></p>}
  </div>
}

// UR-06 (1 Nov 2026): the decision reply says what actually happened at the destination, with the audit event, not only the choice's text
const OUTCOME={admitted:'Admitted',applied:'Applied',reconciled:'Closed without admitting a value',downstream:'Queued: the result follows later',deferred:'Deferred: asked again later',pending_check:'Saved, but the destination does not show it yet: check before going on'}
export const outcomeText=r=>{const o=r?.outcome||{},rows=o.rows||{}
  if(!o.class)return`Done. ${r?.returns||''}`
  const parts=[`Done. ${OUTCOME[o.class]||o.class}`]
  const rc=['active','excluded','superseded','proposed','inactive'].filter(k=>rows[k]).map(k=>`${rows[k]} ${k==='proposed'?'waiting':k}`)
  if(rc.length)parts.push(`rows ${rc.join(', ')}`)
  if(o.fee)parts.push(`fee ${feeText(o.fee)}`)
  if(o.value)parts.push(o.verified?`now the course's link: ${o.value}`:`not yet the course's link: ${o.value}`)
  if(o.decision_id)parts.push(`decision ${String(o.decision_id).slice(0,8)}`)
  if(r?.event_id)parts.push(`audit #${r.event_id}`)
  return parts.join(' · ')}
export const isFeeCheck=it=>it?.kind==='course_link'&&it?.detail?.field_code==='provider_current_tuition_validation'
const FEE_CHECK={use:{label:'Admit this fee',returns:'The proposed fee becomes the course\'s international tuition fee (a person\'s decision, recorded with the stored copy)'},
  keep:{label:'Do not admit this fee',returns:'Closed; the proposed fee is not admitted and the course keeps what it holds'}}
const BASIS={annual:'a year',indicative_annual:'a year (indicative)',per_year_explicit:'a year',first_year:'first year'}  // s1967
// the fee as the reader proposed it: amount, currency, basis, fee year and audience; a missing year is said, never guessed
export const feeText=v=>{if(!v||typeof v!=='object'||v.amount==null||v.amount==='')return'—'
  const cur=v.currency_code||v.currency||'',amt=Number(v.amount)
  return[`${cur} ${Number.isFinite(amt)?fmtNumber(amt,{decimals:Number.isInteger(amt)?0:2}):v.amount}`.trim(),BASIS[v.basis]||(v.basis?String(v.basis).replace(/_/g,' '):'basis not stated'),
    v.fee_year?`fee year ${v.fee_year}`:'no fee year printed',v.audience||null].filter(Boolean).join(' · ')}
export const isFeeItem=it=>it?.kind==='course_link'&&it?.detail?.field_code==='provider_current_tuition'
export const urlOk=(v,httpsOnly)=>(httpsOnly?/^https:\/\/[^\s/]+\.\S+/:/^https?:\/\/\S+\.\S+/).test(String(v||'').trim())

// v2.15.299 (Platform Admin, 20 Oct 2026 09:41: "the course name is align to course url, there should be no confusion"): each address says
// whether its last part is the course's own name, or the course name with more words (a major or specialisation)
const slug=t=>String(t||'').toLowerCase().replace(/&/g,' and ').replace(/\([^)]*\)/g,m=>' '+m.slice(1,-1)+' ').replace(/[^a-z0-9]+/g,'-').replace(/^-+|-+$/g,'')
function nameMatch(u,title){if(!u||!title)return null;const last=String(u).replace(/[?#].*$/,'').replace(/\/+$/,'').split('/').pop().toLowerCase(),t=slug(title);if(!t)return null;if(last===t)return'name';if(last.startsWith(t+'-'))return'major';return null}
function PageLink({u,title}){if(!u)return'none';const m=nameMatch(u,title);return <><a href={u} target="_blank" rel="noreferrer">{u} <ExternalLink size={11}/></a>{m==='name'&&<em className="l4i-match ok" data-l4-match="name">matches the course name</em>}{m==='major'&&<em className="l4i-match warn" data-l4-match="major">a major or specialisation of the course</em>}</>}

// v2.15.300: the decisions taken in the Inbox, newest first (public.admin_layer4_inbox('decided'))
function Decided({items,kinds}){
  if(!items)return <Loading compact/>
  const list=items.items||[]
  if(!list.length)return <Empty text="Nothing has been decided here yet."/>
  return <div className="cf-table-wrap"><table className="cf-table" data-l4-decided><thead><tr><th>When</th><th>Kind</th><th>University</th><th>Choice</th><th>Why</th><th>By</th></tr></thead><tbody>
    {list.map((x,i)=>{const k=kinds[x.kind]||{},c=(k.choices||[]).find(c=>c.key===x.choice);return <tr key={i}><td>{fmtDate(x.at)}</td><td>{k.label||x.kind}</td><td>{x.provider||'—'}</td><td>{c?.label||x.choice}{x.value?<small className="sl-sub"> {x.value}</small>:null}</td><td><small>{x.reason}</small></td><td><small>{x.by||'—'}</small></td></tr>})}
  </tbody></table></div>
}
