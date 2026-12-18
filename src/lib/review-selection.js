// CF-247 s2032 UI-ReaderGateMaintenance MAINT-08: the grouped review selection, taken byte for byte from the PC preview (admin docs/platform/globaled-pim/v7.4/evidence/au53-reader-context-20261218/review-selection.mjs).
// MAINT-08 | browser-only preview for Pilot src/ReaderGateMaintenance.jsx.
// Supply d.rows, d.year and members from the same completed load. scope is the
// requested {cohort,provider,field,year,seq}; '' means all providers or fields.
// panel is a separately loaded, immutable server review snapshot echoing that
// scope, with one proposal per visible provider/field. See the test fixture.
// The existing summary alone is never sufficient. Discard late responses in
// both loaders, increment seq on changes and supply fresh 'now' on every click.
// No permission, credentials, RPC, admission or rule changes here. The service
// must independently enforce role, exact selection, scope, lineage, expiry,
// locks, inherited descendants and compare-and-swap under its own transaction.
// CF-247 s2050 (PC-V743-ACCEPT-2352, MAINT-08): one module draft can serve several fields (the intakes module serves intakes and deadline), so its
// review ID appears on each of those field rows. Those rows stay visible and name every field of the draft; a shared or conflicting ID is never
// selectable (the service matches one row per selected ID). A field-filtered view takes the draft's fields from the all-fields review (sharedFields)
// and, without it, selects nothing.
// CF-247 s2053 (PC-V743-ACCEPT-0023): sharedFields maps a review ID to the all-fields review's rows for it (the full rows, read for the same scope).
// A filtered row is selectable only when that entry is present, holds this row's own field and every row in it is this same draft (university,
// module, active and draft versions and digests); a missing, empty or mismatched entry selects nothing.
// CF-247 s2057 (PC-V743-ACCEPT-0024/-0025): a filtered response cannot prove the all-fields response is complete (one holding only each draft's own
// row lets it through), so selection is made only in the unfiltered (all-fields) review; a filtered view stays for inspection, its rows unselectable.
const named = x => typeof x==='string' && !!x.trim()
const scopeKeys = ['cohort','provider','field','year','seq']
const key = r => JSON.stringify([r?.provider_id,r?.field])
function index(rows,getKey) {
  const result=new Map()
  for (const row of rows) {
    const k=getKey(row)
    result.set(k,result.has(k) ? null : row) // duplicate is ambiguous
  }
  return result
}
function group(rows,getKey) {
  const result=new Map()
  for (const row of rows) { const k=getKey(row); if (!result.has(k)) result.set(k,[]); result.get(k).push(row) }
  return result
}
// the same module draft: same university, module, active and draft versions and digests
const sameDraft=(a,b)=>a?.provider_id===b?.provider_id && a?.code===b?.code && a?.module===b?.module &&
  a?.active?.version===b?.active?.version && a?.active?.digest===b?.active?.digest &&
  a?.draft?.version===b?.draft?.version && a?.draft?.digest===b?.draft?.digest

export function reviewSelection({d,members,scope,panel,now,selected=[],busy=false,error=null,sharedFields=null}) {
  const disabled = reason => ({reason,rows:[],dropped:Array.isArray(selected)?selected.length:0,reviewIds:[]})
  if (!Array.isArray(selected) || busy || error || !Array.isArray(d?.rows) || !Array.isArray(members) ||
      !Array.isArray(panel?.rows)) return disabled('review_unavailable')
  if (!Number.isFinite(now) || !named(scope?.cohort) || !Number.isSafeInteger(scope.seq) ||
      !Number.isSafeInteger(scope.year) || d.year!==scope.year ||
      !['provider','field'].every(k=>scope[k]==='' || named(scope[k])) ||
      !scopeKeys.every(k=>scope[k]===panel.scope?.[k]) || !named(panel.snapshot))
    return disabled('stale_scope')
  const member=index(members,r=>r?.provider_id), code=index(members,r=>r?.code)
  const summary=index(d.rows,key), details=index(panel.rows,key), ids=group(panel.rows,r=>r?.id)
  const requested=new Set(selected), reviewIds=[]
  const rows=d.rows.map(r=>{
    const held=reason=>({row:r,reason,token:null,selected:false,diff:null})
    const m=member.get(r?.provider_id), p=details.get(key(r))
    if (!named(r?.provider_id) || !named(r.field) || !named(r.code) ||
        m?.match_state!=='matched' || m.code!==r.code || code.get(r.code)!==m ||
        summary.get(key(r))!==r || (scope.provider && scope.provider!==r.provider_id) ||
        (scope.field && scope.field!==r.field)) return held('unmatched_scope')
    if (!p || !named(p.id) || !(ids.get(p.id)||[]).includes(p) || p.year!==d.year ||
        p.code!==r.code || p.cohort!==scope.cohort) return held('missing_or_ambiguous_review')
    const {active,draft,qualification:q}=p
    if (!Number.isSafeInteger(r.module_active_version) || active?.version!==r.module_active_version ||
        !named(active.digest) || draft?.parent!==active.digest || !named(draft.digest) ||
        draft.digest===active.digest || !named(p.image) || !named(p.dependencies) ||
        !named(p.gate) || !named(draft.author) || !named(draft.reason) ||
        !Array.isArray(draft.diff) || !draft.diff.length || draft.diff.some(part=>
          !named(part?.path) || !Object.hasOwn(part,'before') || !Object.hasOwn(part,'after'))) return held('stale_or_incomplete_diff')
    // A failed or expired draft remains visible but cannot join the selection.
    // CF-247 s2050: every field this module draft serves, in this snapshot and (filtered view) in the all-fields review
    const sameId=ids.get(p.id), conflicting=sameId.some(g=>!sameDraft(g,p))
    const allRows=(sharedFields instanceof Map && Array.isArray(sharedFields.get(p.id))) ? sharedFields.get(p.id) : []
    const fieldsOfDraft=[...new Set([...sameId.map(g=>g.field),...allRows.map(g=>g?.field)].filter(named))].sort()
    const visible={row:r,diff:draft.diff,author:draft.author,changeReason:draft.reason,
      active:active.digest,proposed:draft.digest,image:p.image,fieldsOfDraft}
    const exclude=reason=>({...visible,reason,token:null,selected:false})
    if (conflicting || allRows.some(g=>!sameDraft(g,p))) return exclude('conflicting_review')
    if (p.guard!=='clear' || p.descendants!=='clear' || p.blocked || p.locked || p.paused ||
        p.reviewable!==true) return exclude('excluded')
    if (q?.state!=='passed' || !named(q.id) || !named(q.reviewer) || q.reviewer===draft.author ||
        q.digest!==draft.digest || q.image!==p.image || q.gate!==p.gate ||
        q.dependencies!==p.dependencies || q.review_id!==p.id ||
        !Number.isFinite(q.expires_ms) || q.expires_ms<=now) return exclude('unqualified')
    // CF-247 s2050: a draft serving more than one field is never selected; a filtered view without the all-fields review selects nothing
    if (fieldsOfDraft.length>1) return exclude('shared_draft')
    // CF-247 s2057: select only in the unfiltered review
    if (scope.field) return exclude('filtered_view')
    // Local checkbox identity only. Server review IDs bind the immutable diff.
    const token=JSON.stringify([...scopeKeys.map(k=>scope[k]),panel.snapshot,key(r),r.code,p.id,
      active.version,active.digest,draft.digest,draft.author,draft.reason,draft.diff,q.id,q.reviewer,p.image,p.dependencies,p.gate,q.expires_ms])
    const picked=requested.has(token)
    if (picked) reviewIds.push(p.id)
    return {...visible,reason:null,token,selected:picked}
  })
  return {reason:null,rows,dropped:selected.length-reviewIds.length,reviewIds}
}
