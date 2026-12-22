import './ui-kit.css'
// CF-247 AER review readiness: one header line on Layer 4 › Inbox. The academic entry requirements coverage report that this file also drew on
// Coverage & completeness › Attributes is retired with that tab (UI-CoverageCompletenessSimplification, Platform Admin direction 20 Dec 2026;
// COORD-S1 release 71). The read (public.admin_aer('coverage')) stays: this line and the AER lanes use it.
import React,{useEffect,useState}from'react'
import{fmtNumber}from'./kit.jsx'
import{aer}from'../AerWorkspace'

// Layer 4 recovery mandate (2 Nov 2026 16:33 §9): readiness classes of pending AER items (report classes, not Layer 4 statuses)
export const READINESS=[['review_ready','Review-ready'],['reader_correction_required','Reader correction required'],['evidence_required','Evidence required'],
  ['superseded_invalid','Superseded or invalid'],['awaiting_human_review','Awaiting human review']]

// SS-020 step 4 (Decision 269, 3 Nov 2026): Layer 4 review readiness as one header line on Layer 4 › Inbox.
// The same read (public.admin_aer('coverage'), Curator and above); report classes only, decisions stay in the Inbox. Drawn after the Inbox
// has loaded and silent when the read is refused or fails, so it never holds the Inbox up.
export function ReviewReadinessLine(){
  const[r,setR]=useState(null)
  useEffect(()=>{let live=true;const t=setTimeout(()=>{aer('coverage',{page_size:1}).then(d=>{if(live&&d?.readiness)setR(d.readiness)}).catch(()=>{})},0);return()=>{live=false;clearTimeout(t)}},[])
  if(!r)return null
  return <p className="ui-cc-note ui-aer-readiness" data-aer-readiness>Entry-requirement review readiness: {READINESS.map(([k,l])=>`${l} ${fmtNumber(r[k]||0)}`).join(' · ')}.</p>
}
