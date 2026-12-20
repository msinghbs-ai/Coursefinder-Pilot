import React,{useEffect,useMemo,useRef,useState}from'react'
import{FillCourseFields,CourseDescriptionsCard,FillTelemetry}from'./EnrichFields' // COORD-S1 UI-5: operator controls on Data delivery
import FeeReader from'./FeeReader'
import{createRoot}from'react-dom/client'
import{
  Activity,AlertTriangle,ArrowDown,ArrowUp,ArrowLeftRight,BarChart3,BookOpen,Building2,CheckCircle2,ChevronDown,
  CircleGauge,ClipboardCheck,Database,FileCheck2,Filter,GraduationCap,History,LayoutDashboard,
  ListChecks,LogOut,Menu,RefreshCw,Search,SearchCheck,Settings2,SlidersHorizontal,Sparkles,
  ShieldCheck,Tags,UsersRound,Workflow,X,Zap,MapPin,Layers3,Clock3,PanelLeftClose,PanelLeftOpen,ExternalLink,HeartPulse,Plug,BrainCircuit,Plus,Pencil,Link2
}from'lucide-react'
import{lazyLoader,installChunkReloadGuard}from'./lib/chunkReload.js'
import{fmtDate,fmtDateTime,fmtMoney,fmtMonthName,fmtPercent,fmtPeriod,fmtShare}from'./lib/format.js'
import{adminRead,api,supabase,AUTH_LINK_TYPE}from'./lib/supabase'
import CourseDetailPolish from'./CourseDetailPolish'
import FieldCoverage from'./ui-v1/FieldCoverageView'
import{ProviderSummary,PillRow,FactCards,FactCard}from'./DetailSummary'
import{CompletenessBar,MissingFieldBar,ProviderBulkBar,ProviderProvenancePanel,providerCompleteness,PROVIDER_FIELD_WORDS,PROVIDER_TRACKED_FIELDS}from'./CompletenessBar' // s807 (20 Nov 2026): UnoPim patterns
import FieldProvenancePanel from'./FieldProvenance' // s812: Human Locked pills on the course drawer
import{CourseFieldStatus}from'./RecordTrace' // CF-247 s1282 (DR-19 increment 3): field-level processing status on the course drawer
import BulkPrimaryCampus from'./BulkPrimaryCampus' // s812: Bulk Flag Primary Campus
import{saveIntakeQueue}from'./field-provenance' // s812: Bulk Queue to Intake Run & Validate
import{startTableResize}from'./table-resize'
import'./ui-standard.css'
import{CourseEditor,ProviderEditor,CreateRecord}from'./RecordEditor'
import ArchivedReview from'./ArchivedReview'
import ScholarshipCoverage,{ScholarshipSettings}from'./ScholarshipCoverage'
import ScholarshipExtraction from'./ScholarshipExtraction'
import ListEdit from'./ListEdit'
import{CsvExport}from'./CsvExport' // CF-247 catalogue CSV export (Platform Admin 16 Nov 2026 22:12)
import DashboardHome from'./ui-v1/DashboardView.jsx'
import{recordRecent,routeEntry,searchEntry}from'./lib/recent-activity'
import ContextualInsights from'./ContextualInsights'
import ProviderLogo,{ProviderBrand,logoCapability}from'./ProviderLogo'
import{ProviderListLogo,CountryTag,providerMeta}from'./ProviderListParts' // s781: Providers list logo, flags
import FlagsPanel from'./FlagsPanel'
import ApiUsagePanel from'./ApiUsagePanel'
import RankingEditions from'./RankingEditions' // s971: ranking editions, publish and roll back
import{useLookups,intakeYears}from'./lib/lookups'
import{SectionTitle,fmtNumber,PanelTitle,Pulse,SummaryCard,EmptyState,EmptyInline,Pager,useRememberedState,StatusChip,FilterChip,PageHeader,PageLayout,StatusDot,Metric}from'./ui-kit'
import{PAGES,SECTIONS,SECTION_OF,SEARCH_PAGES,resolveTarget,hrefFor,canonicalHref,canOpen,shownTabs,effectiveTab,refusedTab,roleName}from'./nav-map'
import{ViewerContext}from'./lib/viewer'
import PlatformHealth,{readPlatformHealth,healthTone,HEALTH_WORDS}from'./ui-v1/PlatformHealthView.jsx'
import HelpButton from'./HelpDrawer' // CF-247 S1-UX s827: the ? help drawer on each main screen header
const HELP_TOPIC={dashboard:'dashboard',health:'health',layer4:'layer4',courses:'catalogue',providers:'catalogue'}
import QueueWatch from'./QueueWatch'
import{JobsMonitor}from'./PimJobsMonitor' // s1283: job and lane monitoring on Scheduled jobs › Automations
import{PimBacklink}from'./PimDelivery' // s1217: the way back to Data Delivery › Autonomous PIM
import IntegrationQueue,{PipelineYield}from'./IntegrationQueue'
import CourseSources from'./CourseSources'
import{DomainReadiness}from'./data-quality-entry'
import CreditBanner from'./CreditBanner'
import{CourseEvidenceOverlay}from'./CourseAudit'
import{ProviderRankings,RankingLinkPicker}from'./RankingLinks'
import AttachmentNotes from'./AttachmentNotes' // CF-247 s901: counsellor notes, closed by default
import{CourseCorrelated,ProviderCorrelated,PreviewAs,VisibilityStyle}from'./CorrelatedBlade' // CF-247 S1-RM-Design 18 Nov 2026 21:23 (s694, s696)
import{effectiveTier,audienceOf,canPreview}from'./lib/field-visibility.js'
import{useShowAll}from'./ShowAllToggle' // s697
import{ProviderEntryMatrix}from'./EntryRequirements'
import ScholarshipRecord from'./ScholarshipRecord'
import{useCourseDescriptionOnDemand,CourseDescriptionBlock,ProviderDescriptionFill}from'./CourseDescriptionOnDemand' // CF-247 F-CDESC.06: Fill / Recheck description
import{ProviderScholarshipAction,ProviderScholarshipSearch,CourseScholarshipAction,ProviderFillAction}from'./ScholarshipActions'
import{LayerNotices}from'./Toolsets'
import Layer4Intervention from'./Layer4Intervention'
import{UI_VERSION}from'./release-manifest.js'
import{ReleasePill,applyReleaseIdentity}from'./ReleaseNotes'
import{reportError,plainError}from'./lib/errors'
import'./styles.css'
import'./mature.css'
import'./admin-pages.css'
import{DataTable as SharedDataTable,FilterSelect}from'./DataTable'
// CF-247 Course Catalogue columns (mandate 5 Nov 2026 17:31): the Columns control, the person's saved layout and the new columns
import{useCourseLayout,ColumnsControl,useCourseTableColumns,providerTableColumns}from'./CatalogueColumns'
import{sortSentence,COURSE_SCREEN,PROVIDER_SCREEN,QUALITY_FILTER_OPTIONS,STUDY_LOAD_LABELS,EMPTY_REASON_LABELS}from'./catalogue-columns'
import './provider-fill-fields.css' // small: the Provider row's tick box and button need it before the lazy panel is opened
import AdminShell from'./ui-v1/AdminShell.jsx'
const CounsellorApp=lazyPage(()=>import('./ui-v1/CounsellorApp.jsx')) // s990: the v1.1 Counsellor build (its own tokens and kit; loads only when drawn)
// v2.15.217 (code split): screens used only inside one page load on demand. If a screen's file is gone because a newer release was deployed
// while this tab was open, the page reloads once to pick up the new release instead of showing an error.
function lazyPage(load,name='default'){return React.lazy(()=>lazyLoader(load,name))} // s1203: a stale tab after a deploy reloads once (src/lib/chunkReload.js)
const EvidenceWorkspace=lazyPage(()=>import('./EvidenceWorkspace'))
const ModelsServices=lazyPage(()=>import('./ModelsServices'))
// v2.16.0 (Platform Admin 13 Nov 2026 19:14): Models & services › AI is one page of four panes; AiConfig.jsx is retired
const AiModelsServices=lazyPage(()=>import('./AiModelsServices'))
const StatisticsDatasets=lazyPage(()=>import('./StatisticsDatasets'))
const ReferenceSources=lazyPage(()=>import('./ui-v1/ReferenceSourcesView'))
const ReferenceTables=lazyPage(()=>import('./ReferenceTables'))
const KeyDates=lazyPage(()=>import('./KeyDates'))
const ComparisonWorkspace=lazyPage(()=>import('./ComparisonWorkspace'))
const AerWorkspace=lazyPage(()=>import('./AerWorkspace'))
const ProviderContactsWorkspace=lazyPage(()=>import('./ProviderContactsWorkspace'))
const Layer4Inbox=lazyPage(()=>import('./Layer4Inbox'))
const HumanEditsAudit=lazyPage(()=>import('./HumanEditsAudit')) // CF-247 s804/s805: Data & Governance › Human Edits & Periodic Audit
const Automations=lazyPage(()=>import('./ui-v1/AutomationsView.jsx'))
const SearchCapCard=lazyPage(()=>import('./SearchCapCard'))
const PipelineSettings=lazyPage(()=>import('./PipelineSettings'))
const CoverageView=lazyPage(()=>import('./ui-v1/CourseCoverageView'),'CoverageView')
// CF-247 AER Phase B (mandate 2 Nov 2026 §13): academic entry requirements on Coverage & completeness › Attributes, Curator and above
const AerCoverage=lazyPage(()=>import('./ui-v1/AerCoverageView'))
const AdaptersWorkspace=lazyPage(()=>import('./AdaptersWorkspace'))
const IntakeRunValidate=lazyPage(()=>import('./IntakeRunValidate'))
// CF-247 Fill fields (Platform Admin directive 9-10 Nov 2026): the on-demand description panel on the Provider Catalogue and Provider Detail; it loads when first opened
const ProviderFillFields=lazyPage(()=>import('./ProviderFillFields'))
import{providerDescriptionRunApi}from'./provider-description-run-api'
import{RunNowCard}from'./RunNow' // COORD-S1 release 62 (UI-OnDemandRunNow, Amendment 4): Run now on Admission › Data delivery
import{AdmitNowCard}from'./AdmitNow' // CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-11 to UI-15; temporary): Admit now beside Run now
const ProcessResults=lazyPage(()=>import('./ProcessResults'))
const LaneFunnels=lazyPage(()=>import('./LaneFunnels'))
const DataDelivery=lazyPage(()=>import('./DataDelivery'))
const BoostQueue=lazyPage(()=>import('./BoostQueue')) // v2.16.30: Platform health › Queues & yield › Boost queue (Country tier and Priority score, worked out on read)
const CompletenessReport=lazyPage(()=>import('./CompletenessReport')) // Wave 2: Platform health › Country & category completeness
const DestinationData=lazyPage(()=>import('./DestinationData')) // v2.16.19 RM0F: Destination data page
const Layer23Operations=lazyPage(()=>import('./ui-v1/Layer23OperationsView'))
const ScreenUse=lazyPage(()=>import('./ScreenUse'))
const AdapterBuilderTab=lazyPage(()=>import('./AdapterBuilderTab'))
const BuildAdapter=lazyPage(()=>import('./BuildAdapter'))
const FieldCheckReport=lazyPage(()=>import('./FieldCheckReport'))  // CF-247 s1902: the field check ledger, per university
const StudySearchCoverage=lazyPage(()=>import('./ui-v1/StudySearchCoverage/index.jsx')) // CF-247 s1946: Coverage & completeness › Courses
const ScholarshipLayer=lazyPage(()=>import('./ScholarshipLayer'))
const Progress=lazyPage(()=>import('./Progress'))
const AdminTasks=lazyPage(()=>import('./AdminTasks'))
const PlatformGuide=lazyPage(()=>import('./PlatformGuide'))
const Sop=lazyPage(()=>import('./Sops'))
const RoleGuides=lazyPage(()=>import('./RoleGuides'))
const Layer1Sources=lazyPage(()=>import('./ui-v1/Layer1RegisterView'),'Layer1Sources')
// SS-020 follow-up (Decision 269 amendment, Platform Admin 4 Nov 2026 "Rewire, then retire"): Automations › Refresh schedules and one-off runs
// retired; Layer 1 › Sources' Schedule edits the Layer 1 refresh policies. Its runtime health panel stays on Automations.
const ScheduledRuntimeHealth=lazyPage(()=>import('./ui-v1/ScheduledRuntimeHealthView.jsx'))
const Layer2ProviderConfig=lazyPage(()=>import('./layer2-provider-entry'),'Console')
const PlatformMaturity=lazyPage(()=>import('./platform-maturity-entry'))
const EnvironmentMigrationWorkspace=lazyPage(()=>import('./EnvironmentMigrationWorkspace'))
const AccessRolesEmbedded=lazyPage(()=>import('./access-roles-entry'),'AccessRolesEmbedded')
const AuthEmailTemplates=lazyPage(()=>import('./AuthEmailTemplates'))
const JobsWorkspace=lazyPage(()=>import('./pipeline-ops-entry'),'JobsWorkspace')
const SourcesWorkspace=lazyPage(()=>import('./pipeline-ops-entry'),'SourcesWorkspace')
const Toolsets=lazyPage(()=>import('./Toolsets'))
const SettingsBackup=lazyPage(()=>import('./SettingsBackup'))
const PortalBrandingSettings=lazyPage(()=>import('./PortalBrandingSettings')) // CF-247 s1529
const EngineControl=lazyPage(()=>import('./EngineControl')) // CF-247 s1888
const RetentionScreen=lazyPage(()=>import('./RetentionScreen'))
const ReaderGateMaintenance=lazyPage(()=>import('./ReaderGateMaintenance')) // CF-247 s2003

// Decision 217: the attributes view and the fee schedules below it share the Coverage country and university filter
// v2.15.301 (Platform Admin, 20 Oct 2026, "Merge into one Sources page"): one Sources page with a layer filter. Registers (Layer 1) shows the
// official registers with run, schedule and settings; All layers lists every source the pipeline reads (the old Sources page).
const SOURCE_FILTERS=[['registers','Registers (Layer 1)'],['all','All layers']]
function SourcesPage({routeParams,navigate}){
  const layer=routeParams?.get?.('layer')==='all'?'all':'registers'
  return <div className="m-page-stack" data-sources-page={layer}>
    <div className="pg-views" role="toolbar" aria-label="Source layer">{SOURCE_FILTERS.map(([k,l])=><button key={k} type="button" className={`pg-view${layer===k?' is-on':''}`} aria-pressed={layer===k} data-sources-layer={k} onClick={()=>navigate('layer1',k==='registers'?{}:{layer:k})}>{l}</button>)}</div>
    {layer==='all'?<SourcesWorkspace/>:<Layer1Sources/>}
  </div>
}
// v2.15.301 (Platform Admin, 20 Oct 2026, "One list with a type filter"): Key dates and Reference sources, one list; Ranking imports is on
// Rankings & statistics › Datasets.
// v2.16.28 (Platform Admin 17 Nov 2026 23:05): two read-only reference tables join the type filter; All keeps showing the two editable lists only
const REFERENCE_TYPES=[['','All'],['dates','Key dates'],['links','Reference sources'],['api_fields','API field dictionary'],['grade_scales','Grade scale conversions']]
const REFERENCE_TABLES=['api_fields','grade_scales']
// SS-020 step 3 cards (Decision 269, Final board F41): Services & limits as one card per outside service, built from the same components
// (each limited to its service), so every switch, limit and setting stays where it is changed and nothing is drawn twice.
const SVC_NAMED=['firecrawl','direct-http']
// v2.16.12 (Platform Admin 16 Nov 2026 07:41): one compact row per outside service at the top (switch, status and the credit or cap left), read
// from the services list and the pipeline budgets; the Firecrawl and Direct read cards keep every switch, limit and setting in a fold that is
// drawn (and read) only when opened.
function ServicesSummary(){
  const[s,setS]=useState(null),[b,setB]=useState(null),[failed,setFailed]=useState('')
  useEffect(()=>{let live=true
    Promise.all([supabase.rpc('admin_services_read'),supabase.rpc('admin_pipeline_settings_read')]).then(([a,c])=>{if(!live)return
      if(a.error)setFailed(a.error.message||'not loaded');else setS(a.data||{});setB(c.error?{}:(c.data?.budgets||{}))}).catch(e=>{if(live){setFailed(e?.message||'not loaded');setB({})}})
    return()=>{live=false}},[])
  const svc=k=>(s?.services||[]).find(x=>x.key===k)
  const on=x=>x==null?<span className="cf-chip tone-neutral">Unknown</span>:x.enabled?<span className="cf-chip tone-success">On</span>:<span className="cf-chip tone-warning">Off</span>
  const status=x=>{if(!s)return '…';if(!x)return <span className="cf-chip tone-neutral">Not registered</span>
    if(!x.credential&&x.key!=='direct-http')return <span className="cf-chip tone-danger">No key</span> /* direct reads need no key */
    const t=x.last_test||{};return t.status==='passed'?<span className="cf-chip tone-success">Test passed{t.at?` ${fmtDate(t.at)}`:''}</span>:t.status?<span className="cf-chip tone-danger">Test {t.status}</span>:<span className="cf-chip tone-neutral">Not tested</span>}
  const orStatus=b?.openrouter?.remaining_usd!=null?<span className="cf-chip tone-success">Balance read</span>:<span className="cf-chip tone-warning">No balance reading</span>
  const fcLeft=b&&b.firecrawl_monthly_limit!=null?Number(b.firecrawl_monthly_limit)-Number(b.firecrawl_used_this_month||0):null
  const rows=[
    ['firecrawl','Firecrawl',status(svc('firecrawl')),on(svc('firecrawl')),fcLeft==null?'—':<>{fmtNumber(fcLeft)} of {fmtNumber(Number(b.firecrawl_monthly_limit))} credits left this month{Number(b.firecrawl_stop_at_remaining||0)>0?<> (stops at {fmtNumber(Number(b.firecrawl_stop_at_remaining))})</>:null}</>],
    ['direct-http','Direct HTTP',status(svc('direct-http')),on(svc('direct-http')),'No paid plan: limited by its rate and calls at once'],
    ['openrouter','OpenRouter',b?orStatus:'…',<a className="cf-link" href={hrefFor('services','ai')}>AI tab</a>,b?.openrouter?.remaining_usd!=null?<>US${Number(b.openrouter.remaining_usd).toFixed(2)} balance at the last reading ({fmtDateTime(b.openrouter.observed_at)}); the daily ceiling and caps are on the AI tab</>:'No balance reading: see the AI tab']]
  return <section className="m-panel svc-summary" data-services-summary>
    <SectionTitle title="Services at a glance" subtitle="Status, switch and the credit or cap left for each outside service. Open Details under a service to change it."/>
    {failed&&<p className="l3v-note" role="alert">The services could not be read: {failed}</p>}
    <div className="cf-table-wrap"><table className="cf-table"><thead><tr><th>Service</th><th>Status</th><th>Switch</th><th>Credit or cap left</th></tr></thead><tbody>
      {rows.map(([k,name,st,sw,left])=><tr key={k} data-service-summary={k}><td><strong>{name}</strong></td><td data-summary-status>{st}</td><td>{s||k==='openrouter'?sw:'…'}</td><td>{b||k==='direct-http'?left:'…'}</td></tr>)}
    </tbody></table></div>
  </section>
}
function ServicesLimits({rank,err,routeParams}){
  const svc=(id,title,subtitle,children)=><section className="m-panel svc-card" data-service-card={id}><SectionTitle title={title} subtitle={subtitle}/>{children}</section>
  // a link to something inside a service (a notice's Go, ?card=…, ?at=…, the old ?tab=firecrawl) opens that service's fold
  const target=['card','at','tab','setting'].map(k=>routeParams?.get?.(k)||'').join(' ')
  const fold=(id,word,body)=>{const want=target.includes(word)
    return <LazyFold key={`${id}:${want?target:''}`} className="svc-details" data={`service-details:${id}`} open={want} summary={<strong>Details</strong>}>{body}</LazyFold>}
  return <div className="m-page-stack" data-services-limits>
    <ServicesSummary/>
    {svc('firecrawl','Firecrawl','Switch, monthly cap and reserve, course-page search budget, credits today and its daily shares.',fold('firecrawl','firecrawl',()=><><ModelsServices part="services" only={['firecrawl']} onError={err}/><SearchCapCard/><Toolsets only={['firecrawl']} onError={err}/>{/* SS-020 step 4: Firecrawl and AI today (was Coverage › Progress) */}<Progress part="services" onError={err}/><Layer2ProviderConfig rank={rank} embedded only={['firecrawl']}/></>))}
    {svc('direct','Direct read','Switch, rate, calls at once and time limit for reading pages directly.',fold('direct','direct',()=><><ModelsServices part="services" only={['direct-http']} onError={err}/><Layer2ProviderConfig rank={rank} embedded only={['direct-http']}/></>))}
    {/* v2.16.0 (Platform Admin 13 Nov 2026 19:23): everything about AI is on the AI tab; this card only points there */}
    {svc('openrouter','OpenRouter','The OpenRouter key, credit, floor, daily spend ceiling, models, service caps and AI usage are on the AI tab.',<p className="l3v-note" data-ai-moved="openrouter"><a className="cf-link" href={hrefFor('services','ai')}>AI models, prompts, caps and the OpenRouter key are in Models &amp; services › AI</a></p>)}
    {svc('platform','Database jobs and edge calls','Scheduled jobs, edge function calls and the pipeline job sizes, re-reads and retries.',<Toolsets only={['scheduled_jobs','edge_functions','pipeline']} onError={err}/>)}
    {svc('notices','Notices','Every toolset notice on every layer, and what each one asks.',<Toolsets only={['notices']} onError={err}/>)}
    {/* anything else still registered (for example a custom gateway kept switched off) stays reachable here */}
    <LazyFold className="m-panel" data="other-services" summary={<strong>Other page services</strong>}>{()=><><ModelsServices part="services" except={SVC_NAMED} onError={err}/><Layer2ProviderConfig rank={rank} embedded except={SVC_NAMED}/></>}</LazyFold>
  </div>
}
// SS-020: a fold whose content is drawn (and read) only once it is opened
// COORD-S1 UI-5 (release 53): a fold a link can open by name (?fold=), scrolled into view when it does
// COORD-S1 UI-7 item 2: a changed fold, country or field on the same page (openKey) opens the fold again and scrolls to it, not only on first load
function TargetFold({data,open,openKey='',summary,children}){const ref=useRef(null);useEffect(()=>{if(open)ref.current?.scrollIntoView?.({block:'start'})},[open,openKey]);return <div ref={ref}><LazyFold className="m-panel" data={data} open={open} openKey={openKey} summary={summary}>{children}</LazyFold></div>}
// COORD-S1 UI-5 (release 53, UNTETHER-01: nothing operational is removed before its replacement is accepted): the operator controls of the
// retired field fill screen, as lazy folds on Admission › Data delivery at the same floor (the page and the old tab are both rank 3) and with
// the same server checks. Country and field from a stalled-field link open Fill the gaps with them chosen.
function DeliveryOperatorFolds({rank,routeParams,onError}){
  const fold=routeParams?.get?.('fold')||'',country=routeParams?.get?.('country')||'',field=routeParams?.get?.('field')||''
  const gaps=fold==='fill-gaps'||Boolean(country||field)
  const key=`${fold}|${country}|${field}`
  return <section className="m-page-stack" data-delivery-operator-folds>
    <SectionTitle title="Field fill controls" subtitle="Fill the gaps, Fill course fields, descriptions, telemetry and the fee reader. Each opens when you need it."/>
    <TargetFold data="delivery-fill-gaps" open={gaps} openKey={key} summary={<strong>Fill the gaps and stalled fields</strong>}>{()=><FieldCoverage part="run" rank={rank} key={`${country}|${field}`} country={country} field={field} onError={onError}/>}</TargetFold>
    <TargetFold data="delivery-fill-fields" open={fold==='fill-fields'} openKey={key} summary={<strong>Fill course fields</strong>}>{()=><FillCourseFields onError={onError}/>}</TargetFold>
    <TargetFold data="delivery-course-descriptions" open={fold==='course-descriptions'} openKey={key} summary={<strong>Course descriptions</strong>}>{()=><CourseDescriptionsCard/>}</TargetFold>
    <TargetFold data="delivery-provider-descriptions" open={fold==='provider-descriptions'} openKey={key} summary={<strong>Provider descriptions</strong>}>{()=><FieldCoverage part="pdesc" rank={rank} onError={onError}/>}</TargetFold>
    <TargetFold data="delivery-telemetry" open={fold==='telemetry'} openKey={key} summary={<strong>Coverage and telemetry</strong>}>{()=><FillTelemetry/>}</TargetFold>
    <TargetFold data="delivery-fee-reader" open={fold==='fee-reader'} openKey={key} summary={<strong>Fee reader (AI)</strong>}>{()=><FeeReader onError={onError}/>}</TargetFold>
  </section>
}
function LazyFold({className,data,open:initial=false,openKey,summary,children}){
  const[open,setOpen]=useState(initial)
  // COORD-S1 UI-7 item 2: when the address asks for this fold again (openKey changes while initial is true), it opens
  useEffect(()=>{if(initial)setOpen(true)},[initial,openKey])
  return <details className={className} data-fold={data} open={open} onToggle={e=>setOpen(e.currentTarget.open)}><summary>{summary}</summary>{open&&children()}</details>
}
function ReferenceList({routeParams,navigate,onError}){
  const t=routeParams?.get?.('type')||'',type=REFERENCE_TYPES.some(([k])=>k===t)?t:''
  return <div className="m-page-stack" data-reference-list={type||'all'}>
    <div className="pg-views" role="toolbar" aria-label="Type">{REFERENCE_TYPES.map(([k,l])=><button key={k||'all'} type="button" className={`pg-view${type===k?' is-on':''}`} aria-pressed={type===k} data-reference-type={k||'all'} onClick={()=>navigate('reference',k?{type:k}:{})}>{l}</button>)}</div>
    {REFERENCE_TABLES.includes(type)?<ReferenceTables kind={type} onError={onError}/>:<>
    {type!=='links'&&<KeyDates onError={onError}/>}
    {type!=='dates'&&<ReferenceSources onError={onError}/>}</>}
  </div>
}
function CoverageAttributes({rank}){
  const[scope,setScope]=useState({country:'',provider:null})
  return <div className="m-page-stack"><CoverageView view="attributes" onScope={setScope} belowFilters={({country,provider})=><FieldCoverage rank={rank} country={country} provider={provider}/>}/><details className="m-admin-advanced cov-by-area"><summary>By area: providers, courses, campuses and scholarships</summary><DomainReadiness rank={rank}/></details>{rank>=4&&<p className="sd-desc" data-attributes-moved>Fee schedules, English policies and academic calendars are approved in <a className="cf-link" href="#layer-2-discovery?tab=builder">Reader workbench</a> (1.3) for one university, or across universities on <a className="cf-link" href="#data-delivery" data-bulk-approvals-link>Admission › Data delivery</a>.</p>}{rank>=3&&<AerCoverage rank={rank}/>}</div>
}

// v2.15.253 (Platform Admin, 12 Oct 2026): Layer 4 › Attributes retired. Fee schedules, English policies and academic calendars are
// approved in Layer 2 › Adapter builder (1.3) for one university, or across universities on Providers › Onboarding.

// v2.15.291: the version comes only from release-manifest.js (the old fixed '2.15.78' here was corrected after drawing by a
// separate script, now retired). The pill and its release notes are ReleaseNotes.jsx.
applyReleaseIdentity()
const PAGE_SIZE=50
// CF-247 catalogue CSV export: the file name per list, and the page size the export reads with (the catalogue reads' own maximum page,
// security.admin_*_page: least(limit, 200); a smaller page from the server is followed by the next one).
const EXPORT_SCREEN={provider:'providers',course:'courses',campus:'locations',scholarship:'scholarships'}
const EXPORT_PAGE_SIZE=200 // fixed: the server's own page maximum, not an operational limit
// 8 Oct 2026 (Platform Admin): any edition can be uploaded, including next year's (QS names its edition a year ahead): from two years ahead back to 2010.
const rankingYearOptions=()=>{const top=new Date().getFullYear()+2;return Array.from({length:top-2009},(_,i)=>top-i)}
const rankingDefaultYear=system=>system==='qs_wur'?new Date().getFullYear()+1:new Date().getFullYear()
const rankingPublisherName=system=>system==='the_wur'?'Times Higher Education':system==='arwu'?'ShanghaiRanking Consultancy':'QS Quacquarelli Symonds'
// v2.15.121: ranking publisher addresses come from Reference sources (use "Ranking publisher", by ranking key), not code.
let RANKING_SOURCES={}
const rankingSourceUrl=system=>RANKING_SOURCES[system]||''
async function loadRankingSources(){try{const{data}=await supabase.rpc('admin_reference_sources_read');RANKING_SOURCES=Object.fromEntries((data?.items||[]).filter(x=>x.ref_key&&x.enabled&&!x.retired&&(x.uses||[]).includes('ranking_publisher')).map(x=>[x.ref_key,x.url]))}catch{}return RANKING_SOURCES}
const STATUS_OPTIONS=['active','archived','inactive','suspended','retired','unknown','any'].map(x=>({value:x,label:x==='any'?'Any status':humanise(x)}))
const PUBLICATION_OPTIONS=['published','unpublished','draft','review','archived'].map(x=>({value:x,label:humanise(x)}))
// v2.15.312 (Platform Admin, 22 Oct 2026 11:47): Adapter filter on the provider list (Platform Admin)
// CF-247 Provider Catalogue columns (directive 9 Nov 2026): the Provider filters the server applies over the whole provider set (providers_page: description, admission, source_tier, website, zoho, provider_type)
const DESCRIPTION_OPTIONS=[{value:'filled',label:'Filled'},{value:'missing',label:'Missing'}]
// 12 Nov 2026 (Platform Admin 20:50): the Course catalogue's Course description filter (courses_page argument description)
const COURSE_DESCRIPTION_OPTIONS=[{value:'updated_24h',label:'Written by the reader in the last 24 hours'},{value:'updated_7d',label:'Written by the reader in the last 7 days'},{value:'populated',label:'Has a description'},{value:'missing',label:'No description'}]
const ADMISSION_OPTIONS=[{value:'pending',label:'Pending'},{value:'held',label:'Held'},{value:'declined',label:'Declined'},{value:'admitted',label:'Admitted'}]
const SOURCE_TIER_OPTIONS=[{value:'stored',label:'Stored page'},{value:'direct',label:'Direct page read'},{value:'firecrawl',label:'Firecrawl page read'},{value:'registry_factual',label:'Registry facts'},{value:'unknown',label:'Source not recorded'}]
// CF-247 s818 (20 Nov 2026): Catalogue › Providers Main campus filter (admin_providers_page_v3 argument primary_campus)
const PRIMARY_CAMPUS_OPTIONS=[{value:'unset',label:'Unset (has campuses, none is the main one)'},{value:'set',label:'Set'},{value:'none',label:'No active campus'}]
const FEED_OPTIONS=[{value:'matched',label:'Matched'},{value:'pending',label:'Pending'},{value:'missing',label:'Missing'},{value:'not_applicable',label:'Not applicable'}]
// REQ-107 (India team 20 Nov 2026): what the two feed filters mean
// S2-Build s977 (Feedback-1): what Publication means, on the filter itself
const PUBLICATION_HELP='Whether the record reaches the website. A course follows its provider\'s Published switch (Providers › Published); Draft and Archived records never reach it.'
const FEED_HELP={website:'Whether the provider is in the feed the StudySearch website reads. Matched: on the website. Pending: waiting for the next feed. Missing: should be there but is not. Not applicable: not published to the website.',zoho:'Whether the provider is in the Zoho CRM feed. Matched: in Zoho CRM. Pending: waiting for the next sync. Missing: should be there but is not. Not applicable: its country is not synced to Zoho.'}
const ADAPTER_OPTIONS=[['any','Has a reader'],['admitting','Admitting'],['testing','Testing'],['building','Building'],['off','Switched off'],['none','No reader'],['no_courses','Not needed: no courses']].map(([value,label])=>({value,label}))

// v2.15.107: the menu, page titles, tabs, role gates and old-address redirects all come from nav-map.js.
const ICONS={dashboard:LayoutDashboard,course:GraduationCap,provider:Building2,scholarship:Sparkles,entry:ClipboardCheck,chart:BarChart3,check:CheckCircle2,database:Database,activity:Activity,ai:BrainCircuit,review:ListChecks,health:HeartPulse,workflow:Workflow,book:BookOpen,plug:Plug,sliders:SlidersHorizontal,shield:ShieldCheck,tags:Tags,users:UsersRound,guide:BookOpen}

// v2.15.268 (Platform Admin, 13 Oct 2026: notice links "doesnt open the specific card"): opens the named cards if closed and scrolls to
// the anchor once it is drawn (a card, a Toolsets settings section or a data-anchor), highlighted briefly.
function focusTarget(cards,at){
  if(!at&&!cards.length)return undefined
  let tries=0,stop=false
  const esc=v=>window.CSS?.escape?CSS.escape(v):v.replace(/["\\]/g,'\\$&')
  const step=()=>{if(stop)return
    for(const id of cards){const c=document.querySelector(`[data-card="${esc(id)}"][data-card-open="false"] .cf-card-toggle`);if(c)c.click()}
    const e=esc(at),el=at?document.querySelector(`[data-card="${e}"],[data-toolset-section="${e}"],[data-anchor="${e}"]`):null
    if(el){el.scrollIntoView?.({block:'start',behavior:'smooth'});el.classList.add('is-focus');setTimeout(()=>el.classList.remove('is-focus'),2500);return}
    if(++tries<40)setTimeout(step,150)}
  step();return()=>{stop=true}
}
function routeFromHash(){
  const raw=location.hash.replace(/^#/,'');const[route,query='']=raw.split('?')
  // s990: the v1.1 Counsellor build owns #ui-v1/<screen>; the operator router leaves that address as it is
  if(/^ui-v1(\/|$)/.test(raw))return resolveTarget('dashboard',new URLSearchParams())
  const r=resolveTarget(route||'dashboard',new URLSearchParams(query))
  // Old addresses keep working: show the new page and quietly replace the address with the new one.
  // CF-247 UI-V743-Navigation (S3-Build QA-1): a first tab the address asks for (tab=) that some roles may not open keeps tab=, so the role explanation survives a reload
  const canonical=canonicalHref(route||'dashboard',query,r)
  if(raw&&`#${raw}`!==canonical)history.replaceState(null,'',canonical)
  return r
}

// v2.15.291: a ranking dataset page (Rankings & statistics ?dataset=qs_wur|the_wur) names the dataset in the page header.
// Moved from the retired ranking-dataset-header.js, which rewrote the heading after the page was drawn.
const RANKING_DATASET_HEADER={
  qs_wur:{title:'QS World University Rankings',subtitle:'QS ranking positions by edition, matched to our providers, with the source file kept.'},
  the_wur:{title:'Times Higher Education',subtitle:'Times Higher Education ranking positions by edition, matched to our providers, with the source file kept.'}
}

function pageBreadcrumbs(pageKey,tab,routeParams){
  if(pageKey==='dashboard')return[]
  const page=PAGES[pageKey],crumbs=[{label:'Home',page:'dashboard'}],section=SECTION_OF[pageKey]
  if(section)crumbs.push({label:section})
  crumbs.push({label:page.label,page:pageKey})
  const t=page.tabs?.find(x=>x.key===tab)
  if(t&&page.tabs[0].key!==t.key)crumbs.push({label:t.label})
  const dataset=routeParams?.get?.('dataset')||''
  if(pageKey==='rankings'&&(dataset==='qs_wur'||dataset==='the_wur'))crumbs.push({label:dataset==='qs_wur'?'QS':'THE'})
  return crumbs
}

function AppBreadcrumbs({pageKey,tab,routeParams,navigate}){
 const crumbs=pageBreadcrumbs(pageKey,tab,routeParams)
 if(!crumbs.length)return null
 return <nav className="m-breadcrumbs" aria-label="Breadcrumb">{crumbs.map((x,i)=><React.Fragment key={x.label+i}><button disabled={!x.page||i===crumbs.length-1} onClick={()=>x.page&&navigate(x.page)}>{x.label}</button>{i<crumbs.length-1&&<span>/</span>}</React.Fragment>)}</nav>
}

class WorkspaceErrorBoundary extends React.Component{
  constructor(props){super(props);this.state={error:null}}
  static getDerivedStateFromError(error){return{error}}
  componentDidCatch(error,info){console.error('StudySearch workspace render failed',error,info);this.props.onError?.(`Workspace render failed: ${error?.message||String(error)}`)}
  componentDidUpdate(prev){if(prev.routeKey!==this.props.routeKey&&this.state.error)this.setState({error:null})}
  render(){if(!this.state.error)return this.props.children;return <section className="m-workspace-error m-panel" role="alert"><PanelTitle icon={AlertTriangle} title="Workspace could not render" subtitle="The Administration shell remains available. Navigate to another section or retry this workspace."/><div className="m-alert compact"><AlertTriangle size={15}/><span>{this.state.error?.message||'Unexpected workspace render error'}</span></div><button className="m-primary" onClick={this.props.onRecover}>Return to Dashboard</button></section>}
}

function App(){
  const[session,setSession]=useState(null),[booting,setBooting]=useState(true),[context,setContext]=useState(null)
  // CF-247 (Platform Admin 16 Nov 2026 22:12): arriving from an invitation or a password reset email, the person sets their password first
  const[passwordSetup,setPasswordSetup]=useState(AUTH_LINK_TYPE)
  const initialRoute=routeFromHash()
  const[route,setRoute]=useState(initialRoute),[error,setError]=useState(''),[navOpen,setNavOpen]=useState(false),[collapsed,setCollapsed]=useState(false),[health,setHealth]=useState(undefined)
  const mainRef=useRef(null)
  useEffect(()=>startTableResize(document.body),[]) // v2.15.227: every table resizes the same way
  useEffect(()=>{
    supabase.auth.getSession().then(({data})=>{setSession(data.session??null);setBooting(false)})
    const{data}=supabase.auth.onAuthStateChange((event,next)=>{setSession(next);if(event==='PASSWORD_RECOVERY')setPasswordSetup('recovery')});return()=>data.subscription.unsubscribe()
  },[])
  useEffect(()=>{if(!session){setContext(null);return}api.context().then(setContext).catch(e=>setError(reportError(e,'context')))},[session])
  useEffect(()=>{const h=()=>setRoute(routeFromHash());addEventListener('hashchange',h);return()=>removeEventListener('hashchange',h)},[])
  // v2.15.268: a notice's Go to opens its card (card=) and scrolls to the card, setting section or anchor (at=).
  useEffect(()=>focusTarget(String(route.params?.get?.('card')||'').split(',').filter(Boolean),String(route.params?.get?.('at')||'')),[route])
  const rank=Number(context?.role_rank||0)
  // v2.15.300 (Platform Admin, 20 Oct 2026 10:35 "suggest not used navigation items"): each page and tab opened is counted once a day per
  // person (public.admin_screen_open), so screens retire on their use. Failures are ignored; nothing waits for it.
  const openedKey=context?`${route.page}|${effectiveTab(route.page,route.tab,rank)}`:''
  useEffect(()=>{if(!openedKey)return;const[p,t]=openedKey.split('|');supabase.rpc('admin_screen_open',{p_page:p,p_tab:t||''}).then(()=>{},()=>{})},[openedKey])
  // v2.16.35 (Platform Admin 18 Nov 2026 10:33): each page, tab and review queue opened goes on the person's own Continue where you left off list (this browser only)
  const routeKey=`${openedKey}?${route.params?.toString?.()||''}`
  useEffect(()=>{if(!openedKey||!context?.user_id)return;const t=(PAGES[route.page]?.tabs||[]).find(x=>x.key===effectiveTab(route.page,route.tab,rank));const e=routeEntry(route,PAGES,t?.label);if(e)recordRecent(String(context.user_id),e)},[routeKey])
  // Top-bar health dot: read once after sign-in and every five minutes.
  useEffect(()=>{if(!session||!canOpen('health',rank))return;let live=true;const read=()=>readPlatformHealth().then(h=>{if(live)setHealth(h)});read();const t=setInterval(read,300000);return()=>{live=false;clearInterval(t)}},[session,rank])
  function go(target,params={}){
    const q=new URLSearchParams(Object.entries(params||{}).filter(([,v])=>v!==''&&v!=null).map(([k,v])=>[k,String(v)]))
    const r=resolveTarget(target,new URLSearchParams(q))
    // COORD-S1 UI-5: an SOP or screen target that names a tab some roles may not open keeps it in the address (canonicalHref)
    const next=canonicalHref(target,q.toString(),r)
    setRoute(r);if(location.hash!==next)location.hash=next;setNavOpen(false);setError('');/* v2.15.341 (UI audit Phase 0): a banner belongs to the screen that raised it, never to the next one */requestAnimationFrame(()=>{if(mainRef.current)mainRef.current.scrollTop=0})
  }
  // v2.15.341 (UI audit Phase 0): every error a screen raises is shown as one plain line with a reference; the full text is logged server-side
  const report=m=>setError(m?reportError(m,route.page):'')
  if(booting)return <div className="m-boot"><div className="m-loader"/><span>Loading StudySearch Admin…</span></div>
  if(!session)return <Login onError={m=>setError(m?plainError(m):'')} error={error}/>
  if(passwordSetup)return <SetPassword kind={passwordSetup} user={session.user} onDone={()=>setPasswordSetup(null)}/>
  // s990: until the person's role is known no shell is drawn, so a Counsellor never sees (or reads for) the operator shell
  if(!context&&!error)return <div className="m-boot"><div className="m-loader"/><span>Loading StudySearch…</span></div>
  // s990: the v1.1 Counsellor build is the only build a Counsellor (rank 2) is given (IR-021: no operator navigation, view or read is created for it); other roles can preview it at #ui-v1/<screen>
  if((context&&rank===2)||/^#ui-v1(\/|$)/.test(location.hash))return <React.Suspense fallback={<div className="m-boot"><div className="m-loader"/></div>}><CounsellorApp userId={session.user?.id}/></React.Suspense>
  const pageKey=route.page,page=PAGES[pageKey]||PAGES.dashboard,tab=effectiveTab(pageKey,route.tab,rank)
  const tone=health===undefined?'unknown':healthTone(health?.overall)
  const healthLabel=health===undefined?'Checking platform health':HEALTH_WORDS[tone]
  const datasetHeader=pageKey==='rankings'?RANKING_DATASET_HEADER[route.params?.get?.('dataset')||'']:null
  return <ViewerContext.Provider value={{rank}}><AdminShell version={UI_VERSION} open={navOpen} setOpen={setNavOpen} sections={SECTIONS} pages={PAGES} rank={rank} canOpen={canOpen} hrefFor={hrefFor} active={pageKey} roleLabel={roleLabel(context?.role||'Authorised user')} email={session.user.email} onGo={go} onSignOut={()=>supabase.auth.signOut()}>
    <main className="m-main" ref={mainRef}>
      <PageHeader
        breadcrumbs={<AppBreadcrumbs pageKey={pageKey} tab={tab} routeParams={route.params} navigate={go}/>}
        title={datasetHeader?.title||page.title} subtitle={datasetHeader?.subtitle||page.subtitle}
        actions={<>{HELP_TOPIC[pageKey]&&<HelpButton topic={HELP_TOPIC[pageKey]}/>}{canOpen('health',rank)&&<button type="button" className="cf-health-link" onClick={()=>go('health')} title={`Platform health: ${healthLabel}`} aria-label={`Platform health: ${healthLabel}`}><StatusDot tone={tone} label={healthLabel}/><span className="cf-health-text">Health</span></button>}<ReleasePill/><span className="m-role-pill">{roleLabel(context?.role||'Loading')}</span></>}/>
      {/* v2.15.253 (Platform Admin, 12 Oct 2026): credit and limit notices on every page (Curator and above) */}
      <CreditBanner rank={rank} canOpenServices={canOpen('services',rank)}/>
      <DeployedVersionNotice/>
      {error&&<div className="m-alert" data-global-error><AlertTriangle size={16}/><span>{error}</span><button onClick={()=>setError('')} aria-label="Dismiss"><X size={15}/></button></div>}
      <WorkspaceErrorBoundary routeKey={`${pageKey}/${tab}?${route.params.toString()}`} onError={report} onRecover={()=>go('dashboard')}>
        <React.Suspense fallback={<div className="m-page-loading" role="status"><span className="m-spinner"/>Loading…</div>}><Page pageKey={pageKey} tab={tab} requestedTab={route.tab} routeParams={route.params} rank={rank} actorId={String(context?.user_id||'')} onError={report} navigate={go}/></React.Suspense>
      </WorkspaceErrorBoundary>
    </main>
  </AdminShell></ViewerContext.Provider>
}

// v2.15.341 (UI audit Phase 0, the v2.15.339/v2.15.340 mismatch): a release deploys new screen chunks while the shell a person already has open keeps the
// old version, so the top bar and an inner screen can disagree. The shell reads the deployed version (public/release-history.json, written at every
// build) after sign-in, on every navigation and every five minutes, and asks for a reload when it differs. Nothing reloads by itself.
function DeployedVersionNotice(){
  const[deployed,setDeployed]=useState('')
  useEffect(()=>{let live=true;const read=()=>fetch(`/release-history.json?t=${Date.now()}`,{cache:'no-store'}).then(r=>r.ok?r.json():null).then(j=>{if(live&&j?.current)setDeployed(String(j.current))}).catch(()=>{});read();const t=setInterval(read,300000);const onHash=()=>read();window.addEventListener('hashchange',onHash);return()=>{live=false;clearInterval(t);window.removeEventListener('hashchange',onHash)}},[])
  if(!deployed||deployed===UI_VERSION)return null
  return <div className="m-alert compact" role="status" data-deployed-version={deployed}><AlertTriangle size={15}/><span>A newer version of PIM Admin (v{deployed}) has been released; this window is on v{UI_VERSION}. Reload to update.</span><button type="button" className="m-primary" onClick={()=>location.reload()}>Reload</button></div>
}
// CF-247 (Platform Admin 16 Nov 2026 22:12): the screen an invitation or password reset link opens after sign-in: choose a password (12 characters
// or more, the same rule as Users & roles), then go on to the workspace. An invitation also links the Platform guide sent with it.
function SetPassword({kind,user,onDone}){const[pw,setPw]=useState(''),[again,setAgain]=useState(''),[busy,setBusy]=useState(false),[err,setErr]=useState('');const invite=kind==='invite';const meta=user?.user_metadata||{};const guide=typeof meta.guide_url==='string'&&/^https:\/\//.test(meta.guide_url)?meta.guide_url:'#platform-guide';async function submit(e){e.preventDefault();setErr('');if(pw.length<12){setErr('Use at least 12 characters.');return}if(pw!==again){setErr('The two passwords are not the same.');return}setBusy(true);const{error:x}=await supabase.auth.updateUser({password:pw});setBusy(false);if(x){setErr(x.message);return}onDone()}return <div className="m-login" data-set-password={kind}><form className="m-login-card" onSubmit={submit}><div className="m-login-brand"><span className="m-brand-mark large">SS</span><div><strong>StudySearch Admin</strong><small>{user?.email}</small></div></div><div className="m-login-copy"><h1>{invite?`Welcome${meta.full_name?`, ${meta.full_name}`:''}`:'Choose a new password'}</h1><p>{invite?`Choose a password to finish setting up your account${meta.role?` (${meta.role})`:''}. You sign in with your email and this password from now on.`:'Choose a new password for your account. You sign in with it from now on.'}</p></div>{err&&<div className="m-alert compact"><AlertTriangle size={15}/><span>{err}</span></div>}<label>New password<input type="password" autoComplete="new-password" minLength={12} value={pw} onChange={e=>setPw(e.target.value)} required/></label><label>New password again<input type="password" autoComplete="new-password" minLength={12} value={again} onChange={e=>setAgain(e.target.value)} required/></label><button className="m-primary" disabled={busy}>{busy?'Saving…':'Save password and continue'}</button>{invite&&<small className="m-login-version">New here? <a href={guide}>Read the Platform guide</a> after you continue.</small>}</form></div>}
function Login({error,onError}){const[email,setEmail]=useState(''),[password,setPassword]=useState(''),[busy,setBusy]=useState(false),[sent,setSent]=useState('');async function submit(e){e.preventDefault();setBusy(true);onError('');setSent('');const{error:x}=await supabase.auth.signInWithPassword({email,password});if(x)onError(x.message);setBusy(false)}
  // CF-247 (Platform Admin 16 Nov 2026 22:12): anyone (a Platform Admin included) can ask for their own reset link; it returns to this sign-in on this site
  async function forgot(){onError('');setSent('');if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)){onError('Type your email first, then choose Forgot password.');return}setBusy(true);const{error:x}=await supabase.auth.resetPasswordForEmail(email,{redirectTo:`${location.origin}/`});setBusy(false);if(x)onError(x.message);else setSent(`If ${email} has an account, a reset link is on its way. It opens this sign-in, where you choose a new password.`)}return <div className="m-login"><form className="m-login-card" onSubmit={submit}><div className="m-login-brand"><span className="m-brand-mark large">SS</span><div><strong>StudySearch Admin</strong><small>Governed operational workspace</small></div></div><div className="m-login-copy"><h1>Sign in</h1><p>Authorised staff access only. Canonical catalogue, provenance and pipeline operations.</p></div>{error&&<div className="m-alert compact"><AlertTriangle size={15}/><span>{error}</span></div>}<label>Email<input type="email" value={email} onChange={e=>setEmail(e.target.value)} required/></label><label>Password<input type="password" value={password} onChange={e=>setPassword(e.target.value)} required/></label><button className="m-primary" disabled={busy}>{busy?'Signing in…':'Sign in'}</button><button type="button" className="m-secondary compact" data-forgot-password disabled={busy} onClick={forgot}>Forgot password?</button>{sent&&<p className="m-login-sent" role="status">{sent}</p>}<small className="m-login-version">PIM Admin v{UI_VERSION}</small></form></div>}

// Every page renders inside the shell through PageLayout: optional tabs, then content. No page draws its own shell.
function Page({pageKey,tab,requestedTab='',routeParams,rank,actorId,onError,navigate}){
  const focusId=routeParams?.get?.('id')||''
  const err=e=>onError(e?.message||String(e))
  // SS-016 UR-09/UR-17 (1 Nov 2026): a page or tab above the signed-in role names the role that opens it and who to ask, never a bare refusal
  // or a silent switch to another tab (an old bookmark or a guide link may lead here)
  if(!canOpen(pageKey,rank))return <EmptyState icon={AlertTriangle} title="Not authorised" text={<span data-handoff>{handoffText(PAGES[pageKey]?.label||'This page',PAGES[pageKey]?.min,rank)}</span>}/>
  const page=PAGES[pageKey],tabs=shownTabs(page,rank,tab)
  const onTab=key=>navigate(pageKey,{tab:key})
  const refused=refusedTab(pageKey,requestedTab,rank)
  const body=pageBody()
  if(refused)return <PageLayout tabs={tabs} active={tab} onTab={onTab} label={`${page.label} sections`}><div className="m-alert compact" role="status" data-tab-handoff><AlertTriangle size={15}/><span>{handoffText(`${page.label} › ${refused.tab.label}`,refused.min,rank)} Shown instead: {page.tabs.find(t=>t.key===tab)?.label||page.label}.</span></div>{body}</PageLayout>
  // v2.15.177 (Decision 252): a notice on the layer's page when a toolset it depends on hits a limit or times out
  // CF-247 UI-V743-Navigation: the Layer 2 notices are drawn on Admission › Data delivery (was Layer 2/3 › Operations)
  const layerNo=pageKey==='delivery'?2:/^layer[14]$/.test(pageKey)?Number(pageKey.slice(5)):null
  const notices=Boolean(layerNo)
  // F-OPS.03A (Platform Admin 9 Nov 2026): the Data Delivery summary is the FIRST thing on Data delivery, above the notice strip, so alert cards never push it below the fold
  const dataFirst=pageKey==='delivery'
  return <PageLayout tabs={tabs} active={tab} onTab={onTab} label={`${page.label} sections`} search={SEARCH_PAGES.includes(pageKey)} pageLabel={page.label} pageKey={pageKey}>{dataFirst&&<DataDelivery rank={rank} onError={err}/>}{notices&&<LayerNotices layer={layerNo}/>}{body}</PageLayout>
  function pageBody(){
    switch(pageKey){
      case'dashboard':return <DashboardHome onError={onError} rank={rank} actorId={actorId} navigate={navigate}/>
      case'guide':return tab==='admin-sop'||tab==='operator-sop'?<Sop key={tab} id={tab} rank={rank} navigate={navigate}/>:tab==='role-guides'?<RoleGuides rank={rank} navigate={navigate}/>:<PlatformGuide rank={rank} navigate={navigate}/>
      case'courses':return <Catalogue key="course" type="course" onError={onError} navigate={navigate} initialId={focusId} rank={rank} preset={presetOf(routeParams)}/>
      case'providers':
        if(tab==='campuses')return <Catalogue key="campus" type="campus" onError={onError} navigate={navigate} initialId={focusId} rank={rank}/>
        if(tab==='assets')return <ProviderAssetsWorkspace onError={onError} navigate={navigate}/>
        // v2.15.224: the old country and source onboarding cases panel is retired (no case was ever opened)
        if(tab==='archived')return <ArchivedReview onError={onError} navigate={navigate}/>
        // v2.15.253 (Platform Admin, 12 Oct 2026): universities are onboarded automatically up to Ready to admit; admitting stays a person's step.
        return <Catalogue key="provider" type="provider" onError={onError} navigate={navigate} initialId={focusId} rank={rank} preset={presetOf(routeParams)}/>
      // v2.15.301: Extraction is on Models & services › AI (old address redirects)
      case'entry':return <AerWorkspace tab={tab} rank={rank} onError={onError} navigate={navigate} routeParams={routeParams}/>
      // CF-247 UI-V743-Navigation: Finding & reading moved here from the retired Layer 2/3 page (finding, then reading, then the settings)
      case'scholarships':if(tab==='reading')return <div className="m-page-stack" data-scholarships-merged><SectionTitle title="Finding scholarships" subtitle="Countries switched on and the sources for each."/><ScholarshipLayer layer={1} rank={rank} onError={err}/><SectionTitle title="Reading scholarships" subtitle="Discovery and reading by country, refusals, the jobs and their limits."/><ScholarshipLayer layer={2} rank={rank} onError={err}/><ScholarshipSettings rank={rank} onError={err}/></div>
        if(tab==='coverage')return <div className="m-page-stack"><ScholarshipCoverage rank={rank} onError={onError} navigate={navigate}/>{/* v2.16.0 (Platform Admin written review 13 Nov 2026 22:10): Coverage keeps the extraction's operational results and links to its configuration on Models & services › AI */}<LazyFold className="m-panel" data="scholarship-extraction" open={routeParams?.get?.('at')==='sch-extraction'} summary={<><strong data-anchor="sch-extraction">Extraction results</strong> <small>Pages waiting, cost today, re-check and re-read, and the AI's recent answers. Its configuration is in Models &amp; services</small></>}>{()=><ScholarshipExtraction part="results" onError={onError}/>}</LazyFold></div>;return <div className="m-page-stack"><AttachmentNotes focus="scholarships"/><ScholarshipWorkspace rank={rank} onError={onError} navigate={navigate} initialId={focusId}/></div>
      case'destination':return <DestinationData tab={tab} rank={rank} onError={onError}/> // v2.16.19 RM0F (decision G-2)
      case'rankings':
        if(tab==='compare')return <ComparisonWorkspace routeParams={routeParams} navigate={navigate} onError={onError}/>
        // v2.15.301 (Platform Admin, 20 Oct 2026): Ranking imports moved here from Reference data
        // SS-020 step 5 (Decision 269): QILT and PRISMS data open here (View data, every role); the dataset register and imports stay rank 4
        if(tab==='datasets'){const data=['qilt','prisms'].includes(routeParams?.get?.('data'))?routeParams.get('data'):'',view=k=>navigate('rankings',k?{tab:'datasets',data:k}:{tab:'datasets'})
          return <div className="m-page-stack"><div className="pg-views" role="toolbar" aria-label="View data" data-view-data-bar>{[['qilt','QILT outcomes'],['prisms','PRISMS student flow']].map(([k,l])=><button key={k} type="button" className={`pg-view${data===k?' is-on':''}`} aria-pressed={data===k} onClick={()=>view(data===k?'':k)}>View data: {l}</button>)}</div>
            {data==='qilt'&&<section data-dataset-view="qilt"><Qilt onError={onError}/></section>}{data==='prisms'&&<section data-dataset-view="prisms"><Prisms onError={onError}/></section>}
            {rank>=4&&<StatisticsDatasets rank={rank} onView={view}/>}{rank>=4&&<section data-ranking-imports><RankingImportPanel onError={onError} routeParams={routeParams} navigate={navigate}/></section>}{rank>=4&&<RankingEditions/>}</div>}
        return <StatisticsRankings onError={onError} navigate={navigate} rank={rank} routeParams={routeParams}/>
      // v2.15.301: Flags moved to Layer 2/3 › Flags
      // CF-247 s1946 UI-CoverageCompleteness (Platform Admin 13 Dec 2026 19:53): Courses is one screen (dashboard, every field, ETA, trend, link refresh)
      case'coverage':return tab==='attributes'?<CoverageAttributes rank={rank}/>:<StudySearchCoverage rank={rank} onError={err}/>
      // v2.15.301 (Platform Admin, 20 Oct 2026, "Merge into one Sources page"): one Sources page with a layer filter; registers first
      case'layer1':return <SourcesPage routeParams={routeParams} navigate={navigate}/>
      // v2.15.301 (Platform Admin, 20 Oct 2026, "One list with a type filter"): Key dates and Reference sources in one list
      case'reference':return <ReferenceList routeParams={routeParams} navigate={navigate} onError={err}/>
      // CF-247 UI-V743-Navigation (Platform Admin 19 Dec 2026 18:42, admin PR 3876): the Layer 2/3 page is split along the v7.4.3 flow (nav-map.js
      // MOVED_LAYER23). Readers › Reader workbench holds the reader screens; Admission › Data delivery the delivery lanes; Enrich fields and
      // Enrichment plan are retired (their addresses open the Reader workbench).
      case'readers':
        // CF-247 s2003 (v7.4.3 UI-ReaderGateMaintenance): the first failed stage of every open key, university by university
        if(tab==='maintenance')return <div className="m-page-stack"><ReaderGateMaintenance onError={err}/></div>
        if(tab==='universities'){const build=routeParams?.get?.('build')||''
          return <div className="m-page-stack">{build&&<section className="m-panel" data-uni-build-open={build}><SectionTitle title="Reader readiness" subtitle="This university's eight fields: Ready, Review or Not ready, and what each would add." action={<a className="cf-link" href={hrefFor('readers','universities')}>Close</a>}/><BuildAdapter key={build} rank={rank} onError={err} initialProvider={build}/></section>}
            <LazyFold className="m-panel" data="uni-build-waves" summary={<strong>Reader readiness: every university and the waves</strong>}>{()=><BuildAdapter rank={rank} onError={err}/>}</LazyFold>
            {/* CF-247 s1902 (Platform Admin approval 11 Dec 2026): the field check ledger, per university: checked, new, changed, same, absent on page, held, no page */}
            <LazyFold className="m-panel" data="uni-field-checks" summary={<strong>Field checks: what each university's last checks found</strong>}>{()=><FieldCheckReport onError={err}/>}</LazyFold>
            <AdaptersWorkspace merged rank={rank} actorId={actorId} onError={err} routeParams={routeParams}/></div>}
        return <div className="m-page-stack"><AdapterBuilderTab rank={rank} onError={err} initialProvider={routeParams?.get?.('provider')||''}/></div>
      // SS-020 step 4 (Decision 269): Operations takes in Progress (where the universities are, journeys, every hour); CF-247 UI-V743-Navigation: Admission › Data delivery
      case'delivery':return <div className="m-page-stack"><RunNowCard rank={rank} onError={err}/><AdmitNowCard rank={rank} onError={err}/><Layer23Operations rank={rank} actorId={actorId} onError={err}/><LaneFunnels rank={rank} onError={err}/><IntakeRunValidate rank={rank}/><ProcessResults rank={rank}/><section data-operations-progress><Progress routeParams={routeParams} rank={rank} onError={onError}/></section><DeliveryOperatorFolds rank={rank} routeParams={routeParams} onError={err}/></div>
      // v2.15.252 (Platform Admin, 12 Oct 2026): Layer 3 AI validation and Layer 4 AI send-back tab retired; adapters admit the values.
      // v2.15.253 (Platform Admin, 12 Oct 2026): Flagged values, Fee rules, Attributes, Scholarship publishing and Blocks retired (old addresses redirect in nav-map.js).
      // v2.15.300 (Platform Admin, 20 Oct 2026): Review queue, AI could not decide and Websites to find retired into the Inbox kinds.
      // CF-247 UI-V743-Navigation: Flags moved here from the retired Layer 2/3 page
      case'layer4':return tab==='holds'?<FlagsPanel onError={onError}/>:<Layer4Inbox onError={err} routeParams={routeParams}/>
      case'governance':return <HumanEditsAudit key={tab} tab={tab} rank={rank} onError={err}/>
      // v2.15.300: Screen use (Platform Admin) under the health checks, to decide which screens retire
      // v2.15.301: Capacity moved to the Go-live checklist; Storage & retention is a tab here
      case'health':return tab==='completeness'?<CompletenessReport rank={rank} onError={onError}/>:tab==='storage'?<RetentionScreen onError={onError}/>:tab==='queues'?<div className="m-page-stack" data-queues-yield><PimBacklink/>{/* SS-020 step 3 (Decision 269, Final board F31: lanes first): Pipeline yield moved here from Integration queue; PIM Admin and above, as before (server checks too) */}{rank>=5&&<PipelineYield onError={onError}/>}<QueueWatch onError={onError}/><BoostQueue onError={onError}/></div>:tab==='integration'?<IntegrationQueue onError={onError}/>:<><PlatformHealth onError={onError}/>{rank>=6&&<ScreenUse onError={onError}/>}</>
      case'jobs':return tab==='tasks'?<AdminTasks rank={rank} onError={onError}/>:tab==='automations'?<div className="m-page-stack"><PimBacklink/><JobsMonitor/><Automations onError={err}/><ScheduledRuntimeHealth onNavigate={hash=>{location.hash=hash}}/></div>:<JobsWorkspace/>
      // CF-247 UI-V743-Navigation: Sources › University pages & captures: Saved copies (was Evidence) and Course pages (was Layer 2/3 › Course sources)
      case'evidence':return tab==='pages'?<CourseSources rank={rank} onError={err}/>:<EvidenceWorkspace onError={onError} navigate={navigate} routeParams={routeParams}/>
      // CF-247 (16 Oct 2026): calls to the API version URLs (zoho-api-v2 first), by key and action; v2.15.301 Settings › API usage
      // v2.16.12 (Platform Admin 16 Nov 2026 08:22): Environment & integrations moved to its own Integrations tab; the Settings tab is the settings only
      case'environment':if(tab==='api')return <ApiUsagePanel onError={onError}/>;if(tab==='backup')return rank>=6?<SettingsBackup onError={err}/>:null;if(tab==='portal')return rank>=6?<PortalBrandingSettings onError={err}/>:null;if(tab==='engine')return rank>=6?<EngineControl onError={err}/>:null;if(tab==='integrations')return rank>=6?<div className="m-page-stack" data-settings-integrations><EnvironmentMigrationWorkspace rank={rank} onError={onError} view="integrations"/></div>:null;return <><PipelineSettings onError={err}/><p className="l3v-note" data-integrations-moved>Keys for outside services, platform resources and the services overview are on <a className="cf-link" href={hrefFor('environment','integrations')}>Settings › Integrations</a>.</p></>
      // Clean-up batch 2 (9 Oct 2026): Source profiles and the Layer 2 workload defaults were retired; the provider registry and keys stay.
      // v2.15.300 (Platform Admin, 20 Oct 2026): Scrapers & fetchers is Models & services › Fetchers
      // v2.16.0 (Platform Admin 13 Nov 2026 19:14 to 19:36): the AI tab is one page of four panes (OpenRouter key and usage, Models, Services,
      // Recent usage). The scholarship extraction workspace (sample pages, qualification, instructions) is a section of Scholarships › Coverage.
      case'services':return tab==='ai'?<AiModelsServices onError={err} focusService={routeParams?.get?.('service')||''}/>:rank>=4?<ServicesLimits rank={rank} err={err} routeParams={routeParams}/>:null
      case'migration':return <div className="m-page-stack"><EnvironmentMigrationWorkspace rank={rank} onError={onError} view="migration"/><PlatformMaturity rank={rank} onError={onError} view="golive"/>{/* v2.15.301: Capacity (was Platform health › Capacity) */}<section data-golive-capacity><PlatformMaturity rank={rank} onError={onError} view="capacity"/></section>{/* v2.15.228: the Reset database control was retired (Platform Admin, 9 Oct 2026) */}</div>
      // v2.15.301 (Platform Admin, 20 Oct 2026): Data model retired (its address opens Coverage › Attributes); Storage & retention is a Platform health tab
      case'users':if(tab==='templates')return <AuthEmailTemplates rank={rank} onError={onError}/> // v2.16.20 Links & Email Templates
        return <AccessRolesEmbedded actorId={actorId}/>
      case'contacts':return <ProviderContactsWorkspace rank={rank} onError={onError} navigate={navigate} initialProviderId={routeParams?.get?.('provider_id')||''}/>
      default:return <EmptyState icon={AlertTriangle} title="Page not found" text="This address does not match a page. Use the menu to continue."/>
    }
  }
}


// v2.15.291: used while the dataset registry is read, or if it cannot be read (same list the retired enhancer used).
const STAT_REGISTRY_FALLBACK=[
 {dataset_key:'qilt',label:'QILT',dataset_type:'statistics',description:'Quality Indicators for Learning and Teaching',display_enabled:true,display_order:10,compare_enabled:true},
 {dataset_key:'prisms',label:'PRISMS',dataset_type:'statistics',description:'International student-flow observations',display_enabled:true,display_order:20,compare_enabled:true},
 {dataset_key:'qs_wur',label:'QS World University Rankings',dataset_type:'ranking',description:'Imported QS World University Ranking editions',display_enabled:true,display_order:30,compare_enabled:true,source_system_code:'qs_wur'},
 {dataset_key:'the_wur',label:'Times Higher Education',dataset_type:'ranking',description:'Imported Times Higher Education ranking editions',display_enabled:true,display_order:40,compare_enabled:true,source_system_code:'the_wur'}
]
// A dataset added in the registry and switched on, with no dedicated card yet: name, description, latest figures and its details.
function StatDatasetCard({item,systems,onOpen,navigate}){
 const r=(systems||[]).find(x=>x.code===item.source_system_code||x.system_code===item.source_system_code)||null
 const headline=r?.latest_edition||r?.edition_year||'Configured',detail=r?.observations?`${fmtNumber(r.observations)} observations${r.mapped_observations!=null?` · ${fmtNumber(r.mapped_observations)} mapped`:''}`:'No accepted observations yet.'
 return <article className="m-stats-card" data-dataset-key={item.dataset_key}><span>{item.label}</span>{item.description&&<p className="cf-stat-desc">{item.description}</p>}<strong>{headline}</strong><small>{detail}</small><div><button onClick={()=>onOpen({item,summary:detail})}>Open dataset</button>{item.compare_enabled&&<button onClick={()=>navigate('Compare',{type:'provider'})}>Compare</button>}</div></article>
}
function StatDatasetDialog({value,onClose,navigate}){
 const{item,summary}=value
 useEffect(()=>{const k=e=>{if(e.key==='Escape')onClose()};addEventListener('keydown',k);return()=>removeEventListener('keydown',k)},[onClose])
 return <div className="cf-stat-dialog-backdrop" onClick={e=>{if(e.target===e.currentTarget)onClose()}}><section className="cf-stat-dialog" role="dialog" aria-modal="true" aria-label={item.label}><h3>{item.label}</h3><p>{item.description}</p><small><b>Type:</b> {item.dataset_type} · <b>Authority:</b> {item.source_authority||'Governed source'}</small>{summary&&<p>{summary}</p>}<div className="cf-stat-dialog-actions"><button onClick={()=>{onClose();navigate('Compare',{type:'provider'})}}>Compare</button><button onClick={onClose}>Close</button></div></section></div>
}

function StatisticsRankings({onError,navigate,rank,routeParams}){
 const[qilt,setQilt]=useState(null),[prisms,setPrisms]=useState(null),[ranking,setRanking]=useState(null),[busy,setBusy]=useState(true)
 const[rankingYears,setRankingYears]=useState({qs:[],the:[]}),[rankingSelection,setRankingSelection]=useState({qs:'',the:''})
 // v2.15.291: the dataset registry (Rankings & statistics › Datasets) decides which cards show, in what order, with what
 // description; edition figures follow the chosen edition. Moved from the retired StatisticsDatasetEnhancer.js, which
 // rewrote these cards after the page was drawn.
 const[registry,setRegistry]=useState(STAT_REGISTRY_FALLBACK),[rankingEditions,setRankingEditions]=useState({qs:[],the:[]}),[datasetDialog,setDatasetDialog]=useState(null)
 useEffect(()=>{let live=true;supabase.rpc('statistics_dataset_registry_read').then(({data,error})=>{if(live&&!error&&Array.isArray(data))setRegistry(data)}).catch(()=>{});return()=>{live=false}},[])
 useEffect(()=>{let live=true;setBusy(true);Promise.all([
  api.qiltPage({limit:1,offset:0,sort:'year',direction:'desc'}).catch(e=>({error:e})),
  api.prismsPage({limit:1,offset:0,sort:'period',direction:'desc'}).catch(e=>({error:e})),
  api.rankingSummary().catch(e=>({error:e})),
  api.rankingFilters('qs_wur').catch(e=>({error:e})),
  api.rankingFilters('the_wur').catch(e=>({error:e}))
 ]).then(([q,p,r,qsf,thef])=>{if(!live)return;if(q?.error)onError?.(q.error.message);else setQilt(q);if(p?.error)onError?.(p.error.message);else setPrisms(p);if(r?.error)onError?.(r.error.message);else setRanking(r);const qy=(qsf?.years||[]).map(String),ty=(thef?.years||[]).map(String);setRankingYears({qs:qy,the:ty});setRankingEditions({qs:qsf?.editions||[],the:thef?.editions||[]});setRankingSelection(x=>({qs:x.qs&&qy.includes(x.qs)?x.qs:(qy[0]||''),the:x.the&&ty.includes(x.the)?x.the:(ty[0]||'')}))}).finally(()=>live&&setBusy(false));return()=>{live=false}},[])
 const q=qilt?.items?.[0]||qilt?.rows?.[0]||null,p=prisms?.items?.[0]||prisms?.rows?.[0]||null
 const qYear=q?[q.collection_year_from,q.collection_year_to].filter(Boolean).join('–'):'—'
 const pPeriod=p?fmtPeriod(p.period_start,p.period_end):'—' // UI audit Phase 1: a reader's range ("2025", "Jan 2025 – Jun 2025"), not raw dates
 const systems=ranking?.systems||[],qs=systems.find(x=>x.code==='qs_wur'),the=systems.find(x=>x.code==='the_wur')
 const activeDataset=routeParams?.get?.('dataset')||'',activeYear=routeParams?.get?.('year')||''
 useEffect(()=>{if(activeDataset==='qs_wur'&&activeYear&&rankingYears.qs.includes(String(activeYear)))setRankingSelection(x=>({...x,qs:String(activeYear)}));if(activeDataset==='the_wur'&&activeYear&&rankingYears.the.includes(String(activeYear)))setRankingSelection(x=>({...x,the:String(activeYear)}))},[activeDataset,activeYear,rankingYears.qs.join('|'),rankingYears.the.join('|')])
 const openRanking=(system,key)=>{const selected=rankingSelection[key]||rankingYears[key][0]||'';if(selected)navigate('Statistics & Rankings',{dataset:system,year:selected})}
 const statCards=registry.filter(x=>x?.display_enabled).sort((a,b)=>Number(a.display_order||0)-Number(b.display_order||0))
 const statDesc=key=>{const d=registry.find(x=>x?.dataset_key===key)?.description;return d?<p className="cf-stat-desc">{d}</p>:null}
 // REQ-106 (India team 20 Nov 2026): each card is named as the registry names it (the short name with its full form) and says who publishes it
 const statLabel=(key,fallback)=>registry.find(x=>x?.dataset_key===key)?.label||fallback
 const statSource=key=>{const a=registry.find(x=>x?.dataset_key===key)?.source_authority;return a?<small className="cf-stat-source" data-stat-source>Published by {a}</small>:null}
 const editionDetail=(key,system)=>{const year=rankingSelection[key]||rankingYears[key][0]||'',e=rankingEditions[key].find(x=>String(x?.year)===String(year))
  if(e)return `${fmtNumber(e.observations||0)} observations · ${fmtNumber(e.mapped_observations||0)} mapped`
  return system?.accepted_editions?`${fmtNumber(system.observations||0)} observations · ${fmtNumber(system.mapped_observations||0)} mapped`:'No accepted edition applied yet.'}
 if(['qs_wur','the_wur'].includes(activeDataset))return <div className="m-page-stack"><RankingDatasetPanel system={activeDataset} year={activeYear} navigate={navigate} onError={onError}/></div>
 return <div className="m-page-stack">
  <section className="m-panel">
   <PanelTitle icon={BarChart3} title="Statistics & Rankings" subtitle="One verification workspace for contextual statistics, ranking editions, coverage and provenance."/>
   <div className="m-stats-grid">
    {statCards.map(item=><React.Fragment key={item.dataset_key}>{({
    qilt:()=><article className="m-stats-card" data-dataset-key="qilt"><span>{statLabel('qilt','QILT')}</span>{statDesc('qilt')}{statSource('qilt')}<strong>{busy?'…':fmtNumber(qilt?.total||0)}</strong><small>observations · latest period {qYear}</small><div><button onClick={()=>navigate('rankings',{tab:'datasets',data:'qilt'})}>View data</button><button onClick={()=>navigate('Compare',{type:'provider'})}>Compare</button></div></article>,
    prisms:()=><article className="m-stats-card" data-dataset-key="prisms"><span>{statLabel('prisms','PRISMS')}</span>{statDesc('prisms')}{statSource('prisms')}<strong>{busy?'…':fmtNumber(prisms?.total||0)}</strong><small>observations · latest period {pPeriod}</small><div><button onClick={()=>navigate('rankings',{tab:'datasets',data:'prisms'})}>View data</button><button onClick={()=>navigate('Compare',{type:'provider'})}>Compare</button></div></article>,
    qs_wur:()=><article className="m-stats-card" data-dataset-key="qs_wur"><span>{statLabel('qs_wur','QS World University Rankings')}</span>{statDesc('qs_wur')}{statSource('qs_wur')}<div className="m-ranking-card-picker"><label>Edition<select aria-label="QS ranking edition" value={rankingSelection.qs||rankingYears.qs[0]||''} onChange={e=>setRankingSelection(x=>({...x,qs:e.target.value}))}>{rankingYears.qs.map((y,i)=><option key={y} value={y}>{y}{i===0?' · latest':''}</option>)}</select></label></div><strong>{rankingSelection.qs||qs?.latest_edition||'—'}</strong><small>{editionDetail('qs',qs)}</small><div><button disabled={!rankingYears.qs.length} onClick={()=>openRanking('qs_wur','qs')}>Open Dataset</button><button onClick={()=>navigate('Compare',{type:'provider'})}>Compare</button></div></article>,
    the_wur:()=><article className="m-stats-card" data-dataset-key="the_wur"><span>{statLabel('the_wur','Times Higher Education')}</span>{statDesc('the_wur')}{statSource('the_wur')}<div className="m-ranking-card-picker"><label>Edition<select aria-label="THE ranking edition" value={rankingSelection.the||rankingYears.the[0]||''} onChange={e=>setRankingSelection(x=>({...x,the:e.target.value}))}>{rankingYears.the.map((y,i)=><option key={y} value={y}>{y}{i===0?' · latest':''}</option>)}</select></label></div><strong>{rankingSelection.the||the?.latest_edition||'—'}</strong><small>{editionDetail('the',the)}</small><div><button disabled={!rankingYears.the.length} onClick={()=>openRanking('the_wur','the')}>Open Dataset</button><button onClick={()=>navigate('Compare',{type:'provider'})}>Compare</button></div></article>
    })[item.dataset_key]?.()||<StatDatasetCard item={item} systems={systems} onOpen={setDatasetDialog} navigate={navigate}/>}</React.Fragment>)}
   </div>
   {datasetDialog&&<StatDatasetDialog value={datasetDialog} onClose={()=>setDatasetDialog(null)} navigate={navigate}/>}
  </section>
  <section className="m-panel">
   <div className="m-stats-section-head"><div><h3>Coverage & verification</h3><p>Use dataset drill-downs to inspect exact observations. Ranking coverage, edition filters, Provider mapping and Evidence remain publisher-specific.</p></div><button className="m-secondary" onClick={()=>navigate('Compare',{type:'provider'})}><ArrowLeftRight size={15}/>Open Compare</button></div>
   <div className="m-stats-notes">
    <div><b>Provider context</b><span>QILT, PRISMS and institutional rankings retain their native source grain.</span></div>
    <div><b>Years / editions</b><span>QS and THE use independent edition selectors; Compare retains its own per-ranking edition controls.</span></div>
    <div><b>Evidence</b><span>Every accepted value links back to the source page it came from.</span></div>
    <div><b>Historical publisher files</b><span>{rank>=4?'Ranking files are imported on Rankings &amp; statistics › Datasets.':'Import controls are restricted to authorised operator roles.'}</span></div>
   </div>
  </section>
 </div>
}

function RankingDatasetPanel({system,year,navigate,onError}){
 // v2.15.135 (Decision 208): filters by country, state, provider and link; a linked provider opens its record; a
 // ranked university with no provider can be linked by a Curator (suggestions + search). Links are kept up to date by
 // the job "Link ranked universities to providers".
 const[filters,setFilters]=useState(null),[opts,setOpts]=useState(null),[data,setData]=useState(null),[query,setQuery]=useState(''),[offset,setOffset]=useState(0),[sort,setSort]=useState('rank'),[direction,setDirection]=useState('asc'),[busy,setBusy]=useState(false)
 const[country,setCountry]=useState(''),[state,setState]=useState(''),[providerId,setProviderId]=useState(''),[link,setLink]=useState(''),[picking,setPicking]=useState(null),[reload,setReload]=useState(0)
 const debounced=useDebounce(query,260),label=system==='qs_wur'?'QS World University Rankings':'Times Higher Education'
 useEffect(()=>{let live=true;api.rankingFilters(system).then(x=>live&&setFilters(x)).catch(e=>onError?.(e.message));return()=>{live=false}},[system])
 const years=(filters?.years||[]).map(String),selectedYear=years.includes(String(year))?String(year):(years[0]||String(year||''))
 useEffect(()=>{let live=true;if(!system||!selectedYear)return;api.rankingFilterOptions({systemCode:system,editionYear:selectedYear,country}).then(x=>live&&setOpts(x)).catch(e=>onError?.(e.message));return()=>{live=false}},[system,selectedYear,country,reload])
 useEffect(()=>{setState('');setProviderId('')},[country])
 useEffect(()=>{setOffset(0)},[system,selectedYear,debounced,sort,direction,country,state,providerId,link])
 useEffect(()=>{let live=true;if(!system||!selectedYear)return;setBusy(true);api.rankingObservations({limit:50,offset,query:debounced,systemCode:system,editionYear:selectedYear,country,state,providerId,link,sort,direction}).then(x=>live&&setData(x)).catch(e=>onError?.(e.message)).finally(()=>live&&setBusy(false));return()=>{live=false}},[system,selectedYear,debounced,offset,sort,direction,country,state,providerId,link,reload])
 const rows=data?.items||[],total=Number(data?.total||0),canLink=Boolean(opts?.can_link)
 const countryOptions=(opts?.countries||[]).map(c=>({value:c.value,label:c.value,meta:`${fmtNumber(c.count)} ranked${c.in_catalogue?' · in catalogue':''}`}))
 const stateOptions=(opts?.states||[]).map(x=>({value:x.value,label:x.label,meta:`${fmtNumber(x.count)} ranked`}))
 const providerOptions=(opts?.providers||[]).map(x=>({value:x.value,label:x.label}))
 const linkOptions=[{value:'linked',label:'Linked to a provider'},{value:'not_linked',label:'Not linked'}]
 const sortHead=(key,title)=><button type="button" onClick={()=>{if(sort===key)setDirection(x=>x==='asc'?'desc':'asc');else{setSort(key);setDirection('asc')}}}>{title}{sort===key?(direction==='asc'?' ↑':' ↓'):''}</button>
 return <section className="m-panel" data-react-ranking-viewer="1">
  <div className="m-workspace-head"><div><div className="m-section-kicker">Imported ranking dataset</div><h2>{label}</h2><p>Accepted values for the selected edition. Universities are linked to our providers in the same country when the names agree; close matches wait for a person.</p></div><label className="m-ranking-dataset-edition">Edition<select aria-label={`${label} dataset edition`} value={selectedYear} onChange={e=>navigate('Statistics & Rankings',{dataset:system,year:e.target.value})}>{years.map((y,i)=><option key={y} value={y}>{y}{i===0?' · latest':''}</option>)}</select></label></div>
  <div className="m-search-row"><label className="m-searchbox"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Search publisher institution or mapped Provider…"/>{query&&<button onClick={()=>setQuery('')}><X size={14}/></button>}</label></div>
  <div className="m-filter-bar" data-ranking-filters><FilterSelect label="Country" value={country} onChange={v=>setCountry(v)} options={countryOptions}/>{stateOptions.length>0&&<FilterSelect label="State" value={state} onChange={v=>setState(v)} options={stateOptions}/>}<FilterSelect label="Provider" value={providerId} onChange={v=>setProviderId(v)} options={providerOptions}/><FilterSelect label="Link" value={link} onChange={v=>setLink(v)} options={linkOptions}/></div>
  {opts&&<p className="m-help rl-summary" data-ranking-link-summary>{fmtNumber(opts.linked||0)} linked to a provider · {fmtNumber(opts.not_linked||0)} not linked{country?` in ${country}`:''}{Number(opts.not_linked_in_catalogue_countries||0)>0?` · ${fmtNumber(opts.not_linked_in_catalogue_countries)} of those are in a country we hold providers for`:''}</p>}
  <div className="dense-table-wrap"><table className="dense-table m-fluid-table"><thead><tr><th>{sortHead('institution','Publisher institution')}</th><th>{sortHead('provider','Canonical Provider')}</th><th>{sortHead('rank','Rank')}</th><th>{sortHead('score','Overall score')}</th><th>{sortHead('country','Country')}</th><th><span>State</span></th><th><span>Evidence</span></th></tr></thead><tbody>{rows.length?rows.map((x,i)=><React.Fragment key={`${x.publisher_institution_name||i}-${x.rank_display||x.rank_exact||''}`}><tr><td className="primary-cell">{x.publisher_institution_name||'—'}<small style={{display:'block',color:'var(--cf-slate-400)'}}>{x.ranking_name||label}</small></td>
   <td>{x.provider_id?<button type="button" className="m-link-button rl-provider-link" onClick={()=>navigate('Providers',{id:x.provider_id})}>{x.provider_name}</button>:<span className="rl-unlinked">Not linked{canLink&&x.publisher_institution_id&&<button type="button" className="m-secondary compact" onClick={()=>setPicking(picking===x.publisher_institution_id?null:x.publisher_institution_id)}><Link2 size={12}/>Link</button>}</span>}</td>
   <td>{x.rank_display||x.rank_exact||'—'}</td><td>{x.overall_score==null?'—':x.overall_score}</td><td>{x.country_text||'—'}</td><td>{x.state_code?x.state_code.replace(/^[A-Z]{2}-/,''):'—'}</td><td>{x.evidence_artifact_id?<button className="m-secondary compact" onClick={()=>navigate('Evidence',{id:x.evidence_artifact_id})}>Open Evidence</button>:'—'}</td></tr>
   {picking&&picking===x.publisher_institution_id&&<tr><td colSpan="7"><RankingLinkPicker row={x} onClose={()=>setPicking(null)} onLinked={()=>{setPicking(null);setReload(r=>r+1)}}/></td></tr>}</React.Fragment>):<tr><td colSpan="7"><EmptyInline text={busy?'Loading ranking observations…':'No accepted observations match this edition, filters and search.'}/></td></tr>}</tbody></table></div>
  <Pager offset={offset} limit={50} total={total} onOffset={setOffset}/>
 </section>
}


// v2.15.231 (Platform Admin, 10 Oct 2026: "Simple logo list"): which providers have a logo and which do not. The old
// logo-finding pipeline (discovered, acquired, approved, blocked) was retired in clean-up batch 6; a logo is added or
// replaced by clicking the logo in the provider's panel.
function ProviderAssetsWorkspace({onError,navigate}){
 const[finder,setFinder]=useState(null)
 const[summary,setSummary]=useState(null),[data,setData]=useState(null),[country,setCountry]=useState('AU'),[state,setState]=useState(''),[query,setQuery]=useState(''),[offset,setOffset]=useState(0),[busy,setBusy]=useState(false)
 const debounced=useDebounce(query,260)
 const countries=[{value:'AU',label:'Australia'},{value:'NZ',label:'New Zealand'},{value:'CA',label:'Canada'},{value:'',label:'All countries'}]
 const states=[{value:'',label:'All providers'},{value:'approved',label:'With a logo'},{value:'missing',label:'No logo'}]
 function load(){setBusy(true);logoCapability().then(c=>setFinder(c?.finder||null));return Promise.all([api.providerAssetSummary({countryCode:country,query:debounced}),api.providerAssetCoverage({limit:50,offset,countryCode:country,query:debounced,state})]).then(([s,p])=>{setSummary(s);setData(p)}).catch(e=>onError?.(e.message)).finally(()=>setBusy(false))}
 useEffect(()=>{load()},[country,state,debounced,offset])
 useEffect(()=>setOffset(0),[country,state,debounced])
 const rows=data?.items||[],total=Number(data?.total||0),all=Number(summary?.expected||0),withLogo=Number(summary?.approved||0)
 return <div className="m-page-stack" data-logo-list>
  <div className="cf-metric-grid">
   <Metric label="Providers" value={busy?'…':fmtNumber(all)} detail="Active, in the selected country" icon={Building2}/>
   <Metric label="With a logo" value={busy?'…':fmtNumber(withLogo)} detail={all?`${Math.round(withLogo/all*100)}% of providers`:'—'} icon={CheckCircle2} tone="success"/>
   <Metric label="No logo" value={busy?'…':fmtNumber(Math.max(0,all-withLogo))} detail="Click a logo to add one, or let the logo finder look" icon={AlertTriangle} tone={all-withLogo>0?'warning':'success'}/>
  </div>
  <section className="m-panel">
   <div className="m-workspace-head"><div><h2>Logos</h2><p>Click a logo to upload one, give an image address, or ask the logo finder to look on the provider's website. The logo finder also works through providers with no logo every 10 minutes.{finder&&<> Logo finder so far: {fmtNumber(finder.found||0)} found, {fmtNumber(finder.not_found||0)} not found, {fmtNumber(finder.waiting||0)} waiting.</>}</p></div><button className="m-secondary compact" onClick={load}><RefreshCw size={14}/>Refresh</button></div>
   <div className="m-search-row"><label className="m-searchbox"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Search provider…"/>{query&&<button onClick={()=>setQuery('')}><X size={14}/></button>}</label></div>
   <div className="m-filter-bar"><FilterSelect label="Country" value={country} onChange={v=>setCountry(v)} options={countries}/><FilterSelect label="Logo" value={state} onChange={v=>setState(v)} options={states}/></div>
   <div className="dense-table-wrap"><table className="dense-table"><thead><tr><th><span>Provider</span></th><th><span>Country</span></th><th><span>Logo</span></th><th><span>Checked</span></th><th><span>Open</span></th></tr></thead><tbody>{rows.length?rows.map(r=>{const has=r.coverage_state==='approved'&&Boolean(r.primary_mime_type);return <tr key={r.provider_id} data-logo-row={has?'yes':'no'}><td className="primary-cell"><ProviderBrand providerId={r.provider_id} name={r.provider_name} size={28} editable/></td><td>{r.country_code}</td><td><StatusChip tone={has?'success':'warning'} label={has?'Has logo':'No logo'}/></td><td>{r.primary_verified_at?fmtDate(r.primary_verified_at):'—'}</td><td><button className="m-secondary compact" onClick={()=>navigate?.('Providers',{id:r.provider_id})}>Open provider</button></td></tr>}):<tr><td colSpan="5"><EmptyInline text={busy?'Loading…':'No matching providers.'}/></td></tr>}</tbody></table></div>
   <Pager offset={offset} limit={50} total={total} onOffset={setOffset}/>
  </section>
 </div>
}

function RankingImportPanel({onError,routeParams,navigate}){
 const requested=routeParams?.get?.('system'),presetSystem=['qs_wur','the_wur','arwu'].includes(requested)?requested:'qs_wur',presetYear=routeParams?.get?.('year')||String(rankingDefaultYear(presetSystem))
 const makeForm=(system=presetSystem,year=presetYear)=>({systemCode:system,editionYear:String(year),publisherName:rankingPublisherName(system),sourceUrl:rankingSourceUrl(system),methodologyUrl:'',licensingNote:'Authorised publisher Evidence obtained for StudySearch ingestion.',revisionNote:'',mode:'file'})
 const[form,setForm]=useState(makeForm()),[files,setFiles]=useState([]),[busy,setBusy]=useState(false),[saved,setSaved]=useState(''),[imports,setImports]=useState([]),[detected,setDetected]=useState(null),[advanced,setAdvanced]=useState(false),[processingId,setProcessingId]=useState(''),[lastParsedKey,setLastParsedKey]=useState(''),[overwriteKey,setOverwriteKey]=useState(''),[historySystem,setHistorySystem]=useState('all')
 useEffect(()=>{let live=true;loadRankingSources().then(()=>{if(live)setForm(x=>x.sourceUrl?x:{...x,sourceUrl:rankingSourceUrl(x.systemCode)})});return()=>{live=false}},[])
 const sameEditionImports=imports.filter(x=>x.system_code===form.systemCode&&String(x.edition_year)===String(form.editionYear))
 const existingCountries=[...new Set(sameEditionImports.flatMap(x=>Array.isArray(x.detected_scope)?x.detected_scope:[]).map(x=>String(x||'').trim()).filter(Boolean))]
 const selectedCountries=Array.isArray(detected?.countries)?detected.countries:[]
 const newCountries=selectedCountries.filter(x=>!existingCountries.includes(x)),overlapCountries=selectedCountries.filter(x=>existingCountries.includes(x))
 const addingCountryScope=!!sameEditionImports.length&&!!selectedCountries.length&&newCountries.length===selectedCountries.length
 const load=async()=>{try{const x=await api.rankingImports({limit:100});setImports(x?.items||[]);return x?.items||[]}catch(e){onError?.(e.message);return[]}}
 useEffect(()=>{load()},[])
 const editionKey=(system=form.systemCode,year=form.editionYear)=>system+':'+String(year)
 const clearOutcome=()=>{setSaved('');setOverwriteKey('')}
 const patch=(k,v)=>{if(k==='editionYear'||k==='systemCode')clearOutcome();setForm(x=>({...x,[k]:v}))}
 const chooseSystem=v=>{clearOutcome();setFiles([]);setDetected(null);setForm(x=>({...x,systemCode:v,editionYear:String(rankingDefaultYear(v)),publisherName:rankingPublisherName(v),sourceUrl:rankingSourceUrl(v),mode:'file'}))}
 async function inspectFiles(nextList){
  const selected=Array.from(nextList||[]);setFiles(selected);setSaved('');setDetected(null)
  if(!selected.length)return
  try{
   let system=null,year=null,rows=0;const countries=new Set()
   for(const next of selected){
    if(!/\.(txt|json)$/i.test(next.name))continue
    const clean=(await next.text()).replace(/^\uFEFF/,'').trim(),m=clean.match(/^Year\s+(\d{4})\s*[\r\n]+/i),headerYear=m?Number(m[1]):null,body=m?clean.slice(m[0].length):clean,payload=JSON.parse(body),d=payload?.data??payload
    let detectedSystem=null,detectedRows=[],detectedYear=headerYear
    if(Array.isArray(d?.universities)){detectedSystem='qs_wur';detectedRows=d.universities;detectedYear=detectedYear||Number(d?.edition_year||payload?.edition_year)}
    else if(Array.isArray(d?.rankings)){detectedSystem='arwu';detectedRows=d.rankings;detectedYear=detectedYear||Number(d?.year||payload?.year)}
    else if(Array.isArray(payload?.data?.data)){detectedSystem='the_wur';detectedRows=payload.data.data}
    if(!detectedSystem)continue
    if(system&&system!==detectedSystem)throw new Error('Selected files contain mixed ranking systems.')
    if(year&&detectedYear&&year!==detectedYear)throw new Error('Selected files contain mixed edition years.')
    system=detectedSystem;year=detectedYear||year;rows+=detectedRows.length
    detectedRows.forEach(r=>{const country=String(r?.country||r?.location||r?.region||'').trim();if(country)countries.add(country)})
   }
   if(system){
    const y=year||Number(form.editionYear)||2026,label=system==='qs_wur'?'QS World University Rankings':system==='the_wur'?'Times Higher Education':'Academic Ranking of World Universities'
    setDetected({system:label,year:y,format:selected.length>1?'Country/multi-page bundle':'Publisher JSON/TXT',rows,countries:[...countries]})
    setForm(x=>({...x,systemCode:system,editionYear:String(y),publisherName:rankingPublisherName(system),sourceUrl:rankingSourceUrl(system),mode:'file'}))
   }
  }catch(err){onError?.(readableError(err))}
 }
 function readableError(err){
  const raw=String(err?.message||err||'Import failed')
  const map={txt_native_json_is_the_only:'This TXT file is supported only when it contains a Times Higher Education native JSON export.',edition_year_mismatch:'The selected edition does not match the year declared in the file.',the_native_json_invalid:'The file is not a valid Times Higher Education native JSON export.',the_native_json_shape_invalid:'The JSON file does not contain the expected Times Higher Education data structure.'}
  return map[raw]||raw.replaceAll('_',' ')
 }
 async function processImport(importId,action='validate'){
  if(!importId)return
  setProcessingId(importId);onError?.('')
  try{
   const r=await api.rankingPublisherControl({action,importId})
   if(action==='validate')setSaved('The imported edition was checked and applied. Any university names that could not be matched wait for review.')
   else setSaved('Edition applied to Statistics & Rankings. Mapping exceptions remain reviewable.')
   await load();return r
  }catch(err){onError?.(readableError(err));throw err}
  finally{setProcessingId('')}
 }
 async function submit(e){
  e.preventDefault();setSaved('')
  const key=editionKey(),existing=imports.find(x=>x.system_code===form.systemCode&&String(x.edition_year)===String(form.editionYear))
  if(existing&&!addingCountryScope&&overwriteKey!==key){
   const scopeText=selectedCountries.length
    ?(newCountries.length&&overlapCountries.length
      ?'This upload mixes new country scope ('+newCountries.join(', ')+') with already-loaded scope ('+overlapCountries.join(', ')+').'
      :'This upload overlaps already-loaded country scope'+(overlapCountries.length?' ('+overlapCountries.join(', ')+')':'')+'.')
    :'Country scope could not be proven from this file.'
   setSaved('WARNING:'+humanise(form.systemCode)+' '+form.editionYear+' already exists ('+humanise(existing.status)+'). '+scopeText+' Registering it creates a new Evidence revision; Apply remains manual and must not overwrite unrelated countries.')
   return
  }
  setBusy(true)
  try{
   let r
   if(!files.length)throw new Error('Choose at least one authorised publisher file.')
   r=await api.uploadRankingPublisherFile({...form,editionYear:Number(form.editionYear),files})
   setFiles([]);setDetected(null);e.currentTarget?.reset?.()
   await load()
   if(r?.import_id)await processImport(r.import_id,'validate')
   await load()
   setLastParsedKey(key);setOverwriteKey('')
   setSaved((r?.duplicate?'Existing Evidence reused. ':'')+humanise(form.systemCode)+' '+form.editionYear+(addingCountryScope&&newCountries.length?' extended with '+newCountries.join(', '):'')+' imported and applied. '+(addingCountryScope?'Existing country scope was preserved and the edition was reapplied automatically.':'Change the edition year or add another country scope before running another import.'))
  }catch(err){onError?.(readableError(err))}
  finally{setBusy(false)}
 }
 return <div className="m-page-stack m-ranking-import-page">
  <section className="m-panel m-ranking-import-compact">
   <div className="m-ranking-import-head"><div><div className="m-section-kicker">Rankings &amp; statistics / Ranking imports</div><h2>Register ranking publisher file</h2><p>File upload is the preferred ranking acquisition route. Upload one global file or combine multiple country/page JSON/TXT files for the same publisher and edition.</p></div><FileCheck2 size={22}/></div>
   <form className="m-ranking-import-form compact" onSubmit={submit}>
    <div className="m-ranking-essentials">
      <label>Ranking system<select value={form.systemCode} onChange={e=>chooseSystem(e.target.value)}><option value="qs_wur">QS World University Rankings</option><option value="the_wur">Times Higher Education</option><option value="arwu">Academic Ranking of World Universities</option></select></label>
      <label>Edition year<select value={form.editionYear} onChange={e=>patch('editionYear',e.target.value)}>{rankingYearOptions(form.systemCode).map(y=><option key={y} value={y}>{y}</option>)}</select></label>
    </div>
    <div className="m-ranking-essentials">
      <label>Publisher file(s)<input type="file" multiple accept=".csv,.xlsx,.json,.txt" onChange={e=>inspectFiles(e.target.files)} required/><small>Select one global file or multiple country/page JSON/TXT files for the same ranking system and year.</small></label>
    </div>
    {detected&&<div className="m-ranking-detected"><CheckCircle2 size={16}/><span><b>{detected.system+' · '+detected.year}</b><small>{detected.format+' · '+fmtNumber(detected.rows||0)+' source rows detected'+(detected.countries?.length?' · '+detected.countries.join(', '):'')}</small>{sameEditionImports.length&&selectedCountries.length?<small className="m-ranking-scope-note">{addingCountryScope?'Add country data · new scope: '+newCountries.join(', '):(newCountries.length?'Mixed scope · new: '+newCountries.join(', ')+' · existing: '+overlapCountries.join(', '):'Existing country scope · this will be treated as a source revision')}</small>:null}</span></div>}
    <button type="button" className="m-ranking-advanced-toggle" aria-expanded={advanced} onClick={()=>setAdvanced(x=>!x)}><Settings2 size={14}/>{advanced?'Hide metadata':'Advanced metadata'}<ChevronDown size={14}/></button>
    {advanced&&<div className="m-ranking-advanced">
      <label>Publisher<input value={form.publisherName} onChange={e=>patch('publisherName',e.target.value)} required/></label>
      <label>Publisher/source URL<input type="url" value={form.sourceUrl} onChange={e=>patch('sourceUrl',e.target.value)} required/></label>
      <label>Methodology URL<input type="url" value={form.methodologyUrl} onChange={e=>patch('methodologyUrl',e.target.value)} placeholder="Optional"/></label>
      <label>Access / licence note<input value={form.licensingNote} onChange={e=>patch('licensingNote',e.target.value)} required/></label>
      <label className="wide">Revision note<input value={form.revisionNote} onChange={e=>patch('revisionNote',e.target.value)} placeholder="Optional edition/correction note"/></label>
    </div>}
    {saved?.startsWith('WARNING:')&&<div className="m-ranking-detected warning"><AlertTriangle size={16}/><span><b>Existing edition</b><small>{saved.slice(8)}</small><button type="button" className="m-secondary compact" onClick={()=>{setOverwriteKey(editionKey());setSaved('Ready to register a new revision for '+humanise(form.systemCode)+' '+form.editionYear+'.')}}>Continue with new revision</button></span></div>}
    <div className="m-ranking-import-actions"><button className="m-primary" disabled={busy||lastParsedKey===editionKey()}>{busy?'Registering…':(lastParsedKey===editionKey()?'Parsed successfully — change year':form.mode==='url'?'Parse import':addingCountryScope?'Add country data & parse':'Register file & parse')}</button>{saved&&!saved.startsWith('WARNING:')&&<span className="success">{saved}</span>}</div>
   </form>
  </section>
  <section className="m-panel m-ranking-import-history">
   <div className="m-ranking-history-head"><div><h3>Imported files</h3><p>Each file is checked and applied automatically; university names that cannot be matched wait for review. Every edition stays listed here.</p></div><div className="m-ranking-import-row-actions"><label className="m-compact-filter">Publisher<select value={historySystem} onChange={e=>setHistorySystem(e.target.value)}><option value="all">All</option><option value="qs_wur">QS</option><option value="the_wur">THE</option><option value="arwu">ARWU</option></select></label><button className="m-secondary compact" onClick={()=>navigate?.('Jobs')}><Workflow size={13}/>Jobs</button></div></div>
   <div className="m-ranking-import-list">{imports.filter(x=>historySystem==='all'||x.system_code===historySystem).length?imports.filter(x=>historySystem==='all'||x.system_code===historySystem).map(x=>{const validating=processingId===x.id,validated=['validated','parsed','reconciled'].includes(x.status),available=['applied','needs_review'].includes(x.status),count=x.validation_summary?.candidate_observations??x.parse_summary?.rows??x.parse_summary?.candidate_observations,job=x.latest_job;return <article key={x.id} className="m-ranking-import-row"><div className="m-ranking-import-identity"><strong>{String(x.system_code||'').toUpperCase()+' '+x.edition_year}</strong><span title={x.original_filename||undefined} data-import-file>{x.uploaded_at?'File uploaded '+fmtDate(x.uploaded_at):'File uploaded'}</span>{Array.isArray(x.detected_scope)&&x.detected_scope.length?<small>Country scope: {x.detected_scope.join(', ')}{Number(x.logical_revision_count||0)>1?' · '+x.logical_revision_count+' source revisions':''}</small>:null}{count!=null&&<small>{fmtNumber(count)} parsed observations</small>}{job&&<small>Latest job: {jobTypeLabel(job.job_type)} · {humanise(job.status)}{Number(x.job_count||0)>1?' · '+x.job_count+' jobs':''}</small>}</div><div className="m-ranking-import-state"><b className={'status '+x.status}>{humanise(x.status)}</b><small>{(x.updated_at||x.uploaded_at)?'Updated '+fmtDateTime(x.updated_at||x.uploaded_at):'—'}</small></div><div className="m-ranking-import-row-actions">{x.status==='uploaded'&&<button disabled={validating} onClick={()=>processImport(x.id,'validate')}>{validating?'Parsing…':'Parse & validate'}</button>}{validated&&<button className="primary" disabled={validating} onClick={()=>processImport(x.id,'apply')}>{validating?'Applying…':'Apply edition'}</button>}{available&&<button disabled={validating} onClick={()=>x.status==='needs_review'?processImport(x.id,'validate'):navigate?.('Statistics & Rankings')}>{x.status==='needs_review'?(validating?'Processing…':'Process & apply'):'View module'}</button>}<button className="m-link-button" disabled={processingId===x.id} onClick={async()=>{try{const{data,error}=await supabase.functions.invoke('ranking-evidence-export',{body:{system_code:x.system_code,edition_year:Number(x.edition_year),import_id:x.id}});if(error)throw error;if(!data?.signed_url)throw new Error('Exportable XLSX Evidence not found');const a=document.createElement('a');a.href=data.signed_url;a.download=data.filename||'';a.rel='noopener';document.body.appendChild(a);a.click();a.remove()}catch(e){setSaved(`Export failed: ${e.message||String(e)}`)}}}>Export XLSX</button><button className="m-secondary compact" onClick={()=>navigate?.('Jobs')}>Jobs{Number(x.job_count||0)>0?' ('+x.job_count+')':''}</button></div></article>}):<EmptyState icon={FileCheck2} title="No ranking imports for this publisher" text="Change the publisher filter, or add the ranking on Reference data › Reference sources."/>}</div>
  </section>
 </div>
}

function ScholarshipWorkspace({rank,onError,navigate,initialId}){return <div className="m-page-stack"><Catalogue type="scholarship" onError={onError} navigate={navigate} initialId={initialId} rank={rank}/></div>}
function DashboardSkeleton(){return <div className="m-page-stack"><div className="m-skeleton hero"/><div className="m-metric-grid">{Array.from({length:8}).map((_,i)=><div className="m-skeleton metric" key={i}/>)}</div><div className="m-grid-2"><div className="m-skeleton panel"/><div className="m-skeleton panel"/></div></div>}
function Fresh({label,value,number,text}){return <div><small>{label}</small><strong>{number?fmtNumber(value):text?(value??'—'):value?`${relativeTime(value)} · ${fmtDateTime(value)}`:'—'}</strong></div>}
function ActivityFeed({items,navigate}){if(!items.length)return <EmptyInline text="No recent activity."/>;return <div className="m-activity-list">{items.map((x,i)=>{const Icon=x.kind==='job'?Workflow:x.kind==='review'?ClipboardCheck:FileCheck2;const target=x.kind==='job'?'Jobs':x.kind==='review'?'Review Queue':'Evidence';const params=x.kind==='evidence'&&x.id?{evidence_id:x.id}:{};return <button key={x.id||i} onClick={()=>navigate(target,params)} className="m-activity-row"><span className={`m-activity-icon kind-${x.kind}`}><Icon size={15}/></span><span className="m-activity-copy"><strong>{x.title||humanise(x.kind)}</strong><small>{x.detail||'Governed activity'} · {relativeTime(x.occurred_at)}</small></span><Status value={x.status}/></button>})}</div>}
function Attention({tone,icon:Icon,title,text,action,onClick}){return <div className={`m-attention tone-${tone}`}><span className="m-attention-icon"><Icon size={17}/></span><div><strong>{title}</strong><p>{text}</p><button onClick={onClick}>{action} →</button></div></div>}

const ENTITY={
  provider:{operation:'providers_page',detail:'provider_detail',sort:'provider',search:'Search Provider name, CRICOS code, stable key or location'},
  course:{operation:'courses_page',detail:'course_detail',sort:'course',search:'Search Course, Provider, CRICOS/course code or stable key'},
  campus:{operation:'campuses_page',detail:'campus_detail',sort:'campus',search:'Search location name, provider, city or code'},
  scholarship:{operation:'scholarships_page',detail:'scholarship_detail',sort:'scholarship',search:'Search Scholarship or Provider'},
}

// CF-247 F-OPS.03A drill-down from Operations > Data delivery: a link such as #courses?f_hasFee=false&f_country=AU opens the catalogue with exactly those filters
// (they replace the remembered ones, once per link); only the filters named here are read, anything else in the address is ignored.
// 18 Nov 2026 (Platform Admin 07:03): the Course catalogue's Study load and Empty reason filters (courses_page arguments study_load and empty_reason),
// and the Campuses list's Primary filter (campuses_page argument primary)
const STUDY_LOAD_OPTIONS=[...Object.entries(STUDY_LOAD_LABELS).map(([value,label])=>({value,label})),{value:'none',label:'Not held'}]
// REQ-103 (India team 20 Nov 2026): what the Empty reason filter is for, built from the reasons it lists
const EMPTY_REASON_HELP=`Why a course field is blank, so a blank is not read as "no requirement". The reasons: ${Object.values(EMPTY_REASON_LABELS).join('; ')}.`
const EMPTY_REASON_OPTIONS=[{value:'any',label:'Any reason recorded'},...Object.entries(EMPTY_REASON_LABELS).map(([value,label])=>({value,label})),{value:'none',label:'No reason recorded'}]
const CAMPUS_PRIMARY_OPTIONS=[{value:'true',label:'Primary campus'},{value:'false',label:'Not primary'}]
const PRESET_KEYS=['provider','providerName','country','subdivision','lifecycle','publication','hasFee','hasIntake','hasEnglish','hasScholarship','courseDescription','studyLoad','emptyReason','campusPrimary','campusLocality','primaryCampus','description','admission','sourceTier','website','zoho','providerType','quality','missing']
function presetOf(p){const o={};if(!p||typeof p.get!=='function')return o;for(const k of PRESET_KEYS){const v=p.get('f_'+k);if(v)o[k]=v}return o}
const SEARCH_NOUN={course:'Courses',provider:'Providers',campus:'Campuses',scholarship:'Scholarships'}
function Catalogue({type,onError,navigate,initialId='',completenessMode=false,rank=0,preset={}}){
  const[creating,setCreating]=useState(false),[listEdit,setListEdit]=useState(false),[schDetail,setSchDetail]=useState(false)
  const cfg=ENTITY[type]
  const[offset,setOffset]=useState(0)
  // UI-2: search, filters, sort and layout are remembered per user and screen via the shared kit.
  // Same storage key as before, so existing saved choices carry over.
  const[catalogueUser,setCatalogueUser]=useState(null)
  const[remembered,remember,,rememberedReady]=useRememberedState(type,{query:'',filters:{},filterLabels:{},advanced:type==='course',sort:completenessMode?'completeness':cfg.sort,direction:'asc'},{userId:catalogueUser})
  const{query,filters,filterLabels,advanced,sort,direction}=remembered
  const presetKey=JSON.stringify(preset||{})
  useEffect(()=>{if(presetKey==='{}'||catalogueUser===null)return;const p=JSON.parse(presetKey),labels={};if(p.providerName){if(p.provider)labels.provider=p.providerName;delete p.providerName}remember({filters:p,filterLabels:labels,query:''});setOffset(0)},[presetKey,catalogueUser])
  const rememberField=k=>v=>remember(s=>({[k]:typeof v==='function'?v(s[k]):v}))
  const setQuery=rememberField('query'),setFilters=rememberField('filters'),setFilterLabels=rememberField('filterLabels'),setAdvanced=rememberField('advanced'),setSort=rememberField('sort'),setDirection=rememberField('direction')
  const[data,setData]=useState(null),[busy,setBusy]=useState(false),[filterData,setFilterData]=useState({}),[filterBusy,setFilterBusy]=useState(false),[selected,setSelected]=useState(null),[selectedRow,setSelectedRow]=useState(null),[detail,setDetail]=useState(null),[detailBusy,setDetailBusy]=useState(false)
  useEffect(()=>{let live=true;supabase.auth.getSession().then(({data:s})=>{if(live)setCatalogueUser(s?.session?.user?.id||'anonymous')});return()=>{live=false}},[])
  // CF-247 Provider Catalogue columns (Platform Admin directive 9 Nov 2026): the Provider catalogue uses the same layout, kept on its own (screen 'providers').
  const layoutScreen=type==='provider'?PROVIDER_SCREEN:COURSE_SCREEN
  const layoutOn=(type==='course'||type==='provider')&&!completenessMode
  const cl=useCourseLayout(layoutOn?catalogueUser:null,layoutScreen)
    const debounced=useDebounce(query,280)
  // the Website and Zoho states are worked out for the page only when a column that shows them is in the person's layout
  const feedsShown=type==='provider'&&!completenessMode&&cl.layout.columns.some(k=>['website_state','zoho_state','mismatch','description_quality'].includes(k))
  const args=useMemo(()=>({...buildCatalogueArgs(type,{query:debounced,filters,offset,sort,direction,feeds:feedsShown}),...(type==='course'?counselArgs(filters):{})}),[type,debounced,filters,offset,sort,direction,feedsShown])
  // REQ-105 (22 Nov 2026): the list is read once, with the person's remembered search, filters and sort (never first with the defaults, nor
  // with a search still being typed)
  useEffect(()=>{if(!rememberedReady){setBusy(true);return}if(debounced!==query)return;let live=true;setBusy(true);adminRead(cfg.operation,args).then(x=>live&&setData(x)).catch(e=>onError(e.message)).finally(()=>live&&setBusy(false));return()=>{live=false}},[cfg.operation,JSON.stringify(args),rememberedReady])
  useEffect(()=>{if(!['provider','course','campus','scholarship'].includes(type))return;if(type==='course'){setFilterData({});setFilterBusy(false);return}let live=true;setFilterBusy(true);api.providerFilterOptions(filters.country||'').then(x=>live&&setFilterData(x||{})).catch(e=>onError(e.message)).finally(()=>live&&setFilterBusy(false));return()=>{live=false}},[type,filters.country,filters.subdivision])
  useEffect(()=>setOffset(0),[debounced,JSON.stringify(filters),sort,direction])
  useEffect(()=>{if(initialId&&String(initialId)!==String(selected))open({id:initialId,course_id:initialId})},[initialId,type])
  // v2.16.35: a search with text or a filter goes on the person's Continue where you left off list; Resume puts the same search back
  useEffect(()=>{if(completenessMode||!catalogueUser||catalogueUser==='anonymous')return;const e=searchEntry(type,SEARCH_NOUN[type]||type,{query:debounced,filters,filterLabels});if(e)recordRecent(catalogueUser,e)},[catalogueUser,debounced,JSON.stringify(filters)])
  const rows=rowsOf(data),total=Number(data?.total??rows.length??0),active=activeFilters(filters).filter(([k])=>type!=='scholarship'||!['status','lifecycle','publication'].includes(k))
  async function open(row){const id=row.id??row.course_id;setSelected(id);setSelectedRow(row);setDetailBusy(true);try{setDetail(await adminRead(cfg.detail,{id}))}catch(e){onError(e.message)}finally{setDetailBusy(false)}}
  function patch(k,v,label=''){setFilters(f=>{const n={...f,[k]:v};if(k==='country'){n.subdivision='';if(['course','scholarship','campus'].includes(type))n.provider=''}if(k==='subdivision'&&['course','campus'].includes(type))n.provider='';return n});setFilterLabels(l=>{const n={...l,[k]:label||''};if(k==='country'){delete n.subdivision;if(['course','scholarship','campus'].includes(type))delete n.provider}if(k==='subdivision'&&['course','campus'].includes(type))delete n.provider;return n})}
  // Course catalogue (not the readiness workspace): columns, order, widths, sort and direction are the person's saved layout (server first, this
  // browser as the fallback). The server layout's sort is applied once when it arrives; each later sort change is saved with the layout.
  const appliedServerSort=useRef(false)
  useEffect(()=>{if(!layoutOn||appliedServerSort.current||cl.source!=='server')return;appliedServerSort.current=true;if(cl.layout.sort&&cl.layout.sort!==sort&&(type!=='course'||cl.newSorts||!['admitted','adapter'].includes(cl.layout.sort)))setSort(cl.layout.sort);if(cl.layout.direction&&cl.layout.direction!==direction)setDirection(cl.layout.direction)},[layoutOn,cl.source,layoutScreen])
  // S2-Build s977: the counselling bar's Fee order sets the International fee sort directly (Lowest to highest, Highest to lowest)
  function sortTo(k,d){if(!k)return;setSort(k);setDirection(d==='desc'?'desc':'asc');if(layoutOn){appliedServerSort.current=true;cl.update({sort:k,direction:d==='desc'?'desc':'asc'})}}
  function changeSort(k){if(!k)return;const next=sort===k?{sort:k,direction:direction==='asc'?'desc':'asc'}:{sort:k,direction:'asc'};if(sort===k)setDirection(next.direction);else{setSort(k);setDirection('asc')}if(layoutOn){appliedServerSort.current=true;cl.update(next)}}
  const hideCourseCol=k=>k==='fee_amount'&&filters.country&&String(filters.country).toUpperCase()!=='AU'
  const courseCols=useCourseTableColumns(type==='course'?cl.layout:{columns:[]},cl.limits,{navigate,hide:hideCourseCol,newSorts:cl.newSorts,prefer:filters.subdivision||''}) // REQ-104: the chosen state's campuses first
  // recovery switch: with the two new sorts off, a list sorted on either goes back to Course
  useEffect(()=>{if(layoutOn&&type==='course'&&!cl.newSorts&&['admitted','adapter'].includes(sort)){setSort('course');setDirection('asc')}},[layoutOn,cl.newSorts,sort])
  // v2.15.215 (Platform Admin, 7 Oct 2026 20:28): an Adapter column beside the provider name, Platform Admin only. Opens Layer 2 › Adapter builder
  // with the provider loaded; providers without an adapter show Create adapter (the builder then offers Build automatically).
  const adapterCol=type==='provider'&&!completenessMode&&Number(rank)>=6
  const[adapterStates,setAdapterStates]=useState({})
  const rowIds=rows.map(r=>String(r.id??'')).filter(Boolean).join(',')
  const adapterShown=adapterCol&&(!layoutOn||cl.layout.columns.includes('adapter'))
  useEffect(()=>{if(!adapterShown||!rowIds)return;let live=true;supabase.rpc('admin_adapter_autobuild',{p_action:'states',p_args:{provider_ids:rowIds.split(',')}}).then(({data,error})=>{if(error)throw error;if(live)setAdapterStates(data||{})}).catch(e=>onError(e.message));return()=>{live=false}},[adapterShown,rowIds])
  // v2.15.236 (Platform Admin, 10 Oct 2026, Feature 4): a Published switch in the provider list. Published by default; PIM Operator and
  // above can switch it with no reason asked. Unpublished providers are greyed out and are not served to Wix, Zoho or the website.
  const[pubOver,setPubOver]=useState({}),[pubBusy,setPubBusy]=useState('')
  const isPub=r=>(pubOver[r.id]??r.publication_status)==='published'
  const togglePub=async r=>{const next=!isPub(r);setPubBusy(String(r.id));try{const{data,error}=await supabase.rpc('admin_provider_publish',{p_provider_id:r.id,p_published:next});if(error)throw error;setPubOver(o=>({...o,[r.id]:data?.publication_status}))}catch(e){onError(e.message)}finally{setPubBusy('')}}
  const pubCol={key:'publication_status',label:'Published',width:130,render:r=><PublishSwitch on={isPub(r)} busy={pubBusy===String(r.id)} can={Number(rank)>=5&&(r.lifecycle_status||'active')==='active'} archived={(r.lifecycle_status||'active')!=='active'} onToggle={()=>togglePub(r)}/>}
  // v2.15.276 (Decision 258, Platform Admin 14 Oct 2026): a Type column. The type comes from the register rules (Settings › Pipeline settings);
  // a provider no rule matches shows Needs type with the reason. PIM Admin and above can set it by hand (kept) or return it to Auto. No reason asked.
  const typeCol=type==='provider'&&!completenessMode
  const[typeOpts,setTypeOpts]=useState([]),[typeOver,setTypeOver]=useState({}),[typeBusy,setTypeBusy]=useState('')
  useEffect(()=>{if(!typeCol)return;let live=true;supabase.rpc('admin_provider_type_rules',{p_action:'list',p_args:{}}).then(({data,error})=>{if(error)throw error;if(live)setTypeOpts(data?.types||[])}).catch(e=>onError(e.message));return()=>{live=false}},[typeCol])
  const setType=async(r,code)=>{setTypeBusy(String(r.id));try{const{data,error}=await supabase.rpc('admin_provider_set_type',{p_provider_id:r.id,p_type_code:code});if(error)throw error;setTypeOver(o=>({...o,[r.id]:data}))}catch(e){onError(e.message)}finally{setTypeBusy('')}}
  const typeCell={key:'provider_type_name',label:'Type',width:200,sortKey:'type',render:r=><TypeCell row={{...r,...(typeOver[r.id]||{})}} opts={typeOpts} can={Number(rank)>=5} busy={typeBusy===String(r.id)} onSet={code=>setType(r,code)}/>}
  // v2.15.337 (Platform Admin 24 Oct 2026 07:32: CRICOS is Australian only): the registered CRICOS fee column is shown only when the list is Australian or has no country filter
  const baseCols=columns(type,completenessMode).flatMap(c=>type==='provider'&&!completenessMode&&c.key==='publication_status'?[pubCol]:typeCol&&c.key==='country_code'?[c,typeCell]:[c]).filter(c=>!(type==='course'&&c.key==='fee_amount'&&filters.country&&String(filters.country).toUpperCase()!=='AU')).concat(type==='scholarship'&&schDetail&&!completenessMode?SCH_DETAIL_COLS:[])
  // v2.15.271 (Platform Admin, 14 Oct 2026): a visible Scholarship search flag on each provider row; Off rows are switched on in the provider panel
  const schCol=type==='provider'&&!completenessMode
  const[schStates,setSchStates]=useState({})
  const schShown=schCol&&(!layoutOn||cl.layout.columns.includes('scholarship_search'))
  useEffect(()=>{if(!schShown||!rowIds)return;let live=true;supabase.rpc('admin_provider_sch_search',{p_action:'states',p_args:{provider_ids:rowIds.split(',')}}).then(({data,error})=>{if(error)throw error;if(live)setSchStates(data||{})}).catch(e=>onError(e.message));return()=>{live=false}},[schShown,rowIds])
  const schCell={key:'_sch_search',label:'Scholarship search',width:150,render:r=>{const s=schStates[String(r.id)];if(!s)return'—';return s.on?<span className="sch-muted" data-sch-flag="on">On</span>:<span data-sch-flag="off"><StatusChip tone="warning" label={s.directory_only&&s.auto?'Off · directory site':'Off'} title={s.reason||undefined}/></span>}}
  const withSch=schCol?[...baseCols.slice(0,-1),schCell,baseCols[baseCols.length-1]]:baseCols
  const adapterCell={key:'adapter',label:'Reader',width:180,sortKey:'adapter',render:r=><AdapterCell state={adapterStates[String(r.id)]} noCourses={r.adapter_status==='no_courses'} onOpen={()=>navigate?.('layer2',{tab:'builder',provider:r.id})}/>}
  // CF-247 Fill fields (Platform Admin directive 9-10 Nov 2026): a tick box and a Fill fields button beside each provider's name (Curator and above). The panel runs the existing governed
  // description reader for the named providers; the tick boxes stop at the cohort cap the server reports (Settings > Pipeline settings), so the limit on screen is the one the server applies.
  const fillOn=type==='provider'&&!completenessMode&&Number(rank)>=3
  const[picked,setPicked]=useState([]),[fillIds,setFillIds]=useState(null),[fillCap,setFillCap]=useState(null),[primaryIds,setPrimaryIds]=useState(null)
  useEffect(()=>{if(!fillOn)return;let live=true;providerDescriptionRunApi.call('fill_caps').then(c=>live&&setFillCap(Number(c?.max_size)>0?Number(c.max_size):0)).catch(()=>live&&setFillCap(0));return()=>{live=false}},[fillOn])
  // the limit is the server's: until it is read, and if it cannot be read, nothing can be ticked (never unlimited)
  const togglePick=id=>setPicked(p=>p.includes(id)?p.filter(x=>x!==id):(!fillCap||p.length>=fillCap?p:[...p,id]))
  // s781 (Platform Admin 19 Nov 2026 16:37): logo or monogram, the name in bold with its CRICOS code or stable key under it, and a compact
  // Extract / refresh description icon (Curator and above) in place of the full-width button that doubled every row's height
  const nameCell={key:'canonical_name',label:'Provider',width:380,sortKey:'provider',render:r=>{const id=String(r.id??''),on=picked.includes(id),nm=displayName(r.canonical_name,r),name=nm.text,meta=providerMeta(r);return <span className="pl-name" data-provider-name data-stable-key={r.stable_key||undefined}>{fillOn&&<label className="pff-pick" onClick={e=>e.stopPropagation()}><input type="checkbox" aria-label={`Select ${name} for description extraction`} checked={on} disabled={!on&&(!fillCap||picked.length>=fillCap)} onChange={()=>togglePick(id)}/></label>}<ProviderListLogo stableKey={r.stable_key} providerId={r.id} name={name}/><span className="pl-copy"><strong className={`pl-title${nm.unnamed?' m-unnamed':''}`}>{name}</strong>{meta&&<small className="pl-meta" data-provider-meta>{meta}</small>}{r.pdesc&&Array.isArray(r.pdesc.missing_fields)&&<CompletenessBar compact pct={providerCompleteness(r.pdesc.missing_fields)} title={`Provider fields held: ${PROVIDER_TRACKED_FIELDS.length-r.pdesc.missing_fields.filter(f=>PROVIDER_TRACKED_FIELDS.includes(f)).length} of ${PROVIDER_TRACKED_FIELDS.length}`}/>}</span>{fillOn&&<button type="button" className="pl-act pff-open" title="Extract / refresh description" aria-label={`Extract / refresh description now for ${name}`} onClick={e=>{e.stopPropagation();setFillIds([id])}}><RefreshCw size={15} aria-hidden="true"/></button>}</span>}}
  const providerCols=type==='provider'&&layoutOn?providerTableColumns(cl.layout,cl.limits,{overrides:{adapter:adapterCell,provider_type_name:typeCell,publication_status:pubCol,scholarship_search:schCell,canonical_name:nameCell},hide:k=>k==='adapter'&&!adapterCol}):null
  const cols0=providerCols||(layoutOn?courseCols:adapterCol?[withSch[0],{key:'_adapter',label:'Reader',width:150,sortKey:'adapter',render:r=><AdapterCell state={adapterStates[String(r.id)]} noCourses={r.adapter_status==='no_courses'} onOpen={()=>navigate?.('layer2',{tab:'builder',provider:r.id})}/>},...withSch.slice(1)]:withSch)
  // CF-247 F-CDESC.06 (Platform Admin 10 Nov 2026): tick courses to Fill / Recheck description through the existing Enrich fields task; a Description state column (Course catalogue, curator and above)
  const cdod=useCourseDescriptionOnDemand({enabled:type==='course'&&!completenessMode&&Number(rank)>=3,rows,rank,onError})
  const cols=cdod.decorate(cols0)
  return <div className="m-page-stack">
    
    <section className="m-panel m-catalogue-panel">
      {type!=='scholarship'&&<div className="m-workspace-head"><div><h2>{completenessMode?'Course readiness workspace':`${humanise(type)} catalogue`}</h2>{completenessMode&&<p>Courses missing key facts, by what is missing.</p>}</div><div className="m-result-count">{busy?<><span className="m-spinner"/>Loading…</>:<><strong>{fmtNumber(total)}</strong><span>{active.some(([k])=>/lifecycle/i.test(String(k)))?'matching':'matching · any status'}</span></>}</div></div>}
      <div className="m-search-row"><label className="m-searchbox"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder={cfg.search}/>{query&&<button onClick={()=>setQuery('')}><X size={14}/></button>}</label>{['course','scholarship'].includes(type)&&<button className={`m-filter-toggle ${advanced?'active':''}`} hidden={type==='course'&&Number(rank)<=2} onClick={()=>setAdvanced(x=>!x)}><SlidersHorizontal size={15}/>Filters{active.length?` · ${active.length}`:''}</button>}<button className="m-secondary compact" onClick={()=>{setQuery('');setFilters({});setFilterLabels({});setOffset(0)}} disabled={!query&&!active.length}><RefreshCw size={14}/>Clear</button>{!listEdit&&<CsvExport screen={completenessMode?'course-readiness':EXPORT_SCREEN[type]||type} columns={cols} pageSize={EXPORT_PAGE_SIZE} total={total} onError={onError} readPage={(off,lim)=>adminRead(cfg.operation,{...args,offset:off,limit:lim}).then(d=>({rows:rowsOf(d),total:d?.total}))}/>}{type==='scholarship'&&!completenessMode&&<button className={`m-secondary compact${schDetail?' active':''}`} aria-pressed={schDetail} data-sch-detail-cols onClick={()=>setSchDetail(x=>!x)}><Layers3 size={14}/>{schDetail?'Hide detail columns':'Detail columns'}</button>}{type==='scholarship'&&<span className="sch-count" data-sch-count>{busy?'Loading…':<><strong>{fmtNumber(total)}</strong> published</>}</span>}{!completenessMode&&['provider','course'].includes(type)&&<button className="m-secondary compact" onClick={()=>navigate?.('Compare',{type})}><Activity size={14}/>Compare {type}s</button>}{!completenessMode&&['provider','course'].includes(type)&&Number(rank)>=5&&<button className="m-secondary compact" onClick={()=>setCreating(true)}><Plus size={14}/>Add {type}</button>}{!completenessMode&&['provider','course','campus','scholarship'].includes(type)&&Number(rank)>=3&&<button className={`m-secondary compact${listEdit?' active':''}`} aria-pressed={listEdit} onClick={()=>setListEdit(x=>!x)}><Pencil size={14}/>{listEdit?'Done editing':'Edit in list'}</button>}</div>
      <FilterBar rank={rank} type={type} filters={filters} filterLabels={filterLabels} patch={patch} sort={sort} direction={direction} onSortTo={sortTo} onReset={()=>{setQuery('');setFilters({});setFilterLabels({});setOffset(0)}} data={type==='scholarship'&&data?.nationality_countries?{...filterData,nationality_countries:data.nationality_countries}:filterData} busy={filterBusy} advanced={advanced} typeOptions={typeOpts}/>
      {['course','provider'].includes(type)&&!completenessMode&&Number(rank)>2&&<MissingFieldBar type={type} filters={filters} patch={patch} total={total} busy={busy}/>}
      {(query||active.length>0)&&<div className="m-chip-row">{query&&<FilterChip label={`Search: ${query}`} onRemove={()=>setQuery('')}/>} {active.map(([k,v])=><FilterChip key={k} label={`${k==='subdivision'?regionLabel(filters.country):filterLabel(k)}: ${filterLabels[k]||filterValueLabel(k,v,filterData)}`} onRemove={()=>patch(k,'')}/>)}</div>}
      {fillOn&&<ProviderBulkBar picked={picked} rows={rows} cap={fillCap} canFill onFill={()=>setFillIds(picked)} onClear={()=>setPicked([])} onQueue={()=>{saveIntakeQueue(picked.map(id=>{const r=rows.find(x=>String(x.id)===String(id));return{id,name:r?displayName(r.canonical_name,r).text:''}}));navigate?.('layer2',{tab:'operations'})}} onPrimary={Number(rank)>=6?()=>setPrimaryIds(picked):undefined}/>}
      {primaryIds&&<BulkPrimaryCampus providerIds={primaryIds} onClose={()=>setPrimaryIds(null)} onDone={()=>adminRead(cfg.operation,args).then(setData).catch(()=>{})}/>}
      {/* v2.15.172 (Platform Admin, 4 Oct 2026 00:11): the module lists published scholarships only; status is handled in Layers 1 to 4 */}
      {listEdit&&!busy&&rows.length?<ListEdit type={type} rows={rows} onError={onError}/>:<>{layoutOn&&<div className="ccol-bar" data-course-columns data-columns-screen={layoutScreen}><ColumnsControl layout={cl.layout} limits={cl.limits} hasPrevious={cl.hasPrevious} onChange={cl.update} onReset={cl.reset} onRestore={cl.restore} ack={cl.ack} screen={layoutScreen} hide={k=>k==='adapter'&&type==='provider'&&!adapterCol}/><span className="ccol-sort" data-active-sort={`${sort}:${direction}`}>Sorted by <strong>{sortSentence(sort,direction,layoutScreen)}</strong></span>{cl.ack&&<span role="status" className={`ccol-ack tone-${cl.ack.tone}`} data-layout-ack={cl.ack.tone}>{cl.ack.text}</span>}</div>}{fillOn&&fillCap===0&&<p className="pff-note" role="status" data-fill-caps-failed>Selecting several providers for description extraction is off because the limit could not be read. Extract description on a single row still opens the panel; reload to try again.</p>}{fillOn&&picked.length>0&&<div className="pff-bar" data-fill-selection role="status"><span><strong>{picked.length}</strong> selected{fillCap?` (up to ${fillCap} in one task)`:''}</span><button type="button" className="m-secondary compact" onClick={()=>setFillIds(picked)}>Extract / refresh description now for selected</button><button type="button" className="m-secondary compact" onClick={()=>setPicked([])}>Clear selection</button></div>}{cdod.bar}<DataTable rows={rows} columns={cols} loading={busy} sort={sort} direction={direction} onSort={changeSort} onRow={open} selected={selected} tableId={completenessMode?'completeness':type} rowClass={type==='provider'?(r=>isPub(r)?'':'m-row-muted'):undefined} widths={layoutOn?cl.layout.widths:undefined} onWidths={layoutOn?(w=>cl.update({widths:w})):undefined} wrapClassName={layoutOn?'ccol-frame':''}/></>}
      <Pager offset={offset} limit={PAGE_SIZE} total={total} onOffset={setOffset}/>
    </section>
    {selected&&<DetailDrawer type={type} data={detail} busy={detailBusy} rank={rank} row={selectedRow} navigate={navigate} onError={onError} onChanged={()=>adminRead(cfg.detail,{id:selected}).then(setDetail).catch(e=>onError(e.message))} onClose={()=>{setSelected(null);setDetail(null)}}/>}
    {fillIds&&<React.Suspense fallback={null}><ProviderFillFields providerIds={fillIds} rank={rank} onClose={()=>setFillIds(null)} onChanged={()=>{setPicked([]);adminRead(cfg.operation,args).then(setData).catch(()=>{})}}/></React.Suspense>}
    {creating&&<CreateRecord type={type} onError={onError} onClose={()=>setCreating(false)} onCreated={id=>{setCreating(false);if(id)open({id})}}/>}
  </div>
}

function FilterBar({type,filters,filterLabels={},patch,data,busy,advanced,rank,typeOptions=[],sort='',direction='asc',onSortTo,onReset}){
  const countries=(data.countries||[]).map(x=>opt(x.code,x.name,x.code)),subdivisions=(data.subdivisions||[]).map(x=>opt(x.code,x.name,x.code))
  // s781 (Platform Admin 19 Nov 2026 16:37): five filters in the bar; the eight technical ones in More filters, counted on its button
  if(type==='provider'){const more=[['subdivision',<FilterSelect key="subdivision" label={regionLabel(filters.country)} value={filters.subdivision||''} onChange={(v,l)=>patch('subdivision',v,l)} options={subdivisions} loading={busy}/>],['publication',<FilterSelect key="publication" label="Publication" help={PUBLICATION_HELP} value={filters.publication||''} onChange={(v,l)=>patch('publication',v,l)} options={PUBLICATION_OPTIONS}/>],...(Number(rank)>=6?[['adapter',<FilterSelect key="adapter" label="Reader" value={filters.adapter||''} onChange={(v,l)=>patch('adapter',v,l)} options={ADAPTER_OPTIONS}/>]]:[]),['quality',<FilterSelect key="quality" label="Description quality" value={filters.quality||''} onChange={(v,l)=>patch('quality',v,l)} options={QUALITY_FILTER_OPTIONS}/>],['admission',<FilterSelect key="admission" label="Description admission" value={filters.admission||''} onChange={(v,l)=>patch('admission',v,l)} options={ADMISSION_OPTIONS}/>],['sourceTier',<FilterSelect key="sourceTier" label="Description source" value={filters.sourceTier||''} onChange={(v,l)=>patch('sourceTier',v,l)} options={SOURCE_TIER_OPTIONS}/>],['website',<FilterSelect key="website" label="On website" help={FEED_HELP.website} value={filters.website||''} onChange={(v,l)=>patch('website',v,l)} options={FEED_OPTIONS}/>],['zoho',<FilterSelect key="zoho" label="In Zoho CRM" help={FEED_HELP.zoho} value={filters.zoho||''} onChange={(v,l)=>patch('zoho',v,l)} options={FEED_OPTIONS}/>],['primaryCampus',<FilterSelect key="primaryCampus" label="Main campus" value={filters.primaryCampus||''} onChange={(v,l)=>patch('primaryCampus',v,l)} options={PRIMARY_CAMPUS_OPTIONS}/>]]
    return <div className="m-filter-bar" data-provider-filters><FilterSelect label="Study destination" value={filters.country||''} onChange={(v,l)=>patch('country',v,l)} options={countries} loading={busy}/><FilterSelect label="Type" value={filters.providerType||''} onChange={(v,l)=>patch('providerType',v,l)} options={[...typeOptions.map(t=>opt(t.code,t.name)),opt('unclassified','Needs type')]}/><FilterSelect label="Status" value={filters.lifecycle||''} onChange={(v,l)=>patch('lifecycle',v,l)} options={STATUS_OPTIONS} emptyLabel="Active (archived are on Providers › Archived)"/><FilterSelect label="Description" value={filters.description||''} onChange={(v,l)=>patch('description',v,l)} options={DESCRIPTION_OPTIONS}/><PagedFilterSelect kind="university_group" label="University group" value={filters.universityGroup||''} valueLabel={filterLabels.universityGroup||''} country={filters.country||''} onChange={(v,l)=>patch('universityGroup',v,l)}/><MoreFilters count={more.filter(([k])=>filters[k]!==''&&filters[k]!=null).length}>{more.map(([,el])=>el)}</MoreFilters></div>}
  // 24 Oct 2026 (Platform Admin 18:27): campuses filter by provider, so a university's locations read as on its CRICOS institution page
  if(type==='campus')return <div className="m-filter-bar"><FilterSelect label="Study destination" value={filters.country||''} onChange={(v,l)=>patch('country',v,l)} options={countries} loading={busy}/><FilterSelect label={regionLabel(filters.country)} value={filters.subdivision||''} onChange={(v,l)=>patch('subdivision',v,l)} options={subdivisions} loading={busy}/><PagedFilterSelect kind="provider" label="Provider" value={filters.provider||''} valueLabel={filterLabels.provider||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('provider',v,l)}/><FilterSelect label="Primary" value={filters.campusPrimary||''} onChange={(v,l)=>patch('campusPrimary',v,l)} options={CAMPUS_PRIMARY_OPTIONS}/><LocalityFilter value={filters.campusLocality||''} onChange={v=>patch('campusLocality',v,v)}/></div>
  if(type==='scholarship')return <div className="m-filter-bar"><FilterSelect label="Study destination" value={filters.country||''} onChange={(v,l)=>patch('country',v,l)} options={countries} loading={busy}/><PagedFilterSelect kind="provider" label="Provider" value={filters.provider||''} valueLabel={filterLabels.provider||''} country={filters.country||''} onChange={(v,l)=>patch('provider',v,l)}/><FilterSelect label="Audience" value={filters.audience||''} onChange={(v,l)=>patch('audience',v,l)} options={Object.entries(SCH_AUD).map(([k,v])=>opt(k,v))}/><CourseTextFilter value={filters.course||''} onChange={v=>patch('course',v,v)}/>{advanced&&<><FilterSelect label="Award type" value={filters.awardType||''} onChange={(v,l)=>patch('awardType',v,l)} options={SCH_AWARD_OPTS}/><FilterSelect label="Nationality" value={filters.nationalityStatus||''} onChange={(v,l)=>patch('nationalityStatus',v,l)} options={SCH_NAT_OPTS}/><FilterSelect label="Student nationality" value={filters.nationalityCountry||''} onChange={(v,l)=>patch('nationalityCountry',v,l)} options={(data.nationality_countries||[]).map(x=>opt(x.code,x.name||x.code,`${x.code} · ${fmtNumber(x.n)} published`))}/>{filters.nationalityCountry&&<TriFilter label="Also not stated" value={filters.nationalityUnknownToo||''} onChange={(v,l)=>patch('nationalityUnknownToo',v,l)}/>}<FilterSelect label="How to apply" value={filters.applicationMethod||''} onChange={(v,l)=>patch('applicationMethod',v,l)} options={SCH_METHOD_OPTS}/><TriFilter label="Has description" value={filters.hasDescription||''} onChange={(v,l)=>patch('hasDescription',v,l)}/><TriFilter label="Has benefits" value={filters.hasBenefits||''} onChange={(v,l)=>patch('hasBenefits',v,l)}/><TriFilter label="Has sponsor" value={filters.hasSponsor||''} onChange={(v,l)=>patch('hasSponsor',v,l)}/><TriFilter label="Has closing date" value={filters.hasCloseDate||''} onChange={(v,l)=>patch('hasCloseDate',v,l)}/><TriFilter label="Detail read" value={filters.detailRead||''} onChange={(v,l)=>patch('detailRead',v,l)}/><FilterSelect label="State" value={filters.schState||''} onChange={(v,l)=>patch('schState',v,l)} options={SCH_STATE_OPTS}/><FilterSelect label="Round" value={filters.roundState||''} onChange={(v,l)=>patch('roundState',v,l)} options={SCH_ROUND_OPTS}/><FilterSelect label="Course links" value={filters.courseLinks||''} onChange={(v,l)=>patch('courseLinks',v,l)} options={SCH_LINK_OPTS}/><FilterSelect label="Detail recovery" value={filters.recoveryStatus||''} onChange={(v,l)=>patch('recoveryStatus',v,l)} options={SCH_RECOVERY_OPTS}/><TriFilter label="Source stale" value={filters.sourceStale||''} onChange={(v,l)=>patch('sourceStale',v,l)}/></>}</div>
  if(type!=='course')return null
  // S2-Build s977 (Platform Admin 22 Nov 2026 22:01; Feedback-1 and Feedback-2): Counsellors and Viewers get seven counselling filters, each list
  // narrowed to the destination chosen; Operators and Platform Admins keep every filter below. The server's role checks are unchanged.
  if(Number(rank)<=2)return <CounselFilters filters={filters} filterLabels={filterLabels} patch={patch} sort={sort} direction={direction} onSortTo={onSortTo} onReset={onReset}/>
  return <div className={`m-filter-bar m-course-filters ${advanced?'expanded':''}`}>
    <PagedFilterSelect kind="country" label="Study destination" value={filters.country||''} valueLabel={filterLabels.country||''} onChange={(v,l)=>patch('country',v,l)}/>
    <PagedFilterSelect kind="subdivision" label={regionLabel(filters.country)} value={filters.subdivision||''} valueLabel={filterLabels.subdivision||''} country={filters.country||''} onChange={(v,l)=>patch('subdivision',v,l)}/>
    <PagedFilterSelect kind="provider" label="Provider" value={filters.provider||''} valueLabel={filterLabels.provider||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('provider',v,l)}/>
    <PagedFilterSelect kind="university_group" label="University group" value={filters.universityGroup||''} valueLabel={filterLabels.universityGroup||''} country={filters.country||''} onChange={(v,l)=>patch('universityGroup',v,l)}/>
    <PagedFilterSelect kind="level" label="Study level" value={filters.level||''} valueLabel={filterLabels.level||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('level',v,l)}/>
    {advanced&&<><PagedFilterSelect kind="field" label="Field" value={filters.field||''} valueLabel={filterLabels.field||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('field',v,l)}/><PagedFilterSelect kind="delivery" label="Delivery" value={filters.delivery||''} valueLabel={filterLabels.delivery||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('delivery',v,l)}/><TriFilter label="Has fee" value={filters.hasFee||''} onChange={(v,l)=>patch('hasFee',v,l)}/><TriFilter label="Has intake" value={filters.hasIntake||''} onChange={(v,l)=>patch('hasIntake',v,l)}/><TriFilter label="Has English" value={filters.hasEnglish||''} onChange={(v,l)=>patch('hasEnglish',v,l)}/><FilterSelect label="Course description" value={filters.courseDescription||''} onChange={(v,l)=>patch('courseDescription',v,l)} options={COURSE_DESCRIPTION_OPTIONS}/><FilterSelect label="Study load" value={filters.studyLoad||''} onChange={(v,l)=>patch('studyLoad',v,l)} options={STUDY_LOAD_OPTIONS}/><FilterSelect label="Empty reason" help={EMPTY_REASON_HELP} value={filters.emptyReason||''} onChange={(v,l)=>patch('emptyReason',v,l)} options={EMPTY_REASON_OPTIONS}/><FilterSelect label="International students" value={filters.applicant||''} onChange={(v,l)=>patch('applicant',v,l)} options={APPLICANT_OPTIONS}/><TriFilter label="Has scholarship" value={filters.hasScholarship||''} onChange={(v,l)=>patch('hasScholarship',v,l)}/><FilterSelect label="Minimum completeness" value={filters.minCompleteness||''} onChange={(v,l)=>patch('minCompleteness',v,l)} options={[50,75,90,100].map(n=>opt(String(n),`${n}%+`))}/><FilterSelect label="Freshness" value={filters.freshness||''} onChange={(v,l)=>patch('freshness',v,l)} options={[opt('never_verified','Never verified'),opt('modified_7d','Modified in 7 days'),opt('modified_30d','Modified in 30 days'),opt('stale_180d','Stale / never verified (180d)')]}/><FilterSelect label="Status" value={filters.lifecycle||''} onChange={(v,l)=>patch('lifecycle',v,l)} options={STATUS_OPTIONS} emptyLabel="Active (archived are on Providers › Archived)"/><FilterSelect label="Publication" help={PUBLICATION_HELP} value={filters.publication||''} onChange={(v,l)=>patch('publication',v,l)} options={PUBLICATION_OPTIONS}/></>}
  </div>
}

// S2-Build s977: the counselling filter bar (Counsellor and Viewer). 1 Destination country, 2 its states or regions, 3 its universities
// (with Clear / Reset), 4 Study level, 5 Field of study, 6 Intake (month and year: the rolling years from the lookups), 7 Tuition fee and
// English (international fee range with Lowest to highest or Highest to lowest, an English test with the student's score, Has scholarship).
const MONTH_OPTIONS=Array.from({length:12},(_,i)=>opt(String(i+1),fmtMonthName(i+1)))
const FEE_ORDER_OPTIONS=[opt('asc','Lowest to highest'),opt('desc','Highest to lowest')]
function NumberFilter({label,value,onChange,placeholder='',step='any',name}){const[t,setT]=useState(value||'');useEffect(()=>setT(value||''),[value]);const commit=()=>{const v=String(t).trim();if(v!==String(value||''))onChange(v===''||Number.isFinite(Number(v))?v:'')};return <label className="m-filter-select m-filter-text" data-counsel-number={name}><span className="m-filter-button has-value" style={{cursor:'text'}}><span><small>{label}</small><input type="number" inputMode="decimal" min="0" step={step} value={t} onChange={e=>setT(e.target.value)} onBlur={commit} onKeyDown={e=>{if(e.key==='Enter')commit()}} placeholder={placeholder} aria-label={label} style={{border:0,background:'transparent',font:'inherit',fontWeight:700,width:'100%',minWidth:90,outline:'none'}}/></span></span></label>}
function CounselFilters({filters,filterLabels={},patch,sort,direction,onSortTo,onReset}){
  const lk=useLookups(),years=intakeYears(lk).map(y=>opt(String(y),String(y)))
  const feeOrder=sort==='intl_fee'?direction:''
  const any=Object.values(filters||{}).some(v=>v!==''&&v!=null)
  return <div className="m-filter-bar m-course-filters m-counsel-filters" data-counsel-filters>
    <PagedFilterSelect kind="country" label="Destination country" value={filters.country||''} valueLabel={filterLabels.country||''} onChange={(v,l)=>patch('country',v,l)}/>
    <PagedFilterSelect kind="subdivision" label={regionLabel(filters.country)} value={filters.subdivision||''} valueLabel={filterLabels.subdivision||''} country={filters.country||''} onChange={(v,l)=>patch('subdivision',v,l)}/>
    <PagedFilterSelect kind="provider" label="University / provider" value={filters.provider||''} valueLabel={filterLabels.provider||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('provider',v,l)}/>
    <PagedFilterSelect kind="level" label="Study level" value={filters.level||''} valueLabel={filterLabels.level||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('level',v,l)}/>
    <PagedFilterSelect kind="field" label="Field of study" value={filters.field||''} valueLabel={filterLabels.field||''} country={filters.country||''} subdivision={filters.subdivision||''} onChange={(v,l)=>patch('field',v,l)}/>
    <FilterSelect label="Intake month" value={filters.intakeMonth||''} onChange={(v,l)=>patch('intakeMonth',v,l)} options={MONTH_OPTIONS}/>
    <FilterSelect label="Intake year" value={filters.intakeYear||''} onChange={(v,l)=>patch('intakeYear',v,l)} options={years}/>
    <NumberFilter name="feeMin" label="Fee from" placeholder="Any" value={filters.feeMin||''} onChange={v=>patch('feeMin',v,v)}/>
    <NumberFilter name="feeMax" label="Fee up to" placeholder="Any" value={filters.feeMax||''} onChange={v=>patch('feeMax',v,v)}/>
    <FilterSelect label="Fee order" emptyLabel="Course name" value={feeOrder} onChange={v=>v?onSortTo?.('intl_fee',v):onSortTo?.('course','asc')} options={FEE_ORDER_OPTIONS}/>
    <PagedFilterSelect kind="english_test" label="English test" value={filters.englishTest||''} valueLabel={filterLabels.englishTest||''} onChange={(v,l)=>patch('englishTest',v,l)}/>
    {filters.englishTest&&<NumberFilter name="englishScore" label="Student score" placeholder="e.g. 6.5" value={filters.englishScore||''} onChange={v=>patch('englishScore',v,v)}/>}
    <TriFilter label="Has scholarship" value={filters.hasScholarship||''} onChange={(v,l)=>patch('hasScholarship',v,l)}/>
    <button type="button" className="m-secondary compact" data-counsel-reset onClick={()=>onReset?.()} disabled={!any}><RefreshCw size={14}/>Clear / Reset</button>
  </div>
}

// s781: More filters, a popover holding the technical filters; the button counts the ones in use. It closes on Escape or a click outside it.
function MoreFilters({count,children}){const[open,setOpen]=useState(false),[side,setSide]=useState('right'),ref=useRef(null);useEffect(()=>{if(!open)return;const close=e=>{if(ref.current&&!ref.current.contains(e.target))setOpen(false)},key=e=>{if(e.key==='Escape')setOpen(false)};addEventListener('mousedown',close);addEventListener('keydown',key);return()=>{removeEventListener('mousedown',close);removeEventListener('keydown',key)}},[open]);return <div className="pl-more" ref={ref}><button type="button" className="pl-more-btn" data-more-filters-toggle aria-expanded={open} aria-controls="pl-more-panel" onClick={e=>{const b=e.currentTarget.getBoundingClientRect();setSide(b.left+Math.min(560,innerWidth-32)<=innerWidth-16?'left':'right');setOpen(x=>!x)}}><SlidersHorizontal size={15} aria-hidden="true"/>More filters{count>0&&<span className="pl-badge" data-more-filters-count aria-label={`${count} in use`}>{count}</span>}</button>{open&&<div className={`pl-more-panel side-${side}`} id="pl-more-panel" role="group" aria-label="More filters" data-more-filters><div className="pl-more-head"><strong>More filters</strong><button type="button" className="m-secondary compact" onClick={()=>setOpen(false)}>Done</button></div><div className="pl-more-grid">{children}</div></div>}</div>}

function buildCatalogueArgs(type,{query,filters,offset,sort,direction,feeds=false}){const a={limit:PAGE_SIZE,offset,query:query||null,sort,direction};if(feeds&&type==='provider')a.feeds=true;if(filters.country)a.country_code=filters.country;if(filters.subdivision)a.subdivision_code=filters.subdivision;if(filters.lifecycle&&filters.lifecycle!=='any'&&type!=='scholarship')a.lifecycle_status=filters.lifecycle;if(!filters.lifecycle&&['provider','course'].includes(type))a.lifecycle_status='active';if(filters.publication&&type!=='scholarship')a.publication_status=filters.publication;if(filters.universityGroup&&['course','provider'].includes(type))a.university_group=filters.universityGroup;if(filters.adapter&&type==='provider')a.adapter=filters.adapter;if(type==='provider'){for(const[k,arg]of[['description','description'],['admission','admission'],['sourceTier','source_tier'],['website','website'],['zoho','zoho'],['providerType','provider_type'],['quality','quality'],['missing','missing'],['primaryCampus','primary_campus']])if(filters[k])a[arg]=filters[k]};if(['scholarship','campus'].includes(type)&&filters.provider)a.provider_id=filters.provider;if(type==='scholarship'&&filters.audience)a.audience=filters.audience;if(type==='scholarship'&&filters.course)a.course=filters.course;if(type==='scholarship')a.status=filters.schState||'published';if(type==='scholarship'){for(const[k,arg]of SCH_DETAIL_ARGS)if(filters[k]!==''&&filters[k]!=null)a[arg]=filters[k]};if(type==='course'){if(filters.provider)a.provider_id=filters.provider;if(filters.level)a.level_code=filters.level;if(filters.field)a.field_code=filters.field;if(filters.delivery)a.delivery_mode=filters.delivery;for(const k of['hasFee','hasIntake','hasEnglish','hasScholarship'])if(filters[k]!==''&&filters[k]!=null)a[camelToSnake(k)]=filters[k]==='true';if(filters.minCompleteness)a.min_completeness=Number(filters.minCompleteness);if(filters.freshness)a.freshness=filters.freshness;if(filters.applicant)a.applicant=filters.applicant;if(filters.courseDescription)a.description=filters.courseDescription;if(filters.studyLoad)a.study_load=filters.studyLoad;if(filters.emptyReason)a.empty_reason=filters.emptyReason}if(type==='campus'){if(filters.campusPrimary)a.primary=filters.campusPrimary;if(filters.campusLocality)a.locality=filters.campusLocality}return a}
// S2-Build s977: the counselling filters' server arguments (courses_page fee_min, fee_max, intake_month, intake_year, english_test, english_score)
export function counselArgs(filters={}){const a={};for(const[k,arg]of[['feeMin','fee_min'],['feeMax','fee_max'],['intakeMonth','intake_month'],['intakeYear','intake_year']])if(filters[k]!==''&&filters[k]!=null&&Number.isFinite(Number(filters[k])))a[arg]=Number(filters[k]);if(filters.englishTest){a.english_test=filters.englishTest;if(filters.englishScore!==''&&filters.englishScore!=null&&Number.isFinite(Number(filters.englishScore)))a.english_score=Number(filters.englishScore)}return a}
function camelToSnake(v){return v.replace(/[A-Z]/g,m=>'_'+m.toLowerCase())}
// v2.15.133 (Decision 200): who can apply. English is expected only where international students can apply.
const APPLICANT_OPTIONS=[{value:'international',label:'Open to international students'},{value:'domestic_only',label:'Domestic only'},{value:'both',label:'Open to both'},{value:'unknown',label:'Not yet known'}]
function activeFilters(f){return Object.entries(f).filter(([,v])=>v!==''&&v!==null&&v!==undefined)}
// Decision 219: the state filter is named the way each country names its divisions
export function regionLabel(c){return({AU:'State / territory',CA:'Province / territory',NZ:'Region',US:'State',GB:'Nation / region',IE:'County',DE:'State (Land)'})[String(c||'').toUpperCase()]||'State / region'}
// UI audit Phase 1: internal job names read as what they do; the slug stays on the job's own screen
const JOB_TYPE_LABEL={layer1_ranking_etl:'Ranking import',ranking_etl:'Ranking import',ranking_import:'Ranking import'}
const jobTypeLabel=t=>JOB_TYPE_LABEL[String(t||'').toLowerCase()]||(/ranking/i.test(String(t||''))?'Ranking import':humanise(t))
function filterLabel(k){return({feeMin:'Fee from',feeMax:'Fee up to',intakeMonth:'Intake month',intakeYear:'Intake year',englishTest:'English test',englishScore:'Student score',primaryCampus:'Main campus',nationalityCountry:'Student nationality',nationalityUnknownToo:'Also not stated',country:'Study destination',subdivision:'State / Region',provider:'Provider',level:'Study level',field:'Field',delivery:'Delivery',hasFee:'Has fee',hasIntake:'Has intake',hasEnglish:'Has English',hasScholarship:'Has scholarship',applicant:'International students',courseDescription:'Course description',studyLoad:'Study load',emptyReason:'Empty reason',campusPrimary:'Primary',campusLocality:'Locality',minCompleteness:'Minimum completeness',freshness:'Freshness',lifecycle:'Lifecycle',publication:'Publication',adapter:'Reader',description:'Description',admission:'Description admission',sourceTier:'Description source',website:'On website',zoho:'In Zoho CRM',quality:'Description quality',missing:'Missing field',providerType:'Type',universityGroup:'University group',audience:'Audience',course:'Course',status:'Status',awardType:'Award type',nationalityStatus:'Nationality',applicationMethod:'How to apply',hasDescription:'Has description',hasBenefits:'Has benefits',hasSponsor:'Has sponsor',hasCloseDate:'Has closing date',detailRead:'Detail read',schState:'State',roundState:'Round',courseLinks:'Course links',recoveryStatus:'Detail recovery',sourceStale:'Source stale'})[k]||humanise(k)}
const UNIVERSITY_GROUP_OPTIONS=[{value:'go8',label:'Group of Eight'},{value:'atn',label:'Australian Technology Network'},{value:'iru',label:'Innovative Research Universities'},{value:'run',label:'Regional Universities Network'}]
function filterValueLabel(k,v,d){if(['hasFee','hasIntake','hasEnglish','hasScholarship'].includes(k))return v==='true'?'Yes':'No';const sets={country:d.countries,subdivision:d.subdivisions,provider:d.providers,level:d.levels,field:d.fields,delivery:d.delivery_modes,universityGroup:UNIVERSITY_GROUP_OPTIONS,primaryCampus:PRIMARY_CAMPUS_OPTIONS,quality:QUALITY_FILTER_OPTIONS,courseDescription:COURSE_DESCRIPTION_OPTIONS,studyLoad:STUDY_LOAD_OPTIONS,emptyReason:EMPTY_REASON_OPTIONS,campusPrimary:CAMPUS_PRIMARY_OPTIONS};if(k==='campusLocality'||k==='intakeYear'||k==='englishScore')return String(v);if(k==='intakeMonth')return MONTH_OPTIONS.find(x=>x.value===String(v))?.label||String(v);if(k==='feeMin'||k==='feeMax')return fmtNumber(Number(v));if(k==='missing')return String(v).split(',').map(x=>PROVIDER_FIELD_WORDS[x]||humanise(x)).join(', ');const list=sets[k]||[];const found=list.find(x=>String(x.id??x.code??x.value)===String(v));return found?.name??found?.label??humanise(v)}

// v2.15.169 (Platform Admin, mockup comment 21:36 "Search — on course as well"): scholarships linked to a course, by title or CRICOS / course code
function CourseTextFilter({value,onChange}){const[t,setT]=useState(value);useEffect(()=>setT(value),[value]);const commit=()=>{if(t.trim()!==value)onChange(t.trim())};return <label className="m-filter-select m-filter-text" data-course-filter><span className="m-filter-button has-value" style={{cursor:'text'}}><span><small>Course</small><input value={t} onChange={e=>setT(e.target.value)} onBlur={commit} onKeyDown={e=>{if(e.key==='Enter')commit()}} placeholder="Title or CRICOS code" aria-label="Course title or CRICOS code" style={{border:0,background:'transparent',font:'inherit',fontWeight:700,width:'100%',minWidth:150,outline:'none'}}/></span><Search size={14}/></span></label>}
// REQ-100 (India team 20 Nov 2026): the study levels come in one page, under their groups (ref.study_level_groups); other lists page ten at a time
const PAGE_OF={level:100}
function PagedFilterSelect({kind,label,value,valueLabel='',onChange,country='',subdivision=''}){const[open,setOpen]=useState(false),[search,setSearch]=useState(''),[offset,setOffset]=useState(0),[data,setData]=useState({items:[],total:0,has_more:false}),[busy,setBusy]=useState(false),[selectedLabel,setSelectedLabel]=useState(valueLabel);const ref=useRef(null),inputRef=useRef(null),debounced=useDebounce(search,220);useEffect(()=>{const close=e=>{if(ref.current&&!ref.current.contains(e.target))setOpen(false)};addEventListener('mousedown',close);return()=>removeEventListener('mousedown',close)},[]);useEffect(()=>{setOffset(0)},[debounced,country,subdivision,kind]);useEffect(()=>{if(valueLabel)setSelectedLabel(valueLabel);if(!value)setSelectedLabel('')},[value,valueLabel]);useEffect(()=>{if(!open)return;let live=true;setBusy(true);api.catalogueFilterPage({kind,country,subdivision,query:debounced,limit:PAGE_OF[kind]||10,offset}).then(x=>{if(!live)return;setData(x||{items:[],total:0,has_more:false});const hit=(x?.items||[]).find(y=>String(y.value)===String(value));if(hit)setSelectedLabel(hit.label)}).catch(()=>live&&setData({items:[],total:0,has_more:false})).finally(()=>live&&setBusy(false));return()=>{live=false}},[open,kind,country,subdivision,debounced,offset,value]);useEffect(()=>{if(open&&typeof window!=='undefined'&&window.matchMedia?.('(pointer:fine)').matches)setTimeout(()=>inputRef.current?.focus(),0)},[open]);const items=data.items||[],per=PAGE_OF[kind]||10,page=Math.floor(offset/per)+1,pages=Math.max(1,Math.ceil(Number(data.total||0)/per));return <div className="m-filter-select" ref={ref}><button className={`m-filter-button ${value?'has-value':''}`} onClick={()=>setOpen(x=>!x)}><span><small>{label}</small><strong>{selectedLabel||'All'}</strong></span>{busy?<span className="m-spinner tiny"/>:<ChevronDown size={14}/>}</button>{open&&<div className="m-filter-popover"><div className="m-filter-search"><Search size={14}/><input ref={inputRef} value={search} onChange={e=>setSearch(e.target.value)} placeholder={`Search ${label.toLowerCase()}…`}/></div><button className={!value?'selected':''} onClick={()=>{onChange('','All');setSelectedLabel('');setOpen(false);setSearch('');setOffset(0)}}><span>All</span></button>{items.map((x,i)=><React.Fragment key={String(x.value)}>{x.group&&x.group!==items[i-1]?.group&&<div className="m-filter-group" role="presentation" data-filter-group={x.group}>{x.group}</div>}<button className={String(value)===String(x.value)?'selected':''} onClick={()=>{setSelectedLabel(x.label);onChange(x.value,x.label);setOpen(false);setSearch('');setOffset(0)}}><span>{x.label}</span>{x.meta&&!x.group&&<small>{x.meta}</small>}</button></React.Fragment>)}{!items.length&&!busy&&<div className="m-option-empty" data-empty-reason>{(!search&&data.empty_reason)||'No matching options'}</div>}{Number(data.total||0)>per&&<div className="m-filter-pager"><button disabled={offset===0} onClick={()=>setOffset(o=>Math.max(0,o-per))}>Previous</button><span>{page} / {pages}</span><button disabled={!data.has_more} onClick={()=>setOffset(o=>o+per)}>Next</button></div>}</div>}</div>}
function AsyncPagedFilterSelect({kind,label,value,valueLabel='',onChange,country='',survey=''}){const[open,setOpen]=useState(false),[search,setSearch]=useState(''),[offset,setOffset]=useState(0),[data,setData]=useState({items:[],total:0,has_more:false}),[busy,setBusy]=useState(false),[selectedLabel,setSelectedLabel]=useState(valueLabel);const ref=useRef(null),inputRef=useRef(null),debounced=useDebounce(search,220);useEffect(()=>{const close=e=>{if(ref.current&&!ref.current.contains(e.target))setOpen(false)};addEventListener('mousedown',close);return()=>removeEventListener('mousedown',close)},[]);useEffect(()=>{setOffset(0)},[debounced,country,survey,kind]);useEffect(()=>{if(valueLabel)setSelectedLabel(valueLabel);if(!value)setSelectedLabel('')},[value,valueLabel]);useEffect(()=>{if(!open)return;let live=true;setBusy(true);api.filterOptionPage({kind,country,survey,query:debounced,limit:10,offset}).then(x=>{if(!live)return;setData(x||{items:[],total:0,has_more:false});const hit=(x?.items||[]).find(y=>String(y.value)===String(value));if(hit)setSelectedLabel(hit.label)}).catch(()=>live&&setData({items:[],total:0,has_more:false})).finally(()=>live&&setBusy(false));return()=>{live=false}},[open,kind,country,survey,debounced,offset,value]);useEffect(()=>{if(open&&typeof window!=='undefined'&&window.matchMedia?.('(pointer:fine)').matches)setTimeout(()=>inputRef.current?.focus(),0)},[open]);const items=data.items||[],page=Math.floor(offset/10)+1,pages=Math.max(1,Math.ceil(Number(data.total||0)/10));return <div className="m-filter-select" ref={ref}><button className={`m-filter-button ${value?'has-value':''}`} onClick={()=>setOpen(x=>!x)}><span><small>{label}</small><strong>{selectedLabel||'All'}</strong></span>{busy?<span className="m-spinner tiny"/>:<ChevronDown size={14}/>}</button>{open&&<div className="m-filter-popover"><div className="m-filter-search"><Search size={14}/><input ref={inputRef} value={search} onChange={e=>setSearch(e.target.value)} placeholder={`Search ${label.toLowerCase()}…`}/></div><button className={!value?'selected':''} onClick={()=>{onChange('','All');setSelectedLabel('');setOpen(false);setSearch('');setOffset(0)}}><span>All</span></button>{items.map(x=><button key={String(x.value)} className={String(value)===String(x.value)?'selected':''} onClick={()=>{setSelectedLabel(x.label);onChange(x.value,x.label);setOpen(false);setSearch('');setOffset(0)}}><span>{x.label}</span>{x.meta&&<small>{x.meta}</small>}</button>)}{!items.length&&!busy&&<div className="m-option-empty">No matching options</div>}{Number(data.total||0)>10&&<div className="m-filter-pager"><button disabled={offset===0} onClick={()=>setOffset(o=>Math.max(0,o-10))}>Previous</button><span>{page} / {pages}</span><button disabled={!data.has_more} onClick={()=>setOffset(o=>o+10)}>Next</button></div>}</div>}</div>}

// 18 Nov 2026: the Campuses list's Locality search: text typed, applied on Enter or on leaving the box (the server matches it as typed text)
function LocalityFilter({value,onChange}){const[t,setT]=useState(value);useEffect(()=>{setT(value)},[value]);const go=()=>{const v=t.trim();if(v!==value)onChange(v)}
  return <div className="m-filter-select" data-campus-locality-filter><label className={`m-filter-button m-filter-text ${value?'has-value':''}`}><span><small>Locality</small><input value={t} maxLength={80} placeholder="Any" aria-label="Locality" onChange={e=>setT(e.target.value)} onBlur={go} onKeyDown={e=>{if(e.key==='Enter'){e.preventDefault();go()}}}/></span></label></div>}
function TriFilter({label,value,onChange}){return <FilterSelect label={label} value={value} onChange={onChange} options={[opt('true','Yes'),opt('false','No')]}/>}function opt(value,label,meta=''){return{value,label,meta}}
const ADAPTER_CELL={admitting:['Admitting','tone-success'],testing:['Testing','tone-info'],off:['Switched off','tone-neutral']}
// v2.15.316 (Platform Admin 22 Oct 2026 16:22): a provider with no active course needs no adapter; it says so instead of offering Create adapter
function AdapterCell({state,onOpen,noCourses=false}){if(!state)return <span className="m-row-skeleton"/>;const build=state.build,active=build&&!['done','failed','stopped'].includes(build.status),has=Boolean(state.adapter);if(noCourses&&!has&&!active)return <span className="m-adapter-cell" data-adapter-cell="no_courses"><small className="cf-chip tone-neutral" title="No active courses: nothing for a reader to read. Onboarding starts by itself once the provider has an active course.">No courses</small></span>;const [l,t]=active?['Building…','tone-info']:ADAPTER_CELL[state.adapter]||['No reader','tone-neutral'];// s781: the state badge reads in full; Open adapter is a compact icon beside it
  if(!(has||active))return <span className="m-adapter-cell" data-adapter-cell={state.adapter||'none'}><button type="button" className="m-secondary compact" onClick={e=>{e.stopPropagation();onOpen()}}>Create reader</button></span>
  return <span className="m-adapter-cell" data-adapter-cell={state.adapter||'none'}><small className={`cf-chip ${t}`}>{l}</small><button type="button" className="m-adapter-open" title="Open reader" onClick={e=>{e.stopPropagation();onOpen()}}><ExternalLink size={14} aria-hidden="true"/><span className="pl-sr">Open reader</span></button></span>}
// v2.15.225 (Platform Admin, 9 Oct 2026: "doesn't pan out to page width, columns not adjustable"): every list fills the
// width of the page with a fixed layout, so one long value can never push other columns off screen; drag a heading's right
// edge to resize a column (double-click resets). Widths are remembered per list in this browser only.
function DataTable(p){return <SharedDataTable {...p} cellOf={cell}/>}

function columns(type,complete){if(complete)return[{key:'canonical_title',label:'Course',width:300,sortKey:'course'},{key:'provider_name',label:'Provider',width:240,sortKey:'provider'},{key:'course_code',label:'Course code',width:150},{key:'completeness_score_v2',label:'Completeness',width:120,sortKey:'completeness'},{key:'has_fee',label:'Fee',width:90},{key:'has_intake',label:'Intake',width:90},{key:'has_english',label:'English',width:90},{key:'last_verified_at',label:'Verified',width:150,sortKey:'verified'}];if(type==='provider')return[{key:'canonical_name',label:'Provider',width:300,sortKey:'provider'},{key:'country_code',label:'Country',width:110},{key:'subdivision_name',label:'State / Region',width:160},{key:'city',label:'City',width:150},{key:'course_count',label:'Courses',width:95,sortKey:'courses'},{key:'university_groups',label:'Group',width:110},{key:'evidence_count',label:'Evidence',width:95},{key:'lifecycle_status',label:'Lifecycle',width:115},{key:'publication_status',label:'Publication',width:130},{key:'last_verified_at',label:'Verified',width:150,sortKey:'verified'}];if(type==='course')return[{key:'canonical_title',label:'Course',width:310,sortKey:'course'},{key:'provider_name',label:'Provider',width:240,sortKey:'provider'},{key:'course_code',label:'Course code',width:155},{key:'subdivision_name',label:'State / Region',width:150},{key:'city_names',label:'City',width:150,sortKey:'city'},{key:'level_name',label:'Study level',width:150},{key:'field_of_study',label:'Field',width:190,sortKey:'field'},{key:'intl_fee_amount',label:'International fee',width:190,sortKey:'intl_fee'},{key:'fee_amount',label:'Tuition Only',width:150,sortKey:'fee'},{key:'completeness_score_v2',label:'Completeness',width:120,sortKey:'completeness'},{key:'last_verified_at',label:'Verified',width:145,sortKey:'verified'}];if(type==='campus')return[{key:'name',label:'Location name',width:270,sortKey:'campus'},{key:'provider_name',label:'Provider',width:260,sortKey:'provider'},{key:'country_code',label:'Country',width:105},{key:'subdivision_name',label:'State / Region',width:160},{key:'city',label:'City',width:150,sortKey:'city'},{key:'locality_name',label:'Locality',width:200},{key:'is_primary',label:'Primary',width:110},{key:'course_count',label:'Courses',width:90,sortKey:'courses'},{key:'status',label:'Status',width:110}];// v2.15.171 (Platform Admin, 3 Oct 2026 23:27: match the mockup): Scholarship with its provider, Value, Who it is for, Closes, Status with its reason
  // v2.15.223 (Platform Admin, 9 Oct 2026: "fluid columns, order on each column heading"): one column per fact, every heading sorts
  return[{key:'sch_name',label:'Scholarship',width:260,sortKey:'scholarship'},{key:'provider_name',label:'Provider',width:190,sortKey:'provider'},{key:'sch_type',label:'Type',width:150,sortKey:'type'},{key:'sch_who',label:'Who it is for',width:200,sortKey:'audience'},{key:'value_label',label:'Value',width:170,sortKey:'award'},{key:'sch_courses',label:'Courses',width:100,sortKey:'courses'},{key:'sch_closes',label:'Closes',width:130,sortKey:'close'}]}
// 13 Nov 2026 (Platform Admin 20:44: "make the column and filter available in ui to see results"): the verified detail facts the
// F-SCH detail fill writes (award type, sponsor, benefits, how to apply, duration, nationality rule), as optional columns and filters.
// The base column set above is unchanged; these columns show only when "Detail columns" is on.
const SCH_DETAIL_COLS=[{key:'sch_award_type',label:'Award type',width:150,sortKey:'award_type'},{key:'sch_sponsor',label:'Sponsor',width:190,sortKey:'sponsor'},{key:'sch_benefits',label:'Benefits',width:240},{key:'sch_method',label:'How to apply',width:170,sortKey:'method'},{key:'sch_duration',label:'Duration',width:110},{key:'sch_nat_status',label:'Nationality rule',width:150,sortKey:'nationality'},{key:'sch_detail',label:'Detail',width:150},{key:'sch_round',label:'Round',width:150,sortKey:'round'},{key:'sch_source',label:'Source read',width:120,sortKey:'source'},{key:'sch_links',label:'Course links',width:190,sortKey:'links'},{key:'sch_recovery',label:'Recovery / next action',width:240},{key:'sch_consumers',label:'Website v3 / Zoho v3',width:170}]
const SCH_AWARD={scholarship:'Scholarship',bursary:'Bursary',tuition_waiver:'Tuition waiver',fee_discount:'Fee discount',research_funding:'Research funding',grant:'Grant',stipend:'Stipend',other:'Other'}
const SCH_METHOD={separate_application:'Separate application',automatic_consideration:'Automatic consideration',provider:'Through the provider',nomination:'Nomination'}
const SCH_NAT={restricted:['Restricted','warning'],unrestricted:['Any nationality','success'],under_review:['Under review','info'],unknown:['Not stated','neutral']}
const SCH_AWARD_OPTS=[...Object.entries(SCH_AWARD).map(([k,v])=>opt(k,v)),opt('not_held','Not held yet')],SCH_METHOD_OPTS=[...Object.entries(SCH_METHOD).map(([k,v])=>opt(k,v)),opt('not_held','Not held yet')],SCH_NAT_OPTS=Object.entries(SCH_NAT).map(([k,[v]])=>opt(k,v))
const SCH_DETAIL_ARGS=[['awardType','award_type'],['nationalityStatus','nationality_status'],['applicationMethod','application_method'],['hasDescription','has_description'],['hasBenefits','has_benefits'],['hasSponsor','has_sponsor'],['hasCloseDate','has_close_date'],['detailRead','detail_read'],['roundState','round_state'],['courseLinks','course_links'],['recoveryStatus','recovery_status'],['sourceStale','source_stale'],['nationalityCountry','nationality_country'],['nationalityUnknownToo','nationality_unknown_too']]
const durLabel=d=>d&&d.value!=null?`${d.value} ${d.unit||''}`.trim():''
// 13 Nov 2026 (S2-Scholarship directive §6): state, round, source freshness, course link basis, detail recovery and consumer columns and filters.
const SCH_STATE={published:'Published',ready:'Ready to publish',held:'Held',inactive:'Withdrawn (inactive)',any:'Every state'}
const SCH_ROUND={open:['Open','success'],rolling:['Rolling','success'],closed_recent:['Closed this cycle','neutral'],stale_round:['Last round over a year ago','warning'],no_dates:['No dates held','neutral']}
const SCH_LINK={named:'Page names the course',provider_wide:'Page says every course',derived_only:'Derived from level and field only',none:'No course links'}
const SCH_RECOVERY={read:['Detail read','success'],queued:['Detail read queued','info'],recovery_queued:['Long-page recovery queued','info'],long_page_failed:['Long page not read yet','warning'],recovery_failed:['Recovery failed','danger'],not_read:['Not read yet','neutral']}
const SCH_NEXT={read:'',queued:'Waiting for the detail reader',recovery_queued:'Sectioned re-read of the stored page',long_page_failed:'Recovery is queued by the next detail backfill',recovery_failed:'Check the official page by hand',not_read:'Queued by the next detail backfill'}
const SCH_STATE_OPTS=Object.entries(SCH_STATE).map(([k,v])=>opt(k,v)),SCH_ROUND_OPTS=Object.entries(SCH_ROUND).map(([k,[v]])=>opt(k,v)),SCH_LINK_OPTS=Object.entries(SCH_LINK).map(([k,v])=>opt(k,v)),SCH_RECOVERY_OPTS=Object.entries(SCH_RECOVERY).map(([k,[v]])=>opt(k,v))
// v2.15.130 (sch-jargon): plain labels for scholarship type and audience codes.
const SCH_TYPE={provider_scholarship:'University scholarship',government_scholarship:'Government scholarship',external_scholarship:'External scholarship',bursary:'Bursary',fee_discount:'Fee discount'},SCH_AUD={international:'International students',domestic:'Domestic students',international_and_domestic:'International and domestic',not_stated:'Not stated on the page',all:'All students'} // v2.15.167 (Decision 244): read from each scholarship's wording
const NAT_NAME={'R-ASEAN':'ASEAN region','R-SASIA':'South Asia','R-LATAM':'Latin America','R-AFRICA':'Africa','R-EUROPE':'Europe','R-MENA':'Middle East','R-PACIFIC':'Pacific','R-NASIA':'North Asia','R-AMERICAS':'The Americas','R-CARIB':'Caribbean','R-CASIA':'Central Asia',IN:'India',CN:'China',NP:'Nepal',PK:'Pakistan',BD:'Bangladesh',LK:'Sri Lanka',VN:'Vietnam',ID:'Indonesia',MY:'Malaysia',SG:'Singapore',TH:'Thailand',PH:'Philippines',KH:'Cambodia',MM:'Myanmar',BN:'Brunei',JP:'Japan',KR:'Korea',TW:'Taiwan',HK:'Hong Kong',NG:'Nigeria',KE:'Kenya',GH:'Ghana',ZA:'South Africa',ZW:'Zimbabwe',CO:'Colombia',MX:'Mexico',CL:'Chile',BR:'Brazil',AR:'Argentina',PE:'Peru',US:'United States',CA:'Canada',GB:'United Kingdom',NZ:'New Zealand',PG:'Papua New Guinea',FJ:'Fiji',AF:'Afghanistan',SA:'Saudi Arabia',AE:'United Arab Emirates'}
// v2.15.224: pill colours — type of scholarship, who it is for, and how close the application closing date is
const SCH_TYPE_TONE={provider_scholarship:'info',government_scholarship:'success',external_scholarship:'violet',bursary:'warning',fee_discount:'neutral'},SCH_AUD_TONE={international:'violet',domestic:'neutral',international_and_domestic:'info',all:'info',not_stated:'neutral'}
function natShort(n){if(!n.length)return'Any nationality';const names=n.map(c=>NAT_NAME[c]||c);return names.length>2?`${names.slice(0,2).join(', ')} +${names.length-2} more`:names.join(', ')}
function closeState(d){if(!d)return{tone:'neutral',label:'No closing date',title:'The page states no closing date'};const t=new Date(`${String(d).slice(0,10)}T23:59:59`),days=Math.ceil((t-new Date())/86400000);if(!Number.isFinite(days))return{tone:'neutral',label:'—'};if(days<0)return{tone:'danger',label:`Closed ${fmtDate(d)}`,title:'Applications have closed'};if(days<=30)return{tone:'warning',label:fmtDate(d),title:`Closes in ${days} day${days===1?'':'s'}`};return{tone:'success',label:fmtDate(d),title:'Open'}}
const SCH_STATUS={published:['Published','sch-st sch-st-pub'],ready:['Ready to publish','sch-st sch-st-ready'],held:['Held','sch-st sch-st-held'],inactive:['Inactive','sch-st sch-st-off']}
const capFirst=t=>t?String(t).charAt(0).toUpperCase()+String(t).slice(1):''
const FEE_BASIS={annual:'per year',per_year:'per year',total_course:'whole course',registered_total_course:'whole course (registered)',per_semester:'per semester',per_trimester:'per trimester',per_unit:'per unit',per_credit:'per credit',per_week:'per week',per_term:'per term'}
const feeBasisLabel=b=>FEE_BASIS[b]||humanise(String(b||''))
// v2.15.343 (UI audit Phase 3): a register sometimes gives no name ("N/A", "NA", "--"); the row says so with the register code instead of printing the placeholder
const NO_NAME=/^(n\/?a|-+|—|none|null|unknown)$/i
// UI audit Phase 1 (24 Oct 2026): a record id standing in for a course code is an internal, not a code the student sees
const isGuid=v=>/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(v||''))
function displayName(v,r){const t=String(v??'').trim();if(t&&!NO_NAME.test(t))return{text:t,unnamed:false};const code=r?.course_code||r?.display_code||(r?.stable_key?String(r.stable_key).split(':').pop():'');return{text:`Unnamed on the register${code?` (${code})`:''}`,unnamed:true}}
function cell(r,key){const v=r[key];
  // 18 Nov 2026 (Platform Admin 07:03): Campuses list: the primary campus as a badge; the locality of the campus postcode, saying when it is still a draft
  if(key==='is_primary')return v===true?<span data-campus-primary="1"><StatusChip tone="success" label="Primary" title={r.primary_basis?`Basis: ${humanise(r.primary_basis)}`:undefined}/></span>:v===false?<span className="sch-muted" data-campus-primary="0">—</span>:'—'
  if(key==='locality_name')return r.locality_name?<span className="sch-chips" data-campus-locality={r.locality_status||''} title={r.postcode?`From postcode ${r.postcode}`:undefined}>{r.locality_name}{r.locality_status&&!['approved','published'].includes(r.locality_status)?<StatusChip tone="neutral" label={humanise(r.locality_status)} title="This locality has not been approved yet (Destination data)"/>:null}</span>:<span className="sch-muted" data-campus-locality="none" title={r.postcode?`No locality holds postcode ${r.postcode} yet`:'This campus has no postcode'}>{r.postcode?'No locality yet':'No postcode'}</span>
  if(key==='sch_round'){const[l,tone]=SCH_ROUND[r.round_state]||SCH_ROUND.no_dates;return <span className="sch-chips"><StatusChip tone={tone} label={l}/>{r.application_close_date?<span className="sch-muted">{fmtDate(r.application_close_date)}</span>:null}</span>}
  if(key==='sch_source')return r.source_read_at?<span title={r.source_url||''}>{fmtDate(r.source_read_at)}</span>:<span className="sch-muted">Never read</span>
  if(key==='sch_links'){const n=Number(r.named_courses||0),p=Number(r.provider_wide_courses||0),d=Number(r.derived_courses||0);return n+p+d===0?<span className="sch-muted">No course links</span>:<span className="sch-wrap" title="Named: the page names the course. Every course: the page says all courses. Derived: from level and field only.">{n?`${fmtNumber(n)} named`:''}{n&&(p||d)?' · ':''}{p?`${fmtNumber(p)} every course`:''}{p&&d?' · ':''}{d?`${fmtNumber(d)} derived`:''}</span>}
  if(key==='sch_recovery'){const[l,tone]=SCH_RECOVERY[r.recovery_status]||SCH_RECOVERY.not_read;const nx=SCH_NEXT[r.recovery_status]||'';return <span className="sch-chips"><StatusChip tone={tone} label={l}/>{nx?<span className="sch-muted">{nx}</span>:null}</span>}
  if(key==='sch_consumers')return <span className="sch-chips"><StatusChip tone={r.website_v3==='served'?'success':r.website_v3==='blocked'?'warning':'neutral'} label={r.website_v3==='served'?'Website v3: served':r.website_v3==='blocked'?'Website v3: held back':'Website v3: not served'}/><StatusChip tone="neutral" label="Zoho v3: not verified"/></span>
  if(key==='sch_award_type')return r.award_type?<StatusChip tone="info" label={SCH_AWARD[r.award_type]||humanise(r.award_type)}/>:<span className="sch-muted">Not held yet</span>
  if(key==='sch_sponsor')return r.sponsor?<span className="sch-wrap" title={[r.sponsor,r.programme].filter(Boolean).join(' · ')}>{r.sponsor}{r.programme?<span className="sch-muted"> · {r.programme}</span>:null}</span>:<span className="sch-muted">—</span>
  if(key==='sch_benefits')return r.benefits_label?<span className="sch-wrap" title={r.benefits_label}>{r.benefits_label}</span>:<span className="sch-muted">{Number(r.benefit_count)?`${fmtNumber(r.benefit_count)} held`:'None held yet'}</span>
  if(key==='sch_method'){const m=r.application_method;return <span className="sch-chips">{m?<StatusChip tone={m==='automatic_consideration'?'success':'neutral'} label={SCH_METHOD[m]||humanise(m)}/>:<span className="sch-muted">Not held yet</span>}{r.application_rolling?<StatusChip tone="violet" label="Rolling"/>:null}</span>}
  if(key==='sch_duration'){const t=durLabel(r.award_duration);return t?<span>{t}</span>:<span className="sch-muted">—</span>}
  if(key==='sch_nat_status'){const[l,tone]=SCH_NAT[r.nationality_status]||SCH_NAT.unknown;return <StatusChip tone={tone} label={l}/>}
  if(key==='sch_detail')return <span className="sch-chips"><StatusChip tone={r.detail_read?'success':'neutral'} label={r.detail_read?'Detail read':'Not read yet'}/>{r.has_description?null:<StatusChip tone="warning" label="No description"/>}</span>
  // v2.15.224 (Platform Admin, 9 Oct 2026: "coloured pills"): type, who it is for, courses and closing date as status pills
  if(key==='sch_courses'){const n=Number(r.mapped_course_count)||0;return <span data-sch-courses><StatusChip tone={n?'success':'warning'} label={n?`${fmtNumber(n)} linked`:'None linked yet'}/></span>}
  if(key==='sch_type'){const t=r.scholarship_type;return t?<StatusChip tone={SCH_TYPE_TONE[t]||'neutral'} label={SCH_TYPE[t]||humanise(t)}/>:<span className="sch-muted">—</span>}
  if(key==='sch_closes'){const c=closeState(r.application_close_date);return <StatusChip tone={c.tone} label={c.label} title={c.title}/>}
  if(key==='provider_name'){const pn=displayName(r.provider_name,null);return <span className={`sch-wrap${pn.unnamed?' m-unnamed':''}`} title={r.provider_name||''}>{r.provider_name==null?'—':pn.text}</span>}
  if(key==='sch_name')return <strong className="sch-wrap sch-name" title={r.name}>{r.name??'—'}</strong>
  if(key==='value_label')return v?<span className="sch-wrap" title={v}>{v}</span>:<span className="sch-wrap sch-muted">Value not stated</span>
  if(key==='sch_who'){const n=Array.isArray(r.nationalities)?r.nationalities:[];return <span className="sch-chips"><StatusChip tone={SCH_AUD_TONE[r.audience]||'neutral'} label={SCH_AUD[r.audience]||'Not stated'}/><StatusChip tone="neutral" label={natShort(n)} title={n.length?n.map(c=>NAT_NAME[c]||c).join(', '):'Any nationality'}/></span>}
  if(key==='sch_status'){const st=SCH_STATUS[r.status]||[humanise(r.publication_status||''),'sch-st'],why=Array.isArray(r.held_reasons)&&r.held_reasons.length?r.held_reasons.map(capFirst).join('; '):(r.status==='ready'?'Passes every check':'');return <span className="sch-status"><span className={st[1]}>{st[0]}</span>{why&&<small title={why}>{why}</small>}</span>}
  // v2.15.326 (Platform Admin 23 Oct 2026 12:52: "Still no city or fees on these"): the provider's international fee with its year, and the campus cities
  // v2.15.342 (UI audit Phase 2): the fee with its year and its basis as the blade prints it; "—" when the provider publishes none
  if(key==='intl_fee_amount')return v!=null?<span title="International tuition the provider publishes">{fmtMoney(Number(v),r.intl_fee_currency)}{r.intl_fee_year?` (${r.intl_fee_year})`:''}{r.intl_fee_basis?<small className="m-fee-basis"> · {feeBasisLabel(r.intl_fee_basis)}</small>:null}</span>:'—'
  if(key==='city_names')return v||'—'
  if(key==='application_close_date')return v?fmtDate(v):'—';if(key==='scholarship_type')return v?(SCH_TYPE[v]||humanise(v)):'—';if(key==='audience')return v?(SCH_AUD[v]||humanise(v)):'—';if(key==='nationalities')return Array.isArray(v)&&v.length?v.join(', '):'—';if(key==='award_value_text'){const lab=r.value_label;return lab?<span className="m-cell-clip" title={lab}>{lab}</span>:<span className="m-cell-clip" title={String(v||'')}>Value not stated</span>}if(key==='award_value_text_raw')return v?<span className="m-cell-clip" title={String(v)}>{String(v)}</span>:'—';if(key==='university_groups')return <UniversityGroups value={v} short/>;if(['canonical_name','canonical_title','name'].includes(key)){const nm=displayName(v,r);return <span className="m-cell-title" data-stable-key={r.stable_key||undefined}><strong className={nm.unnamed?'m-unnamed':''}>{nm.text}</strong></span>};if(key==='country_code')return <CountryTag code={v}/>;if(key==='course_code'){const c=r.display_code||v;if(!c||isGuid(c))return'—';return r.code_kind==='studysearch'?<span className="m-code-ss" data-code-kind="studysearch" title="StudySearch code: the university and regulator print no code for this course"><code className="m-code">{c}</code><small>SS</small></span>:<code className="m-code">{c}</code>}if(key==='fee_amount')return v==null?'—':fmtMoney(v,r.fee_currency||'AUD');if(key==='completeness_score_v2')return <Score value={v??r.completeness_score}/>;if(['has_fee','has_intake','has_english','has_scholarship'].includes(key))return <Bool value={v}/>;if(key.includes('status')||key==='status')return <Status value={v}/>;if(key.endsWith('_at'))return v?fmtDate(v):'Never';return v==null||v===''?'—':String(v)}
function UniversityGroups({value,short=false}){const list=Array.isArray(value)?value:[];if(!list.length)return short?'—':null;return <span style={{display:'inline-flex',gap:4,flexWrap:'wrap'}}>{list.map(g=><span key={g.code} className="m-status status-info" title={g.name}>{short?String(g.code||'').toUpperCase():g.name}</span>)}</span>}
function Score({value}){const n=Math.max(0,Math.min(100,Number(value)||0));return <span className="m-score"><span><i style={{width:`${n}%`}}/></span><b>{fmtPercent(n)}</b></span>}
// v2.15.276 (Decision 258): institution type cell. The basis (rule or reason) shows on hover.
function TypeCell({row,opts,can,busy,onSet}){const code=row.provider_type_code,basis=row.provider_type_basis||'',locked=Boolean(row.provider_type_locked)
  const shown=code?<span data-type-code={code} title={basis||undefined}>{row.provider_type_name||code}{locked?' · set by hand':''}</span>:basis?<span data-type-code="none"><StatusChip tone="warning" label="Needs type" title={basis}/></span>:<span data-type-code="none">—</span>
  if(!can||!opts.length)return shown
  return <span className="m-type-cell" style={{display:'grid',gap:4}} data-type-control>{shown}<select aria-label={`Institution type for ${row.canonical_name||'provider'}`} value={locked&&code?code:'auto'} disabled={busy} onChange={e=>onSet(e.target.value)}><option value="auto">Auto (register rules)</option>{opts.map(t=><option key={t.code} value={t.code}>{t.name}</option>)}</select></span>}
function PublishSwitch({on,busy,can,archived,onToggle}){
  const label=archived?'Archived':on?'Published':'Unpublished'
  return <span className="m-publish" data-publish={on?'on':'off'}><button type="button" role="switch" aria-checked={on} aria-label={`Published: ${label}`} className={`m-switch${on?' on':''}`} disabled={!can||busy} title={archived?'Restore the provider to publish it':can?(on?'Switch off to hide this provider from Wix, Zoho and the website and pause its background work':'Unpublished: hidden and its background work is paused. Switch on to publish this provider'):'PIM Operators and above can change this'} onClick={e=>{e.stopPropagation();onToggle()}}><i/></button><small>{busy?'Saving…':label}</small></span>
}
function Bool({value}){return <span className={`m-bool ${value?'yes':'no'}`}>{value?'Yes':'No'}</span>}
function Status({value}){const s=String(value??'unknown').toLowerCase();return <StatusChip value={s} label={humanise(s)}/>}


// CF-247 A1 (Platform Admin mandate 29 Oct 2026 12:23): on a course the evidence button opens the evidence and history overlay
// (CourseEvidenceOverlay); other records keep opening the Evidence page. While the overlay is open, Escape closes it, not the drawer.
// 13 Nov 2026 (S2-Scholarship directive §6): the record's delivery facts from the catalogue row (canonical value, latest reading, recovery, consumers)
function SchDeliveryPanel({r}){const[rl,rt]=SCH_ROUND[r.round_state]||SCH_ROUND.no_dates,[cl,ct]=SCH_RECOVERY[r.recovery_status]||SCH_RECOVERY.not_read;
  const row=(k,v)=><div className="sch-delivery-row" key={k}><span className="sch-muted">{k}</span><span>{v}</span></div>;
  return <section className="m-panel sch-delivery" data-sch-delivery><PanelTitle title="Data delivery"/>
    {row('Round',<><StatusChip tone={rt} label={rl}/>{r.application_close_date?` closes ${fmtDate(r.application_close_date)}`:''}</>)}
    {row('Official page last read',r.source_read_at?fmtDateTime(r.source_read_at):'Never read')}
    {row('Detail reading',<><StatusChip tone={ct} label={cl}/>{SCH_NEXT[r.recovery_status]?` ${SCH_NEXT[r.recovery_status]}`:''}</>)}
    {row('Description',r.has_description?'Held':'Missing')}
    {row('Benefits',r.benefits_label||(Number(r.benefit_count)?`${fmtNumber(r.benefit_count)} held`:'None held yet'))}
    {row('How to apply',r.application_method?(SCH_METHOD[r.application_method]||humanise(r.application_method))+(r.application_rolling?' (rolling)':''):'Not held yet')}
    {row('Nationality rule',(SCH_NAT[r.nationality_status]||SCH_NAT.unknown)[0])}
    {row('Course links',`${fmtNumber(r.named_courses||0)} named · ${fmtNumber(r.provider_wide_courses||0)} every course · ${fmtNumber(r.derived_courses||0)} derived`)}
    {row('Website v3',r.website_v3==='served'?'Served':r.website_v3==='blocked'?'Held back by Layer 4':'Not served')}
    {row('Zoho v3','Not verified (Zoho v3 not live)')}
  </section>}
function DetailDrawer({type,data,row=null,busy,rank=0,onClose,navigate,onError,onChanged}){const[evidence,setEvidence]=useState(false);const[preview,setPreview]=useState('admin');const viewTier=effectiveTier(rank,preview);useEffect(()=>setEvidence(false),[data?.id]);useEffect(()=>{if(evidence)return;const k=e=>e.key==='Escape'&&onClose();addEventListener('keydown',k);return()=>removeEventListener('keydown',k)},[onClose,evidence]);const title=detailTitle(data,type);const courseEvidence=type==='course'&&Number(rank)>=3;return <><button className="m-drawer-backdrop" onClick={onClose}/><aside className={"m-drawer m-drawer-"+type} aria-label={humanise(type)+" detail"} data-view-tier={viewTier} data-view-audience={audienceOf(viewTier)}><VisibilityStyle/><div className="m-drawer-head"><div>{type==='provider'&&data?.id?<><small>Provider detail</small><ProviderBrand providerId={data.id} name={title} subtitle={[data?.country_code,data?.primary_city].filter(Boolean).join(' · ')} size={54} editable/></>:<><small>{humanise(type)} detail</small><h2>{title}</h2></>}{canPreview(rank)&&data?.id&&['course','provider'].includes(type)&&<PreviewAs value={preview} onChange={setPreview}/>}</div><div style={{display:'flex',gap:6}}>{data?.id&&['provider','course'].includes(type)&&<button title={`Compare this ${type}`} onClick={()=>navigate?.('Compare',{type,ids:data.id})}><Activity size={17}/></button>}{data?.id&&courseEvidence&&<button type="button" title="Evidence and history" aria-label="Evidence and history" aria-haspopup="dialog" aria-expanded={evidence} onClick={()=>setEvidence(true)} data-course-evidence-open><BookOpen size={17}/></button>}{data?.id&&!courseEvidence&&['provider','course','campus','scholarship'].includes(type)&&<button title="Open supporting evidence" onClick={()=>navigate?.('Evidence',{entity_type:type,entity_id:data.id})}><BookOpen size={17}/></button>}<button onClick={onClose} aria-label={"Close "+humanise(type)+" detail"}><X size={18}/></button></div></div><div className="m-drawer-content">{busy?<div className="m-drawer-loading"><span className="m-spinner"/>Loading…</div>:<DetailBody type={type} data={data} row={row} rank={rank} navigate={navigate} onError={onError} onChanged={onChanged}/>}</div></aside>{evidence&&data?.id&&<CourseEvidenceOverlay courseId={data.id} title={title} scholarships={Array.isArray(data.course_scholarships?.items)?data.course_scholarships.items:[]} onClose={()=>setEvidence(false)} onError={onError}/>}</>}
// CF-247 Fill fields (Platform Admin directive 9-10 Nov 2026): the same panel as the Provider Catalogue's, for the provider open in the detail
function ProviderFillFieldsCard({providerId,rank}){const[open,setOpen]=useState(false);if(!(Number(rank)>=3)||!providerId)return null;return <section className="pff-detail" data-fill-fields-card><div><strong>Description</strong><p>Read this provider's description from its official page (or refresh a basic registry description) and see exactly where it stands, including the Website and Zoho.</p></div><button type="button" className="m-primary compact" onClick={()=>setOpen(true)}>Extract / refresh description now</button>{open&&<React.Suspense fallback={null}><ProviderFillFields providerIds={[providerId]} rank={rank} onClose={()=>setOpen(false)}/></React.Suspense>}</section>}
// v2.15.226: related insights load only when the fold is opened (provider_detail no longer carries them)
function ProviderMore({data,type,navigate}){const[open,setOpen]=useState(false),[ins,setIns]=useState(null),[err,setErr]=useState('');useEffect(()=>{if(!open||ins||!data?.id)return;let live=true;adminRead('provider_insights',{id:data.id}).then(x=>live&&setIns(x?.contextual_insights||{})).catch(e=>live&&setErr(e.message||String(e)));return()=>{live=false}},[open,data?.id]);return <details className="ds-more" data-provider-more onToggle={e=>setOpen(e.currentTarget.open)}><summary>More about this provider</summary><div><Layer4Intervention type={type} data={data}/>{open&&(err?<p className="fr-error" role="alert">{err}</p>:ins?<ContextualInsights data={ins} navigate={navigate} entityType="provider"/>:<div className="m-drawer-loading"><span className="m-spinner"/>Loading related insights…</div>)}</div></details>}
function detailTitle(d,type){if(!d)return'Loading…';const nm=displayName(d.display_title||d.canonical_title||d.canonical_name||d.name,d);return nm.unnamed?nm.text:(nm.text||humanise(type))}
function InternationalContacts({data,navigate}){const block=data?.international_contacts||{},items=Array.isArray(block.items)?block.items:[],events=Array.isArray(block.events)?block.events:[],summary=block.summary||{},profile=block.profile||{},disposition=block.disposition||{};return <section className="m-detail-section cf-contact-intel"><style>{`
.cf-contact-intel{display:grid;gap:10px}.cf-contact-head{display:flex;justify-content:space-between;gap:12px;align-items:flex-start}.cf-contact-head h3{margin:0;font-size:var(--cf-fs-base)}.cf-contact-head p{margin:4px 0 0;color:var(--cf-slate-500);font-size:var(--cf-fs-xs);line-height:1.45}.cf-contact-summary{display:flex;gap:6px;flex-wrap:wrap}.cf-contact-summary span{border:1px solid var(--cf-slate-200);background:var(--cf-slate-50);border-radius:var(--cf-radius-pill);padding:4px 7px;font-size:var(--cf-fs-2xs);color:var(--cf-slate-600);font-weight:750}.cf-contact-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px}.cf-contact-card{border:1px solid var(--cf-slate-200);border-radius:var(--cf-radius-lg);background:var(--cf-white);padding:10px;display:grid;gap:7px}.cf-contact-card.primary{border-color:var(--cf-indigo-200);background:var(--cf-slate-50)}.cf-contact-top{display:flex;justify-content:space-between;gap:8px;align-items:flex-start}.cf-contact-name{display:grid;gap:2px}.cf-contact-name strong{font-size:var(--cf-fs-md);color:var(--cf-slate-900)}.cf-contact-name small{font-size:var(--cf-fs-2xs);color:var(--cf-slate-500)}.cf-contact-badge{white-space:nowrap;border-radius:var(--cf-radius-pill);padding:3px 6px;font-size:var(--cf-fs-3xs);font-weight:850;background:var(--cf-indigo-50);color:var(--cf-indigo-700)}.cf-contact-badge.enriched{background:var(--cf-slate-100);color:var(--cf-slate-600)}.cf-contact-territory{display:grid;gap:2px;padding:7px 8px;border-radius:var(--cf-radius-md);background:var(--cf-slate-50)}.cf-contact-territory small{font-size:var(--cf-fs-3xs);text-transform:uppercase;letter-spacing:.04em;color:var(--cf-slate-400);font-weight:800}.cf-contact-territory strong{font-size:var(--cf-fs-xs);color:var(--cf-slate-700);line-height:1.45}.cf-contact-links{display:flex;gap:8px;flex-wrap:wrap;align-items:center}.cf-contact-links a{font-size:var(--cf-fs-2xs);color:var(--cf-indigo-600);text-decoration:none}.cf-contact-meta{font-size:var(--cf-fs-3xs);color:var(--cf-slate-400);line-height:1.4}.cf-contact-changes{border-top:1px solid var(--cf-slate-150);padding-top:8px}.cf-contact-changes strong{font-size:var(--cf-fs-2xs);color:var(--cf-slate-600)}.cf-contact-changes span{display:block;font-size:var(--cf-fs-3xs);color:var(--cf-slate-500);margin-top:3px}@media(max-width:760px){.cf-contact-grid{grid-template-columns:1fr}.cf-contact-head{display:grid}.cf-contact-summary{justify-content:flex-start}}
`}</style><div className="cf-contact-head"><div><h3>International contacts</h3><p>First-party university contacts are preferred. Licensed enrichment is secondary and does not overwrite university-published assignments.</p>{data?.id&&<button className="m-secondary compact" style={{marginTop:7}} onClick={()=>navigate?.('Provider Contacts',{provider_id:data.id})}><UsersRound size={12}/>View all Provider Contacts</button>}</div><div className="cf-contact-summary"><span>{humanise(disposition.disposition||'pending_acquisition')}</span><span>{Number(summary.first_party_contacts||0)} first-party</span><span>{Number(summary.enriched_contacts||0)} licensed</span>{Number(summary.unacknowledged_changes||0)>0&&<span>{summary.unacknowledged_changes} change signal{Number(summary.unacknowledged_changes)===1?'':'s'}</span>}</div></div>{!items.length&&disposition.disposition&&<div className="cf-contact-meta">A16 disposition: <strong>{humanise(disposition.disposition)}</strong>. Qualified first-party evidence is retained; missing contacts are never manufactured.</div>}{items.length?<div className="cf-contact-grid">{items.map((x,i)=><article key={x.id||i} className={`cf-contact-card ${x.source_class==='first_party'?'primary':''}`}><div className="cf-contact-top"><div className="cf-contact-name"><strong>{x.full_name||x.team_name||'International team'}</strong><small>{x.job_title||x.team_name||'Professional contact'}</small></div><span className={`cf-contact-badge ${x.source_class==='licensed_enrichment'?'enriched':''}`}>{x.source_class==='first_party'?'First-party university':'Licensed enrichment'}</span></div>{x.territory_text&&<div className="cf-contact-territory"><small>Territory / market</small><strong>{x.territory_text}</strong></div>}<div className="cf-contact-links">{x.work_email&&<a href={`mailto:${x.work_email}`}>{x.work_email}</a>}{x.work_phone&&<a href={`tel:${String(x.work_phone).replace(/[^+0-9]/g,'')}`}>{x.work_phone}</a>}{x.source_url&&<a href={x.source_url} target="_blank" rel="noreferrer">University source <ExternalLink size={9}/></a>}{x.professional_profile_url&&<a href={x.professional_profile_url} target="_blank" rel="noreferrer">Professional profile <ExternalLink size={9}/></a>}{x.evidence_id&&<EvidenceButton id={x.evidence_id} navigate={navigate}/>}</div><div className="cf-contact-meta">{x.source_provider?humanise(x.source_provider):'Source retained'} · Verified {x.last_verified_at?fmtDate(x.last_verified_at):'—'}{x.verification_state&&` · ${humanise(x.verification_state)}`}</div>{x.layer4&&<details><summary style={{fontSize:9,fontWeight:800,cursor:'pointer'}}>Layer 4 resolve</summary><Layer4Intervention type="provider_contact" data={x} publicationEnabled={false}/></details>}</article>)}</div>:<EmptyInline text={profile.enabled===false?'Contact discovery is disabled for this Provider.':'No current international recruitment contact has been verified yet.'}/>} {events.length>0&&<div className="cf-contact-changes"><strong>Recent contact signals</strong>{events.slice(0,3).map((e,i)=><span key={e.id||i}>{humanise(e.event_type)} · {e.detected_at?fmtDate(e.detected_at):'—'}</span>)}</div>}</section>}

function DetailBody({type,data,row=null,rank=0,navigate,onError,onChanged}){if(!data)return <EmptyInline text="No detail returned."/>;const ids=<Identifiers data={data} rank={rank}/>;if(type==='course')return <CourseDetailPolish data={data} navigate={navigate} rank={rank} onChanged={onChanged} editor={data.id?<CourseEditor inline courseId={data.id} onChanged={onChanged} onError={onError}/>:null} more={<><Layer4Intervention type={type} data={data}/>{ids}</>}><FieldProvenancePanel entity="course" id={data.id} rank={rank}/><CourseFieldStatus courseId={data.id} rank={rank}/><CourseCorrelated data={data} rank={rank}/><CourseScholarships data={data.course_scholarships} navigate={navigate}/><CourseScholarshipAction courseId={data.id} title={data.display_title||data.canonical_title}/><AttachmentNotes focus="course"/><CourseDescriptionBlock courseId={data.id} rank={rank} onError={onError}/></CourseDetailPolish>;const scalars=Object.entries(data).filter(([,v])=>v==null||['string','number','boolean'].includes(typeof v)).slice(0,24);if(type==='provider'){
    // v2.15.225 (Platform Admin, 9 Oct 2026: "remove unnecessary text and fields … consolidated view"): pills and fact
    // cards (courses, scholarships, contacts, campuses, website) › provider values as cards with Change › rankings; related
    // insights in one closed fold. The raw identifier, evidence, registration, source and history lists are not shown.
    return <div className="m-drawer-body"><ProviderSummary data={data} navigate={navigate}/><ProviderProvenancePanel row={row} data={data} rank={rank}/><ProviderCorrelated data={data} rank={rank}/><div data-vis="fill_actions" style={{display:'contents'}}><ProviderFillAction providerId={data.id} name={data.display_name||data.canonical_name} website={data.website}/><ProviderFillFieldsCard providerId={data.id} rank={rank}/><ProviderDescriptionFill providerId={data.id} name={data.display_name||data.canonical_name} rank={rank} onError={onError}/><ProviderScholarshipSearch providerId={data.id} onChanged={onChanged}/><ProviderScholarshipAction providerId={data.id} name={data.display_name||data.canonical_name}/></div>{data.id&&<ProviderEditor inline providerId={data.id} onChanged={onChanged} onError={onError}/>}{data.id&&<ProviderRankings providerId={data.id} navigate={navigate}/>}{data.id&&<ProviderEntryMatrix providerId={data.id}/>}<ProviderMore data={data} type={type} navigate={navigate}/>{ids}</div>}
  // v2.15.171 (mockup, 3 Oct 2026 23:30): the scholarship drawer is the record panel only — one row per fact with its source
  if(type==='scholarship'&&data.id)return <div className="m-drawer-body">{row&&row.id===data.id?<SchDeliveryPanel r={row}/>:null}<ScholarshipRecord id={data.id} onError={onError} onChanged={onChanged}/><Layer4Intervention type={type} data={data}/>{ids}</div> // v2.15.243: no Study Australia comparison (Platform Admin, 11 Oct 2026: country-neutral)
  // v2.15.225: every other record uses the same look — status pills, then fact cards; lists sit in the closed "More" fold
  const hidden=k=>k==='id'||k==='stable_key'||k.endsWith('_id')||k.includes('hash')||k.endsWith('_status')||k==='status'
  const facts=scalars.filter(([k,v])=>!hidden(k)&&v!=null&&v!=='')
  const pills=scalars.filter(([k,v])=>(k.endsWith('_status')||k==='status')&&v)
  return <div className="m-drawer-body"><section className="ds-summary" data-generic-summary><PillRow>{pills.map(([k,v])=><StatusChip key={k} value={v} label={`${humanise(k).replace(/ status$/i,'')}: ${humanise(v)}`}/>)}</PillRow><FactCards>{facts.map(([k,v])=><FactCard key={k} id={k} label={humanise(k)} value={formatScalar(k,v)}/>)}</FactCards></section>{['campus','scholarship'].includes(type)&&<Layer4Intervention type={type} data={data}/>}<details className="ds-more"><summary>More detail</summary><div><ObjectSections data={data} exclude={['layer4','layer4_publication']} navigate={navigate}/></div></details>{ids}</div>}
// UI audit Phase 1 (24 Oct 2026): the stable key and record id left the list rows. They stay reachable here, closed, for
// Curators and above (rank 3+) who quote them to support; Operators and Viewers see neither.
// the identifiers are put on the page only when a person opens the block (the panel itself shows no raw identifier)
function Identifiers({data,rank}){const[open,setOpen]=useState(false);if(!(Number(rank)>=3)||!data||(!data.id&&!data.stable_key))return null;return <details className="ds-more" data-identifiers onToggle={e=>setOpen(e.currentTarget.open)}><summary>Identifiers (for support)</summary>{open&&<div className="m-identifiers">{data.stable_key&&<div><small>Stable key</small><code className="m-code">{data.stable_key}</code></div>}{data.id&&<div><small>Record id</small><code className="m-code">{data.id}</code></div>}</div>}</details>}

// v2.15.171 (mockup board 1, 3 Oct 2026 23:30): one card per scholarship — name, who it is for, nationalities, published
// or not, the clean value and the saving a year (an estimate when worked out from the registered CRICOS course cost),
// the closing date and the provider page. Filter by a student's nationality. v2.15.172: published scholarships only.
function CourseScholarships({data,navigate}){
 const items=Array.isArray(data?.items)?data.items:[]
 const[nat,setNat]=useState(''),[open,setOpen]=useState('')
 const codes=[...new Set(items.flatMap(x=>Array.isArray(x.nationalities)?x.nationalities:[]))].sort((a,b)=>{const x=NAT_NAME[a]||a,y=NAT_NAME[b]||b;return x<y?-1:x>y?1:0})
 const pub=x=>x.publication_status==='published'&&(x.lifecycle_status||'active')==='active'
 const natOk=x=>!nat||!(x.nationalities||[]).length||(x.nationalities||[]).includes(nat)
 const eligible=items.filter(x=>natOk(x)&&pub(x)),nPub=items.filter(pub).length
 const{shown,toggle}=useShowAll(eligible,{id:'course-scholarships'}) // s697: first three, then Show all (N) scholarships
 return <section className="m-detail-section cs-panel" data-course-scholarships><h3 title="Only scholarships whose page names this course, or all of the university's courses">Scholarships</h3>
  {items.length>0&&<div className="cs-controls">{codes.length>0&&<label><small>Student nationality</small><select value={nat} onChange={e=>setNat(e.target.value)} aria-label="Student nationality"><option value="">Any nationality</option>{codes.map(c=><option key={c} value={c}>{NAT_NAME[c]||c}</option>)}</select></label>}<span className="cs-count">{fmtNumber(nPub)} scholarship{nPub===1?'':'s'}</span></div>}
  {eligible.length?<div className="cs-cards">{shown.map(x=>{const k=x.mapping_id||x.scholarship_id,c=x.calculation||{},est=c.fee_basis==='estimated_annual_from_registered_total',n=Array.isArray(x.nationalities)?x.nationalities:[],isOpen=open===k
   return <article className="cs-card" key={k} data-cs-card>
    <div className="cs-top"><div className="cs-main"><strong>{x.name}</strong><span className="sch-chips"><StatusChip tone={SCH_AUD_TONE[x.audience]||'neutral'} label={SCH_AUD[x.audience]||'Not stated'}/><StatusChip tone="neutral" label={natShort(n)} title={n.length?n.map(c=>NAT_NAME[c]||c).join(', '):'Any nationality'}/></span></div>
     <div className="cs-value"><b>{x.value_label||'Value not stated'}</b>{c.scholarship_saving_amount!=null&&<small data-cs-saving>Saves about {fmtMoney(Number(c.scholarship_saving_amount),c.currency_code||'AUD')} a year{est?' (estimate from the registered CRICOS course cost)':c.fee_year?` (${c.fee_year} fee)`:''}</small>}</div></div>
    <div className="cs-foot"><span>{x.application_close_date?`Applications close ${fmtDate(x.application_close_date)}`:'No closing date stated'}</span><span className="cs-actions"><button type="button" className="m-secondary compact" aria-expanded={isOpen} onClick={()=>setOpen(isOpen?'':k)}>{isOpen?'Less':'More'}</button>{x.source_url&&<a className="m-secondary compact" href={x.source_url} target="_blank" rel="noreferrer">Provider page <ExternalLink size={11}/></a>}{x.evidence_id&&<EvidenceButton id={x.evidence_id} navigate={navigate}/>}</span></div>
    {isOpen&&<div className="cs-more"><div><small>Who it is for</small><span>{SCH_AUD[x.audience]||'Not stated on the page'}{n.length?` from ${n.map(c=>NAT_NAME[c]||c).join(', ')}`:''}</span></div><div><small>Value</small><span>{x.value_label||'Value not stated'}{c.net_fee_amount!=null?` · fee after the scholarship about ${fmtMoney(Number(c.net_fee_amount),c.currency_code||'AUD')} a year`:''}</span></div><div><small>Linked because</small><span>{humanise(x.mapping_basis||'governed mapping')}</span></div></div>}
   </article>})}{toggle}</div>:<EmptyInline text={nPub?`No scholarship for this course names ${NAT_NAME[nat]||nat} or is open to any nationality.`:courseScholarshipEmpty(data,items)}/>}
 </section>
}

// 29 Oct 2026 (mandate A2): the empty state says why no scholarship shows — linked but none published, waiting for review, or no
// provider scholarship page names this course, its study level or its field — and points to "Check scholarships for this course".
function courseScholarshipEmpty(data,items=[]){
 if(!data)return 'Scholarships for this course could not be read. Open the course again.'
 const linked=items.length,review=Number(data.needs_review_count||0)
 if(linked)return `${linked} scholarship${linked===1?' is':'s are'} linked to this course, but none is published and active (unpublished, withdrawn or closed), so none is shown.`
 if(review)return `No scholarship is linked yet. ${review} possible scholarship${review===1?' waits for review before it can be linked':'s wait for review before they can be linked'}.`
 return "No scholarship page from this provider names this course, its study level or its field, so none is linked. Use 'Check scholarships for this course' to read the provider's scholarship pages again."
}
function CourseSemantics({data,navigate}){const fees=data.fee_summary||{},cricos=fees.cricos_registered||[],provider=fees.provider_current||[];return <><section className="m-detail-section"><h3>Fee semantics</h3><p className="m-help">CRICOS registered total-course values are kept separate from Provider-current published fees. Evidence links open the exact supporting artifact.</p><div className="m-semantic-grid"><div><small>CRICOS registered rows</small><strong>{cricos.length}</strong>{cricos.slice(0,4).map((x,i)=><span key={i}>{humanise(x.fee_type)} · {x.amount==null?'—':fmtMoney(x.amount,x.currency||x.currency_code||'AUD')} · {humanise(x.basis)} {evidenceIdOf(x)&&<EvidenceButton id={evidenceIdOf(x)} navigate={navigate}/>}</span>)}</div><div><small>Provider-current rows</small><strong>{provider.length}</strong>{provider.length?provider.slice(0,4).map((x,i)=><span key={i}>{humanise(x.fee_type)} · {x.amount==null?'—':fmtMoney(x.amount,x.currency||x.currency_code||'AUD')} {evidenceIdOf(x)&&<EvidenceButton id={evidenceIdOf(x)} navigate={navigate}/>}</span>):<span>No Provider-current fee observation.</span>}</div></div></section>{data.state_summary&&<KeyObject title="Publication & Search state" value={data.state_summary} navigate={navigate}/>} {data.entry_summary&&<KeyObject title="Intakes & English" value={data.entry_summary} navigate={navigate}/>} {data.taxonomy_summary&&<KeyObject title="Taxonomy lineage" value={data.taxonomy_summary} navigate={navigate}/>}</>}
function ObjectSections({data,exclude=[],navigate}){return <>{Object.entries(data).filter(([k,v])=>!exclude.includes(k)&&v&&typeof v==='object').map(([k,v])=><KeyObject key={k} title={humanise(k)} value={v} navigate={navigate}/>)}</>}
function KeyObject({title,value,navigate}){const arr=Array.isArray(value)?value:null;return <section className="m-detail-section"><h3>{title}</h3>{arr?<div className="m-record-list">{arr.length?arr.slice(0,25).map((x,i)=><Record key={x?.id||i} value={x} navigate={navigate}/>):<EmptyInline text="No records."/>}</div>:<div className="m-kv-list">{Object.entries(value||{}).slice(0,30).map(([k,v])=><div key={k}><span>{humanise(k)}</span><strong>{typeof v==='object'?summarise(v):formatScalar(k,v)}</strong>{typeof v==='object'&&evidenceIdOf(v)&&<EvidenceButton id={evidenceIdOf(v)} navigate={navigate}/>}</div>)}</div>}</section>}
function Record({value,navigate}){if(value==null)return null;if(typeof value!=='object')return <div className="m-record"><span>{String(value)}</span></div>;const title=value.title||value.name||value.canonical_title||value.source_label||value.evidence_type||value.status||value.code||value.id;return <div className="m-record"><strong>{title||'Record'}</strong><span>{Object.entries(value).filter(([k,v])=>k!=='id'&&v!=null&&typeof v!=='object').slice(0,4).map(([k,v])=>`${humanise(k)}: ${formatScalar(k,v)}`).join(' · ')}</span>{evidenceIdOf(value)&&<EvidenceButton id={evidenceIdOf(value)} navigate={navigate}/>}</div>}
function evidenceIdOf(v){return v?.evidence_id||v?.evidence?.id||v?.source_evidence_id||null}
function EvidenceButton({id,navigate}){return <button className="m-secondary compact" style={{marginLeft:6,padding:'3px 6px',fontSize:8}} onClick={e=>{e.stopPropagation();navigate?.('Evidence',{evidence_id:id})}}><BookOpen size={11}/>Evidence</button>}


function Qilt({onError}){return <InsightWorkspace kind="qilt" onError={onError}/>}function Prisms({onError}){return <InsightWorkspace kind="prisms" onError={onError}/>} 
function InsightWorkspace({kind,onError}){
 const[filters,setFilters]=useState({}),[filterLabels,setFilterLabels]=useState({}),[options,setOptions]=useState({}),[data,setData]=useState(null),[busy,setBusy]=useState(false),[offset,setOffset]=useState(0),[query,setQuery]=useState(''),[sort,setSort]=useState(kind==='qilt'?'provider':'geography'),[direction,setDirection]=useState('asc')
 useEffect(()=>{const p=kind==='qilt'?api.qiltFilterOptions(filters.survey||''):api.prismsFilterOptions();p.then(setOptions).catch(e=>onError(e.message))},[kind,filters.survey])
 const debounced=useDebounce(query,280)
 useEffect(()=>{setBusy(true);const p=kind==='qilt'?api.qiltPage({limit:PAGE_SIZE,offset,query:debounced,survey:filters.survey||'',metric:filters.metric||'',provider:filters.provider||'',status:filters.status||'',year:filters.year||'',sort,direction}):api.prismsPage({limit:PAGE_SIZE,offset,query:debounced,subdivision:filters.subdivision||'',studyArea:filters.studyArea||'',sector:filters.sector||'',remoteness:filters.remoteness||'',suppressed:filters.suppressed===''?null:filters.suppressed==='true',sort,direction});p.then(setData).catch(e=>onError(e.message)).finally(()=>setBusy(false))},[kind,offset,debounced,JSON.stringify(filters),sort,direction])
 useEffect(()=>setOffset(0),[debounced,JSON.stringify(filters),sort,direction])
 const rows=rowsOf(data),total=Number(data?.total??rows.length)
 function patch(k,v,label=''){setFilters(f=>{const n={...f,[k]:v};if(kind==='qilt'&&k==='survey'){n.metric='';n.provider=''}return n});setFilterLabels(l=>{const n={...l,[k]:label||''};if(kind==='qilt'&&k==='survey'){delete n.metric;delete n.provider}return n})}
 function changeSort(k){if(!k)return;if(sort===k)setDirection(d=>d==='asc'?'desc':'asc');else{setSort(k);setDirection('asc')}}
 const sortMap=kind==='qilt'?{provider_name:'provider',survey_code:'survey',survey_name:'survey',metric_code:'metric',metric_name:'metric',metric_value:'value',national_benchmark:'benchmark',response_count:'responses',collection_year_from:'year',collection_year_to:'year'}:{source_geography_name:'geography',subdivision_code:'state',subdivision_name:'state',source_study_area_code:'study_area',source_study_area_name:'study_area',enrolments:'enrolments',commencements:'commencements',period_start:'period',period_end:'period'}
 return <div className="m-page-stack"><section className="m-panel"><div className="m-workspace-head"><div><h2>{kind==='qilt'?'QILT outcomes':'PRISMS student flow'}</h2><p>Figures as published, kept separately from our provider records.</p></div><div className="m-result-count"><strong>{fmtNumber(total)}</strong><span>matching</span></div></div><div className="m-search-row"><label className="m-searchbox"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Search…"/></label></div><div className="m-filter-bar">{kind==='qilt'?<><FilterSelect label="Survey" value={filters.survey||''} onChange={(v,l)=>patch('survey',v,l)} options={normaliseOptions(options.surveys)}/><AsyncPagedFilterSelect kind="qilt_metric" label="Metric" value={filters.metric||''} valueLabel={filterLabels.metric||''} survey={filters.survey||''} onChange={(v,l)=>patch('metric',v,l)}/><AsyncPagedFilterSelect kind="qilt_provider" label="Provider" value={filters.provider||''} valueLabel={filterLabels.provider||''} survey={filters.survey||''} onChange={(v,l)=>patch('provider',v,l)}/><FilterSelect label="Year" value={filters.year||''} onChange={(v,l)=>patch('year',v,l)} options={normaliseOptions(options.years)}/><FilterSelect label="Status" value={filters.status||''} onChange={(v,l)=>patch('status',v,l)} options={normaliseOptions(options.statuses)}/></>:<><FilterSelect label={regionLabel(filters.country)} value={filters.subdivision||''} onChange={(v,l)=>patch('subdivision',v,l)} options={normaliseOptions(options.subdivisions)}/><AsyncPagedFilterSelect kind="prisms_study_area" label="Study area" value={filters.studyArea||''} valueLabel={filterLabels.studyArea||''} onChange={(v,l)=>patch('studyArea',v,l)}/><FilterSelect label="Sector" value={filters.sector||''} onChange={(v,l)=>patch('sector',v,l)} options={normaliseOptions(options.sectors)}/><FilterSelect label="Remoteness" value={filters.remoteness||''} onChange={(v,l)=>patch('remoteness',v,l)} options={normaliseOptions(options.remoteness)}/></>}</div><DynamicTable rows={rows} loading={busy} sort={sort} direction={direction} sortMap={sortMap} onSort={changeSort}/><Pager offset={offset} limit={PAGE_SIZE} total={total} onOffset={setOffset}/></section></div>
}


function OperationalList({operation,title,onError}){const[data,setData]=useState(null),[busy,setBusy]=useState(true),[query,setQuery]=useState('');useEffect(()=>{setBusy(true);adminRead(operation,{limit:200,offset:0,query:query||null}).then(setData).catch(e=>onError(e.message)).finally(()=>setBusy(false))},[operation,query]);const rows=rowsOf(data);return <div className="m-page-stack"><section className="m-panel"><div className="m-workspace-head"><div><h2>{title}</h2><p>Role-checked operational data; sensitive internal schemas remain private.</p></div><div className="m-result-count"><strong>{fmtNumber(data?.total??rows.length)}</strong><span>records</span></div></div><div className="m-search-row"><label className="m-searchbox"><Search size={16}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder={`Search ${title.toLowerCase()}…`}/></label></div><DynamicTable rows={rows} loading={busy}/></section></div>}

// v2.15.301 (Platform Admin, 20 Oct 2026, "Retire the page"): Data model (Attributes) retired; the attribute data stays.

function DynamicTable({rows,loading,sort='',direction='asc',sortMap={},onSort}){const cols=useMemo(()=>dynamicColumns(rows),[rows]);return <div className="m-table-wrap"><table className="m-table dynamic m-fluid-table" style={{width:'100%',minWidth:'max-content'}}><thead><tr>{cols.map((c,i)=>{const sk=sortMap[c]||'';return <th key={c} className={i===0?'sticky-col':''} style={{minWidth:`clamp(96px,12vw,220px)`}}>{sk?<button onClick={()=>onSort?.(sk)}>{humanise(c)}{sort===sk&&(direction==='asc'?<ArrowUp size={12}/>:<ArrowDown size={12}/>)}</button>:<span>{humanise(c)}</span>}</th>})}</tr></thead><tbody>{loading&&rows.length===0?Array.from({length:6}).map((_,i)=><tr key={i}>{Array.from({length:Math.max(cols.length,5)}).map((_,j)=><td key={j}><span className="m-row-skeleton"/></td>)}</tr>):rows.length?rows.map((r,i)=><tr key={r.id??i}>{cols.map((c,j)=><td key={c} className={j===0?'sticky-col':''}>{genericCell(c,r[c])}</td>)}</tr>):<tr><td colSpan={Math.max(cols.length,1)}><EmptyInline text="No records yet."/></td></tr>}</tbody></table></div>}
function dynamicColumns(rows){if(!rows?.length)return['status'];const priority=['name','title','source_label','job_type','domain','status','country_code','provider_name','course_title','evidence_type','priority','created_at','updated_at','captured_at'];const keys=Object.keys(rows[0]).filter(k=>!['payload','result','metadata','content'].includes(k)&&typeof rows[0][k]!=='object');return[...priority.filter(k=>keys.includes(k)),...keys.filter(k=>!priority.includes(k))].slice(0,11)}
function genericCell(k,v){if(v==null||v==='')return'—';if(k.includes('status')||k==='status')return <Status value={v}/>;if(k.endsWith('_at'))return fmtDateTime(v);if(k==='country_code')return <CountryTag code={v}/>;if(k==='id'||k.endsWith('_id'))return <code className="m-code subtle">{String(v).slice(0,8)}…</code>;return String(v)}


function useDebounce(value,delay){const[v,setV]=useState(value);useEffect(()=>{const t=setTimeout(()=>setV(value),delay);return()=>clearTimeout(t)},[value,delay]);return v}
function rowsOf(data){if(Array.isArray(data))return data;return data?.items??data?.rows??data?.data??[]}
function normaliseOptions(list){if(!Array.isArray(list))return[];return list.map(x=>{if(x==null)return null;if(typeof x!=='object')return opt(String(x),humanise(x));const value=x.id??x.code??x.value??x.name??x.label;return opt(String(value),x.name??x.label??humanise(value),x.code&&x.code!==value?x.code:'')}).filter(Boolean)}
function handoffText(what,min,rank){const need=roleName(min);return`${what} opens from ${need} (rank ${min}). You are signed in as ${roleName(rank)} (rank ${rank}). Ask a ${need} to do this for you, or a Platform Admin if you need access.`}
function roleLabel(value){return value==='pim_admin'?'PIM Operator':humanise(value)}
function humanise(v){if(v==null)return'—';return String(v).replace(/[_-]+/g,' ').replace(/\b\w/g,m=>m.toUpperCase())}
function relativeTime(v){const d=new Date(v);if(Number.isNaN(+d))return'unknown';const s=Math.round((Date.now()-d.getTime())/1000),a=Math.abs(s);if(a<60)return'just now';if(a<3600)return`${Math.round(a/60)}m ago`;if(a<86400)return`${Math.round(a/3600)}h ago`;if(a<604800)return`${Math.round(a/86400)}d ago`;return fmtDate(v)}
function formatScalar(k,v){if(v==null||v==='')return'—';if(typeof v==='boolean')return v?'Yes':'No';if(k.endsWith('_at')||k==='valid_from'||k==='valid_to')return fmtDateTime(v);if(typeof v==='number')return fmtNumber(v);return String(v)}
function summarise(v){if(Array.isArray(v))return`${v.length} record${v.length===1?'':'s'}`;return`${Object.keys(v||{}).length} fields`}

installChunkReloadGuard() // s1203: a stale tab after a deploy reloads once instead of breaking
createRoot(document.getElementById('root')).render(<React.StrictMode><App/></React.StrictMode>)
