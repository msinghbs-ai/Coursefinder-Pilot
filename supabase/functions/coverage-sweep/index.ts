import { scanRows } from "../_shared/cf247-register-zip.ts";
import { readProviderDocument } from "../ondemand-crawl/provider-document.ts";
import { dliRegisterWebsites, nationalRegisterWebsites, regulatorWebsite } from "./website-registers.mjs";
import { challengeMarker, pageIsEnglish } from "../ondemand-crawl/page.ts";
import { websiteCheckProof } from "./website-check.mjs";
import { readRorAffiliation, readWikidataWebsite, searchWikidataNames } from "./website-registers.mjs";
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { feeAiParsed, feeAiRequest, hasFeeAmount, noNul } from "./fees.ts";
import { answerLimit, errorCost, readAnswer, readError, type ReadType } from "./answer.ts"; import { callCost } from "./answer.ts"; import { checkLayer3Proposal, layer3RulesRequest, LAYER3_RULES_PROMPT_VERSION, type Layer3Proposal } from "./layer3-rules.ts";  // CF-247 s1931
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { detRead, detUncovered, AER_DET_VERSION, AER_DET_SCOPED_VERSION } from "./aer-det-reader.ts"; import { elrRead, ELR_DET_VERSION } from "./elr-det-reader.ts"; import { centralRead, ELR_CENTRAL_VERSION } from "./elr-central-reader.ts"; import { bandMentions, ELR_BAND_VERSION } from "./elr-band-reader.ts"; import { fidRead, FID_DET_VERSION } from "./fid-det-reader.ts";  // s840: ELR reader on this line so the worker's line references stay (s851: fid-det-reader added on the same line)
import { clean, currencyFor, domainFitsName, english, fee, h1Of, htmlToText, identity, intakeEvidence, intakes, keepUrl, pageDataItems, robotsAllows, siteNameMatch, staleCalendarUrl, titleOf } from "./extract.ts";
// v0.17.32: same normalising as extract.ts siteNorm (kept here so the shared extract.ts, used by other functions, is unchanged)
import { LINK_ROLLOVER_VERSION, pageAnswer, storedCopyAnswer, strongIdentity, yearCandidates } from "./link-rollover.ts"; import { structRead, structLines, STRUCT_DET_VERSION } from "./struct-det-reader.ts"; // s861: deterministic course structure reader (duration, study load, delivery mode)
const siteNorm = (s: string) => clean(s).normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/&/g, " and ").replace(/[\u2019']/g, "").replace(/[^a-z0-9]+/g, " ").replace(/\bthe\b/g, " ").replace(/\s+/g, " ").trim();
import { ADD_TESTS_PARSER, ADDED_TESTS, calendarStarts, englishPolicy, POLICY_PARSER } from "./policy.ts";
import { CALENDAR_PARSER_DATES, CALENDAR_READER, calendarAiParsed, calendarAiRequest, calendarSafe, calendarSlices } from "./calendar.ts";
import { PAGE_ID_CONTRACT, pageIdChecks, pageIdInput, pageIdRequest } from "./pageid.ts";
import { cascadeFetch, isKeyLimit, KEY_LIMIT_MARK, keyLimitFigures, keyStopped, resetKeyStop, sentModel, setCooling, takeAiTrace, setTraceWriter, flushAiTrace, traceStats } from "./cascade.ts";
import { callRecord, checkProfiles, fcClient, fcFailed, pageHtml, readOutcome, scrapeBody, searchBody, searchCandidates, searchResults, type FcProfiles, type ScrapeProfile } from "./firecrawl.ts";
import { applyAdapter, inspectPage, jsonAt, jsonFind, jsonShape, pageJson, patternValues, viewApplies, withView } from "./adapters.ts";
import { CENTRAL_SEARCH, ENTRY_SEARCH, centralCandidates, entryCandidates, weakKinds } from "./central.ts";
import { ENTRY_PROMPT_VERSION, ENTRY_TABLE_BASIS, NAMED_NOTE, PDF_NOTE, entryCellList, entryCompleteness, entryCountryAliases, entryDropNoMinimum, entryGlobalQualification, entrySubjectRows, entryManifestDetail, entryMatrixParsed, entryMatrixRequest, entryNoAnswerWhy, entryNonCountryShape, entrySlices, entryTables, entryUnscaledColumns, entryQualificationCountries } from "./entry.ts";
import { OPS_DIAGNOSE_CONTRACT, opsDiagnoseAnswer, opsDiagnoseLimit, opsDiagnoseRequest, opsDiagnoseUsable } from "./ops-diagnose.ts";
import { linkSearchGroups, linkSearchShareOn } from "./link-share.ts";
import type { EntryBandLine, EntryCountryRef, EntryLineSet, EntryManifest } from "./entry.ts";
import { ENTRY_CELL_READER, entryCellRead, entryMinimumsUse } from "./entry-cells.ts"; import { entryRulesByProvider } from "./entry-rules.ts";  // gold1-fix item 10: minimum patterns are reader rules; v7.2 close item 5: read for each university
import { scholarshipIntlNegated, scholarshipValueIsMaximum } from "./sch-audience.ts";  // s1382 (S2-Build): negation-aware audience, value ceiling
import { ENTRY_GRID_READER, entryGridHeadingList, entryGridRead } from "./entry-grid.ts";
import { ENTRY_RULED_GRID_READER, ruledGridFromPages } from "./entry-ruled-grid.ts"; import { readerSettings } from "./reader-config.ts";  // s1303
import { ENTRY_HTML_TABLE_READER, entryHtmlTableCompleteness, entryHtmlTableRead } from "./entry-html-table.ts"; import { ENTRY_PDF_COLUMNS_READER, entryPdfColumnsRead } from "./entry-pdf-columns.ts";  // s1029: AER v2 HTML_TABLE proven-structure reader
import { pdfGrids2 } from "./pdf-grid.ts";
import { courseYears, periodByLabel, plainText, readCricosCodes, readFeeScoped } from "./ondemand.ts";  // s1569, s1575, s1588
import { COURSE_ENTRY_PROMPT_VERSION, courseEntryAnswer, courseEntryInput, courseEntryMerge, courseEntryPlan, courseEntryRequest, courseEntrySliceRows, courseEntryUser, entryNonRequirementPatterns } from "./course-entry.ts";
import { NATIVE_COURSE_VERSION, codeLineOf, entryLinkOf } from "./native-course.ts";  // s1501
import { stripHiddenContent } from "./untrusted.ts";  // s1501
import { classifyDroppedQuote, QUOTE_CLASSES } from "./aer-quote-classify.ts";  // s1487
import type { CourseSliceOutcome } from "./course-entry.ts";
import { AER_V2_MODE, AER_V3_CONTRACT, AER_V3_EVAL_MODE, aerV2Answer, aerV2Refs, aerV2Request, aerV2Sha256, aerV2User, aerV2Verify, aerV3Blocks, aerV3Request, aerV3User, aerV3Verify, aerV3QuoteDiag } from "./aer-v2.ts";
import { PDF_METHOD, pdfPages, pdfTables } from "./pdf.ts"; import { entryPdfExport, isPdfCopy } from "./entry-pdf-export.ts"; import { clipRunningFooter, entryBoundedWindow, entryProvenPageRuns, entryTablePageScope } from "./entry-pdf-scope.ts"; import type { EntryRunsDiag } from "./entry-pdf-scope.ts"; import { hasPdfSignature, retryAsPdf } from "./entry-pdf-sniff.ts";
import { missDetail } from "./lean-miss.ts";
import { AER_SECTION_READER, aerHeadingSectionRead, type AerTableMapping } from "./aer-table-map.ts"; import { readPageText } from "./page-text.ts";  // v7.2 PR-A A1
import { AER_CHUNK_CONTRACTS, AER_CHUNK_INPUT, AER_CHUNK_MODE, aerChunkRequest, aerChunkTotals, aerChunkVerifier } from "./aer-chunk-smoke.ts";
import { entryChunkGroups, entryChunkUser, entryChunks } from "./entry-chunks.ts";
import { evidenceLocation, offeringStatements } from "./intake-offering.ts";
import type { PdfResult } from "./pdf.ts";
import { getDocumentProxy, getResolvedPDFJS } from "npm:unpdf@0.12.1";
import { adapterOutput, builderRequest, jsonLeaves, mainJsonScript, proposalAdapter, textBlocks } from "./builder.ts"; import { inductionAnswerLimit, inductionInput, inductionRequest, readInductionAnswer, INDUCTION_PROMPT_VERSION } from "./induction.ts"; import { boostAnswerLimit, boostFlat, boostResultLine, boostSectionChars, boostParallel, boostStudyLoadRequest, readBoostAnswer, studyLoadSections, verifyStudyLoad, boostSentenceInspection, BOOST_INSPECT_MAX_PAGES, BOOST_STUDY_LOAD_PROMPT_ID, BOOST_STUDY_LOAD_PROMPT_VERSION, BOOST_STUDY_LOAD_SYSTEM } from "./boost.ts"; import { BOOST_FIELD_LANES, BOOST_FIELDS_CHECK_VERSION, BOOST_REPLAY_MAX_PAGES, BOOST_REPLAY_QUOTE_CHARS, BOOST_FIELDS_PROMPT_ID, BOOST_FIELDS_PROMPT_VERSION, BOOST_FIELDS_SYSTEM, boostFieldSections, boostFieldsAnswerLimit, boostFieldsParallel, boostFieldsRequest, boostFieldsSectionChars, verifyBoostField, type BoostFieldVerdict } from "./boost-fields.ts";
import { adapterRecords, referenceRecords } from "../_shared/cf247-register-zip.ts";
import { htmlAdapterRecords, nzqaReferenceRecords } from "../_shared/cf247-register-html.ts";
import { prismsReferenceRecords, qiltReferenceRecords, xlsxAdapterRecords } from "../_shared/cf247-register-xlsx.ts";
import { itemsAdapterRecords, itemsText } from "../_shared/cf247-register-items.ts";
import * as caRef from "../_shared/cf247-register-ca-ref.ts";
import { admissionCheck, awardScope, baseHost, keepScholarshipUrl, onSite, mainText, matchScholarshipPage, nameOnPage, normUrl, pageHeadings, providerTokens, scholarshipCriteria, scholarshipFacts, scholarshipListing, listingCandidateHosts } from "./scholarship.ts";
import { imageSize, logoCandidates, sniffMime, svgSafe } from "./logo.ts";
import { eligibilityLinks, eligibilityOutcome, eligibilityProof, linkedPageNote } from "./eligibility.ts";
import { RECOVERY_VARIANT, SCH_EXTRACT_CONTRACT, awardSection, checkScholarshipDetail, directReadUsable, mergeRecoveryParts, quoteSource, scholarshipExtractPartRequest, scholarshipExtractRequest, type BundlePart } from "./sch-extract.ts";
import { awardSections, mapOutcome, nextPage, pagingState, redirectOutcome, sectionCode, sectionHtml, statedTotal } from "./catalogue.ts";
import { COURSE_TEXT_FIELDS, cdescRequest, cdescResults, cdescSpans, cdescUser, cdescValue, courseTextAnswer, courseTextAnswerLimit, courseTextLength, courseTextPage, courseTextRequest, courseTextResults, courseTextUser, COURSE_TEXT_PROMPT_VERSION, CDESC_PROMPT_VERSION } from "./course-text.ts";
import { leanText, leanTextFromMarkdown, observation, sha256Hex } from "./lean-input.ts";
import { preflight as leanPreflight } from "./lean-input.ts";
import { deliveryQuoteFits, titleNamesLevel } from "./field-checks.ts";
import { ADMISSION_GATE, OPENED_COPY_REQUIRED, admit, decisionRow, openCopy, type ArtifactManifest, type Decision, type GateSettings, type Reason } from "./admission-gate.ts";  // v0.97.0: pre-AI admission gate, shadow (Decision 278)
import { BLOCK_INPUT, LEAN_SECTIONS, SECTION_DEFAULTS, blockPlain, holds, longPageWindow, selectSections } from "./lean-sections.ts";
import { ENTRY_QUALIFY, FEE_CANDIDATE_PROMPT, INTAKE_BASELINE_PROMPT, INTAKE_CANDIDATE_PROMPT, LEAN_QUALIFY, entryJudge, feeFound, feeRequest, intakeFound, intakeRequest, quoteHeld } from "./lean-qualify.ts";
import { DESCRIPTION_ANSWER_KEY, DESCRIPTION_PROMPT_VERSION, promptRequest, promptSentences, DESCRIPTION_WORKER_PROTOCOL, aboutLinks, aboutPageCheck, descriptionAnswer, descriptionClaimCheck, descriptionCostQuote, descriptionPageText, descriptionIdentitySeen, descriptionRequest, descriptionSourceIdentity, type IdentityTrace, ownHost, providerDescriptionSentences } from "./description.ts"; import { fenceUntrusted } from "./untrusted.ts";
import { AUDIENCE_DETECTOR_VERSION, audienceSignals } from "./audience.ts";
import { NATIVE_L3_NOTE, NATIVE_L3_VERSION, nativeL3Countries, nativeL3Finish, nativeL3Plan } from "./native-l3.ts";  // s1411
import { INTAKE_VERIFY, foldText, pdfExtraPages, pdfPlainText, quoteOnPage } from "./intake.ts";  // s1321; s1413 page locator
const SCH_VERSION = "scholarship-sweep-v0.7.3"; // v0.7.3 (11 Oct 2026, Platform Admin bugs 11/10-6): a "while places last" condition is not an ended scholarship; an amount the student pays (deposit, bond, fee) is never the award and a "valued at" amount counts; courses listed after "one of the following courses" are read. v0.7.2 (11 Oct 2026): course titles end at bullets (•, ⦁) and at the next capitalised word or sentence. v0.7.1 (11 Oct 2026): courses named after "excluding" are exclusions; course titles keep their bracketed specialisation; numeric dates read in the provider country's day/month order; date proofs start at their label. v0.7.0 (11 Oct 2026): application open and close dates (with rounds), study start, courses the page names, and the sentence behind each level and field. v0.6.3 (11 Oct 2026): academic-result percentages (CWA, WAM, ATAR) are not award values; the value text is a whole sentence. v0.6.2: Firecrawl cap and reserve read from Layer 2 settings; v0.6.1: // v0.6.1: numeric character references in titles decoded; // v0.6.0 (Decision 250): amounts in the provider country's currency; NZ and Canadian domestic wording
// v0.5.4 (2 Oct 2026, Decision 212 check): a listed value ("Residency Australian Citizen, New Zealand Citizen, International
// Student") includes international students.
// v0.5.3: "Overseas students are eligible to apply" includes international students.
// v0.5.2 (2 Oct 2026, second hand-check, 14 domestic-only readings): "... New Zealand citizen or International student" and
// "both domestic (...) and international students" include international students.
// v0.5.1 (2 Oct 2026, first 30 hand-checked): the eligibility section ends at the next part of the page (how to apply,
// related scholarships); "key details" lines only as label + values; international as a stated requirement, not a menu
// link; "not eligible ... if you: are an Australian citizen" read as an exclusion.
// v0.5.0 (2 Oct 2026, Decision 211): eligibility criteria (student type, study stage, full-time, ATAR/GPA/WAM minimum,
// gender, nationality, applying without an application) and award scope (one-off, first year, per year, per year for the
// course, whole course; what it pays for) are read from the eligibility and benefit wording.
// v0.4.6 (step-2 hand-check): amounts in another currency (Swinburne "$5,000 USD") or stated as a maximum ("up to
// A$7,496", "up to AUD$20,000") are not a single AUD value; the eligibility section is a heading-like "Eligibility"
// (not "eligible countries") and when it states no level the page start is used.
// v0.4.5 (step-2 hand-check): an admitted title must be a scholarship's own name - ending with the scholarship word or a
// qualifier; page furniture, student stories, recaps, application forms and generic plural titles are not admitted.
// v0.4.4 (step-2 hand-check): articles, information pages and faculty listings are not single scholarships; links held
// as escaped HTML count as listing links; a re-read of an admitted page checks the admission rules again (a page that
// no longer meets them is withdrawn by the database, never published).
// v0.4.3 (step-1 hand-check): conditions about other scholarships covering full tuition are not the value; "up to N%"
// is a maximum (not applied); "Value $N" is a stated amount; stipend amounts kept; one amount in the scholarship's name
// that the page states is the value; a discovered page must be about a scholarship (UWA research-project page) and a
// web-search match must be a scholarship address or title.
// v0.4.2 (hand-check of the first admitted pages): full tuition is a single value only when no other percentage is
// stated; levels ignore excluded levels ("excluding Master by Research or PhD") and earlier study ("completed an
// undergraduate degree").
// v0.4.1: listing pages counted from the page content only (menus and side panels removed); supporting pages
// (terms and conditions, FAQs, how to apply, recipients, news) are not scholarships.
// v0.4.0 (scholarship discovery): the reader confirms the page names the scholarship (title, og:title, <h1>, or the whole
// name in one of the first <h2>s) before anything is applied - otherwise read_status "name_mismatch"; Firecrawl for
// scholarship work has its own credit cap (purposes sch_map, sch_search, sch_scrape); v0.6.2: the cap and reserve are Layer 2 settings.

// CF-247 complete coverage sweep (Platform Admin direction 29 Sep 2026). Nonce-only. Nothing is written to the
// catalogue: discovery lists a provider's course-like pages, reading keeps each bound course page as evidence and
// records tuition, English and intake candidates for a separately approved admission rule.
//   mode discover: Firecrawl map per provider website (1 credit per call), inside the monthly budget guard.
//   mode read:     direct fetch (robots.txt respected); Firecrawl scrape only when the site refuses or the page is
//                  script-only, inside the budget guard; identity = CRICOS course code on the page or exact title.
const VERSION = "coverage-sweep-v0.5.6"; // extractor version (unchanged by v0.6.0 worker modes)
// v0.21.5: the page bases Firecrawl may read (found by CRICOS code, listed on the university's own site, or entered by a person)
// v0.38.1 (22 Oct 2026, NZ course list pages): a page the AI page match chose from the university's own site addresses (its course list or
// site map) is listed on the university's own site, so it may be read through the scraper when the direct read is blocked (Otago, Lincoln, AUT).
const FC_TRUSTED_BASIS = ["cricos_search", "cricos_code", "cricos_code_on_page", "nzqa_code", "adapter_code", "title_match", "cms_path_public", "manual", "firecrawl_upgrade", "ai_match", "programme_list"]; // v0.45.0: a page bound by its NZ or CA code is as trusted as one bound by a CRICOS code
const WORKER = "coverage-sweep-worker-v1.0.96"; // v1.0.96 (27 Dec 2026, CF-247 s2211, S1-Build; COORD-S1 release 292 §2 and §3): cricos_label_list holds only tokens inside CRICOS label windows (no meta tag or mapping-pattern seed); the on-demand fee binding binds a fee only when every label window holds exactly the course's own code (held:no_cricos_label, held:several_codes_on_page).
// const WORKER = "coverage-sweep-worker-v1.0.95"; // v1.0.95 (22 Dec 2026, CF-247 s2150, S1-Build; COORD-S1 release 126 third addendum): openrouter_balance records the balance from the key's own limit_remaining (GET /api/v1/key); /api/v1/credits only with a management key (it answers a normal key with 403).
// const WORKER = "coverage-sweep-worker-v1.0.94"; // v1.0.94 (3 Dec 2026, CF-247 s1588, S1-Build; consolidated handover 21:10): ondemand.ts D11 (page-stated year for session and month intakes), D13 (fee year from the page), html_scope (international fee block by markup) and period_by_label (the fee label decides the period); the engine fee read honours html_scope and period_by_label.
// const WORKER = "coverage-sweep-worker-v1.0.93"; // v1.0.93 (3 Dec 2026, CF-247 s1581, S1-Build; SS-Pilot finding 17:55): ondemand.ts prepareText (text-prep-v2) is the one text preparation for the edge engine and the reader container: a table row is one line, its cells joined by single spaces; readFields says why nothing was read (fee_status, intake_status) and reads intake patterns by kind (dated, row, named).
// const WORKER = "coverage-sweep-worker-v1.0.92"; // v1.0.92 (3 Dec 2026, CF-247 s1575, S1-Build; Murdoch trial finding): ondemand_engine fetches only bound pages that match the mapping's url_pattern (others are held as url_outside_mapping, no spend), reads every CRICOS code a page gives for itself (mapping pattern, cricos meta tag, a code within ondemand.cricos_window_chars after a CRICOS label) and sends the course's own code, page address and stored copy with each row so svc_ondemand_admit_v1 records the page identity read C28 accepts.
// const WORKER = "coverage-sweep-worker-v1.0.91"; // v1.0.91 (3 Dec 2026, CF-247 s1569, S1-Build; Platform Admin direction 13:15, Stage 4b): new mode ondemand_engine runs one bounded, self-chaining, metered and gated OnDemand engine call for one university: it confirms its dispatch receipt, reads each course's stored capture first ($0) with the university's qualified mapping (ondemand.ts: year-anchored patterns, C32), fetches a page only when no stored copy gives the fee and only after reserving its worst case (svc_spend_reserve_v1; settled once with the credits Firecrawl reports), stores a fetched page before reading it (a refused storage write fails that course, C31), heartbeats the run's fence, admits rows through svc_ondemand_admit_v1 (native GDAM writer, C26-C30) and finishes or chains through svc_ondemand_finish_v1. Other modes unchanged.
// const WORKER = "coverage-sweep-worker-v1.0.89"; // v1.0.89 (3 Dec 2026, CF-247 s1549, S1-Build; overnight build Track W F6): the fee page reader takes a row's year from the row's own note (for example "*2026 fees"), which overrides the page or document heading year. Nothing else changes.
// const WORKER = "coverage-sweep-worker-v1.0.88"; // v1.0.88 (3 Dec 2026, CF-247 s1545, S1-Build; overnight build Track W F2): the fee page reader answers an audience only when the row's own section states it; otherwise not_stated (schema enum international, domestic, not_stated), which the database holds as audience_unproven and never admits. Nothing else changes.
// const WORKER = "coverage-sweep-worker-v1.0.87"; // v1.0.87 (2 Dec 2026, CF-247 s1540, S1-Build; capture-once retrofit R1+R2, Platform Admin decision 1A): new mode audience_stamp reads stored course-page copies and records the detected audience signal (international, domestic, toggle, mixed or none), its markers and the detector version beside its evidence row (pipeline.evidence_audience_signals, through svc_audience_stamp_record_v1). It fetches nothing, asks no model and admits nothing; a signal is never audience proof. Nothing else changes.
// const WORKER = "coverage-sweep-worker-v1.0.86"; // v1.0.86 (2 Dec 2026, CF-247 s1485 and s1487, S2-Build; released by S1-Build at the Platform Admin's request 19:25 AEDT): (1) s1485 (AER Priority 2, PR-A): the course reader labels an all-audience row that names only a domestic school-leaver route (ATAR, VCE, VTAC, selection rank) as domestic and drops a kept cut-off statistic as domestic_route_statistic; the deterministic reader does not read median, lowest or highest offer ranks, cut-offs or adjustment factors as an entry minimum unless the sentence states one; (2) s1487 (PR-B): new read-only mode aer_quote_classify classifies each quote_not_on_page drop of a refused corrected read against the stored copy (on_page_text, ellipsis_in_order, removed_block, near_words, not_on_page); it writes nothing, asks no model and fetches nothing; nothing else changes.
// const WORKER = "coverage-sweep-worker-v1.0.85"; // v1.0.85 (2 Dec 2026, CF-247 s1535, S1-Build; first live probe run 15:00 AEDT): intake_evidence_probe reads a month as a start period only when it is a capitalised name beside an intake word (intake-offering-v1.1: "may" and dates such as "1 January 2027" were read as periods); a refused Firecrawl spend is resource_blocked (tried again later), not a budget block; the reply counts "claimed" so the ledger counts done once; nothing else changes.
// const WORKER = "coverage-sweep-worker-v1.0.84"; // v1.0.84 (2 Dec 2026, CF-247 s1533 and s1534, S1-Build; Platform Admin 2 Dec 2026 14:00 AEDT): (1) new mode intake_evidence_probe (intake-offering.ts intake-offering-v1): for each provider the database leases from the missing-intakes evidence queue (svc_intake_evidence_next_v1, fenced), the stored provider documents are read first ($0) for a provider-wide start pattern with an explicit scope, then, only for a Firecrawl tier 0 or 1 provider within the day's intake_evidence credits, one search of its own site and at most two scrapes (stored as evidence); the result, reason code and spend go to svc_intake_evidence_record_v1, which proposes the rule for the Platform Admin; no AI; (2) fee_ai, provider_description and enrich_ai start no new item after reading.worker_soft_stop_ms (55,000 ms); nothing else changes.
// const WORKER = "coverage-sweep-worker-v1.0.83"; // v1.0.83 (2 Dec 2026, CF-247 s1528, S1-Build; Platform Admin 05:2x "Auto collect use firecrawl and store it. If not present then use monogram"): logo_find reads a home page the direct read could not use (refused, empty, or no usable logo) once through Firecrawl (rendered rawHtml, purpose logo_find, within svc_fc_spend) when the database allows it (logo.firecrawl_fallback); the logo found is checked and stored as before; nothing else changes.
// WORKER = "coverage-sweep-worker-v1.0.82"; // v1.0.82 (1 Dec 2026, CF-247 s1512, S1-Build, Platform Admin 18:50 AEDT): mode burst_read takes a domain (aer, fees, course_descriptions, provider_descriptions, scholarships, intakes) for the gate's domain switch and yield breaker, and keeps the container's positioned pages beside the stored copy (the s1497 content-addressed name) for the domain's own reader; nothing else changes.
// WORKER = "coverage-sweep-worker-v1.0.81"; // v1.0.81 (1 Dec 2026, CF-247 s1503, S1-Build): native_l3_course_read reads a held copy of the linked entry-requirements page first (Charter Tier 1), a direct read only with none
// WORKER = "coverage-sweep-worker-v1.0.80"; // v1.0.80 (1 Dec 2026, CF-247 s1501, S1-Build, Platform Admin 12:06 option b): mode native_l3_course_read, native module native-l3-course-page (a bound course page's linked entry-requirements page read once directly, $0, then by the course-entry reader)
// WORKER = "coverage-sweep-worker-v1.0.79"; // v1.0.79 (1 Dec 2026, CF-247 s1497, S1-Build, Platform Admin 07:29): a PDF entry read reuses the container's pages kept under the stored bytes' SHA-256, so a read deferred for time is not re-parsed. Was:
// const WORKER = "coverage-sweep-worker-v1.0.78"; // v1.0.78 (1 Dec 2026, CF-247 s1494, S1-Build single engineering channel, GDAM P0): an entry PDF that native L3 would read (plan.send, budget on) but that reaches the read with under a minute of the call left goes back to the queue as "time budget" (no try spent) instead of being held unread; the UCOL read of 1 Dec 06:06 was lost this way. Was:
// const WORKER = "coverage-sweep-worker-v1.0.77"; // v1.0.77 (30 Nov 2026, CF-247 s1440/s1441, S2-AER, integrated by S1-Build, PC-20261130-PILOT-PR-CLEANUP): the entry matrix reader drops a row that merges two requirement cells and leaves out a count of passes or grades as a score; the deterministic AER reader never reads a scholarship, bursary, prize or grant sentence as the entry minimum (AER_DET_VERSION unchanged: no re-read is started). // v1.0.76 (30 Nov 2026, CF-247 s1415, S2-Build, integrated by S1-Build, PC-20261130-GDAM-OPERATIONAL-PRIORITY): native L3 sends only gated pages that look like a country entry table (at least reading.native_l3_min_countries distinct countries and reading.native_l3_min_table_lines country-and-grade lines, or a continuation), and records every gated page's count. // v1.0.75 (30 Nov 2026, CF-247 s1414, S2-Build, integrated by S1-Build, PC-20261130-1636-RESUME): a structured intake proof that names a stored copy by sha256 is proved only on exactly that copy (named_copy_not_held when it is not held, stored_copy_hash_differs when the hash differs); the page is never read directly in its place. // v1.0.74 (30 Nov 2026, CF-247 s1411, S2-Build, integrated by S1-Build, PC-20261130-1636-RESUME): native L3 entry PDFs (native-l3.ts): a stored entry PDF held because no deterministic reader proves its tables has its gated entry pages read by the qualified entry_matrices model within reading.native_l3_paid_share of the day cap; only rows printed on their page are kept, recorded held for the native-l3-entry-pdf module to submit to the governed intake. // v1.0.73 (30 Nov 2026, CF-247 s1413, S2-Build, integrated by S1-Build, PC-20261130-1621-ORDERED-OUTCOME): a structured intake proof whose locator names a PDF page beyond pdf_max_pages has that page of the same stored copy read as well (at most structured_intake.pdf_locator_pages_max); the quote must still be printed on the stored copy. // v1.0.72 (30 Nov 2026, CF-247 s1405, S1-Build, PC-20261130-1407-OUTCOME): the central AI record (calendar and English policy pages) strips null characters before the jsonb record; 6 queue items had failed on "unsupported Unicode escape sequence". // v1.0.71 (29 Nov 2026, CF-247 s1382, S2-Build, integrated by S1-Build with the writer, Platform Admin 14:51 AEDT): a scholarship answer whose audience quote names international students only to exclude them ("Not valid for International students") never proves international or both (sch-audience.ts scholarshipIntlNegated), and a proven value quote that prints the amount or percentage as a ceiling ("up to the value of $500") is recorded as checks.value_is_maximum (scholarshipValueIsMaximum; a bare count or duration is never a ceiling); the database writes the maximum and never an unproven audience (migration 20261201182000); nothing else changes. was v1.0.70 // v1.0.70 (29 Nov 2026, CF-247 s1381, S2-Build, integrated by S1-Build, PC-20261129-PARALLEL-RESET and 1359): the entry cell reader splits a ruled table that pdfTables prints one line per row (a row label then every level cell, after an optional section label) into one cell line per level (entry-cells.ts entryCellRowSplit), so TAFE NSW reads without the model; a split grid whose row labels are mostly unknown (more than splitUnknownShare) or give no row still goes to the pinned model; one-cell lines are read exactly as before; nothing else changes. Numbered s1381 at integration (S2-Build branch ca772f5c named it s1380, already used by the lease settle). was v1.0.69 // v1.0.69 (29 Nov 2026, CF-247 s1376, S2-AER with S2-RM-Design, integrated by S1-Build, PC-20261129-0501-DELIVERY and 0557): a stored PDF still held after s1253 and s1372 whose container read returned pages beyond entry.pdf_max_pages is read on the window the same s1372 proof selects over all the returned pages, kept only when it is no larger than the cap and reaches past it (entry-pdf-scope.ts entryBoundedWindow; outcome recorded as pdf_scope.s1376); no page guessed, no cap raised, no extra fetch, parse or spend; a held page touching a run and a held table still select nothing; a programme or fee table (two or more of intake, duration, points, cost, fee, tuition in its header) never seeds a run, and a next page whose tables all carry such a header ends it (s1376 and s1379; Canterbury 29-31 on real geometry); s1378: a two-row header band that splits a merged header cell is one table (pdf.ts grids; TAFE NSW), body rows proven exactly as before; nothing else changes. was v1.0.68 // v1.0.68 (29 Nov 2026, CF-247 s1375, S2-RM-Design for S2-AER, PC-20261129-0203-DELIVERY): when the s1372 page selection does not select, the held run records why (pdf_scope in previous_results: pages proven alone, entry seeds, the held page touching a run, the scoped read's reason, pages left out by entry.pdf_max_pages); diagnostic only, no read decision changes. was v1.0.67 // v1.0.67 (29 Nov 2026, CF-247 s1372, S2-AER, integrated by S1-Build, PC-20261128-2353-INSTITUTIONAL-RECONCILIATION): an untitled prospectus or guide held at a marketing page is read on the pages that prove an entry table alone (entryProvenPageRuns, fail closed). was v1.0.66 // v1.0.66 (28 Nov 2026, CF-247 s1365, S2-Intakes, integrated by S1-Build, PC-20261128-CONTINUOUS-BUILD-EXECUTE): mode provider_facts_read reads only the named provider fact sources (svc_provider_facts_read_ids_v1, the claim rules of read_next), so a page added with admin_provider_central_page (a next-year academic calendar) is read on demand without the provider-facts discovery job; the read, storage, parse and proposal path is shared with mode provider_facts (readFactDocs) and unchanged; each Firecrawl call needs an open on-demand request; nothing else changes. // v1.0.65 (28 Nov 2026, CF-247 s1362, S2-AER, integrated by S1-Build, PC-20261128-CONTINUOUS-BUILD-EXECUTE): a course entry row's audience label must be supported by its own sentence: "international" needs an international, overseas or non-Australian word (not "International Baccalaureate"), "domestic" a domestic route or group; an unsupported label is "all" (course-entry.ts entryAudienceSupported; Murdoch H1287 IB 27 was labelled international); nothing else changes. // v1.0.64 (28 Nov 2026, CF-247 s1354, S1-Build, SS-Programme-Control PC-20261128-1729-DELIVERY-VERIFY): (1) the fee and scholarship readers never put a provider-default currency on evidence in another or an unknown currency: currencyFor gives AUD, NZD or CAD for AU, NZ and CA only, and null otherwise, so fee() reads no amount (currency_unknown); a scholarship lease with no currency reads no amount as a value (it.currency, never "AUD" in its place), and a bare "$" is the home currency only for a dollar currency (a GBP or EUR provider's "$5,000" is foreign); AU, NZ and CA reads are unchanged; (2) a course entry row whose quote is a condition of completing or graduating from the course and names no entry word is dropped as completion_requirement (course-entry.ts entryCompletionRequirement; Murdoch 030196A "450 hours of approved work experience ... in order to complete the requirements of the degree" was a selection task), which does not hold the read as incomplete; prompt course-entry-v1 unchanged; nothing else changes. // v1.0.63 (28 Nov 2026, CF-247 s1343, S1-Build, SS-Programme-Control 28 Nov 2026 08:39, 09:03 and 10:11 AEDT): a stored PDF the entry reader reads is parsed by the qualified Cloudflare reader when the platform's gate allows it (svc_cloudflare_reader_v1 route entry_matrix: the routing switch, one slot, the daily and monthly compute caps, a stored public source copy); the container returns the positioned pages of the same pdf.ts, and the worker keeps the pages up to its own page cap and runs the same table reader and scope retry, so the result is the one the edge read gives; any refusal, failure or hash mismatch reads the PDF here as before; nothing else changes. // v1.0.62 (28 Nov 2026, CF-247 s1333, S2-Build, SS-Programme-Control 28 Nov 2026 07:22 AEDT): the label award splitter (catalogue.ts labelSections) reads a label that names a field of an award ("Scholarship value", "Award amount", "Scholarship eligibility") as part of the award above it, and never takes a table cell as a tier (UQ College's fee tables gave 14 "awards" named by their rows); nothing else changes. // v1.0.61 (27 Nov 2026, CF-247 s1324, S1-Build, SS-Programme-Control 27 Nov 2026 22:36 AEDT Decision 2): mode burst_read sends one stored public university evidence copy, signed (HMAC-SHA256 over method, path, request id, time, slot and body hash), to the isolated Cloudflare reader studysearch-reader-burst after the platform's gate (svc_cloudflare_reader_v1: switch, one slot, daily and monthly compute caps, stored source copy only) and records the container's measures and result summary; Cloudflare receives no Supabase credential and writes nothing; nothing routes work there by itself; nothing else changes. // v1.0.60 (27 Nov 2026, CF-247 s1321, S1-Build, SS-Programme-Control 27 Nov 2026 21:08 AEDT approved exception 1): mode intake_verify proves structured candidates (pipeline.structured_intake_items) on the platform's own stored copies (intake.ts intake-quote-v1: every submitted quote must be printed on the stored copy of the page it names; a page with no stored copy inside the freshness period is read once directly, robots.txt respected, no Firecrawl, no model, $0, and stored as evidence) and the database decides (svc_structured_intake_v1 record); nothing else changes. // v1.0.59 (27 Nov 2026, CF-247 s1304, S2-Build; numbered above s1298 v1.0.58): scholarship_listing first reads the sample listing pages of proposed scholarship reader configurations from their stored copy (svc_reader_qualify_sch_next; no fetch, no model, no write) with the existing listing readers, before and after adding the hosts the page links its awards to (scholarship.ts listingCandidateHosts), and records them (svc_reader_qualify_sch_record); an active configuration adds its qualified hosts to the provider hosts of a listing read (svc_reader_config_sch_v1); nothing else changes. // v1.0.58 (27 Nov 2026, CF-247 s1298, S1-Build, design #1271 Phase B; numbered above s1303 v1.0.57, which reserved v1.0.56 for this change): read-only mode audience_inspect gives the audience and identity signals of stored course pages (audience.ts: international and domestic words, audience toggles, parameters, data attributes and paths, international links, the course code on the page, title, h1 and canonical address); no model, no fetch, no write; nothing else changes. // v1.0.57 (27 Nov 2026, CF-247 s1303, S2-Build, SS-Programme-Control 27 Nov 2026 11:27 AEDT: autonomous PIM reader lifecycle; v1.0.56 is left for S1-Build s1298, Pilot #1722): entry_ai first reads the sample pages of proposed reader configurations the database leases (svc_reader_qualify_next: stored copies, deterministic readers only, no model, no fetch) through the same entry-matrix code and records them with svc_reader_qualify_record (nothing proposed); a leased read that carries an active reader configuration applies its registered reading.entry_* overrides (reader-config.ts readerSettings, closed list) and the country its address names to the page heading, and its result names the configuration; nothing else changes. // was v1.0.55 // v1.0.55 (27 Nov 2026, CF-247 s1296, S2-AER, SS-Programme-Control 27 Nov 2026 11:27 AEDT): a course entry read drops a quote that is not on the page and names a domestic-route or cut-off word (and no international word, no "or equivalent" route) as domestic_route_statistic, which does not hold the read as incomplete (course-entry.ts entryDomesticStatistic). // v1.0.54 (27 Nov 2026, CF-247 s1293, S2-AER, SS-Programme-Control 27 Nov 2026 09:57 AEDT): a course entry row with no score and no grade whose words are a document-submission instruction ("Applicants should submit certified transcripts", "Certified copies of three most recent school reports") and that names no qualification level is a general_note, not a prior_qualification or minimum_grade (course-entry.ts entryDocumentInstruction); nothing else changes. // v1.0.53 (26 Nov 2026, CF-247 s1284, S1-Build): a course entry row that prints a minimum age (14 to 30) with no score word is a general_note with no score, not a minimum_grade (course-entry.ts entryAgeNotScore; Website v2 served "min_score 18" for an age); nothing else changes. // v1.0.52 (26 Nov 2026, CF-247 s1280, S1-Build, SS-Programme-Control 22:27 AEDT): a course entry row the model calls domestic is "all" when its own words accept an equivalent qualification and name no domestic-only route or group (course-entry.ts entryAudience; "Australian Year 12 or an equivalent qualification" is open to every applicant); nothing else changes. // v1.0.51 (26 Nov 2026, CF-247 s1253, S2-AER): the scoped read of a held PDF leaves out the running page footer when the table pages still hold (rules drawn at the same place on every page: a note between a table and the footer fell inside the table grid; Le Cordon Bleu pages 15 and 32), retry only. // v1.0.50 (26 Nov 2026, CF-247 s1253, S2-AER): read-only entry_inspect also takes geometry (the drawn rules and item heights of at most three pages) and scope_check gives the per-page proof of the table pages; nothing else changes. // v1.0.49 (26 Nov 2026, CF-247 s1253, S2-AER, Platform Admin 26 Nov 2026 18:14 AEDT: stored AER evidence inspection and shared PDF reader recovery): read-only entry_inspect takes pages ("15-33"), links (bounded official link targets of a stored page) and scope_check (what the reader makes of the whole PDF and of its table pages); entry_ai reads a PDF the whole-document read holds again on the pages that carry its academic entry tables when the same proven reader proves them (entry-pdf-scope.ts; Le Cordon Bleu Tables A and B), nothing else changes. // v1.0.48 // v1.0.48 (26 Nov 2026, CF-247 s1237, S2-Scholarship-Readers, Platform Admin 26 Nov 2026 15:15 AEDT, Global Autonomous PIM, CA Scholarships): a scholarship award value whose whole quote is a printed amount ("$165.00", "$4,000", "$1,000") is kept when that amount is printed on the evidence on its own (sch-extract.ts amountQuoteSource); the checker dropped every quote shorter than 6 letters and digits, so a correctly read amount never reached the award row (Brock, Niagara, Sheridan, BCIT and others held for no stated award value). A longer quote, an amount not printed, an amount inside a longer number and every other field are checked as before; no prompt, setting, migration or database rule changes, and no page is read again by this change. // was v1.0.47 // v1.0.47 (26 Nov 2026, CF-247 s1195, S1-Build, Platform Admin 25 Nov 2026 18:26 AEDT): the shared page converter is lean-md-v3 (lean-input.ts): an escaped tag a page prints ("&lt;br&gt;") is taken out like a real tag, so Holmesglen's escaped requirements read as words; nothing else changes and no page is read again for the new version. // was v1.0.46 // v1.0.46 (25 Nov 2026, CF-247 s1153, S2-Build, Platform Admin 17:13 AEDT): mode portal_search_embed gives courses and typed topics their meaning vectors for the portal course search (openai/text-embedding-3-small, data collection denied); nothing else changes. // was v1.0.45 // v1.0.45 (25 Nov 2026, CF-247 s1152, S1-Build, Platform Admin 25 Nov 2026 15:40 AEDT): mode lean_sections_eval also records, for a labelled line on the stored page but outside the selection, where it sits (lean-miss.ts missDetail: its lean block, signal, heading and the stored markup around it), kept in pipeline.lean_section_eval_cases.miss_detail. Diagnostic only: no selection, input, prompt, reader or admission changes. // was v1.0.44 // v1.0.44 (25 Nov 2026, CF-247 s1140, S1-Build, P0 AER preprocessing qualification): section selector lean-sections-v6: an entry condition printed as a heading brings its section; you must or will need, minimum ages, weighted average marks, approval of a coordinator, previous completion, creative submissions and portfolios are entry signals. Other fields unchanged. // v1.0.43 (25 Nov 2026, CF-247 s1135, S1-Build, P0 AER preprocessing qualification, Platform Admin 25 Nov 2026 12:01 AEDT): section selector lean-sections-v5: pathway and conditional admission sentences (may also be considered or admitted, will be considered on the basis of, provided you meet, if they have previously completed) are entry requirement signals. Other fields unchanged. // v1.0.42 (25 Nov 2026, CF-247 s1130, S1-Build, P0 AER preprocessing regression, Admin #1063): section selector lean-sections-v4: for entry requirements a sentence stating a condition of entry without the words "entry" or "requirement" (applicants must or will be required to hold, years of work experience, police, working with children or NDIS checks, auditions, AQF level, open to those who) is a signal, and such a selected block makes the selection likely. Other fields unchanged. // v1.0.41 (25 Nov 2026, CF-247 s1125, S1-Build, Platform Admin 08:16 AEDT P0 AER preprocessing, Admin #1063): with reading.course_entry_sections_on the course entry read (entryRead: scheduled, on demand, batch) sends the existing section selector's entry-requirement blocks when they show a likely signal, otherwise the whole text (course-entry.ts courseEntryInput, recorded on the read as value.input); prompt course-entry-v1 and the quote check unchanged. Mode lean_qualify gains the entry field: a labelled page on a named candidate model, baseline whole text and candidate selected text, judged with lean-qualify.ts entryJudge; nothing admitted. No route, cascade, ceiling or qualification change. // v1.0.40 (25 Nov 2026, CF-247 s1110, S1-Build, Admin #1048): an entry-matrix page whose address has no ".pdf" is read as a PDF when the server names a PDF (or no type) or sends text that starts like one, and the file's own "%PDF-" signature (first 1,024 bytes) proves it (entry-pdf-sniff.ts); it is stored whole as application/pdf like any PDF source, and a stored PDF counts toward reading.entry_pdf_per_call whatever its address. No Firecrawl, model, route or setting change. // v1.0.39 (24 Nov 2026, CF-247 s1085, S1-Build, Platform Admin 22:02 and 22:07, AER-FU-11): entry_matrices slices go through the route's qualified cascade (Mistral Small 3.2, Qwen3 30B, GPT-4.1 mini) with the run's deadline, so a timed-out slice goes to the next model instead of the run repeating; the first model of a slice has ENTRY_FIRST_MODEL_TIMEOUT_MS; failed attempts are noted in the AI call log. // v1.0.38 (24 Nov 2026, CF-247 s1037, S2-Scholarship-Readers, Platform Admin 24 Nov 2026 13:09 and 13:12 AEDT): with scholarship.label_sections_on = 1 a listing page whose awards carry no code is split into one item per award by its headings, its bold labels under a group heading, or its tier blocks (catalogue.ts labelSections, keyed S-<slug> like the s1035 heading awards and read as award sections); the s1035 heading split stays the fallback; nothing else changes. // was v1.0.37 (24 Nov 2026, CF-247 s1029, S1-RM-Design / S2-RM-Design AER v2 Batch 1; Standing Authority Charter 23 Nov 2026 item 1): a stored HTML entry table whose markup proves its structure (worded header, a country or qualification first column, a study level named by the column header or the nearest heading) is read cell by cell without the model (entry-html-table.ts through the PDF cell reader's checks, reading.entry_html_table_reader_on); while the entry_matrices route has no qualified model stored HTML pages are leased too, and a page no deterministic reader proves is held as before. // was v1.0.36 v1.0.36 (24 Nov 2026, CF-247 s1017, S1-RM-Design, Platform Admin 05:33 AEDT): a proven ruled PDF course-by-qualification grid is read without the model (entry-ruled-grid.ts, reading.entry_ruled_grid_reader_on); while the entry_matrices route has no qualified model only stored PDFs are leased and a PDF no deterministic reader proves is held. // was v1.0.35 (23 Nov 2026, CF-247 s992, S2-Build, Platform Admin 15:39 and 17:49 AEDT): a scholarship listing page is read directly first (no credit) and the direct copy is used when it gives at least one listing item or award section; otherwise the scraper as before; nothing else changes. // was v1.0.34 // v1.0.34 (20 Nov 2026, CF-247 s851, session S1-Fees-Intakes, Platform Admin 15:11 AEDT): read-only mode fid_det_read gives the international tuition fee, intake months and application closing date a batch of stored course pages state in words (fid-det-reader.ts, no model, no fetch, no write; the database records and gates the readings); nothing else changes. // v1.0.33 (20 Nov 2026, CF-247 s860/s861, session S1-Structure-Outcomes, Platform Admin 15:19 AEDT): read-only mode struct_det_read gives the duration, study load and delivery mode a batch of stored course pages state in words (struct-det-reader.ts, no model, no fetch, no write; the job struct-det-sweep records and promotes); nothing else changes. // v1.0.32 (20 Nov 2026, CF-247 s815, session S1-AER, Platform Admin 10:51 AEDT): read-only mode aer_det_read gives the academic entry qualifications a batch of stored course pages state in words (s834, 20 Nov 2026 15:08: no English test, and the other requirement lines the reader does not read) (aer-det-reader.ts, no model, no fetch, no write; the caller records shadow readings); nothing else changes. // v1.0.31 (19 Nov 2026, CF-247 s788, IQ-00053, session S1-Build, Platform Admin 23:12 AEDT): mode enrich_ai answers a claim the database could not hand out in time (svc_enrich_ai_next refused by a statement time-out, a lock time-out or a serialisation conflict) with a structured 503 {ok:false, status:"busy", retry:true}, not an uncaught 500; nothing was leased, so the next run simply claims again. Other errors and other modes unchanged. // v1.0.30 (19 Nov 2026, CF-247 S751 and S752, session S2-BOOST-AER, Platform Admin 14:25 AEDT): mode aer_chunk_smoke takes answer contract aer-matrix-chunk-answer-v2 beside v1 (one record per row and study level, its own schema name, verifier aerChunkVerifyV2), and the AER v2 chunk verifier folds Windows-1252 punctuation (raw bytes, numeric references, curly quotes and dashes) for comparison only; the shared AER v1 text converter is unchanged. Other modes unchanged. // v1.0.29 (19 Nov 2026, CF-247 S750, session S2-BOOST-AER, Platform Admin 13:05 AEDT): mode aer_chunk_smoke returns each call's own duration (call_ms, against the 90 s API time-out) and, for a row that failed a check, the row as sent with the model's own answer; inspect_only returns the matched table's row chunks with no model call and no spend. Other modes unchanged. // v1.0.28 (19 Nov 2026, CF-247 S747 after smoke run 1): mode aer_chunk_smoke finds the chosen table by its rows (count and first row) on the whole stored page, then on the exported form (title, h1 and the page's tables) the regression suite s745 certifies, and returns the input it used; run 1 refused 7 of 10 tables because table numbers on the whole page differ from the exported copy's. Other modes unchanged. // v1.0.27 (19 Nov 2026, CF-247 S747, session S2-BOOST-AER, Platform Admin 10:48 AEDT): new mode aer_chunk_smoke, the AER v2 matrix reader on the row chunker (entry-chunks.ts, S744 to S746) for the 10-table smoke test: one table of a stored entry-matrix page, rows_per_call rows a call, with a prompt version the caller reads from pipeline.ai_instruction_versions (aer-matrix-chunk-answer-v1, sha-256 checked, one pinned model); answers checked by aer-chunk-smoke.ts (row completeness, quote fidelity, minimum in quote); spend stops at the caller's max_usd (at most US$0.10); nothing admitted, proposed or recorded. Other modes unchanged. // v1.0.26 (19 Nov 2026, S2-BOOST, s723 and s726): Boost multi-field prompt boost-fields-v2 (every announced intake month; application deadlines with their intake, page check boost-fields-check-v3). v1.0.25 v1.0.25 (19 Nov 2026, S1-Courses s662, rebased onto v1.0.24 by S2-BOOST-Courses): the course description prompt is cdesc-source-grounded-v4 (course-text.ts), 1 to 2 sentences of about 180 to 360 characters on the academic focus, core skills and stated career outcomes, never intake dates, campus addresses, fees or duration; quote grounding per sentence unchanged (first built as v1.0.20 in Pilot #1314, v1.0.23 in #1335). // v1.0.24 (19 Nov 2026, S2-BOOST, s721): study load blocks split at their Domestic and International labels (boost.ts splitLabelBlocks; selectors study-load-windows-v6 and study-load-international-v3; v1.0.23 is held by the open Pilot #1314). // v1.0.22 (18 Nov 2026 22:40, S2-Courses s661 after the first live inspection): the international words of the cue name the student (international students, onshore, student visa, visa holders), not a CRICOS code or a course title; a label counts only with its study word within 160 characters. // was v1.0.21 (18 Nov 2026 22:00, S2-Courses s661, Platform Admin directive): the study load reader's international cue needs its words close together and never reads a course closed to international students as a load rule (boost.ts selectors study-load-windows-v5 and study-load-international-v2; prompt boost-study-load-v5 unchanged). v1.0.20 is the course description reader v4 (s662, PR 1314). // was v1.0.19 (18 Nov 2026, CF-247 S1-AER s674, Platform Admin 20:53): mode aer_v3_eval answers its leased run in a background task (EdgeRuntime.waitUntil) and returns 202 at once; one evaluation call may wait 180 s (was 90 s) inside a 360 s task budget (both fixed values: API time-out and the 400 s paid-plan wall clock). Prompt aer-v2-course-v3.1 is data (migration 20261118243000). Other modes unchanged. // was v1.0.18 // v1.0.18 (18 Nov 2026, CF-247 S2 - BOOST, Platform Admin 17:02): (1) read-only mode boost_sentences returns, for stored course pages named by their storage path, the sentences the study load reader takes as a statement for international students and the load each requires; no model call, no write (boost.ts boostSentenceInspection). (2) Boost multi-field page check boost-fields-check-v2 (boost-fields.ts): a description must be prose about the course, a month counts as an intake only where the quote says the course starts then, a fee's currency, year, period and whole amount must be supported. (3) mode boost_fields_replay asks the Boost fields route's one model about stored pages of courses that already hold the field and returns the checked answers beside the held values; it writes nothing. // v1.0.17 (18 Nov 2026, CF-247 S2 - BOOST, Platform Admin 14:29): study load prompt boost-study-load-v5 and selector study-load-windows-v4, a fee note (EFTSL, CSP, a fee calculated on a standard full-time load) is never sent or accepted as the study load (boost.ts FEE_NOTE). // v1.0.16 (18 Nov 2026, CF-247 S2 - BOOST, Platform Admin 07:08 decision 3 and 10:10): mode boost_fields, every Boost gap field of a stored course page in one call, staged in shadow (boost-fields.ts). // v1.0.15 (18 Nov 2026, CF-247 S2-Build, Platform Admin 10:12 "feed stored pages to Boost"): mode page_text turns stored course-page copies into the plain-text pages Boost reads (no Firecrawl, no AI). v1.0.11 (18 Nov 2026, CF-247 S2 - BOOST): mode boost_benchmark, the same study load reading asked of each named candidate model of the route boost_extract_benchmark for the same stored pages (results in pipeline.boost_benchmark_items; nothing staged or admitted); and boost_extract waits for a dispatcher tick to finish instead of skipping its run. v1.0.10 (17 Nov 2026, CF-247 S2 - BOOST, after the first live Boost results): boost.ts no longer sends, and no longer accepts as a quote, a sentence about a visa (28 of the first 29 study loads rested on a visa rule; REQ-52); selector study-load-windows-v2. v1.0.9 (17 Nov 2026, CF-247 S2 - BOOST, Platform Admin 21:18 decision 1 and 22:05): mode boost_extract, the Boost study load reading through the route boost_extract (one pinned model); result rows go to Storage staging-boost/inbound for worker-boost-bulk-ingest, shadow only until a model is qualified. v1.0.8 (17 Nov 2026): induction_map takes the stored OpenRouter credential when the environment has none, as every other model mode does. v1.0.7 (17 Nov 2026, CF-247 Wave 2, Platform Admin 20:30): mode induction_map, the Layer 1 induction field mapping for layer1-ai-induction-mapper, through route layer1_induction_map (one model, recorded by cascadeFetch). Was v1.0.6 // v1.0.6 (16 Nov 2026, CF-247, Platform Admin 16:52, AER long pages): with reading.aer_v2_long_page_sections_on = 1 an AER v3 read (benchmark and shadow) of a page longer than reading.aer_v2_page_chars sends only its entry requirement sections (lean-sections.ts longPageWindow, field entry_requirements) with the page's own block numbers, if they fit; the answer is verified against the whole page; a page is still never cut. Off (0) by default: nothing changes until it is switched on.
// v1.0.31 (s788): database refusals that mean "busy, try again" (statement or lock time-out, serialisation or deadlock conflict)
const BUSY_DB = /canceling statement due to (statement|lock) timeout|could not serialize access|deadlock detected|could not obtain lock/i;
// was v1.0.5 // v1.0.5 (16 Nov 2026, CF-247, Platform Admin 12:36): (1) the course description prompt is cdesc-source-grounded-v3 (no sentence that only introduces the course); (2) the description quality retry on the next model is asked only when the first answer's check fails for a rule in enrich.cdesc_retry_rules (default quote_not_on_page, identity_margin_thin), not for copied, structural, length or opener holds; (3) every AI attempt is written to pipeline.ai_invocations as it completes (cascade.ts flushAiTrace), so a call stopped part-way (HTTP 546) keeps its paid attempts.
// was v1.0.4 // v1.0.4 (15 Nov 2026, CF-247 throughput release, Platform Admin 15 Nov 2026 15:14): (1) the course description prompt is cdesc-source-grounded-v2 (course-text.ts: every sentence backed by the spans it cites; no proper noun, place, campus, organisation, accreditation, ranking, figure or date unless a cited span prints it; no unstated outcomes; a concise paraphrase that does not reuse long runs of a span). The database releases the same version (migration 20261115160000), so held readings an earlier prompt made are read again once by the existing gap queue; (2) an answer of the course_description route's first model that the database's own description check would hold is asked once more of the next model of the route's cascade, and the second answer is kept only when it passes (public.svc_course_description_check_v1). No route, cascade, cap, ceiling, switch or setting changes. // was v1.0.3 // v1.0.3 (15 Nov 2026, CF-247 OpenRouter key limit as an account stop, Platform Admin 15 Nov 2026 12:53): (1) cascade.ts: a 402 or 403 refusal saying "Key limit exceeded" (or error.metadata.limit_source openrouter_key_limit) is an account stop: the attempt is noted with failure kind key_limit (job ai-model-health leaves it out of a model's counts, so a healthy model is not put in cooldown), no other model is asked, and every later AI call of the same worker call is refused without being sent (KeyLimitStop); (2) the items it stopped go back to their queue as waiting with their try given back (public.svc_ai_key_limit_release_v1: course fields, entry matrices, fee reader, central pages, scholarship eligibility, course matching; scholarship pages through their existing retry path), never recorded as failed; (3) the refusal is recorded at once and job openrouter-balance also reads the key's own limit and blocking budget (GET /api/v1/key) every run (public.svc_openrouter_key_record_v1, pipeline.openrouter_key_observations), so security.ai_route_v1 holds AI work while the key has no room (the lower of the daily ceiling and the key's remaining limit decides) and Health warns when the key's limit is below the daily ceiling for its period. Migration 20261115140000. No prompt, model, route, ceiling, switch or setting changes. // was v1.0.2 // v1.0.2 (15 Nov 2026, CF-247 defects found in admitted records, Platform Admin 15 Nov 2026 11:22): (1) fees.ts: a one-off charge (application, audit, confirmation, enrolment, registration, acceptance, commitment or graduation fee, or a deposit) is left out of the fee rows unless its words also name tuition, and the fee prompt says so (one_off_left_out counts them); (2) course fields: a delivery mode is kept only when its quote states it (field-checks.ts deliveryQuoteFits: online needs online or distance words; on_campus is refused when the quote names only online or distance study); (3) a level classified from the title alone is kept only when the title names the same award family (field-checks.ts titleNamesLevel). Scholarship publishing, expiry and the classify job are fixed in migration 20261115120000. No route, model, ceiling, switch or setting changes. // was v1.0.1 // v1.0.1 (15 Nov 2026, CF-247 Layer 4 drain verdicts and side panels, Platform Admin 15 Nov 2026 07:53): scholarship.ts mainText keeps <aside> as lean-md-v2 does (navigation, header and footer are still dropped, and a menu inside a side panel goes with its <nav>), so the course fields reader, the scholarship readers and every other mainText reader see fees and intake dates kept in a side panel (Unitec, UFV). The Layer 4 drain verdict rules are in migration 20261115080000. No request, prompt, model, spend rule, ceiling, route switch or setting changes. // was v1.0.0 // v1.0.0 (15 Nov 2026, CF-247 autonomous pipeline release, Platform Admin 15 Nov 2026 00:23, numbered after #1149 v0.99.0): (1) readers take Firecrawl's own markdown of a stored page (<name>.md.gz, kept since v0.99.0) when setting reading.markdown_input is 1: the course fields reader, the scholarship AI reader and the AER v2 trial reader build their text (and AER v2 its [B#] blocks) from it with lean-input.ts leanTextFromMarkdown (fc-md-v1); a missing, unreadable or almost empty markdown file, and every page while the setting is 0 (as shipped), is converted from the stored HTML as before (lean-md-v2 / mainText). Quotes are checked on the same text the model was given. (2) cascade.ts: a model that job ai-model-health has put in cooldown for a service is asked after the healthy models of that service's cascade (only the order changes; nothing is added or removed; a cascade whose models all cool keeps its order), read once per worker call from public.svc_ai_model_health_v1 and empty unless ai.health_reorder_on is 1 (as shipped, 0); every attempt also notes its time (ms), kept in pipeline.ai_attempt_times. Empty answers, cut answers, answers that are not JSON, errors and time-outs already move a call to the next model (v0.86.0); unchanged. No request, prompt, model choice, spend rule, ceiling, route switch or admission rule changes while the two settings are 0. // was v0.99.0 // v0.99.0 (14 Nov 2026, CF-247 Firecrawl format profiles, numbered after R7 #1145 v0.98.0 and R5 #1143, Platform Admin 14 Nov 2026 19:19): every scrape through fcClient asks Firecrawl for what its format profile says (firecrawl settings scrape_profiles, scrape_profile_lanes, scrape_profile_overrides, scrape_profiles_version; Toolsets and limits › Firecrawl › Format profiles). Formats are only markdown, rawHtml, html, links and screenshot; json, summary, question, highlights, other formats and onlyCleanContent are refused by the server check (security.fc_scrape_profiles_check_v1) and dropped again by the client (applyProfile). A set that is missing or fails checkProfiles is not used and every lane sends its own request as before; AER v1 lanes and adapter capture map to lane_own (Decision 276). On demand (fc_run, a provider description asked on demand, a provider an open on-demand request covers for reads) asks for a fresh page (maxAge 0). An accepted course read, Run now read or provider description keeps the markdown beside the stored HTML (<name>.md.gz) and, only when the profile asks for one, the screenshot as received; the page's evidence row records the files, profile, version, formats, cache state, page status and credits (svc_evidence_formats_attach_v1). Stored HTML is still converted locally by lean-md-v2; no reader, prompt, model, spend rule, ceiling or route changes. Crawl settings are checked only; no lane crawls. // was v0.98.0 // v0.98.0 (14 Nov 2026, CF-247 R7, numbered after #1147 v0.97.0, ingestion validation report §7 recommendations 4 and 8): one Firecrawl client. Every Firecrawl call of every lane (35 inline /v2/scrape, /v2/map, /v2/search and /v1/search call sites, among them readSch, fcMap, the course read fallback, the view render, the entry_ai renders, adapter_capture, fc_probe and fc_run) goes through fcClient in firecrawl.ts: each call is described by callRecord and written to pipeline.firecrawl_calls (svc_fc_call_log) with its lane as use_case and its outcome (readOutcome for a scrape; fc_run still writes its own row after the identity check). A page Firecrawl rendered with its own 4xx/5xx status (data.metadata.statusCode) is never accepted as a read: the client returns no page for it (readOutcome "server_error" for 5xx, "page_error" for other 4xx), so a rendered error page is no longer stored as a course page, view, entry-requirement page, About page, provider-facts document or adapter sample. The page status the lane already passes is now kept in evidence_artifacts.metadata.page_status (migration 20261114193000). Spending (useFc, svc_fc_spend) and every read rule are unchanged; fc_run tries a 5xx page once more like a Firecrawl error. // was v0.97.0 (#1147) // v0.97.0 (14 Nov 2026, numbered after #1146 v0.96.0, CF-247 pre-AI admission gate pre-ai-admission-v1, Decision 278 D3/D4; admin docs/audits/studysearch-pre-ai-admission-gate-design.md): mode scholarship_ai judges each read before it is sent (admission-gate.ts admit) and records the decision (public.svc_pre_ai_admission_record_v1), only while admission.gate_on is 1 (ships 0); a reason stops a read only when its admission.enforce.<reason> is 1 (all ship 0), and a park is never enforced here (no park route yet), so with the shipped settings every read, request, prompt, model, value and admission is unchanged. The input fingerprint covers the stored copy's byte hash, the selected text, the linked eligibility page's hash (or "none") and the request context; a stored copy is opened as bytes and hashed before decoding (openCopy). Also R5 (D4): a paid answer whose record failed keeps its cost (errorCost(e) || spent), the fallback record cannot fail the batch, and every attempt names its queue item in pipeline.ai_invocations (source scholarship_ai_queue), which is written outside the queue tables at the end of the call. Other modes unchanged. // was v0.96.0 // v0.96.0 (14 Nov 2026, numbered after #1144 v0.95.0, CF-247 S1-AER benchmark run): mode aer_v3_eval waits for one answer only for the time the worker call has left (at most 90 s, never past the budget less a 10 s margin to record), skips starting a call with less than 20 s left (the example is leased again), and records a reply whose body was cut by the wait as "timeout: no complete answer within N s" instead of an empty answer. Measured on the benchmark (run 8, Qwen3 30B): a late slow answer ran the call past the platform wall-clock limit and lost every answer of that call. Other modes unchanged. // was v0.95.0 // v0.95.0 (14 Nov 2026, numbered after #1142 v0.94.0, CF-247 Lean AI Input Phase 1b-3: new mode lean_qualify, the fees and intakes qualification of the selected input on stored pages under a US$2.00 ceiling, nothing admitted; lean-sections-v3 entry score lines) // was v0.94.0 // v0.94.0 (14 Nov 2026, CF-247 S1-AER benchmark report, Platform Admin 14 Nov 2026 17:21): mode aer_v3_eval also records, for each record that failed the v3 verifier, where its exact quote and lead-in are found on the page (aer-v2.ts aerV3QuoteDiag: cited block, adjacent blocks, another block, across blocks elsewhere, or not on the page), so a quote that spans blocks is told apart from a quote not on the page. Diagnostic only: no prompt, verifier, check, verdict or score changes. // was v0.93.0 // v0.93.0 (14 Nov 2026, numbered after #1139 v0.92.0, CF-247 S1-AER): the [B#] blocks are converted by lean-md-v2 (lean-input.ts: the page today's reader sends, <aside> and content outside <main> kept; numeric character references decoded; a value-only line kept with the score label beside it, e.g. "70 Guaranteed ATAR or equivalent"; Lean AI Phase 1b Run B: 20 of 51 entry requirement misses), block line format unchanged. Also (14 Nov 2026, CF-247 S1-AER, Platform Admin 14 Nov 2026 option 1): new mode aer_v3_eval answers an opened AER v2 prompt v3 benchmark run of the platform AI evaluation framework (public.svc_aer_v3_eval_next_v1 leases it behind ai_eval.offline_runs_on, ai_eval.aer_v3_runs_on and the spend cap ai_eval.aer_v3_max_usd; answers through public.svc_ai_eval_answer_record_v1; scored by security.ai_eval_score_v1 on frozen gold rows): each frozen stored page as the [B#] blocks of aerV3Blocks (unchanged, never cut), the version's pinned model, provider pins and require_parameters (aerV3Request), the v3 verifier (aerV3Verify), one retry of a call that returned no answer. No job fires it. Other modes unchanged. // was v0.92.0 (#1139) // v0.92.0 (14 Nov 2026, CF-247 Lean AI Input Phase 1b step 2, shadow selection: each observed course-page read also records what the section selector would send, beside what is sent; no request, prompt, model, value or admission change) // was v0.91.0 // v0.91.0 (14 Nov 2026, numbered after #1128 v0.90.0, CF-247 Lean AI Input Phase 1b step 1 recall matcher fix, Platform Admin 14 Nov 2026 13:25): mode lean_sections_eval matches each labelled value against the blocks' words without their "[B<n> @<offset>]" labels (lean-sections.ts blockPlain, selectSections plain), so a quote that runs across adjacent blocks is found; the selected-chars measure stays the labelled text a reader would be sent. Measurement only; no other mode changes. // was v0.90.0 // v0.90.0 (14 Nov 2026, CF-247 merge of #1128 AI models and services with #1136 Lean AI Input Phase 1b step 1; both were numbered v0.89.0): both releases together, nothing else. #1136 adds the offline section selector and makes no AI call; every model call still goes through cascade.ts on its own service route (#1128). No request, prompt, model choice, skip, value, admission, setting or ceiling changes.
// was v0.89.0 (#1136) // v0.89.0 (14 Nov 2026, numbered after #1137 v0.88.0, CF-247 Lean AI Input Phase 1b step 1, Platform Admin 14 Nov 2026 11:37; admin docs/platform/LEAN-AI-INPUT-PHASE1B-SECTION-SELECTION-DESIGN.md): new mode lean_sections_eval, the offline recall check of the section selector (lean-sections.ts lean-sections-v1, selecting a field's sections from the platform's one [B#] block form, aer-v2.ts aerV3Blocks / BLOCK_INPUT lean-blocks-v1, the same blocks the AER v2 reader sees; no block format of its own) on labelled stored pages handed over by public.svc_lean_sections_eval_next_v1, recorded with public.svc_lean_sections_eval_record_v1. Stored copies only: no AI, no Firecrawl, no live fetch, nothing admitted. No other mode changes.
// was v0.89.0 (#1128 merge) // v0.89.0 (14 Nov 2026, CF-247 merge of #1128 AI models and services with #1137 AER v2 prompt v3; both were numbered v0.88.0): mode aer_v2_shadow builds the v3 request over numbered lean-md-v1 blocks (#1137) and sends it through cascade.ts on the entry_requirements_v2_shadow route (#1128); the version's answer contract, routing and params come from the version, the model and its cascade from the route. No request, prompt, model choice, skip, value, admission, setting or ceiling changes.
// was v0.88.0 (#1137) // v0.88.0 (14 Nov 2026, CF-247 AER v2 prompt v3, Platform Admin 14 Nov 2026 item 2): mode aer_v2_shadow reads a prompt version whose answer contract is aer-v2-answer-v3 over the whole stored page as numbered lean-md-v1 blocks (aer-v2.ts aerV3Blocks: "[B<n> @<source_at>]", headings, list items, table rows with their column headers; never cut), with the version's pinned provider routing and require_parameters (aerV3Request), and checks each record with the v3 verifier (aerV3Verify: exact_quote inside its cited block and holding the minimum; lead_in_quote separate, before it, within reading.aer_v3_lead_in_max_blocks and no heading between). Versions with the v1 contract read exactly as before.
// was v0.88.0 (#1128 merge) // v0.88.0 (14 Nov 2026, CF-247 merge of #1128 AI models and services with #1131 Lean AI Input Phase 1): both releases together. Every model call still goes through cascade.ts on its own service route (#1128), and mode enrich_ai still observes every course-page read in shadow (#1131); the observation of a course description names the course_description route model the read is sent to. No request, prompt, model choice, skip, value, admission, setting or ceiling changes.
// was v0.87.0 // v0.87.0 (13 Nov 2026, numbered after #1128 v0.85.0 and v0.86.0, CF-247 Lean AI Input Phase 1, Platform Admin 13 Nov 2026 22:51; admin docs/platform/LEAN-AI-INPUT-PHASE0-BASELINE-2026-11-13.md §4): mode enrich_ai observes every course-page read in shadow (lean-input.ts lean-md-v1): source text length, characters sent, whether and where the text was cut, a high-recall preflight on the text sent and on the whole page, the sent-input SHA-256 and a content/prompt/model/schema fingerprint, recorded through public.svc_ai_input_observe_v1 (reading.input_observe_on). No request, prompt, model, skip, value or admission changes.
// was v0.86.0 // v0.86.0 (13 Nov 2026, CF-247 Platform Admin review 22:10): every model call attempt is kept (service, model, attempt, outcome, failure kind, tokens, cost) and sent to svc_ai_model_answered_v1 at the end of the call; the six single-model calls go through cascade.ts for that record only (one model, the call as it was); no prompt changed.
// was v0.85.0 // v0.85.0 (13 Nov 2026, CF-247 AI spend control, Platform Admin 19:14 "Service based Model with cascading"): no model is named in the worker (AI_MATCH_MODEL and PAGE_ID_MODELS are gone; course-page matching takes its model from public.svc_coverage_ai_match_next); the description, the entry requirements and the other course fields each use their own route (w.routes); calls with a cascade (cascade.ts: course fields, fees, central pages, scholarship re-check, course-page matching, entry requirements v2) try the handed-out models in order and move on only on a technical failure, never on what a model answered, and only while the call's time budget lasts; the model that answered is recorded. Prompts and prompt versions are unchanged.
// was v0.84.0 // v0.84.0 (13 Nov 2026, CF-247 operating model 3.3.2, Platform Admin 12 Nov 2026 21:07 and 13 Nov 15:31): a provider that is not on the Firecrawl target list is not refused when an open on-demand request covers the spend (svc_fc_on_demand_covers_v1, asked once per provider and purpose a call); the database rule (svc_fc_spend) then decides and records the use against the request. // was v0.83.0 (13 Nov 2026, CF-247 F-SCH long-page recovery, Platform Admin S2-Scholarship directive 13 Nov 2026 §2): a scholarship_ai item marked recovery sectioned-v1 (queued by security.scholarship_detail_recovery_queue_v1 for active scholarships whose whole-page version 3 reading was cut or unanswered) reads the award's own section of the stored page (sch-extract.ts awardSection, reading.sch_recovery_section_chars) and at most reading.sch_recovery_linked_chars of its linked terms page, in two smaller strict-schema calls (part A identity, eligibility, availability and the version 2 keys; part B benefits, payment, application, duration, summary) merged into the one version 3 answer and checked exactly as before; the section offsets and hashes are kept in the answer bundle and both calls' cost on the extraction. Other items read as before. // was v0.82.0 // v0.82.0 (12 Nov 2026, CF-247 Website API v3 build brief WP-2.1, O14; Platform Admin 12 Nov 2026 22:37): the English policy parser (policy.ts provider-policy-v0.3.1) reads OET (numeric score only, 200 to 500 in steps of 10; a letter grade is never turned into a number) and CELPIP (level 4 to 12); the add-tests job reads each approved policy's stored page once more for them (no Firecrawl, no AI). Nothing else changed. // v0.81.0 (12 Nov 2026, CF-247 F-INT, Platform Admin 12 Nov 2026 20:57 "fix calendar readers"): calendar reader calendar-v2.4 (calendar.ts sectionMonth). A month-grid calendar (the Griffith 2027 Academic Calendar PDF) prints the month once as a heading and each row as "1 Commencement of Trimester 1"; such a start takes its month from the month-only heading above its row only when the reader reported that month, the row begins with the day, the quote is on the page once and no other month heading lies between. The reader version change re-reads stored calendars through the existing calendar-reread (no Firecrawl); every reading still goes through the calendar qualifier and approval. No setting, migration or database rule changes. // was v0.80.1 // v0.80.1 (12 Nov 2026, CF-247 AER source recovery): the refused-PDF Firecrawl fetch spends from the reads share (purpose fc_read, one page read) instead of the central discovery share, which the discovery campaign uses up each day (Macquarie refused as credits_refused / share on 12 Nov). // was v0.80.0 // v0.80.0 (12 Nov 2026, CF-247 AER source recovery, Platform Admin 20:23): a PDF the provider's server refuses is fetched once through Firecrawl (reading.entry_pdf_firecrawl_on) and its text stored as evidence and read as text (Macquarie). // was v0.79.0 // v0.79.0 (13 Nov 2026, CF-247 Decision 276 AER v2 step 1, Platform Admin 12 Nov 2026 17:20; admin docs/platform/AER-DESIGN-V2-PROPOSAL.md v0.3 §3.3, §3.4, §3.9, §9): new mode aer_v2_shadow reads stored official course pages (the evidence copy bound in pipeline.coverage_course_pages; no Firecrawl, no live fetch) with the versioned trial prompt the database hands over (pipeline.aer_prompt_versions, aer-v2-course-v1, its sha-256 checked before any call, one pinned model per version) and checks every record with the deterministic verifier (aer-v2.ts: each quote on the stored page in the canonical flat form, the minimum printed in its own quote and a number only when printed in it, the applicant country an ISO code of ref.countries, a qualification code in ref.aer_qualifications); results go to public.svc_aer_v2_shadow_record only (shadow: nothing admitted, no catalogue table, no Layer 4 item). The stored-copy loader of enrich_ai is shared (readEvidenceCopy), unchanged. Nothing else changes. // was v0.78.0 // v0.78.0 (12 Nov 2026, CF-247 F-SCH.01 post-activation review): mode scholarship_eligibility accepts an international proof only when, after course titles with "(International)" are taken out, the sentence also carries an eligibility cue, is not programme-wide wording, not a search control, and (when it is about paying or entering) names eligibility (eligibility.ts eligibilityProof); the first live run acted on a course title, a site banner, fee instructions and a menu tag. Mode scholarship_ai gives a version 3 call 90 s (SCH_V3_TIMEOUT_MS; 16 of 52 v0.77.1 reads were cut by the 60 s abort mid-answer) and starts such a call only in the first 20 s of the worker call. Nothing else changes. // was v0.77.1 // v0.77.1 (12 Nov 2026, F-SCH redesign R1 first cohort): the version 3 extraction asks OpenRouter for the pinned model's fastest provider (provider sort throughput; the model is unchanged): 125 of the first 231 version 3 reads on the default provider stopped at about 60 s with no answer. Nothing else changes. // was v0.77.0 // v0.77.0 (12 Nov 2026, CF-247 F-SCH production redesign, Platform Admin directive 12 Nov 2026 16:12): (1) scholarship pages are read directly first (robots.txt respected, no credit) and through Firecrawl only when the direct copy is refused, blocked or not usable evidence (sch-extract.ts directReadUsable); a rendered listing catalogue keeps the scraper first; (2) mode scholarship_ai reads prompt version 3 items with the one versioned extraction contract sch-extract-v3 over one evidence bundle (the page and its linked eligibility or terms page on the same site, read directly): the version 2 keys are unchanged at the top level and the new `detail` fields are each checked against the bundle (checkScholarshipDetail) before the database may fill an empty canonical field. Version 2 items read as before. // was v0.76.0 // v0.76.0 (12 Nov 2026, CF-247 F-SCH.01 shadow review): mode scholarship_eligibility accepts an international proof only when "international" describes who may apply (eligibility.ts eligibilityProof: international students or applicants, the (international) tag, domestic and international, overseas students, student visa, non-residents); 2 of 5 proofs in the first 200 shadow reads were course names ("Master of International Business"). Nothing else changes. // was v0.75.0 // v0.75.0 (12 Nov 2026, CF-247 F-SCH.01 scholarship eligibility reader): new mode scholarship_eligibility reads a scholarship page refused only for "international not stated" again with the re-check question (stored copy first) and, when the page is silent, at most sch_elig.links_max pages it links to for its eligibility or conditions on the same site (eligibility.ts); each sentence must be on the page it came from and name international or domestic students; answers go to public.svc_scholarship_eligibility_record and the database acts on them (shadow until sch_elig.apply_on). Nothing else changes. // was v0.74.1 // v0.74.1 (12 Nov 2026, CF-247 F-AER.08 production verification): a call reads at most reading.entry_pdf_per_call stored PDFs (UNSW's grid read was stopped by the call's CPU limit after Sydney and UQ in the same call); a further PDF returns to the queue without spending a try. // was v0.74.0 // v0.74.0 (12 Nov 2026, CF-247 F-AER.10 reusable reader fixes, Platform Admin mandate 12 Nov 2026 09:23): a heading + cell quote is proven by its parts, in order and close together (reading.entry_quote_parts_on, reading.entry_quote_window_chars); a band given with its rank label keeps the printed number (reading.entry_band_label_words); a row with no country whose qualification is a country's own framework is that country's row (reading.entry_qualification_countries, AQF=AU) (entry.ts). // was v0.73.0 // v0.73.0 (12 Nov 2026, CF-247 F-AER.08, Platform Admin 11 Nov 2026 decisions 1 and 2): with reading.entry_grid_reader_on, a stored PDF whose tables have no drawn rules but print an aligned course-by-qualification grid (UNSW, Sydney, UQ) is proven by alignment (pdf-grid.ts, fail closed: each value in exactly one column) and read cell by cell without the model (entry-grid.ts): each column heading is a country, an education board, an international qualification, a course fact or unknown (governed list reading.entry_grid_headings); each cell gives one row for its course with the minimum as printed and the CRICOS code of the course's row; the rows go through entryMatrixParsed unchanged and the database links each course (catalogue.entry_course_links). // was v0.72.1 // v0.72.1 (12 Nov 2026, CF-247 F-CDESC first-cycle check of #1047): a page claim backs every sentence sharing enough of its meaningful words (settings enrich.course_description_claim_reach_*), an unreached sentence takes its closest page claim, quotes are page text only (course-text.ts cdescValue). // was v0.72.0 // v0.72.0 (12 Nov 2026, CF-247 F-CDESC, Platform Admin 11 Nov 2026, Admin PR #430 COURSE-DESCRIPTION-PRODUCTION-DESIGN.md): the course description is written by its own call with the pinned prompt cdesc-source-grounded-v1 over the stored page's numbered source spans, each claim citing its spans (course-text.ts cdesc*); the deadline keeps course-text-v2 in its own call; the D4 length re-ask is retired. // was v0.71.0 // v0.71.0 (11 Nov 2026, CF-247 F-AER.07 PDF cell reader, Platform Admin 11 Nov 2026 16:20 and the qualification-first decision item 5): with reading.entry_cell_reader_on, a stored PDF entry table that pdfTables gives one line per cell (row label by study-level columns) is read cell by cell without the model (entry-cells.ts): the row label is a country, an education board naming one country (Indian School Certificate -> IN) or an international qualification (IB, GAC); each cell gives one row per board that prints its own minimum, with the minimum, its scale and the qualification as printed, and the cell words up to that minimum as the quote. The rows go through entryMatrixParsed unchanged (quote, grade, value, scale, qualification-first) and are recorded as before; a page of any other shape goes to the model as before. // was v0.70.0 // v0.70.0 (12 Nov 2026, CF-247 F-AER.03 qualification-first, Platform Admin decision 11 Nov 2026 item 2): the entry matrix reader keeps a row that names no ISO country of education when its qualification is a recognised international one (public.svc_aer_qualifications_v1: IB, European Baccalaureate, A Levels, Cambridge International, Pearson Edexcel, GAC, AP, NCUK and the others), with its qualification code and applicability (global only when the country heading is an every-country word, reading.entry_global_scope_tokens, or the quote prints "all countries", "any country", "worldwide" or "regardless of country"; otherwise unresolved). Such a row passes every check a country row passes (quote on the page, grade and value in the quote, scale, band) and is sent as qualification_rows; the database records it beside the matrix for the person's decision (svc_entry_matrix_record). Other rows with no country are dropped as before (unknown_country, or unknown_qualification for an every-country heading with an unrecognised qualification). Nothing else changed. // was v0.69.1 // v0.69.1 (11 Nov 2026, CF-247 F-PDESC): a prompt passage is checked against the page in one canonical form (description.ts passageCanonical: tag spacing before punctuation, quote and dash shapes, NFKC); letters, digits and numbers stay exact. // was v0.69.0 // v0.69.0 (11 Nov 2026, CF-247 F-PDESC, migration 20261112011000, release 20261112010000; first deployed with it): provider descriptions use the prompt the lease hands over (w.prompt, kept in pipeline.provider_description_prompts and edited on Models & services › AI & OpenRouter), stamp its version on each read, accept several page passages per sentence, and spend an on-demand read's Firecrawl as purpose provider_description_on_demand (Fill description). Without w.prompt the built-in prompt v2 is used as before.
// was v0.68.0 // v0.68.0 (11 Nov 2026, CF-247 F-INT, RMIT Rule B switch-on): an adapter's intakes reading keeps the page's own words around the months (adapters.ts patternValues words, patternWordsTail: the end of the whole match, up to 180 characters), e.g. "adapter pattern: ... Next intake: February, July", where it kept only "adapter pattern: February". The intake planner's offering check needs the intake statement and held 445 RMIT rows for the missing wording. The months read are unchanged; the extractor version is unchanged; the existing adapter_apply re-reads the stored pages (no Firecrawl). No setting, no AI. // was v0.67.0 // v0.67.0 (11 Nov 2026, CF-247 F-INT, measured after 20261111110000): the calendar re-read took 60 documents, not the 100 set in batch.calendar_reread, because the worker capped the call at a fixed 60 (G2: the run size is the setting). The cap is now 100, the setting's maximum, as a guard against a malformed call only. No other change. // was v0.66.0 // v0.66.0 (11 Nov 2026, CF-247 F-INT, Decisions 270 and 270a, first live result): calendar reader calendar-v2.3. A teaching start resolved by its table column stands for its whole row, so the other year columns of that row become starts too (same quote, same column rule, printed weekday must agree); under v2.2 the model reported only the 2026 column of Monash summary-dates, leaving no 2027 start. The reader version change re-reads stored copies through the existing calendar-reread (no Firecrawl). No setting, migration or database rule changes. // was v0.65.0 // v0.65.0 (11 Nov 2026, CF-247 F-INT, Decisions 270 and 270a): calendar reader calendar-v2.2 (calendar.ts). A start printed without a year may take it from its table column (the row above whose cell over the date's column is one year), from a range heading over unlabelled columns only with weekday and academic-period evidence, or from the address when no section gives one and nothing on the page names another year; a weekday printed against the date must agree; a year printed in a row of several years must be in the date's own cell. The central_ai calendar read passes the document address to the reader. The reader version change makes the existing hourly calendar-reread (svc_calendar_reread_next_v2, p_reader) read the stored copies again with no Firecrawl; every reading still goes through the calendar qualifier and approval. No setting, migration or database rule changes. // was v0.64.0 // v0.64.0 (11 Nov 2026, CF-247 F-AER.01, Platform Admin 11 Nov 2026 05:42 "find the issue with AER ... missing providers ... build readers where required"): mode central_find runs one targeted entry-requirements search of a provider's own website (Firecrawl map with search ENTRY_SEARCH, purpose central_entry_search) for a provider AER source discovery asked about (public.svc_aer_entry_search_wanted), when the whole-site map is refused or found no entry page scoring 4 or more, and records it with public.svc_central_entry_record (only the entry suggestions are replaced). The database decides each spend (svc_fc_spend: own interval aer.source_discover_recheck_days, central share, month limit). central.ts: a top-level entry or admission requirements page of a small provider scores 4.5 (it scored 2.3 and was never suggested). Nothing else changed: weakKinds, the whole-site map, every other mode. // was v0.63.0 // v0.63.0 (10 Nov 2026, CF-247 F-PDESC, Platform Admin follow-up 10 Nov 2026): (1) a catalogue name that is a LIST now derives a later entity as a label when it is the full name of a bare short first entity ("Holmesglen, Holmesglen Institute"), with every safeguard of the first-entity label; (2) a failed identity proof also records, in checks.identity.seen.proof, the labels and aliases it used, the headings it read, the cause of the strict refusal and where the registry proof refused (diagnostics only, no result depends on it); The reader behaviour stamp is now provider-description-source-guard-v5 so earlier identity holds are re-tested once on their stored page. Nothing else changed. // was v0.62.0 // v0.62.0 (10 Nov 2026, CF-247 F-PDESC, Platform Admin order 10 Nov 2026 12:07, observability only): when the provider-description identity proof FAILS, the worker also records what the proof was given, in checks.identity.seen (description.ts descriptionIdentitySeen: the first <title>, up to three <h1>, og:site_name, the size of the raw HTML and of the visible text, and whether the page is a script shell with almost no visible text). 199 reads are held provider_name_not_proved (the official /about pages of Swinburne, Collarts, Alphacrucis, Ara, Whitecliffe and Auckland Institute of Studies among them) and the database could not say why. Which pages pass or fail is NOT changed: the strict proof, the registry proof, the sub-unit rule, the own-host rule and every rule after them are the earlier text; no AI, no Firecrawl, no setting. // was v0.61.0 // v0.61.0 (10 Nov 2026, CF-247 F-PDESC delivery, Platform Admin operating model v1.5): the provider reader no longer loses a whole invocation when one record call fails. It posted every result of the invocation to svc_provider_description_record in ONE call at the end; that call failed twice with "canceling statement due to statement timeout" (the API role allows 8 s; 2026-11-09 23:06 and 2026-11-10 01:16 UTC), and a failed call rolls back the ai_calls, the cost (so no ledger row) and the settle of the reservation of every item, which left 73 reservations that nothing settled. Now each item is posted in its own call (its settle is its own transaction), a failed item is tried once more, and an item that still fails is named in the answer (record_errors, HTTP 500) after the others were recorded. A reservation that is still left is settled by the database (migration 20261110140000, security.provider_description_settle_abandoned_v1, called by the fire). Not changed: the lease, the reservation, the AI call, the prompt, the identity proof, the quote proof, the reader behaviour stamp (provider-description-source-guard-v4), the database rules. No setting, no new AI or Firecrawl call. // was v0.60.0 // v0.60.0 (10 Nov 2026, CF-247 F-PDESC delivery, Platform Admin operating model v1.5: one basic-to-enriched provider admission): of 94 AI provider reads 2 were admitted. The model copied its quote into the sentence (verbatim_passage 51) or added a point the quote does not state (unsupported_* 17), and one such sentence held a whole proposal whose other sentences were supported (the University of Sydney read c8dcd88c: five sentences, every quote on the page, held for one sentence at support 0.44). (1) description.ts DESCRIPTION_SYSTEM: one short paraphrase per quote, in the quote's own key words, nothing added, the shortest exact quote, and the copy limit (setting pdesc.verbatim_span_max_chars, sent by the lease) stated to the model by copyNote. (2) The worker no longer holds the whole answer for a copied sentence: every sentence goes to the database, whose validator (migration 20261110110000, drop_failing) leaves out a sentence that fails any sentence rule and keeps the sentences that pass every one; the dropped sentences and why are kept in checks.dropped. Not changed: the identity proof, the quote-on-page proof, the machine word policy, the manual locks, rejection memory, the AI reservation and ceilings, the database rules themselves. The reader behaviour stamp is provider-description-source-guard-v4 so that held reads are offered again once. v0.59.15 (10 Nov 2026, CF-247 F-PDESC, Platform Admin directive 9-10 Nov 2026, University of Sydney and UTS held by provider-description-source-guard-v2): the provider-description identity proof reads a heading as the page shows it and no longer takes a bare institution word in a sentence for another institution's name. (1) description.ts decodeHeadingEntities: numeric and common named HTML entities in the title, h1 and og/application-name content are decoded before the proof (UTS "About UTS &#x2013; University of Technology Sydney" left the stray word "x2013" and was refused as naming something else). (2) description.ts namesAnotherInstitution: an h1 or title segment names another institution only when an institution word (university, college, polytechnic, institute) follows a capitalised non-plain word ("Western Sydney University") or is followed by "of" and a capitalised word ("University of Melbourne"); a sentence such as "...equal opportunities when it comes to education and employment in our university." (The University of Sydney's About page) names nobody. Segments with no case to read keep the old rule, and the sub-unit words (campus, faculty, school) are refused as before. Not changed: the own-host rule, the catalogue-name or registry-abbreviation match with no extra words, the strict proof, the About-page rule, the manual locks, the database validation, the claim checks. The reader behaviour stamp is provider-description-source-guard-v3, so the identity holds of the earlier readers are offered once more on their stored page by the existing re-offer (20261109185000). No migration, no setting, no AI or Firecrawl in the change itself. // was v0.59.14 // v0.59.14 (9 Nov 2026, CF-247 F-PDESC, Platform Admin Directive 3): a provider-description quote the model joined from separate passages with an ellipsis is proven fragment by fragment (description.ts providerDescriptionSentences: each fragment on the page by the whole-quote rule, at least pdesc.min_quote_chars each, in the page's order, at least two), only when the switch reading.provider_quote_fragments_on is on (ships off, no migration in this change); a quote whole on the page is proven as before and a failed fragment is quote_not_on_page as before. The identity proof, the claim checks, the manual locks and the database validation are unchanged. No AI, no Firecrawl. // was v0.59.13 // v0.59.13 (9 Nov 2026, CF-247 F-PDESC, Platform Admin Directive 3 Blocker B): the provider-description identity proof also accepts registry-proved evidence (description.ts descriptionSourceIdentity with the lease's own verified hosts, descriptionIdentityAliases): the page is on the provider's own verified host and the title, an h1, og:site_name or og:title is exactly the catalogue name or a registry abbreviation of it, and no heading names another institution, an offshore branch, a college, faculty, school or campus. The strict proof runs first and is unchanged; the About-page rule, the sub-unit rule, the manual locks and the database validation are unchanged. No AI, no Firecrawl, no setting, no migration. // was v0.59.12 // v0.59.12 (9 Nov 2026, CF-247 F-PDESC, Platform Admin data population mandate 9 Nov 2026 section 2): the provider-description identity proof also accepts the catalogue name without an abbreviation-only parenthetical and the first entity of a ; or , list (description.ts descriptionIdentityLabels), so names such as "University of Technology Sydney (UTS)" can be proved on the university's own page; every other identity check is unchanged (the label must be the whole title or h1, a different institution or a sub-unit heading is still refused). No AI, no Firecrawl, no setting. // was v0.59.11 // v0.59.11 (8 Nov 2026, CF-247 AER reader quality, Platform Admin directive 8 Nov 2026): a course quote the model joined from separate passages with an ellipsis is proven fragment by fragment (each on the page, in order; switch reading.course_quote_fragments_on, ships off), its stored length is the setting enrich.course_entry_quote_chars and a quote kept short of what the model gave is recorded on the row and counted in the read's coverage (quotes_cut), a requirement read twice is one row (as the database counts it), the entry matrix reader resolves governed country aliases (reading.entry_country_aliases, switch reading.entry_country_aliases_on, ships off) and can keep a row whose grade is printed when only its number has no printed basis (reading.entry_value_null_on, ships off). Every other check unchanged; no AI, no Firecrawl. // was v0.59.10 // v0.59.10 (6 Nov 2026, CF-247 English requirements, Platform Admin 6 Nov 09:44 §3 D5): mode provider_facts_add_tests also reads stored English pages again with the current policy parser (provider-policy-v0.3.0: faculty and course-group tables returned as group rules) for the documents svc_provider_policy_reparse_next lists, no Firecrawl and no AI, sized by reparse_limit (batch.policy_reparse); the add-tests reading stays keyed on provider-policy-v0.2.5 (ADD_TESTS_PARSER) because its rules did not change.
// Previous feature worker v0.59.9: approved one-reask course descriptions retained in this combined English worker.
// was v0.59.8 // v0.59.8 (5 Nov 2026, CF-247 final intake recovery, migration 20261105040000): calendar reader calendar-v2.1 (the year of a start from its own section: heading, title or year tabs; a wrong-section year rejected); mode calendar_reread reads again what an earlier reader read (svc_calendar_reread_next_v2 / _record_v2 with the reader version) and hands stale editions to the existing reads within the credit budget (svc_calendar_refresh_v1).
// was v0.59.7 // v0.59.7 (5 Nov 2026, CF-247 intake recovery, migration 20261105020000): academic calendars read by calendar-v2 (dated starts with meaning, deadlines with who they apply to, scope, slices, notes from earlier findings; calendar.ts) and mode calendar_reread (stored calendars again: the dated parser first, the AI queue only when the parser cannot read it safely).
// was v0.59.6 // v0.59.6 (3 Nov 2026, CF-247 IQ-00111 P0 fee integrity, migration 20261104140000): fee_ai asks the model for each fee row's units_kind (units or credit points), the page's own full_time_load, course_years and whole_course, and names the kind the country load counts (fee_country_profiles.units_are); the database makes the yearly figure from them and holds an unclear one (security.fee_reader_yearly_v1, fees.units_load_fix_on) and keeps page fees out while a fee hold or fee-check exclusion is active (fees.respect_holds_on); nothing else changes.
// was v0.59.5 // v0.59.5 (3 Nov 2026, CF-247 P0 autonomous operations, workstream B worker release for the other workstreams' interface requests, Integration Controller 18:20): new mode ops_diagnose (ops-diagnose.ts; workstream A contract ops-diagnose-v1: AI-assisted diagnosis through svc_ops_diagnosis_next and svc_ops_diagnosis_record, pinned model, existing OpenRouter path, each request answered exactly once, {error} on failure); enrich_ai keeps its answers first (svc_enrich_ai_stash_v1, workstream D) and records them as before; the entry matrix reader keeps the model's value, grade and scale in every dropped entry and, each behind a reading.* setting that ships off, reads a printed range as its lower bound, merges subject-equivalence rows into one subject-prerequisite row and stops holding a global-qualification page that says it applies in any country (entry.ts; workstream C); link_search answers each distinct query once and reuses an earlier answer for the same query (link-share.ts, reading.link_search_share_on, ships off; workstream F).
// was v0.59.4 // v0.59.4 (3 Nov 2026, CF-247 Workstream C, Platform Admin direction 3 Nov 2026 09:32, acceptance report item 1): enrich_ai reads course description and application deadline (Enrich fields fields description and deadline) from the course's stored page in one call per course (course-text.ts, prompt course-text-v1, the central model, answer limit reading.answer_tokens.course_text); every quote is checked against the page; nothing is fetched or cut here; the database admits, holds or sends to Layer 4 (security.enrich_course_text_record_v1); every other read is unchanged.
// was v0.59.3 // v0.59.3 (3 Nov 2026, CF-247 Workstream F, hidden failures; Platform Admin direction 3 Nov 2026 09:32 §5): nz_cop reports what each call did (read: files read, failed: files that failed), so the run ledger counts its work; it was recorded as 0 items on every call and looked as if it had never succeeded; nothing else changes.
// was v0.59.1 // v0.59.1 (3 Nov 2026, CF-247 Workstream D, intake wording): the page reader (extract.ts) never keeps a month the page excludes ("excluding January & December", "except June and December") as an intake; nothing else changes.
// was v0.59.0 // v0.59.0 (3 Nov 2026, CF-247 Scholarship Coverage Recovery, mandate 17:41 and direction 23:24): scholarship discovery maps every source a provider has (F4), a refused map is deferred, not empty (F3); listing pages are read page by page until the pagination ends, complete or partial (F6), and their items, including the awards of an umbrella page, become candidates (F5); a page that now opens elsewhere is moved or redirected away (F7); the all-time scholarship cap is retired into the daily share (F8); scholarship run sizes and the render wait are settings (F10).
// was v0.58.0 // v0.58.0 (2 Nov 2026, CF-247 P1 pilot finding 16:16): provider_description reads only the provider's own About or Overview page: the home page's links and the central page finder's suggestions pass the page rule (description.ts aboutPageCheck, the same as security.provider_description_page_v1; lists from the lease: refused news, events, research, staff, faculty and school pages and staff or intranet subdomains; the About name first in the path; the main site host first); the model is told the sentence and character limits the validation applies (prompt provider-description-v2). No other mode changes.
// was v0.57.0 // v0.57.0 (2 Nov 2026, CF-247 missing-field enrichment P1, Platform Admin 2 Nov 2026 10:28; approved 14:50): new mode provider_description (description.ts): a provider's stored About / Overview copy first, otherwise the About link of its home page on its own hosts, read directly (robots.txt respected; Firecrawl only when the site refuses, within the Firecrawl budget); the pinned Enrich fields model writes 2 to 5 sentences, each with the page's exact words, every quote checked against the page; svc_provider_description_record validates and proposes to Layer 4. No other mode changes.
// was v0.56.0 // v0.56.0 (2 Nov 2026, Platform Admin 11:10 §2, intake dates): the calendar parser (policy.ts calendarStarts, calendar-dates-v1) also keeps each start's printed day and year and the period's "applications close" date or rolling wording; months, years and quotes are unchanged. v0.55.0 (31 Oct 2026, StudySearch decision D13): read mode honours direct_only from svc_coverage_read_next (re-read pilot pages are read directly only, never through Firecrawl). v0.54.1: // v0.54.1 (30 Oct 2026, CF-247 decision W31, course-page identity): the labelled NZQA number rule in extract.ts identity() applies to New Zealand pages (and callers that give no country) only, never another known country (College of the North Atlantic, Canada, had 53 pages proved as nzqa_code); nothing else changes.
// was v0.54.0 // v0.54.0 (30 Oct 2026, CF-247 decisions W30 and W32; W32, reader answer limits): every AI read's answer limit is a setting (reading.answer_tokens.<read>, answer.ts; defaults are the values fixed in the code before, and the fee reader, which sent none, gets 32,000); an answer that reached its limit (finish_reason length, or not JSON at the limit) is held_partial: output_truncated on the existing failure path and never parsed or proposed; the cost of every call is recorded also when the read fails (Enrich fields, scholarship pages, central pages, fee pages); an empty answer to a scholarship re-check or a course page match fails named instead of being read as "{}".
// was v0.53.1 // v0.53.1 (30 Oct 2026, CF-247 decision W30, enrichment reliability): adapter_capture reports items (sample pages) and failed (pages with no capture) and adapter_propose reports its one proposal, so the per-call ledger and the hourly health report no longer read a working capture as 0 of 0; nothing else changes.
// was v0.53.0 // v0.53.0 (29 Oct 2026, CF-247 AER decision W29, course-level reading of long pages in bounded slices): a course page's entry requirements are read in contiguous slices of the stored text (enrich.course_entry_slice_chars, overlap enrich.course_entry_slice_overlap_chars, at most enrich.course_entry_max_slices, enrich.course_entry_slice_concurrency at a time), each answer limited by enrich.course_entry_max_tokens instead of a fixed 2,000 tokens; a cut, empty or unreadable answer fails its slice, named (output_truncated, no_answer, unreadable_answer), and any slice not read whole holds the whole read (held_partial), as does a page longer than entry.course_page_chars (never cut silently); rows keep their quote on their slice, are joined in page order and a row read twice in an overlap is kept once; the calls' cost is recorded on a failed read too; a one-slice page is asked exactly as before. // v0.52.0 (29 Oct 2026, AER reader corrections for Federation, Otago Polytechnic, Wollongong and UWA, Platform Admin mandate 28 Oct 23:22 and decision 29 Oct 09:57): a printed cell quoted with the structure that names it is on the page (a table's header line with one of its rows, a PDF row's first cell with one other cell of the row), a band given with its column header's words ("ATAR 70") is the printed cell only when the whole row is quoted, and a table with no header row carries the label printed just above it on each line; every gate unchanged. // v0.51.0 (29 Oct 2026, AER programme Step B acceptance for Western Sydney and Victoria University): a page's slices are read entry.matrix_slice_concurrency at a time (1 keeps the old one-after-another order) and joined in slice order, so a long table fits the call's time; a reply cut while it streamed is named instead of taken as an empty answer; a PDF table of five or more columns (a requirement per column) gives each data cell on its own line with its row's first cell, so a requirement can be quoted whole; every gate unchanged. // v0.50.2 (29 Oct 2026, AER programme reads): an entry page the site refuses to a direct read is kept from Firecrawl as its own HTML (rawHtml), not markdown, so its tables are read row by row and quoted against the same lines as a direct read (AUT read 0 rows; Wintec, Lincoln and Otago Polytechnic lost rows as quote_not_on_page against markdown tables); an entry-matrix read whose model call answers with no text names why (the provider error or finish reason OpenRouter returns, and the slice), so the hold is recorded with its exact reason (Victoria University, Western Sydney and Manukau were recorded only as "the model returned no answer"); nothing else changes. // v0.50.1 (29 Oct 2026, AER programme Wave H reads): an HTML table whose data cells are all bare numbers (a rank-to-score or score-to-ATAR conversion) gives each data cell named by its column header, so its row lines can be quoted whole (ANU and UWA rows were dropped as quote_too_short or quote_not_on_page); the read is told so; tables with worded cells are unchanged. // v0.50.0 (29 Oct 2026, AER programme Steps B and C, Platform Admin consolidated mandate 28 Oct 23:22): Step C: a page whose requirements the browser draws (entry.render_hosts) is read once rendered through Firecrawl (rawHtml, entry.render_wait_ms), robots.txt respected, within the budget check, and read like any page; no minimum on the rendered page gives no rows (contact provider). Step B: PDF entry matrices. A PDF source is fetched directly (robots.txt respected, never through Firecrawl, size cap entry.pdf_max_bytes) and stored whole; before any AI read its tables are rebuilt from the PDF's own drawn rules (pdf.ts, ruled-cells-v1): every text item must sit inside one column and between two row rules, each cell is named by its column header, and anything not proven holds the whole document (held_unparsed, with the page and text), for every provider. // v0.49.2 (29 Oct 2026, AER programme Wave H): the entry-matrix read takes its slice size and answer length from settings (entry.matrix_slice_chars, entry.matrix_max_tokens) and names an answer cut off at its length limit (output_truncated) instead of failing on the cut-off JSON. // v0.49.1 (28 Oct 2026, Track C Step B): the entry-requirements read uses the whole stored page text (navigation, header and footer left out), not only its <main> element, so it does not depend on where a page places its entry section. // v0.49.0 (28 Oct 2026, Platform Admin 20:36, Track C Step B B1): enrich_ai reads a course's academic entry requirements (field entry_requirements) from its stored course page with the pinned entry model (entry.matrix_model), one call per course with its own prompt; each row keeps its exact quote and is dropped when the quote is not on the page; a band only when the page prints one (never from an ATAR); English tests are not asked; the database proposes the rows for a person in Layer 4. // v0.48.8 (27 Oct 2026, Platform Admin 14:35, AER PR A): the source-table manifest skips a header row printed again inside a table body (Singapore); the completeness guard breaks a tie between two columns that differ only by a one-character word using every word (Sri Lanka, Thailand, UK), and leaves a remaining tie unresolved; a column of bare numbers on a page that prints no scale is held as a source hold before any AI read (Norway). // v0.48.7 (27 Oct 2026, Platform Admin 05:46, D4): a one-slice page with a readable band table is read with its published cells listed from the manifest in printed order (one row each: repeated values, merged case-by-case cells and printed columns kept); a row whose quoted line publishes no minimum is dropped (no_minimum_published); the guard is unchanged. // v0.48.6 (27 Oct 2026, Platform Admin 05:46, D5): the source-table manifest recognises a grading or calculation footnote row before any width check, and reads a data row whose trailing cells were left out of the markup with those cells blank unless a merged cell from above spans them (then unparsed); a wider data row stays unparsed. // v0.48.5 (27 Oct 2026, Platform Admin 05:46): read-only mode entry_inspect returns stored entry-matrix pages' h1, title and table markup for the D5/D4 test fixtures (no AI, no fetch, no write). // v0.48.4 (27 Oct 2026, Platform Admin 04:58, RMIT D1-D3): a band given as the page's own "Not applicable" is no band where the quoted line prints none (D1); a table that is not one country's (requirement-type columns, or a heading naming no country of the reference list) is held unparsed before any AI read, terminal (D2). // v0.48.3 (26 Oct 2026, Platform Admin 23:16, completeness guard): entry_ai builds a manifest of every minimum the stored page's band tables publish and compares the whole read with it; for a provider under entry.completeness_providers a read that omits or misplaces any entry, or keeps a row it cannot explain (a cell-only quote among them), is held whole (proposed nothing, kept in the run history, retried within entry.matrix_attempts); a page whose tables cannot be read so is held before any AI read. // v0.48.2 (26 Oct 2026, AER v1.1 RMIT re-read): entry_ai checks each row's benchmark band against the band the quoted table line prints in its "Australian standard" column; a row whose quote shows a band it did not give is dropped (band_missing), and the band kept is the one printed. // v0.48.1 (26 Oct 2026, AER v1.1 first runs): entry_ai gives a stored HTML page with each table row as one line and a merged or blank row label carried down (RMIT band ladders: 21 of 22 rows were dropped as quote_not_on_page); quotes are checked against that same text. // v0.48.0 (CF-247 Track C, entry requirements step A, drafted 25 Oct 2026; merge queue #694 → SP-1 → Track C; extraction runs after Track B release 1): mode entry_ai reads providers' entry-requirements pages (stored copy first; direct read with robots.txt respected; Firecrawl only when refused) and reads each new stored version with the pinned model entry.matrix_model into quoted rows; the database proposes them and a person admits them in Layer 4. Nothing runs while entry.matrix_enabled is 0. // v0.47.0 (CF-247 SP-1, speed programme): every Firecrawl refusal has a name (target_list_refused, credits_reserve, scholarship_share, no_firecrawl_key, credits_refused) and refusals decided in the worker are recorded by name (svc_fc_refusal_note_v1); "budget" is no longer used for a target-list refusal; discovery also maps the extra course domains a person added for a provider. // v0.46.0 (24 Oct 2026, R1 — Platform Admin 09:55 "R1, for real this time"): every call reports its outcome (what it processed, how much succeeded and failed, where it landed, its time) to the per-mode ledger (svc_worker_report_v1, Q3); a course data file (.json address) that answers with the course page itself is read as that page instead of being refused as not JSON (the University of Sydney companion files, Q4). // v0.45.0 (24 Oct 2026, Platform Admin 07:32 "cricos is only applicable for au and no other country"): identity rule identity-v0.6.0: the cricos_code proof is given only to Australian pages; a New Zealand page proved by its own programme code is labelled nzqa_code and a Canadian page by its catalogue code adapter_code; other countries rely on the title rules. Mismatched pages are re-verified once under the new rule. // v0.44.0 v0.44.0 (23 Oct 2026, Platform Admin 23:13 "Go", read lane capacity): mode read takes up to 200 pages a call (the Settings maximum of Read course pages; it was capped at 60 in the worker, so the setting had no effect above 60) and fetches reading.pages_at_once pages at the same time (1 to 32; it was 8, fixed here). // v0.43.0 v0.43.0 (23 Oct 2026, Platform Admin 19:27 "Lets test openrouter where it goes bottleneck, and make that settings configurable in ui"): enrich_ai and fee_ai count every OpenRouter call (answered, 429, 5xx, other, timed out) with its time and return the summary; enrich_ai reads as many pages at once as the database sends (enrich.ai_pages_at_once, at most 12); fee_ai up to 16 pages at once (fees.concurrency). v0.42.4 // v0.42.4 (23 Oct 2026, Auckland diplomas: campus list empty): a campus the AI lists from a name given as a list (["City","South Auckland"]) keeps that name, as the database matches by containment. v0.42.3 // v0.42.3 (23 Oct 2026, Read with AI on the Auckland diplomas: campus, duration and delivery "not stated"): enrich_ai also reads a page's labelled data items held outside its main text (University of Auckland catalogue: Campus, Duration full time, Delivery mode, Study mode), given first as "Label: value". v0.42.2 // v0.42.2 (23 Oct 2026, Platform Admin 12:52 "Still no city"): campus and duration may be read from a short data label on the page (University of Auckland catalogue: ["City","South Auckland"]). v0.42.1 // v0.42.1 (23 Oct 2026, first AI reader run on NZ): intakes may be the semesters, trimesters or terms a page names (the database maps them through the approved university calendar); refusals for English and intakes say why. v0.42.0 // v0.42.0 (23 Oct 2026, Platform Admin 10:25 "cross check the gaps and accommodate the ai reader"): enrich_ai also reads the IELTS requirement and the start months from the stored course page (each quoted, the quote must name IELTS with a score, or a month), and gives each campus city its region from the country's list. v0.41.1 // v0.41.1 (23 Oct 2026, Platform Admin 09:03 "what maximum system can handle"): fee_ai reads up to 40 pages a call, as many at once as the job asks (fees.concurrency, at most 8). v0.41.0 // v0.41.0 (23 Oct 2026, Platform Admin "Through the AI fee reader"): mode fee_ai also reads a course's own page (stored HTML read as text), told it is one course's page; the course list is that course. v0.40.9 // v0.40.9 (23 Oct 2026): the newer-version link is found inside escaped markup too (Auckland catalogue read at 08:05 still gave the 2026 fee). v0.40.8 (23 Oct 2026, University of Auckland catalogue audit): a course page that links to itself with a later year is read // v0.40.8 (23 Oct 2026, University of Auckland catalogue audit): a course page that links to itself with a later year is read at that newest version; page text keeps values carried as escaped markup; a fee amount's own label decides its audience (extractor). v0.40.7 (23 Oct 2026): the source finder learns up to three course folders per university (UNSW kept only its postgraduate site map). v0.40.6 (23 Oct 2026): programme page headings and titles have null characters removed before they are recorded. v0.40.5 (23 Oct 2026): source_find, programme_discover and course_list_read report their work as items, done and read, the keys the idle guard counts (the guard paused source-find after the test runs, whose replies it read as empty). v0.40.4 (23 Oct 2026, test-run Firecrawl check): course list and programme list pages read through the scraper are recorded as list_scrape (1 credit, a plain page) instead of fcx_course_list, which the spend check priced as an AI-extraction scrape (5 credits), so they no longer count five-fold against the daily budget. v0.40.3 (23 Oct 2026, test run on 34 universities: 24 found): a source with at least as many course addresses as known pages is kept even when stale known pages lower its recall; with no known pages it needs twice the minimum; list pages the Firecrawl map names (find-a-course, course-search, ...) are tried first, then the course folder with and without its first part; the scraper gets 45 seconds for a heavy list page. v0.40.2 (23 Oct 2026, second test run): the source finder waits at most 10 seconds for a robots.txt or site map and skips the site maps of a host that does not answer direct reads; the finder works in steps carried over between runs (map, map_search, sitemap, lists), one step per university per call, so no step uses up the call; the course address pattern allows the depths the known pages have; known pages are taken at the address they were read at. v0.40.1 (23 Oct 2026, first source finder test run): the finder looks at every host a Firecrawl map returns (a university's study site such as admission.umontreal.ca), maps again searched for the course words when the first map gives too few, and leaves a university it ran out of time on for the next run instead of recording nothing found. v0.40.0 (22 Oct 2026, Platform Admin 23:46 "Platform needs to independently read website"): mode source_find finds a university's own course source with no person: it learns the address pattern of its course pages from those already found (or the largest course-named folder of its site map), reads robots.txt and its site maps, keeps a site map that gives enough course addresses and holds enough of the known pages, otherwise tries the course folder and the usual list addresses, and reports every try with its counts. v0.39.0 (22 Oct 2026, Platform Admin 22:55 and 23:09, courses from the university's own programme list): mode programme_discover reads a university's programme site map (following the index files its child pattern picks) or list page and records the programme page addresses that fit its pattern; mode programme_read reads each programme page directly (the scraper only when blocked) for its heading, title and final address, and the database maps the credential the heading names to a study level. A page bound from a programme list may be read through the scraper. A course list may be a site map with an address pattern (link_pattern; index files followed by child_pattern), for course finders that are search apps. v0.38.1 (22 Oct 2026): pages chosen by the AI page match from the university's own site may be read through the scraper when blocked. v0.38.0 (22 Oct 2026, Platform Admin "Widen to colleges, level required"): mode credential_read reads the credential a college course page states (for example "Credential: Ontario College Diploma") from the stored page, with the patterns the database gives; the database maps it to a study level. v0.37.2 (22 Oct 2026, Waikato): a course list whose next-page buttons have no links is followed by the page number in its address (page=2, 3, ...) while each page adds course links, up to course_list.max_pages. v0.37.1 (22 Oct 2026, first live course list read, Waikato): course links are those under the list page's own folder; too few of them means the scraper reads the page (a list drawn by the browser), and only they are kept when there are enough. v0.37.0 (22 Oct 2026, Platform Admin "Course list page per provider"): mode course_list_read reads a provider's own course list page (direct, then the scraper when too few links), follows its next pages, and records every course link with its link text for the page matchers. v0.36.2 (22 Oct 2026, Platform Admin "Yes: fees and English" for Sydney): the direct reader reads an address ending in .json (a course data file) as JSON text; companion pages use it for the University of Sydney's .coredata.json. v0.36.1 (22 Oct 2026, Platform Admin "proceed with AUT fee fix"): the fee reader is told that an amount printed for a number of points ("$19,929.84 (for 60 points)") is the fee for those points, not per point, and returns units_covered; the database works the yearly figure out from it. v0.36.0 (22 Oct 2026, NZ enrichment review, Platform Admin "Quick wins: 1, 3, 6, 8"): an Enrich fields answer whose quote was not on the page is asked once more with a note (then skipped); the fee reader removes null characters from page text and answers (two reads were refused by the database) and records a page with no money amount as no rows without an AI call; a course page found by a search that needed a browser is read through Firecrawl once when the database says so (render_ok, pages.render_countries). v0.35.0 (21 Oct 2026, Platform Admin 20:02 "Build fee reader for nz unis ... compatible to ca and upcoming countries ... collect and feed error to build and evolve data reader"): mode fee_ai reads stored fee pages with the pinned central-page model into rows as published (qualification, subject, amount or range, currency, unit, audience, fee year, quote) matched to the provider's courses; the country's rules, the provider's reading notes and its open findings go with every read; rows whose quote or amount is not on the page are dropped and counted; the database admits above the confidence setting or sends to Layer 4. v0.34.2 (21 Oct 2026, Platform Admin "Keep two, fix reader"): Enrich fields asks for delivery with the two meanings told apart: blended when each student mixes campus and online in one course (hours or a share each way, online with block or onsite weeks), on_campus_and_online when the page offers a choice of modes, on_campus when online is only for domestic students. v0.34.1 (20 Oct 2026, first nz_cop results: all eight universities lacked the signatory sentence): nz_cop keeps each provider's NZQA type, whether the page says it is not a signatory, and the words around "Code"; a missing sentence no longer means No. v0.34.0 (20 Oct 2026, Platform Admin "NZQA Code signatory"): mode nz_cop reads the stored NZQA provider pages (Layer 1 batch files) and records whether each New Zealand provider is a signatory to the Code of Practice for international students; the database sets the international-enrolment flag. v0.33.1 (19 Oct 2026, first re-check results): a re-check sentence that is on the page but does not name international students counts as "international students not mentioned". v0.33.0 (19 Oct 2026, Platform Admin "AI re-check, then finish"): mode scholarship_recheck asks the first model of the scholarship chain who may apply and the value of a held scholarship page, each with its sentence; the sentences are checked on the page and the result is kept on the held item as a recommendation (nothing published or rejected). v0.32.0 (19 Oct 2026, Platform Admin "store them efficiently without bloating the DB"): a course page re-read whose text is the same as the copy in use (hash of the page text, scripts and spacing left out) keeps that copy: nothing is stored again and no new evidence record is made; the text hash is kept with each new copy. v0.31.0 (18 Oct 2026, bug 18/10-01): mode site_check reads the home page of an address asked for in the Adapter builder (1.1 Check website / Change website) and records what it shows. v0.30.1 (18 Oct 2026): seven modes nothing ran in 30 days removed (directory_capture, fc_extract_qualify, id_qualify, openrouter_key, page_codes, reference_capture, site_hint_verify). v0.30.0 (18 Oct 2026, Decision 267): adapters read majors (pattern field, every match kept) for Build adapter; the builder proposes a majors pattern. v0.29.0 (18 Oct 2026, Decision 265): mode companion_read reads a page beside the course page (Melbourne entry requirements) and keeps the values its patterns find. v0.28.0 (17 Oct 2026, Decision 264): adapters read english_level (the English level a course page names, such as "Band 2"); the database writes that level's scores from the approved policy. v0.27.2 (17 Oct 2026, Decision 262): policy parser v0.2.5 (a section for courses with alternative English requirements gives no default). v0.27.1 (17 Oct 2026, R18 first run): policy parser v0.2.4 ("105 Overall ; 110 Speaking" is 105 overall); add-tests sends only the tests learnt after approval (ADDED_TESTS, today DET). v0.27.0 (17 Oct 2026, CF-247 R18): policy parser v0.2.3 reads the Duolingo English Test; mode provider_facts_add_tests reads approved English policy pages again from their stored copies and the database adds tests learnt since approval where the page's IELTS for the level matches. v0.26.0 (15 Oct 2026, flag unit): mode flag_check reads held providers' home pages directly (no Firecrawl, no AI) and releases those that answer. v0.25.2 (15 Oct 2026): a white (reverse) logo is never used; the provider is flagged for an upload instead. v0.25.1 (15 Oct 2026, first runs): a logo is named by its file or label, not its folder (a campus photo was taken); JPEGs and white logos rank low; the size check uses the longer side (wide wordmarks were refused); mask icons last. v0.25.0 (15 Oct 2026, Platform Admin: "make it background Job to find and attached"): mode logo_find takes a provider's logo from its own home page (header logo, declared logo, SVG icon, touch icon), checks the bytes, size and SVG content, stores it and records it; not found is flagged. v0.24.0 (15 Oct 2026, v2.15.279, Platform Admin "Research degrees need a research default"): the central English policy reader also reports the requirement for research masters and doctorates, with its quote; it is used only where the page states it. v0.23.2 (14 Oct 2026, v2.15.276 O7): a duration quote about the fee basis is not admitted. v0.23.1 (14 Oct 2026, v2.15.275 hotfix): null characters removed before an Enrich fields result is recorded. v0.23.0 (14 Oct 2026, v2.15.275): Enrich fields page text and titles per call read from settings. v0.22.2 (14 Oct 2026): international needs a quote about the course's students or fees. v0.22.1 (14 Oct 2026): enrich_ai reads stored copies that are gzip or plain. v0.22.0 (14 Oct 2026, CF-247 v2.15.273): mode enrich_ai for the Enrich fields job (stored pages, titles, campus lists, addresses). v0.21.7 (13 Oct 2026, CF-247 v2.15.269): Firecrawl proxy, site map sizes and search result counts read from settings (svc_worker_settings_v1). v0.21.6 (13 Oct 2026, Platform Admin: "learn and establish how best to find the uni official website ... use training.gov.au or ASQA, CRICOS/RTO code, flag the exceptions"): find_site looks an Australian provider up on the official registers first (training.gov.au, then the TEQSA National Register) and accepts the website the register lists only when its home page shows the provider's CRICOS code or its address fits the provider's name; then the CRICOS-code search as before; the RTO code found is kept in the evidence. v0.21.5 (12 Oct 2026, Platform Admin 23:54: "use Firecrawl for pages found by CRICOS code or listed by the uni"): a course page is read through Firecrawl only when it was found by its CRICOS code (cricos_search, cricos_code, cricos_code_on_page), is listed on the university's own site (title_match, cms_path_public), or was entered by a person (manual); pages found by a title or web search (title_search, firecrawl_search, serper_search, ai_match and the rest) are read directly only (Firecrawl read 99.7% correct pages for CRICOS-code finds and 87% for listed pages, but 48% for title searches and 24% for Firecrawl searches). v0.21.4 (12 Oct 2026, Platform Admin 21:47, Firecrawl daily budget of 15,000): every Firecrawl spend goes through svc_fc_spend, which keeps to the day's share by purpose and the day's billed total and to the per-university caps (scholarships 150 credits in 30 days, central pages again after 30 days, course search stopped after 30 searches with no correct page); a refused spend is not made. Firecrawl runs and adapter sample pages stop when their share is used. v0.21.3 (12 Oct 2026, Platform Admin 21:21, Firecrawl credits): a found course page is read directly first and through Firecrawl only when the direct read is blocked or needs a browser; every Firecrawl scrape uses the basic proxy (no automatic stealth retry). v0.21.2 (12 Oct 2026, Platform Admin 20:00: "use the mechanism that has been successful with Firecrawl in finding course pages, not direct HTTP"): a course page the search found (Firecrawl search) is read through Firecrawl too, rendered, the same scraper that found it; a direct read only when the scraper cannot be used. v0.21.1 (12 Oct 2026, bug 12/10-01): mode openrouter_balance reads the OpenRouter balance (credits) for the AI limits, now that the Layer 3 route guard that read it is retired. v0.21.0 (12 Oct 2026, Platform Admin status review, fix 3): mode central_ai reads a university's stored English language policy or academic calendar page with a pinned model; every score and month must be in a quote that is on the page; the result is recorded as a proposal a person approves (never applied here). v0.20.3 (12 Oct 2026, Platform Admin status review): an audience quote that names another country or region ("students from Papua New Guinea", "citizens of the People's Republic of China") or says "not a domestic student" proves international; the university's own country (and Australia/New Zealand for each other) does not. v0.20.2 (11 Oct 2026): an audience quote must itself name international (or domestic) students. v0.20.1 (11 Oct 2026): the AI value check uses only the numbers of the answer's value kind; an empty or cut-off answer is named. v0.20.0 (11 Oct 2026, Platform Admin bugs 11/10-6): mode scholarship_ai reads each queued scholarship page with a pinned AI model and checks every quote against the page. v0.19.3 (11 Oct 2026): extractor v0.7.3. v0.19.2 (11 Oct 2026, Platform Admin bugs 11/10-5): every scholarship candidate page read keeps a stored copy, refused and too-thin pages too. v0.19.1 (11 Oct 2026): a provider home page that refuses a direct read is checked through the scraper when its website is verified. v0.19.0 (11 Oct 2026, Platform Admin bugs 11/10-2): find_site searches every provider without a website (not only Firecrawl targets), by name for New Zealand, Australia without a CRICOS code and any other country; mode central_find (Firecrawl map, key dates, international fees and English requirements suggested); an adapter proposal cut off at its length limit is asked again once with a larger limit, and tokens are recorded. v0.18.2 (11 Oct 2026): extractor v0.7.2. v0.18.1 (11 Oct 2026): extractor v0.7.1. v0.18.0 (11 Oct 2026, Platform Admin): scholarship pages, listing pages, candidates and site maps are read through the scraper only (no direct read, no fallback, robots.txt not consulted for scholarship pages); a page waits when the scraper cannot be used; the register (Study Australia) search phase is retired; extractor v0.7.0. v0.17.42 (11 Oct 2026): scholarship reads are recorded at most two at a time (six at once hit the 8-second limit). v0.17.41 (11 Oct 2026): a scholarship read whose record hits the database time limit is retried once, then left for the next run, instead of failing the whole call. v0.17.40 (11 Oct 2026, Platform Admin "always use the scraper for scholarships"): scholarship pages and listing pages are read through Firecrawl first (rendered rawHtml, as course pages with a view are read) while the Layer 2 setting read_via_scraper is on, for any provider, within the scholarship credit cap; a direct read is the fallback. v0.17.39 (11 Oct 2026): a listing heading takes the first provider link under it. v0.17.38 (11 Oct 2026): listing reader leaves out questions, calls to action, brochures and sentence headings. v0.17.37 (11 Oct 2026): mode scholarship_listing (provider listing pages for the coverage check). v0.17.36 (11 Oct 2026): scholarship reader v0.6.3. v0.17.35 (10 Oct 2026): contact_page keeps only email addresses on the provider's own domain (not a library or helpdesk service) and skips library, vet hospital, clinic, ethics, philanthropy, partnership, facilities and research mailboxes. v0.17.34 (10 Oct 2026): contact_page skips media, security, feedback and similar mailboxes and prefers the main contact page; cricos_peo reads the CRICOS institution page by provider code directly (no search). v0.17.33 (10 Oct 2026, Platform Admin Fix 2): modes contact_page (public phone and email from the provider's own site, direct reads) and cricos_peo (Principal Executive Officer from the CRICOS website, internal only). v0.17.32 (10 Oct 2026, Platform Admin Feature 1): an AU site found by the CRICOS-code search is accepted only when the code is on its home page, or on a deeper page of a site whose address fits the provider's name; a course directory's profile page no longer passes. v0.17.31 (8 Oct 2026): CRICOS v2 replays read each location set in a call of its own after the records. v0.17.30 (8 Oct 2026): the CRICOS adapter joins and reads only the records of the slice (version 2 ran out of worker resources reading all of them every call). v0.17.29 (8 Oct 2026): text_items also reads bundles of stored pages, lists, lookups and nested objects (ALIS, EPBC). v0.17.28 (8 Oct 2026): text_items fields are read in dependency order (jsonb does not keep key order; Conestoga read 0). v0.17.27 (8 Oct 2026): a key repeated within one call is saved as key#2, key#3 (both engines number repeats in file order), so one save never updates the same row twice. v0.17.26 (8 Oct 2026): register_replay reads Canadian catalogues stored as one page or JSON file (text_items) against copies of their Layer 1 readers. v0.17.25 (8 Oct 2026): CRICOS replays also compare provider addresses and campus and course locations when the spec has them. v0.17.24 (8 Oct 2026): a replay run is leased to one call and released when the call ends. v0.17.23 (8 Oct 2026): the QILT reference follows qilt-au-etl v0.3.1 (upper bound stored). v0.17.22 (8 Oct 2026): register_replay also reads statistics published as Excel workbooks (PRISMS SA4, QILT national report tables), one stored workbook a call. v0.17.21 (8 Oct 2026): register_replay also reads registers published as web pages (NZQA): a run lists its stored batch files and three are read a call. v0.17.20 (8 Oct 2026): register_replay works in slices of 4,000 records a call (the whole archive in one call exceeded the edge resource limit). v0.17.19: mode register_replay reads a stored register archive with the register adapter and with the current Layer 1 code. v0.17.18: mode page_codes lists the CRICOS-shaped codes on stored pages for Rule 6. v0.17.17: retention_files also removes unreferenced evidence files.
// was v0.17.15 // v0.17.15 (8 Oct 2026): adding a sample keeps pages already captured; the proposal reads every sample (up to 10).
// was v0.17.14 // v0.17.14 (7 Oct 2026): adapter proposal answer up to 4000 tokens; a cut-off answer says so in plain words. // v0.17.13 (decision D2, opt-in per adapter, reading): numeric and capitalised start dates read as months, 34 to 44 weeks is one academic year. // v0.17.12: an adapter reads the fields of a page already confirmed (bound by hand), "Sept" is September. // v0.17.11: "wks" read as weeks, years not rounded before dividing. // v0.17.10: annual from a whole-course total for courses under a year. // v0.17.9: course years from months, weeks, semesters or trimesters; other_requirements read for review. v0.17.8: entry_requirement read for review (Coverage › Universities). v0.17.7: annual fee from a whole-course fee and full-time years (fee_total, course_years); exit awards read (exit_awards). v0.17.6: a search page rendered before keeps the Firecrawl fallback (rendered_before). v0.17.5: page_view.url_pattern (the view only for the pages it names). v0.17.4: international view of the course page (adapter page_view: Firecrawl render of the address with the view applied, e.g. La Trobe studentType=int), and a page bound by hand that the adapter confirms keeps the adapter's identity. v0.17.3: term_months (term names in the intakes reading become the university's published months). v0.17.2: page-data list filter [field=value] (Macquarie fees by fee type), a page-data fee counts as the adapter's reading. v0.17.1: {code} in adapter patterns (the course's own code), so pages covering several courses are read per course. v0.17.0: visual adapter builder (adapter_capture, adapter_propose), Firecrawl search results kept in the evidence bucket, adapter fee year. v0.16.2: adapter months read as printed (capitalised). v0.16.1: Apply reads stored pages one after another within the processor-time limit of a call and carries on in the next call. v0.16.0: adapter text patterns (intakes, fee, IELTS, campus, mode, duration, level), "pick" first or last match, extra fields shown for testing, adapter readings marked (intakes_by, fee_by, english_by). v0.15.1: adapters used by the reader and Read pages (page data read from a plain fetch), runs keep under the 120-second call wait. v0.15.0: university adapters (adapter_preview, adapter_apply) on stored pages, no Firecrawl credits. v0.14.1: raw HTML by default (keeps the page title), fc_probe to test read options on chosen pages. v0.14.0 (Decision 253): Firecrawl use cases (fc_run), target universities only, every run call logged; v0.13.5: calendar parser v0.2.2 (section rows)
// v0.10.1 (2 Oct 2026, 22:11 direction): modes openrouter_key, reference_capture (Hipo), site_hint_verify; univ.cc directory hints.
// v0.10.0 (2 Oct 2026): mode ai_match, the map-first link matcher (a pinned model picks a course's page from its stored site map).
// v0.9.5 (2 Oct 2026, Decision 227): English policy and academic calendar documents are read and parsed (policy.ts,
// deterministic) into proposals a Platform Admin approves; modes provider_facts_inspect and provider_facts_parse work on
// the stored copies (no Firecrawl credit).
// v0.9.4 / extractor v0.5.6 (2 Oct 2026, Decision 224): amounts that are not tuition (bursaries, scholarships, loan caps,
// health cover, salaries, deposits, payment limits, other fees) are left out; in a "Session fee / Course fee" table the
// first amount is one session and the second the whole course.
// v0.9.3 / extractor v0.5.5 (2 Oct 2026, Decision 223): a fee's audience follows the page's own domestic or international
// view marker before it ("This content is for domestic students", "Local Student Fee"); course totals ("Total Indicative
// Course Fees", "Estimated total course cost") are totals; re-extraction reads each page in its country's currency.
// v0.9.2 (2 Oct 2026, Decision 220): Canada. find_site finds a Canadian provider's own site by name (search in Canada),
// accepted only on a .ca site whose home page names the provider or prints its DLI number; course pages are read in CAD
// and stored under layer2/CA/. A provider with no code to check is never accepted on an empty pattern.
// v0.9.1 (2 Oct 2026, Decision 217): New Zealand pages are proven by a labelled NZQA number or by the NZQA title with the
// same level ("title_level"), their fees are read in NZD, and they are stored under layer2/NZ/.
// v0.9.0 (Decision 211): mode scholarship_reextract adds eligibility criteria and award scope to stored scholarship pages.
// v0.8.0: mode scholarship_discover (provider scholarship pages from site maps, Firecrawl map/search fallbacks, matching
// held Study Australia-only scholarships, reading unheld pages at Australian universities for admission as new
// unpublished scholarships; Firecrawl only for pages the site refuses, keeping a reserve (Layer 2 setting) for step 1) and mode scholarship_inspect (read only: stored or live page headings and text for hand checks).
// v0.5.2: discovery drops requirement, scholarship and applying pages (pilot: RMIT inherent-requirements pages).
// v0.5.1: PTE/TOEFL only when stated as overall or directly after the test name.
// v0.5.0: English overall only when stated as overall or in a score table; minimum band after the overall; fee basis
// total/annual from the amount's own wording ("(2027 total)", "total indicative fee"); mode reextract re-runs the
// extractor over stored pages read by an older version (no fetch).
// v0.4.0: mode find_site - providers with no website: web search (Firecrawl, 2 credits), accepted only when the
// home page prints the provider's CRICOS provider code; directories and registers skipped.
// v0.3.2: a script-only page read directly while the Firecrawl reserve is reached is "needs_render" (retried after the
// budget resets), never an identity mismatch.
// v0.6.3 (1 Oct 2026, Decision 179 CRUD): an official page entered by hand is trusted as the course's page (identity "manual").
// v0.6.2 (1 Oct 2026, course link recipes): a priority page read directly that does not show the course's CRICOS code
// is rendered once through Firecrawl before it is called an identity mismatch (script-rendered handbooks).
// v0.6.1 (30 Sep 2026, Platform Admin: maximum data for top universities): the Firecrawl fallback also covers ambiguous
// pages of the 100 largest providers (read_next marks them priority); identity is still the CRICOS code on the page.
// v0.3.1: Firecrawl fallback only for bound pages; ambiguous pages are read directly only (low yield).
// v0.3.0: ambiguous course pages are read too and accepted only with the CRICOS course code on the page; month
// names in intakes must be capitalised.
// v0.2.0: discovery reads the site's own XML site maps first (free), from the final address after redirects; Firecrawl
// map runs when the site maps give fewer course pages than 60% of the provider's courses, and a second map focused on
// "course" only when still short (at most 2 credits per provider). Binding runs separately (cron coverage-bind).
const UA = "Mozilla/5.0 (compatible; CourseFinder-Pilot/coverage-0.1; +https://coursefinder-pilot.techm.workers.dev)";
// Map-first link matcher (v0.10.0): structured output; it chooses a page, it never admits a value. v0.85.0: its model is handed out by
// public.svc_coverage_ai_match_next from the route course_matching (it was a constant here); no model is named in the worker any more.
// third-party directories that may be captured as hints (Platform Admin 2 Oct 2026: Hotcourses for Canada and NZ)
const DIRECTORY_HOSTS: Record<string, string> = { hotcourses: "www.hotcoursesabroad.com", univcc: "univ.cc" };
// reference lists read as a whole file (Platform Admin 2 Oct 2026, 22:11); MIT-licensed
const REFERENCE_FILES: Record<string, string> = { hipo: "https://raw.githubusercontent.com/Hipo/university-domains-list/master/world_universities_and_domains.json" };
// AI page-identity candidates (qualification only): the models of the route page_identity (v0.85.0; the list was a constant here and was not used)
// identity rule version used by mode reidentify (extract.ts identity(); v0.5.7 = national code before the title)
const IDENTITY_RULE = "identity-v0.6.0"; // 24 Oct 2026: CRICOS proofs are Australian only; NZ and CA codes carry their own labels
const AI_MATCH_PROFILE ="openrouter-intake-l3c-qwen3-30b-a3b-2507-v1"; // credential source only; its contract is not used here
export const AI_MATCH_SYSTEM = `You match a course from a government register to its own page on the education provider's website. You get the course (title, level, code) and a numbered list of candidate pages from the provider's site (address, and page title when known).
Pick the one page that is this course's own page: the page for this exact qualification at this level.
Do not pick: a list, search or faculty page; a subject-area page; a page for a different level, major, specialisation, campus-only variant or double degree; a page about entry requirements, fees, careers, news, events, research or applying.
A closely named qualification is a different course (for example "Bachelor of X (Honours)" when the course is "Bachelor of X", or "Bachelor of X/Bachelor of Y" when the course is "Bachelor of X"). A register title may add "(International)" or a short code in brackets; the provider's page may leave these out.
If no candidate is clearly this course's own page, answer 0. Answer JSON only: reason first, then choice (the candidate number, or 0).`;
export function aiMatchRequest(it: { title: string; code: string | null; level: string | null; provider: string; candidates: { url: string; title: string }[]; model?: string }, maxTokens = 300) {  // v0.54.0 (W32): the answer limit is a setting (answer.ts); the default is the value fixed here before
  const list = it.candidates.map((x, i) => `${i + 1}. ${x.url}${x.title ? ` | ${x.title}` : ""}`).join("\n");
  return {
    model: String(it.model || ""), temperature: 0, max_tokens: maxTokens, usage: { include: true }, provider: { data_collection: "deny", require_parameters: true },
    response_format: { type: "json_schema", json_schema: { name: "page_choice", strict: true, schema: { type: "object", additionalProperties: false, required: ["reason", "choice"],
      properties: { reason: { type: "string" }, choice: { type: "integer", minimum: 0, maximum: it.candidates.length } } } } },
    messages: [{ role: "system", content: AI_MATCH_SYSTEM },
      { role: "user", content: `Course: ${it.title}\nLevel: ${it.level || "not given"}\nCode: ${it.code || "none"}\nProvider: ${it.provider}\nCandidates:\n${list}` }],
  };
}
// v0.20.0 (bugs 11/10-6): the scholarship page answer. Every field is required (strict); a fact the page does not state is "not_stated".
const SCH_AI_LEVELS = ["undergraduate", "postgraduate_coursework", "postgraduate_research", "vet", "english", "pathway"];
const numOrNull = { type: ["number", "null"] }, strOrNull = { type: ["string", "null"] };
export function scholarshipAiRequest(model: string, prompt: string, p: { provider: string; url: string; title: string; h1: string; text: string }, maxTokens = 3000) {  // v0.54.0 (W32): the answer limit is a setting (answer.ts); the default is the value fixed here before
  return {
    model, temperature: 0, max_tokens: maxTokens, usage: { include: true }, provider: { data_collection: "deny", require_parameters: true },
    response_format: { type: "json_schema", json_schema: { name: "scholarship_page", strict: true, schema: { type: "object", additionalProperties: false,
      required: ["is_scholarship", "single_scholarship", "not_scholarship_reason", "name", "name_quote", "audience", "audience_quote", "offered", "offered_quote", "value", "levels", "levels_quote", "courses", "open_date", "close_date", "dates_quote"],
      properties: {
        is_scholarship: { type: "boolean" }, single_scholarship: { type: "boolean" }, not_scholarship_reason: strOrNull,
        name: strOrNull, name_quote: { type: "string" },
        audience: { type: "string", enum: ["international", "both", "domestic", "not_stated"] }, audience_quote: { type: "string" },
        offered: { type: "string", enum: ["yes", "no", "not_stated"] }, offered_quote: { type: "string" },
        value: { type: "object", additionalProperties: false, required: ["kind", "percentage", "amount", "currency", "tiers", "quote"], properties: {
          kind: { type: "string", enum: ["percentage", "fixed_amount", "tiers", "full_tuition", "non_monetary", "not_stated"] }, percentage: numOrNull, amount: numOrNull, currency: strOrNull,
          tiers: { type: "array", items: { type: "object", additionalProperties: false, required: ["label", "percentage", "amount"], properties: { label: { type: "string" }, percentage: numOrNull, amount: numOrNull } } },
          quote: { type: "string" } } },
        levels: { type: "array", items: { type: "string", enum: SCH_AI_LEVELS } }, levels_quote: { type: "string" },
        courses: { type: "array", items: { type: "string" } },
        open_date: strOrNull, close_date: strOrNull, dates_quote: { type: "string" } } } } },
    messages: [{ role: "system", content: prompt },
      { role: "user", content: `University: ${p.provider || "unknown"}\nPage address: ${p.url}\nPage title: ${p.title}\nMain heading: ${p.h1}\n\n${fenceUntrusted("page text", p.text)}` }],
  };
}
const INTL_WORDS = /\b(international|overseas|offshore|student visa|subclass 500|non[- ]?residents?|foreign|non[- ]?domestic|not (?:be )?an? domestic student)\b/i;
const DOM_WORDS = /\b(domestic|citizens?|citizenship|permanent residen\w*|aboriginal|torres strait|humanitarian)\b/i;
// v0.20.3: countries and regions whose naming in an audience quote proves the scholarship is for students from outside the university's
// country. The university's own country, and Australia and New Zealand for each other (trans-Tasman students count as domestic in places), do not.
const COUNTRY_NAMES: Record<string, string> = { AF: "Afghanistan", AL: "Albania", DZ: "Algeria", AR: "Argentina", AM: "Armenia", AU: "Australia", AT: "Austria", AZ: "Azerbaijan",
  BH: "Bahrain", BD: "Bangladesh", BY: "Belarus", BE: "Belgium", BT: "Bhutan", BO: "Bolivia", BA: "Bosnia", BW: "Botswana", BR: "Brazil", BN: "Brunei", BG: "Bulgaria",
  KH: "Cambodia", CM: "Cameroon", CA: "Canada", CL: "Chile", CN: "China", CO: "Colombia", CK: "Cook Islands", CR: "Costa Rica", HR: "Croatia", CU: "Cuba", CY: "Cyprus",
  CZ: "Czech", DK: "Denmark", DO: "Dominican Republic", EC: "Ecuador", EG: "Egypt", SV: "El Salvador", EE: "Estonia", ET: "Ethiopia", FJ: "Fiji", FI: "Finland",
  FR: "France", DE: "Germany", GH: "Ghana", GR: "Greece", GT: "Guatemala", HK: "Hong Kong", HU: "Hungary", IS: "Iceland", IN: "India", ID: "Indonesia", IR: "Iran",
  IQ: "Iraq", IE: "Ireland", IL: "Israel", IT: "Italy", JM: "Jamaica", JP: "Japan", JO: "Jordan", KZ: "Kazakhstan", KE: "Kenya", KI: "Kiribati", KR: "Korea", KW: "Kuwait",
  KG: "Kyrgyz", LA: "Laos", LV: "Latvia", LB: "Lebanon", LT: "Lithuania", LU: "Luxembourg", MO: "Macau", MY: "Malaysia", MV: "Maldives", MT: "Malta", MH: "Marshall Islands",
  MU: "Mauritius", MX: "Mexico", FM: "Micronesia", MN: "Mongolia", ME: "Montenegro", MA: "Morocco", MZ: "Mozambique", MM: "Myanmar", NA: "Namibia", NR: "Nauru", NP: "Nepal",
  NL: "Netherlands", NZ: "New Zealand", NG: "Nigeria", NU: "Niue", NO: "Norway", OM: "Oman", PK: "Pakistan", PW: "Palau", PS: "Palestine", PA: "Panama", PG: "Papua New Guinea",
  PY: "Paraguay", PE: "Peru", PH: "Philippines", PL: "Poland", PT: "Portugal", QA: "Qatar", RO: "Romania", RU: "Russia", RW: "Rwanda", WS: "Samoa", SA: "Saudi Arabia",
  SN: "Senegal", RS: "Serbia", SG: "Singapore", SK: "Slovakia", SI: "Slovenia", SB: "Solomon Islands", ZA: "South Africa", ES: "Spain", LK: "Sri Lanka", SD: "Sudan",
  SE: "Sweden", CH: "Switzerland", SY: "Syria", TW: "Taiwan", TJ: "Tajikistan", TZ: "Tanzania", TH: "Thailand", TL: "Timor-Leste", TO: "Tonga", TT: "Trinidad",
  TN: "Tunisia", TR: "Turkey", TV: "Tuvalu", UG: "Uganda", UA: "Ukraine", AE: "United Arab Emirates", GB: "United Kingdom", US: "United States", UY: "Uruguay", UZ: "Uzbekistan",
  VU: "Vanuatu", VE: "Venezuela", VN: "Vietnam", YE: "Yemen", ZM: "Zambia", ZW: "Zimbabwe" };
const COUNTRY_ALIASES: Record<string, string[]> = { CN: ["People's Republic of China", "PRC", "Chinese"], VN: ["Viet Nam", "Vietnamese"], IN: ["Indian national", "Indian citizen"],
  ID: ["Indonesian"], PG: ["PNG"], KR: ["Korean"], JP: ["Japanese"], MY: ["Malaysian"], TH: ["Thai"], PH: ["Filipino"], NP: ["Nepalese", "Nepali"], LK: ["Sri Lankan"],
  BD: ["Bangladeshi"], PK: ["Pakistani"], TL: ["East Timor"], GB: ["UK", "British"], US: ["USA", "American"], CA: ["Canadian"], AU: ["Australian"], NZ: ["New Zealander", "Aotearoa"] };
// v0.77.0: each country's name and recorded aliases, for the version 3 nationality check (sch-extract.ts checkScholarshipDetail)
const NAT_NAMES: Record<string, string[]> = Object.fromEntries(Object.entries(COUNTRY_NAMES).map(([k, n]) => [k, [n, ...(COUNTRY_ALIASES[k] || [])]]));
const REGIONS = ["Africa", "African", "Latin America", "South America", "Southeast Asia", "South-East Asia", "South Asia", "Middle East", "Pacific Island", "Pacific nation", "ASEAN", "Europe", "European Union", "Caribbean"];
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
export function foreignNamed(quote: string, home: string | null) {
  const h = String(home || "").toUpperCase(), excluded = new Set([h, ...(h === "AU" ? ["NZ"] : h === "NZ" ? ["AU"] : [])]);
  if (!h) return false;
  const words = [...Object.entries(COUNTRY_NAMES).filter(([k]) => !excluded.has(k)).flatMap(([k, n]) => [n, ...(COUNTRY_ALIASES[k] || [])]), ...REGIONS];
  return new RegExp(`(^|[^A-Za-z])(${words.map(esc).join("|")})([^A-Za-z]|$)`).test(String(quote || "").replace(/[\u2018\u2019]/g, "'"));
}
// Each quote must be on the page (letters and digits compared, case and spacing ignored; "..." may join parts of one quote)
const flat = (s: string) => String(s || "").toLowerCase().normalize("NFKD").replace(/[^a-z0-9]+/g, "");
// v0.43.0 (23 Oct 2026, Platform Admin 19:27 "Lets test openrouter where it goes bottleneck"): every OpenRouter call of a worker call is
// counted (answered, rate-limited 429, server error, other error, timed out) with its time, and the summary is returned with the call,
// so the database and the Task manager show where OpenRouter starts to push back.
// v0.22.1: stored copies are gzip (course pages) or plain (contact page snapshots); read either. v0.79.0: one loader for enrich_ai and aer_v2_shadow
// deno-lint-ignore no-explicit-any
function checkWebsiteUpload(error: { message: string } | null) {
  if (!error || error.message === "The resource already exists" ||
      ("statusCode" in error && String(error.statusCode) === "409")) return;
  throw error;
}

async function readEvidenceCopy(c: any, path: string): Promise<string> {
  const { data, error } = await c.storage.from("evidence").download(path); if (error || !data) throw Error(error?.message || "missing");
  const buf = new Uint8Array(await data.arrayBuffer());
  if (buf[0] === 0x1f && buf[1] === 0x8b) return await new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream("gzip"))).text();
  return new TextDecoder().decode(buf);
}
function orStats() {
  const ms: number[] = []; const c = { calls: 0, ok: 0, http429: 0, http5xx: 0, other: 0, timeout: 0 };
  return {
    async fetch(url: string, init: RequestInit): Promise<Response> {
      const t = Date.now(); c.calls++;
      try {
        const r = await fetch(url, init); ms.push(Date.now() - t);
        if (r.ok) c.ok++; else if (r.status === 429) c.http429++; else if (r.status >= 500) c.http5xx++; else c.other++;
        return r;
      } catch (e) { ms.push(Date.now() - t); if (e instanceof Error && /timed? ?out|abort/i.test(e.name + e.message)) c.timeout++; else c.other++; throw e }
    },
    summary() { const s = [...ms].sort((a, b) => a - b); const q = (p: number) => s.length ? s[Math.min(s.length - 1, Math.floor(p * s.length))] : 0; return { ...c, ms_p50: q(0.5), ms_p95: q(0.95), ms_max: s.length ? s[s.length - 1] : 0 } },
  };
}
// v0.33.0: the narrow re-check of a held scholarship page (who may apply, value), with the exact sentence for each
export function scholarshipRecheckRequest(model: string, p: { name: string; provider: string; url: string; title: string; h1: string; text: string }, maxTokens = 800) {  // v0.54.0 (W32): the answer limit is a setting (answer.ts); the default is the value fixed here before
  return {
    model, temperature: 0, max_tokens: maxTokens, usage: { include: true }, provider: { data_collection: "deny", require_parameters: true },
    response_format: { type: "json_schema", json_schema: { name: "scholarship_recheck", strict: true, schema: { type: "object", additionalProperties: false,
      required: ["audience", "audience_quote", "value_stated", "value_quote"],
      properties: { audience: { type: "string", enum: ["international", "both", "domestic", "not_stated"] }, audience_quote: { type: "string" },
                    value_stated: { type: "boolean" }, value_quote: { type: "string" } } } } },
    messages: [
      { role: "system", content: "You check one scholarship page for a course search site for international students. Answer only from the page text. Copy sentences exactly as they appear on the page; do not shorten or rephrase them." },
      { role: "user", content: `Scholarship: ${p.name || "(as named on the page)"}\nUniversity: ${p.provider}\nPage: ${p.url}\nTitle: ${p.title}\nHeading: ${p.h1}\n\n1. Who may apply? "international" if the page says international students (or overseas, student visa holders) may apply; "domestic" if it is only for citizens, permanent residents, domestic or humanitarian visa holders; "both" if it says both; "not_stated" if the page does not say. Copy the one sentence that says it into audience_quote ("" if not stated).\n2. Does the page state what the scholarship is worth (an amount, a percentage or full tuition)? Copy that sentence into value_quote ("" if not stated).\n\n${fenceUntrusted("page text", p.text)}` },
    ],
  };
}
export function judgeScholarshipRecheck(a: any, page: string) {
  const P = flat(page);
  const on = (q: string) => { const parts = String(q || "").split(/\s*(?:\.\.\.|…)\s*/).map(flat).filter((x) => x.length >= 6); return parts.length > 0 && parts.every((x) => P.includes(x)) };
  const aq = String(a?.audience_quote || ""), vq = String(a?.value_quote || "");
  const audienceProven = a?.audience !== "not_stated" && on(aq) && (["international", "both"].includes(a?.audience) ? INTL_WORDS.test(aq) && !scholarshipIntlNegated(aq) : a?.audience === "domestic" ? DOM_WORDS.test(aq) : false);  // s1382: an exclusion never proves international
  const valueProven = !!a?.value_stated && on(vq) && /\d|full tuition|tuition fees? (?:waiver|in full)|100 ?%/i.test(vq);
  const intl = audienceProven && ["international", "both"].includes(a?.audience);
  // v0.33.1: a sentence that is on the page but does not name international students (asylum seeker, housing, school-leaver awards) is
  // read as "international students not mentioned", the same as no sentence at all
  const notNamed = a?.audience === "not_stated" || (["international", "both"].includes(a?.audience) && on(aq) && !INTL_WORDS.test(aq));
  const recommendation = audienceProven && a?.audience === "domestic" ? "not_for_international"
    : intl && valueProven ? "international_check_and_publish"
    : intl ? "international_value_unclear"
    : notNamed ? "audience_not_stated" : "unsettled";
  const why = recommendation === "not_for_international" ? "The page says it is for domestic students only; do not publish."
    : recommendation === "international_check_and_publish" ? "The page names international students and states the value; check and publish."
    : recommendation === "international_value_unclear" ? "The page names international students but the value is not stated clearly; check the value before publishing."
    : recommendation === "audience_not_stated" ? "The page does not say international students may apply; do not publish unless you know otherwise."
    : "The re-check could not prove who it is for; decide from the page.";
  return { recommendation, why, audience: a?.audience ?? null, audience_quote: aq.slice(0, 600), audience_proven: audienceProven, value_quote: vq.slice(0, 600), value_proven: valueProven };
}
export function checkScholarshipAnswer(a: any, page: string, home: string | null = null) {
  const P = flat(page);
  const on = (q: string) => { const parts = String(q || "").split(/\s*(?:\.\.\.|…)\s*/).map(flat).filter((x) => x.length >= 6); return parts.length > 0 && parts.every((x) => P.includes(x)) };
  // only the numbers the value's kind uses are checked (a model may also fill fields the kind does not use; they are not applied):
  // a percentage or an amount must be in the value quote; each tier's number must be somewhere on the page
  const isNum = (x: any) => typeof x === "number" && isFinite(x), digits = (n: number) => [String(n).replace(/\.0+$/, ""), String(Math.round(n))];
  const inText = (n: number, t: string) => digits(n).some((d) => t.includes(d));
  const v = a?.value || {}, vq = flat(v.quote);
  const valueOk = on(v.quote) && (v.kind === "percentage" ? isNum(v.percentage) && inText(v.percentage, vq)
    : v.kind === "fixed_amount" ? isNum(v.amount) && inText(v.amount, vq)
    : v.kind === "tiers" ? ((v.tiers || []) as any[]).length > 0 && ((v.tiers || []) as any[]).every((t) => [t?.percentage, t?.amount].some(isNum) && [t?.percentage, t?.amount].filter(isNum).every((n: number) => inText(n, P)))
    : false);
  return {
    name: !!a?.name && (P.includes(flat(a.name)) || on(a.name_quote)),
    // v0.20.2 (11 Oct 2026): the quote must itself say who it is for (a quote that is only on the page proved nothing: "open to both
    // full-time and part-time students" was read as international and domestic); international or both needs international wording,
    // domestic needs domestic wording
    // s1382 (S2-Build, 29 Nov 2026, Kangan Mick Young): a quote that names international students only to exclude them ("Not valid for International students")
    // never proves international or both (sch-audience.ts scholarshipIntlNegated); domestic is unchanged
    audience: a?.audience !== "not_stated" && on(a?.audience_quote) && (["international", "both"].includes(a?.audience) ? (INTL_WORDS.test(String(a?.audience_quote || "")) || foreignNamed(a?.audience_quote, home)) && !scholarshipIntlNegated(a?.audience_quote)
      : a?.audience === "domestic" ? DOM_WORDS.test(String(a?.audience_quote || "")) : false),
    offered: a?.offered !== "not_stated" && on(a?.offered_quote),
    value: v.kind === "full_tuition" ? on(v.quote) : valueOk,
    // s1382: the proven amount or percentage is printed as a ceiling ("up to the value of $500"); recorded for the writer (award_value_is_maximum), never inferred
    value_is_maximum: (v.kind === "fixed_amount" || v.kind === "percentage") && valueOk && scholarshipValueIsMaximum(v.quote),
    levels: (a?.levels || []).length > 0 && on(a?.levels_quote),
    courses_found: ((a?.courses || []) as string[]).filter((x) => flat(x).length >= 6 && P.includes(flat(x))).slice(0, 80),
    courses_not_found: ((a?.courses || []) as string[]).filter((x) => !(flat(x).length >= 6 && P.includes(flat(x)))).slice(0, 40),
    dates: !!(a?.open_date || a?.close_date) && on(a?.dates_quote),
  };
}
// v0.21.0 (12 Oct 2026, fix 3): a university's central page (English language policy or academic calendar) read with a pinned model when
// the rule parser found nothing. The answer has the rule parser's shape so the same approval applies; nothing is applied here.
const CENTRAL_AI_PROMPT: Record<string, string> = {
  english_policy: "You read one university web page about English language requirements for admission. Report the default IELTS Academic requirement for international applicants to undergraduate coursework, to postgraduate coursework and to higher degree by research (research masters and doctorates) courses, as stated on the page. Give the overall score and, if stated, the minimum score in each band. For each, copy one exact sentence or table row from the page that contains the scores (quote). Use null for a level the page does not state, and never infer a score from another test or another page. If the page gives scores only by course or faculty, set by_course to true and leave the levels null.",
  intake_calendar: "You read one university web page with academic dates. Report the month each study period (Semester 1, Semester 2, Trimester 1, Term 3 and similar) starts, with the year if stated, and copy the exact row or sentence from the page that gives that start date (quote). Leave out exams, census dates, holidays and end dates. Return an empty list if the page gives no start dates.",
};
export function centralAiRequest(model: string, kind: string, p: { provider: string; url: string; text: string }, maxTokens = 1500) {  // v0.54.0 (W32): the answer limit is a setting (answer.ts); the default is the value fixed here before
  const lvl = { type: ["object", "null"], additionalProperties: false, required: ["ielts_overall", "ielts_min_band", "quote"],
    properties: { ielts_overall: { type: ["number", "null"] }, ielts_min_band: { type: ["number", "null"] }, quote: { type: "string" } } };
  const schema = kind === "english_policy"
    ? { type: "object", additionalProperties: false, required: ["undergraduate", "postgraduate", "research", "by_course"], properties: { undergraduate: lvl, postgraduate: lvl, research: lvl, by_course: { type: "boolean" } } }
    : { type: "object", additionalProperties: false, required: ["periods"], properties: { periods: { type: "array", items: { type: "object", additionalProperties: false, required: ["period", "month", "year", "quote"],
        properties: { period: { type: "string" }, month: { type: "integer" }, year: { type: ["integer", "null"] }, quote: { type: "string" } } } } } };
  return { model, temperature: 0, max_tokens: maxTokens, provider: { data_collection: "deny", require_parameters: true },
    response_format: { type: "json_schema", json_schema: { name: kind, strict: true, schema } },
    messages: [{ role: "system", content: CENTRAL_AI_PROMPT[kind] }, { role: "user", content: `University: ${p.provider}\nPage address: ${p.url}\n\n${fenceUntrusted("page text", p.text)}` }] };
}
const MONTHS_RE = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];
// the answer, in the rule parser's shape, keeping only what its quote proves
export function centralAiParsed(kind: string, a: any, page: string, parser: string) {
  const P = flat(page), on = (q: string) => flat(q).length >= 6 && P.includes(flat(q));
  const has = (n: number, q: string) => [String(n), String(n).replace(/\.0$/, ""), n.toFixed(1)].some((d) => String(q || "").includes(d));
  if (kind === "english_policy") {
    const out: Record<string, unknown[]> = {}, dropped: string[] = [];
    for (const lv of ["undergraduate", "postgraduate", "research"]) {
      const x = a?.[lv]; if (!x || typeof x.ielts_overall !== "number") continue;
      if (!on(x.quote) || !has(x.ielts_overall, x.quote)) { dropped.push(lv); continue }
      const band = typeof x.ielts_min_band === "number" && has(x.ielts_min_band, x.quote) ? x.ielts_min_band : null;
      out[lv] = [{ test_code: "IELTS", overall_score: x.ielts_overall, component_scores: band == null ? {} : { reading: band, writing: band, speaking: band, listening: band }, quote: String(x.quote).slice(0, 400) }];
    }
    const style = Object.keys(out).length ? "level_default" : a?.by_course ? "course_specific" : "none";
    return { parser, style, defaults: out, exceptions: [], named: [], caveats: ["read_by_ai", ...(dropped.length ? ["unproven_" + dropped.join("_")] : [])], signals: a?.by_course ? ["course_specific"] : [], conflicts: [] };
  }
  const found: Record<string, { months: Set<number>; years: Set<number>; quotes: string[] }> = {};
  for (const x of (a?.periods || []) as any[]) {
    const m = Number(x?.month); if (!(m >= 1 && m <= 12) || !on(x?.quote) || !String(x.quote).toLowerCase().includes(MONTHS_RE[m - 1])) continue;
    const key = String(x.period || "").toLowerCase().replace(/\s+/g, " ").trim().slice(0, 40); if (!key) continue;
    const f = found[key] ||= { months: new Set(), years: new Set(), quotes: [] };
    f.months.add(m); if (Number.isInteger(x.year)) f.years.add(x.year); if (f.quotes.length < 3) f.quotes.push(String(x.quote).slice(0, 300));
  }
  return { parser, periods: Object.entries(found).map(([period, f]) => ({ period, months: [...f.months].sort((p, q) => p - q), years: [...f.years].sort(), quotes: f.quotes })) };
}
const BUDGET_MS = 110_000; const ENTRY_FIRST_MODEL_TIMEOUT_MS = 40_000;  // fixed: API time-out of the first model on one entry_matrices slice (s1085), so the next model fits in BUDGET_MS
// v1.0.19 (s674): the AER v3 evaluation answers in a background task, so one call may wait longer than the 150 s request idle time-out
const AER_V3_EVAL_BUDGET_MS = 360_000;  // fixed: a background task stays inside the 400 s wall clock of a paid-plan worker, with a margin to record the answers
const AER_V3_EVAL_CALL_MS = 180_000;  // fixed: API time-out of one evaluation call (Platform Admin 18 Nov 2026 20:53, s674; was 90 s)
const AER_V3_EVAL_TASK_MAX = 8;  // fixed: CPU guard, examples one background task starts (the 2 s CPU limit of a request; "CPU Time exceeded" on 18 Nov 2026 21:26 with 50 pages queued)
// v0.78.0: a version 3 scholarship extraction answers a long structured object; 16 of 52 reads after v0.77.1 were cut by the 60 s abort while the
// answer was arriving (read as "no choices"). fixed: API time-out of one version 3 call; such a call starts only in the first 20 s of a worker call
const SCH_V3_TIMEOUT_MS = 90_000;
const j = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "content-type": "application/json" } });

// v0.32.0: the page text compared between reads (spacing left out; htmlToText already leaves out scripts and styles)
const normText = (t: string) => String(t || "").replace(/\s+/g, " ").trim();
async function sha256(b: Uint8Array) { return [...new Uint8Array(await crypto.subtle.digest("SHA-256", b))].map((x) => x.toString(16).padStart(2, "0")).join("") }
async function gzip(s: string | Uint8Array) { const cs = new CompressionStream("gzip"); const w = cs.writable.getWriter(); w.write(typeof s === "string" ? new TextEncoder().encode(s) : s); w.close(); return new Uint8Array(await new Response(cs.readable).arrayBuffer()) }
// v0.40.8: the newest year of the same page that the page links to (a parameter named for the year with a later 4-digit year,
// every other parameter of the page's own address unchanged); null when there is none
export function newestVersionUrl(html: string, url: string): string | null {
  let base: URL; try { base = new URL(url) } catch { return null }
  const yearKey = (k: string) => /year/i.test(k), loose = (k: string) => /(year|term|clear|session|semester)/i.test(k);
  const ownYear = [...base.searchParams].filter(([k, v]) => yearKey(k) && /^20\d\d$/.test(v)).map(([, v]) => Number(v))[0] ?? new Date().getUTCFullYear();
  let best: { url: string; year: number } | null = null;
  // v0.40.9: the "newer version" link may sit inside escaped markup (&lt;a href=&quot;...&quot;&gt;) or a page item, so entities and
  // escaped slashes are undone first and every same-path address with a query is looked at, not only href attributes
  let doc = html;
  for (let i = 0; i < 2; i++) doc = doc.replace(/&quot;|&#34;|&#x22;/gi, '"').replace(/&#x2F;|&#47;/gi, "/").replace(/&amp;/gi, "&").replace(/\\\//g, "/").replace(/\\u0026/gi, "&");
  for (const m of doc.matchAll(/(?:https?:\/\/[^\s"'<>\\]+)?\/[^\s"'<>\\?]*\?[^\s"'<>\\#]+/gi)) {
    let u: URL; try { u = new URL(m[0], base) } catch { continue }
    if (u.origin !== base.origin || u.pathname !== base.pathname) continue;
    const yr = [...u.searchParams].filter(([k, v]) => yearKey(k) && /^20\d\d$/.test(v)).map(([, v]) => Number(v))[0];
    if (!yr || yr <= ownYear) continue;
    if ([...base.searchParams].some(([k, v]) => !loose(k) && u.searchParams.get(k) !== v)) continue;
    if (!best || yr > best.year) best = { url: u.toString(), year: yr };
  }
  return best?.url || null;
}
async function pool<T>(items: T[], n: number, f: (x: T) => Promise<void>) { let i = 0; await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => { while (i < items.length) await f(items[i++]) })) }


async function fetchText(url: string, ms = 15000) {
  const r = await fetch(url, { headers: { "user-agent": UA, accept: "application/xml,text/xml,text/plain,*/*" }, redirect: "follow", signal: AbortSignal.timeout(ms) });
  if (!r.ok) return "";
  if (/\.gz($|\?)/i.test(url) || /gzip/i.test(r.headers.get("content-type") || "")) {
    try { return await new Response(r.body!.pipeThrough(new DecompressionStream("gzip"))).text() } catch { return "" }
  }
  return await r.text();
}
const coursePri = (u: string) => /course|program|study|handbook|degree|qualification/i.test(u) ? 0 : /page|post/i.test(u) ? 1 : 2;
const scholarshipPri = (u: string) => /scholar|award|bursar|grant/i.test(u) ? 0 : /study|international|page|content/i.test(u) ? 1 : 2;
async function siteMapUrls(origin: string, deadline: number, pri: (u: string) => number = coursePri) {
  const robots = await fetchText(origin + "/robots.txt", 8000).catch(() => "");
  const queue = [...robots.matchAll(/^\s*sitemap:\s*(\S+)/gim)].map((m) => m[1]);
  if (!queue.length) queue.push(origin + "/sitemap.xml", origin + "/sitemap_index.xml");
  const seen = new Set<string>(), urls = new Set<string>();
  let files = 0;
  while (queue.length && files < 60 && urls.size < 60000 && Date.now() < deadline) {
    const sm = queue.shift()!; if (seen.has(sm)) continue; seen.add(sm); files++;
    const xml = await fetchText(sm).catch(() => "");
    const locs = [...xml.matchAll(/<loc>\s*(?:<!\[CDATA\[)?\s*([^<\]\s]+)/gi)].map((m) => m[1].replace(/&amp;/g, "&"));
    if (/<sitemapindex/i.test(xml)) {
      queue.push(...locs.sort((a, b) => pri(a) - pri(b)));
      queue.sort((a, b) => pri(a) - pri(b));
    } else for (const l of locs) urls.add(l);
  }
  return { urls: [...urls], files };
}

// 1 Oct 2026 (Decision 205): fee schedules. A fee row is kept only when the same row carries exactly one course code
// in CRICOS form (6 digits and a check character) and an amount; the basis comes from the column heading (or the line's
// own wording outside tables). Nothing is inferred across rows. The document year is the fee year most often named.
const FEE_CODE = /\b(\d{6}[0-9A-Z])\b/g;
const FEE_HEAD = /fee|tuition|cost|price|aud|\$/i;
const FEE_MONEY = /\$\s?(\d{1,3}(?:,\d{3})+|\d{4,6})(?:\.\d{2})?/g;
function feeBasis(label: string) {
  const l = label.toLowerCase();
  if (/total|whole|full course|entire|course fee \(total\)/.test(l)) return "total_indicative";
  if (/semester/.test(l)) return "per_semester";
  if (/trimester/.test(l)) return "per_trimester";
  if (/annual|per year|yearly|p\.a\.|per annum|eftsl|full[- ]time|1st year|first year|\b20\d\d\b/.test(l)) return "annual";
  return "";
}
function feeDocYear(text: string) {
  const n = new Map<number, number>();
  for (const m of text.matchAll(/\b(202[5-9])\b/g)) n.set(+m[1], (n.get(+m[1]) || 0) + 1);
  return [...n.entries()].sort((a, b) => b[1] - a[1] || b[0] - a[0])[0]?.[0] ?? null;
}
// Fee schedule documents linked from a fee page (usually PDFs): links on the provider's own site whose text or address
// mentions fees or tuition. Newest year first, at most 4.
export function feeLinks(md: string, pageUrl: string) {
  let base: URL; try { base = new URL(pageUrl) } catch { return [] }
  const root = base.hostname.replace(/^www\./, "").split(".").slice(-3).join(".");
  const out = new Map<string, number>();
  for (const m of md.matchAll(/\[([^\]]{0,200})\]\((\S+?)(?:\s+"[^"]*")?\)/g)) {
    let u: URL; try { u = new URL(m[2], base) } catch { continue }
    if (!/^https?:$/.test(u.protocol) || !(u.hostname === root || u.hostname.endsWith("." + root))) continue;
    const text = `${m[1]} ${decodeURIComponent(u.pathname)}`;
    if (!/\.pdf$/i.test(u.pathname) || !/fee|tuition/i.test(text) || /domestic|csp|commonwealth|refund|policy|procedure|form/i.test(text)) continue;
    u.hash = "";
    const y = Math.max(0, ...[...text.matchAll(/\b(202[5-9])\b/g)].map((x) => +x[1]));
    out.set(u.toString(), Math.max(out.get(u.toString()) ?? 0, y));
  }
  return [...out.entries()].sort((a, b) => b[1] - a[1]).slice(0, 4).map(([url, year]) => ({ url, year: year || null }));
}
export function parseFeeRows(md: string) {
  const year = feeDocYear(md);
  const out: { course_code: string; amount: number; basis: string; fee_year: number | null; column_label: string; row_text: string }[] = [];
  // lastFee: the last heading row that named a fee basis. A schedule split across pages (PDFs) continues in tables whose
  // first row is a course row, not a heading; such a table takes lastFee when it has the same number of columns.
  let header: string[] = [], lastFee: string[] = [], tableRows = 0;
  for (const raw of md.split("\n")) {
    const line = raw.trim();
    if (!line) { header = []; continue }
    const codes = [...new Set([...line.matchAll(FEE_CODE)].map((m) => m[1]))];
    if (line.startsWith("|")) {
      const cells = line.split("|").slice(1, -1).map((x) => x.trim());
      if (cells.every((x) => /^:?-{2,}:?$/.test(x) || x === "")) continue;
      const money = cells.map((x) => [...x.matchAll(FEE_MONEY)].map((m) => Number(m[1].replace(/,/g, ""))));
      if (!codes.length && money.every((m) => !m.length)) {
        // a section row inside a table ("| FACULTY OF HEALTH |  |  |") does not replace a heading row that named fees
        if (!header.some((x) => FEE_HEAD.test(x))) header = cells;
        if (cells.some((x) => feeBasis(x))) lastFee = cells;
        continue;
      }
      tableRows++;
      if (codes.length !== 1) continue;
      const head = header.some((x) => FEE_HEAD.test(x)) ? header : (lastFee.length === cells.length ? lastFee : []);
      money.forEach((ms, i) => {
        if (ms.length !== 1) return;
        const label = head[i] || "";
        const basis = feeBasis(label);
        if (!basis) return;
        out.push({ course_code: codes[0], amount: ms[0], basis, fee_year: (label.match(/\b(202[5-9])\b/) ? +label.match(/\b(202[5-9])\b/)![1] : year), column_label: label.slice(0, 120), row_text: line.slice(0, 500) });
      });
    } else if (codes.length === 1) {
      const ms = [...line.matchAll(FEE_MONEY)].map((m) => Number(m[1].replace(/,/g, "")));
      const basis = feeBasis(line);
      if (ms.length === 1 && basis) out.push({ course_code: codes[0], amount: ms[0], basis, fee_year: year, column_label: "", row_text: line.slice(0, 500) });
    }
  }
  const seen = new Set<string>();
  const rows = out.filter((r) => r.amount >= 1000 && r.amount <= 200000 && !seen.has(`${r.course_code}|${r.amount}|${r.basis}`) && (seen.add(`${r.course_code}|${r.amount}|${r.basis}`), true));
  return { rows, summary: { fee_year: year, table_rows: tableRows, codes_seen: new Set([...md.matchAll(FEE_CODE)].map((m) => m[1])).size, rows: rows.length } };
}

// v0.46.0 (R1 Q3, 24 Oct 2026): every call ends with one ledger row (public.svc_worker_report_v1): the mode, the HTTP status, the
// call time and the answer body, from which the database counts items, successes and failures and keeps the tally. A call with no mode
// (a refused nonce, a non-POST) is not a worker call and writes nothing. The report never changes the answer: it is sent after it is built
// and any failure to write it is ignored.
Deno.serve(async (req) => { console.log(JSON.stringify({ run_id: req.headers.get("x-run-id"), fn: "coverage-sweep" }));  // s1579 (DR-1): x-run-id first, so a runtime kill (546) joins to its run
  const tStart = Date.now();
  const modeOf = await req.clone().json().then((b) => String(b?.mode || "")).catch(() => "");
  resetKeyStop();  // v1.0.3: a key limit refusal stops the rest of the worker call that met it
  // v1.0.5: each AI attempt is written as it completes (cascade.ts flushAiTrace); an error answer leaves the rows for the end-of-call write below
  const cw = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  traceStats.written = 0; traceStats.kept_for_end = 0; traceStats.uncertain = 0;
  setTraceWriter(async (rows) => { const { error } = await cw.rpc("svc_ai_model_answered_v1", { p_source: null, p_source_id: null, p_model: null, p_attempts: rows, p_worker: WORKER }); if (error) throw error });
  const res = await handle(req);
  await flushAiTrace().catch(() => {});
  setTraceWriter(null);
  // v1.0.3: a key limit refusal is recorded at once (source refusal), so security.ai_route_v1 holds AI work until a reading of the key
  // (job openrouter-balance, GET /api/v1/key) shows room again; the record never fails a call
  const ks = keyStopped();
  if (ks) {
    try {
      const ck = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
      const f = keyLimitFigures(ks.why);
      await ck.rpc("svc_openrouter_key_record_v1", { p_source: "refusal", p_payload: { http: ks.status, message: ks.why, at: ks.at, mode: modeOf, used_usd: f.used_usd, limit_usd: f.limit_usd,
        limit_remaining: f.used_usd != null && f.limit_usd != null ? Math.max(0, f.limit_usd - f.used_usd) : 0, worker: WORKER } });
    } catch { /* the record never fails a call */ }
  }
  try {  // round 4: every model call attempt of this call is kept (pipeline.ai_invocations); the trace never fails a call
    const attempts = takeAiTrace();
    if (attempts.length) {
      const ct = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
      await ct.rpc("svc_ai_model_answered_v1", { p_source: null, p_source_id: null, p_model: null, p_attempts: attempts, p_worker: WORKER });
    }
  } catch { /* the trace never fails a call */ }
  if (modeOf && res.headers.get("x-cf-stream") !== "1") {  // s674: a streamed answer is not read here (reading it would hold the stream back)
    try {
      const body = await res.clone().json().catch(() => null);
      if (body && typeof body === "object") {
        const cr = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
        await cr.rpc("svc_worker_report_v1", { p_mode: modeOf, p_status: res.status, p_ms: Date.now() - tStart, p_body: body, p_worker: WORKER });
      }
    } catch { /* the ledger never fails a call */ }
  }
  return res;
});

async function handle(req: Request): Promise<Response> {
  const t0 = Date.now();
  if (req.method !== "POST") return j({ error: "POST required", workerVersion: VERSION }, 405);
  const c = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const rpc = async (fn: string, args: Record<string, unknown>) => { const { data, error } = await c.rpc(fn, args); if (error) throw Error(`${fn}: ${error.message}`); return data };  const byEntryRules = entryRulesByProvider(async (p, k) => ((await rpc("svc_reader_rule_v1", { p_provider: p, p_provider_cricos: null, p_field: "aer", p_key: k })) as any)?.value ?? null);  // v7.2 close item 5
  // v1.0.3: the items an OpenRouter key limit refusal stopped go back to their queue as waiting, with their try given back and the cost of any
  // earlier attempt kept (public.svc_ai_key_limit_release_v1); nothing about them is recorded as a failure of the item or the page
  const keyRelease = (queue: string, items: { id: unknown; cost?: unknown }[]) => items.length
    ? rpc("svc_ai_key_limit_release_v1", { p_queue: queue, p_items: items.map((x) => ({ id: String(x.id), cost: Number(x.cost) || 0 })), p_reason: String(keyStopped()?.why || KEY_LIMIT_MARK).slice(0, 300) })
    : Promise.resolve(null);
  try {
    const nonce = (req.headers.get("x-cf-run-nonce") || "").trim();
    const { data: ok } = nonce ? await c.rpc("svc_pilot_consume_nonce", { p_function: "coverage-sweep", p_nonce: nonce }) : { data: false };
    if (!ok) return j({ error: "valid one-time Pilot nonce required", workerVersion: VERSION }, 401);
    const body = await req.json().catch(() => ({}));
    const mode = String(body.mode || "");
    // gold1-fix item 10: the entry readers' minimum and grade-scale patterns are the global reader rules aer.minimum_patterns and
    // aer.grade_scale_patterns, read once a call (no rule row: no minimum is read, a gap); never a list written into reader code
    if (/^(?:aer_|entry_|struct_)/.test(mode)) {
      const rule = async (k: string) => ((await rpc("svc_reader_rule_v1", { p_provider: null, p_provider_cricos: null, p_field: "aer", p_key: k }).catch(() => null)) as any)?.value ?? null;
      entryMinimumsUse(await rule("minimum_patterns"), await rule("grade_scale_patterns"));
    }
    if (mode === "website_registry") {
      const attempt = String(body.attempt || "");
      const ticket = String(body.ticket || "");
      const provider = await rpc("svc_website_registry_input_v1", { p_attempt: attempt, p_ticket: ticket });
      if (!provider) return j({ ok: false, reason: "No collecting discovery attempt" }, 409);
      const read = async (url: string) => {
        const response = await fetch(url, { redirect: "error", headers: { accept: "application/json", "user-agent": UA }, signal: AbortSignal.timeout(provider.timeout_ms) });
        if (!response.ok || !response.body) throw Error("Registry HTTP " + response.status);
        const reader = response.body.getReader();
        const decoder = new TextDecoder("utf-8", { fatal: true });
        const chunks: string[] = [];
        let size = 0;
        try {
          for (;;) {
            const { done, value } = await reader.read();
            if (done) break;
            size += value.byteLength;
            if (size > provider.max_bytes) throw Error("Website registry response exceeds the configured byte limit");
            chunks.push(decoder.decode(value, { stream: true }));
          }
          return chunks.join("") + decoder.decode();
        } finally {
          await reader.cancel().catch(() => undefined);
        }
      };
      const store = async (authority: string, url: string, response: string, candidates: unknown[]) => {
        const bytes = new TextEncoder().encode(response);
        const sha = [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))].map(x => x.toString(16).padStart(2, "0")).join("");
        const path = "layer2/website-discovery/" + provider.provider_id + "/" + sha + ".json";
        const saved = await c.storage.from("evidence").upload(path, bytes, { contentType: "application/json", upsert: false });
        checkWebsiteUpload(saved.error);
        return await rpc("svc_website_registry_evidence_v1", { p_attempt: attempt, p_ticket: ticket, p_authority: authority, p_url: url,
          p_sha: sha, p_bytes: bytes.length, p_candidates: candidates });
      };
      for (const file of provider.register_files) {
        const { data, error } = await c.storage.from("evidence").download(file.path);
        if (error || !data || data.size > provider.max_bytes) throw Error("Stored national register missing or exceeds its size limit");
        const bytes = new Uint8Array(await data.arrayBuffer());
        if ((await sha256(bytes)) !== file.sha) throw Error("National register evidence hash differs");
        const source = new TextDecoder().decode(bytes);
        let addresses: string[];
        if (file.format === "cricos_csv") addresses = nationalRegisterWebsites(source, file, scanRows);
        else if (file.format === "ircc_html") addresses = dliRegisterWebsites(source, file.code).filter((url): url is string => typeof url === "string");
        else if (file.format === "nzqa_json") {
          const batch = JSON.parse(source);
          const entries = Array.isArray(batch) ? batch : batch?.providers;
          if (!Array.isArray(entries)) throw Error("NZQA register has no provider batch");
          addresses = [...new Set(nzqaReferenceRecords(entries).filter(row => row.x.provider_code === file.code)
            .map(row => row.x.website).filter(url => /^https:\/\//i.test(url)))];
        } else throw Error("Unrecognised website register format");
        for (const address of addresses.length ? addresses : [null]) await rpc("svc_website_register_host_v1", { p_attempt: attempt, p_ticket: ticket,
          p_evidence: file.id, p_scheme: file.scheme, p_code: file.code, p_url: address });
      }
      const ror = await readRorAffiliation(provider.name, provider.country, read);
      const evidence = [await store("ror", ror.url, ror.response, ror.candidates)];
      const candidate = ror.candidates[0];
      const linked = new Set<string>(candidate?.wikidata || []);
      let entities = [...linked];
      if (entities.length === 0) {
        const search = await searchWikidataNames(provider.name, provider.max_candidates, read);
        evidence.push(await store("wikidata", search.url, search.response, []));
        entities = search.ids;
      }
      for (const entity of entities.slice(0, provider.max_candidates)) {
        const identity = linked.has(entity) ? { property: "P6782", value: candidate.identifier.split("/").at(-1) } : { name: provider.name };
        const result = await readWikidataWebsite(entity, provider.country, identity, read);
        for (const [index, record] of result.evidence.entries()) {
          evidence.push(await store("wikidata", record.url, record.response, index === 0 ? result.candidates : []));
        }
      }
      const complete = await rpc("svc_website_registry_complete_v1", { p_attempt: attempt, p_ticket: ticket });
      return j({ ok: complete === true, attempt, evidence }, complete ? 200 : 409);
    }

    const fc = await rpc("svc_coverage_firecrawl", {});
    let fcRemaining = fc?.budget_status?.allowed === false ? 0 : Math.max(0, Number(fc?.budget_status?.remaining_units ?? 0) - Number(fc?.budget_status?.stop_at_remaining_units ?? 0));
    const fcHeaders = { authorization: `Bearer ${fc?.secret}`, "content-type": "application/json" };
    // v0.21.7 (CF-247 v2.15.269, Platform Admin 13 Oct 2026: "Bring all controls to UI ... in future it's not getting hard coded"): the proxy, site
    // map sizes and search result counts are settings (Toolsets & limits › Firecrawl), read once per call. The second argument is only used if the
    // setting cannot be read.
    const ws: Record<string, unknown> = (await rpc("svc_worker_settings_v1", {}).catch(() => ({}))) || {};
    const wsNum = (k: string, d: number) => { const n = Number(ws[k]); return Number.isFinite(n) && n > 0 ? n : d; };
    // v1.0.84 (s1533, design section 7.3): fee_ai, provider_description and enrich_ai start no new item after the soft stop (55,000 ms default),
    // so each call settles well inside the 120 s limits; calls already started keep their own deadline.
    const SOFT_STOP_MS = Math.min(BUDGET_MS - 25000, wsNum("reading.worker_soft_stop_ms", 55000));
    // v1.0.0 (Platform Admin 15 Nov 2026 00:23): readers take Firecrawl's own markdown of a stored page when it was kept (<name>.md.gz, worker
    // v0.99.0 on) and setting reading.markdown_input is 1; otherwise, and whenever the markdown file is missing or unreadable, the stored HTML is
    // converted as before (lean-md-v2 / mainText). Ships off: switching it on is the Platform Admin's step.
    const MD_INPUT = Number(ws["reading.markdown_input"]) === 1;
    const storedMarkdown = async (path: string | null | undefined): Promise<string | null> => {
      if (!MD_INPUT || !path || !/\.html\.gz$/.test(String(path))) return null;
      try { const t = await readEvidenceCopy(c, String(path).replace(/\.html\.gz$/, ".md.gz")); return t.trim().length >= 200 ? t : null } catch { return null }  // fixed: a markdown file with almost nothing in it is not a page
    };
    // v1.0.0 (self-improving cascade): the models each service has in cooldown (job ai-model-health); empty unless ai.health_reorder_on is 1.
    // Read once per worker call; a failed read leaves every cascade in its own order.
    setCooling(null);
    if (/(_ai|ai_|aer|lean_qualify|provider_description|scholarship|ops_diagnose|central|fee|entry|enrich|match)/.test(mode)) {
      await rpc("svc_ai_model_health_v1", {}).then((h: any) => setCooling(h?.cooling)).catch(() => setCooling(null));
    }
    // v0.92.0 (CF-247 Lean AI Input Phase 1b step 2, G2): the section selector's sizes are settings (Settings › Pipeline settings, Enrich fields),
    // the same for the offline recall check and the shadow beside live reads; SECTION_DEFAULTS is used only if a setting cannot be read.
    const SEC_OPT = { section_max_chars: wsNum("reading.section_max_chars", SECTION_DEFAULTS.section_max_chars),
      neighbour_max_chars: wsNum("reading.section_neighbour_chars", SECTION_DEFAULTS.neighbour_max_chars), intro_blocks: wsNum("reading.section_intro_blocks", SECTION_DEFAULTS.intro_blocks) };
    // an on/off setting: 0 is off (wsNum treats 0 as unset, so switches are read directly)
    const wsOn = (k: string, d: 0 | 1) => { const n = Number(ws[k] ?? d); return Number.isFinite(n) ? n > 0 : d > 0; };
    // s1125 (Admin #1063, P0 AER preprocessing): the course entry read's input, one function for every entry read (entryRead: scheduled, on demand,
    // batch) and its qualification (lean_qualify): with reading.course_entry_sections_on the existing selector's entry-requirement blocks when it
    // shows a likely signal, otherwise the whole text (course-entry.ts courseEntryInput). A page whose lean text is longer than
    // reading.selection_shadow_max_chars is not selected (the selector's CPU bound inside a paid read) and is read whole.
    const entryInputOf = (raw: string, di: string | null | undefined, whole: string) => {
      const on = wsOn("reading.course_entry_sections_on", 0);
      let sel: { selector: string; blocks: number; chars: number; plain: string; no_selection: boolean; signal: string } | null = null, of: number | null = null;
      if (on) {
        try {
          const lean = leanText(raw);
          if (lean.text.length <= wsNum("reading.selection_shadow_max_chars", 200000)) {
            const ab = aerV3Blocks(lean, di), s = selectSections(ab, "entry_requirements", SEC_OPT);
            sel = { selector: s.selector, blocks: s.blocks, chars: s.chars, plain: s.plain, no_selection: s.no_selection, signal: String(s.signal) }; of = ab.blocks.length;
          }
        } catch { sel = null }
      }
      return courseEntryInput(whole, sel, { on, ofBlocks: of });
    };
    const wsProxy = String(ws.read_proxy ?? "basic").toLowerCase();
    const FC_PROXY = ["basic", "auto", "stealth", "enhanced"].includes(wsProxy) ? wsProxy : "basic";
    // v0.94.0 (R7, CF-247 ingestion validation report 14 Nov 2026): every Firecrawl call of every lane goes through the one client in firecrawl.ts:
    // logged to pipeline.firecrawl_calls with its lane and outcome, and a rendered 4xx/5xx page is never accepted as a read
    // v0.99.0 (Platform Admin 14 Nov 2026): every scrape asks Firecrawl for what its format profile says (Toolsets and limits › Firecrawl ›
    // Format profiles). A set that cannot be read or does not pass the same check the server makes is not used: each lane then sends its own
    // request, as before. On demand (a Run now run, or a provider an open on-demand request covers) always asks for a fresh page.
    const fcProfiles: FcProfiles | null = (() => {
      const P = ws.scrape_profiles, L = ws.scrape_profile_lanes, O = ws.scrape_profile_overrides;
      if (!P || typeof P !== "object" || Array.isArray(P)) return null;
      const all = { version: Number(ws.scrape_profiles_version) || 0, profiles: P as Record<string, ScrapeProfile>, lanes: (L && typeof L === "object" ? L : {}) as Record<string, string>, overrides: (Array.isArray(O) ? O : []) as FcProfiles["overrides"] };
      return checkProfiles(all).length ? null : all;
    })();
    const fcx = fcClient({ headers: fcHeaders, log: (p) => rpc("svc_fc_call_log", { p }), textLen: (h) => htmlToText(h).length, profiles: fcProfiles,
                           fresh: (ctx) => mode === "fc_run" || (ctx.provider_id ? onDemandCovers(ctx.provider_id, "scrape") : false) });
    // v0.99.0: the other formats of an accepted Firecrawl read are kept beside the stored page (same name, .md.gz; a screenshot only when the
    // profile asks for one, kept as received), and the evidence row of that page records them with the request (svc_evidence_formats_attach_v1)
    const SHOT_MAX_BYTES = wsNum("screenshot_max_mb", 15) * 1048576;
    const keepFormats = async (storagePath: string | null, sc: any) => {
      if (!storagePath || !sc?.accepted || !sc.profile) return;
      const base = storagePath.replace(/\.html\.gz$|\.gz$/, ""), files: Record<string, string> = { stored: storagePath };
      if (sc.markdown && !/\.md\.gz$/.test(storagePath)) {
        const p = `${base}.md.gz`;
        const up = await c.storage.from("evidence").upload(p, await gzip(sc.markdown), { contentType: "application/gzip", upsert: true });
        if (!up.error) files.markdown = p;
      }
      if (sc.screenshot) {
        // Firecrawl keeps a screenshot for 24 hours: it is fetched now and kept as received (WebP waits for the separate screenshot checks)
        try {
          const r = await fetch(sc.screenshot, { signal: AbortSignal.timeout(30000) });  // fixed: API time-out
          const ct = (r.headers.get("content-type") || "image/png").split(";")[0];
          const bytes = r.ok && /^image\//.test(ct) ? new Uint8Array(await r.arrayBuffer()) : null;
          if (bytes && bytes.length <= SHOT_MAX_BYTES) {
            const p = `${base}.screenshot.${ct === "image/jpeg" ? "jpg" : ct === "image/webp" ? "webp" : "png"}`;
            const up = await c.storage.from("evidence").upload(p, bytes, { contentType: ct, upsert: true });
            if (!up.error) files.screenshot = p;
          } else if (bytes) files.screenshot_skipped = `larger than ${Math.round(SHOT_MAX_BYTES / 1048576)} MB`;
        } catch { files.screenshot_skipped = "not fetched" }
      }
      await rpc("svc_evidence_formats_attach_v1", { p_rows: [{ storage_path: storagePath, files, firecrawl: {
        profile: sc.profile.key, profile_version: sc.profile.version, formats: sc.profile.formats, max_age_ms: sc.profile.max_age_ms, fresh: sc.profile.fresh,
        cache_state: sc.rec?.meta?.cacheState ?? null, cached_at: sc.rec?.meta?.cachedAt ?? null, page_status: sc.page_status ?? null,
        credits_used: sc.rec?.credits_used ?? null, scrape_id: sc.rec?.scrape_id ?? null } }] }).catch(() => null);
    };
    // v0.6.2 (Decision 251): scholarship work (purposes sch_*) stays inside its own cap; the cap and the reserve kept for
    // re-reading held scholarships' pages are Layer 2 settings read each run. If they cannot be read, nothing is spent.
    const schBudget = mode.startsWith("scholarship") ? await rpc("svc_scholarship_fc_budget", {}).catch(() => null) : null;
    let schLeft = schBudget && Number.isFinite(Number(schBudget.cap)) ? Math.max(0, Number(schBudget.cap) - Number(schBudget.used ?? schBudget.cap)) : 0;
    // v0.58.0 (F8): with the all-time scholarship cap off (pipeline scholarship.lifetime_cap_on, default off) the database returns used + the
    // daily scholarship share as the ceiling, so the daily share in svc_fc_spend is the only scholarship limit; nothing is unlimited.
    const schReserve = schBudget && Number.isFinite(Number(schBudget.reserve)) ? Number(schBudget.reserve) : Number.POSITIVE_INFINITY;
    // v0.14.0 (Decision 253): when the setting is on, Firecrawl is used only for target universities.
    const targets = await rpc("svc_fc_targets", {}).catch(() => null);
    const targetOnly = targets ? targets.target_only !== false : true;
    const targetIds = new Set<string>((targets?.ids || []).map(String));
    const isTarget = (providerId: string | null) => !targetOnly || (!!providerId && targetIds.has(providerId));
    // v0.15.1: switched-on university adapters, by provider (pipeline.uni_adapters, set in the UI)
    const adapters: Record<string, any> = ["read", "fc_run", "link_year_rollover"].includes(mode) ? (await rpc("svc_uni_adapters", {}).catch(() => null)) || {} : {};
    // v0.47.0 (SP-1, S4-3 mislabel fix): every refusal has a name. A refusal decided here (not a target, no key, the account reserve, the
    // scholarship share) is recorded by name in the Firecrawl refusals (svc_fc_refusal_note_v1); the database records its own reasons in
    // svc_fc_spend, which the worker reports as credits_refused. "budget" is never used for a target-list refusal again.
    const noteRefusal = (purpose: string, providerId: string | null, why: string) => rpc("svc_fc_refusal_note_v1", { p_purpose: purpose, p_provider_id: providerId, p_reason: why }).catch(() => null);
    const odCover = new Map<string, Promise<boolean>>();
    const onDemandCovers = (providerId: string | null, purpose: string): Promise<boolean> => {
      if (!providerId) return Promise.resolve(false);
      const k = providerId + "|" + purpose;
      if (!odCover.has(k)) odCover.set(k, rpc("svc_fc_on_demand_covers_v1", { p_provider: providerId, p_purpose: purpose }).then((x: unknown) => x === true).catch(() => false));
      return odCover.get(k)!;
    };
    const useFcWhy = async (purpose: string, providerId: string | null, url: string, anyProvider = false): Promise<{ ok: boolean; why: string | null }> => {
      if (!fc?.secret) { await noteRefusal(purpose, providerId, "no_firecrawl_key"); return { ok: false, why: "no_firecrawl_key" } }
      // v0.84.0 (operating model 3.3.2): the target list holds scheduled work only; an open on-demand request covering this spend is decided in svc_fc_spend
      if (!anyProvider && !isTarget(providerId) && !(await onDemandCovers(providerId, purpose))) { await noteRefusal(purpose, providerId, "target_list_refused"); return { ok: false, why: "target_list_refused" } }
      const units = /search$/.test(purpose) ? 2 : /^fcx_/.test(purpose) ? 5 : 1; // v0.13.0: a JSON-format scrape costs 5 credits
      if (fcRemaining < units) { await noteRefusal(purpose, providerId, "credits_reserve"); return { ok: false, why: "credits_reserve" } }
      if (purpose.startsWith("sch_") && schLeft < units) { await noteRefusal(purpose, providerId, "scholarship_share"); return { ok: false, why: "scholarship_share" } }
      // v0.21.4: the daily budget and per-university caps are checked in the database, which records the use (or its own refusal reason)
      if (!(await rpc("svc_fc_spend", { p_units: units, p_purpose: purpose, p_provider_id: providerId, p_url: url }))) return { ok: false, why: "credits_refused" };
      if (purpose.startsWith("sch_")) schLeft -= units;
      fcRemaining -= units; return { ok: true, why: null };
    };
    const useFc = async (purpose: string, providerId: string | null, url: string, anyProvider = false) => (await useFcWhy(purpose, providerId, url, anyProvider)).ok;
    if (mode === "website_search") {
      const id = String(body.search_id || ""), ticket = String(body.ticket || "");
      const input = await rpc("svc_website_search_claim_v1", {p_id:id,p_ticket:ticket,p_available:Boolean(fc?.secret && fcRemaining >= 2)});
      if (!input) return j({ok:true,mode,held:true});
      const regulatorReads: Record<string, unknown>[] = [];
      const record = (sha: string | null, bytes: number, candidates: string[], error: string | null) =>
        rpc("svc_website_search_record_v1",{p_id:id,p_ticket:ticket,p_sha:sha,p_bytes:bytes,p_candidates:candidates,p_error:error,p_regulators:regulatorReads});
      const search = await fcx.search({query:input.query,lang:"en",country:input.country,limit:input.limit},
        {use_case:"find_site",provider_id:input.provider_id},{version:"v1",timeoutMs:45000});
      if (!search.ok) { await record(null,0,[],"FIRECRAWL_SEARCH_UNCONFIRMED"); return j({ok:false,mode},502); }
      const candidates = search.raw.flatMap((item: any) => {
        try { const u = new URL(item.url); return u.protocol === "https:" && !u.username && !u.password && !u.port ? [u.href] : []; }
        catch { return []; }
      }).slice(0,input.limit);
      const bytes = new TextEncoder().encode(JSON.stringify({query:input.query,language:"en",country:input.country,results:search.raw}));
      const sha = await sha256(bytes);
      const path = "layer2/website-discovery/" + input.provider_id + "/" + sha + ".json";
      const saved = await c.storage.from("evidence").upload(path,bytes,{contentType:"application/json",upsert:false});
      checkWebsiteUpload(saved.error);
      // Only the configured official regulator origin can be read here. The register must name its website explicitly.
      for (const register of input.regulators) {
        const profile = candidates.find((address: string) => {
          const u = new URL(address);
          return u.hostname.replace(/^www\./, "") === register.host && !u.search && !u.hash &&
            new RegExp(register.path_pattern, "i").test(u.pathname);
        });
        if (!profile) continue;
        const receipt = { authority: register.authority, url: profile };
        try {
          const page = await readProviderDocument(profile, [register.host], input.max_bytes, input.timeout_ms, 0, UA);
          if (!page.html) throw Error("REGULATOR_HTML_UNAVAILABLE");
          const pageBytes = new TextEncoder().encode(page.html);
          const digest = await sha256(pageBytes);
          const archive = "layer2/website-discovery/" + input.provider_id + "/" + digest + ".html";
          const upload = await c.storage.from("evidence").upload(archive,pageBytes,{contentType:"text/html",upsert:false});
          checkWebsiteUpload(upload.error);
          regulatorReads.push({ ...receipt, sha:digest, bytes:pageBytes.length,
            website:regulatorWebsite(page.html,htmlToText(page.html),input.registers) });
        } catch (error) {
          regulatorReads.push({ ...receipt, hold:error instanceof Error ? error.message.slice(0,160) : "REGULATOR_READ_UNAVAILABLE" });
        }
      }
      return j({ok:await record(sha,bytes.length,candidates,null),mode});
    }
    // v1.0.63 (s1343): the entry reader's route to the qualified Cloudflare reader (signed as in mode burst_read). It returns the positioned pages
    // (pdf.ts pdfPages, read by the container from the same stored copy, hash checked) or null, in which case the caller reads the PDF here.
    const burstEntryPages = async (storagePath: string, bytes: Uint8Array): Promise<any[] | null> => {
      const base = Deno.env.get("READER_BURST_URL") || "", key = Deno.env.get("READER_BURST_SIGNING_KEY") || "";
      if (!/^https:\/\//.test(base) || key.length < 32) return null;
      const g = await rpc("svc_cloudflare_reader_v1", { p_action: "gate", p_args: { storage_path: storagePath, route: "entry_matrix" }, p_by: WORKER + " entry_matrix" }).catch(() => null);
      if (!g?.ok) return null;
      const bodySha = await sha256(bytes), rid = crypto.randomUUID(), ts = Math.floor(Date.now() / 1000);
      const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
      const sig = [...new Uint8Array(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(["POST", "/process", rid, String(ts), g.slot, bodySha].join("\n"))))].map((x) => x.toString(16).padStart(2, "0")).join("");
      const t1 = Date.now(); let http = 0, out: any = null;
      try {
        const r = await fetch(base.replace(/\/+$/, "") + "/process", { method: "POST", body: bytes, signal: AbortSignal.timeout(120000),  // fixed: API time-out of one routed PDF read
          headers: { "content-type": "application/octet-stream", "x-ss-request-id": rid, "x-ss-ts": String(ts), "x-ss-slot": g.slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig, "x-ss-source-sha256": g.content_hash } });
        http = r.status; const t = await r.text(); try { out = JSON.parse(t) } catch { out = { error: t.slice(0, 200) } }
      } catch (e) { out = { error: (e instanceof Error ? e.message : String(e)).slice(0, 200) } }
      const ok = http === 200 && out?.ok === true && out?.source_sha256 === g.content_hash && Array.isArray(out?.pdfPages);
      await rpc("svc_cloudflare_reader_v1", { p_action: "record", p_args: { run_id: g.run_id, http, wall_ms: Date.now() - t1, result: { route: "entry_matrix", request_id: rid, slot: g.slot, stored_bytes: bytes.length,
        source_sha256_match: out?.source_sha256 === g.content_hash, method: out?.method ?? null, doc_pages: out?.doc_pages ?? null, read_pages: out?.read_pages ?? null, used: ok,
        container: out?.measured ?? null, error: ok ? null : String(out?.error ?? "not used").slice(0, 200) } }, p_by: WORKER }).catch(() => null);
      return ok ? out.pdfPages : null;
    };
    // s1497 (Platform Admin 1 Dec 2026 07:29, UCOL): the container's positioned pages are kept beside the stored copy, named by the SHA-256 of the
    // stored bytes, so a read sent back to the queue for time (s1494) is read again from those same pages instead of waking the container again
    // (a cold start took 76.7 s of the 110 s call on 30 Nov). A kept file is used only when its recorded hash equals the stored bytes' hash; the
    // pages are exactly what the container returned for those bytes, so the read is unchanged. $0: no model, no Firecrawl, no container.
    const entryPagesKey = (bodySha: string) => `reader-cache/entry-pdf-pages/${bodySha}.json.gz`;  // fixed: content-addressed name of the kept pages
    const keptEntryPages = async (bytes: Uint8Array): Promise<{ pages: any[] | null; bodySha: string }> => {
      const bodySha = await sha256(bytes);
      try {
        const { data, error } = await c.storage.from("evidence").download(entryPagesKey(bodySha));
        if (error || !data) return { pages: null, bodySha };
        const j = JSON.parse(new TextDecoder().decode(new Uint8Array(await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer())));
        return { pages: j?.source_sha256 === bodySha && Array.isArray(j?.pages) ? j.pages : null, bodySha };
      } catch { return { pages: null, bodySha } }
    };
    const entryPdfPages = async (storagePath: string, bytes: Uint8Array): Promise<{ pages: any[] | null; via: "kept" | "container" | null }> => {
      const kept = await keptEntryPages(bytes);
      if (kept.pages) return { pages: kept.pages, via: "kept" };
      const routed = await burstEntryPages(storagePath, bytes).catch(() => null);
      if (Array.isArray(routed)) {
        await c.storage.from("evidence").upload(entryPagesKey(kept.bodySha), await gzip(JSON.stringify({ source_sha256: kept.bodySha, storage_path: storagePath, worker: WORKER, kept_at: new Date().toISOString(), pages: routed })),
                                                { contentType: "application/gzip", upsert: true }).catch(() => null);
        return { pages: routed, via: "container" };
      }
      return { pages: null, via: null };
    };
    const robots = new Map<string, Promise<string>>();
    const robotsFor = (u: URL) => { if (!robots.has(u.origin)) robots.set(u.origin, fetch(u.origin + "/robots.txt", { headers: { "user-agent": UA }, signal: AbortSignal.timeout(8000) }).then((r) => r.ok ? r.text() : "").catch(() => "")); return robots.get(u.origin)! };
    // direct page read (robots.txt respected); no Firecrawl
    const readDirect = async (url: string) => {
      let status = "fetch_failed", http: number | null = null, html = "", finalUrl = url, ctype: string | null = null;  // s1110: the Content-Type is returned too
      try {
        const u = new URL(url);
        if (!robotsAllows(await robotsFor(u), u.pathname + u.search)) return { status: "robots_disallowed", http, html, finalUrl, ctype };
        // v0.36.2 (22 Oct 2026, Sydney course data file): an address ending in .json is a page-data file and is read as JSON text
        const isJson = /\.json$/i.test(u.pathname);
        const r = await fetch(u, { headers: { "user-agent": UA, accept: isJson ? "application/json" : "text/html,application/xhtml+xml" }, redirect: "follow", signal: AbortSignal.timeout(20000) });
        http = r.status; finalUrl = r.url || url; ctype = r.headers.get("content-type");
        // v0.46.0 (R1 Q4): a data-file address may answer with the page itself (Sydney's .coredata.json files: HTML, 200); that answer is read as the page
        if (r.ok && (isJson ? /json|html/i : /html/i).test(r.headers.get("content-type") || (isJson ? "json" : "html"))) html = await r.text(); else await r.body?.cancel();
        status = html && mainText(html).length >= 300 ? "read" : html ? "too_thin" : http === 404 || http === 410 ? "gone" : [401, 403, 406, 429].includes(http) ? "blocked" : r.ok ? "not_html" : "fetch_failed";
      } catch { status = "fetch_failed" }
      return { status, http, html, finalUrl, ctype };
    };
    // v0.40.0 (Platform Admin 22 Oct 2026 23:53 "use the ai or firecrawl to fasten up the process"): one Firecrawl map lists a site's
    // addresses with their page titles (1 credit, sub-sites included); within the daily budget
    const fcMap = async (url: string, providerId: string | null, search: string | null = null, lane = "course_site_map") => {
      if (!(await useFc("map", providerId, url, true))) return null;
      const m = await fcx.map({ url, limit: wsNum("map_limit_course_site", 30000), sitemap: "include", includeSubdomains: true, ...(search ? { search } : {}) }, { use_case: lane, provider_id: providerId }, { timeoutMs: 60000 });  // fixed: API time-out
      if (fcFailed(m)) return { ok: false, status: 0, links: [] as { url: string; title: string }[] };
      const links = m.raw.map((x: any) => typeof x === "string" ? { url: x, title: "" } : { url: String(x?.url || ""), title: String(x?.title || "") }).filter((x: { url: string }) => /^https?:\/\//.test(x.url));
      return { ok: m.ok, status: m.http ?? 0, links };
    };
    // v0.18.0 (Platform Admin, 11 Oct 2026): every scholarship page is read through the scraper only. University sites are treated
    // as gatekept: no direct read, no fallback, and robots.txt is not consulted for scholarship pages (Platform Admin decision).
    // When the scraper cannot be used (credit cap, Firecrawl unavailable) the page waits and is tried again later.
    // v0.77.0 (12 Nov 2026, F-SCH production redesign §6, Platform Admin directive 12 Nov 2026 16:12, superseding the 11 Oct 2026 scraper-only
    // rule): the official page is read directly first (robots.txt respected, no credit); Firecrawl is used only when the direct read is refused,
    // blocked, a client-rendered shell or too thin to be evidence (sch-extract.ts directReadUsable). A page gone (404/410) is gone either way.
    // A rendered catalogue (listing traversal) keeps the scraper first: its items are usually drawn by script, and a thin direct copy would
    // under-count the listing (directFirst false).
    const readSch = async (url: string, providerId: string | null, waitMs: number = wsNum("scholarship.render_wait_ms", 1500), directFirst = true) => {
      const none = (status: string, http: number | null = null) => ({ status, http, html: "", finalUrl: url, via: null as string | null });
      try { new URL(url) } catch { return none("fetch_failed") }
      const dr = directFirst ? await readDirect(url) : { status: "skipped", http: null as number | null, html: "", finalUrl: url };
      if (dr.html && (dr.status === "read" || dr.status === "too_thin")) { const mt = mainText(dr.html); if (directReadUsable(mt.length, mt)) return { status: "read", http: dr.http, html: dr.html, finalUrl: dr.finalUrl, via: "direct" as string | null } }
      if (dr.status === "gone") return { ...none("gone", dr.http), finalUrl: dr.finalUrl };
      if (!(await useFc("sch_scrape", providerId, url, true))) return none("waiting_scraper");
      // v0.94.0 (R7): through the one client (logged; a rendered 4xx/5xx page is not accepted, as before)
      const sc = await fcx.scrape({ proxy: FC_PROXY, url, formats: ["rawHtml"], onlyMainContent: false, waitFor: waitMs, timeout: 30000 }, { use_case: "scholarship_read", provider_id: providerId }, { timeoutMs: 45000 });  // fixed: API time-out
      const code = Number(sc.page_status ?? (sc.http !== null && sc.http < 400 ? 200 : sc.http ?? 0)) || null;
      const html = sc.html;
      const finalUrl = sc.finalUrl || url;
      if (html) return { status: mainText(html).length >= 300 ? "read" : "too_thin", http: code, html, finalUrl, via: "firecrawl" as string | null };
      if (code === 404 || code === 410) return { ...none("gone", code), finalUrl };
      if (code && [401, 403, 406, 429].includes(code)) return { ...none("blocked", code), finalUrl };
      return none("scrape_failed", code);
    };
    // v0.58.0 (F5, F7): a scholarship page as the reader keeps it. An address ending "#award-<code>" is one award of an umbrella page: the copy
    // kept is that award's section (the other awards removed, the shared text kept), or "section_missing" when the page no longer lists it.
    // A page that now opens elsewhere is "redirected_away" (the site or catalogue home, a listing or a search page: no longer this
    // scholarship's page); one moved to another detail page is read as usual and the move is recorded by the database from its final address.
    const readSchPage = async (url: string, providerId: string | null) => {
      const pg = await readSch(url, providerId);
      if (pg.status !== "read" && pg.status !== "too_thin") return pg;
      const code = sectionCode(url);
      if (code) {
        const sec = sectionHtml(pg.html, code, { labels: wsNum("scholarship.label_sections_on", 0) > 0 });
        return sec ? { ...pg, html: sec, finalUrl: url } : { ...pg, status: "section_missing", html: "" };
      }
      if (redirectOutcome(url, pg.finalUrl) === "redirected_away") return { ...pg, status: "redirected_away" };
      return pg;
    };

    if (mode === "discover") {
      const want = Math.min(Number(body.limit || 4), 8);
      const providers: { provider_id: string; website: string; extra_domains?: string[] }[] = await rpc("svc_coverage_discovery_next", { p_limit: want });
      const out: unknown[] = [];
      await pool(providers as any[], 4, async (p: { provider_id: string; website: string; courses: number }) => {
        let site: URL;
        try { site = new URL(/^https?:/i.test(p.website) ? p.website : "https://" + p.website) } catch { await rpc("svc_coverage_discovery_record", { p_provider_id: p.provider_id, p_status: "failed", p_method: "map", p_url_count: 0, p_urls: [], p_error: "invalid website" }); return }
        try {
          // final address after redirects (monash.edu.au -> monash.edu)
          try { const r = await fetch(site, { headers: { "user-agent": UA }, redirect: "follow", signal: AbortSignal.timeout(15000) }); if (r.url) site = new URL(r.url); await r.body?.cancel() } catch { /* keep the recorded address */ }
          const found = new Map<string, { url: string; title?: string }>();
          const methods: string[] = [];
          const sm = await siteMapUrls(site.origin, Date.now() + 40000).catch(() => ({ urls: [] as string[], files: 0 }));
          if (sm.urls.length) methods.push(`sitemap(${sm.files})`);
          let total = sm.urls.length;
          for (const u of sm.urls) if (keepUrl({ url: u }, site.hostname)) found.set(u, { url: u });
          const target = Math.max(5, Math.ceil(Number(p.courses || 0) * 0.6));
          for (const search of [null, "course"]) {
            if (found.size >= target) break;
            { const g = await useFcWhy("map", p.provider_id, site.origin); if (!g.ok) { methods.push(`map:${g.why}`); break } }
            const m = await fcx.map({ url: site.origin, limit: wsNum("map_limit_course_site", 30000), sitemap: "include", includeSubdomains: true, ...(search ? { search } : {}) }, { use_case: "course_discover", provider_id: p.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out
            if (fcFailed(m)) throw new Error(m.rec.error || "map failed");
            if (!m.ok) { methods.push(`map:${m.http}`); break }
            const links = m.raw.map((x: any) => typeof x === "string" ? { url: x } : { url: x.url, title: x.title });
            methods.push(search ? `map_search(${links.length})` : `map(${links.length})`); total += links.length;
            for (const u of links) if (u.url && keepUrl(u, site.hostname) && (!found.has(u.url) || u.title)) found.set(u.url, u);
          }
          // v0.47.0 (SP-1): extra course domains a person added for this provider (courses published on another website, e.g. the ITO
          // domains of NZIST work-based learning): one map each (the site's own map first when it has one), addresses kept for that host
          for (const dom of ((p as any).extra_domains || []) as string[]) {
            let ds: URL; try { ds = new URL("https://" + dom) } catch { continue }
            const dsm = await siteMapUrls(ds.origin, Date.now() + 30000).catch(() => ({ urls: [] as string[], files: 0 }));
            let n = 0; for (const u of dsm.urls) if (keepUrl({ url: u }, ds.hostname)) { found.set(u, { url: u }); n++ }
            if (n < 5) {
              const g = await useFcWhy("map", p.provider_id, ds.origin);
              if (!g.ok) { methods.push(`${dom}:map:${g.why}`); continue }
              const m = await fcx.map({ url: ds.origin, limit: wsNum("map_limit_course_site", 30000), sitemap: "include", includeSubdomains: true }, { use_case: "course_discover", provider_id: p.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out
              const links = m.raw.map((x: any) => typeof x === "string" ? { url: x } : { url: x.url, title: x.title });
              for (const u of links) if (u.url && keepUrl(u, ds.hostname) && (!found.has(u.url) || u.title)) { found.set(u.url, u); n++ }
              total += links.length;
            }
            methods.push(`${dom}(${n})`);
          }
          const kept = [...found.values()].slice(0, 12000);
          const status = kept.length ? "mapped" : "failed";
          const rec = await rpc("svc_coverage_discovery_record", { p_provider_id: p.provider_id, p_status: status, p_method: methods.join("+") || "none", p_url_count: total, p_urls: kept, p_error: kept.length ? null : "no course-like pages found" });
          out.push({ provider_id: p.provider_id, status, methods, total, kept: rec?.kept });
        } catch (e) {
          await rpc("svc_coverage_discovery_record", { p_provider_id: p.provider_id, p_status: "failed", p_method: "discover", p_url_count: 0, p_urls: [], p_error: e instanceof Error ? e.message : String(e) });
          out.push({ provider_id: p.provider_id, status: "failed", error: e instanceof Error ? e.message : String(e) });
        }
      });
      return j({ ok: true, mode, providers: out, firecrawlRemainingAboveReserve: fcRemaining, ms: Date.now() - t0, workerVersion: VERSION });
    }


    // v0.10.0 (2 Oct 2026, Platform Admin 21:18): third-party directory capture, hints only. Only allow-listed directory
    // hosts; robots.txt respected; each page fetched through Firecrawl (scrape, html + links), stored gzipped in the
    // evidence bucket under thirdparty/<site>/<country>/ and recorded with its links. Nothing from a directory is
    // admitted; names, website links and course counts become hints that our own rules verify.
    // directory_capture: retired 18 Oct 2026 (nothing ran it in 30 days; Platform Admin 11:58 "retire what is not used").
    // v0.10.0: AI page-identity check, qualification only (contract cf247-page-identity-v1.0.0). Runs one pinned model on
    // the frozen holdout and records each answer with the deterministic checks. Nothing is admitted or switched on.
    // id_qualify: retired 18 Oct 2026 (nothing ran it in 30 days; Platform Admin 11:58 "retire what is not used").
    // v0.10.1: the OpenRouter key's own limits (weekly, daily, total), read with the governed credential; the key is
    // never returned.
    // v0.13.0 (3 Oct 2026, Platform Admin "Yes, qualify now"): Firecrawl's own AI extraction (JSON format) as a CANDIDATE
    // route for intakes and English. Qualification only: each frozen holdout case is fetched and rendered by Firecrawl,
    // which returns fields against a fixed schema; the answer is scored against the gold value and recorded
    // (svc_fc_extract_result). Nothing is admitted and no cascade changes. Firecrawl does not name its model, so a pass
    // admits it only as a provider-level route (re-tested weekly, paused on a failure), never a model-cascade step.
    // fc_extract_qualify: retired 18 Oct 2026 (nothing ran it in 30 days; Platform Admin 11:58 "retire what is not used").
    // v0.21.1 (bug 12/10-01): the OpenRouter balance, every 15 minutes (job openrouter-balance), recorded for the AI limits and notices
    // v1.0.95 (22 Dec 2026, CF-247 s2150 Engine-UniFinderRoute; COORD-S1 release 126 third addendum, Platform Admin 06:38 "Key was working
    // and expecting to work as usual in all context"): OpenRouter's GET /api/v1/credits now needs a management key and answers the platform's
    // normal API key with 403, so no balance had been recorded since 4 Dec and security.ai_route_v1 held every route balance_stale. The key's
    // own reading (GET /api/v1/key) is read first and recorded as before; the balance reading is then (a) /api/v1/credits only when a management
    // key is configured (secret OPENROUTER_MANAGEMENT_KEY) and it answers, else (b) the key's limit_remaining, recorded through the same
    // svc_openrouter_balance_record with its source, limit, limit_reset and usage. A key with no limit gives no limit_remaining: nothing is
    // recorded and the route stays held (never opened without a fresh reading). The credit floor and the ceilings apply unchanged. No key
    // value, label or account id is returned, logged or stored.
    if (mode === "openrouter_balance") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const num = (v: unknown) => v == null || v === "" || !Number.isFinite(Number(v)) ? null : Number(v);
      // v1.0.3 (Platform Admin 15 Nov 2026 12:53): the key's own limit and the budget that blocks it first (GET /api/v1/key, not counted against
      // the rate limits), recorded for security.ai_route_v1 and Health. Only the limit figures are kept: never the key, its label or the account ids.
      let keyRec: unknown = null; let k: any = null; let keyHttp = 0;
      try {
        const rk = await fetch("https://openrouter.ai/api/v1/key", { headers: { authorization: `Bearer ${key}` }, signal: AbortSignal.timeout(15000) });  // fixed: API time-out
        keyHttp = rk.status;
        k = (await rk.json().catch(() => ({})))?.data;
        if (!rk.ok || !k || typeof k !== "object") { k = null; throw Error(`HTTP ${rk.status}: no key data in the reply`) }
        const budget = (b: any) => b && typeof b === "object" ? { scope: String(b.scope ?? ""), limit_usd: num(b.limit_usd), spend_usd: num(b.spend_usd), remaining_usd: num(b.remaining_usd),
          reset_interval: b.reset_interval == null ? null : String(b.reset_interval), resets_at: b.resets_at == null ? null : String(b.resets_at) } : null;
        keyRec = await rpc("svc_openrouter_key_record_v1", { p_source: "poll", p_payload: { http: rk.status, limit: num(k.limit), limit_remaining: num(k.limit_remaining),
          limit_reset: k.limit_reset == null ? null : String(k.limit_reset), usage: num(k.usage), usage_daily: num(k.usage_daily), usage_weekly: num(k.usage_weekly),
          usage_monthly: num(k.usage_monthly), effective_budget: budget(k.effective_budget), budgets: Array.isArray(k.budgets) ? k.budgets.map(budget) : [], worker: WORKER } });
      } catch (e) { keyRec = { error: (e instanceof Error ? e.message : String(e)).slice(0, 200) } }
      // (a) the account's credits, only with a management key
      const mgmt = Deno.env.get("OPENROUTER_MANAGEMENT_KEY") || "";
      let creditsHttp: number | null = null;
      if (mgmt) {
        const r = await fetch("https://openrouter.ai/api/v1/credits", { headers: { authorization: `Bearer ${mgmt}` }, signal: AbortSignal.timeout(15000) });  // fixed: API time-out
        creditsHttp = r.status;
        const d = (await r.json().catch(() => ({})))?.data || {};
        if (r.ok && Number.isFinite(Number(d.total_credits)) && Number.isFinite(Number(d.total_usage))) {
          const rec = await rpc("svc_openrouter_balance_record", { p_payload: { source: "credits", total_credits: Number(d.total_credits), total_usage: Number(d.total_usage) } });
          return j({ ok: true, mode, source: "credits", ...rec, key: keyRec, workerVersion: VERSION, worker: WORKER });
        }
      }
      // (b) the room the platform's own key may still spend
      const rem = k ? num(k.limit_remaining) : null;
      if (rem == null) return j({ ok: false, mode, http: keyHttp || null, credits_http: creditsHttp, key: keyRec,
        error: k ? "the key reports no limit_remaining and no management key answered: no balance reading recorded" : "no key data in the reply", workerVersion: VERSION, worker: WORKER }, 502);
      const rec = await rpc("svc_openrouter_balance_record", { p_payload: { source: "key_limit_remaining", total_credits: rem, total_usage: 0, limit: num(k.limit),
        limit_remaining: rem, limit_reset: k.limit_reset == null ? null : String(k.limit_reset), usage: num(k.usage), credits_http: creditsHttp, worker: WORKER } });
      return j({ ok: true, mode, source: "key_limit_remaining", ...rec, key: keyRec, workerVersion: VERSION, worker: WORKER });
    }
    // openrouter_key: retired 18 Oct 2026 (nothing ran it in 30 days; Platform Admin 11:58 "retire what is not used").
    // v0.10.1: reference lists read as a whole file (Hipo university-domains-list, MIT), stored as evidence, loaded as
    // website hints (Decision 232). Only allow-listed files.
    // reference_capture: retired 18 Oct 2026 (nothing ran it in 30 days; Platform Admin 11:58 "retire what is not used").
    // v0.10.1: website hints (reference lists, directories) are accepted only when our own website rule passes on the
    // home page: AU the CRICOS provider code on the page; CA a .ca site naming the provider or printing its DLI number;
    // NZ a .nz site naming the provider.
    // site_hint_verify: retired 18 Oct 2026 (nothing ran it in 30 days; Platform Admin 11:58 "retire what is not used").
    // v0.10.0: pages stored as identity mismatches are checked again with the current identity rule from their stored
    // copy (no fetch). A page that now passes is set back to read; the usual admission runs on it.
    if (mode === "reidentify") {
      const rule = IDENTITY_RULE;
      const rows: { course_id: string; evidence_id: string; storage_path: string; url: string; title: string; code: string; country?: string }[] =
        await rpc("svc_coverage_reidentify_next", { p_limit: Math.min(Number(body.limit || 100), 400), p_rule: rule });
      const tally: Record<string, number> = {};
      await pool(rows, 10, async (r) => {
        let basis: string | null = null, cand: unknown = null;
        try {
          if (Date.now() - t0 > BUDGET_MS) return;
          const { data, error } = await c.storage.from("evidence").download(r.storage_path);
          if (error || !data) throw Error(error?.message || "missing");
          const html = await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text();
          const text = htmlToText(html);
          basis = identity(html, text, r.title, r.code, false, r.country || "");
          if (basis === "field_award" && staleCalendarUrl(r.url)) basis = null;
          if (basis) cand = { final_url: r.url, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), fee: fee(text, currencyFor(r.country)), english: english(text), intakes: intakes(text), intake_context: intakeEvidence(text), extractor: VERSION };
          const st = await rpc("svc_coverage_reidentify_record", { p_course_id: r.course_id, p_evidence_id: r.evidence_id, p_rule: rule, p_identity_basis: basis, p_candidates: cand });
          tally[st] = (tally[st] || 0) + 1;
        } catch { tally.failed = (tally.failed || 0) + 1 }
      });
      return j({ ok: true, mode, rule, rows: rows.length, tally, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    if (mode === "reextract") {
      const rows: { course_id: string; storage_path: string; title: string; code: string; status: string; url: string; country?: string }[] = await rpc("svc_coverage_reextract_next", { p_limit: Math.min(Number(body.limit || 100), 200), p_version: VERSION });
      let done = 0, failed = 0;
      await pool(rows, 10, async (r) => {
        try {
          const { data, error } = await c.storage.from("evidence").download(r.storage_path);
          if (error || !data) throw Error(error?.message || "missing");
          const html = await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text();
          const text = htmlToText(html);
          const cand = { final_url: r.url, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), fee: fee(text, currencyFor(r.country)), english: english(text), intakes: intakes(text), intake_context: intakeEvidence(text), extractor: VERSION };
          await rpc("svc_coverage_candidates_update", { p_course_id: r.course_id, p_candidates: cand }); done++;
        } catch { failed++ }
      });
      return j({ ok: true, mode, rows: rows.length, done, failed, ms: Date.now() - t0, workerVersion: VERSION });
    }
    // v0.6.0 (Decision 163, Option A): tuition found on CRICOS-code pages goes to the qualified Layer 3 model.
    // The stored page is turned into plain text (the qualified interpreter reads text evidence only), saved as its
    // own evidence, and recorded as a Layer 2 run item with a Layer 3 work item. Nothing is admitted here.
    if (mode === "tuition_handoff") {
      const rows: { course_id: string; storage_path: string; url: string }[] = await rpc("svc_coverage_tuition_handoff_next", { p_limit: Math.min(Number(body.limit || 50), 100) });
      let done = 0, failed = 0; const errors: string[] = [];
      await pool(rows, 8, async (r) => {
        try {
          const { data, error } = await c.storage.from("evidence").download(r.storage_path);
          if (error || !data) throw Error(error?.message || "missing");
          const html = await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text();
          const text = htmlToText(html);
          if (text.length < 200) throw Error("page text too short");
          const bytes = new TextEncoder().encode(text), hash = await sha256(bytes);
          const path = `coverage-text/${r.course_id}/${hash.slice(0, 32)}.txt`;
          const up = await c.storage.from("evidence").upload(path, bytes, { contentType: "text/plain", upsert: true });
          if (up.error) throw Error("upload: " + up.error.message);
          const res = await rpc("svc_coverage_tuition_handoff_record", { p_course_id: r.course_id, p_storage_path: path, p_content_hash: hash, p_bytes: bytes.length });
          if (res?.queued) done++; else failed++;
        } catch (e) { failed++; if (errors.length < 3) errors.push(e instanceof Error ? e.message : String(e)) }
      });
      return j({ ok: true, mode, rows: rows.length, done, failed, errors, ms: Date.now() - t0, workerVersion: VERSION });
    }
    // v0.17.33 (10 Oct 2026, Platform Admin Fix 2, decision "Both, kept separate"): the provider's public phone and email from its own
    // website (home page and contact page, direct reads, robots.txt respected, no Firecrawl). Only an email on the provider's own
    // domain is taken; the database never replaces a value entered by hand.
    // v0.25.0 (15 Oct 2026, Platform Admin: "make it background Job to find and attached"): the provider's logo from its own home page
    // (header logo image, declared logo, SVG icon, touch icon), type checked from the bytes, size checked, SVG only when it is a plain
    // drawing; stored in provider-assets and attached by the database only when the provider still has no logo. Not found is flagged.
    if (mode === "logo_find") {
      const next: { items: { provider_id: string; name: string; website: string; country: string }[]; min_pixels: number; firecrawl_fallback?: boolean } = await rpc("svc_logo_find_next", { p_limit: Math.min(Number(body.limit || 0), 40) });
      const minPx = Number(next?.min_pixels || 0);
      const out: unknown[] = [];
      const privateHost = (h: string) => /^(localhost|127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.|\[?::1|\[?f[cd])/i.test(h) || h.endsWith(".local");
      const getImage = async (url: string) => {
        const u = new URL(url); if (u.protocol !== "https:" || privateHost(u.hostname)) return { error: "unsafe address" };
        const r = await fetch(u, { headers: { "user-agent": UA, accept: "image/svg+xml,image/png,image/jpeg,image/webp,image/*;q=0.8" }, redirect: "follow", signal: AbortSignal.timeout(15000) }).catch(() => null);
        if (!r) return { error: "fetch failed" };
        if (!r.ok) { await r.body?.cancel(); return { error: `http ${r.status}` } }
        if (r.url && (!r.url.startsWith("https:") || privateHost(new URL(r.url).hostname))) { await r.body?.cancel(); return { error: "unsafe redirect" } }
        const bytes = new Uint8Array(await r.arrayBuffer());
        if (bytes.byteLength < 100 || bytes.byteLength > 5_000_000) return { error: `size ${bytes.byteLength}` }; // fixed: the provider-assets bucket's limit
        const mime = sniffMime(bytes, String(r.headers.get("content-type") || ""));
        if (!mime) return { error: "not an image" };
        let width: number | null = null, height: number | null = null;
        if (mime === "image/svg+xml") { if (!svgSafe(new TextDecoder().decode(bytes))) return { error: "svg not a plain drawing" } }
        else { const d = imageSize(bytes, mime); if (!d) return { error: "size unreadable" }; width = d.width; height = d.height; if (Math.max(width, height) < minPx) return { error: `too small ${width}x${height}` } } // v0.25.1: the longer side (wordmarks are wide)
        return { bytes, mime, width, height, finalUrl: r.url || url };
      };
      await pool(next?.items || [], 4, async (p) => {
        const tried: { url: string; method: string; result: string }[] = [];
        const record = (status: string, reason: string | null, extra: Record<string, unknown> = {}) => rpc("svc_logo_find_record", {
          p_provider_id: p.provider_id, p_status: status, p_reason: reason, p_method: extra.method ?? null, p_storage_path: extra.path ?? null, p_mime_type: extra.mime ?? null,
          p_content_hash: extra.sha ?? null, p_width: extra.width ?? null, p_height: extra.height ?? null, p_source_url: extra.url ?? null, p_page_url: extra.page ?? null,
          p_evidence: { worker: WORKER, tried } });
        try {
          if (Date.now() - t0 > BUDGET_MS) { await record("failed", "run out of time; tried again next run"); return }
          let site: URL; try { site = new URL(/^https?:/i.test(p.website) ? p.website : "https://" + p.website) } catch { await record("not_found", "website address not valid"); return }
          const home = await readDirect(site.origin + "/");
          // v1.0.83 (s1528): the logo candidates of a page, tried in order; the first image that passes the checks is stored
          const tryCands = async (html: string, pageUrl: string, via: string) => {
            const cands = logoCandidates(html, pageUrl, p.name).slice(0, 4);
            for (const cand of cands) {
              const img = await getImage(cand.url);
              if ("error" in img) { tried.push({ url: cand.url, method: `${via}:${cand.method}`, result: String(img.error) }); continue }
              const sha = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", img.bytes))).map((x) => x.toString(16).padStart(2, "0")).join("");
              const ext = img.mime === "image/svg+xml" ? "svg" : img.mime === "image/png" ? "png" : img.mime === "image/webp" ? "webp" : "jpg";
              const path = `providers/${p.provider_id}/logo/auto/${sha}.${ext}`;
              const up = await c.storage.from("provider-assets").upload(path, img.bytes, { contentType: img.mime, upsert: true, cacheControl: "31536000" });
              if (up.error) { tried.push({ url: cand.url, method: `${via}:${cand.method}`, result: "store failed: " + up.error.message }); continue }
              tried.push({ url: cand.url, method: `${via}:${cand.method}`, result: "stored" });
              const res = await record("found", null, { method: via === "direct" ? cand.method : `${cand.method} (firecrawl)`, path, mime: img.mime, sha, width: img.width, height: img.height, url: img.finalUrl, page: pageUrl });
              out.push({ provider_id: p.provider_id, status: res?.status, method: cand.method, via, url: img.finalUrl }); return { stored: true, count: cands.length };
            }
            return { stored: false, count: cands.length };
          };
          let direct = { stored: false, count: 0 };
          if (home.html) { direct = await tryCands(home.html, home.finalUrl || site.origin + "/", "direct"); if (direct.stored) return }
          // v1.0.83 (s1528): one rendered read through Firecrawl when the direct read gave no usable logo (setting logo.firecrawl_fallback)
          let fcCount = 0;
          if (next?.firecrawl_fallback && Date.now() - t0 < BUDGET_MS && (await useFc("logo_find", p.provider_id, site.origin + "/", true))) {
            const sc = await fcx.scrape({ proxy: FC_PROXY, url: site.origin + "/", formats: ["rawHtml"], onlyMainContent: false, waitFor: 1500 }, { use_case: "site_check", provider_id: p.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out; the home-page read lane (its format profile); the spend purpose is logo_find
            if (sc.html) { const got = await tryCands(sc.html, sc.finalUrl || site.origin + "/", "firecrawl"); if (got.stored) return; fcCount = got.count }
            else tried.push({ url: site.origin + "/", method: "firecrawl", result: String(sc.rec?.error || "no page") });
          }
          if (!home.html && !fcCount) { await record("not_found", `home page not read (${home.status}${home.http ? " " + home.http : ""})`, { page: home.finalUrl }); out.push({ provider_id: p.provider_id, status: "not_found" }); return }
          await record("not_found", direct.count + fcCount ? "logo images on the home page could not be used" : "no logo on the home page", { page: home.finalUrl });
          out.push({ provider_id: p.provider_id, status: "not_found", candidates: direct.count + fcCount });
        } catch (e) { await record("failed", e instanceof Error ? e.message.slice(0, 200) : String(e)).catch(() => null); out.push({ provider_id: p.provider_id, status: "failed" }) }
      });
      return j({ ok: true, mode, providers: out, ms: Date.now() - t0, workerVersion: WORKER });
    }
    // v0.26.0 (15 Oct 2026, Platform Admin: "when comes online we re-join them for enrichment"): the flag unit's free check. A provider held
    // because its website did not answer is read directly (no Firecrawl, no AI); a site that answers is released and re-queued, one that
    // does not waits for the next step of the back-off (Pipeline settings › Flags).
    if (mode === "flag_check") {
      const items: { flag_id: number; provider_id: string; name: string; website: string }[] = await rpc("svc_flag_check_next", { p_limit: Math.min(Number(body.limit || 0), 50) });
      const out: unknown[] = [];
      await pool(items || [], 4, async (it) => {
        let site: URL | null = null; try { site = new URL(/^https?:/i.test(it.website) ? it.website : "https://" + it.website) } catch { site = null }
        if (!site) { await rpc("svc_flag_check_record", { p_flag_id: it.flag_id, p_ok: false, p_http: null, p_status: "bad website address", p_evidence: { website: it.website, worker: WORKER } }); return }
        const home = await readDirect(site.origin + "/");
        const ok = Boolean(home.html) && (home.http ?? 0) < 400;
        await rpc("svc_flag_check_record", { p_flag_id: it.flag_id, p_ok: ok, p_http: home.http, p_status: home.status, p_evidence: { url: home.finalUrl, status: home.status, http: home.http, worker: WORKER } });
        out.push({ provider_id: it.provider_id, ok, status: home.status, http: home.http });
      });
      return j({ ok: true, mode, checked: out.length, providers: out, ms: Date.now() - t0, workerVersion: WORKER });
    }
    if (mode === "contact_page") {
      const provs: { provider_id: string; name: string; website: string; country: string }[] = await rpc("svc_provider_contact_next", { p_limit: Math.min(Number(body.limit || 8), 20) });
      const out: unknown[] = [];
      await pool(provs, 4, async (p) => {
        let site: URL; try { site = new URL(/^https?:/i.test(p.website) ? p.website : "https://" + p.website) } catch { await rpc("svc_provider_contact_record", { p_provider_id: p.provider_id, p_phone: null, p_email: null, p_url: null, p_evidence: { error: "bad website" } }); return }
        const pages: { url: string; status: string; http: number | null }[] = [];
        const home = await readDirect(site.origin + "/"); pages.push({ url: site.origin + "/", status: home.status, http: home.http });
        const htmls: { url: string; html: string }[] = home.html ? [{ url: home.finalUrl, html: home.html }] : [];
        const base = home.finalUrl || site.origin + "/";
        const siteHost = (() => { try { return new URL(base).hostname.toLowerCase().replace(/^www\./, "") } catch { return site.hostname.toLowerCase().replace(/^www\./, "") } })();
        // v0.17.34: the main contact page first (short path, "Contact us"); never research, media, careers or agent pages
        const ranked = new Map<string, number>();
        for (const m of (home.html || "").matchAll(/<a\b[^>]*href\s*=\s*["']([^"'#]+)["'][^>]*>([\s\S]{0,200}?)<\/a>/gi)) {
          const text = m[2].replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
          if (!/contact|enquir/i.test(m[1] + " " + text) || /research|media|news|career|job|alumni|agent|staff|library|donat|partner/i.test(m[1] + " " + text)) continue;
          try {
            const u = new URL(m[1], base); const h = u.hostname.toLowerCase().replace(/^www\./, "");
            if (!/^https?:$/.test(u.protocol) || !(h === siteHost || h.endsWith("." + siteHost))) continue;
            const depth = u.pathname.split("/").filter(Boolean).length;
            const score = (/^\/?(contact(-us)?|enquir\w*)(\.html?|\/)?$/i.test(u.pathname.replace(/^\/en\//, "/")) ? 10 : 0) + (/^contact( us)?$/i.test(text) ? 5 : 0) + (/international|future|study|admission/i.test(u.pathname + " " + text) ? 3 : 0) - depth;
            ranked.set(u.href, Math.max(ranked.get(u.href) ?? -99, score));
          } catch { /* skip */ }
        }
        const contactLinks = [...ranked.entries()].sort((a, b) => b[1] - a[1]).slice(0, 2).map((x) => x[0]);
        for (const cu of contactLinks) { const r = await readDirect(cu); pages.push({ url: cu, status: r.status, http: r.http }); if (r.html) htmls.push({ url: r.finalUrl, html: r.html }) }
        // v0.17.35: an address on another service (vu.libanswers.com for vu.edu.au) is not the provider's own. The name part of the
        // email domain, after its public suffix, must be the site's (waifs.edu.au for waifs.wa.edu.au is still accepted).
        const SUF = /\.((com|net|org|edu|gov|asn|id)\.au|(act|nsw|nt|qld|sa|tas|vic|wa)\.edu\.au|(ac|co|org|net|govt|school)\.nz|com|net|org|edu|ca|nz|au|io|co)$/i;
        const regLabel = (h: string) => h.replace(SUF, "").split(".").pop() || "";
        const ownEmail = (e: string) => { const d = e.split("@")[1]?.toLowerCase() || ""; return d === siteHost || d.endsWith("." + siteHost) || siteHost.endsWith("." + d) || (SUF.test(d) && regLabel(d) === regLabel(siteHost)) };
        const emails = new Map<string, number>(), phones = new Map<string, number>();
        const PREF = /^(info|enquir|admission|international|study|future|student|contact|reception|admin|office|hello|courses|ask)/i;
        // v0.17.34: mailboxes that are never the provider's public enquiry address
        const NEG = /^(media|press|news|security|privacy|feedback|complain|careers?|jobs|hr|recruit(ment)?@|alumni|donat|giving|library|it|helpdesk|service-?desk|research|grants|events|marketing|web(master)?|campus\.assist|accounts?|finance|procurement|noreply|no-reply)/i;
        // v0.17.35: also anywhere in the mailbox name: library, vet hospital, clinic, ethics, philanthropy, partnerships, facilities, research
        const NEG2 = /(librar|vethosp|veterinar|hospital|clinic|ethics|philanthrop|partnership|helpdesk|facilit|research)/i;
        const okBox = (e: string) => !NEG.test(e) && !NEG2.test(e.split("@")[0]);
        for (const { html } of htmls) {
          for (const m of html.matchAll(/mailto:([^"'?\s>]+)/gi)) { const e = decodeURIComponent(m[1]).trim().toLowerCase(); if (/^[^@\s]+@[^@\s]+\.[a-z]{2,}$/.test(e) && ownEmail(e) && okBox(e)) emails.set(e, (emails.get(e) || 0) + 3 + (PREF.test(e) ? 5 : 0)) }
          const text = htmlToText(html);
          for (const m of text.matchAll(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g)) { const e = m[0].toLowerCase(); if (!/\.(png|jpe?g|gif|svg|webp)$/.test(e) && ownEmail(e) && okBox(e)) emails.set(e, (emails.get(e) || 0) + 1 + (PREF.test(e) ? 5 : 0)) }
          for (const m of html.matchAll(/href\s*=\s*["']tel:([^"']+)["']/gi)) { const d = decodeURIComponent(m[1]).replace(/[^\d+]/g, ""); if (d.replace(/\D/g, "").length >= 8) phones.set(d, (phones.get(d) || 0) + 3 - (/^(\+?614|04)/.test(d) ? 2 : 0)) }
          for (const m of text.matchAll(/(?:phone|tel|call|ph)[^0-9+]{0,12}((?:\+?6[14]|\(0\d\)|0\d|1[38]00)[\d\s()-]{6,14}\d)/gi)) { const d = m[1].replace(/[^\d+]/g, ""); if (d.replace(/\D/g, "").length >= 8) phones.set(d, (phones.get(d) || 0) + 1) }
        }
        const best = (m: Map<string, number>) => [...m.entries()].sort((a, b) => b[1] - a[1])[0]?.[0] || null;
        const email = best(emails), phone = best(phones);
        await rpc("svc_provider_contact_record", { p_provider_id: p.provider_id, p_phone: phone, p_email: email, p_url: contactLinks[0] || base,
          p_evidence: { pages, emails: Object.fromEntries(emails), phones: Object.fromEntries(phones), worker: WORKER } });
        out.push({ provider_id: p.provider_id, phone, email });
      });
      return j({ ok: true, mode, providers: out, ms: Date.now() - t0, workerVersion: VERSION });
    }
    // v0.17.33 (Fix 2): the Principal Executive Officer from the CRICOS website, held as an internal regulatory contact (never published).
    // Platform Admin decision "All at once" (10 Oct 2026): Firecrawl is used for every AU provider with a CRICOS code, inside the budget
    // reserve but outside the target-university rule. The page must show the provider's CRICOS code.
    if (mode === "cricos_peo") {
      const provs: { provider_id: string; name: string; cricos: string }[] = await rpc("svc_cricos_peo_next", { p_limit: Math.min(Number(body.limit || 4), 8) });
      const out: unknown[] = [];
      const spend = async (units: number, purpose: string, providerId: string, url: string) => { if (!fc?.secret || fcRemaining < units) return false; if (!(await rpc("svc_fc_spend", { p_units: units, p_purpose: purpose, p_provider_id: providerId, p_url: url }))) return false; fcRemaining -= units; return true };
      const field = (t: string, label: string) => (t.match(new RegExp(label + "\\s*:?[\\s|]*([^\\n|]{0,120}?)\\s*(?:\\n|\\||Title\\s*:|Phone Number\\s*:|Facsimile Number\\s*:|Email Address\\s*:|$)", "i"))?.[1] || "").replace(/[*_\\]/g, "").trim() || null;
      await pool(provs, 2, async (p) => {
        const code = String(p.cricos || "").toUpperCase(), tried: unknown[] = [];
        let found: Record<string, string | null> | null = null, pageUrl: string | null = null;
        // v0.17.34: the CRICOS institution page is addressed by provider code, so no search is needed. A direct read first; Firecrawl
        // (1 credit) only when the direct read does not show the contact.
        try {
          for (const u of [`https://cricos.education.gov.au/Institution/InstitutionDetails.aspx?ProviderCode=${code}`]) {
            let md = "";
            const dr = await fetch(u, { headers: { "user-agent": UA }, signal: AbortSignal.timeout(20000) }).catch(() => null);
            const raw = dr && dr.ok ? await dr.text() : "";
            if (/Principal Executive Officer/i.test(raw)) md = htmlToText(raw).replace(/\s{2,}/g, "\n");
            else if (await spend(1, "peo_scrape", p.provider_id, u)) {
              const sc = await fcx.scrape({ proxy: FC_PROXY, url: u, formats: ["markdown"], onlyMainContent: false, timeout: 40000 }, { use_case: "cricos_peo", provider_id: p.provider_id }, { timeoutMs: 55000 });  // fixed: API time-out
              if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
              md = sc.markdown;
            } else { tried.push({ url: u, budget: true }); break }
            const hasCode = new RegExp("(^|[^0-9A-Z])" + code + "([^0-9A-Z]|$)", "i").test(md) || new RegExp(code, "i").test(raw);
            const i = md.search(/Principal Executive Officer/i);
            tried.push({ url: u, direct: /Principal Executive Officer/i.test(raw), http: dr?.status ?? null, has_code: hasCode, peo: i >= 0 });
            if (i >= 0 && hasCode) { const t = md.slice(i, i + 800); found = { name: field(t, "Name"), title: field(t, "Title"), phone: field(t, "Phone Number"), email: (t.match(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/) || [null])[0] }; pageUrl = u; break }
          }
        } catch (e) { tried.push({ error: e instanceof Error ? e.message : String(e) }) }
        await rpc("svc_cricos_peo_record", { p_provider_id: p.provider_id, p_outcome: found ? "found" : tried.some((x: any) => x?.budget) ? "budget" : "not_found", p_name: found?.name ?? null, p_title: found?.title ?? null, p_phone: found?.phone ?? null, p_email: found?.email ?? null, p_url: pageUrl, p_evidence: { code, tried, worker: WORKER } });
        out.push({ provider_id: p.provider_id, status: found ? "found" : "not_found" });
      });
      return j({ ok: true, mode, providers: out, firecrawlRemainingAboveReserve: fcRemaining, ms: Date.now() - t0, workerVersion: VERSION });
    }
    // v0.19.0 (11 Oct 2026, Platform Admin Feature 4): central pages found by Firecrawl. One map of the provider's own site
    // (about 1 credit); fixed rules pick the likeliest key-dates, international-fee and English-requirements pages, kept as
    // suggestions for a person to attach (pipeline.provider_central_search).
    if (mode === "central_find") {
      const provs: { provider_id: string; name: string; website: string }[] = await rpc("svc_central_find_next", { p_limit: Math.min(Number(body.limit || 4), 10) });
      const out: unknown[] = [];
      await pool(provs, 2, async (p) => {
        let site: URL; try { site = new URL(/^https?:/i.test(p.website) ? p.website : "https://" + p.website) } catch { await rpc("svc_central_find_record", { p_provider_id: p.provider_id, p_found: [], p_evidence: { error: "the website address cannot be read", worker: WORKER } }); out.push({ provider_id: p.provider_id, status: "bad_website" }); return }
        // v0.64.0 (F-AER.01): a provider AER source discovery asked about gets one targeted entry-requirements search of its own website when the whole-site map is
        // refused (its refresh interval is not due) or found no entry page; the database decides whether it is wanted and whether the credit may be spent
        const wantEntry = !!(await rpc("svc_aer_entry_search_wanted", { p_provider_id: p.provider_id }).catch(() => false));
        const entrySearch = async (): Promise<string> => {
          if (!(await useFc("central_entry_search", p.provider_id, site.origin, true))) return "entry_search_refused";
          try {
            const q = await fcx.map({ url: site.origin, search: ENTRY_SEARCH, limit: wsNum("map_limit_central_search", 200), sitemap: "include", includeSubdomains: true }, { use_case: "central_entry_search", provider_id: p.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
            if (fcFailed(q)) throw new Error(q.rec.error || "entry search failed");
            if (!q.ok) { await rpc("svc_central_entry_record", { p_provider_id: p.provider_id, p_found: [], p_evidence: { error: `entry search ${q.http}`, worker: WORKER } }); return "entry_search_failed" }
            const ls = q.raw.map((x: any) => typeof x === "string" ? { url: x } : { url: x?.url, title: x?.title }).filter((x: any) => typeof x.url === "string");
            const ef = entryCandidates(ls, site.hostname);
            await rpc("svc_central_entry_record", { p_provider_id: p.provider_id, p_found: ef, p_evidence: { site: site.origin, search: ENTRY_SEARCH, addresses: ls.length, worker: WORKER } });
            return ef.length ? "entry_found" : "entry_none";
          } catch (e) { await rpc("svc_central_entry_record", { p_provider_id: p.provider_id, p_found: [], p_evidence: { error: e instanceof Error ? e.message : String(e), worker: WORKER } }); return "entry_search_failed" }
        };
        { const g = await useFcWhy("central_map", p.provider_id, site.origin, true);
          if (!g.ok) {
            if (wantEntry) { out.push({ provider_id: p.provider_id, status: await entrySearch() }); return }
            await rpc("svc_central_find_record", { p_provider_id: p.provider_id, p_found: null, p_evidence: { note: `Firecrawl refused: ${g.why}`, refusal: g.why, worker: WORKER } }); out.push({ provider_id: p.provider_id, status: g.why }); return } }
        try {
          const mp = await fcx.map({ url: site.origin, limit: wsNum("map_limit_central", 5000), sitemap: "include", includeSubdomains: true }, { use_case: "central_map", provider_id: p.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out
          if (fcFailed(mp)) throw new Error(mp.rec.error || "map failed");
          if (!mp.ok) { await rpc("svc_central_find_record", { p_provider_id: p.provider_id, p_found: [], p_evidence: { error: `map ${mp.http}`, worker: WORKER } }); out.push({ provider_id: p.provider_id, status: "map_failed" }); return }
          const links = mp.raw.map((x: any) => typeof x === "string" ? { url: x } : { url: x.url, title: x.title }).filter((x: any) => typeof x.url === "string");
          let found = centralCandidates(links, site.hostname); const searched: string[] = [];
          // a targeted map (about 1 credit) for each kind the whole-site map found no strong page of
          for (const kind of weakKinds(found)) {
            if (!(await useFc("central_map", p.provider_id, site.origin, true))) break;
            const q = await fcx.map({ url: site.origin, search: CENTRAL_SEARCH[kind], limit: wsNum("map_limit_central_search", 200), sitemap: "include", includeSubdomains: true }, { use_case: "central_map", provider_id: p.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
            searched.push(`${kind}:${q.http ?? "error"}`);
            for (const x of q.raw) { const l = typeof x === "string" ? { url: x } : { url: x?.url, title: x?.title }; if (typeof l.url === "string") links.push(l) }
          }
          if (searched.length) found = centralCandidates(links, site.hostname);
          await rpc("svc_central_find_record", { p_provider_id: p.provider_id, p_found: found, p_evidence: { site: site.origin, addresses: links.length, searched, worker: WORKER } });
          // v0.64.0 (F-AER.01): the whole-site map found no entry page a reader would take (score 4 or more): one targeted entry search when AER discovery asked
          const entry = wantEntry && !found.some((c) => c.kind === "entry_requirements" && c.score >= 4) ? await entrySearch() : null;
          out.push({ provider_id: p.provider_id, status: "done", addresses: links.length, found: found.length, ...(entry ? { entry } : {}) });
        } catch (e) { await rpc("svc_central_find_record", { p_provider_id: p.provider_id, p_found: [], p_evidence: { error: e instanceof Error ? e.message : String(e), worker: WORKER } }); out.push({ provider_id: p.provider_id, status: "error" }) }
      });
      return j({ ok: true, mode, providers: out, ms: Date.now() - t0, workerVersion: WORKER });
    }
    // v0.31.0 (18 Oct 2026, bug 18/10-01, Platform Admin 20:35 "validate or change the website in the adapter builder"): Check website and
    // Change website. The address's home page is read now (directly; through the scraper, about 1 credit, only when the site refuses a direct
    // read). What it shows is recorded; the verdict and any change are decided in the database (svc_provider_website_check_record).
    if (mode === "site_check") {
      const items: { id: string; provider_id: string; url: string; name: string; trading: string | null; country: string | null; cricos: string | null; dli: string | null; register_site: string | null }[] =
        await rpc("svc_provider_website_check_next", { p_limit: Math.min(Number(body.limit || 5), 10) });
      const contexts = items.length ? await rpc("svc_website_check_context_v1", { p_checks: items.map(it => it.id) }) : {};
      const skipDomains: string[] = await rpc("svc_reference_domains", { p_use: "not_provider_site" });
      if (!Array.isArray(skipDomains) || skipDomains.length === 0) return j({ ok: false, mode, error: "reference sources list is empty or unavailable" }, 503);
      const skip = (host: string) => { const h = host.toLowerCase(); return skipDomains.some((d) => d.includes(".") ? (h === d || h.endsWith("." + d)) : new RegExp("(^|\\.)" + d.replace(/[^a-z0-9-]/g, "")).test(h)); };
      const bare = (h: string) => h.toLowerCase().replace(/^www\./, "");
      const out: unknown[] = [];
      await pool(items, 3, async (it) => {
        const res: Record<string, unknown> = { url: it.url, worker: WORKER };
        let origin = "";
        try { origin = new URL(it.url).origin } catch { /* recorded below */ }
        if (!origin) { res.answers = false; res.note = "not a web address"; out.push({ id: it.id, ...(await rpc("svc_provider_website_check_record", { p_id: it.id, p_result: res })) }); return }
        const cc = String(it.country || "AU").toUpperCase(), code = String(it.cricos || "").toUpperCase();
        let html = "", http: number | null = null, finalUrl = origin + "/", via = "direct";
        const discovery = contexts[it.id];
        if (discovery && !discovery.active) {
          res.answers = false; res.note = "Discovery attempt already finished";
          out.push({ id: it.id, ...(await rpc("svc_provider_website_check_record", { p_id: it.id, p_result: res })) });
          return;
        }
        const retained = discovery?.stored || discovery?.identity_pages?.[0];
        if (retained) {
          const held = await readEvidenceCopy(c, retained.path);
          if ((await sha256Hex(held)) !== retained.sha) throw Error("Stored website check hash differs");
          html = held; finalUrl = retained.url; via = "stored";
        }
        if (!discovery) try {
          const r = await fetch(origin + "/", { headers: { "user-agent": UA, accept: "text/html,application/xhtml+xml" }, redirect: "follow", signal: AbortSignal.timeout(15000) });
          http = r.status; finalUrl = r.url || finalUrl; html = r.ok ? await r.text() : "";
        } catch (e) { res.fetch_error = e instanceof Error ? e.message.slice(0, 200) : String(e).slice(0, 200) }
        const needsPage = !html || (http !== null && [401, 403, 429, 503].includes(http));
        const allowRead = needsPage && (discovery
          ? await rpc("svc_website_check_spend_v1", { p_check: it.id, p_available: Boolean(fc?.secret && fcRemaining >= 1) })
          : await useFc("site_verify", it.provider_id, origin + "/", true));
        if (allowRead) {
          if (discovery) fcRemaining--;
          // v0.94.0 (R7): a home page the scraper rendered with a 4xx/5xx status is not taken as the site answering
          const sc = await fcx.scrape({ proxy: discovery ? "basic" : FC_PROXY, url: origin + "/", formats: ["rawHtml"], onlyMainContent: false, waitFor: 1500, ...(/^[A-Z]{2}$/.test(cc) ? { location: { country: cc, ...(discovery ? { languages: ["en"] } : {}) } } : {}) }, { use_case: "site_check", provider_id: it.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out
          if (discovery && (sc.page_status === 404 || sc.page_status === 410)) res.discovery_observation = "HTTP_NOT_FOUND";
          if (fcFailed(sc)) res.scraper_error = String(sc.rec.error || "").slice(0, 200);
          else if (sc.soft_error) res.scraper_page_status = sc.page_status;
          if (sc.html && (!discovery || (!fcFailed(sc) && !sc.soft_error && sc.finalUrl))) { if (discovery) http = sc.page_status ?? http; html = sc.html; via = "scraper"; finalUrl = sc.finalUrl || finalUrl }
        }
        if (discovery && html) {
          if (challengeMarker(html)) { html = ""; res.discovery_observation = "CHALLENGE"; }
          else if (!pageIsEnglish(html)) { html = ""; res.discovery_observation = "NOT_ENGLISH"; }
          else if (bare(new URL(finalUrl).hostname) !== discovery.host) { html = ""; res.discovery_observation = "HOST_MISMATCH"; }
        }
        let host = bare(new URL(origin).hostname);
        try { host = bare(new URL(finalUrl).hostname); res.final_url = new URL(finalUrl).origin } catch { res.final_url = origin }
        const text = html ? htmlToText(html) : "";
        res.http = http; res.via = via; res.answers = html.length > 500; res.host = host;
        res.redirected = host !== bare(new URL(origin).hostname);
        res.third_party = skip(host);
        res.title = html ? titleOf(html).slice(0, 200) : null;
        res.cricos_code = code.length >= 5 ? code : null;
        res.cricos_on_site = code.length >= 5 && text ? new RegExp("(^|[^0-9A-Z])" + code.split("").join("\\s?") + "([^0-9A-Z]|$)", "i").test(text) : (code.length >= 5 ? false : null);
        res.name_basis = html ? (siteNameMatch(html, text, it.name, it.dli || "", host) || (it.trading ? siteNameMatch(html, text, it.trading, "", host) : null)) : null;
        res.domain_fits = domainFitsName(host, siteNorm(it.name)) || (it.trading ? domainFitsName(host, siteNorm(it.trading)) : false);
        let reg: string | null = null; try { reg = it.register_site ? bare(new URL(it.register_site).hostname) : null } catch { /* none */ }
        res.register_site = it.register_site; res.register_match = reg ? reg === host : null;
        if (discovery) {
          const capture = async (source: string, url: string) => {
            if (!source || challengeMarker(source) || !pageIsEnglish(source)) return;
            const bytes = new TextEncoder().encode(source);
            if (bytes.byteLength > discovery.max_bytes) return;
            const proof = websiteCheckProof({ url, host: discovery.host, html: source, text: htmlToText(source),
              title: titleOf(source), registers: discovery.registers, names: [it.name, it.trading],
              city: discovery.city, postcode: discovery.postcode, phone: discovery.phone, email: discovery.email,
              country: it.country, directory: skip(new URL(url).hostname) });
            if (!proof) return;
            const digest = await sha256(bytes);
            const path = `layer2/website-discovery/${it.provider_id}/${digest}.html`;
            const upload = await c.storage.from("evidence").upload(path, bytes, { contentType: "text/html", upsert: false });
            checkWebsiteUpload(upload.error);
            const receipt = await rpc("svc_website_check_capture_v1", { p_check: it.id, p_url: url,
              p_sha: digest, p_bytes: bytes.byteLength, p_proof: proof });
            res.website_evidence_id ??= receipt;
          };
          await capture(html, finalUrl);
          for (const page of discovery.identity_pages || []) {
            if (page.url === finalUrl) continue;
            const copy = await readEvidenceCopy(c, page.path);
            if ((await sha256Hex(copy)) !== page.sha) throw Error("Stored identity page hash differs");
            await capture(copy, page.url);
          }
        }
        out.push({ id: it.id, ...(await rpc("svc_provider_website_check_record", { p_id: it.id, p_result: res })) });
      });
      return j({ ok: true, mode, items: items.length, checks: out, firecrawlRemainingAboveReserve: fcRemaining, ms: Date.now() - t0, workerVersion: VERSION });
    }
    if (mode === "find_site") {
      const provs: { provider_id: string; name: string; trading: string | null; cricos: string; country?: string; dli?: string }[] = await rpc("svc_coverage_site_next", { p_limit: Math.min(Number(body.limit || 5), 10) });
      const out: unknown[] = [];
      // v0.6.4: sites that are never a university's own website come from Reference sources (use not_provider_site),
      // managed in the admin, instead of a fixed pattern here. No list means no search (fail closed).
      const skipDomains: string[] = await rpc("svc_reference_domains", { p_use: "not_provider_site" });
      if (!Array.isArray(skipDomains) || skipDomains.length === 0) return j({ ok: false, mode, error: "reference sources list is empty or unavailable" }, 503);
      const SKIP = { test: (host: string) => { const h = host.toLowerCase(); return skipDomains.some((d) => d.includes(".") ? (h === d || h.endsWith("." + d)) : new RegExp("(^|\\.)" + d.replace(/[^a-z0-9-]/g, "")).test(h)); } };
      // Decision 220: a Canadian provider's site, found by name. Accepted only on a .ca host (not a directory or
      // register) whose home page names the provider or prints its IRCC DLI number.
      // v0.19.0 (11 Oct 2026, Platform Admin "search every provider without a website"): the same search by name for every
      // country without a register code to check against (New Zealand on a .nz host, Australia without a CRICOS code on a
      // .au host, any other country on any host that is not a directory or register), for every provider, not only targets.
      // v0.19.1 (11 Oct 2026): a home page that refuses a direct read (403, 429, a gatekeeper) is read through the scraper
      // (about 1 credit), so a provider behind a gatekeeper can still be verified (George Brown, georgebrown.ca answered 403).
      const viaScraper = async (providerId: string, url: string, cc: string): Promise<{ html: string; finalUrl: string } | null> => {
        if (!(await useFc("site_verify", providerId, url, true))) return null;
        // v0.94.0 (R7): through the one client; a home page rendered with a 4xx/5xx status is not a site answering
        const sc = await fcx.scrape({ proxy: FC_PROXY, url, formats: ["rawHtml"], onlyMainContent: false, waitFor: 1500, ...(/^[A-Z]{2}$/.test(cc) ? { location: { country: cc } } : {}) }, { use_case: "find_site", provider_id: providerId }, { timeoutMs: 60000 });  // fixed: API time-out
        return sc.html ? { html: sc.html, finalUrl: sc.finalUrl || url } : null;
      };
      const tldOk = (host: string, cc: string) => cc === "CA" ? host.endsWith(".ca") : cc === "NZ" ? host.endsWith(".nz") : cc === "AU" ? host.endsWith(".au") : true;
      const findCanadianSite = async (p: { provider_id: string; name: string; dli?: string }, cc = "CA") => {
        const query = `${p.name} official website`;
        if (!(await useFc("search", p.provider_id, p.name, true))) { await rpc("svc_coverage_site_record", { p_provider_id: p.provider_id, p_website: null, p_evidence: { note: "Firecrawl budget reserve reached" } }); return { provider_id: p.provider_id, status: "budget" } }
        let accepted: string | null = null, basis: string | null = null; const tried: unknown[] = [];
        try {
          const sr = await fcx.search({ query, limit: wsNum("search_results_website", 8), ...(/^[A-Z]{2}$/.test(cc) ? { country: cc } : {}) }, { use_case: "find_site", provider_id: p.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
          if (fcFailed(sr)) throw new Error(sr.rec.error || "search failed");
          const results = sr.raw.map((x: any) => ({ url: x.url })).filter((x: any) => typeof x.url === "string");
          const seenHosts = new Set<string>();
          for (const res of results) {
            let u: URL; try { u = new URL(res.url) } catch { continue }
            const host = u.hostname.toLowerCase();
            if (!tldOk(host, cc) || SKIP.test(host) || seenHosts.has(host)) { tried.push({ page: res.url, skipped: true }); continue }
            seenHosts.add(host);
            try {
              const h = await fetch(u.origin + "/", { headers: { "user-agent": UA }, redirect: "follow", signal: AbortSignal.timeout(15000) });
              let html = h.ok ? await h.text() : "", via = "direct", hUrl = h.url || u.origin;
              if (!html || [401, 403, 429, 503].includes(h.status)) { const sc = await viaScraper(p.provider_id, u.origin + "/", cc); if (sc) { html = sc.html; hUrl = sc.finalUrl; via = "scraper" } }
              let finalHost = host; try { finalHost = new URL(hUrl).hostname.toLowerCase() } catch { /* keep */ }
              const b = tldOk(finalHost, cc) && !SKIP.test(finalHost) ? siteNameMatch(html, htmlToText(html), p.name, p.dli || "", finalHost) : null;
              tried.push({ page: u.origin + "/", http: h.status, via, basis: b });
              if (b) { accepted = new URL(hUrl).origin; basis = b; break }
            } catch { tried.push({ page: u.origin + "/", error: true }) }
            if (seenHosts.size >= 4) break;
          }
        } catch (e) { tried.push({ error: e instanceof Error ? e.message : String(e) }) }
        await rpc("svc_coverage_site_record", { p_provider_id: p.provider_id, p_website: accepted, p_evidence: { query, country: cc, tried, accepted, basis, worker: WORKER } });
        return { provider_id: p.provider_id, status: accepted ? "found" : "not_found", website: accepted, basis };
      };
      // v0.21.6: the official registers. Register hosts and links that are never a provider's own website.
      const REGISTERS: { key: string; site: string; page: RegExp }[] = [
        { key: "training_gov_au", site: "training.gov.au", page: /^https?:\/\/(www\.)?training\.gov\.au\/(Organisation|organisation)\/Details\/[0-9A-Za-z]+/ },
        { key: "teqsa", site: "teqsa.gov.au", page: /^https?:\/\/(www\.)?teqsa\.gov\.au\/national-register\/provider\/[^/?#]+/ },
      ];
      const NOT_OWN = /(^|\.)(gov\.au|facebook\.com|linkedin\.com|instagram\.com|twitter\.com|x\.com|youtube\.com|google\.[a-z.]+|apple\.com|microsoft\.com|w3\.org|cloudflare\.com|gstatic\.com|googleapis\.com|addthis\.com|sharethis\.com|abr\.business\.gov\.au)$/i;
      const registerSite = async (p: { provider_id: string; name: string; trading: string | null }, code: string, codeRe: RegExp) => {
        const tried: unknown[] = []; let rto: string | null = null;
        for (const reg of REGISTERS) {
          if (!(await useFc("search", p.provider_id, `"${p.name}" site:${reg.site}`, true))) return { accepted: null, basis: null, register: null, rto, tried, budget: true };
          let regPage: string | null = null;
          try {
            const sr = await fcx.search({ query: `"${p.name}" site:${reg.site}`, limit: wsNum("search_results_register", 5), country: "AU" }, { use_case: "find_site_register", provider_id: p.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
            if (fcFailed(sr)) throw new Error(sr.rec.error || "search failed");
            const urls: string[] = sr.raw.map((x: any) => String(x?.url || "")).filter(Boolean);
            regPage = urls.find((u) => reg.page.test(u)) || null;
            tried.push({ register: reg.key, results: urls.length, page: regPage });
          } catch (e) { tried.push({ register: reg.key, error: e instanceof Error ? e.message : String(e) }) }
          if (!regPage) continue;
          const m = regPage.match(/Details\/([0-9A-Za-z]+)/); if (reg.key === "training_gov_au" && m) rto = m[1];
          // the register page is rendered by script: read it through the scraper (1 credit), links only
          if (!(await useFc("site_verify", p.provider_id, regPage, true))) return { accepted: null, basis: null, register: reg.key, rto, tried, budget: true };
          let links: string[] = [], text = "";
          {
            // v0.94.0 (R7): a register page rendered with a 4xx/5xx status gives no links and no text
            const sc = await fcx.scrape({ proxy: FC_PROXY, url: regPage, formats: ["links", "markdown"], onlyMainContent: true, waitFor: 2500, location: { country: "AU" } }, { use_case: "find_site_register", provider_id: p.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out
            if (fcFailed(sc)) { tried.push({ register: reg.key, page: regPage, error: sc.rec.error }); continue }
            links = sc.links; text = sc.markdown;
            if (sc.soft_error) tried.push({ register: reg.key, page: regPage, page_status: sc.page_status });
          }
          // the register must be about this provider: its CRICOS code or its name on the page
          const about = codeRe.test(text) || siteNorm(text).includes(siteNorm(p.name)) || (p.trading ? siteNorm(text).includes(siteNorm(p.trading)) : false);
          const hosts: string[] = [];
          for (const l of links) { let u: URL; try { u = new URL(l) } catch { continue } const h = u.hostname.toLowerCase().replace(/^www\./, ""); if (!/^https?:$/.test(u.protocol) || NOT_OWN.test(h) || SKIP.test(h) || hosts.includes(h)) continue; hosts.push(h) }
          tried.push({ register: reg.key, page: regPage, about, listed: hosts.slice(0, 5) });
          if (!about) continue;
          let soleOk: string | null = null;
          for (const h of hosts.slice(0, 3)) {
            const origin = "https://" + h + "/";
            try {
              const res = await fetch(origin, { headers: { "user-agent": UA }, redirect: "follow", signal: AbortSignal.timeout(15000) });
              let html = res.ok ? await res.text() : "", finalUrl = res.url || origin;
              if (!html || [401, 403, 429, 503].includes(res.status)) { const sc = await viaScraper(p.provider_id, origin, "AU"); if (sc) { html = sc.html; finalUrl = sc.finalUrl } }
              let fh = h; try { fh = new URL(finalUrl).hostname.toLowerCase() } catch { /* keep */ }
              if (SKIP.test(fh)) { tried.push({ register: reg.key, site: origin, refused: "directory" }); continue }
              const codeOn = codeRe.test(htmlToText(html)), fits = domainFitsName(fh, siteNorm(p.name)) || (p.trading ? domainFitsName(fh, siteNorm(p.trading)) : false);
              tried.push({ register: reg.key, site: origin, http: res.status, code_on_home: codeOn, name_fits: fits });
              if (codeOn || fits) return { accepted: new URL(finalUrl).origin, basis: `register_${reg.key}_${codeOn ? "code" : "name"}`, register: reg.key, rto, tried, budget: false };
              if (hosts.length === 1 && html.length > 500 && !SKIP.test(fh)) soleOk = new URL(finalUrl).origin;
            } catch { tried.push({ register: reg.key, site: origin, error: true }) }
          }
          // v0.21.6: the register's page is about this provider (its CRICOS code or name on it) and lists exactly one website, which answers:
          // the register is the official record, so its one listed website is accepted (ANE College: training.gov.au lists ane.edu.au)
          if (soleOk) return { accepted: soleOk, basis: `register_${reg.key}_listed`, register: reg.key, rto, tried, budget: false };
        }
        return { accepted: null, basis: null, register: null, rto, tried, budget: false };
      };
      await pool(provs, 3, async (p) => {
        const cc = String(p.country || "AU").toUpperCase();
        const code = String(p.cricos || "").toUpperCase();
        if (cc !== "AU" || code.length < 5) { out.push(await findCanadianSite(p, cc)); return }
        if (code.length < 5) { await rpc("svc_coverage_site_record", { p_provider_id: p.provider_id, p_website: null, p_evidence: { note: "no CRICOS provider code to check a site against", worker: WORKER } }); out.push({ provider_id: p.provider_id, status: "no_code" }); return }
        const codeRe = new RegExp("(^|[^0-9A-Z])" + code.split("").join("\\s?") + "([^0-9A-Z]|$)", "i");
        // v0.21.6 (13 Oct 2026, Platform Admin: "learn and establish how best to find the uni official website; directory sites never
        // give the provider website, don't search them for it; use training.gov.au or ASQA, CRICOS/RTO code; flag the exceptions"):
        // the official registers come first. A provider with no website in the CRICOS register is looked up on training.gov.au (the
        // national register of RTOs, which ASQA regulates) and then on the TEQSA National Register (higher education); the website the
        // register lists is accepted only when its home page shows the provider's CRICOS code or its address fits the provider's name.
        // Then the CRICOS-code search as before. Directories are never searched or accepted (svc_fc_spend refuses them too).
        const regFind = await registerSite(p, code, codeRe);
        if (regFind.accepted) {
          await rpc("svc_coverage_site_record", { p_provider_id: p.provider_id, p_website: regFind.accepted, p_evidence: { register: regFind.register, rto: regFind.rto, tried: regFind.tried, accepted: regFind.accepted, basis: regFind.basis, worker: WORKER } });
          out.push({ provider_id: p.provider_id, status: "found", website: regFind.accepted, basis: regFind.basis }); return;
        }
        if (regFind.budget) { out.push({ provider_id: p.provider_id, status: "budget" }); await rpc("svc_coverage_site_record", { p_provider_id: p.provider_id, p_website: null, p_evidence: { note: "Firecrawl budget reserve reached", tried: regFind.tried } }); return }
        if (!(await useFc("search", p.provider_id, p.name, true))) { out.push({ provider_id: p.provider_id, status: "budget" }); await rpc("svc_coverage_site_record", { p_provider_id: p.provider_id, p_website: null, p_evidence: { note: "Firecrawl budget reserve reached" } }); return }
        let accepted: string | null = null; const tried: unknown[] = [...regFind.tried];
        try {
          const sr = await fcx.search({ query: `${p.name} CRICOS ${code}`, limit: wsNum("search_results_cricos", 8), country: "AU" }, { use_case: "find_site", provider_id: p.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
          if (fcFailed(sr)) throw new Error(sr.rec.error || "search failed");
          const results = sr.raw.map((x: any) => ({ url: x.url, title: x.title })).filter((x: any) => typeof x.url === "string");
          const seenHosts = new Set<string>();
          for (const res of results) {
            let u: URL; try { u = new URL(res.url) } catch { continue }
            if (SKIP.test(u.hostname) || seenHosts.has(u.hostname)) continue; seenHosts.add(u.hostname);
            for (const page of [u.origin + "/", res.url]) {
              try {
                const h = await fetch(page, { headers: { "user-agent": UA }, redirect: "follow", signal: AbortSignal.timeout(15000) });
                let html = h.ok ? await h.text() : "";
                if (!html || [401, 403, 429, 503].includes(h.status)) { const sc = await viaScraper(p.provider_id, page, "AU"); if (sc) html = sc.html }
                const found = codeRe.test(htmlToText(html));
                // v0.17.32: the code on the site's home page, or on a deeper page when the address fits the provider's name
                let finalHost = u.hostname.toLowerCase(); try { finalHost = new URL(h.url || page).hostname.toLowerCase() } catch { /* keep */ }
                const home = page === u.origin + "/", fits = domainFitsName(finalHost, siteNorm(p.name)) || (p.trading ? domainFitsName(finalHost, siteNorm(p.trading)) : false)
                const ok = found && (home || fits) && !SKIP.test(finalHost);
                tried.push({ page, http: h.status, code_found: found, home, name_fits: fits });
                if (ok) { accepted = new URL(h.url || page).origin; break }
              } catch { tried.push({ page, error: true }) }
            }
            if (accepted || seenHosts.size >= 4) break;
          }
        } catch (e) { tried.push({ error: e instanceof Error ? e.message : String(e) }) }
        await rpc("svc_coverage_site_record", { p_provider_id: p.provider_id, p_website: accepted, p_evidence: { query: `${p.name} CRICOS ${code}`, tried, accepted, rto: regFind.rto, ...(accepted ? { basis: "cricos_code" } : {}), worker: WORKER } });
        out.push({ provider_id: p.provider_id, status: accepted ? "found" : "not_found", website: accepted });
      });
      return j({ ok: true, mode, providers: out, firecrawlRemainingAboveReserve: fcRemaining, ms: Date.now() - t0, workerVersion: VERSION });
    }
    // v0.7.0: scholarship sweep. Each active scholarship's own provider page is read (robots.txt respected; Firecrawl
    // only when a direct read is refused or script-only), kept as gzipped evidence, and deterministic facts are recorded.
    if (mode === "scholarship_read") {
      const items: { scholarship_id: string; url: string; name: string; provider_id: string; currency?: string; url_source?: string; names?: string[] }[] = await rpc("svc_scholarship_read_next", { p_limit: Math.min(Number(body.limit || 20), wsNum("scholarship.read_max", 40)) });
      const tally: Record<string, number> = {}; const applied: unknown[] = [];
      // v0.17.42: pages are read six at a time but recorded at most two at a time (each record rebuilds course links and takes
      // 1-2 seconds; six at once pushed some past the database's 8-second limit)
      let recSlots = 2; const recWait: (() => void)[] = [];
      const recLock = async () => { if (recSlots > 0) { recSlots--; return } await new Promise<void>((ok) => recWait.push(ok)) };
      const recUnlock = () => { const n = recWait.shift(); if (n) n(); else recSlots++ };
      await pool(items, 6, async (it) => {
        // v0.17.40: an item not started in time stays leased and is picked again after the lease (10 minutes)
        if (Date.now() - t0 > BUDGET_MS - 30000) { tally.deferred = (tally.deferred || 0) + 1; return }
        const pg = await readSchPage(it.url, it.provider_id);  // v0.58.0: award sections and redirected-away pages (F5, F7)
        let status = pg.status, http: number | null = pg.http, via: string | null = pg.via, finalUrl = pg.finalUrl || it.url;
        const html = pg.status === "read" ? pg.html : "";
        let path: string | null = null, sha: string | null = null, facts: unknown = null;
        // v0.4.0: the page must name the scholarship before anything from it is used
        const hd = status === "read" ? pageHeadings(html) : null;
        const nc = hd ? { ...nameOnPage(it.name, hd.primary, providerTokens(it.names || []), hd.secondary), headings: hd, extractor: SCH_VERSION } : null;
        if (status === "read" && !nc!.ok) { status = "name_mismatch"; facts = { name_check: nc, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), final_url: finalUrl } }
        // a discovered page must be about a scholarship (a research-project page can carry the same title)
        if (status === "read" && it.url_source === "discovered" && !/(scholarship|stipend|bursary|tuition|\baward|\bgrant|\bprize|fee (?:reduction|remission|discount|waiver))/i.test(mainText(html).slice(0, 8000))) {
          status = "name_mismatch"; facts = { name_check: { ...nc, ok: false, basis: "not_a_scholarship_page" }, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), final_url: finalUrl };
        }
        if (status === "read") {
          const t = titleOf(html) + " " + h1Of(html);
          facts = { ...scholarshipFacts(html, t, it.name, it.currency || null), page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), final_url: finalUrl, extractor: SCH_VERSION, name_check: nc };
          if (it.url_source === "admitted") { let h = ""; try { h = new URL(it.url).hostname } catch { /* */ } (facts as any).admission = admissionCheck(html, finalUrl, [h, new URL(finalUrl).hostname]) }
          const gz = await gzip(html); sha = await sha256(new TextEncoder().encode(html));
          path = `layer2/AU/scholarships/${it.provider_id}/${it.scholarship_id}/${sha}.html.gz`;
          const up = await c.storage.from("evidence").upload(path, gz, { contentType: "application/gzip", upsert: true });
          if (up.error) { path = null; sha = null }
        }
        // v0.17.41: a record that hits the database time limit is tried once more; if it fails again the page stays leased and
        // is read again after the lease, and the rest of the run carries on (one slow record no longer fails the whole call)
        const recArgs = { p_scholarship_id: it.scholarship_id, p_read_status: status, p_http_status: http, p_fetched_via: via, p_final_url: finalUrl, p_storage_path: path, p_sha256: sha, p_facts: facts };
        let res: any = null;
        await recLock();
        try {
          try { res = await rpc("svc_scholarship_read_record", recArgs) }
          catch { await new Promise((ok) => setTimeout(ok, 1500)); try { res = await rpc("svc_scholarship_read_record", recArgs) } catch { tally.record_failed = (tally.record_failed || 0) + 1; return } }
        } finally { recUnlock() }
        if (res?.changes?.length) applied.push({ scholarship_id: it.scholarship_id, changes: res.changes });
        tally[status] = (tally[status] || 0) + 1;
      });
      return j({ ok: true, mode, items: items.length, tally, applied, readVia: "scraper", firecrawlRemainingAboveReserve: fcRemaining, scholarshipFirecrawlLeft: schLeft, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER, scholarshipExtractor: SCH_VERSION });
    }
    // 1 Oct 2026 (Decision 204): course-link search runs here, a bounded number at a time, instead of through the
    // database's outbound queue (pg_net), which sends in rounds of 200 and waits for the slowest call. Each result is
    // recorded through public.svc_course_link_search_record (same pick, bind and title-search rules as before).
    if (mode === "link_search") {
      const items: { course_id: string; provider_id: string; stage: string; query: string }[] =
        await rpc("svc_course_link_search_next", { p_limit: Math.min(Number(body.limit || 40), 120) });
      let searched = 0, found = 0, failed = 0;
      // v0.59.5 (workstream F; reading.link_search_share_on, ships off): one paid search per distinct query, its answer recorded for every course
      // row with that query; an earlier answer for the same query inside the lookback window is recorded again with no new search (link-share.ts)
      if (linkSearchShareOn(ws)) {
        const groups = linkSearchGroups(items);
        const prior: Record<string, string[]> = (await rpc("svc_course_link_search_prior_v1", { p_queries: groups.map((g) => g.key) }).catch(() => null)) || {};
        let reused = 0, shared = 0;
        const recordAll = async (g: { items: typeof items }, http: number, urls: string[], err: string | null) => {
          for (const it of g.items) if (await rpc("svc_course_link_search_record", { p_course_id: it.course_id, p_http: http, p_urls: urls, p_error: err }) === "found") found++;
        };
        await pool(groups, Math.min(Number(body.concurrency || 6), 10), async (g) => {
          if (Array.isArray(prior[g.key])) { reused += g.items.length; await recordAll(g, 200, prior[g.key].map(String), null); return }
          if (Date.now() - t0 > BUDGET_MS) { await recordAll(g, 0, [], "time budget"); return }
          const g0 = g.items[0];
          { const u = await useFcWhy("course_link_search", g0.provider_id, g.query);
            if (!u.ok) { await recordAll(g, 0, [], u.why === "target_list_refused" ? "target_list_refused" : "credit budget"); return } }
          let http = 0, urls: string[] = [], err: string | null = null;
          try {
            const sr = await fcx.search({ query: g.query, limit: wsNum("search_results_scholarship_search", 5) }, { use_case: "link_search", provider_id: g.items[0]?.provider_id ?? null }, { timeoutMs: 45000, version: "v1" });  // fixed: API time-out
            if (fcFailed(sr)) throw new Error(sr.rec.error || "search failed");
            http = sr.http ?? 0;
            urls = Array.isArray(sr.d?.data) ? sr.d.data.map((x: { url?: string }) => String(x?.url || "")).filter(Boolean) : [];
            if (!(sr.http !== null && sr.http < 400)) err = String(sr.d?.error || `HTTP ${sr.http}`);
          } catch (e) { err = e instanceof Error ? e.message : String(e) }
          searched++; if (err) failed++; shared += g.items.length - 1;
          await recordAll(g, http, urls, err);
        });
        return j({ ok: true, mode, workerVersion: VERSION, worker: WORKER, picked: items.length, queries: groups.length, searched, reused, shared, found, failed, ms: Date.now() - t0 });
      }
      await pool(items, Math.min(Number(body.concurrency || 6), 10), async (it) => {
        if (Date.now() - t0 > BUDGET_MS) { await rpc("svc_course_link_search_record", { p_course_id: it.course_id, p_http: 0, p_urls: [], p_error: "time budget" }); return }
        { const g = await useFcWhy("course_link_search", it.provider_id, it.query);
          // a real budget stop re-queues without an attempt ("credit budget"); a target-list refusal is named and counted, never looped
          if (!g.ok) { await rpc("svc_course_link_search_record", { p_course_id: it.course_id, p_http: 0, p_urls: [], p_error: g.why === "target_list_refused" ? "target_list_refused" : "credit budget" }); return } }
        let http = 0, urls: string[] = [], err: string | null = null;
        try {
          const sr = await fcx.search({ query: it.query, limit: wsNum("search_results_scholarship_search", 5) }, { use_case: "link_search", provider_id: it.provider_id ?? null, course_id: it.course_id }, { timeoutMs: 45000, version: "v1" });  // fixed: API time-out
          if (fcFailed(sr)) throw new Error(sr.rec.error || "search failed");
          http = sr.http ?? 0;
          urls = Array.isArray(sr.d?.data) ? sr.d.data.map((x: { url?: string }) => String(x?.url || "")).filter(Boolean) : [];
          if (!(sr.http !== null && sr.http < 400)) err = String(sr.d?.error || `HTTP ${sr.http}`);
        } catch (e) { err = e instanceof Error ? e.message : String(e) }
        searched++; if (err) failed++;
        if (await rpc("svc_course_link_search_record", { p_course_id: it.course_id, p_http: http, p_urls: urls, p_error: err }) === "found") found++;
      });
      return j({ ok: true, mode, workerVersion: VERSION, picked: items.length, searched, found, failed, ms: Date.now() - t0 });
    }

    // 1 Oct 2026 (Decision 205): institution-level sources. Search each provider's site for its international fee schedule,
    // English language policy and academic calendar; read each document (PDFs included) as evidence; parse fee rows.
    // Nothing is written to the catalogue here: parsed rows become a proposal a person approves.
    // Decision 227: stored provider documents, parsed again without reading the site (no Firecrawl credit).
    // provider_facts_inspect returns the stored text (or the lines that match "lines") and what the parser makes of it;
    // provider_facts_parse records the parser's proposal for each document.
    // v0.27.0 (17 Oct 2026, CF-247 R18): tests the parser has learnt since a university's English policy was approved (first the Duolingo
    // English Test) are added from the policy's own stored page. The database adds a test for a level only where this reading's IELTS for
    // the level equals the approved IELTS, and only to courses that hold that policy's level default. No Firecrawl, no AI. A page that
    // cannot be read is recorded as checked with its error, so it is not tried again until the parser changes.
    // v0.29.0 (Decision 265, Platform Admin 18 Oct 2026 "Yes, build and read"): companion pages. A university may keep a course fact on a page
    // beside the course page (Melbourne: the English level on "Entry and participation requirements"). Due pages are read directly or through the
    // scraper as set for the university (pipeline.uni_adapter_companions), a copy is kept in the evidence bucket and the university's patterns are
    // read on the page text. Nothing is written to courses here: security.english_level_apply_v1 uses the values with the approved policy.
    if (mode === "companion_read") {
      const items: { course_id: string; provider_id: string; url: string; via: string; patterns: Record<string, string>; code: string; country: string }[] =
        await rpc("svc_companion_next", { p_limit: Math.min(Number(body.limit || 40), 200) }) || [];
      const tally: Record<string, number> = {};
      await pool(items, 3, async (it) => {
        let st = "failed", http: number | null = null, html = "", via: string | null = null;
        if (Date.now() - t0 > BUDGET_MS) { await rpc("svc_companion_record", { p_course_id: it.course_id, p_status: "waiting_scraper", p_http: null, p_via: null, p_path: null, p_sha: null, p_values: null }).catch(() => null); return }
        if (it.via !== "scraper") {
          const d = await readDirect(it.url); st = d.status; http = d.http; via = "direct";
          html = d.html && !/Pardon Our Interruption|Just a moment\.\.\./i.test(d.html) ? d.html : "";
          if (d.html && !html) st = "blocked";
        }
        if (!html && it.via !== "direct") {
          if (await useFc("companion_read", it.provider_id, it.url)) {
            via = "firecrawl";
            const sc = await fcx.scrape({ proxy: FC_PROXY, url: it.url, formats: ["rawHtml"], onlyMainContent: false, waitFor: 1500, timeout: 30000 }, { use_case: "companion_read", provider_id: it.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
            http = Number(sc.page_status ?? (sc.http !== null && sc.http < 400 ? 200 : sc.http ?? 0)) || null;
            html = sc.html;
            st = html ? "read" : http === 404 || http === 410 ? "gone" : http && [401, 403, 406, 429].includes(http) ? "blocked" : "failed";
          } else if (!html) st = "waiting_scraper";
        }
        let path: string | null = null, sha: string | null = null; const values: Record<string, string> = {};
        if (html) {
          const text = htmlToText(html);
          if (text.length < 200) st = "too_thin";
          else {
            st = "read";
            sha = await sha256(new TextEncoder().encode(html));
            path = `layer2/${it.country || "XX"}/companion/${it.provider_id}/${it.course_id}/${sha}.html.gz`;
            const up = await c.storage.from("evidence").upload(path, await gzip(html), { contentType: "application/gzip", upsert: true });
            if (up.error) path = null;
            const pv = patternValues({ patterns: it.patterns || {} }, text, it.code || "");
            for (const f of Object.keys(it.patterns || {})) if (pv[f]) values[f] = pv[f].slice(0, 300);
          }
        }
        await rpc("svc_companion_record", { p_course_id: it.course_id, p_status: st, p_http: http, p_via: via, p_path: path, p_sha: sha, p_values: values }).catch(() => null);
        tally[st] = (tally[st] || 0) + 1; if (Object.keys(values).length) tally.with_values = (tally.with_values || 0) + 1;
      });
      return j({ ok: true, mode, workerVersion: WORKER, pages: items.length, tally, ms: Date.now() - t0 });
    }

    // v0.37.0 (22 Oct 2026, Platform Admin 16:30 "Course list page per provider"): a provider's own course list or course finder page, entered
    // by a person, is read for its course links (in any language: the link text is the course name as the site writes it). Read directly
    // first; through the scraper when the direct read finds too few links (pages drawn by the browser). Follows the list's own next pages up
    // to the set number. The database adds the links to the provider's site addresses, where the page matcher and the AI page match use them.
    // v0.38.0 (22 Oct 2026): the credential a course page states, from the stored page (no fetch, no AI). The database gives the rows and
    // the patterns (pipeline.credential_rules, capture group 1 is the credential) and decides the study level from what is found.
    if (mode === "credential_read") {
      const next: { rows: { course_id: string; evidence_id: string; storage_path: string }[]; rules: { id: number; kind: string; regex: string }[] } =
        await rpc("svc_credential_next", { p_limit: Math.min(Number(body.limit || 50), 200) });
      const rules = (next?.rules || []).flatMap((r) => { try { return [{ ...r, re: new RegExp(r.regex, "gi") }] } catch { return [] } });
      let done = 0, failed = 0; const errors: string[] = [];
      await pool(next?.rows || [], 10, async (r) => {
        try {
          const { data, error } = await c.storage.from("evidence").download(r.storage_path);
          if (error || !data) throw Error(error?.message || "missing");
          const html = await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text();
          const text = htmlToText(html).replace(/\s+/g, " ");
          const found: { rule: number; kind: string; text: string }[] = [];
          for (const rule of rules) {
            rule.re.lastIndex = 0; const seen = new Set<string>();
            for (const m of text.matchAll(rule.re)) {
              const t = String(m[1] || "").trim().slice(0, 120);
              if (t && !seen.has(t.toLowerCase())) { seen.add(t.toLowerCase()); found.push({ rule: rule.id, kind: rule.kind, text: t }) }
              if (seen.size >= 5) break; // fixed: a page lists only a few credentials of its own
            }
          }
          await rpc("svc_credential_record", { p_course_id: r.course_id, p_evidence_id: r.evidence_id, p_found: found }); done++;
        } catch (e) {
          failed++; if (errors.length < 3) errors.push(e instanceof Error ? e.message : String(e));
          await rpc("svc_credential_record", { p_course_id: r.course_id, p_evidence_id: r.evidence_id, p_found: null }).catch(() => null);
        }
      });
      return j({ ok: true, mode, rows: (next?.rows || []).length, done, failed, errors, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    if (mode === "course_list_read") {
      const items: { id: string; provider_id: string; url: string; max_pages: number; min_links: number; link_pattern?: string | null; child_pattern?: string | null; read_via?: string | null }[] =
        await rpc("svc_course_list_next", { p_limit: Math.min(Number(body.limit || 5), 50) }) || [];
      const tally: Record<string, number> = {};
      const linksOf = (html: string, base: string) => {
        const out: { url: string; title: string }[] = []; const seen = new Set<string>();
        let host = ""; try { host = new URL(base).hostname.replace(/^www\./, "") } catch { return out }
        const root = host.split(".").slice(-3).join(".");
        for (const m of html.matchAll(/<a\b[^>]*?href\s*=\s*["']([^"'#]+)[^"']*["'][^>]*>([\s\S]*?)<\/a>/gi)) {
          let u: URL; try { u = new URL(m[1].replace(/&amp;/g, "&"), base) } catch { continue }
          if (!/^https?:$/.test(u.protocol)) continue;
          const h = u.hostname.replace(/^www\./, ""); if (!(h === host || h.endsWith("." + root) || h === root)) continue;
          if (/\.(pdf|jpe?g|png|gif|svg|docx?|xlsx?|zip|mp4)$/i.test(u.pathname)) continue;
          u.hash = ""; const key = u.toString().replace(/\/$/, ""); const title = htmlToText(m[2]).slice(0, 200);
          if (seen.has(key) || title.length < 3) continue; seen.add(key); out.push({ url: key, title });
          if (out.length >= 3000) break;  // fixed: one list page's link cap
        }
        return out;
      };
      const nextPages = (html: string, base: string, done: Set<string>) => {
        const pages: string[] = [];
        for (const m of html.matchAll(/<a\b[^>]*?href\s*=\s*["']([^"'#]+)["'][^>]*>/gi)) {
          let u: URL; try { u = new URL(m[1].replace(/&amp;/g, "&"), base) } catch { continue }
          if (/[?&](page|pg|p|start|offset)=\d+/i.test(u.search) || /\/page\/\d+\/?$/i.test(u.pathname)) {
            const k = u.toString(); if (!done.has(k) && new URL(base).hostname === u.hostname) { done.add(k); pages.push(k) }
          }
        }
        return pages;
      };
      // v0.37.1 (first live read, Waikato): a list drawn by the browser gave only the site menu by a direct read. Course links are the ones
      // under the list page's own folder (waikato.ac.nz/study/qualifications/...); too few of those means the scraper is used, and when the
      // page has enough of them only they are kept (not the menu).
      const folder = (url: string) => { try { const u = new URL(url); return u.origin + u.pathname.replace(/[^/]*\.[a-z0-9]+$/i, "").replace(/\/?$/, "/") } catch { return url } };
      const under = (links: { url: string; title: string }[], url: string) => { const f = folder(url); return links.filter((l) => l.url.startsWith(f) && l.url.length > f.length) };
      const read = async (url: string, providerId: string, minLinks: number) => {
        const d = await readDirect(url);
        let html = d.html && !/Pardon Our Interruption|Just a moment\.\.\./i.test(d.html) ? d.html : "", via = "direct", http = d.http;
        if ((!html || under(linksOf(html, url), url).length < minLinks) && await useFc("list_scrape", providerId, url)) {
          const sc = await fcx.scrape({ proxy: FC_PROXY, url, formats: ["rawHtml"], onlyMainContent: false, waitFor: 3000, timeout: 45000 }, { use_case: "course_list_read", provider_id: providerId }, { timeoutMs: 60000 });  // fixed: API time-out
          const code = Number(sc.page_status ?? (sc.http !== null && sc.http < 400 ? 200 : sc.http ?? 0)) || null;
          const h2 = sc.html;
          if (h2 && under(linksOf(h2, url), url).length >= under(linksOf(html, url), url).length) { html = h2; via = "firecrawl"; http = code }
        }
        return { html, via, http, status: d.status };
      };
      await pool(items, 2, async (it) => {
        if (Date.now() - t0 > BUDGET_MS) { await rpc("svc_course_list_record", { p_id: it.id, p_status: "due", p_http: null, p_via: null, p_links: null, p_pages: 0 }).catch(() => null); return }
        // v0.39.0 (22 Oct 2026): a course list given as a site map with an address pattern (search-app course finders give no links):
        // every page address that fits the pattern is kept, titled from its last address part; index files are followed by child_pattern
        if (it.link_pattern && it.read_via === "map") {
          let re: RegExp; try { re = new RegExp(it.link_pattern, "i") } catch { await rpc("svc_course_list_record", { p_id: it.id, p_status: "failed", p_http: null, p_via: "map", p_links: null, p_pages: 0 }).catch(() => null); return }
          const m = await fcMap(it.url, it.provider_id);
          if (!m) { await rpc("svc_course_list_record", { p_id: it.id, p_status: "due", p_http: null, p_via: null, p_links: null, p_pages: 0 }).catch(() => null); tally.waiting = (tally.waiting || 0) + 1; return }
          const links = new Map<string, string>(); for (const l of m.links) if (re.test(l.url) && links.size < 3000) links.set(l.url.replace(/\/$/, ""), l.title || decodeURIComponent(l.url.replace(/\/$/, "").split("/").pop() || "").replace(/[-_]+/g, " "));  // fixed: one list's link cap
          const st = m.ok ? "read" : "failed";
          await rpc("svc_course_list_record", { p_id: it.id, p_status: st, p_http: m.status, p_via: "map", p_links: [...links].map(([url, title]) => ({ url, title })), p_pages: 1 }).catch(() => null);
          tally[st] = (tally[st] || 0) + 1; tally.links = (tally.links || 0) + links.size; return;
        }
        if (it.link_pattern) {
          let re: RegExp, cre: RegExp | null = null;
          try { re = new RegExp(it.link_pattern, "i"); cre = it.child_pattern ? new RegExp(it.child_pattern, "i") : null } catch { await rpc("svc_course_list_record", { p_id: it.id, p_status: "failed", p_http: null, p_via: null, p_links: null, p_pages: 0 }).catch(() => null); return }
          const links = new Map<string, string>(); const queue = [it.url], seen = new Set<string>(); let files = 0, http: number | null = null, st = "failed";
          while (queue.length && files < 25 && Date.now() - t0 < BUDGET_MS) {  // fixed: a site map index lists a handful of files
            const u = queue.shift() as string; if (seen.has(u)) continue; seen.add(u);
            let text = "", code: number | null = null, ok = false;
            try { const uu = new URL(u); if (robotsAllows(await robotsFor(uu), uu.pathname + uu.search)) { const r = await fetch(uu, { headers: { "user-agent": UA, accept: "application/xml,text/xml;q=0.9,*/*;q=0.8" }, redirect: "follow", signal: AbortSignal.timeout(30000) }); code = r.status; ok = r.ok; text = r.ok ? await r.text() : (await r.body?.cancel(), "") } } catch { /* failed below */ }
            if (files === 0) { http = code; st = ok ? "read" : code && [401, 403, 406, 429].includes(code) ? "blocked" : code === 404 || code === 410 ? "gone" : "failed" }
            if (!text) { if (files === 0) break; continue }
            files++; st = "read";
            const locs = [...text.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/gi)].map((m) => m[1].replace(/&amp;/g, "&"));
            if (/<sitemapindex/i.test(text)) { for (const l of locs) if (!cre || cre.test(l)) queue.push(l) }
            else for (const l of locs) if (re.test(l) && links.size < 3000) {  // fixed: one list's link cap, as for list pages
              const key = l.replace(/\/$/, ""); const last = decodeURIComponent(key.split("/").pop() || "").replace(/\.[a-z0-9]+$/i, "");
              links.set(key, last.replace(/[-_]+/g, " ").trim().slice(0, 200));
            }
          }
          await rpc("svc_course_list_record", { p_id: it.id, p_status: st, p_http: http, p_via: "sitemap", p_links: [...links].map(([url, title]) => ({ url, title })), p_pages: files }).catch(() => null);
          tally[st] = (tally[st] || 0) + 1; tally.links = (tally.links || 0) + links.size; return;
        }
        const done = new Set<string>([it.url]); const links = new Map<string, string>(); let pagesRead = 0, via: string | null = null, http: number | null = null, st = "failed";
        const queue = [it.url];
        while (queue.length && pagesRead < Math.max(1, it.max_pages) && Date.now() - t0 < BUDGET_MS) {
          const u = queue.shift() as string; const r = await read(u, it.provider_id, it.min_links);
          if (pagesRead === 0) { via = r.via; http = r.http }
          if (!r.html) { if (pagesRead === 0) st = r.status === "blocked" || r.status === "robots_disallowed" ? "blocked" : r.status === "gone" ? "gone" : "failed"; break }
          pagesRead++; st = "read";
          const all = linksOf(r.html, u), course = under(all, it.url), before = links.size;
          for (const l of (course.length >= Math.min(5, it.min_links) ? course : all)) if (!links.has(l.url)) links.set(l.url, l.title);
          const nx = nextPages(r.html, u, done);
          // v0.37.2 (Waikato): next-page buttons drawn by the browser have no links; try the next page number in the address while each
          // page still adds course links
          if (!nx.length && links.size > before) { try { const n = new URL(u); const pg = Number(n.searchParams.get("page") || "1"); n.searchParams.set("page", String(pg + 1)); const k = n.toString(); if (!done.has(k)) { done.add(k); nx.push(k) } } catch { /* not a list address */ } }
          queue.push(...nx);
        }
        await rpc("svc_course_list_record", { p_id: it.id, p_status: st, p_http: http, p_via: via, p_links: [...links].map(([url, title]) => ({ url, title })), p_pages: pagesRead }).catch(() => null);
        tally[st] = (tally[st] || 0) + 1; tally.links = (tally.links || 0) + links.size;
      });
      return j({ ok: true, mode, workerVersion: WORKER, lists: items.length, read: tally.read || 0, items: items.length, tally, ms: Date.now() - t0 });  // v0.40.5: read and items for the idle guard
    }

    if (mode === "source_find") {
      // v0.40.2 (23 Oct 2026, test runs): one step per university per call, carried over between runs (pipeline.source_find_runs.step and
      // .work): map (learn the pattern, home page study sites, Firecrawl map), map_search, sitemap, lists. No step can use up the call.
      const next: { items: { provider_id: string; name: string; website: string; known: string[]; step: string | null; work: any; tried: any[] | null }[];
        list_paths: string[]; folder_words: string[]; settings: { min_links: number; min_recall: number; max_files: number; max_locs: number; max_list_tries: number } } =
        await rpc("svc_source_find_next", { p_limit: Math.min(Number(body.limit || 2), 10), p_provider_ids: Array.isArray(body.providers) ? body.providers : null });
      const S = next.settings;
      const STEP_MS = 55_000;  // fixed: one step must leave room for a second university and the records in one call
      const words = (next.folder_words || []).join("|") || "courses?|programmes?|programs?";
      const wordFile = new RegExp(`(${words})`, "i"), wordFolder = new RegExp(`^(${words})$`, "i");
      const esc = (x: string) => x.replace(/[.*+?^${}()|[\]\\\/]/g, "\\$&");
      const hostRe = (h: string) => `https?://(www\\.)?${esc(h.replace(/^www\./, ""))}`;
      const norm = (u: string) => u.replace(/^https?:\/\/(www\.)?/i, "").replace(/[?#].*$/, "").replace(/\/+$/, "").toLowerCase();
      const bare = (h: string) => h.replace(/^www\./, "");
      const getText = async (url: string) => {
        try {
          const u = new URL(url);
          if (!url.endsWith("/robots.txt") && !robotsAllows(await robotsFor(u), u.pathname + u.search)) return { http: null as number | null, text: "" };
          const r = await fetch(u, { headers: { "user-agent": UA, accept: "application/xml,text/xml,text/plain,text/html;q=0.9,*/*;q=0.8" }, redirect: "follow", signal: AbortSignal.timeout(10000) });  // fixed: a site map or robots.txt answers quickly or not at all
          return { http: r.status, text: r.ok ? await r.text() : (await r.body?.cancel(), "") };
        } catch { return { http: null as number | null, text: "" } }
      };
      const locsOf = (xml: string) => [...xml.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/gi)].map((m) => m[1].replace(/&amp;/g, "&"));
      type Pat = { re: string; basis: string; folder: string; host: string };
      const LIST_WORDS = /^(find-?a-?(course|program(me)?|degree)s?|course-?(search|finder|list)|all-?(courses|programs|programmes|qualifications)|courses|programmes|programs|qualifications|study-options|explore-programs|degrees|a-z|az)$/i;
      // the largest course-named folder (one address part under it) among addresses, on any host
      const wordPattern = (urls: string[], where: string): Pat | null => {
        const c = new Map<string, number>();
        for (const l of urls) { try { const u = new URL(l); const h = bare(u.hostname); const sg = u.pathname.split("/").filter(Boolean); for (let i = 0; i < Math.min(sg.length - 1, 3); i++) if (wordFolder.test(sg[i]) && sg.length === i + 2) { const k = h + "|" + sg.slice(0, i + 1).join("/"); c.set(k, (c.get(k) || 0) + 1) } } catch { /* bad address */ } }
        const top = [...c].sort((a, b) => b[1] - a[1])[0]; if (!top) return null;
        const [h, f] = top[0].split("|");
        return { re: `^${hostRe(h)}/${f.split("/").map(esc).join("/")}/[^/?#]+/?$`, basis: `course-named folder /${f} on ${h} in the ${where}`, folder: f, host: h };
      };
      const tally: Record<string, number> = {};
      await pool(next.items || [], 2, async (it) => {
        const t1 = Date.now(); const left = () => STEP_MS - (Date.now() - t1);
        const tried: Record<string, unknown>[] = Array.isArray(it.tried) ? [...it.tried] : [];
        const work: any = it.step && it.work ? { ...it.work } : {};
        const test = body.test === true || work.test === true;
        const step = it.step || "map";
        try {
          const known = (it.known || []).flatMap((k) => { try { return [new URL(k)] } catch { return [] } });
          const kn = (h: string) => known.filter((u) => bare(u.hostname) === bare(h));
          const judge = (fit: Set<string>, h: string) => { const k = kn(h); const hit = k.filter((u) => fit.has(norm(u.toString()))).length; const recall = k.length >= 3 ? hit / k.length : null;
            // v0.40.3: a source with at least as many course addresses as known pages is a fuller list (Victoria University's known
            // pages are partly stale); with no known pages to check against, twice the minimum (Manitoba picked a 20-address folder)
            return { known: k.length, known_found: hit, recall, ok: recall === null ? fit.size >= S.min_links * 2 : fit.size >= S.min_links && (recall >= S.min_recall || fit.size >= k.length) } };
          let chosen: Record<string, unknown> | null = null;
          if (step === "map") {
            // hosts: those of the known course pages (most first), then the website; the study sites its home page links to when few are known
            const hosts = new Map<string, number>(), seenAs: Record<string, string> = {};
            for (const u of known) { const h = bare(u.hostname); hosts.set(h, (hosts.get(h) || 0) + 1); seenAs[h] = seenAs[h] || u.hostname }
            try { const wh = new URL(it.website).hostname; if (!hosts.has(bare(wh))) hosts.set(bare(wh), 0); seenAs[bare(wh)] = seenAs[bare(wh)] || wh } catch { /* no website */ }
            let hostList = [...hosts].sort((a, b) => b[1] - a[1]).slice(0, 2).map((x) => x[0]);  // fixed: the main course host and the website
            if (known.length < 3 && it.website) {
              const home = await getText(it.website); const wh = bare((() => { try { return new URL(it.website).hostname } catch { return "" } })());
              const root = wh.split(".").slice(-(/\.(ac|edu|co|com|org|gov)\.[a-z]{2}$/.test(wh) ? 3 : 2)).join(".");
              const sib = new Map<string, number>();
              for (const m of (home.text || "").matchAll(/<a\b[^>]*?href\s*=\s*["']([^"'#]+)["'][^>]*>([\s\S]*?)<\/a>/gi)) {
                try { const u = new URL(m[1], it.website); const h = bare(u.hostname); if (h === wh || !(h === root || h.endsWith("." + root))) continue;
                  if (/(admission|study|apply|future|programs?|programmes?|courses?|etudes|degrees?)/i.test(h + " " + u.pathname + " " + htmlToText(m[2]))) { sib.set(h, (sib.get(h) || 0) + 1); seenAs[h] = seenAs[h] || u.hostname } } catch { /* bad link */ }
              }
              for (const [h] of [...sib].sort((x, y) => x[1] - y[1]).slice(-2)) if (!hostList.includes(h)) hostList.unshift(h);  // fixed: two study sites at most, read first
              tried.push({ kind: "home", url: it.website, http: home.http, sibling_sites: [...sib].sort((x, y) => y[1] - x[1]).slice(0, 5) });
            }
            // the address pattern of the known course pages: the folder most share, and the depths they have (rare ones left out).
            // v0.40.7: up to three course folders (UNSW: /study/postgraduate and /study/undergraduate); each further folder must hold half
            // of the known pages still uncovered and at least a sixth of all of them
            let pattern: Pat | null = null;
            for (const host of hostList) {
              let segs = kn(host).map((u) => u.pathname.split("/").filter(Boolean)); const total = segs.length; if (total < 3) continue;
              const parts: { re: string; folder: string; n: number }[] = [];
              while (parts.length < 3 && segs.length >= 3) {  // fixed: three course folders at most
                let got: { k: string; pl: number; n: number; d: Map<number, number> } | null = null;
                for (let pl = 4; pl >= 1 && !got; pl--) {
                  const c = new Map<string, { n: number; d: Map<number, number> }>();
                  for (const sg of segs) if (sg.length > pl) { const k = sg.slice(0, pl).join("/"); const e = c.get(k) || { n: 0, d: new Map() }; e.n++; e.d.set(sg.length, (e.d.get(sg.length) || 0) + 1); c.set(k, e) }
                  const top = [...c].sort((a, b) => b[1].n - a[1].n)[0];
                  if (top && top[1].n >= segs.length * 0.5 && top[1].n >= Math.max(3, total / 6)) got = { k: top[0], pl, n: top[1].n, d: top[1].d };  // fixed: the folder most known pages share
                }
                if (!got) break;
                const g = got; const ds = [...g.d].filter(([, n]) => n >= g.n * 0.1).map(([dd]) => dd - g.pl); const lo = Math.min(...ds), hi = Math.max(...ds);
                parts.push({ re: `${g.k.split("/").map(esc).join("/")}(/[^/?#]+){${lo === hi ? lo : `${lo},${hi}`}}`, folder: g.k, n: g.n });
                segs = segs.filter((sg) => !(sg.length > g.pl && sg.slice(0, g.pl).join("/") === g.k));
              }
              if (!parts.length) continue;
              pattern = { re: `^${hostRe(host)}/(?:${parts.map((x) => x.re).join("|")})/?$`, basis: `known pages (${parts.reduce((a, x) => a + x.n, 0)} of ${total} under ${parts.map((x) => "/" + x.folder).join(", ")})`, folder: parts[0].folder, host };
              break;
            }
            // a Firecrawl map of each host (1 credit; every address with its title, sub-sites included)
            for (const host of hostList) {
              if (chosen || left() < 20_000) break;  // fixed: a map takes up to 20 seconds
              const origin = `https://${seenAs[host] || host}`;
              const mp = await fcMap(origin, it.provider_id);
              if (!mp) { tried.push({ kind: "map", url: origin, result: "Firecrawl budget refused" }); break }
              const pat = pattern || wordPattern(mp.links.map((l) => l.url), "Firecrawl map");
              if (!pat) { tried.push({ kind: "map", url: origin, http: mp.status, addresses: mp.links.length, result: "no course address pattern" }); continue }
              if (!pattern) pattern = pat;
              const re = new RegExp(pat.re, "i"); const fitL = mp.links.filter((l) => re.test(l.url)); const fit = new Set(fitL.map((l) => norm(l.url))); const jd = judge(fit, pat.host);
              tried.push({ kind: "map", url: origin, http: mp.status, addresses: mp.links.length, matches: fit.size, known: jd.known, known_found: jd.known_found, recall: jd.recall, result: jd.ok ? "kept" : fit.size < S.min_links ? "too few course addresses" : "holds too few known pages" });
              if (jd.ok) chosen = { kind: "map", url: new URL(fitL[0].url).origin, link_pattern: pat.re, matches: fit.size, recall: jd.recall };
              // v0.40.3: list pages the map names (find-a-course, course-search, all-courses, ...), tried first in the lists step, no extra cost
              for (const l of mp.links) { try { const u = new URL(l.url); const sg = u.pathname.split("/").filter(Boolean); if (sg.length && sg.length <= 4 && LIST_WORDS.test(sg[sg.length - 1].replace(/\.[a-z]+$/i, "")) && !(work.list_candidates || []).includes(l.url)) (work.list_candidates ||= []).push(l.url) } catch { /* bad address */ } }
            }
            work.list_candidates = (work.list_candidates || []).sort((a: string, b: string) => a.length - b.length).slice(0, 6);  // fixed: the shortest few list addresses the map names
            Object.assign(work, { hosts: hostList, seenAs, pattern });
          } else if (step === "map_search") {
            // a map searched for the course words (1 credit): sites whose map leaves out deep pages
            const pattern: Pat | null = work.pattern || null; const host = pattern?.host || (work.hosts || [])[0];
            const search = pattern ? (pattern.folder.split("/").pop() || "").replace(/[-_]+/g, " ") : String((next.folder_words || [])[1] || "programs").replace(/[?]/g, "");
            const origin = `https://${(work.seenAs || {})[host] || host}`;
            const mp = host ? await fcMap(origin, it.provider_id, search) : null;
            if (!mp) tried.push({ kind: "map", url: origin, search, result: host ? "Firecrawl budget refused" : "no site" });
            else {
              const pat = pattern || wordPattern(mp.links.map((l) => l.url), "searched Firecrawl map");
              if (!pat) tried.push({ kind: "map", url: origin, search, http: mp.status, addresses: mp.links.length, result: "no course address pattern" });
              else {
                if (!pattern) work.pattern = pat;
                const re = new RegExp(pat.re, "i"); const fitL = mp.links.filter((l) => re.test(l.url)); const fit = new Set(fitL.map((l) => norm(l.url))); const jd = judge(fit, pat.host);
                tried.push({ kind: "map", url: origin, search, http: mp.status, addresses: mp.links.length, matches: fit.size, known: jd.known, known_found: jd.known_found, recall: jd.recall, result: jd.ok ? "kept" : fit.size < S.min_links ? "too few course addresses" : "holds too few known pages" });
                if (jd.ok) chosen = { kind: "map", url: new URL(fitL[0].url).origin, link_pattern: pat.re, matches: fit.size, recall: jd.recall };
              }
            }
          } else if (step === "sitemap") {
            // robots.txt and the site maps it names (or /sitemap.xml), index files named like course files first
            for (const host of (work.hosts || []) as string[]) {
              if (chosen || left() < 12_000) break;  // fixed: room for one more site map read
              const origin = `https://${(work.seenAs || {})[host] || host}`;
              const robots = await getText(`${origin}/robots.txt`);
              if (robots.http === null) { tried.push({ kind: "sitemap", host, result: "site does not answer direct reads" }); continue }
              const starts = [...(robots.text || "").matchAll(/^\s*sitemap:\s*(\S+)/gim)].map((m) => m[1]);
              if (!starts.length) starts.push(`${origin}/sitemap.xml`, `${origin}/sitemap_index.xml`);
              const queue = [...new Set(starts)], seen = new Set<string>(), parentOf = new Map<string, string>(); const files: { url: string; locs: string[]; parent: string | null }[] = []; let total = 0;
              while (queue.length && files.length < S.max_files && total < S.max_locs && left() > 12_000) {
                const u = queue.shift() as string; if (seen.has(u)) continue; seen.add(u);
                const r = await getText(u); if (!/<(urlset|sitemapindex)/i.test(r.text)) { tried.push({ kind: "sitemap", url: u, http: r.http, result: "not a site map" }); continue }
                const ls = locsOf(r.text);
                if (/<sitemapindex/i.test(r.text)) { for (const l of ls) parentOf.set(l, u); queue.unshift(...ls.filter((l) => wordFile.test(l))); queue.push(...ls.filter((l) => !wordFile.test(l))); continue }
                files.push({ url: u, locs: ls, parent: parentOf.get(u) || null }); total += ls.length;
              }
              const all = files.flatMap((f) => f.locs);
              const pat: Pat | null = work.pattern || wordPattern(all, "site map");
              if (!pat) { tried.push({ kind: "sitemap", host, files: files.length, addresses: all.length, result: "no course address pattern" }); continue }
              if (!work.pattern) work.pattern = pat;
              const re = new RegExp(pat.re, "i");
              const fitFiles = files.map((f) => ({ ...f, fit: f.locs.filter((l) => re.test(l)) })).filter((f) => f.fit.length > 0);
              const fit = new Set(fitFiles.flatMap((f) => f.fit.map(norm))); const jd = judge(fit, pat.host);
              tried.push({ kind: "sitemap", host, files: files.length, addresses: all.length, matches: fit.size, known: jd.known, known_found: jd.known_found, recall: jd.recall, result: jd.ok ? "kept" : fit.size < S.min_links ? "too few course addresses" : "holds too few known pages" });
              if (jd.ok) {
                const parents = new Set(fitFiles.map((f) => f.parent));
                const url = fitFiles.length === 1 ? fitFiles[0].url : parents.size === 1 && [...parents][0] ? [...parents][0] as string : fitFiles[0].url;
                const child = fitFiles.length > 1 && parents.size === 1 && [...parents][0] ? `^(${fitFiles.map((f) => esc(f.url)).join("|")})$` : null;
                chosen = { kind: "sitemap", url, child_pattern: child, link_pattern: pat.re, matches: fit.size, recall: jd.recall };
              }
            }
          } else {
            // the course folder itself and the usual list addresses (the scraper when a page is drawn by the browser, within the budget)
            const pattern: Pat | null = work.pattern || null; const host = pattern?.host || (work.hosts || [])[0];
            const origin = `https://${(work.seenAs || {})[host] || host}`;
            const re = pattern ? new RegExp(pattern.re, "i") : null;
            // v0.40.3: list pages the map named first, then the course folder and the folder without its first part (Waikato's known pages
            // were the international view /int/study/qualifications; its list is /study/qualifications), then the usual addresses
            const relaxed = pattern && pattern.folder.split("/").length > 1 ? [`${origin}/${pattern.folder.split("/").slice(1).join("/")}/`] : [];
            const tries = [...new Set([...(work.list_candidates || []), ...(pattern ? [`${origin}/${pattern.folder}/`] : []), ...relaxed, ...(next.list_paths || []).map((pth) => `${origin}${pth}`)])].slice(0, S.max_list_tries + (work.list_candidates || []).length);
            const tested = new Set(tried.filter((t) => t.kind === "list").map((t) => String(t.url)));
            let best: { url: string; n: number; via: string } | null = null;
            for (const url of tries) {
              if (tested.has(url)) continue; if (left() < 45_000) break;  // fixed: a list page read with the scraper takes up to 45 seconds
              const d = await readDirect(url); let via = "direct";
              const count = (h: string) => { const set = new Set<string>(); for (const m of h.matchAll(/<a\b[^>]*?href\s*=\s*["']([^"'#]+)["']/gi)) { try { const u = new URL(m[1].replace(/&amp;/g, "&"), url); const k = u.toString(); if (re ? re.test(k) : (bare(u.hostname) === bare(host) && u.pathname.split("/").filter(Boolean).some((x) => wordFolder.test(x)) && u.pathname.split("/").filter(Boolean).length >= 2)) set.add(norm(k)) } catch { /* bad link */ } } return set.size };
              let n = d.html ? count(d.html) : 0;
              if (n < S.min_links && ["read", "too_thin", "blocked"].includes(d.status) && await useFc("list_scrape", it.provider_id, url)) {
                const sc = await fcx.scrape({ proxy: FC_PROXY, url, formats: ["rawHtml"], onlyMainContent: false, waitFor: 3000, timeout: 40000 }, { use_case: "source_find", provider_id: it.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
                const h2 = sc.html; const n2 = h2 ? count(h2) : 0;
                if (n2 > n) { n = n2; via = "firecrawl" }
              }
              tried.push({ kind: "list", url, http: d.http, status: d.status, via, matches: n });
              if (!best || n > best.n) best = { url, n, via };
              if (n >= S.min_links * 5) break;  // fixed: a clearly good list page ends the search
            }
            // list pages tried in earlier calls count too
            for (const t of tried) if (t.kind === "list" && Number(t.matches || 0) > (best?.n || 0)) best = { url: String(t.url), n: Number(t.matches), via: String(t.via || "direct") };
            if (best && best.n >= S.min_links) chosen = { kind: "list", url: best.url, link_pattern: pattern?.re || null, matches: best.n, via: best.via };
            // list addresses not reached yet: this step again
            else if (tries.some((u) => !tried.some((t) => t.kind === "list" && t.url === u))) {
              await rpc("svc_source_find_record", { p_provider_id: it.provider_id, p_result: { step_next: "lists", work, tried, known: known.length, pattern: pattern?.re || null, pattern_basis: pattern?.basis || null, worker: WORKER }, p_test: test });
              tally.lists = (tally.lists || 0) + 1; return;
            }
          }
          const order = ["map", "map_search", "sitemap", "lists"]; const nextStep = order[order.indexOf(step) + 1];
          const pattern: Pat | null = work.pattern || null;
          if (!chosen && nextStep) {
            await rpc("svc_source_find_record", { p_provider_id: it.provider_id, p_result: { step_next: nextStep, work, tried, known: known.length, pattern: pattern?.re || null, pattern_basis: pattern?.basis || null, worker: WORKER }, p_test: test });
            tally[step] = (tally[step] || 0) + 1; return;
          }
          const result = { known: known.length, pattern: pattern?.re || null, pattern_basis: pattern?.basis || null, chosen, tried, worker: WORKER,
            reason: chosen ? null : !pattern ? "no course address pattern (too few known course pages and no course-named folder in a map or site map)" : "no map, site map or list page gave enough course addresses" };
          await rpc("svc_source_find_record", { p_provider_id: it.provider_id, p_result: result, p_test: test });
          tally[chosen ? String(chosen.kind) : "none"] = (tally[chosen ? String(chosen.kind) : "none"] || 0) + 1;
        } catch (e) {
          await rpc("svc_source_find_record", { p_provider_id: it.provider_id, p_result: { error: e instanceof Error ? e.message : String(e), tried, worker: WORKER }, p_test: test }).catch(() => null);
          tally.failed = (tally.failed || 0) + 1;
        }
      });
      // v0.40.5: items and done are the keys the idle guard (security.worker_call_work_v1) counts as work
      return j({ ok: true, mode, workerVersion: WORKER, universities: (next.items || []).length, items: (next.items || []).length, done: Object.values(tally).reduce((a, b) => a + b, 0), tally, ms: Date.now() - t0 });
    }
    if (mode === "programme_discover") {
      const items: { id: number; provider_id: string; url: string; kind: string; url_pattern: string; child_pattern: string | null; max_urls: number; read_via?: string | null }[] =
        await rpc("svc_programme_source_next", { p_limit: Math.min(Number(body.limit || 4), 20) }) || [];
      const tally: Record<string, number> = {};
      const getText = async (url: string) => {
        try {
          const u = new URL(url);
          if (!robotsAllows(await robotsFor(u), u.pathname + u.search)) return { http: null as number | null, text: "", status: "blocked" };
          const r = await fetch(u, { headers: { "user-agent": UA, accept: "application/xml,text/xml,text/html;q=0.9,*/*;q=0.8" }, redirect: "follow", signal: AbortSignal.timeout(20000) });
          const text = r.ok ? await r.text() : (await r.body?.cancel(), "");
          return { http: r.status, text, status: r.ok ? "read" : [401, 403, 406, 429].includes(r.status) ? "blocked" : r.status === 404 || r.status === 410 ? "gone" : "failed" };
        } catch { return { http: null as number | null, text: "", status: "failed" } }
      };
      const locs = (xml: string) => [...xml.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/gi)].map((m) => m[1].replace(/&amp;/g, "&"));
      await pool(items, 2, async (it) => {
        let re: RegExp, cre: RegExp | null = null;
        try { re = new RegExp(it.url_pattern, "i"); cre = it.child_pattern ? new RegExp(it.child_pattern, "i") : null }
        catch { await rpc("svc_programme_source_record", { p_id: it.id, p_status: "failed", p_http: null, p_via: null, p_urls: null }).catch(() => null); tally.failed = (tally.failed || 0) + 1; return }
        const found = new Map<string, string>(); let http: number | null = null, st = "failed", via: string | null = "direct";
        if (it.read_via === "map") {
          const m = await fcMap(it.url, it.provider_id); via = "map";
          if (!m) { tally.waiting = (tally.waiting || 0) + 1; await rpc("svc_programme_source_record", { p_id: it.id, p_status: "failed", p_http: null, p_via: "map", p_urls: null }).catch(() => null); return }
          http = m.status; st = m.ok ? "read" : "failed";
          for (const l of m.links) if (re.test(l.url) && found.size < it.max_urls) found.set(l.url, l.title);
        } else if (it.kind === "sitemap") {
          const queue = [it.url], seen = new Set<string>(); let files = 0;
          while (queue.length && files < 25 && Date.now() - t0 < BUDGET_MS) {  // fixed: a site map index lists a handful of files
            const u = queue.shift() as string; if (seen.has(u)) continue; seen.add(u);
            const r = await getText(u); if (files === 0) { http = r.http; st = r.status }
            if (!r.text) { if (files === 0) break; continue }
            files++; st = "read";
            const ls = locs(r.text);
            if (/<sitemapindex/i.test(r.text)) { for (const l of ls) if (!cre || cre.test(l)) queue.push(l) }
            else for (const l of ls) if (re.test(l) && found.size < it.max_urls) found.set(l, "");
          }
        } else {
          const d = await readDirect(it.url); http = d.http; st = d.html ? "read" : d.status === "too_thin" ? "read" : d.status;
          let html = d.html;
          const grab = (h: string) => { const out = new Map<string, string>();
            for (const m of h.matchAll(/<a\b[^>]*?href\s*=\s*["']([^"'#]+)[^"']*["'][^>]*>([\s\S]*?)<\/a>/gi)) {
              let u: URL; try { u = new URL(m[1].replace(/&amp;/g, "&"), it.url) } catch { continue }
              const k = u.toString(); if (re.test(k) && !out.has(k) && out.size < it.max_urls) out.set(k, htmlToText(m[2]).slice(0, 200));
            }
            return out };
          let got = html ? grab(html) : new Map<string, string>();
          if (got.size < 5 && await useFc("list_scrape", it.provider_id, it.url)) {
            const sc = await fcx.scrape({ proxy: FC_PROXY, url: it.url, formats: ["rawHtml"], onlyMainContent: false, waitFor: 3000, timeout: 45000 }, { use_case: "programme_discover", provider_id: it.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out
            const code = Number(sc.page_status ?? (sc.http !== null && sc.http < 400 ? 200 : sc.http ?? 0)) || null;
            const h2 = sc.html;
            const g2 = h2 ? grab(h2) : new Map<string, string>();
            if (g2.size > got.size) { got = g2; html = h2; via = "firecrawl"; http = code; st = "read" }
          }
          for (const [k, t] of got) found.set(k, t);
        }
        await rpc("svc_programme_source_record", { p_id: it.id, p_status: st, p_http: http, p_via: via, p_urls: [...found].map(([url, title]) => ({ url, title })) }).catch(() => null);
        tally[st] = (tally[st] || 0) + 1; tally.pages = (tally.pages || 0) + found.size;
      });
      return j({ ok: true, mode, workerVersion: WORKER, lists: items.length, read: tally.read || 0, items: items.length, tally, ms: Date.now() - t0 });  // v0.40.5: read and items for the idle guard
    }
    if (mode === "programme_read") {
      const items: { id: number; provider_id: string; url: string }[] = await rpc("svc_programme_next", { p_limit: Math.min(Number(body.limit || 40), 100) }) || [];
      const tally: Record<string, number> = {};
      const pick = (html: string, re: RegExp) => { const m = html.match(re); return m ? htmlToText(m[1]).replace(/\u0000/g, "").replace(/\s+/g, " ").trim().slice(0, 300) || null : null };  // v0.40.6: no null characters (jsonb refuses them)
      await pool(items, 6, async (it) => {
        if (Date.now() - t0 > BUDGET_MS) return;
        let d: { status: string; http: number | null; html: string; finalUrl: string } = await readDirect(it.url), via = "direct";
        if (d.status === "blocked" && await useFc("list_scrape", it.provider_id, it.url)) {
          const sc = await fcx.scrape({ proxy: FC_PROXY, url: it.url, formats: ["rawHtml"], onlyMainContent: false, waitFor: 1500, timeout: 30000 }, { use_case: "programme_read", provider_id: it.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
          const code = Number(sc.page_status ?? (sc.http !== null && sc.http < 400 ? 200 : sc.http ?? 0)) || null;
          const h2 = sc.html;
          if (h2) { d = { status: "read", http: code, html: h2, finalUrl: String(sc.d?.data?.metadata?.url || it.url) }; via = "firecrawl" }
        }
        const html = d.html || "";
        const og = (html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)/i) || [])[1] || null;
        const result = { status: html ? (d.status === "too_thin" ? "too_thin" : "read") : d.status, http: d.http, via, final_url: d.finalUrl,
          heading: html ? pick(html, /<h1\b[^>]*>([\s\S]*?)<\/h1>/i) : null, title: html ? pick(html, /<title\b[^>]*>([\s\S]*?)<\/title>/i) : null,
          og_title: og ? htmlToText(og).replace(/\u0000/g, "").trim().slice(0, 300) : null };
        await rpc("svc_programme_record", { p_id: it.id, p_result: result }).catch(() => null);
        tally[result.status] = (tally[result.status] || 0) + 1;
      });
      return j({ ok: true, mode, workerVersion: WORKER, pages: items.length, tally, ms: Date.now() - t0 });
    }
    if (mode === "provider_facts_add_tests") {
      const items: { id: string; provider: string; url: string; storage_path: string }[] = await rpc("svc_provider_policy_add_tests_next", { p_parser: ADD_TESTS_PARSER, p_limit: Math.min(Number(body.limit || 40), 200) }) || [];
      const tally: Record<string, number> = { checked: 0, added: 0, rows: 0, skipped: 0, failed: 0 };
      await pool(items, 3, async (it) => {
        if (Date.now() - t0 > BUDGET_MS) return;
        let parsed: unknown = null, err: string | null = null;
        try {
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const buf = new Uint8Array(await data.arrayBuffer());
          const md = buf[0] === 0x1f && buf[1] === 0x8b ? await new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(buf);
          parsed = { ...englishPolicy(md), add_only: ADDED_TESTS };
        } catch (e) { err = (e instanceof Error ? e.message : String(e)).slice(0, 200); tally.failed++ }
        try {
          const r = await rpc("svc_provider_english_add_tests_v1", { p_proposal_id: it.id, p_parser: ADD_TESTS_PARSER, p_parsed: parsed, p_error: err });
          tally.checked++; tally.added += Number(r?.added || 0); tally.rows += Number(r?.rows || 0); tally.skipped += Number(r?.skipped || 0);
        } catch { tally.failed++ }
      });
      // CF-247 English requirements (6 Nov 2026, D5): stored pages read again with the current parser. The database lists only documents whose latest
      // reading gave no values, or was rejected as one faculty row, and that no reading by this parser exists for. Nothing is fetched and no model is asked;
      // the result is a proposal (group rules are never approved here).
      // fixed: the cap in the next call is the upper bound of the batch.policy_reparse setting range (0-200); the size itself comes from the setting
      const reparseItems: { id: string; provider: string; url: string; storage_path: string }[] = Number(body.reparse_limit || 0) > 0
        ? await rpc("svc_provider_policy_reparse_next", { p_parser: POLICY_PARSER, p_limit: Math.min(Number(body.reparse_limit), 200) }) || [] : [];
      const reparse: Record<string, number> = { checked: 0, proposed: 0, no_values: 0, failed: 0 };
      await pool(reparseItems, 3, async (it) => {
        if (Date.now() - t0 > BUDGET_MS) return;
        try {
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const buf = new Uint8Array(await data.arrayBuffer());
          const md = buf[0] === 0x1f && buf[1] === 0x8b ? await new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(buf);
          const r = await rpc("svc_provider_policy_record", { p_source_id: it.id, p_parsed: englishPolicy(md) });
          reparse.checked++; reparse[String(r?.status) === "proposed" ? "proposed" : "no_values"]++;
        } catch { reparse.failed++ }
      });
      return j({ ok: true, mode, workerVersion: WORKER, parser: ADD_TESTS_PARSER, policies: items.length, tally, reparse_parser: POLICY_PARSER, reparse, ms: Date.now() - t0 });
    }

    if (mode === "provider_facts_inspect" || mode === "provider_facts_parse") {
      const docs: { id: string; provider: string; kind: string; url: string; storage_path: string }[] = await rpc("svc_provider_facts_docs", { p_ids: body.ids || null, p_kind: body.kind || null, p_limit: Math.min(Number(body.limit || 5), 400) });
      const chars = Math.min(Number(body.chars || 6000), 60000), from = Math.max(0, Number(body.offset || 0));
      const out: unknown[] = []; const tally: Record<string, number> = {};
      await pool(docs, 6, async (d) => {
        try {
          const { data, error } = await c.storage.from("evidence").download(d.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const md = await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text();
          const parsed = d.kind === "english_policy" ? englishPolicy(md) : d.kind === "intake_calendar" ? calendarStarts(md) : null;
          if (mode === "provider_facts_parse") {
            if (!parsed) return;
            const r = await rpc("svc_provider_policy_record", { p_source_id: d.id, p_parsed: parsed });
            tally[String(r?.status || "recorded")] = (tally[String(r?.status || "recorded")] || 0) + 1;
            if (body.summary) out.push({ id: d.id, provider: d.provider, kind: d.kind, status: r?.status, style: (parsed as { style?: string }).style, defaults: (parsed as { defaults?: unknown }).defaults, periods: (parsed as { periods?: unknown }).periods });
            return;
          }
          const lines = body.lines ? md.split("\n").filter((l) => new RegExp(String(body.lines), "i").test(l)).map((l) => l.slice(0, Number(body.line_chars || 400))).slice(0, Number(body.max_lines || 120)) : null;
          out.push({ id: d.id, provider: d.provider, kind: d.kind, url: d.url, chars: md.length, ...(lines ? { lines } : { text: md.slice(from, from + chars) }), ...(body.no_parse ? {} : { parsed }) });
        } catch (e) { tally.failed = (tally.failed || 0) + 1; out.push({ id: d.id, url: d.url, error: e instanceof Error ? e.message : String(e) }) }
      });
      return j({ ok: true, mode, workerVersion: WORKER, parser: POLICY_PARSER, docs: docs.length, tally, out });
    }

    // v1.0.66 (s1365): the provider fact read loop, shared by mode provider_facts (scheduled pick) and provider_facts_read (named sources, on demand)
    type FactDoc = { id: string; provider_id: string; kind: string; url: string; country: string; currency: string };
    const readFactDocs = async (docs: FactDoc[]): Promise<Record<string, number>> => {
      const tally: Record<string, number> = {};
      await pool(docs, 4, async (it) => {
        const g = Date.now() - t0 > BUDGET_MS ? { ok: false, why: "time budget" } : await useFcWhy("provider_facts_scrape", it.provider_id, it.url);
        if (!g.ok) {
          await rpc("svc_provider_facts_read_record", { p_id: it.id, p_status: "failed", p_http: null, p_storage_path: null, p_sha256: null, p_mime: null, p_rows: [], p_summary: { error: g.why } }); return
        }
        try {
          // v0.94.0 (R7): through the one client; a document rendered with a 4xx/5xx status has no content and is recorded as failed with that status
          const sc = await fcx.scrape({ proxy: FC_PROXY, url: it.url, formats: ["markdown"], onlyMainContent: true }, { use_case: "provider_facts_read", provider_id: it.provider_id }, { timeoutMs: 90000 });  // fixed: API time-out
          if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
          const d = sc.d;
          const md: string = sc.markdown;
          const http = Number(sc.page_status ?? sc.http);
          const extra = Math.max(0, Number(d?.data?.metadata?.creditsUsed ?? d?.creditsUsed ?? 1) - 1);
          if (extra > 0) await rpc("svc_coverage_usage", { p_units: extra, p_purpose: "provider_facts_scrape", p_provider_id: it.provider_id, p_url: it.url });
          if (!sc.accepted || md.length < 200) { await rpc("svc_provider_facts_read_record", { p_id: it.id, p_status: "failed", p_http: http, p_storage_path: null, p_sha256: null, p_mime: null, p_rows: [], p_summary: { error: d?.error || (sc.soft_error ? `page status ${sc.page_status}` : "no content"), chars: md.length } }); tally.failed = (tally.failed || 0) + 1; return }
          const sha = await sha256(new TextEncoder().encode(md));
          let path: string | null = `layer2/${it.country || "XX"}/provider-facts/${it.provider_id}/${it.id}/${sha}.md.gz`;
          const up = await c.storage.from("evidence").upload(path, await gzip(md), { contentType: "application/gzip", upsert: true });
          if (up.error) path = null;
          const parsed = it.kind === "fee_schedule" ? parseFeeRows(md) : { rows: [], summary: { chars: md.length } };
          const links = it.kind === "fee_schedule" ? feeLinks(md, it.url) : [];
          const res = await rpc("svc_provider_facts_read_record_v2", { p_id: it.id, p_status: "read", p_http: http, p_storage_path: path, p_sha256: path ? sha : null, p_mime: "text/markdown", p_rows: parsed.rows, p_summary: { ...parsed.summary, chars: md.length, title: String(d?.data?.metadata?.title || "").slice(0, 200) }, p_links: links });
          // Decision 227: English policy and academic calendar documents are parsed into a proposal (approved by a person)
          if (it.kind === "english_policy" || it.kind === "intake_calendar") {
            try { await rpc("svc_provider_policy_record", { p_source_id: it.id, p_parsed: it.kind === "english_policy" ? englishPolicy(md) : calendarStarts(md) }); tally.proposals = (tally.proposals || 0) + 1 }
            catch { tally.proposal_failed = (tally.proposal_failed || 0) + 1 }
          }
          tally.linked = (tally.linked || 0) + Number(res?.linked || 0);
          tally[it.kind] = (tally[it.kind] || 0) + 1; tally.fee_rows = (tally.fee_rows || 0) + Number(res?.fee_rows || 0);
        } catch (e) {
          await rpc("svc_provider_facts_read_record", { p_id: it.id, p_status: "failed", p_http: null, p_storage_path: null, p_sha256: null, p_mime: null, p_rows: [], p_summary: { error: e instanceof Error ? e.message : String(e) } });
          tally.failed = (tally.failed || 0) + 1;
        }
      });
      return tally;
    };
    // v1.0.84 (s1534): the missing-intakes evidence probe. Stage A reads the provider's stored documents ($0); stage B, only for a Firecrawl
    // tier 0 or 1 provider the database allows (paid_allowed), searches its own site once and scrapes at most two of its pages; every page is
    // stored as evidence first. The database (svc_intake_evidence_record_v1) completes the lease only under its fencing generation.
    if (mode === "intake_evidence_probe") {
      const nx = await rpc("svc_intake_evidence_next_v1", { p_worker: WORKER });
      const items: any[] = Array.isArray(nx?.items) ? nx.items : [];
      const tally: Record<string, number> = {};
      let done = 0, failed = 0;
      for (const it of items) {
        const t1 = Date.now();
        const pages: Record<string, unknown>[] = [], statements: Record<string, unknown>[] = [], unscoped: Record<string, unknown>[] = [];
        let loc = "unknown", credits = 0, reason = "no_source", outcome = "location_not_found", err: string | null = null, artefact: string | null = null, docsRead = 0;
        const take = (md: string, url: string, title: string, sha: string | null) => {
          const r = offeringStatements(md);
          for (const s of r.statements) statements.push({ ...s, url, title, sha256: sha });
          for (const u of r.unscoped.slice(0, 5)) unscoped.push({ ...u, url });  // fixed: diagnostic sample per page
          if (r.statements.length || r.unscoped.length) { loc = evidenceLocation(url, title); artefact = artefact || url }
        };
        try {
          for (const d of (Array.isArray(it.docs) ? it.docs : [])) {
            if (Date.now() - t0 > SOFT_STOP_MS) { reason = "zero_progress_stall"; break }
            try {
              const md = await readEvidenceCopy(c, String(d.storage_path));
              docsRead++;
              pages.push({ url: d.url, via: "stored", evidence_id: d.evidence_id, storage_path: d.storage_path, sha256: d.sha256 });
              take(md, String(d.url), "", d.sha256 ? String(d.sha256) : null);
            } catch { tally.stored_copy_missing = (tally.stored_copy_missing || 0) + 1 }
          }
          let host = "";
          try { host = it.website ? new URL(String(it.website)).hostname.replace(/^www\./, "") : "" } catch { host = "" }
          if (!statements.length && it.paid_allowed && !host) reason = "identity_unresolved";
          if (!statements.length && it.paid_allowed && host && Date.now() - t0 < SOFT_STOP_MS - 20000) {
            await rpc("svc_intake_evidence_heartbeat_v1", { p_provider_id: it.provider_id, p_fencing: it.fencing });
            const query = `site:${host} international students intakes start dates semester`;
            const g = await useFcWhy("provider_facts_search", it.provider_id, query);
            if (!g.ok) { reason = /robots/i.test(String(g.why)) ? "robots_blocked" : "no_source"; outcome = "resource_blocked"; err = String(g.why) }  // s1535: a refused spend waits and is tried again; it never blocks the provider
            else {
              const sr = await fcx.search({ query, limit: 3 }, { use_case: "provider_facts_search", provider_id: it.provider_id }, { timeoutMs: 45000, version: "v1" });  // fixed: API time-out
              credits += Number(sr?.d?.creditsUsed ?? 1) || 1;
              if (fcFailed(sr)) { reason = Number(sr?.http) === 429 ? "http_429_or_timeout" : "no_source"; err = String(sr?.rec?.error || "search failed") }
              else {
                const res: { url: string; title: string }[] = (Array.isArray(sr.d?.data) ? sr.d.data : [])
                  .map((x: any) => ({ url: String(x?.url || ""), title: String(x?.title || "") }))
                  .filter((x: { url: string }) => { try { return new URL(x.url).hostname.replace(/^www\./, "").endsWith(host) } catch { return false } })
                  .slice(0, 2);  // fixed: brief §7.2 B (at most two scrapes)
                if (!res.length) reason = "no_source";
                for (const r of res) {
                  if (Date.now() - t0 > SOFT_STOP_MS) { reason = "zero_progress_stall"; break }
                  const g2 = await useFcWhy("provider_facts_scrape", it.provider_id, r.url);
                  if (!g2.ok) { reason = "no_source"; err = String(g2.why); continue }
                  const sc = await fcx.scrape({ proxy: FC_PROXY, url: r.url, formats: ["markdown"], onlyMainContent: true }, { use_case: "provider_facts_read", provider_id: it.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
                  credits += Number(sc?.d?.data?.metadata?.creditsUsed ?? 1) || 1;
                  const http = Number(sc?.page_status ?? sc?.http ?? 0);
                  if (fcFailed(sc) || !sc.accepted || String(sc.markdown || "").length < 200) {
                    reason = http === 403 ? "http_403" : (http === 429 || /time/i.test(String(sc?.rec?.error || ""))) ? "http_429_or_timeout" : "no_source";
                    pages.push({ url: r.url, via: "firecrawl", http }); continue;
                  }
                  const md = String(sc.markdown);
                  const sha = await sha256(new TextEncoder().encode(md));
                  let path: string | null = `layer2/${it.country || "XX"}/intake-evidence/${it.provider_id}/${sha}.md.gz`;
                  const up = await c.storage.from("evidence").upload(path, await gzip(md), { contentType: "application/gzip", upsert: true });
                  if (up.error) path = null;
                  pages.push({ url: r.url, via: "firecrawl", storage_path: path, sha256: path ? sha : null, title: r.title, http });
                  if (path) { docsRead++; take(md, r.url, r.title, sha) }
                }
              }
            }
          } else if (!statements.length && !it.paid_allowed && !docsRead) { outcome = "HELD:BUDGET_GATE"; reason = "no_source" }
          if (statements.length) { outcome = "location_found"; reason = "proposed" }
          else if (outcome !== "HELD:BUDGET_GATE" && docsRead > 0 && reason === "no_source") reason = "parser_miss";
        } catch (e) { reason = "build_or_ci_error"; err = e instanceof Error ? e.message : String(e) }
        const rec = await rpc("svc_intake_evidence_record_v1", { p_payload: {
          provider_id: it.provider_id, fencing: it.fencing, worker: WORKER, outcome, reason_code: reason, evidence_location: loc, artefact_url: artefact,
          pages, statements, unscoped: unscoped.slice(0, 10), docs_read: docsRead, fc_credits: credits, ms: Date.now() - t1, error: err } }).catch((e: unknown) => ({ ok: false, error: String(e) }));
        tally[reason] = (tally[reason] || 0) + 1;
        if (rec?.ok) done++; else failed++;
      }
      return j({ ok: true, mode, workerVersion: VERSION, claimed: items.length, done, failed, tally, ms: Date.now() - t0 });  // s1535: "claimed", so the ledger counts done once
    }
    if (mode === "provider_facts") {
      const searches: { provider_id: string; kind: string; query: string }[] = await rpc("svc_provider_facts_search_next", { p_limit: Math.min(Number(body.search_limit || 12), 40) });
      let found = 0;
      await pool(searches, 6, async (it) => {
        if (Date.now() - t0 > BUDGET_MS / 2) { await rpc("svc_provider_facts_search_record", { p_provider_id: it.provider_id, p_kind: it.kind, p_http: 0, p_results: [], p_error: "time budget" }); return }
        { const g = await useFcWhy("provider_facts_search", it.provider_id, it.query);
          if (!g.ok) { await rpc("svc_provider_facts_search_record", { p_provider_id: it.provider_id, p_kind: it.kind, p_http: 0, p_results: [], p_error: g.why }); return } }
        let http = 0, results: { url: string; title: string }[] = [];
        try {
          const sr = await fcx.search({ query: it.query, limit: wsNum("search_results_scholarship_discover", 6) }, { use_case: "provider_facts_search", provider_id: it.provider_id }, { timeoutMs: 45000, version: "v1" });  // fixed: API time-out
          if (fcFailed(sr)) throw new Error(sr.rec.error || "search failed");
          http = sr.http ?? 0; const d = sr.d;
          results = Array.isArray(d?.data) ? d.data.map((x: { url?: string; title?: string }) => ({ url: String(x?.url || ""), title: String(x?.title || "") })).filter((x: { url: string }) => x.url) : [];
        } catch { http = 0 }
        found += Number(await rpc("svc_provider_facts_search_record", { p_provider_id: it.provider_id, p_kind: it.kind, p_http: http, p_results: results, p_error: null }) || 0);
      });
      const docs: FactDoc[] = await rpc("svc_provider_facts_read_next", { p_limit: Math.min(Number(body.read_limit || 6), 20) });
      const tally = await readFactDocs(docs);
      return j({ ok: true, mode, workerVersion: VERSION, searched: searches.length, sources_found: found, read: docs.length, tally, ms: Date.now() - t0 });
    }
    // v1.0.66 (s1365): read only the named provider fact sources (for example a next-year calendar added with admin_provider_central_page);
    // no discovery search. Each read still needs an open on-demand request covering the provider (useFcWhy), and the database claim keeps
    // read_next's rules (svc_provider_facts_read_ids_v1). At most 20 sources a call, as mode provider_facts reads.
    if (mode === "provider_facts_read") {
      const ids = (Array.isArray(body.ids) ? body.ids : []).map((x: unknown) => String(x)).filter((x: string) => /^[0-9a-f-]{36}$/i.test(x)).slice(0, 20);  // fixed: per-call cap, as read_limit
      if (!ids.length) return j({ ok: false, mode, workerVersion: VERSION, error: "ids required" }, 400);
      const docs: FactDoc[] = await rpc("svc_provider_facts_read_ids_v1", { p_ids: ids });
      const tally = await readFactDocs(docs);
      return j({ ok: true, mode, workerVersion: VERSION, asked: ids.length, read: docs.length, tally, ms: Date.now() - t0 });
    }

    // v0.8.0: scholarship discovery. Phase discover: a provider's own scholarship pages from its site maps (and a
    // scholarships.<domain> subdomain's), one Firecrawl map with search "scholarship" only when the site maps give none;
    // held Study Australia-only scholarships are matched to a page by exact name (address or title). Phase search: one
    // Firecrawl web search per held scholarship still without a page. Phase candidates: unheld pages at Australian
    // universities are read directly and offered to security.scholarship_admit_from_provider_page_v1.
    if (mode === "scholarship_discover") {
      const phase = String(body.phase || "all"), deadline = t0 + 105_000;
      const out: Record<string, unknown> = {};
      if (phase === "all" || phase === "discover") {
        // v0.58.0 (F4): each provider comes with its sources (website plus the scholarship catalogues recorded for it), all mapped in this run
        const provs: { provider_id: string; website: string; reason: string; hosts?: string[]; names: string[]; held: { scholarship_id: string; name: string }[]; sources?: string[] }[] = await rpc("svc_scholarship_discover_next", { p_limit: Math.min(Number(body.limit || 3), wsNum("scholarship.discover_providers_max", 6)) });
        const done: unknown[] = [];
        await pool(provs, 3, async (p) => {
          let site: URL;
          try { site = new URL(/^https?:/i.test(p.website) ? p.website : "https://" + p.website) } catch { await rpc("svc_scholarship_discover_record", { p_provider_id: p.provider_id, p_status: "failed", p_site_origin: null, p_method: "none", p_url_count: 0, p_candidates: [], p_matches: [], p_error: "invalid website" }); return }
          try {
            // v0.18.0: the site is mapped through the scraper only (its site maps included); no direct fetch of the site or its sitemaps
            const found = new Map<string, { url: string; title?: string; source: string }>();
            const methods: string[] = []; let total = 0;
            // v0.58.0 (F4): one map per distinct source origin and path (website first), each through the daily budget; a refused or failed map
            // is recorded by its reason and makes the result "deferred" (F3), never a final "empty"
            const srcs = [...new Set([site.origin, ...((p.sources || []).filter((u) => /^https?:\/\//i.test(u)))])].slice(0, wsNum("scholarship.sources_per_provider_max", 5));
            for (const src of srcs) {
              let origin = site.origin, hostname = site.hostname;
              try { const su = new URL(src); origin = su.pathname.length > 1 ? su.origin + su.pathname : su.origin; hostname = su.hostname } catch { continue }
              const gm = await useFcWhy("sch_map", p.provider_id, origin, true);
              if (gm.ok) {
                const m = await fcx.map({ url: origin, search: "scholarship", limit: wsNum("map_limit_scholarships", 5000), sitemap: "include", includeSubdomains: true }, { use_case: "scholarship_discover", provider_id: p.provider_id }, { timeoutMs: 60000 });  // fixed: API time-out
                if (!m.ok) methods.push(`map:${fcFailed(m) ? "timeout" : m.http}`);
                else {
                  const links = m.raw.map((x: any) => typeof x === "string" ? { url: x } : { url: x.url, title: x.title });
                  methods.push(`map_search(${links.length})`); total += links.length;
                  for (const u of links) if (u.url && keepScholarshipUrl(u.url, [site.hostname, hostname, ...(p.hosts || [])])) found.set(normUrl(u.url), { url: u.url, title: u.title, source: "map" });
                }
              } else methods.push(`map:${gm.why}`);
            }
            const cands = [...found.values()].slice(0, wsNum("scholarship.map_candidates_max", 6000));
            const pm: unknown[] = []; // v0.18.0: no matching of register (Study Australia) records; scholarships come from provider pages only
            const outcome = mapOutcome(methods, cands.length);  // v0.58.0 (F3)
            const rec = await rpc("svc_scholarship_discover_record", { p_provider_id: p.provider_id, p_status: outcome, p_site_origin: site.origin, p_method: methods.join("+") || "none", p_url_count: total, p_candidates: cands, p_matches: pm, p_error: outcome === "deferred" ? methods.filter((m) => m.startsWith("map:")).join(", ") : null });
            done.push({ provider_id: p.provider_id, status: outcome, sources: srcs.length, methods, total, kept: rec?.kept, held: (p.held || []).length, matched: rec?.matched });
          } catch (e) {
            await rpc("svc_scholarship_discover_record", { p_provider_id: p.provider_id, p_status: "failed", p_site_origin: site.origin, p_method: "discover", p_url_count: 0, p_candidates: [], p_matches: [], p_error: e instanceof Error ? e.message : String(e) });
            done.push({ provider_id: p.provider_id, status: "failed", error: e instanceof Error ? e.message : String(e) });
          }
        });
        out.discover = done;
      }
      // v0.18.0: the web search for register (Study Australia) records without a provider page is retired
      if ((phase === "all" || phase === "candidates") && Date.now() < deadline - 30000) {
        const items: { candidate_id: number; url: string; provider_id: string; site: string; currency?: string; hosts?: string[] }[] = await rpc("svc_scholarship_candidate_next", { p_limit: Math.min(Number(body.read_limit || 30), wsNum("scholarship.candidates_max", 60)) });
        const tally: Record<string, number> = {}; const admitted: unknown[] = [];
        await pool(items, 6, async (it) => {
          if (Date.now() > deadline) { await rpc("svc_scholarship_candidate_record", { p_candidate_id: it.candidate_id, p_read_status: "deferred", p_http_status: null, p_fetched_via: null, p_final_url: null, p_storage_path: null, p_sha256: null, p_facts: null }); return }
          // v0.18.0: candidates are read through the scraper only (Platform Admin, 11 Oct 2026)
          const pg = await readSchPage(it.url, it.provider_id);  // v0.58.0: award sections and redirected-away pages (F5, F7)
          const via = pg.via;
          // no scraper credit or service right now: back to the queue unchanged, tried again next run
          if (pg.status === "waiting_scraper") { await rpc("svc_scholarship_candidate_record", { p_candidate_id: it.candidate_id, p_read_status: "deferred", p_http_status: null, p_fetched_via: null, p_final_url: null, p_storage_path: null, p_sha256: null, p_facts: null }); tally.waiting_scraper = (tally.waiting_scraper || 0) + 1; return }
          let facts: Record<string, unknown> | null = null, path: string | null = null, sha: string | null = null;
          if (pg.status === "read") {
            let host = ""; try { host = new URL(/^https?:/i.test(it.site) ? it.site : "https://" + it.site).hostname } catch { /* */ }
            const adm = admissionCheck(pg.html, pg.finalUrl, [host, ...(it.hosts || [])]);
            facts = { ...scholarshipFacts(pg.html, titleOf(pg.html) + " " + h1Of(pg.html), adm.name || "", it.currency || null), page_title: titleOf(pg.html).slice(0, 200), h1: h1Of(pg.html).slice(0, 200), final_url: pg.finalUrl, extractor: SCH_VERSION, admission: adm };
          }
          // v0.19.2 (Platform Admin bugs 11/10-5, Fix 2): every page read keeps a stored copy (refused and too-thin pages too), so
          // each decision can be checked later; a page that would be admitted without its copy is not admitted
          if (pg.html && (pg.status === "read" || pg.status === "too_thin")) {
            const gz = await gzip(pg.html); sha = await sha256(new TextEncoder().encode(pg.html));
            path = `layer2/AU/scholarships/${it.provider_id}/candidates/${it.candidate_id}/${sha}.html.gz`;
            const up = await c.storage.from("evidence").upload(path, gz, { contentType: "application/gzip", upsert: true });
            if (up.error) { path = null; sha = null; if (facts && (facts.admission as any)?.admit) { (facts.admission as any).admit = false; (facts.admission as any).reasons = ["evidence_upload_failed"] } }
          }
          const res = await rpc("svc_scholarship_candidate_record", { p_candidate_id: it.candidate_id, p_read_status: pg.status, p_http_status: pg.http, p_fetched_via: via, p_final_url: pg.finalUrl, p_storage_path: path, p_sha256: sha, p_facts: facts });
          const k = res?.admitted ? "admitted" : pg.status === "read" ? (res?.reason ? "read:" + res.reason : "read:rejected") : pg.status;
          tally[k] = (tally[k] || 0) + 1;
          if (res?.admitted) admitted.push({ candidate_id: it.candidate_id, scholarship_id: res.scholarship_id, apply: res.apply?.changes });
        });
        out.candidates = { items: items.length, tally, admitted };
      }
      return j({ ok: true, mode, phase, ...out, firecrawlRemainingAboveReserve: fcRemaining, scholarshipFirecrawlLeft: schLeft, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER, scholarshipExtractor: SCH_VERSION });
    }
    // v1.0.46 (25 Nov 2026, CF-247 s1153, S2-Build, Platform Admin 17:13): meaning vectors for the StudySearch Portal's course search. The lane
    // portal-search-embed (security.portal_search_embed_fire_v1) sends {mode: "portal_search_embed"} to embed queued courses in batches
    // (public.svc_portal_search_embed_next / _record) until the time budget or the queue ends; catalogue.portal_course_search_v1 sends
    // {query_key, text} to embed one typed topic and cache it. The model is the pinned setting portal_search.embedding_model
    // (openai/text-embedding-3-small, 1536 dimensions); provider data collection is denied; spend is logged as portal_search_embedding and the
    // batch read refuses at the platform ceiling or the service's own ceiling. The text is the platform's own projected course text (no page
    // markup) with hidden and control characters removed, and a vector only orders results, so nothing is admitted from it.
    if (mode === "portal_search_embed") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const clean = (t: string) => String(t || "").replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F\u200B-\u200F\u2028-\u202F\u2060-\u206F\uFEFF]/g, " ").replace(/[ \t]+/g, " ").trim();
      const embedNow = async (model: string, dimensions: number, inputs: string[]) => {
        const r = await fetch("https://openrouter.ai/api/v1/embeddings", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
          body: JSON.stringify({ model, input: inputs, dimensions, encoding_format: "float", provider: { data_collection: "deny" } }), signal: AbortSignal.timeout(60000) });  // fixed: API time-out
        const text = await r.text();
        if (!r.ok) throw new Error(`embeddings HTTP ${r.status}: ${text.slice(0, 300)}`);
        const jj = JSON.parse(text); const data = [...(jj.data || [])].sort((a: any, b: any) => a.index - b.index);
        if (data.length !== inputs.length || data.some((d: any) => !Array.isArray(d.embedding) || d.embedding.length !== dimensions)) throw new Error("embeddings returned the wrong number or length of vectors");
        return { vectors: data.map((d: any) => d.embedding as number[]), tokens: Number(jj.usage?.total_tokens ?? jj.usage?.prompt_tokens ?? 0) };
      };
      if (body.query_key) {
        const text = clean(body.text).slice(0, 500);  // fixed: a typed topic is short
        if (!text || !String(body.query_key).startsWith("portal:")) return j({ ok: false, mode, error: "query needs text and a portal query_key", workerVersion: VERSION }, 400);
        const first: any = await rpc("svc_portal_search_embed_next", { p_limit: 1 });  // the model and the spend gate; one queued course rides along
        if (!first?.allowed) return j({ ok: true, mode, skipped: first?.reason || "not allowed", workerVersion: VERSION });
        const items: any[] = [...(first.items || [])];
        const out = await embedNow(first.model, first.dimensions, [text, ...items.map((i) => clean(i.text) || "course")]);
        const rec = await rpc("svc_portal_search_embed_record", { p_payload: { model: first.model, tokens: out.tokens, worker: VERSION,
          items: [{ query_key: body.query_key, embedding: out.vectors[0] }, ...items.map((i, n) => ({ job_id: i.job_id, course_id: i.course_id, content_hash: i.content_hash, embedding: out.vectors[n + 1] }))] } });
        return j({ ok: true, mode, query: true, recorded: rec, ms: Date.now() - t0, workerVersion: VERSION });
      }
      let batches = 0, recorded = 0, failed = 0, tokens = 0, cost = 0, stop = "";
      while (Date.now() - t0 < 100000) {  // fixed: stay inside the edge wall-clock limit
        const next: any = await rpc("svc_portal_search_embed_next", {});
        if (!next?.allowed) { stop = next?.reason || "not allowed"; break; }
        const items: any[] = [...(next.items || [])];
        if (!items.length) { stop = "queue empty"; break; }
        try {
          const out = await embedNow(next.model, next.dimensions, items.map((i) => clean(i.text) || "course"));
          const rec: any = await rpc("svc_portal_search_embed_record", { p_payload: { model: next.model, tokens: out.tokens, worker: VERSION,
            items: items.map((i, n) => ({ job_id: i.job_id, course_id: i.course_id, content_hash: i.content_hash, embedding: out.vectors[n] })) } });
          recorded += rec?.recorded || 0; tokens += rec?.tokens || 0; cost += Number(rec?.cost_usd || 0);
        } catch (e) {
          const msg = String((e as Error)?.message || e);
          await rpc("svc_portal_search_embed_record", { p_payload: { model: next.model, tokens: 0, worker: VERSION, items: items.map((i) => ({ job_id: i.job_id, error: msg })) } });
          failed += items.length; stop = `embedding failed: ${msg.slice(0, 200)}`; break;
        }
        batches++;
      }
      return j({ ok: true, mode, batches, recorded, failed, tokens, cost_usd: Math.round(cost * 1e6) / 1e6, stop, ms: Date.now() - t0, workerVersion: VERSION });
    }
    // read only: headings, name check, admission rules and page text of stored evidence (or a live page) for hand checks
    // v0.9.0 (Decision 211): eligibility criteria and award scope from stored scholarship pages (no fetch). Only the
    // two new facts are added; the page's other facts and course links stay as they are.
    // v0.17.37 (CF-247 v2.15.240): a provider's scholarship listing page, read for the coverage check (Scholarships > Coverage)
    if (mode === "scholarship_listing") {
      // v0.58.0 (F5, F6): a listing source is read page by page (rendered, with the catalogue wait), following its pagination (rel="next", a Next
      // link, page=N, startRank/numRanks in the query or the fragment) until it ends, the stated total is reached, a page adds nothing, or the
      // page limit for one run is hit. Complete only when the pagination ended by itself; otherwise partial with the address to continue from.
      // Every item (a linked scholarship, or an award of an umbrella page keyed by its code) goes to svc_scholarship_listing_record_v2, which
      // keeps listing membership and turns new items into candidates without duplicating a held page or record.
      const rows: { id: number; provider_id: string; url: string; hosts: string[]; next_url?: string | null }[] = await rpc("svc_scholarship_listing_next", { p_limit: Math.min(Number(body.limit || 6), wsNum("scholarship.listing_max", 20)) });
      const out: unknown[] = [];
      const maxPages = wsNum("scholarship.listing_pages_max", 10), maxItems = wsNum("scholarship.listing_items_max", 80);
      const labelOpts = { labels: wsNum("scholarship.label_sections_on", 0) > 0 };  // s1037: label-and-tier award sections (a setting, G2)
      // s1304 (reader lifecycle, scholarships): sample listing pages of proposed reader configurations are read from their stored copy only (no fetch,
      // no model, no write): the existing listing readers with the provider's hosts, then with the hosts the page links its awards to; the database
      // decides. An active configuration adds its qualified hosts to the provider's hosts for the read below.
      const qsch: any[] = ((await rpc("svc_reader_qualify_sch_next", { p_limit: Math.min(Number(body.limit || 6), wsNum("scholarship.listing_max", 20)) }).catch(() => [])) || []) as any[];
      for (const q of qsch) {
        let res: Record<string, unknown> = {};
        try {
          const { data, error } = await c.storage.from("evidence").download(String(q.storage_path || "")); if (error || !data) throw Error(error?.message || "missing stored copy");
          const b = new Uint8Array(await data.arrayBuffer());
          const html = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const base = String(q.url || ""), hosts = (q.hosts || []) as string[];
          const n0 = scholarshipListing(html, base, hosts, maxItems).length + awardSections(html, base, labelOpts).length;
          const cand = (q.config?.hosts_add as string[] | undefined)?.length ? q.config.hosts_add as string[] : listingCandidateHosts(html, base, hosts);
          const after = scholarshipListing(html, base, [...hosts, ...cand], maxItems);
          res = { items_before: n0, items_after: after.length + awardSections(html, base, labelOpts).length, hosts_added: cand, sample: after.slice(0, 5).map((x) => x.name) };
        } catch (e) { res = { error: (e instanceof Error ? e.message : String(e)).slice(0, 300) } }
        await rpc("svc_reader_qualify_sch_record", { p_version: q.qualify_version_id, p_listing: q.listing_id, p_result: res }).catch(() => null);
      }
      const schCfg: Record<string, string[]> = rows.length ? (((await rpc("svc_reader_config_sch_v1", { p_providers: [...new Set(rows.map((r) => r.provider_id))] }).catch(() => ({}))) || {}) as Record<string, string[]>) : {};
      for (const r of rows) if (schCfg[r.provider_id]?.length) r.hosts = [...(r.hosts || []), ...schCfg[r.provider_id]];
      await pool(rows, 3, async (r) => {
        const items = new Map<string, Record<string, unknown>>();
        let url: string | null = r.next_url || r.url, pages = 0, total: number | null = null, failed = false, lastNew = 0, http: number | null = null, err: string | null = null;
        const seenUrls = new Set<string>(), vias = new Set<string>();
        while (url && pages < maxPages && !seenUrls.has(url) && Date.now() - t0 < BUDGET_MS - 30000) {
          seenUrls.add(url);
          // v1.0.35 (23 Nov 2026, CF-247 s992, S2-Build, Platform Admin 15:39 and 17:49: $0 direct read of listing pages): the listing page is read
          // directly first (robots.txt respected, no credit) and the direct copy is used only when it gives at least one listing item or award
          // section; a page whose items the browser draws gives none directly and goes to the scraper as before (refused while the lane is held)
          let pg = await readSch(url, r.provider_id, wsNum("scholarship.catalogue_render_wait_ms", 5000), true);
          if (pg.via === "direct" && pg.status === "read" && scholarshipListing(pg.html, pg.finalUrl || url, r.hosts || [], maxItems).length + awardSections(pg.html, pg.finalUrl || url, labelOpts).length === 0)
            pg = await readSch(url, r.provider_id, wsNum("scholarship.catalogue_render_wait_ms", 5000), false);
          vias.add(pg.via || "none");
          http = pg.http;
          if (pg.status !== "read") { failed = true; err = pg.status; break }
          pages++;
          const base = pg.finalUrl || url;
          if (total === null) total = statedTotal(mainText(pg.html));
          const before = items.size;
          for (const it of scholarshipListing(pg.html, base, r.hosts || [], maxItems)) items.set(`url:${it.url || it.name}`, { ...it, kind: "link" });
          for (const a of awardSections(pg.html, base, labelOpts)) items.set(a.url ? `url:${a.url}` : `award:${a.key}`, { name: a.name, url: a.url, code: a.key, codes: a.codes, value_text: a.value_text, kind: a.url ? "link" : "award_section" });
          lastNew = items.size - before;
          const nx = nextPage(url, pg.html);
          url = nx && !seenUrls.has(nx) ? nx : null;
        }
        const paging = pagingState({ pages_read: pages, items: items.size, total_stated: total, next_url: url, last_page_new: lastNew, failed, page_limit_hit: !!url && pages >= maxPages });
        await rpc("svc_scholarship_listing_record_v2", { p_id: r.id, p_status: pages > 0 ? "read" : "failed", p_http_status: http, p_items: [...items.values()], p_error: err, p_paging: paging });
        out.push({ id: r.id, items: items.size, readVia: [...vias], ...paging });
      });
      return j({ ok: true, mode, pages: out, readVia: "direct_first", scholarshipFirecrawlLeft: schLeft, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER, scholarshipExtractor: SCH_VERSION });
    }
    if (mode === "scholarship_reextract") {
      const rows: { scholarship_id: string; storage_path: string }[] = await rpc("svc_scholarship_reextract_next", { p_limit: Math.min(Number(body.limit || 100), 300), p_version: SCH_VERSION });
      let done = 0, failed = 0; const changes: Record<string, number> = {};
      await pool(rows, 10, async (r) => {
        try {
          const { data, error } = await c.storage.from("evidence").download(r.storage_path);
          if (error || !data) throw Error(error?.message || "missing");
          const html = await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text();
          const text = mainText(html);
          const res = await rpc("svc_scholarship_reextract_record", { p_scholarship_id: r.scholarship_id, p_facts: { criteria: scholarshipCriteria(text), award_scope: awardScope(text), criteria_extractor: SCH_VERSION } });
          for (const k of (res?.changes || []) as string[]) changes[k] = (changes[k] || 0) + 1;
          done++;
        } catch { failed++ }
      });
      return j({ ok: true, mode, rows: rows.length, done, failed, changes, ms: Date.now() - t0, workerVersion: VERSION, scholarshipExtractor: SCH_VERSION });
    }
    const storedHtml = async (path: string) => { const { data, error } = await c.storage.from("evidence").download(path); if (error || !data) throw Error(error?.message || "missing"); return await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text() };
    // v0.97.0: the same stored copy as bytes (admission-gate.ts openCopy: decompressed, hashed over its bytes, then decoded as storedHtml decodes it)
    const storedCopy = async (path: string) => { const { data, error } = await c.storage.from("evidence").download(path); if (error || !data) throw Error(error?.message || "missing"); return await openCopy(new Uint8Array(await data.arrayBuffer()), "gzip") };
    // v0.20.0 (Platform Admin bugs 11/10-6, 11 Oct 2026: "scholarship to be read by code using Firecrawl but then use AI to extract
    // attributes"): each queued scholarship page (stored copy, or read now through the scraper and kept) is sent to the model and
    // instructions it was queued with. Every fact must quote the page; the quotes are checked here, and an unproven fact counts as not
    // stated. The database records the answer and, only while AI admission is on, applies it under the usual publish checks.
    if (mode === "scholarship_ai") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const items: any[] = await rpc("svc_scholarship_ai_next", { p_limit: Math.min(Number(body.limit || 8), 12) });
      const schTokens = answerLimit(ws, "scholarship_page");
      const tally: Record<string, number> = {}; let cost = 0;
      // v0.97.0 (pre-ai-admission-v1, Decision 278; admin docs/audits/studysearch-pre-ai-admission-gate-design.md §4): each read is judged before it is
      // sent and the decision recorded (public.svc_pre_ai_admission_record_v1). Off unless admission.gate_on; with every admission.enforce.<reason> at 0
      // nothing changes. A park (duplicate_input, over_budget_split) is not enforced here: this lane has no route for parked items yet.
      const GATE_ON = wsNum("admission.gate_on", 0) > 0, admissions: unknown[] = [];
      const gateSettings: GateSettings = { min_main_chars: wsNum("admission.min_main_chars", 300), sch_min_score: wsNum("admission.scholarship_min_score", 2), park_routed: false,
        enforce: Object.fromEntries(Object.keys(ws).filter((k) => k.startsWith("admission.enforce.")).map((k) => [k.slice(18), Number(ws[k]) >= 1])) as Partial<Record<Reason, boolean>> };
      await pool(items, 4, async (it) => {
        const t1 = Date.now();
        const rec = (x: Record<string, unknown>) => rpc("svc_scholarship_ai_record", { p_queue_id: it.queue_id, p_answer: null, p_checks: null, p_verdict: null, p_cost: 0, p_tokens_in: null, p_tokens_out: null, p_seconds: (Date.now() - t1) / 1000, p_error: null, p_storage_path: null, p_sha256: null, p_final_url: null, p_rule_facts: null, p_retry: false, ...x,
          ...(isKeyLimit(x.p_error) ? { p_error: null, p_retry: true } : {}) });  // v1.0.3: a key limit refusal gives the try back and waits (the existing retry path)
        // v0.78.0: a version 3 read may take up to SCH_V3_TIMEOUT_MS, so it starts only early in the call (the rest wait, no try used)
        if (Date.now() - t0 > BUDGET_MS - (Number(it.prompt_version || 0) >= 3 ? SCH_V3_TIMEOUT_MS : 25000)) { await rec({ p_retry: true }); tally.later = (tally.later || 0) + 1; return }
        let html = "", finalUrl = it.url, path: string | null = null, sha: string | null = null, ruleFacts: Record<string, unknown> | null = null;
        let spent = 0;  // v0.97.0 (R5): what this item's model calls cost, kept for the catch (a record that failed after a paid answer recorded 0: audit A4)
        let rawBytes: Uint8Array | null = null, storedBytes = 0;  // v0.97.0: the copy's decompressed bytes and stored size, for the gate (only while admission.gate_on)
        try {
          if (it.storage_path) { if (GATE_ON) { const cp = await storedCopy(it.storage_path); html = cp.text; rawBytes = cp.bytes; storedBytes = cp.stored_bytes } else html = await storedHtml(it.storage_path) }
          else {
            const pg = await readSch(it.url, it.provider_id || null);
            if (pg.status === "waiting_scraper") { await rec({ p_retry: true }); tally.waiting_scraper = (tally.waiting_scraper || 0) + 1; return }
            html = pg.html || ""; finalUrl = pg.finalUrl || it.url;
            if (html) {
              const gz = await gzip(html); sha = await sha256(new TextEncoder().encode(html));
              path = `layer2/AU/scholarships/${it.provider_id || "none"}/ai/${it.queue_id}/${sha}.html.gz`;
              const up = await c.storage.from("evidence").upload(path, gz, { contentType: "application/gzip", upsert: true });
              if (up.error) { path = null; sha = null }
              else if (GATE_ON) { rawBytes = new TextEncoder().encode(html); storedBytes = gz.length }  // the bytes stored are the bytes hashed
            }
            if (it.candidate_id) {
              let facts: Record<string, unknown> | null = null;
              if (pg.status === "read") { let host = ""; try { host = new URL(finalUrl).hostname } catch { /* */ } const adm = admissionCheck(html, finalUrl, [host]);
                facts = { ...scholarshipFacts(html, titleOf(html) + " " + h1Of(html), adm.name || "", it.currency || null), page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), final_url: finalUrl, extractor: SCH_VERSION, admission: adm } }
              ruleFacts = { read_status: pg.status, facts };
            }
          }
          if (!html) { await rec({ p_error: "the page could not be read", p_final_url: finalUrl }); tally.unread = (tally.unread || 0) + 1; return }
          // v0.83.0: a long-page recovery item reads the award's own section of the stored page (sch-extract.ts awardSection) instead of its first 14,000 characters
          const recovery = it.recovery === RECOVERY_VARIANT && Number(it.prompt_version || 0) >= 3;
          // v1.0.0: the stored markdown of the page when kept and switched on (reading.markdown_input); otherwise the stored HTML as before
          const schMd = it.storage_path ? await storedMarkdown(String(it.storage_path)) : null, pageText = schMd ? leanTextFromMarkdown(schMd).text : mainText(html);
          const section = recovery ? awardSection(pageText, it.scholarship_name || null, wsNum("reading.sch_recovery_section_chars", 6000)) : null;
          const title = titleOf(html).slice(0, 300), h1 = h1Of(html).slice(0, 300), text = section ? section.text : pageText.slice(0, 14000);
          // v0.77.0 (F-SCH redesign §4, §6): prompt version 3 reads one evidence bundle: the page and, when it links to one on the same site, its
          // eligibility or terms page, read directly (no credit; a refused or thin linked page is simply left out). Version 2 items read as before.
          const v3 = Number(it.prompt_version || 0) >= 3;
          let linked: BundlePart | null = null;
          if (v3 && Date.now() - t0 < BUDGET_MS - 45000) {
            const lk = eligibilityLinks(html, finalUrl, 1)[0];
            if (lk) { const dr = await readDirect(lk); if (dr.html && (dr.status === "read" || dr.status === "too_thin")) { const lt = mainText(dr.html).slice(0, recovery ? wsNum("reading.sch_recovery_linked_chars", 4000) : 8000); if (lt.length >= 200) linked = { id: "linked", url: dr.finalUrl || lk, title: titleOf(dr.html).slice(0, 200), text: lt } } }  // fixed: 200 characters is the least text that can carry a sentence of eligibility
          }
          const parts: BundlePart[] = [{ id: "page", url: finalUrl, title, h1, text }, ...(linked ? [linked] : [])];
          const bundleIn = { provider: it.provider || "", country: it.country || null, currency: it.currency || null, scholarship: recovery ? (it.scholarship_name || null) : undefined, parts };
          let gateDec: Decision | null = null;
          if (GATE_ON) try {
            // judged after the linked page is read (a direct read, no credit) and before any paid call: the fingerprint is the whole bundle (the stored
            // copy's byte hash, the linked page's hash or "none", the request context, the prompt text, the model and the answer shape), so a changed
            // linked page is a different input and never a duplicate. The gate never fails a read: an error in it is counted and the read goes ahead.
            const gatePath: string | null = it.storage_path || path, pathSha = gatePath?.match(/([0-9a-f]{64})\.[a-z.]+$/)?.[1] || null;
            const manifest: Partial<ArtifactManifest> | null = gatePath && rawBytes ? { evidence_id: null, bucket: "evidence", storage_path: gatePath, container: "gzip", content_mime: "text/html",
              content_sha256: pathSha || sha || undefined, stored_bytes: storedBytes, source_url: it.url, final_url: finalUrl, ...(it.storage_path ? {} : { captured_at: new Date().toISOString() }) } : null;
            const seen: string[] = [];
            const pv = Number(it.prompt_version || 0), promptKey = `scholarship-prompt-v${pv}${recovery ? `+${RECOVERY_VARIANT}` : ""}:${(await sha256Hex(String(it.prompt || ""))).slice(0, 16)}`;
            const gateIn = { lane: "scholarship" as const, html, url: finalUrl, manifest, raw_bytes: rawBytes, manifest_require: it.storage_path ? OPENED_COPY_REQUIRED : undefined,
              prompt_key: promptKey, model: String(it.model || ""), schema_key: v3 ? SCH_EXTRACT_CONTRACT : "scholarship_page_v2",
              linked_sha256: linked ? await sha256(new TextEncoder().encode(linked.text)) : null,
              context: { provider: it.provider || "", country: it.country || null, currency: it.currency || null, scholarship: recovery ? (it.scholarship_name || null) : null,
                         section: section ? { start: section.start, chars: section.chars } : null, linked_url: linked?.url || null } };
            let dec = await admit(gateIn, gateSettings);
            // duplicate_input is measured against answers already recorded for the same fingerprint (public.svc_pre_ai_admission_seen_v1); never fails the read
            if (dec.fingerprint) { const hit = await rpc("svc_pre_ai_admission_seen_v1", { p_fingerprints: [dec.fingerprint] }).catch(() => null); if (Array.isArray(hit)) seen.push(...hit.map(String)) }
            if (seen.length) dec = await admit({ ...gateIn, seen_fingerprints: new Set(seen) }, gateSettings);
            admissions.push(decisionRow(dec, { lane_item: "scholarship_ai_queue", item_id: it.queue_id, evidence_id: null, storage_path: gatePath, worker: WORKER }));
            gateDec = dec;
          } catch { tally.gate_error = (tally.gate_error || 0) + 1 }
          // only a reason the Platform Admin switched on stops a read, and only those codes are written (never a shadow or park code); nothing is spent
          if (gateDec?.decision === "reject" && gateDec.enforced.length > 0) {
            await rec({ p_error: `rejected_admission: ${gateDec.enforced.join(",")}`.slice(0, 400), p_storage_path: path, p_sha256: sha, p_final_url: finalUrl, p_rule_facts: ruleFacts });
            tally.rejected_admission = (tally.rejected_admission || 0) + 1; return;
          }
          const ask = async (reqBody: unknown, where: string) => {
            // v0.97.0 (R5): each attempt names its queue item in pipeline.ai_invocations, written once at the end of this call by public.svc_ai_model_answered_v1,
            // outside the queue and extraction tables: a paid answer's cost is kept there even when svc_scholarship_ai_record cannot write it
            const r = await cascadeFetch(fetch, { service: "scholarship_extraction", source: "scholarship_ai_queue", source_id: it.queue_id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
              body: JSON.stringify(reqBody), signal: AbortSignal.timeout(v3 ? SCH_V3_TIMEOUT_MS : 60000) });
            const d = await r.json().catch(() => ({}));
            // v0.54.0 (W32): a cut answer is named before anything else (an empty cut answer was "no answer") and the call's cost is kept on the error
            const ans = where === "scholarship_page" ? readAnswer(d, "scholarship_page", schTokens) : readAnswer(d, "scholarship_page", schTokens, where);
            return { r, d, ans, cost: ans.cost };
          };
          let a: any, c1 = 0, tokIn: number | null = null, tokOut: number | null = null;
          if (recovery) {
            // v0.83.0: two smaller calls over the same bundle (part A identity/eligibility/availability + version 2 keys; part B benefits/payment/
            // application/duration/summary), merged into one version 3 answer; both costs are kept, also when a part fails
            const [pa, pb] = await Promise.all([
              ask(scholarshipExtractPartRequest(it.model, it.prompt, bundleIn, "a", schTokens), "scholarship_page_part_a"),
              ask(scholarshipExtractPartRequest(it.model, it.prompt, bundleIn, "b", schTokens), "scholarship_page_part_b")]);
            c1 = pa.cost + pb.cost; cost += c1; spent = c1;
            for (const [x, nm] of [[pa, "part a"], [pb, "part b"]] as const) {
              if (!x.r.ok) throw readError(`recovery ${nm}: HTTP ${x.r.status}: ${JSON.stringify(x.d?.error || x.d).slice(0, 160)}`, c1);
              if (x.d?.model && !String(x.d.model).startsWith(it.model)) throw readError(`recovery ${nm}: returned model ${x.d.model}, not ${it.model}`, c1);
              if (!x.ans.ok) throw readError(`recovery ${nm}: ${x.ans.error}`, c1);
            }
            a = mergeRecoveryParts((pa.ans as any).a, (pb.ans as any).a);
            tokIn = (Number(pa.d?.usage?.prompt_tokens) || 0) + (Number(pb.d?.usage?.prompt_tokens) || 0) || null;
            tokOut = (Number(pa.d?.usage?.completion_tokens) || 0) + (Number(pb.d?.usage?.completion_tokens) || 0) || null;
          } else {
            const reqBody = v3 ? scholarshipExtractRequest(it.model, it.prompt, bundleIn, schTokens)
                               : scholarshipAiRequest(it.model, it.prompt, { provider: it.provider || "", url: finalUrl, title, h1, text }, schTokens);
            const x = await ask(reqBody, "scholarship_page"); c1 = x.cost; cost += c1; spent = c1;
            if (!x.r.ok) throw readError(`HTTP ${x.r.status}: ${JSON.stringify(x.d?.error || x.d).slice(0, 200)}`, c1);
            if (x.d?.model && !String(x.d.model).startsWith(it.model)) throw readError(`returned model ${x.d.model}, not ${it.model}`, c1);
            if (!x.ans.ok) throw readError(x.ans.error, c1);
            a = (x.ans as any).a; tokIn = x.d?.usage?.prompt_tokens ?? null; tokOut = x.d?.usage?.completion_tokens ?? null;
          }
          const checks: Record<string, unknown> = checkScholarshipAnswer(a, `${title} ${h1} ${text}${linked ? " " + linked.text : ""}`, it.country || null);
          if (v3) {
            checks.contract = SCH_EXTRACT_CONTRACT;
            checks.detail = checkScholarshipDetail(a.detail, parts, NAT_NAMES);
            // which source proved who may apply (the linked terms page counts as the scholarship's own official evidence)
            checks.audience_source = checks.audience ? quoteSource(a.audience_quote, parts) : null;
            a.bundle = { page: finalUrl, linked: linked?.url || null, linked_sha256: linked ? await sha256(new TextEncoder().encode(linked.text)) : null,
                         ...(section ? { section: { start: section.start, chars: section.chars, found: section.found, sha256: await sha256(new TextEncoder().encode(section.text)) } } : {}) };
            if (recovery) checks.recovery = { variant: RECOVERY_VARIANT, parts: 2, section_found: section?.found ?? null, section_chars: section?.chars ?? null };
          }
          const verdict = !a.is_scholarship ? "not_scholarship" : !a.single_scholarship ? "listing" : !checks.name ? "unproven" : "scholarship";
          await rec({ p_answer: a, p_checks: checks, p_verdict: verdict, p_cost: c1, p_tokens_in: tokIn, p_tokens_out: tokOut,
                      p_storage_path: path, p_sha256: sha, p_final_url: finalUrl, p_rule_facts: ruleFacts });
          tally[verdict] = (tally[verdict] || 0) + 1;
        } catch (e) {
          // v0.54.0 (W32): cost recorded on a failed read. v0.97.0 (R5): also when the record itself failed after a paid answer (errorCost is 0 for a
          // record error, so the paid cost is spent). That fallback goes to the same svc_scholarship_ai_record, which locks the same queue row: if it fails
          // too it is counted (record_failed) and never fails the batch; the cost then stays in pipeline.ai_invocations (source_id = this queue item).
          try {
            await rec({ p_error: (e instanceof Error ? e.message : String(e)).slice(0, 400), p_cost: errorCost(e) || spent, p_storage_path: path, p_sha256: sha, p_final_url: finalUrl, p_rule_facts: ruleFacts });
          } catch { tally.record_failed = (tally.record_failed || 0) + 1 }
          tally.error = (tally.error || 0) + 1;
        }
      });
      const admitted = admissions.length ? await rpc("svc_pre_ai_admission_record_v1", { p_rows: noNul(admissions) }).catch((e) => ({ error: (e instanceof Error ? e.message : String(e)).slice(0, 200) })) : null;  // never fails the call
      return j({ ok: true, mode, items: items.length, tally, cost_usd: cost, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER, ...(GATE_ON ? { admission: { gate: ADMISSION_GATE, judged: admissions.length, recorded: admitted } } : {}) });
    }
    // v0.34.0 (20 Oct 2026, Platform Admin "NZQA Code signatory (Recommended)"): New Zealand providers that enrol international students. Each
    // provider page NZQA publishes (stored by the Layer 1 NZQA reader in its batch files) says whether the organisation is a signatory to the
    // Code of Practice for the pastoral care of international students; only signatories may enrol them. The stored files are read (no
    // fetch, no credit) and each provider's number, whether the sentence is there and the sentence itself are recorded; the database sets
    // the international-enrolment flag from them (security.nz_cop_apply_v1). Read only here.
    if (mode === "nz_cop") {
      const files: any[] = await rpc("svc_nz_cop_next", { p_limit: Math.max(1, Math.min(Number(body?.limit) || 3, 10)) });  // fixed: files a call (each about 1 MB)
      if (!Array.isArray(files) || !files.length) return j({ ok: true, mode, idle: true, worker: WORKER });
      const SIGN = /[^.<>]*\bis a Signatory to the (?:Education \(Pastoral Care[^)]*\) )?Code(?: of Practice)?[^.<>]*\./i;
      const NOT = /[^.<>]*\b(?:is not|is no longer|not) a Signatory to the[^.<>]*\./i;
      const out: any[] = [];
      for (const f of files) {
        try {
          const { data, error } = await c.storage.from("evidence").download(f.path);
          if (error || !data) throw Error(`stored file missing: ${f.path}`);
          const parsed = JSON.parse(await data.text());
          const list = Array.isArray(parsed) ? parsed : Array.isArray(parsed?.providers) ? parsed.providers : [];
          const rows = list.filter((x: any) => x?.provider_code && typeof x?.detailsHtml === "string").map((x: any) => {
            const text = String(x.detailsHtml).replace(/<[^>]+>/g, " ").replace(/&nbsp;/gi, " ").replace(/&amp;/gi, "&").replace(/\s+/g, " ");
            const no = text.match(NOT), yes = no ? null : text.match(SIGN);
            // v0.34.1: the NZQA type and the words around "Code" are kept, so a page worded differently (the universities) can be seen
            const at = text.search(/Code of Practice|Pastoral Care|Signatory|international (?:students|learners)/i);
            return { code: String(x.provider_code), name: x.provider_name || null, signatory: Boolean(yes), explicit_no: Boolean(no), quote: (yes || no)?.[0]?.trim().slice(0, 300) || null, nzqa_id: x.providerId || null,
                     type: x.type || null, snippet: at < 0 ? null : text.slice(Math.max(0, at - 120), at + 280).trim() };
          });
          out.push({ path: f.path, providers: rows.length, signatories: rows.filter((r: any) => r.signatory).length, result: await rpc("svc_nz_cop_record", { p_path: f.path, p_rows: rows, p_error: null, p_reader: "v2" }) });
        } catch (e) {
          const msg = e instanceof Error ? e.message : String(e);
          await rpc("svc_nz_cop_record", { p_path: f.path, p_rows: [], p_error: msg.slice(0, 500), p_reader: "v2" });
          out.push({ path: f.path, error: msg });
        }
      }
      // v0.59.3: the ledger counts files read and failed (svc_worker_report_v1 reads "read" and "failed")
      const nzFailed = out.filter((x: any) => x?.error).length;
      return j({ ok: true, mode, files: out, read: out.length, failed: nzFailed, worker: WORKER });
    }
    // v0.33.0 (19 Oct 2026, Platform Admin 22:47 "AI re-check, then finish"): a held scholarship page (held because a quote did not prove
    // who it is for or its value, or the page was not read) is asked one narrow question by the first (cheap) model of the chain: who may
    // apply and the value, each with the exact sentence. The sentences are checked on the page and must say international or domestic in
    // words (as checkScholarshipAnswer does). The answer becomes a recommendation on the held item; nothing is published or rejected here.
    if (mode === "scholarship_recheck") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const items: any[] = await rpc("svc_scholarship_recheck_next", { p_limit: Math.min(Number(body.limit || 12), 40) });
      const recheckTokens = answerLimit(ws, "scholarship_recheck");
      const tally: Record<string, number> = {}; let cost = 0;
      await pool(items, 4, async (it) => {
        let usedModel = String(it.model || ""); const rec = async (result: Record<string, unknown> | null, c1: number, err: string | null) => { const res = await rpc("svc_scholarship_recheck_record", { p_id: it.id, p_result: result, p_cost: c1, p_error: err }); if (usedModel !== String(it.model || "")) await rpc("svc_ai_model_answered_v1", { p_source: "scholarship_ai_reviews", p_source_id: String(it.id), p_model: usedModel }).catch(() => null); return res };
        if (Date.now() - t0 > BUDGET_MS - 25000) { await rec(null, 0, "time budget"); tally.later = (tally.later || 0) + 1; return }
        let c1 = 0;
        try {
          let html = "";
          if (it.storage_path) html = await storedHtml(it.storage_path).catch(() => "");
          if (!html) { const pg = await readSch(it.url, it.provider_id || null); html = pg.status === "read" ? pg.html || "" : "" }
          if (!html) { await rec({ recommendation: "unsettled", why: "The page could not be read again." }, 0, null); tally.unread = (tally.unread || 0) + 1; return }
          const title = titleOf(html).slice(0, 300), h1 = h1Of(html).slice(0, 300), text = mainText(html).slice(0, 14000);
          const r = await cascadeFetch(fetch, { models: (it as any).models, deadline: t0 + BUDGET_MS - 25000, service: "scholarship_extraction", source: "scholarship_recheck", source_id: it.id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify(scholarshipRecheckRequest(it.model, { name: it.name || "", provider: it.provider || "", url: it.url, title, h1, text }, recheckTokens)), signal: AbortSignal.timeout(60000) });
          const d = await r.json().catch(() => ({})); usedModel = sentModel(d, it.model);
          // v0.54.0 (W32): the cost is counted before any check; a cut or empty answer fails the re-check, named (an empty answer was read as "{}")
          const ans = readAnswer(d, "scholarship_recheck", recheckTokens); c1 = ans.cost; cost += c1;
          if (!r.ok) throw Error(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`);
          if (d?.model && !String(d.model).startsWith(sentModel(d, it.model))) throw Error(`returned model ${d.model}, not ${it.model}`);
          if (!ans.ok) throw Error(ans.error);
          const a = ans.a;
          const out = judgeScholarshipRecheck(a, `${title} ${h1} ${text}`);
          await rec({ ...out, model: it.model }, c1, null);
          tally[out.recommendation] = (tally[out.recommendation] || 0) + 1;
        } catch (e) {
          await rec(null, c1, (e instanceof Error ? e.message : String(e)).slice(0, 300));
          tally.error = (tally.error || 0) + 1;
        }
      });
      return j({ ok: true, mode, items: items.length, tally, cost_usd: cost, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // v0.75.0 (12 Nov 2026, CF-247 F-SCH.01, eligibility.ts): a scholarship page refused only because no sentence said international students may
    // apply is read again with the re-check question (stored copy first, no Firecrawl); when the page is silent, at most links_max pages it links
    // to for its eligibility or conditions on the same site are read (Firecrawl through the scholarship share) and asked the same question about
    // that scholarship. Each sentence must be on the page it was read from and name international or domestic students in words. Every item
    // leased is answered exactly once through public.svc_scholarship_eligibility_record; the database decides (shadow until sch_elig.apply_on).
    if (mode === "scholarship_eligibility") {
      const w: any = await rpc("svc_scholarship_eligibility_next", { p_limit: Math.min(Number(body.limit || 10), 40) });  // fixed: the setting batch.sch_eligibility_read's upper bound
      const items: any[] = Array.isArray(w?.items) ? w.items : [];
      if (!items.length) return j({ ok: true, mode, items: 0, read: 0, failed: 0, held: w?.held ?? null, worker: WORKER });
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      const tokens = answerLimit(ws, "scholarship_recheck"), ors = orStats();
      const tally: Record<string, number> = {}; let cost = 0;
      const bump = (k: string) => { tally[k] = (tally[k] || 0) + 1 };
      await pool(items, 4, async (it) => {
        const rec = (result: Record<string, unknown> | null, c1: number, err: string | null) => isKeyLimit(err) ? keyRelease("scholarship_eligibility_reads", [{ id: it.id, cost: c1 }])  // v1.0.3: back to the queue
          : rpc("svc_scholarship_eligibility_record", { p_id: it.id, p_result: result, p_cost: c1, p_error: err });
        if (!key) { await rec(null, 0, "OpenRouter credential unavailable"); bump("error"); return }
        if (Date.now() - t0 > BUDGET_MS - 30000) { await rec(null, 0, "time budget"); bump("later"); return }
        let c1 = 0;
        const ask = async (html: string, url: string, from: string | null) => {
          const title = titleOf(html).slice(0, 300), h1 = h1Of(html).slice(0, 300), text = mainText(html).slice(0, 14000);
          let req: any = scholarshipRecheckRequest(it.model, { name: it.name || "", provider: it.provider || "", url, title, h1, text }, tokens);
          if (from) req = linkedPageNote(req, it.name || "", from);
          const r = await cascadeFetch(ors.fetch, { service: "scholarship_eligibility" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify(req), signal: AbortSignal.timeout(60000) });  // fixed: API time-out of one call
          const d = await r.json().catch(() => ({}));
          const ans = readAnswer(d, "scholarship_recheck", tokens, from ? "linked page" : "page"); c1 += ans.cost; cost += ans.cost;
          if (!r.ok) throw Error(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`);
          if (d?.model && !String(d.model).startsWith(it.model)) throw Error(`returned model ${d.model}, not ${it.model}`);
          if (!ans.ok) throw Error(ans.error);
          return eligibilityProof(judgeScholarshipRecheck(ans.a, `${title} ${h1} ${text}`));  // v0.76.0: "international" must describe who may apply
        };
        try {
          let html = "", via = "stored";
          if (it.storage_path) html = await storedHtml(it.storage_path).catch(() => "");
          if (!html) { via = "firecrawl"; const pg = await readSch(it.url, it.provider_id || null); html = pg.status === "read" ? pg.html || "" : "" }
          if (!html) { await rec({ outcome: "unread", page_via: via }, 0, null); bump("unread"); return }
          const first = await ask(html, it.url, null);
          const linked: { url: string; status: string; judged?: any }[] = [];
          if (!first.audience_proven && it.link_follow) {
            for (const u of eligibilityLinks(html, it.url, Number(it.links_max || 0))) {
              const pg = await readSch(u, it.provider_id || null);
              if (pg.status !== "read" || !pg.html) { linked.push({ url: u, status: pg.status }); continue }
              const judged = await ask(pg.html, pg.finalUrl || u, it.url);
              linked.push({ url: pg.finalUrl || u, status: "read", judged });
              if (judged.audience_proven) break;
            }
          }
          const o = eligibilityOutcome(first, linked);
          await rec({ outcome: o.outcome, source: o.source, source_url: o.source === "linked" ? o.source_url : it.url, page_via: via, model: it.model,
                      ...(o.judged || {}), page: o.source === "linked" ? first : undefined,
                      links: linked.map((l) => ({ url: l.url, status: l.status, audience: l.judged?.audience ?? null, proven: l.judged?.audience_proven ?? null })) }, c1, null);
          bump(o.outcome === "proven" ? `proven_${o.source}_${o.judged?.audience}` : o.outcome);
        } catch (e) {
          await rec(null, c1, (e instanceof Error ? e.message : String(e)).slice(0, 300));
          bump("error");
        }
      });
      return j({ ok: true, mode, items: items.length, read: items.length - (tally.error || 0) - (tally.later || 0), failed: tally.error || 0, tally, cost_usd: cost,
                 openrouter: ors.summary(), ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // v0.21.0 (fix 3): central pages read with a pinned model; recorded as proposals for a person to approve
    // v0.59.5 (3 Nov 2026, CF-247 P0 autonomous operations; workstream A interface request, contract ops-diagnose-v1 of migration
    // 20261104100000): AI-assisted diagnosis of integration issues the deterministic classifier diagnosed with low confidence (ops-diagnose.ts).
    // public.svc_ops_diagnosis_next leases requests only while ops.ai_diagnosis_on is 1 and inside the AI guards (daily ceiling, lane cap
    // ops.ai_diagnosis_usd_per_day); each carries its pinned model, instructions and response_schema. One call per request through the existing
    // OpenRouter path (credential, require_parameters, the pinned model only, the answer limit a setting); every request leased is answered exactly
    // once through public.svc_ops_diagnosis_record: the contract's answer, or {error} with the cost spent (recorded, never asked again).
    if (mode === "ops_diagnose") {
      const w: any = await rpc("svc_ops_diagnosis_next", { p_limit: Math.min(Number(body.limit || 5), 20) });  // fixed: the setting batch.ops_diagnose's upper bound
      const items: any[] = Array.isArray(w?.items) ? w.items : [];
      if (!items.length) return j({ ok: true, mode, items: 0, held: w?.held ?? null, worker: WORKER });
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      const maxTokens = opsDiagnoseLimit(ws), ors = orStats(), tally: Record<string, number> = {}; let cost = 0, dropped = 0;
      await pool(items, 2, async (it) => {
        let out: { answer: Record<string, unknown>; cost: number; dropped_quotes: number };
        const why = !key ? "OpenRouter credential unavailable" : opsDiagnoseUsable(it) ?? (Date.now() - t0 > BUDGET_MS - 20000 ? "time budget" : null);
        if (why) out = { answer: { error: why }, cost: 0, dropped_quotes: 0 };
        else {
          try {
            const r = await cascadeFetch(ors.fetch, { service: "ops_diagnosis" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
              body: JSON.stringify(opsDiagnoseRequest(it, maxTokens)), signal: AbortSignal.timeout(60000) });  // fixed: API time-out of one call
            const d = await r.json().catch((e) => ({ unreadable: e instanceof Error ? e.message : String(e) }));
            out = opsDiagnoseAnswer(d, it, maxTokens, r.ok, r.status);
          } catch (e) { out = { answer: { error: `call failed: ${(e instanceof Error ? e.message : String(e)).slice(0, 200)}` }, cost: 0, dropped_quotes: 0 } }
        }
        cost += out.cost; dropped += out.dropped_quotes;
        try {
          const res = await rpc("svc_ops_diagnosis_record", { p_id: Number(it.id), p_answer: out.answer, p_cost_usd: out.cost });
          const st = String(res?.state || "recorded") + (res?.applied ? "_applied" : "");
          tally[st] = (tally[st] || 0) + 1;
        } catch (e) { tally.record_failed = (tally.record_failed || 0) + 1 }
      });
      return j({ ok: true, mode, items: items.length, tally, dropped_quotes: dropped, cost_usd: cost, openrouter: ors.summary(), contract: OPS_DIAGNOSE_CONTRACT, ms: Date.now() - t0, worker: WORKER });
    }
    // v0.79.0 (13 Nov 2026, CF-247 Decision 276 AER v2 step 1): the shadow course-page reader. The database picks the courses (sample, priority
    // providers, budget, switch aer.v2_shadow_on) and hands over the trial prompt version; each stored page is read once with the pinned model,
    // every record is checked by the verifier (aer-v2.ts) and the result is recorded in pipeline.aer_v2_shadow_results. Nothing is admitted.
    // v0.93.0 (14 Nov 2026, CF-247 S1-AER, Platform Admin 14 Nov 2026 option 1): the AER v2 prompt v3 benchmark on the platform AI evaluation framework.
    // The database leases one opened run (public.svc_aer_v3_eval_next_v1: both switches on, under the spend cap) with the version (text, sha-256, pinned model,
    // provider pins, params) and the unanswered examples, each with its frozen stored page. Each page is read as the platform's one [B#] block form
    // (aerV3Blocks over leanText, never cut), sent once to the pinned model with require_parameters, and every record checked by the v3 verifier. The answers
    // go back through the framework (public.svc_ai_eval_answer_record_v1); security.ai_eval_score_v1 scores them against the frozen gold rows. Nothing is admitted.
    if (mode === AER_V3_EVAL_MODE) {
      const w: any = await rpc("svc_aer_v3_eval_next_v1", {});
      if (!w?.run) return j({ ok: true, mode, run: null, why: w?.why ?? null, worker: WORKER });
      const ver = w?.version || {}, spec = ver.spec || {}, system = String(ver.body || ""), model = String(ver.model || "");
      if (!system || !model || String(spec.answer_contract || "") !== AER_V3_CONTRACT || (await aerV2Sha256(system)) !== String(spec.system_sha256 || "")) {
        return j({ ok: false, mode, run: w.run, error: "the benchmark version is not an AER v3 prompt whose text matches its recorded sha-256 (or has no pinned model)", worker: WORKER }, 409);
      }
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, run: w.run, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      // v1.0.19 (s674, Platform Admin 18 Nov 2026 20:53): the run is answered in a background task (EdgeRuntime.waitUntil) so a call may wait up to
      // AER_V3_EVAL_CALL_MS (180 s) inside AER_V3_EVAL_BUDGET_MS; the caller gets 202 at once and reads the run's recorded answers. Without EdgeRuntime it answers inline.
      const streamed = body?.stream === true, edge = (globalThis as any).EdgeRuntime, bg = !streamed && !!edge?.waitUntil;
      const work = async () => {
        const refs = aerV2Refs(w?.countries, w?.qualifications), quals = (Array.isArray(w?.qualifications) ? w.qualifications : []).map((q: any) => ({ code: String(q.code), name: String(q.name) }));
        const pageChars = wsNum("reading.aer_v2_page_chars", 60000), maxTokens = wsNum("reading.aer_v2_max_tokens", 6000), gapMax = wsNum("reading.aer_v3_lead_in_max_blocks", 3);
        const longOn = wsNum("reading.aer_v2_long_page_sections_on", 0) === 1;
        const quoteMax = Number(spec.quote_max_chars) || 300;  // fixed: the prompt's own quote limit when the version has none
        const routing = spec.routing && typeof spec.routing === "object" ? spec.routing : null, params = spec.params && typeof spec.params === "object" ? spec.params : null;
        const cap = Number(w?.budget?.cap_usd) || 0; let spent = Number(w?.budget?.spent_usd) || 0;
        const examples: any[] = (Array.isArray(w?.examples) ? w.examples : []).slice(0, bg || streamed ? AER_V3_EVAL_TASK_MAX : undefined), answers: any[] = [], ors = orStats(), tally: Record<string, number> = {};
        const late = () => Date.now() - t0 > AER_V3_EVAL_BUDGET_MS - 25000;  // fixed: time left for the last call and the record
        await pool(examples, Math.max(1, Math.min(wsNum("reading.aer_v2_concurrency", 4), 8)), async (x: any) => {  // fixed: the setting's upper bound (reading.aer_v2_concurrency)
          if (late()) { tally.time_budget = (tally.time_budget || 0) + 1; return }  // not answered: the run is leased again
          if (spent >= cap) { tally.spend_cap = (tally.spend_cap || 0) + 1; return }
          const ans: any = { example_id: x.example_id, verdict: null, value: null, quote: null, quote_on_page: false, tokens_in: null, tokens_out: null, cost_usd: 0, error: null };
          try {
            const raw = await readEvidenceCopy(c, String(x.storage_path)), blocks = aerV3Blocks(leanText(raw), pageDataItems(raw));
            // v1.0.6: a long page sends its entry requirement sections when reading.aer_v2_long_page_sections_on is 1; never a cut page (lean-sections.ts longPageWindow)
            const lp = longPageWindow(blocks, pageChars, longOn);
            if (!lp.send) { ans.error = `page_too_long: ${blocks.text.length} characters, more than reading.aer_v2_page_chars (${pageChars}); a cut page is never read` + (lp.window ? `; the entry requirement sections are ${lp.window.chars} characters${lp.window.no_selection ? " (none found)" : ""}` : ""); if (lp.window) ans.window = lp.window }
            else {
              const user = aerV3User({ title: x.title, provider: x.provider, provider_country: x.provider_country, level: x.level, url: x.url }, quals, lp.send, blocks.blocks.length);
              for (let attempt = 1; attempt <= 2; attempt++) {  // fixed: the plan's one retry of a call that returned no answer
                // v0.95.0: a call may wait only for the time this worker call has left (a slow answer past the platform's wall-clock limit lost every answer of the call)
                const callMs = Math.min(AER_V3_EVAL_CALL_MS, t0 + AER_V3_EVAL_BUDGET_MS - 10000 - Date.now());  // fixed: API time-out of one call (s674: 180 s), and the margin to record the answers
                if (callMs < 20000) { if (attempt === 1) { ans.error = null; tally.time_budget = (tally.time_budget || 0) + 1; ans.skip = true } break }  // fixed: too little time left to wait for an answer; the example is leased again
                const r = await cascadeFetch(ors.fetch, { models: null, deadline: t0 + AER_V3_EVAL_BUDGET_MS - 25000, service: "entry_requirements_v2_shadow" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
                  body: JSON.stringify(aerV3Request(model, system, user, maxTokens, routing, params)), signal: AbortSignal.timeout(callMs) });
                const d: any = await r.json().catch((e) => ({ unreadable: e instanceof Error ? e.message : String(e) }));
                if (d?.unreadable !== undefined) { ans.error = `timeout: no complete answer within ${Math.round(callMs / 1000)} s (${String(d.unreadable).slice(0, 120)})`; tally.timeout = (tally.timeout || 0) + 1; break }  // v0.95.0: the body was cut, not an empty answer
                const a = aerV2Answer(d, sentModel(d, model));
                ans.cost_usd += a.cost; spent += a.cost;
                ans.tokens_in = (ans.tokens_in || 0) + (Number(d?.usage?.prompt_tokens) || 0); ans.tokens_out = (ans.tokens_out || 0) + (Number(d?.usage?.completion_tokens) || 0);
                const noAnswer = !r.ok ? r.status >= 500 : !a.ok && /^no_answer/.test(a.error);
                if (!r.ok) ans.error = `HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`;
                else if (!a.ok) ans.error = a.error;
                else {
                  const v = aerV3Verify(a.a, blocks, refs, quoteMax, gapMax);
                  ans.error = null; ans.verdict = v.passed > 0 ? "accept" : "no_value"; ans.quote_on_page = v.failed === 0 && v.passed > 0;
                  ans.value = { records: v.records, checks: v.checks, seen: v.seen_not_mapped, passed: v.passed, failed: v.failed, input: lp.send.input, input_chars: lp.send.text.length, blocks: lp.send.blocks.length, window: lp.window, model: sentModel(d, model), attempt,
                    quote_diag: aerV3QuoteDiag(v.records, blocks, v.checks) };  // v0.94.0: where each failed quote is on the page (diagnostic only)
                  break;
                }
                if (!noAnswer || attempt === 2 || spent >= cap || late()) break;
                tally.retried = (tally.retried || 0) + 1;
              }
            }
          } catch (e) { ans.error = `read failed: ${(e instanceof Error ? e.message : String(e)).slice(0, 200)}` }
          if (ans.skip) return;  // not answered: leased again by a later call
          tally[ans.error ? "error" : "answered"] = (tally[ans.error ? "error" : "answered"] || 0) + 1;
          answers.push(ans);
          // v1.0.19 (s674): each answer is recorded as soon as it is given, so a task the platform stops keeps what it answered (on conflict, nothing twice)
          await rpc("svc_ai_eval_answer_record_v1", { p_run: w.run, p_answers: { answers: [ans], worker: WORKER } }).catch(() => { tally.record_retry = (tally.record_retry || 0) + 1 });
        });
        let rec: any = null;
        try { rec = await rpc("svc_ai_eval_answer_record_v1", { p_run: w.run, p_answers: { answers, worker: WORKER } }) } catch (e) { tally.record_failed = 1; rec = { error: e instanceof Error ? e.message : String(e) } }
        return j({ ok: true, mode, run: w.run, version: ver.version, model, examples: examples.length, tally, recorded: rec, cost_usd: answers.reduce((t, a) => t + (Number(a.cost_usd) || 0), 0),
          spent_usd: spent, cap_usd: cap, openrouter: ors.summary(), ms: Date.now() - t0, worker: WORKER });
      };
      // s674 (22:15 AEDT): a background task is dropped by the runtime (EarlyDrop) while it waits on a slow model, so a caller that asks for stream: true
      // gets the answer as a stream: a space every 10 s keeps the request active (no 150 s idle time-out, no early drop), then the result as JSON
      if (streamed) {
        const enc = new TextEncoder();
        const stream = new ReadableStream({ async start(ctl) {
          const tick = setInterval(() => { try { ctl.enqueue(enc.encode(" ")) } catch { /* closed */ } }, 10000);  // fixed: keep-alive below the 150 s request idle time-out
          try { const r = await work(); ctl.enqueue(enc.encode(await r.text())) }
          catch (e) { ctl.enqueue(enc.encode(JSON.stringify({ ok: false, mode, run: w.run, error: (e instanceof Error ? e.message : String(e)).slice(0, 300), worker: WORKER }))) }
          finally { clearInterval(tick); try { ctl.close() } catch { /* closed */ } }
        } });
        return new Response(stream, { status: 200, headers: { "content-type": "application/json", "x-cf-stream": "1" } });
      }
      if (bg) {
        edge.waitUntil(work().catch((e: unknown) => console.error("aer_v3_eval background", e instanceof Error ? e.message : String(e))));
        return j({ ok: true, mode, run: w.run, version: ver.version, model, background: true, examples: Math.min(AER_V3_EVAL_TASK_MAX, Array.isArray(w?.examples) ? w.examples.length : 0), budget_ms: AER_V3_EVAL_BUDGET_MS, call_ms: AER_V3_EVAL_CALL_MS, worker: WORKER }, 202);
      }
      return await work();
    }
    if (mode === AER_V2_MODE) {
      const w: any = await rpc("svc_aer_v2_shadow_next", { p_limit: Math.max(1, Math.min(Number(body.limit) || 1, 40)) });  // fixed: the setting batch.aer_v2_shadow's upper bound
      const items: any[] = Array.isArray(w?.items) ? w.items : [];
      if (!items.length) return j({ ok: true, mode, items: 0, held: w?.held ?? null, worker: WORKER });
      const ver = w?.version || {}, system = String(ver.system_text || ""), model = String(ver.model || ""), version = String(ver.version || "");
      if (!system || !model || !version || (await aerV2Sha256(system)) !== String(ver.system_sha256 || "")) {
        return j({ ok: false, mode, error: "the trial prompt text does not match its recorded sha-256 (or has no pinned model)", version, worker: WORKER }, 409);
      }
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const refs = aerV2Refs(w?.countries, w?.qualifications), quals = (Array.isArray(w?.qualifications) ? w.qualifications : []).map((q: any) => ({ code: String(q.code), name: String(q.name) }));
      const pageChars = wsNum("reading.aer_v2_page_chars", 60000), maxTokens = wsNum("reading.aer_v2_max_tokens", 6000), quoteMax = Number(ver.quote_max_chars) || 300;  // fixed: the prompt's own quote limit when the version row has none
      // v0.88.0: a version with answer contract aer-v2-answer-v3 reads the whole page as numbered lean-md-v1 blocks and is checked by the v3 verifier
      const v3 = String(ver.answer_contract || "") === AER_V3_CONTRACT, gapMax = wsNum("reading.aer_v3_lead_in_max_blocks", 3);
      const longOn = wsNum("reading.aer_v2_long_page_sections_on", 0) === 1;
      const routing = ver.routing && typeof ver.routing === "object" ? ver.routing : null, params = ver.params && typeof ver.params === "object" ? ver.params : null;
      const ors = orStats(), tally: Record<string, number> = {}; let cost = 0, passed = 0, failed = 0;
      const late = () => Date.now() - t0 > BUDGET_MS - 25000;  // fixed: time left for the last call and its record
      await pool(items, Math.max(1, Math.min(wsNum("reading.aer_v2_concurrency", 4), 8)), async (it: any) => {  // fixed: the setting's upper bound (reading.aer_v2_concurrency)
        if (late()) { tally.time_budget = (tally.time_budget || 0) + 1; return }  // not recorded: picked again by a later run
        let out: { records: any[]; checks: any[]; seen: any[]; cost: number; error: string | null } = { records: [], checks: [], seen: [], cost: 0, error: null };
        try {
          // the text the current course entry reader gives the model (page data items, then the page without navigation, header and footer)
          const raw = await readEvidenceCopy(c, String(it.storage_path)), di = pageDataItems(raw);
          const md = await storedMarkdown(String(it.storage_path));  // v1.0.0: the stored markdown of the page when kept and switched on
          const blocks = v3 ? aerV3Blocks(md ? leanTextFromMarkdown(md) : leanText(raw), di) : null;
          const text = blocks ? blocks.text : (di ? `Page data fields:\n${di}\n\n` : "") + (md ? leanTextFromMarkdown(md).text : htmlToText(raw.replace(/<(nav|header|footer)\b[\s\S]*?<\/\1>/gi, " ")));
          // v1.0.6: a v3 read of a long page sends its entry requirement sections when the long-page switch is on; a v2 read never does
          const lp = blocks ? longPageWindow(blocks, pageChars, longOn) : { send: null, window: null };
          if (text.length > pageChars && !(blocks && lp.send)) out.error = `page_too_long: ${text.length} characters, more than reading.aer_v2_page_chars (${pageChars}); a cut page is never read`;
          else {
            // v0.89.0: a version that pins its providers (#1137 routing, allow_fallbacks off) is sent to one model only, never moved down the cascade with
            // another model's provider pins (the call is then exactly as before; a refusal is recorded as the read's error)
            const r = await cascadeFetch(ors.fetch, { models: routing ? null : ver.models, deadline: t0 + BUDGET_MS - 25000, service: "entry_requirements_v2_shadow" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
              body: JSON.stringify(blocks
                ? aerV3Request(model, system, aerV3User({ title: it.title, provider: it.provider, provider_country: it.provider_country, level: it.level, url: it.url }, quals, lp.send || blocks, blocks.blocks.length), maxTokens, routing, params)
                : aerV2Request(model, system, aerV2User({ title: it.title, provider: it.provider, provider_country: it.provider_country, level: it.level, url: it.url }, quals, text), maxTokens)),
              signal: AbortSignal.timeout(90000) });  // fixed: API time-out of one call
            const d = await r.json().catch((e) => ({ unreadable: e instanceof Error ? e.message : String(e) }));
            const ans = aerV2Answer(d, sentModel(d, model)); out.cost = ans.cost; (out as any).model = sentModel(d, model); if (lp.window) (out as any).window = lp.window;
            if (!r.ok) out.error = `HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`;
            else if (!ans.ok) out.error = ans.error;
            else { const v = blocks ? aerV3Verify(ans.a, blocks, refs, quoteMax, gapMax) : aerV2Verify(ans.a, text, refs, quoteMax); out = { ...out, records: v.records, checks: v.checks, seen: v.seen_not_mapped }; passed += v.passed; failed += v.failed }
          }
        } catch (e) { out.error = `read failed: ${(e instanceof Error ? e.message : String(e)).slice(0, 200)}` }
        cost += out.cost;
        try {
          await rpc("svc_aer_v2_shadow_record", { p_course_id: it.course_id, p_prompt_version: version, p_model: String((out as any).model || model), p_evidence_id: it.evidence_id ?? null, p_content_hash: it.content_hash ?? null,
            p_records: out.records, p_checks: out.checks, p_seen_not_mapped: out.seen, p_cost_usd: out.cost, p_error: out.error, p_worker: WORKER.slice(0, 40) });
          tally[out.error ? "error" : "read"] = (tally[out.error ? "error" : "read"] || 0) + 1;
        } catch { tally.record_failed = (tally.record_failed || 0) + 1 }
      });
      return j({ ok: true, mode, version, model, items: items.length, tally, records_passed: passed, records_failed: failed, cost_usd: cost, openrouter: ors.summary(), ms: Date.now() - t0, worker: WORKER });
    }
    // v0.88.0 (14 Nov 2026, CF-247 Lean AI Input Phase 1b step 1, Platform Admin 14 Nov 2026 11:37; admin LEAN-AI-INPUT-PHASE1B-SECTION-SELECTION-DESIGN.md
    // §4): the offline recall check of the section selector. The database hands over labelled cases (a stored page and a value a person or a
    // tested adapter took from it); each page is turned into the platform's one [B#] block form (aer-v2.ts aerV3Blocks over leanText, BLOCK_INPUT lean-blocks-v1, the same blocks the AER v2 reader sees), the field's sections are selected (lean-sections-v1)
    // and the case records whether the value is on the page at all, inside the first enrich.page_chars characters the current reader sends, in the
    // converted page and in the selected sections. Stored copies only: no AI call, no scraper credit, no live fetch; nothing is admitted or changed.
    // v0.95.0 (CF-247 Lean AI Input Phase 1b-3, Platform Admin 14 Nov 2026 17:20; admin docs/platform/LEAN-AI-INPUT-PHASE1B-3-QUALIFICATION-PLAN-FEES-INTAKES.md):
    // the qualification of the section selector's input for fees (fee_reader) and intakes (course_other_fields). Each labelled stored page
    // handed out by public.svc_lean_qualify_next_v1 is read twice on the service's pinned route: with today's input (baseline) and with the
    // selected [B#] blocks (candidate, lean-qualify.ts). Both answers are judged against the label and recorded with
    // public.svc_lean_qualify_record_v1; nothing is admitted, published or proposed. The database stops handing out cases at the run's
    // ceiling (reading.lean_qualify_ceiling_usd) and when a route is held (credit floor). A negative whose whole page shows a signal for
    // the field is recorded as not a negative, without a call.
    if (mode === "lean_qualify") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const items: any[] = await rpc("svc_lean_qualify_next_v1", { p_limit: Math.max(1, Math.min(Number(body.limit) || 1, 20)) });  // fixed: the setting batch.lean_qualify's upper bound
      if (!Array.isArray(items) || !items.length) return j({ ok: true, mode, items: 0, worker: WORKER });
      const ors = orStats(), rows: any[] = [], tally: Record<string, number> = {}; let cost = 0;
      const pageChars = wsNum("enrich.page_chars", 24000), feeTokens = answerLimit(ws, "fee_page"), fieldTokens = answerLimit(ws, "course_fields");
      await pool(items, 3, async (it) => {  // fixed: reads at once inside one worker call
        const row: any = { case_id: it.case_id, qualify: LEAN_QUALIFY, selector: LEAN_SECTIONS, converter: BLOCK_INPUT, worker: WORKER, arms: {} };
        try {
          if (Date.now() - t0 > BUDGET_MS - 40000) { row.error = "time budget"; return }
          const raw = await readEvidenceCopy(c, String(it.storage_path)), di = pageDataItems(raw), f = String(it.field);
          // s1125 (Admin #1063): course entry requirements on one named candidate model, the production prompt course-entry-v1 and the production
          // slicing; baseline today's whole text, candidate the text entryRead now sends (entryInputOf). The rows are judged against the label rows
          // on the whole stored page (lean-qualify.ts entryJudge). Nothing is admitted, proposed or sent to Layer 4.
          if (f === "entry_requirements") {
            const whole = (di ? `Page data fields:\n${di}\n\n` : "") + htmlToText(raw.replace(/<(nav|header|footer)\b[\s\S]*?<\/\1>/gi, " "));
            const ein = entryInputOf(raw, di, whole), goldRows = Array.isArray(it.gold) ? it.gold : [];
            const ov = Number(ws["enrich.course_entry_slice_overlap_chars"]), maxTok = wsNum("enrich.course_entry_max_tokens", 8000);
            const qo = { quoteChars: Math.min(300, wsNum("enrich.course_entry_quote_chars", 300)), fragments: Number(ws["reading.course_quote_fragments_on"]) >= 1, minFragment: wsNum("reading.course_entry_fragment_min_chars", 6), nonRequirement: entryNonRequirementPatterns(ws["entry.nonrequirement_patterns"]) };  // fixed: the quote column's length, as entryRead
            Object.assign(row, { qualify: ENTRY_QUALIFY, input: ein.input, base_chars: whole.length, cand_chars: ein.text.length, model_code: it.model_code ?? null, gold_source: it.gold_source ?? null });
            const readArm = async (arm: string, text: string) => {
              const a: any = { prompt: COURSE_ENTRY_PROMPT_VERSION, chars: text.length };
              const plan = courseEntryPlan(text, { pageChars: Number(it.page_chars) || 100000, sliceChars: wsNum("enrich.course_entry_slice_chars", 12000), maxSlices: wsNum("enrich.course_entry_max_slices", 10),
                overlapChars: Number.isFinite(ov) && ov >= 0 ? ov : 600 });
              if (!plan.ok) { Object.assign(a, { held: plan.reason, complete: false, schema_ok: false, found: false, values: 0, cost: 0 }); return a }
              const n = plan.slices.length, outcomes: (CourseSliceOutcome | undefined)[] = new Array(n), seen = new Set<string>(); let tin = 0, tout = 0;
              await pool(plan.slices, 4, async (s) => {  // fixed: entryRead's slice concurrency ceiling
                try {
                  const r = await cascadeFetch(ors.fetch, { models: it.models, deadline: t0 + BUDGET_MS - 25000, service: "course_entry_requirements", source: "lean_qualify", source_id: `${it.case_id}:${arm}:${s.index}` },
                    "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
                    body: JSON.stringify(courseEntryRequest(it.model, courseEntryUser(String(it.provider || ""), String(it.title || ""), s, n, plan.page_chars), maxTok)), signal: AbortSignal.timeout(90000) });  // fixed: API time-out of one call
                  const d = await r.json().catch(() => ({})), c1 = Number(d?.usage?.cost || 0);
                  cost += c1; tin += Number(d?.usage?.prompt_tokens) || 0; tout += Number(d?.usage?.completion_tokens) || 0; if (d?.model) seen.add(String(d.model));
                  if (!r.ok) { outcomes[s.index] = { index: s.index, ok: false, error: `HTTP ${r.status}`, cost: c1 }; return }
                  if (d?.model && !String(d.model).startsWith(sentModel(d, it.model))) { outcomes[s.index] = { index: s.index, ok: false, error: `returned model ${d.model}`, cost: c1 }; return }  // pinned
                  const ans = courseEntryAnswer(d, s.index, n);
                  outcomes[s.index] = ans.ok ? { index: s.index, ok: true, ...courseEntrySliceRows(ans.a, s.text, qo), cost: c1 } : { index: s.index, ok: false, error: ans.error, cost: c1 };
                } catch (e) { outcomes[s.index] = { index: s.index, ok: false, error: (e instanceof Error ? e.message : String(e)).slice(0, 200), cost: Number((e as any)?.cost || 0) } }
              });
              const m = courseEntryMerge(plan.slices, outcomes, plan.page_chars), jd = entryJudge(m.rows, goldRows, whole);
              Object.assign(a, { slices: n, complete: m.complete, schema_ok: m.complete, error: m.complete ? null : m.reason, cost: m.cost, input_tokens: tin, output_tokens: tout, model: [...seen].join("+"),
                values: m.rows.length, dropped: m.dropped.length, found: m.complete && jd.gold_on_page > 0 && jd.found === jd.gold_on_page, judge: jd,
                rows: m.rows.slice(0, 40).map((x: any) => ({ kind: x.kind, audience: x.audience, min_entry_score: x.min_entry_score ?? null, quote: String(x.quote || "").slice(0, 160) })) });  // fixed: the rows kept on the result
              return a;
            };
            row.arms.baseline = await readArm("baseline", whole);
            row.arms.candidate = ein.input.sent === "whole" ? { ...row.arms.baseline, same_as_baseline: true, cost: 0 } : await readArm("candidate", ein.text);
            if ((!row.arms.baseline.complete || !row.arms.candidate.complete) && Date.now() - t0 > BUDGET_MS - 30000) row.error = "time budget";  // the call ran out, not the model: read again
            tally[`entry:${it.model_code || it.model}`] = (tally[`entry:${it.model_code || it.model}`] || 0) + 1;
            return;
          }
          const gold: string[] = Array.isArray(it.gold) ? it.gold.map(String) : [];
          const ab = aerV3Blocks(leanText(raw), di), sel = selectSections(ab, f, SEC_OPT);
          const candText = sel.no_selection ? ab.text : sel.text, candPlain = sel.no_selection ? blockPlain(ab) : sel.plain;
          const baseText = f === "fees" ? noNul(htmlToText(raw)).slice(0, Number(it.page_chars || 40000)) : ((di ? `Page data fields:\n${di}\n\n` : "") + mainText(raw)).slice(0, pageChars);
          Object.assign(row, { base_chars: baseText.length, cand_chars: candText.length, cand_blocks: sel.blocks, no_selection: sel.no_selection });
          // an intakes negative (the reader said the page does not state it) is kept only when the whole page shows no start-date signal at all;
          // otherwise it is recorded as not a clean negative, without a call. A fee negative is read as it is (a page with no amount costs nothing).
          if (it.kind === "negative" && f === "intakes" && leanPreflight("intakes", candPlain + "\n" + baseText) !== "no_signal") { row.not_negative = true; tally.not_negative = (tally.not_negative || 0) + 1; return }
          for (const arm of ["baseline", "candidate"] as const) {
            const cand = arm === "candidate", text = cand ? candText : baseText, check = cand ? candText : baseText, a: any = { prompt: f === "fees" ? (cand ? FEE_CANDIDATE_PROMPT : "fee-reader") : (cand ? INTAKE_CANDIDATE_PROMPT : INTAKE_BASELINE_PROMPT), chars: text.length };
            row.arms[arm] = a;
            if (f === "fees" && !hasFeeAmount(cand ? candPlain : text)) { Object.assign(a, { skipped: "no_amount", found: false, values: 0, cost: 0 }); continue }
            const req = f === "fees"
              ? feeRequest(it.model, { provider: it.provider || "", country: it.country, url: it.url || "", profile: it.profile, findings: [], courses: it.courses || [], course_page: true } as any, text, cand, feeTokens)
              : intakeRequest(it.model, it.provider || "", it.title || "", text, cand, fieldTokens);
            const r = await cascadeFetch(ors.fetch, { models: it.models, deadline: t0 + BUDGET_MS - 25000, service: f === "fees" ? "fee_reader" : "course_other_fields", source: "lean_qualify", source_id: `${it.case_id}:${arm}` },
              "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(req), signal: AbortSignal.timeout(90000) });  // fixed: API time-out of one call
            const d = await r.json().catch(() => ({}));
            const ans = readAnswer(d, f === "fees" ? "fee_page" : "course_fields", f === "fees" ? feeTokens : fieldTokens);
            const out: any = ans.ok ? ans.a : null;
            cost += ans.cost; a.cost = ans.cost; a.model = String(d?.model || ""); a.input_tokens = Number(d?.usage?.prompt_tokens) || null; a.output_tokens = Number(d?.usage?.completion_tokens) || null;
            a.schema_ok = r.ok && ans.ok && (!d?.model || String(d.model).startsWith(sentModel(d, it.model)));
            if (!a.schema_ok) { a.error = (!r.ok ? `HTTP ${r.status}` : ans.ok ? `returned model ${d?.model}` : ans.error).slice(0, 200); a.found = false; continue }
            if (f === "fees") {
              const parsed = feeAiParsed(out, check, new Set((it.courses || []).map((x: any) => String(x.id))));
              Object.assign(a, { values: parsed.rows.length, quotes_missing: parsed.quotes_missing, quote_ok: parsed.quotes_missing === 0, found: feeFound(parsed.rows, gold),
                amounts: parsed.rows.slice(0, 12).map((x: any) => [x.amount_min, x.amount_max, x.unit || null]) });
            } else {
              const v = out?.intakes || {}, val = v.value == null ? null : String(v.value).trim().slice(0, 200), q = String(v.quote || "");
              Object.assign(a, { value: val, quote: q.slice(0, 300), values: val ? 1 : 0, quote_ok: val ? quoteHeld(check, q) : true, found: intakeFound(val, gold) });
            }
          }
          tally[it.kind + ":" + f] = (tally[it.kind + ":" + f] || 0) + 1;
        } catch (e) { row.error = (e instanceof Error ? e.message : String(e)).slice(0, 200); tally.error = (tally.error || 0) + 1 }
        finally { rows.push(row) }
      });
      const rec = await rpc("svc_lean_qualify_record_v1", { p_rows: noNul(rows) });
      return j({ ok: true, mode, items: items.length, tally, recorded: rec, cost_usd: cost, openrouter: ors.summary(), ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    if (mode === "lean_sections_eval") {
      const items: any[] = await rpc("svc_lean_sections_eval_next_v1", { p_limit: Math.max(1, Math.min(Number(body.limit) || 1, 200)) });  // fixed: the setting batch.lean_sections_eval's upper bound
      if (!Array.isArray(items) || !items.length) return j({ ok: true, mode, items: 0, worker: WORKER });
      const cut = Number(ws?.["enrich.page_chars"] ?? 24000) || 24000;
      const rows: any[] = [], tally: Record<string, number> = {};
      await pool(items, 4, async (it) => {  // fixed: stored-copy reads at once (storage only)
        const row: any = { case_id: it.case_id, selector: LEAN_SECTIONS, converter: BLOCK_INPUT, worker: WORKER };
        try {
          if (Date.now() - t0 > BUDGET_MS - 15000) { row.error = "time budget"; return }
          const raw = await readEvidenceCopy(c, String(it.storage_path));
          const gold: string[] = Array.isArray(it.gold) ? it.gold.map(String) : [], f = String(it.field);
          const di = pageDataItems(raw), stripped = raw.replace(/<(nav|header|footer)\b[\s\S]*?<\/\1>/gi, " ");
          // the text the current reader of this field is given, before its cut
          const current = f === "entry_requirements" ? (di ? `Page data fields:\n${di}\n\n` : "") + htmlToText(stripped)
            : f === "description" || f === "deadline" ? courseTextPage(raw, Number.MAX_SAFE_INTEGER)
            : (di ? `Page data fields:\n${di}\n\n` : "") + mainText(raw);
          const ab = aerV3Blocks(leanText(raw), di), whole = blockPlain(ab), sel = selectSections(ab, f, SEC_OPT);
          // v0.92.0: a page with nothing selected is sent whole (design §3, "a page with no selection is sent in full"), so it is checked whole
          const selText = sel.no_selection ? whole : sel.plain;  // v0.91.0: matched on the blocks' words without their [B#] labels (a quote may run across adjacent blocks); page data lines always travel (design §3.5)
          Object.assign(row, { page_chars: current.length, cut_chars: cut, lean_chars: whole.length, lean_blocks: ab.blocks.length,
            gold_in_page: holds(current, gold) || holds(whole, gold) || holds(raw, gold), gold_in_current: holds(current, gold),
            gold_in_first_cut: holds(current.slice(0, cut), gold), gold_in_lean: holds(whole, gold), gold_in_selection: holds(selText, gold),
            no_selection: sel.no_selection, selected_blocks: sel.blocks, selected_chars: sel.chars, block_ids: sel.block_ids.slice(0, 400) });
          // s1152: where a line on the page but outside the selection sits (lean-miss.ts; diagnostic only)
          if (row.gold_in_page && !row.gold_in_selection) row.miss_detail = missDetail(raw, ab.blocks, whole, sel.block_ids, gold, f);
          tally[row.gold_in_selection ? "held" : row.gold_in_page ? "missed" : "not_on_page"] = (tally[row.gold_in_selection ? "held" : row.gold_in_page ? "missed" : "not_on_page"] || 0) + 1;
        } catch (e) { row.error = (e instanceof Error ? e.message : String(e)).slice(0, 200); tally.error = (tally.error || 0) + 1 }
        finally { rows.push(row) }
      });
      const rec = await rpc("svc_lean_sections_eval_record_v1", { p_rows: noNul(rows) });
      return j({ ok: true, mode, items: items.length, tally, recorded: rec, selector: LEAN_SECTIONS, converter: BLOCK_INPUT, ai_calls: 0, ms: Date.now() - t0, worker: WORKER });
    }
    if (mode === "central_ai") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const items: any[] = await rpc("svc_central_ai_next", { p_limit: Math.min(Number(body.limit || 6), 10) });
      const centralTokens = answerLimit(ws, "central_page");
      const tally: Record<string, number> = {}; let cost = 0;
      await pool(items, 3, async (it) => {
        let usedModel = String(it.model || ""); const rec = async (x: Record<string, unknown>) => { if (isKeyLimit(x.p_error)) return keyRelease("central_ai_queue", [{ id: it.queue_id, cost: x.p_cost }]);  // v1.0.3: back to the queue
          const res = await rpc("svc_central_ai_record", { p_queue_id: it.queue_id, p_parsed: null, p_cost: 0, p_error: null, ...noNul(x) }); /* v1.0.72 (s1405): jsonb refuses U+0000; null characters are removed before the record */ if (usedModel !== String(it.model || "")) await rpc("svc_ai_model_answered_v1", { p_source: "central_ai_queue", p_source_id: String(it.queue_id), p_model: usedModel }).catch(() => null); return res };
        if (Date.now() - t0 > BUDGET_MS - 25000) { await rec({ p_error: "time budget" }); return }
        try {
          const md = await storedHtml(it.storage_path);
          // v0.59.7 (CF-247 decision 5 Nov 2026, calendar-v2): an academic calendar is read whole in slices, with dated starts, deadlines, meaning,
          // scope and the reader's notes; every value proven on the page (calendar.ts). English policy pages are read as before.
          if (it.kind === "intake_calendar") {
            const calTokens = wsNum("reading.calendar_answer_tokens", centralTokens);
            const { slices, cut } = calendarSlices(md, wsNum("reading.calendar_slice_chars", 24000), wsNum("reading.calendar_max_slices", 4));
            const answers: any[] = []; let c2 = 0;
            for (let k = 0; k < slices.length; k++) {
              const r = await cascadeFetch(fetch, { models: (it as any).models, deadline: t0 + BUDGET_MS - 25000, service: it.kind === "intake_calendar" ? "calendar_reading" : "central_english_policy", source: "central_ai_queue", source_id: it.queue_id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
                body: JSON.stringify(calendarAiRequest(it.model, { provider: it.provider || "", url: it.url, text: slices[k], notes: it.notes || null, slice: slices.length > 1 ? `${k + 1} of ${slices.length}` : undefined }, calTokens)), signal: AbortSignal.timeout(60000) });
              const d = await r.json().catch(() => ({}));
              const ans = readAnswer(d, "central_page", calTokens, `slice ${k + 1} of ${slices.length}`); c2 += ans.cost; cost += ans.cost;
              if (!r.ok) throw readError(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`, c2);
              if (d?.model && !String(d.model).startsWith(sentModel(d, it.model))) throw readError(`returned model ${d.model}, not ${it.model}`, c2);
              usedModel = sentModel(d, it.model);
              if (!ans.ok) throw readError(ans.error, c2);
              answers.push(ans.a);
            }
            const parsed = calendarAiParsed(answers, md, `ai:${it.model_code}:${CALENDAR_READER}`, cut, String(it.url || ""));  // v2.2: the address may give the edition year (Decision 270)
            const res = await rec({ p_parsed: parsed, p_cost: c2 });
            tally[String(res?.status || "recorded")] = (tally[String(res?.status || "recorded")] || 0) + 1;
            return;
          }
          const text = md.slice(0, 24000);
          const r = await cascadeFetch(fetch, { models: (it as any).models, deadline: t0 + BUDGET_MS - 25000, service: it.kind === "intake_calendar" ? "calendar_reading" : "central_english_policy", source: "central_ai_queue", source_id: it.queue_id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify(centralAiRequest(it.model, it.kind, { provider: it.provider || "", url: it.url, text }, centralTokens)), signal: AbortSignal.timeout(60000) });
          const d = await r.json().catch(() => ({})); usedModel = sentModel(d, it.model);
          // v0.54.0 (W32): a cut answer is named and never parsed; the call's cost is kept on the error
          const ans = readAnswer(d, "central_page", centralTokens), c1 = ans.cost; cost += c1;
          if (!r.ok) throw readError(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`, c1);
          if (d?.model && !String(d.model).startsWith(sentModel(d, it.model))) throw readError(`returned model ${d.model}, not ${it.model}`, c1);
          if (!ans.ok) throw readError(ans.error, c1);
          const parsed = centralAiParsed(it.kind, ans.a, text, `ai:${it.model_code}`);
          const res = await rec({ p_parsed: parsed, p_cost: c1 });
          tally[String(res?.status || "recorded")] = (tally[String(res?.status || "recorded")] || 0) + 1;
        } catch (e) { await rec({ p_error: (e instanceof Error ? e.message : String(e)).slice(0, 400), p_cost: errorCost(e) }); tally.error = (tally.error || 0) + 1 }  // v0.54.0 (W32): cost recorded on a failed read
      });
      return j({ ok: true, mode, items: items.length, tally, cost_usd: cost, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // v0.59.7 (CF-247 decision 5 Nov 2026 §2, §7, job calendar-reread): stored academic calendar documents read again by the current reader,
    // with no paid page read. The dated parser first (its reading recorded as its own proposal for the existing approval); the existing central-page
    // AI queue only when the parser gives no current or future dated teaching start or the address is not a trusted main teaching calendar.
    if (mode === "calendar_reread") {
      // v0.59.8: documents read by an earlier calendar reader are read again; only those still needed (svc_calendar_reread_next_v2)
      const docs: { id: string; provider_id: string; url: string; storage_path: string; trusted_address: boolean }[] = await rpc("svc_calendar_reread_next_v2", { p_limit: Math.min(Number(body.limit || 20), 100) /* fixed: guards a malformed call only; the run size is setting batch.calendar_reread (maximum 100) */, p_reader: CALENDAR_READER });
      const tally: Record<string, number> = {};
      await pool(docs, 4, async (d) => {
        try {
          if (Date.now() - t0 > BUDGET_MS) throw Error("time budget");
          const md = await storedHtml(d.storage_path);
          const parsed = { ...calendarStarts(md), parser: CALENDAR_PARSER_DATES };
          const safe = calendarSafe(parsed, d.trusted_address);
          const r = await rpc("svc_calendar_reread_record_v2", { p_id: d.id, p_parsed: parsed, p_send_to_ai: !safe.safe, p_reason: safe.reason, p_error: null, p_reader: CALENDAR_READER });
          const k = safe.safe ? "dated_by_parser" : r?.sent_to_ai ? "sent_to_ai" : "no_dates"; tally[k] = (tally[k] || 0) + 1;
        } catch (e) {
          await rpc("svc_calendar_reread_record_v2", { p_id: d.id, p_parsed: null, p_send_to_ai: false, p_reason: null, p_error: (e instanceof Error ? e.message : String(e)).slice(0, 400), p_reader: CALENDAR_READER }).catch(() => null);
          tally.failed = (tally.failed || 0) + 1;
        }
      });
      // v0.59.8 (mandate 5 Nov 2026 12:44 R2): stale editions of needed calendars are handed to the existing provider-facts reads, within the
      // database's credit budget (svc_calendar_refresh_v1 decides and records; this mode itself fetches nothing)
      const refresh = await rpc("svc_calendar_refresh_v1", { p_reader: CALENDAR_READER }).catch((e) => ({ error: (e instanceof Error ? e.message : String(e)).slice(0, 200) }));
      return j({ ok: true, mode, reader: CALENDAR_READER, documents: docs.length, tally, refresh, paid_reads: 0, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // v0.47.0 (CF-247 Track C, entry requirements step A): the entry matrix reader. Phase 1 reads entry pages not held yet (stored copies
    // are taken by the database first): direct, robots.txt respected (a disallowed page is never fetched another way); Firecrawl only when
    // the site refuses a direct read. Phase 2 reads each new stored page version with the pinned model, in slices for large tables, and
    // records the rows; the database proposes them and sends the run to Layer 4. Nothing runs while entry.matrix_enabled is 0.
    // v0.48.5 (27 Oct 2026, Platform Admin 05:46: D5 and D4 tests "must use the stored source pages"): mode entry_inspect returns, for at
    // most 12 entry-matrix sources, the stored copy's h1, title and raw table markup with its content hash. Read only: no AI call, no web
    // fetch, no write. Size-capped per page (entry.inspect_chars is not a setting: this is a diagnostic cap, fixed below).
    // v1.0.27 (19 Nov 2026, CF-247 S747, session S2-BOOST-AER, Platform Admin 10:48 AEDT): the AER v2 matrix reader on the row chunker, smoke test only.
    // One table of one stored entry-matrix page (svc_entry_matrix_inspect_paths, the stored copy only: no Firecrawl, no live fetch) is chunked by
    // entry-chunks.ts and sent rows_per_call rows a call with the prompt version the caller read from pipeline.ai_instruction_versions (its text must
    // match the version's recorded sha-256, answer contract aer-matrix-chunk-answer-v1, one pinned model with its provider pins). Each answer is checked
    // deterministically (aer-chunk-smoke.ts: row completeness, quote fidelity, minimum in quote). Spend stops at the caller's max_usd. Nothing is admitted,
    // proposed or recorded here: the figures are returned for the caller to record as evidence.
    if (mode === AER_CHUNK_MODE) {
      const ver = body?.version || {}, spec = ver.spec || {}, system = String(ver.body || ""), model = String(ver.model_identifier || "");
      // v1.0.30 (S751): contract v1 (one record per row) or v2 (one record per row and study level); the verifier follows the version's contract
      const contract = String(spec.answer_contract || ""), verify = aerChunkVerifier(contract);
      if (!system || !model || !(AER_CHUNK_CONTRACTS as readonly string[]).includes(contract) || String(spec.input_format || "") !== AER_CHUNK_INPUT || (await aerV2Sha256(system)) !== String(spec.system_sha256 || "")) {
        return j({ ok: false, mode, error: "the version is not an aer-matrix-chunk-answer-v1 or -v2 prompt whose text matches its recorded sha-256 (or has no pinned model)", worker: WORKER }, 409);
      }
      const [r0] = ((await rpc("svc_entry_matrix_inspect_paths", { p_source_ids: [String(body.source_id || "")] })) || []) as any[];
      if (!r0?.storage_path) return j({ ok: false, mode, error: "no stored copy for the source", source_id: body.source_id ?? null, worker: WORKER }, 404);
      const html = await readEvidenceCopy(c, String(r0.storage_path));
      const quals = await rpc("svc_aer_qualifications_v1", {}).catch(() => null);
      const copt = quals?.on && Array.isArray(quals.qualifications) ? { qualifications: quals.qualifications } : {};
      // v1.0.28 (S747 run 1, 19 Nov 2026 11:48): the caller chose the table on the exported copy (title, h1 and the page's tables, as entry_inspect
      // exports it), where table numbers differ from the whole page's. The table is found by its rows (count and first row): on the whole page first,
      // then on the exported form the regression suite (s745) certifies; the input used is returned. No match, nothing is sent.
      const tablesOf = (h: string) => { const m = new Map<number, any[]>(); for (const x of entryChunks(h, htmlToText, copt).chunks) if (x.kind === "table_row" && x.table !== null) { if (!m.has(x.table)) m.set(x.table, []); m.get(x.table)!.push(x) } return m };
      const fits = (v: any[]) => v.length === Number(body.expect_rows) && v[0]?.quote === String(body.expect_first ?? "");
      const pick = (h: string) => { const m = tablesOf(h), own = m.get(Number(body.table)); if (own && fits(own)) return { table: Number(body.table), rows: own, m }; for (const [k, v] of m) if (fits(v)) return { table: k, rows: v, m }; return { table: null as number | null, rows: [] as any[], m } };
      const tag = (re: RegExp) => (html.match(re) || [])[0] || "";
      let input = "full_page", hit = pick(html);
      if (!hit.rows.length) { input = "tables_only"; hit = pick([tag(/<title[^>]*>[\s\S]*?<\/title>/i), tag(/<h1[^>]*>[\s\S]*?<\/h1>/i), ...(html.match(/<table\b[\s\S]*?<\/table>/gi) || [])].join("\n")) }
      if (!hit.rows.length) {
        return j({ ok: false, mode, error: "the table is not the one the caller chose (no table of the page has its rows)", expect_rows: body.expect_rows ?? null,
          tables: [...hit.m].slice(0, 12).map(([k, v]) => ({ table: k, rows: v.length, first: String(v[0]?.quote || "").slice(0, 100) })), worker: WORKER }, 409);
      }
      const table = hit.table as number, rows = hit.rows;
      // v1.0.29 (S750): inspect only returns the matched table's row chunks as the reader would send them, with no model call and no spend
      if (body.inspect_only === true) return j({ ok: true, mode, inspect_only: true, source_id: body.source_id, table, input, rows: rows.length,
        chunks: rows.map((x: any) => ({ n: x.n, label: x.label, quote: x.quote, header: x.header, context: x.context })), worker: WORKER });
      const maxUsd = Math.min(Number(body.max_usd) || 0, 0.10);  // fixed: the Platform Admin's smoke-test ceiling of 19 Nov 2026 10:48 (US$0.10); the caller's own cap is lower or equal
      let spent = Number(body.spent_usd) || 0;
      if (!(maxUsd > 0) || spent >= maxUsd) return j({ ok: false, mode, error: `spend cap reached (${spent} of ${maxUsd})`, worker: WORKER }, 402);
      const per = Math.max(1, Math.min(Number(body.rows_per_call) || Number(spec.rows_per_call) || 25, 40));  // fixed: the rows one call may carry (the version's rows_per_call)
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const routing = spec.routing && typeof spec.routing === "object" ? spec.routing : null, params = spec.params && typeof spec.params === "object" ? spec.params : null;
      const maxTokens = wsNum("reading.aer_v2_max_tokens", 6000), ors = orStats(), groups = entryChunkGroups(rows, per), out: any[] = [];
      await pool(groups, 3, async (g) => {  // fixed: calls at once inside one worker call (a table has at most a few groups)
        const res: any = { first_row: g[0].n, rows: g.length, cost_usd: 0, error: null, verified: null };
        if (spent >= maxUsd) { res.error = "spend_cap"; out.push(res); return }
        if (Date.now() - t0 > BUDGET_MS - 25000) { res.error = "time_budget"; out.push(res); return }  // fixed: time left for the last call
        const tc = Date.now();
        try {
          const r = await cascadeFetch(ors.fetch, { models: null, deadline: t0 + BUDGET_MS - 10000, service: "entry_requirements_v2_shadow", source: "aer_chunk_smoke", source_id: `${body.source_id}:${table}:${g[0].n}` },
            "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify(aerChunkRequest(model, system, entryChunkUser(String(body.provider || ""), String(r0.url || ""), g), maxTokens, routing, params, contract)),
            signal: AbortSignal.timeout(Math.max(5000, Math.min(90000, t0 + BUDGET_MS - 10000 - Date.now()))) });  // fixed: API time-out of one call
          const d: any = await r.json().catch((e) => ({ unreadable: e instanceof Error ? e.message : String(e) }));
          res.call_ms = Date.now() - tc;  // v1.0.29 (S750): the call's own duration, against the 90 s API time-out
          const a = aerV2Answer(d, sentModel(d, model));
          res.cost_usd = a.cost; spent += a.cost; res.model = sentModel(d, model);
          res.tokens_in = Number(d?.usage?.prompt_tokens) || null; res.tokens_out = Number(d?.usage?.completion_tokens) || null;
          if (d?.unreadable !== undefined) res.error = `timeout: ${String(d.unreadable).slice(0, 120)}`;
          else if (!r.ok) res.error = `HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`;
          else if (!a.ok) res.error = a.error;
          else {
            res.verified = verify(a.a, g);
            // v1.0.29 (S750): for each row that failed a check, the row as sent and the model's own answer for it (diagnosis only; nothing is kept)
            const ans: any[] = Array.isArray(a.a?.rows) ? a.a.rows : [];
            res.misses = res.verified.checks.filter((k: any) => !k.answered || k.quote_in_row === false || k.minimum_in_quote === false).slice(0, 12)
              .map((k: any) => ({ r: k.r, row: g.find((x) => x.n === k.r)?.quote ?? null, header: g[0].header, answers: ans.filter((x: any) => Number(x?.r) === k.r).slice(0, 2) }));
          }
        } catch (e) { res.error = `call failed: ${(e instanceof Error ? e.message : String(e)).slice(0, 200)}`; res.call_ms = Date.now() - tc }
        out.push(res);
      });
      out.sort((x, y) => x.first_row - y.first_row);
      // a group that got no checkable answer counts its rows as unanswered (row completeness is over every row sent)
      const vs = out.map((x) => x.verified || { rows: x.rows, answered: 0, missing: [], doubled: [], invented: [], quotes: 0, quotes_in_row: 0, minimums: 0, minimums_in_quote: 0, checks: [] });
      return j({ ok: true, mode, source_id: body.source_id, table, chosen_table: Number(body.table), input, version: ver.version ?? null, contract, model, rows: rows.length, groups: out, totals: aerChunkTotals(vs),
        cost_usd: out.reduce((t, x) => t + (Number(x.cost_usd) || 0), 0), spent_usd: spent, max_usd: maxUsd, openrouter: ors.summary(), ms: Date.now() - t0, worker: WORKER });
    }
    // v1.0.32 (s815): read-only. The caller (workflow aer-det-read.yml) sends stored course pages (course_id, evidence_id, storage_path); each is read from storage, turned to text and read by aer-det-reader.ts. Nothing is written here.
    if (mode === "aer_det_read") {
      // S3-AER: opt-in v1.5 for explicitly scoped manual NZ/CA providers only.
      if (body.scoped_extractor != null && body.scoped_extractor !== AER_DET_VERSION && body.scoped_extractor !== AER_DET_SCOPED_VERSION) return j({ ok: false, mode, error: "unqualified_academic_extractor" });
      const scopedAER = body.scoped_extractor === AER_DET_SCOPED_VERSION;
      const items: { course_id: string; evidence_id: string; storage_path: string }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 40);  // fixed: bound on one call (CPU and response size)
      const out: unknown[] = [];
      await pool(items, 4, async (it) => {
        try {
          if (Date.now() - t0 > BUDGET_MS) { out.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: "call_time_used" }); return }
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer());
          const raw = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const text = /<\w+[\s>]/.test(raw.slice(0, 2000)) ? htmlToText(raw) : raw;
          const rd = detRead(text, { scoped: scopedAER }); out.push({ course_id: it.course_id, evidence_id: it.evidence_id, chars: text.length, sha256: await sha256(new TextEncoder().encode(text)), readings: rd, uncovered: detUncovered(text, rd) });
        } catch (e) { out.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
      });
      return j({ ok: true, mode, extractor: scopedAER ? AER_DET_SCOPED_VERSION : AER_DET_VERSION, pages: out, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    // v7.2 PR-A A1 (Platform Admin 9 Dec 2026 17:45): read-only. The caller (security.aer_section_sweep_v1, rollup target aer-section-read) sends stored
    // course pages (course_id, evidence_id, storage_path) with the university's reader rule entry.heading_sections (mapping) and its md5. Each page is
    // read from storage, prepared exactly as page-text-v1 prepares it (page-text.ts readPageText) and read by the AER v2 heading_section layout
    // (aer-table-map.ts aerHeadingSectionRead). A row whose quote is not on the prepared text is dropped by name. No model, no fetch, no write.
    if (mode === "aer_section_read") {
      const items: { course_id: string; evidence_id: string; storage_path: string; mapping: unknown; rule_md5: string; provider_id?: string }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 40);  // fixed: bound on one call (CPU and response size)
      const out: unknown[] = [];
      const flat = (x: string) => String(x || "").replace(/\s+/g, " ").trim();
      await byEntryRules(items, (x) => x.provider_id, (group) => pool(group, 4, async (it) => {  // v7.2 close item 5: each university's entry rules
        const base = { course_id: it.course_id, evidence_id: it.evidence_id, rule_md5: it.rule_md5 };
        try {
          if (Date.now() - t0 > BUDGET_MS) { out.push({ ...base, error: "call_time_used" }); return }
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer());
          const raw = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          if (raw.startsWith("%PDF")) { out.push({ ...base, error: "pdf_copy_not_read_here" }); return }  // a stored PDF is read by the container's routes, never here
          const text = readPageText(raw, null).text, page = flat(text);
          const r = aerHeadingSectionRead(text, it.mapping as AerTableMapping);
          const rows = r.answer.rows.filter((x: any) => page.includes(flat(x.quote)));
          const dropped = [...r.dropped, ...r.answer.rows.filter((x: any) => !page.includes(flat(x.quote))).map((x: any) => ({ reason: "quote_not_on_page", country: "", quote: String(x.quote).slice(0, 300) }))];
          out.push({ ...base, chars: text.length, sha256: await sha256(new TextEncoder().encode(text)), rows, dropped: dropped.slice(0, 200), stats: r.stats, reason: r.reason });  // fixed: response size bound
        } catch (e) { out.push({ ...base, error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
      }));
      return j({ ok: true, mode, reader: AER_SECTION_READER, pages: out, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    // s861 (session S1-Structure-Outcomes, 20 Nov 2026): read-only. The caller (job struct-det-sweep, security.struct_det_sweep_v1) sends stored course pages
    // (course_id, evidence_id, storage_path); each is read from storage and read by struct-det-reader.ts (duration, study load, delivery mode; no model, no fetch). Nothing is written here.
    if (mode === "struct_det_read") {
      const items: { course_id: string; evidence_id: string; storage_path: string }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 40);  // fixed: bound on one call (CPU and response size)
      const out: unknown[] = [];
      await pool(items, 4, async (it) => {
        try {
          if (Date.now() - t0 > BUDGET_MS) { out.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: "call_time_used" }); return }
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer());
          const raw = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const text = structLines(raw).join("\n");
          out.push({ course_id: it.course_id, evidence_id: it.evidence_id, chars: text.length, sha256: await sha256(new TextEncoder().encode(text)), readings: structRead(raw) });
        } catch (e) { out.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
      });
      return j({ ok: true, mode, extractor: STRUCT_DET_VERSION, pages: out, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    if (mode === "entry_inspect") {
      const ids = (Array.isArray(body.source_ids) ? body.source_ids : []).slice(0, 12);  // fixed: diagnostic batch cap
      const rows: { source_id: string; url: string; storage_path: string | null; mime: string | null; content_hash: string | null }[] = await rpc("svc_entry_matrix_inspect_paths", { p_source_ids: ids });
      const out: unknown[] = [];
      for (const r of rows) {
        try {
          if (!r.storage_path) { out.push({ source_id: r.source_id, url: r.url, error: "no stored copy" }); continue }
          const { data, error } = await c.storage.from("evidence").download(r.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer()); if (isPdfCopy(r.mime, r.storage_path)) { const m = /^(\d{1,3})(?:-(\d{1,3}))?$/.exec(String(body.pages || "")); out.push(await entryPdfExport(r as any, b, getDocumentProxy, getResolvedPDFJS, sha256, { from: m ? Number(m[1]) : undefined, to: m ? Number(m[2] || m[1]) : undefined, scopeCheck: body.scope_check === true, geometry: body.geometry === true })); continue }  // s1049, s1253
          const t = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const pick = (re: RegExp) => (t.match(re) || [])[0] || "";
          const tables = t.match(/<table\b[\s\S]*?<\/table>/gi) || [];
          const html = [pick(/<title[^>]*>[\s\S]*?<\/title>/i), pick(/<h1[^>]*>[\s\S]*?<\/h1>/i), ...tables].join("\n").slice(0, 120000);  // fixed: diagnostic size cap
          // s1253: the official link targets a stored page names (its own markup, escaped markup and data), for proving that an official page names a document: web addresses
          // that name a document or an entry or admission page, once each, at most 40 of at most 300 characters (a diagnostic bound, no fetch)
          const links = body.links === true ? [...new Set((t.replace(/\\u002F/gi, "/").replace(/\\\//g, "/").match(/https?:\/\/[^\s"'<>\\)]+/g) || []).filter((u) => /\.pdf|\/api\/public\/content|stylelabs|entry|admission|academic|requirement/i.test(u)).map((u) => u.slice(0, 300)))].slice(0, 40) : undefined;  // fixed: diagnostic bound
          out.push({ source_id: r.source_id, url: r.url, content_hash: r.content_hash, storage_path: r.storage_path, sha256: await sha256(new TextEncoder().encode(t)), tables: tables.length, chars: t.length, html, links });
        } catch (e) { out.push({ source_id: r.source_id, url: r.url, error: (e instanceof Error ? e.message : String(e)).slice(0, 200) }) }
      }
      return j({ ok: true, mode, pages: out, worker: WORKER, workerVersion: VERSION });
    }
    if (mode === "entry_ai") {
      const limit = Math.min(Number(body.limit || 4), 20);
      // v0.70.0 (F-AER.03): asked once a call; a failure leaves qualification-first off for this call (the rows are dropped as before)
      const qualsP: Promise<any> = rpc("svc_aer_qualifications_v1", {}).catch(() => null);
      const fetchTally: Record<string, number> = {};
      const toFetch: { source_id: string; provider_id: string; url: string; country: string | null }[] = await rpc("svc_entry_matrix_fetch_next", { p_limit: limit });
      // v0.50.0 (AER programme Step B): a PDF entry table is read directly (robots.txt respected), never through Firecrawl (its rendered text
      // has no positions to prove columns from), within the size cap the database gives (entry.pdf_max_bytes); kept whole, gzipped
      const readPdf = async (url: string, maxBytes: number) => {
        let http: number | null = null;
        try {
          const u = new URL(url);
          if (!robotsAllows(await robotsFor(u), u.pathname + u.search)) return { status: "robots_disallowed", http, bytes: null as Uint8Array | null };
          const r = await fetch(u, { headers: { "user-agent": UA, accept: "application/pdf" }, redirect: "follow", signal: AbortSignal.timeout(30000) });  // fixed: API time-out
          http = r.status;
          if (!r.ok) { await r.body?.cancel(); return { status: [401, 403, 406, 429].includes(r.status) ? "blocked_pdf" : r.status === 404 || r.status === 410 ? "gone" : "fetch_failed", http, bytes: null } }
          const b = new Uint8Array(await r.arrayBuffer());
          if (b.length > maxBytes) return { status: "pdf_too_large", http, bytes: null };
          if (!hasPdfSignature(b)) return { status: "not_pdf", http, bytes: null };  // s1110: "%PDF-" within the first 1,024 bytes (entry-pdf-sniff.ts), whatever the address
          return { status: "read", http, bytes: b };
        } catch { return { status: "fetch_failed", http, bytes: null } }
      };
      await pool(toFetch, 4, async (it: any) => {
        const frec = (x: Record<string, unknown>) => rpc("svc_entry_matrix_fetch_record", { p_source_id: it.source_id, p_status: "failed", p_via: null, p_http: null, p_storage_path: null, p_sha256: null, p_mime: null, p_error: null, ...x });
        const keepPdf = async (p: { http: number | null; bytes: Uint8Array }, key: string) => { const sha = await sha256(p.bytes), path = `layer2/${it.country || "XX"}/entry-matrix/${it.provider_id}/${it.source_id}/${sha}.pdf.gz`; const up = await c.storage.from("evidence").upload(path, await gzip(p.bytes), { contentType: "application/gzip", upsert: true }); if (up.error) { await frec({ p_http: p.http, p_error: "storage: " + up.error.message }); fetchTally.failed = (fetchTally.failed || 0) + 1; return } await frec({ p_status: "read", p_via: "direct", p_http: p.http, p_storage_path: path, p_sha256: sha, p_mime: "application/pdf" }); fetchTally[key] = (fetchTally[key] || 0) + 1 };  // s1110: a PDF read directly is kept whole, gzipped, as application/pdf, whatever its address
        try {
          if (it.pdf === true) {
            const p = await readPdf(it.url, Number(it.pdf_max_bytes) || 20000000);
            if (p.status === "robots_disallowed") { await frec({ p_status: "robots_disallowed", p_http: p.http }); fetchTally.robots = (fetchTally.robots || 0) + 1; return }
            // v0.80.0 (Platform Admin 12 Nov 2026 20:23: "use firecrawl for http is refused and store the artifact as evidence in storage"): a PDF the provider's
            // server refuses (401, 403, 406, 429) is fetched once through Firecrawl (reading.entry_pdf_firecrawl_on), within the Firecrawl budget check, and its
            // text (Firecrawl's PDF parse, markdown) is stored in the evidence bucket like any page and read as text. It has no column positions, so the PDF
            // cell and grid readers do not apply; every quote is still checked against this stored copy.
            if (!p.bytes && p.status === "blocked_pdf" && Number(ws["reading.entry_pdf_firecrawl_on"]) >= 1) {
              const g = await useFcWhy("fc_read", it.provider_id, it.url, true);  // v0.80.1: the reads share (reading one page), not the central discovery share
              if (!g.ok) { await frec({ p_http: p.http, p_error: `blocked_pdf; firecrawl: ${g.why}` }); fetchTally[String(g.why)] = (fetchTally[String(g.why)] || 0) + 1; return }
              // v0.94.0 (R7): through the one client; a document rendered with a 4xx/5xx status is not stored as entry evidence
              const sc = await fcx.scrape(scrapeBody(it.url, { read_formats: ["markdown"], read_proxy: FC_PROXY }, String(it.country || "")), { use_case: "entry_pdf_render", provider_id: it.provider_id }, { timeoutMs: 90000 });  // fixed: API time-out
              if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
              const d = sc.d;
              const extra = Math.max(0, Number(d?.data?.metadata?.creditsUsed ?? d?.creditsUsed ?? 1) - 1);
              if (extra > 0) await rpc("svc_coverage_usage", { p_units: extra, p_purpose: "fc_read", p_provider_id: it.provider_id, p_url: it.url });
              const md = sc.markdown, http = Number(sc.page_status ?? sc.http);
              if (!sc.accepted || md.length < 200) { await frec({ p_http: http, p_error: `blocked_pdf; firecrawl: ${d?.error || (sc.soft_error ? `page status ${sc.page_status}` : "no content")}`.slice(0, 400) }); fetchTally.failed = (fetchTally.failed || 0) + 1; return }
              const sha = await sha256(new TextEncoder().encode(md));
              const path = `layer2/${it.country || "XX"}/entry-matrix/${it.provider_id}/${it.source_id}/${sha}.md.gz`;
              const up = await c.storage.from("evidence").upload(path, await gzip(md), { contentType: "application/gzip", upsert: true });
              if (up.error) { await frec({ p_http: http, p_error: "storage: " + up.error.message }); fetchTally.failed = (fetchTally.failed || 0) + 1; return }
              await frec({ p_status: "read", p_via: "firecrawl", p_http: http, p_storage_path: path, p_sha256: sha, p_mime: "text/markdown" });
              fetchTally.pdf_firecrawl = (fetchTally.pdf_firecrawl || 0) + 1; return;
            }
            if (!p.bytes) { await frec({ p_http: p.http, p_error: p.status }); fetchTally[p.status] = (fetchTally[p.status] || 0) + 1; return }
            await keepPdf({ http: p.http, bytes: p.bytes }, "pdf"); return;
          }
          // v0.50.0 (AER programme Step C): a page whose requirements are drawn by the browser (entry.render_hosts) is read once rendered
          // through Firecrawl (rawHtml, waiting entry.render_wait_ms), robots.txt respected, within the Firecrawl budget check; stored as HTML
          // and read like any page. A rendered page that publishes no minimum gives no rows: the provider stays "contact provider".
          if (it.render === true) {
            const u = new URL(it.url);
            if (!robotsAllows(await robotsFor(u), u.pathname + u.search)) { await frec({ p_status: "robots_disallowed" }); fetchTally.robots = (fetchTally.robots || 0) + 1; return }
            const g = await useFcWhy("provider_facts_scrape", it.provider_id, it.url, true);
            if (!g.ok) { await frec({ p_error: g.why }); fetchTally[String(g.why)] = (fetchTally[String(g.why)] || 0) + 1; return }
            // v0.94.0 (R7): through the one client; a page rendered with a 4xx/5xx status is not stored as entry evidence
            const sc = await fcx.scrape(scrapeBody(it.url, { read_formats: ["rawHtml"], read_proxy: FC_PROXY, read_wait_ms: Number(it.render_wait_ms) || 5000 }, String(it.country || "")), { use_case: "entry_render", provider_id: it.provider_id }, { timeoutMs: 90000 });  // fixed: API time-out
            if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
            const d = sc.d;
            const extra = Math.max(0, Number(d?.data?.metadata?.creditsUsed ?? d?.creditsUsed ?? 1) - 1);
            if (extra > 0) await rpc("svc_coverage_usage", { p_units: extra, p_purpose: "provider_facts_scrape", p_provider_id: it.provider_id, p_url: it.url });
            const html = sc.html, http = Number(sc.page_status ?? sc.http);
            if (!sc.accepted || html.length < 200) { await frec({ p_http: http, p_error: d?.error || (sc.soft_error ? `page status ${sc.page_status}` : "no rendered content") }); fetchTally.failed = (fetchTally.failed || 0) + 1; return }
            const sha = await sha256(new TextEncoder().encode(html));
            const path = `layer2/${it.country || "XX"}/entry-matrix/${it.provider_id}/${it.source_id}/${sha}.html.gz`;
            const up = await c.storage.from("evidence").upload(path, await gzip(html), { contentType: "application/gzip", upsert: true });
            if (up.error) { await frec({ p_http: http, p_error: "storage: " + up.error.message }); fetchTally.failed = (fetchTally.failed || 0) + 1; return }
            await frec({ p_status: "read", p_via: "firecrawl", p_http: http, p_storage_path: path, p_sha256: sha, p_mime: "text/html" });
            fetchTally.rendered = (fetchTally.rendered || 0) + 1; return;
          }
          const d1 = await readDirect(it.url);
          let body1 = "", via = "direct", mime = "text/html", http = d1.http;
          if (d1.status === "robots_disallowed") { await frec({ p_status: "robots_disallowed", p_http: http }); fetchTally.robots = (fetchTally.robots || 0) + 1; return }
          // s1110 (Admin #1048): an address with no ".pdf" can serve a PDF (a content store, a download script). A read that is not usable HTML, where the server named a PDF or no type or sent text that starts like a PDF (entry-pdf-sniff.ts retryAsPdf),
          // is read again as a PDF: the file's own "%PDF-" signature decides (readPdf), with robots.txt and the size cap of any PDF source; a file that is not a PDF keeps the earlier outcome. No Firecrawl, no model.
          if (retryAsPdf(d1)) { const p = await readPdf(it.url, Number(it.pdf_max_bytes) || 20000000); if (p.bytes) { await keepPdf({ http: p.http, bytes: p.bytes }, "pdf_by_type"); return }
            if (p.status !== "not_pdf") { await frec({ p_http: p.http, p_error: p.status }); fetchTally[p.status] = (fetchTally[p.status] || 0) + 1; return } if (d1.status === "not_html") { await frec({ p_http: http, p_error: `not_html: ${String(d1.ctype || "no content type").split(";")[0].trim().slice(0, 80)}, no PDF signature` }); fetchTally.failed = (fetchTally.failed || 0) + 1; return } }
          if (d1.status === "read") body1 = d1.html;
          else if (d1.status === "blocked" || d1.status === "too_thin") {
            const g = await useFcWhy("provider_facts_scrape", it.provider_id, it.url, true);
            if (!g.ok) { await frec({ p_error: g.why, p_http: http }); fetchTally[String(g.why)] = (fetchTally[String(g.why)] || 0) + 1; return }
            // v0.50.2 (AER programme, HTML Firecrawl-fallback route): the page's own HTML is kept (rawHtml), not markdown, so its tables are read
            // row by row (table-rows-v1) and quotes are checked against the same lines as a direct read (AUT, Wintec, Lincoln, Otago lost rows
            // as quote_not_on_page against markdown tables)
            // v0.94.0 (R7): through the one client; a page rendered with a 4xx/5xx status is not stored as entry evidence
            const sc = await fcx.scrape(scrapeBody(it.url, { read_formats: ["rawHtml"], read_proxy: FC_PROXY }, String(it.country || "")), { use_case: "entry_fallback", provider_id: it.provider_id }, { timeoutMs: 90000 });  // fixed: API time-out
            if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
            const d = sc.d;
            const extra = Math.max(0, Number(d?.data?.metadata?.creditsUsed ?? d?.creditsUsed ?? 1) - 1);
            if (extra > 0) await rpc("svc_coverage_usage", { p_units: extra, p_purpose: "provider_facts_scrape", p_provider_id: it.provider_id, p_url: it.url });
            http = Number(sc.page_status ?? sc.http); body1 = sc.html; via = "firecrawl"; mime = "text/html";
            if (!sc.accepted || body1.length < 200) { await frec({ p_http: http, p_error: d?.error || (sc.soft_error ? `page status ${sc.page_status}` : "no content") }); fetchTally.failed = (fetchTally.failed || 0) + 1; return }
          } else { await frec({ p_http: http, p_error: d1.status }); fetchTally.failed = (fetchTally.failed || 0) + 1; return }
          const sha = await sha256(new TextEncoder().encode(body1));
          const path = `layer2/${it.country || "XX"}/entry-matrix/${it.provider_id}/${it.source_id}/${sha}.${mime === "text/html" ? "html" : "md"}.gz`;
          const up = await c.storage.from("evidence").upload(path, await gzip(body1), { contentType: "application/gzip", upsert: true });
          if (up.error) { await frec({ p_http: http, p_error: "storage: " + up.error.message }); fetchTally.failed = (fetchTally.failed || 0) + 1; return }
          await frec({ p_status: "read", p_via: via, p_http: http, p_storage_path: path, p_sha256: sha, p_mime: mime });
          fetchTally[via] = (fetchTally[via] || 0) + 1;
        } catch (e) { await frec({ p_error: (e instanceof Error ? e.message : String(e)).slice(0, 400) }); fetchTally.failed = (fetchTally.failed || 0) + 1 }
      });
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, fetched: fetchTally, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      // a stored copy may be gzip (this lane, the provider-facts lane) or plain (older course-page copies)
      const rawHtmlOf = new Map<string, string>();  // s1029: the stored page's own markup, for the HTML_TABLE reader (taken once per run, then dropped)
      const storedText = async (path: string, mimeType: string | null, pdfMaxPages = 40, nameNumbers = false): Promise<{ text: string; lines: EntryLineSet; manifest: EntryManifest; emptyLines: string[]; pdf?: PdfResult; pdfPages?: any[]; named?: number; scopeDiag?: Record<string, unknown> }> => {
        const { data, error } = await c.storage.from("evidence").download(path); if (error || !data) throw Error(error?.message || "missing");
        const b = new Uint8Array(await data.arrayBuffer());
        // v0.50.0 (Step B): a stored PDF is rebuilt from its own drawn rules and proven (pdf.ts) before anything is read; its text is the
        // proven table lines, each cell named by its column header
        if (/pdf/i.test(String(mimeType || "")) || /\.pdf(\.gz)?$/i.test(path)) {
          const raw = b[0] === 0x1f && b[1] === 0x8b ? new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer()) : b;
          // v1.0.63 (s1343): the qualified Cloudflare reader parses the PDF when the gate allows it (its pages beyond this read's cap are left out, so
          // the table reader below sees exactly what a local read gives); otherwise, or on any failure, the PDF is parsed here as before
          const ep = await entryPdfPages(path, b).catch(() => ({ pages: null, via: null })), routed = ep.pages;  // s1497: kept pages first, then the container
          const returned = Array.isArray(routed) ? routed.length : null;  // s1375: pages the container returned, before entry.pdf_max_pages
          let pages = routed ? routed.filter((q: any) => Number(q?.p) >= 1 && Number(q.p) <= pdfMaxPages) : await (async () => { const doc = await getDocumentProxy(raw); const { OPS } = await getResolvedPDFJS(); return pdfPages(doc, OPS, pdfMaxPages) })(), t = pdfTables(pages);
          // s1253 (S2-AER, 26 Nov 2026): a document the whole-document read holds is read again on the pages that carry its academic entry tables (entry-pdf-scope.ts) when
          // there are such pages and they are not all of them; only a scope the same proven reader proves is used, so no read that was not held changes (Le Cordon Bleu: a numbered list on page 3 held Tables A and B)
          if (t.status !== "ok") { const sc = entryTablePageScope(pages); if (sc && (sc.first > pages[0].p || sc.last < pages[pages.length - 1].p)) { let sp = pages.filter((q) => q.p >= sc.first && q.p <= sc.last), st = pdfTables(sp); if (st.status !== "ok") { const cp = clipRunningFooter(sp); if (cp !== sp) { sp = cp; st = pdfTables(sp) } } if (st.status === "ok") { pages = sp; t = { ...st, reason: `scoped to pages ${sc.first}-${sc.last}` } } } }
          // s1372 (S2-AER, 28 Nov 2026): an untitled prospectus or guide (no "Table X - Academic Entry Requirements" title) still held: the pages that prove an entry table
          // alone are read together by the same proven reader; a held page next to one keeps the whole document held (entry-pdf-scope.ts entryProvenPageRuns)
          // s1375 (S2-RM-Design for S2-AER, PC-20261129-0203-DELIVERY): when s1372 does not select, its outcome is recorded in the run's held result (previous_results), so
          // the next decision rests on evidence, not another read: the pages proven alone, those with entry words, the held page that touched a run, the scoped read's reason
          // and the pages left out by entry.pdf_max_pages. Diagnostic only: the error text (and its reader template) and every read decision are unchanged.
          const pagesRead = pages.length, d1372: EntryRunsDiag = {};
          if (t.status !== "ok") { const pr = entryProvenPageRuns(pages, pdfTables, d1372); if (pr && pr.pages.length < pages.length) { const sp = pages.filter((q) => pr.pages.includes(q.p)), st = pdfTables(sp); if (st.status === "ok") { pages = sp; t = { ...st, reason: `proven entry pages ${pr.runs.map((r) => r.first === r.last ? r.first : `${r.first}-${r.last}`).join(",")}; held pages left out: ${pr.held_left_out.join(",") || "none"}`.slice(0, 300) } } else { d1372.outcome = "scoped_read_held"; d1372.scoped_reason = String(st.reason || "").slice(0, 160) } } else if (pr) { d1372.outcome = "selects_every_page" } }
          // s1376 (S2-AER, PC-20261129-0501-DELIVERY): still held and the container returned pages beyond entry.pdf_max_pages: the same s1372 selection over all the returned
          // pages, kept only when it is bounded by the same cap and reaches past it (entry-pdf-scope.ts entryBoundedWindow); no page guessed, no cap raised, no extra fetch
          const d1376: EntryRunsDiag = {};
          if (t.status !== "ok" && Array.isArray(routed) && routed.length > pagesRead) { const all = routed.filter((q: any) => Number(q?.p) >= 1), pw = entryBoundedWindow(all, pdfMaxPages, pdfTables, d1376); if (pw) { const sw = all.filter((q: any) => pw.pages.includes(q.p)), sx = pdfTables(sw); if (sx.status === "ok") { pages = sw; t = { ...sx, reason: `bounded window: proven entry pages ${pw.runs.map((r) => r.first === r.last ? r.first : `${r.first}-${r.last}`).join(",")} of ${all.length} returned (cap ${pdfMaxPages})`.slice(0, 300) } } else { d1376.outcome = "window_read_held"; d1376.scoped_reason = String(sx.reason || "").slice(0, 160) } } }
          const scopeDiag = { pages_via: ep.via, pages_returned: returned, pages_read: pagesRead, page_cap: pdfMaxPages, pages_over_cap: returned === null ? null : Math.max(0, returned - pagesRead), s1372: d1372, s1376: d1376 };
          return { text: t.text, lines: Object.assign([] as EntryBandLine[], { forms: t.forms }) as EntryLineSet, manifest: { status: "none", reason: "stored copy is a PDF", heading: "", entries: [], columns: [], footnotes: [] } as EntryManifest, emptyLines: [] as string[], pdf: t, pdfPages: pages, scopeDiag };
        }
        const t = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
        // v0.48.1: tables as whole rows, a merged or blank row label carried down; v0.48.2: with the band each line publishes (entryTables)
        // v0.48.3: and the source-table manifest the completeness guard compares the read with (entryManifest)
        // v0.48.7 (D4): with the band tables' data lines that publish no minimum (entryManifestDetail)
        if (/html/i.test(String(mimeType || "")) || /\.html?(\.gz)?$/i.test(path) || /^\s*<(!doctype|html)/i.test(t)) rawHtmlOf.set(path, t);  // s1029
        if (/html/i.test(String(mimeType || "")) || /\.html?(\.gz)?$/i.test(path) || /^\s*<(!doctype|html)/i.test(t)) { const tb = entryTables(t, htmlToText, nameNumbers), md = entryManifestDetail(t, htmlToText); return { text: tb.text, lines: tb.lines, manifest: md.manifest, emptyLines: md.emptyLines, named: tb.named } }
        return { text: t, lines: [] as EntryBandLine[], manifest: { status: "none", reason: "stored copy is not HTML", heading: "", entries: [], columns: [], footnotes: [] } as EntryManifest, emptyLines: [] as string[] };
      };
      // v0.48.4 (D2): the country reference list, read once per call when a page under the guard needs it
      let countryList: EntryCountryRef[] | null = null;
      const countryRefs = async () => countryList ??= ((await rpc("svc_entry_country_refs_v1", {})) || []) as EntryCountryRef[];
      // s1303 (reader lifecycle): the database first runs the lifecycle step and leases sample pages of proposed reader configurations (stored copies,
      // deterministic readers only, no model: det_only); they are read by the same code below and recorded with svc_reader_qualify_record, never proposed
      const qitems: any[] = ((await rpc("svc_reader_qualify_next", { p_limit: limit }).catch(() => [])) || []) as any[];
      const items: any[] = [...qitems, ...((await rpc("svc_entry_matrix_next", { p_limit: limit })) || [])];
      const tally: Record<string, number> = {}; let cost = 0, pdfTaken = 0; const wsAll = ws;
      await byEntryRules(items, (x: any) => x?.provider_id, (group) => pool(group, 2, async (it) => {  // v7.2 close item 5: each university's entry rules
        // s1303: a reader configuration is data: overrides of registered reading.entry_* settings (readerSettings) and the country its address names
        const ws = readerSettings(wsAll, it.reader_config);
        const mark = (r: unknown) => it.reader_config ? { ...((r && typeof r === "object") ? r as Record<string, unknown> : {}), reader_config: { profile_version_id: it.reader_config.profile_version_id, country_hint: it.reader_config.country_hint ?? null } } : r;
        const rec = (x: Record<string, unknown>) => it.qualify_version_id
          ? rpc("svc_reader_qualify_record", { p_version: it.qualify_version_id, p_source: it.source_id, p_result: x.p_result ?? null, p_error: x.p_error ?? null })
          : isKeyLimit(x.p_error) ? keyRelease("entry_matrix_runs", [{ id: it.run_id, cost: x.p_cost }])  // v1.0.3: back to the queue
          : rpc("svc_entry_matrix_record", { p_run_id: it.run_id, p_result: null, p_cost: 0, p_error: null, ...x, ...(it.reader_config && (x.p_result || /^held_/.test(String(x.p_error || ""))) ? { p_result: mark(x.p_result) } : {}) });
        if (Date.now() - t0 > BUDGET_MS - 30000) { await rec({ p_error: "time budget" }); return }
        // v0.74.1 (12 Nov 2026, F-AER.08 production verification: UNSW's grid read was stopped by the call's CPU limit after Sydney and UQ in the same call): a call reads
        // at most reading.entry_pdf_per_call stored PDFs; a further PDF goes back to the queue without spending a try (time budget, no cost) for the next call
        if ((/\.pdf($|[?#])/i.test(String(it.url || "")) || isPdfCopy(it.mime, String(it.storage_path || ""))) && pdfTaken++ >= Math.max(1, Number(ws["reading.entry_pdf_per_call"]) || 1)) { await rec({ p_error: "time budget" }); tally.pdf_deferred = (tally.pdf_deferred || 0) + 1; return }
        let c1 = 0;
        try {
          const stored = await storedText(it.storage_path, it.mime, Number(it.pdf_max_pages) || 40, it.completeness_required !== true), page = stored.text;
          // s1303: a configuration whose pages print a generic heading names the page's country from its address (security.reader_country_from_slug_v1)
          if (it.reader_config?.country_hint && stored.manifest) stored.manifest.heading = `${String(it.reader_config.country_hint)} | ${stored.manifest.heading || ""}`;
          // v0.50.0 (Step B): a PDF whose tables are not proven, or a PDF source without a stored PDF, is held before any AI read, for every
          // provider (not only those under the completeness guard); the reason names the page and the text
          // v0.73.0 (F-AER.08, reading.entry_grid_reader_on): a PDF whose tables have no drawn rules but print one aligned course-by-qualification grid per page
          // (UNSW, Sydney, UQ) is proven by alignment (pdf-grid.ts: every value in exactly one column, fail closed) and read cell by cell without the model
          const gridAll = stored.pdf && stored.pdfPages && Number(ws["reading.entry_grid_reader_on"]) >= 1 ? pdfGrids2(stored.pdfPages) : null;
          const grid = gridAll && gridAll.status === "ok" && gridAll.tables.length > 0 ? gridAll : null;  const colEarly = stored.pdf && !grid && stored.pdfPages && Number(ws["reading.entry_ruled_grid_reader_on"]) >= 1 ? entryPdfColumnsRead(stored.pdfPages, await countryRefs(), (await qualsP)?.on && Array.isArray((await qualsP).qualifications) ? (await qualsP).qualifications : [], Number(ws["reading.entry_country_aliases_on"]) >= 1 ? entryCountryAliases(ws["reading.entry_country_aliases"]) : {}, { minRows: Number(ws["reading.entry_ruled_grid_min_rows"]) || 5 }) : null;  // s1072: the unruled column reader is tried before the PDF is held
          if (stored.pdf && stored.pdf.status !== "ok" && !grid && !colEarly) {
            // s1411 (S2-Build, PC-20261130-1406-ALL-LANES, DW-04.N2): native L3. Before the PDF is held, its entry pages (native-l3.ts gate: an entry signal,
            // no programme or fee table, at most reading.native_l3_max_pages) go to the qualified entry_matrices model with the unchanged entry-matrix prompt
            // and schema (the text cleaned of hidden content by nativeL3Plan and fenced as untrusted page text), when svc_native_l3_budget_v1 allows it (switch, the platform's day cap, native L3's share). Only rows whose quote, country,
            // qualification, minimum and value with scale are printed on one line of a sent page are kept; they are recorded on the held run as a GDAM
            // candidate (result.native_l3) for the registered native caller, which submits it to the governed intake: the verifier proves each quote on
            // the stored copy, then the matrix writer and Layer 4 decide. Nothing is admitted here. A held_unparsed run is failed, so it is never paid for again.
            let nl3: Record<string, unknown> | null = null;
            if (!it.qualify_version_id && !it.det_only && it.model && Array.isArray(stored.pdfPages) && stored.pdfPages.length) {
              try {
                const bud = await rpc("svc_native_l3_budget_v1", {});
                const plan = nativeL3Plan(stored.pdfPages as any, Number(bud?.max_pages) || 6, nativeL3Countries(await countryRefs()), Number(bud?.min_table_lines) || 0);  // s1415: entry-table pages only
                nl3 = { plan: plan.reason, pages: plan.pages, country_pages: plan.country_pages ?? null, budget: { on: bud?.on === true, room_usd: bud?.room_usd ?? null } };
                if (plan.send && bud?.on === true && Date.now() - t0 >= BUDGET_MS - 60000) {  // s1494: no minute left for the read: back to the queue (no try spent), never held unread
                  // explicit, retryable deferral: the run goes back to the queue (state queued, lease released, no try spent when nothing was spent), and the
                  // run history keeps why; it is never held unread. The reader runs as a Supabase Edge Function: there is no container binding to hand it to.
                  await rec({ p_error: "time budget", p_cost: c1, p_result: { deferred: "deferred_budget_headroom", code: "WORKER_HEADROOM_LT_60S", remaining_ms: Math.max(0, BUDGET_MS - (Date.now() - t0)), min_headroom_ms: 60000, worker: WORKER, native_l3_read: { ...nl3, deferred: "deferred_budget_headroom" } } });
                  tally.native_l3_later = (tally.native_l3_later || 0) + 1; return;
                }
                if (plan.send && bud?.on === true && Date.now() - t0 < BUDGET_MS - 60000) {  // fixed: leave a minute of the call for the read and the record
                  const r = await cascadeFetch(fetch, { models: it.models, deadline: t0 + BUDGET_MS - 30000, service: "entry_matrices", source: "native_l3", source_id: it.run_id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
                    body: JSON.stringify(entryMatrixRequest(it.model, { provider: it.provider || "", url: it.url, text: fenceUntrusted("page text", plan.text), note: NATIVE_L3_NOTE }, Number(it.max_tokens) || 8000)), signal: AbortSignal.timeout(ENTRY_FIRST_MODEL_TIMEOUT_MS) });
                  const d = await r.json().catch(() => null);
                  c1 += Number(d?.usage?.cost || 0);
                  if (!r.ok || !d) throw Error(`HTTP ${r.status}`);
                  if (d?.model && !String(d.model).startsWith(sentModel(d, it.model))) throw Error(`returned model ${d.model}, not ${sentModel(d, it.model)}`);
                  if (d?.choices?.[0]?.finish_reason === "length") throw Error("output_truncated");
                  const fin = nativeL3Finish({ provider_id: it.provider_id, source_url: it.url, content_hash: String(it.content_hash || "") }, stored.pdfPages as any, plan,
                                             JSON.parse(String(d?.choices?.[0]?.message?.content || "{}")), nativeL3Countries(await countryRefs()));
                  nl3 = { ...nl3, model: sentModel(d, it.model), answered: fin.answered, kept: fin.kept, dropped: fin.dropped, held_band: fin.held_band.map((h) => ({ reason: h.reason, country_code: h.row.country_code, quote: h.row.quote.slice(0, 160) })), cost_usd: c1 };
                  const nLine = (fin.candidate.facts.rows as unknown[]).length, nBand = (fin.band.facts.rows as unknown[]).length;
                  if (nLine + nBand > 0) {  // band: rows whose country is on another line of the ruled row (submitted by the caller once the adapter reads it, s1414)
                    await rec({ p_error: `held_unparsed: native L3 candidate: ${nLine} rows printed on their line, ${nBand} on their ruled row; submitted to the governed intake (PDF ${stored.pdf.reason})`.slice(0, 400),
                                p_result: { rows: [], dropped: [], completeness: { status: "unparsed", reason: stored.pdf.reason }, worker: WORKER, prompt_version: ENTRY_PROMPT_VERSION, page_basis: PDF_METHOD, reader: NATIVE_L3_VERSION, native_l3: fin.candidate, native_l3_band: fin.band, native_l3_read: nl3, pdf_scope: stored.scopeDiag },
                                p_cost: c1 });
                    tally.native_l3_candidate = (tally.native_l3_candidate || 0) + 1; return;
                  }
                }
              } catch (e) { nl3 = { ...(nl3 || {}), error: String(e instanceof Error ? e.message : e).slice(0, 200), cost_usd: c1 } }
            }
            const heldWhy = `held_unparsed: PDF ${stored.pdf.reason}${gridAll && gridAll.status !== "ok" ? `; grid ${gridAll.reason}` : ""}`.slice(0, 400);
            if (nl3) await rec({ p_error: heldWhy, p_result: { rows: [], dropped: [], completeness: { status: "unparsed", reason: stored.pdf.reason }, worker: WORKER, prompt_version: ENTRY_PROMPT_VERSION, page_basis: PDF_METHOD, pdf: { status: stored.pdf.status, tables: stored.pdf.tables.length }, pdf_scope: stored.scopeDiag, native_l3_read: nl3 }, p_cost: c1 });  // s1411: what native L3 did, and what it cost
            else await rec({ p_error: `held_unparsed: PDF ${stored.pdf.reason}${gridAll && gridAll.status !== "ok" ? `; grid ${gridAll.reason}` : ""}`.slice(0, 400), p_result: { rows: [], dropped: [], completeness: { status: "unparsed", reason: stored.pdf.reason }, worker: WORKER, prompt_version: ENTRY_PROMPT_VERSION, page_basis: PDF_METHOD, pdf: { status: stored.pdf.status, tables: stored.pdf.tables.length }, pdf_scope: stored.scopeDiag } });
            tally.held_unparsed = (tally.held_unparsed || 0) + 1; return;
          }
          // v0.80.0: a refused PDF's Firecrawl text (stored as text/markdown by the fetch fallback above) is read as text; any other non-PDF copy of a PDF is held
          if (!stored.pdf && /\.pdf($|[?#])/i.test(String(it.url || "")) && !/markdown/i.test(String(it.mime || ""))) {
            await rec({ p_error: "held_unparsed: PDF source without a stored PDF copy", p_result: { rows: [], dropped: [], completeness: { status: "unparsed", reason: "no stored PDF" }, worker: WORKER, prompt_version: ENTRY_PROMPT_VERSION, page_basis: PDF_METHOD } });
            tally.held_unparsed = (tally.held_unparsed || 0) + 1; return;
          }
          // v0.48.3: a provider under the completeness guard whose stored tables cannot be read as a manifest is held before any AI read;
          // v0.48.4 (D2): so is a table that is not one country's (requirement-type columns, or a heading that names no country). Held
          // unparsed is terminal in the database (state failed, no retry); the logged re-read can bring it back.
          // v0.59.5 (workstream C, RMIT IB and GAC pages; reading.entry_global_pages_on, ships off): a page whose heading names a global
          // qualification and that says the qualification applies whatever the country is not held for naming no country (entry.ts)
          const globalQ = Number(ws["reading.entry_global_pages_on"]) >= 1 && stored.manifest.status === "ok"
            ? entryGlobalQualification(stored.manifest.heading, page, Array.isArray(ws["reading.entry_global_qualifications"]) ? ws["reading.entry_global_qualifications"] as string[] : [],
                                       Array.isArray(ws["reading.entry_global_phrases"]) ? ws["reading.entry_global_phrases"] as string[] : []) : null;
          stored.manifest.global = globalQ;  // entryNonCountryShape: a global-qualification page is not held for naming no country
          const nonCountry = it.completeness_required === true && stored.manifest.status === "ok" ? entryNonCountryShape(stored.manifest, await countryRefs()) : null;
          // v0.48.8 (PR A, R2): a column of bare numbers on a page that prints no scale is a source hold, before any AI read
          const unscaled = it.completeness_required === true && stored.manifest.status === "ok" && !nonCountry ? entryUnscaledColumns(stored.manifest) : [];
          if (it.completeness_required === true && (stored.manifest.status !== "ok" || nonCountry || unscaled.length)) {
            const completeness = entryCompleteness(stored.manifest, []);
            const why = nonCountry ? `not a country table: ${nonCountry}` : unscaled.length ? `no printed scale: bare numbers in ${unscaled.join("; ")}` : (stored.manifest.reason || stored.manifest.status);
            await rec({ p_error: `held_unparsed: ${why}`.slice(0, 400), p_result: { rows: [], dropped: [], completeness: { ...completeness, status: "unparsed", reason: why }, worker: WORKER, prompt_version: ENTRY_PROMPT_VERSION, page_basis: ENTRY_TABLE_BASIS } });
            tally.held_unparsed = (tally.held_unparsed || 0) + 1; return;
          }
          // v0.59.5 (workstream C, UWA China ranges; reading.entry_range_lower_bound_on, ships off): a value within one printed range is its lower
          // bound (entry.ts entryRangeLower), carried to the parser with the page's line structure
          stored.lines.rangeLower = Number(ws["reading.entry_range_lower_bound_on"]) >= 1;
          // v0.59.11 (8 Nov 2026, CF-247 AER reader quality): governed country aliases (reading.entry_country_aliases, switch reading.entry_country_aliases_on)
          // and a number with no printed basis left out of a row whose grade text is printed (switch reading.entry_value_null_on); both ship off
          // v0.70.0 (12 Nov 2026, CF-247 F-AER.03 qualification-first): international qualifications and every-country words from the database (svc_aer_qualifications_v1);
          // with them a row naming no ISO country is kept for a recognised qualification and sent as a qualification row (the database decides and records it)
          const quals = await qualsP;
          const parseOpts = { countryAliases: Number(ws["reading.entry_country_aliases_on"]) >= 1 ? entryCountryAliases(ws["reading.entry_country_aliases"]) : {},
                              nullValue: Number(ws["reading.entry_value_null_on"]) >= 1,
                              // v0.74.0 (F-AER.10): reader fixes, each under its own setting (entry.ts EntryParseOptions)
                              ...(Number(ws["reading.entry_quote_parts_on"]) >= 1 ? { quoteParts: { window: Number(ws["reading.entry_quote_window_chars"]) || 600 } } : {}),
                              bandLabelWords: Array.isArray(ws["reading.entry_band_label_words"]) ? ws["reading.entry_band_label_words"] : [],
                              qualificationCountries: entryQualificationCountries(ws["reading.entry_qualification_countries"]),
                              ...(quals?.on && Array.isArray(quals.qualifications) ? { qualifications: quals.qualifications, globalTokens: Array.isArray(quals.global_tokens) ? quals.global_tokens : [] } : {}) };
          // s1029 (AER v2 HTML_TABLE, reading.entry_html_table_reader_on): a stored HTML page whose table markup proves a country or qualification by study-level grid
          // (entry-html-table.ts) is read cell by cell without the model, through the PDF cell reader and entryMatrixParsed with this page's options; the quotable text
          // is the proven cell lines. Its own completeness counts every proven cell that gave no row. The read is recorded here and nothing else is asked; a page it
          // does not prove goes on as before (to the model, or held while there is none).
          const rawHtml = stored.pdf ? undefined : rawHtmlOf.get(it.storage_path);
          rawHtmlOf.delete(it.storage_path);
          const htmlRead = typeof rawHtml === "string" && Number(ws["reading.entry_html_table_reader_on"]) >= 1
            ? entryHtmlTableRead(rawHtml, await countryRefs(), quals?.on && Array.isArray(quals.qualifications) ? quals.qualifications : [], parseOpts.countryAliases,
                                 { minRows: Number(ws["reading.entry_html_table_min_rows"]) || 5, providerCountry: String(it.country || "") }) : null;
          if (htmlRead) {
            const hp = entryMatrixParsed(htmlRead.answer, htmlRead.text, Object.assign([] as EntryBandLine[], { forms: [] }) as EntryLineSet, parseOpts);
            const notRead = htmlRead.skipped.map((k) => ({ reason: k.reason, country: k.heading || `table ${k.index + 1}`, quote: `table ${k.index + 1}: ${k.reason}` }));
            const hc = { ...entryCompleteness(stored.manifest, []), ...entryHtmlTableCompleteness(htmlRead) };
            const hres = { rows: hp.rows, ...(hp.qualification_rows?.length ? { qualification_rows: hp.qualification_rows } : {}), dropped: [...hp.dropped, ...htmlRead.dropped, ...notRead],
                           edition: hp.edition ?? null, intake_year: hp.intake_year ?? null, slices: 0, worker: WORKER, reader: ENTRY_HTML_TABLE_READER,
                           cell_reader: { ...htmlRead.stats, method: ENTRY_HTML_TABLE_READER, tables: htmlRead.tables, skipped: htmlRead.skipped },
                           prompt_version: ENTRY_PROMPT_VERSION, page_basis: ENTRY_TABLE_BASIS, completeness: hc, ...(globalQ ? { global_qualification: globalQ } : {}) };
            if (it.completeness_required === true && hc.status !== "complete") {
              await rec({ p_error: `held_incomplete: ${hc.reason || hc.status}`.slice(0, 400), p_result: hres, p_cost: 0 });
              tally.held_incomplete = (tally.held_incomplete || 0) + 1; return;
            }
            const hr = await rec({ p_result: hres, p_cost: 0 });
            tally[String(hr?.status || "recorded")] = (tally[String(hr?.status || "recorded")] || 0) + 1; tally.html_table = (tally.html_table || 0) + 1; return;
          }
          // v0.49.2: slice size and answer length from settings (entry.matrix_slice_chars, entry.matrix_max_tokens)
          const slices = entrySlices(page, Number(it.max_rows) || 400, Number(it.slice_chars) || 24000);
          const rows: any[] = [], dropped: any[] = [], qrows: any[] = []; let edition: string | null = null, intake_year: number | null = null;
          // v0.51.0: the slices of one page are read entry.matrix_slice_concurrency at a time (1 = one after another, as before), so a long
          // table fits the call's time; results are joined in slice order; the first failure fails the read once every slice has settled
          let parts: { parsed: any; nm: any }[] = new Array(slices.length); let failed: unknown = null;
          // v0.71.0 (F-AER.07 PDF cell reader, reading.entry_cell_reader_on): a proven PDF table with one line per cell (a country, education board or international
          // qualification by study-level columns) is read cell by cell without the model (entry-cells.ts); its rows go through the same checks as a model's answer
          const cellRead = stored.pdf && Number(ws["reading.entry_cell_reader_on"]) >= 1
            ? entryCellRead(page, await countryRefs(), quals?.on && Array.isArray(quals.qualifications) ? quals.qualifications : [], parseOpts.countryAliases,
                            { minLevels: Number(ws["reading.entry_cell_min_levels"]) || 4, minLines: Number(ws["reading.entry_cell_min_lines"]) || 20 }) : null;
          if (cellRead) {
            const parsed = entryMatrixParsed(cellRead.answer, page, stored.lines, parseOpts);
            parts = [{ parsed: { ...parsed, dropped: [...parsed.dropped, ...cellRead.dropped] }, nm: { rows: parsed.rows, dropped: [] } }];
          }
          // v0.73.0 (F-AER.08): the aligned grid gives one row per course and qualification column; its rows go through the same checks as a model's answer
          const gridRead = !cellRead && grid
            ? entryGridRead(grid.tables, await countryRefs(), quals?.on && Array.isArray(quals.qualifications) ? quals.qualifications : [], entryGridHeadingList(ws["reading.entry_grid_headings"]), parseOpts.countryAliases)
            : null;
          if (gridRead) {
            const parsed = entryMatrixParsed(gridRead.answer, grid!.text, Object.assign([] as EntryBandLine[], { forms: [] }) as EntryLineSet, parseOpts);
            parts = [{ parsed: { ...parsed, dropped: [...parsed.dropped, ...gridRead.dropped] }, nm: { rows: parsed.rows, dropped: [] } }];
          }
          // s1017 (AER v2 proven structure, Platform Admin 24 Nov 2026 05:33, reading.entry_ruled_grid_reader_on): a proven RULED PDF table that is a course-by-qualification
          // grid (one programme per row, a country, board or qualification per column; University of Auckland) is read without the model: entry-ruled-grid.ts turns the
          // proven cells into the aligned-grid reader's cells, and entry-grid.ts gives one row per course and column, through the same checks as the other readers
          const ruled = !cellRead && !gridRead && stored.pdf && stored.pdf.status === "ok" && stored.pdfPages && Number(ws["reading.entry_ruled_grid_reader_on"]) >= 1
            ? ruledGridFromPages(stored.pdfPages, { minRows: Number(ws["reading.entry_ruled_grid_min_rows"]) || 5, minColumns: Number(ws["reading.entry_ruled_grid_min_columns"]) || 3 }) : null;
          const ruledRead = ruled && ruled.tables.length
            ? entryGridRead(ruled.tables, await countryRefs(), quals?.on && Array.isArray(quals.qualifications) ? quals.qualifications : [], entryGridHeadingList(ws["reading.entry_grid_headings"]), parseOpts.countryAliases)
            : null;
          if (ruledRead && ruled) {
            // the quotable text is the proven cells, one line each, in the form the rows quote ("| Programme: Bachelor of Arts (BA) | Fiji Year 13 Certificate: 280 |")
            const ruledText = ruled.tables.flatMap((t) => t.cells.map((c) => `| ${t.labelHead}: ${c.label} | ${c.head}: ${c.value} |`)).join("\n");
            const parsed = entryMatrixParsed(ruledRead.answer, ruledText, Object.assign([] as EntryBandLine[], { forms: [] }) as EntryLineSet, parseOpts);
            const pieces = ruled.skipped.map((k) => ({ reason: "ruled_grid_piece_without_course_column", country: k.head, quote: `page ${k.page}: a table piece starting "${k.head}" has no course column` }));
            parts = [{ parsed: { ...parsed, dropped: [...parsed.dropped, ...ruledRead.dropped, ...pieces] }, nm: { rows: parsed.rows, dropped: [] } }];
          }
          // s1071 (AER v2 proven structure, S1-AER-Claude, Platform Admin 24 Nov 2026 16:15): an unruled PDF column table (ACU) proven from its positioned text is read cell by cell without the model (entry-pdf-columns.ts); same checks as every reader
          const colRead = !cellRead && !gridRead && !ruledRead ? colEarly : null;  // s1072: read before the hold (above)
          if (colRead) { const parsed = entryMatrixParsed(colRead.answer, colRead.text, Object.assign([] as EntryBandLine[], { forms: [] }) as EntryLineSet, parseOpts); parts = [{ parsed: { ...parsed, dropped: [...parsed.dropped, ...colRead.dropped] }, nm: { rows: parsed.rows, dropped: [] } }] }
          // s1017: while the entry_matrices route has no qualified model, the database leases stored PDFs only (svc_entry_matrix_next det_only); a PDF that no
          // deterministic reader proves is held, never sent to a model
          if (!cellRead && !gridRead && !ruledRead && !colRead && (it.det_only === true || !it.model)) {
            await rec({ p_error: `held_unparsed: no deterministic reader proved this table${ruled?.reason ? ` (ruled grid: ${ruled.reason})` : ""}, and the entry_matrices route has no qualified model`.slice(0, 400),
                        p_result: { rows: [], dropped: [], completeness: { status: "unparsed", reason: "no deterministic read; no qualified model" }, worker: WORKER, prompt_version: ENTRY_PROMPT_VERSION, page_basis: PDF_METHOD } });
            tally.held_no_model = (tally.held_no_model || 0) + 1; return;
          }
          if (!cellRead && !gridRead && !ruledRead && !colRead) await pool([...slices.keys()], Math.max(1, Math.min(Number(it.slice_concurrency) || 1, 12)), async (i) => {  // fixed: the setting's upper bound (entry.matrix_slice_concurrency)
           if (failed) return;
           try {
            if (Date.now() - t0 > BUDGET_MS - 20000) throw Error("time budget");
            const r = await cascadeFetch(fetch, { models: it.models, deadline: t0 + BUDGET_MS - 25000, service: "entry_matrices", source: "entry_matrix", source_id: it.run_id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
              // v0.48.7 (D4): a one-slice page with a readable band table goes with its published cells (a cell list in every slice would ask for each cell more than once)
              body: JSON.stringify(entryMatrixRequest(it.model, { provider: it.provider || "", url: it.url, text: slices[i], slice: slices.length > 1 ? `${i + 1} of ${slices.length}` : undefined, cells: slices.length === 1 ? entryCellList(stored.manifest) : undefined, note: stored.pdf ? PDF_NOTE : stored.named ? NAMED_NOTE : undefined }, Number(it.max_tokens) || 8000)), signal: AbortSignal.timeout(ENTRY_FIRST_MODEL_TIMEOUT_MS) });
            // v0.51.0: a reply that cannot be read (cut by the call's time-out while it streamed) is named, not taken as an empty answer
            const d = await r.json().catch((e) => ({ unreadable: e instanceof Error ? `${e.name}: ${e.message}` : String(e) }));
            if (!r.ok) throw Error(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`);
            if (d?.model && !String(d.model).startsWith(sentModel(d, it.model))) throw Error(`returned model ${d.model}, not ${sentModel(d, it.model)}`);  // s1085: pinned to the model the cascade sent
            c1 += Number(d?.usage?.cost || 0);
            const content = String(d?.choices?.[0]?.message?.content || "");
            // v0.50.2: an empty answer says why (the provider's error or finish reason, as OpenRouter returns it); the read is unchanged
            if (!content.trim()) throw Error(`the model returned no answer${entryNoAnswerWhy(d, i + 1, slices.length)}`);
            // v0.49.2: an answer cut off at its length limit is named (not a JSON error); smaller slices or a larger limit are settings
            if (d?.choices?.[0]?.finish_reason === "length") throw Error(`output_truncated: slice ${i + 1} of ${slices.length} reached entry.matrix_max_tokens`);
            // v0.52.0: stored.lines carries the page's structure forms and header rows (EntryLineSet), so a printed cell quoted with its structure is found
            const parsed = entryMatrixParsed(JSON.parse(content), page, stored.lines, parseOpts);  // quotes are checked against the whole stored page
            const nm = entryDropNoMinimum(stored.manifest, stored.emptyLines, parsed.rows);  // v0.48.7 (D4): rows for lines that publish no minimum
            parts[i] = { parsed, nm };
           } catch (e) { failed ??= e }
          });
          if (failed) throw failed;
          for (const { parsed, nm } of parts) { rows.push(...nm.rows); dropped.push(...parsed.dropped, ...nm.dropped); edition ??= parsed.edition; intake_year ??= parsed.intake_year }
          // v0.70.0 (F-AER.03): the slices' qualification rows, in slice order; a row read twice in a slice overlap is kept once
          for (const { parsed } of parts) for (const q of parsed.qualification_rows || []) {
            const k = [q.qualification_code, q.study_level, q.min_grade, q.min_value, q.quote].join("|");
            if (!qrows.some((y) => [y.qualification_code, y.study_level, y.min_grade, y.min_value, y.quote].join("|") === k)) qrows.push(q);
          }
          cost += c1;
          // v0.48.3: the whole read is compared with the source-table manifest; a read that is not complete proposes nothing (held, kept, retried
          // within entry.matrix_attempts by the database)
          const completeness = entryCompleteness(stored.manifest, rows);
          // v0.59.5 (workstream C, UWA AP subject equivalences; reading.entry_subject_rows_on, ships off): rows of one identity that each name a
          // subject become one subject-prerequisite row, after completeness is checked on the rows as read
          const subj = Number(ws["reading.entry_subject_rows_on"]) >= 1 ? entrySubjectRows(rows) : { rows, merged: 0 };
          rows.splice(0, rows.length, ...subj.rows);
          const result = { rows, ...(qrows.length ? { qualification_rows: qrows } : {}), dropped, edition, intake_year, slices: cellRead || gridRead || ruledRead || colRead ? 0 : slices.length, worker: WORKER,
                           ...(cellRead ? { reader: ENTRY_CELL_READER, cell_reader: { ...cellRead.stats, levels: cellRead.levels } } : {}),
                           ...(gridRead ? { reader: ENTRY_GRID_READER, cell_reader: { ...gridRead.stats, tables: grid!.tables.length, method: grid!.method,
                                             columns_unmapped: gridRead.columns.filter((c) => c.kind === "unknown").map((c) => c.head) } } : {}),
                           ...(ruledRead && ruled ? { reader: ENTRY_RULED_GRID_READER, cell_reader: { ...ruledRead.stats, tables: ruled.tables.length, method: ENTRY_RULED_GRID_READER, pieces_skipped: ruled.skipped.length,
                                             columns_unmapped: ruledRead.columns.filter((c) => c.kind === "unknown").map((c) => c.head) } } : {}), prompt_version: ENTRY_PROMPT_VERSION, page_basis: stored.pdf ? PDF_METHOD : ENTRY_TABLE_BASIS, completeness,
                           ...(subj.merged ? { subject_rows_merged: subj.merged } : {}), ...(colRead ? { reader: ENTRY_PDF_COLUMNS_READER, cell_reader: { ...colRead.stats, method: ENTRY_PDF_COLUMNS_READER, tables: colRead.tables, skipped: colRead.skipped } } : {}), ...(globalQ ? { global_qualification: globalQ } : {}),
                           ...(stored.pdf ? { pdf: { tables: stored.pdf.tables.length, rows: stored.pdf.tables.reduce((a, t) => a + t.rows, 0) } } : {}) };
          if (it.completeness_required === true && completeness.status !== "complete") {
            await rec({ p_error: `held_incomplete: ${completeness.reason || completeness.status}`.slice(0, 400), p_result: result, p_cost: c1 });
            tally.held_incomplete = (tally.held_incomplete || 0) + 1; return;
          }
          const res = await rec({ p_result: result, p_cost: c1 });
          tally[String(res?.status || "recorded")] = (tally[String(res?.status || "recorded")] || 0) + 1;
        } catch (e) { cost += c1; await rec({ p_error: (e instanceof Error ? e.message : String(e)).slice(0, 400), p_cost: c1 }); tally.error = (tally.error || 0) + 1 }
      }));
      return j({ ok: true, mode, fetched: fetchTally, items: items.length, tally, cost_usd: cost, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // v0.35.0 (21 Oct 2026): AI fee reader. One stored fee page a call to the pinned model; the database decides what is admitted.
    if (mode === "fee_ai") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const items: any[] = await rpc("svc_fee_ai_next", { p_limit: Math.min(Number(body.limit || 3), 40) });  // fixed: the setting's upper bound (fees.pages_per_run); the time check below requeues what does not fit
      const tally: Record<string, number> = {}; let cost = 0; const ors = orStats(); const feeTokens = answerLimit(ws, "fee_page");
      await pool(items, Math.max(1, Math.min(Number(body.concurrency || 2), 16)), async (it) => {  // fixed: the setting's upper bound (fees.concurrency)
        const rec = (x: Record<string, unknown>) => isKeyLimit(x.p_error) ? keyRelease("fee_reader_queue", [{ id: it.queue_id, cost: x.p_cost }])  // v1.0.3: back to the queue
          : rpc("svc_fee_ai_record", { p_queue_id: it.queue_id, p_result: null, p_cost: 0, p_error: null, ...x });
        if (Date.now() - t0 > SOFT_STOP_MS) { await rec({ p_error: "time budget" }); return }
        try {
          const md = await storedHtml(it.storage_path);
          // v0.41.0 (23 Oct 2026): a course's own page is stored as HTML; it is read as page text
          const text = noNul(it.course_page ? htmlToText(md) : md).slice(0, Number(it.page_chars || 40000));
          // v0.36.0 (22 Oct 2026, NZ review fix 6): no money amount on the page, no fee table: recorded as no rows without an AI call
          if (!hasFeeAmount(text)) { const res = await rec({ p_result: { rows: [], quotes_missing: 0, more_fee_pages: [], page_notes: "", skipped: "no_amount", model: it.model }, p_cost: 0 }); tally.no_amount = (tally.no_amount || 0) + 1; for (const [k, v] of Object.entries(res || {})) if (typeof v === "number") tally[k] = (tally[k] || 0) + v; return }
          const r = await cascadeFetch(ors.fetch, { models: (it as any).models, deadline: t0 + BUDGET_MS - 25000, service: "fee_reader", source_id: it.id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify(feeAiRequest(it.model, { provider: it.provider || "", country: it.country, url: it.url, notes: it.notes, profile: it.profile, findings: it.findings || [], courses: it.courses || [], course_page: it.course_page === true }, text, feeTokens)),
            signal: AbortSignal.timeout(90000) });
          const d = await r.json().catch(() => ({}));
          // v0.54.0 (W32): the answer now has a limit (reading.answer_tokens.fee_page; none was sent before, so the model's own applied); a cut
          // answer is named and no row of it is proposed; the call's cost is kept on the error
          const ans = readAnswer(d, "fee_page", feeTokens), c1 = ans.cost; cost += c1;
          if (!r.ok) throw readError(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`, c1);
          if (d?.model && !String(d.model).startsWith(sentModel(d, it.model))) throw readError(`returned model ${d.model}, not ${it.model}`, c1);
          if (!ans.ok) throw readError(ans.error, c1);
          const parsed = feeAiParsed(ans.a, text, new Set((it.courses || []).map((x: any) => String(x.id))));
          const res = await rec({ p_result: { ...parsed, model: String(d?.model || it.model) }, p_cost: c1 });
          for (const [k, v] of Object.entries(res || {})) if (typeof v === "number") tally[k] = (tally[k] || 0) + v;
        } catch (e) { await rec({ p_error: (e instanceof Error ? e.message : String(e)).slice(0, 400), p_cost: errorCost(e) }); tally.error = (tally.error || 0) + 1 }  // v0.54.0 (W32): cost recorded on a failed read
      });
      return j({ ok: true, mode, items: items.length, tally, cost_usd: cost, openrouter: ors.summary(), ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // v0.22.0 (14 Oct 2026, CF-247 v2.15.273, Platform Admin 10:41: "a job to enrich data for specific or multiple fields across uni or
    // countries using scraper and ai"): the AI step of the Enrich fields job. Stored course pages are read for the asked fields (each
    // value must quote the page), titles are classified (field of study, level), a university's campus names become one campus list,
    // and a provider's address is read from its stored contact page or, when the job allows the scraper, its home page read once.
    // The pinned central-pages model is used. The database checks every code again and applies only missing values.
    // v0.57.0 (CF-247 P1 provider descriptions, Platform Admin 2 Nov 2026 10:28): one provider's official About / Overview page, stored copy
    // first, then a pinned-model description whose every sentence quotes the page. The database validates, proposes to Layer 4 and admits
    // nothing by itself; this mode never writes a description.
    if (mode === "provider_description") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const descriptionLimit = Math.min(Number(body.limit || 3), 10);  // fixed: the setting's upper bound (batch.provider_description)
      // The lease names the reservation protocol this worker follows; the database gives no item to a worker that does not.
      const w: any = await rpc("svc_provider_description_lease_v1", { p_limit: descriptionLimit, p_cohort: body.cohort_id ? String(body.cohort_id) : null, p_protocol: DESCRIPTION_WORKER_PROTOCOL });
      const items: any[] = w?.items || [];
      if (!items.length) return j({ ok: true, mode, idle: true, reason: w?.reason || "nothing due", items: 0, worker: WORKER });
      const model = String(w.model || ""), pageChars = Number(w.page_chars) || 16000, minQuote = Number(w.min_quote_chars) || 20;
      // v0.69.0: the prompt from Settings (a version string and its text), or null for the built-in prompt v2
      const prompt = w.prompt && typeof w.prompt.system === "string" && w.prompt.system.trim().length >= 200 && w.prompt.version ? { version: String(w.prompt.version), system: String(w.prompt.system) } : null;  // fixed: the table's own minimum
      const buildRequest = (it: any, rec: any, page: string) => prompt ? promptRequest(model, prompt.system, String(it.provider || ""), String(rec.url || ""), page, maxTokens, w.length, ws["enrich.course_description_marketing_words"])
        : descriptionRequest(model, String(it.provider || ""), String(rec.url || ""), page, maxTokens, w.length, Number(w.verbatim_span_max_chars), ws["enrich.course_description_marketing_words"]);
      const patterns: string[] = (w.about_patterns || []).map(String);
      const maxTokens = wsNum(DESCRIPTION_ANSWER_KEY, 1500), ors = orStats(), out: any[] = [], tally: Record<string, number> = {};
      let cost = 0;
      const late = () => Date.now() - t0 > SOFT_STOP_MS;  // s1533: the worker soft stop (reading.worker_soft_stop_ms)
      let pricingLookup: Promise<any> | null = null;
      const modelPrices = () => pricingLookup ||= (async () => {
        tally.pricing_lookups = (tally.pricing_lookups || 0) + 1;
        try {
          const response = await ors.fetch("https://openrouter.ai/api/v1/models", { method: "GET", headers: { authorization: `Bearer ${key}` }, signal: AbortSignal.timeout(15000) }); // fixed: read-only pricing API time-out.
          return response.ok ? await response.json().catch(() => null) : null;
        } catch { return null }
      })();
      const readStoredCopy = async (path: string) => {
        const { data, error } = await c.storage.from("evidence").download(path); if (error || !data) throw Error(error?.message || "stored copy missing");
        const buf = new Uint8Array(await data.arrayBuffer());
        if (buf[0] === 0x1f && buf[1] === 0x8b) return await new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream("gzip"))).text();
        return new TextDecoder().decode(buf);
      };
      // a page on the provider's own hosts: direct first (robots.txt respected); Firecrawl only when the site refuses or the page is too thin
      const acquireDirect = w.acquire_direct === true, acquireFc = w.acquire_firecrawl === true;  // off until the pilot cost is approved (Decision 7)
      // the pilot's hard Firecrawl ceiling (pdesc.firecrawl_reads_max, less the reads already made): never more reads than the database allows
      let fcLeft = Math.max(0, Math.floor(Number(w.firecrawl_left) || 0)); const fcBy = new Map<string, number>();
      const descFc = new Map<string, any>();  // v0.99.0: the accepted Firecrawl read of each item, for keepFormats after its record
      const readPage = async (url: string, it: any) => {
        const d1 = await readDirect(url);
        if (d1.status === "read") return { ok: true, html: d1.html, via: "direct", http: d1.http, url: d1.finalUrl };
        if (d1.status === "robots_disallowed") return { ok: false, why: "robots_disallowed", http: d1.http };
        if (d1.status !== "blocked" && d1.status !== "too_thin") return { ok: false, why: d1.status, http: d1.http };
        if (!acquireFc) return { ok: false, why: `${d1.status}; Firecrawl off`, http: d1.http };
        if (fcLeft <= 0) return { ok: false, why: `${d1.status}; Firecrawl ceiling reached`, http: d1.http };
        fcLeft -= 1; fcBy.set(String(it.item_id), (fcBy.get(String(it.item_id)) || 0) + 1);
        if (it.on_demand === true) {
          // v0.69.0: Fill description (an operator asked): the daily shares do not apply; the account's monthly limit and credit reserve still do
          const g = await useFcWhy("provider_description_on_demand", it.provider_id, url, true);
          if (!g.ok) return { ok: false, why: String(g.why), http: d1.http, retry: true };
        } else {
        const g = await useFcWhy("provider_description", it.provider_id, url, true);
        if (!g.ok) return { ok: false, why: String(g.why), http: d1.http, retry: true };
        }
        // v0.94.0 (R7): through the one client; an about page rendered with a 4xx/5xx status is not a read
        const sc = await fcx.scrape(scrapeBody(url, { read_formats: ["rawHtml"], read_proxy: FC_PROXY }, String(it.country || "")), { use_case: "provider_description", provider_id: it.provider_id, fresh: it.on_demand === true }, { timeoutMs: 90000 });  // fixed: API time-out
        if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
        const d = sc.d;
        const extra = Math.max(0, Number(d?.data?.metadata?.creditsUsed ?? d?.creditsUsed ?? 1) - 1);
        if (extra > 0) await rpc("svc_coverage_usage", { p_units: extra, p_purpose: it.on_demand === true ? "provider_description_on_demand" : "provider_description", p_provider_id: it.provider_id, p_url: url });
        const html = sc.html, http = Number(sc.page_status ?? sc.http);
        if (sc.accepted && html.length >= 200) descFc.set(String(it.item_id), sc);  // v0.99.0: its other formats are kept once the page is recorded
        return sc.accepted && html.length >= 200 ? { ok: true, html, via: "firecrawl", http, url: sc.finalUrl || url } : { ok: false, why: String(d?.error || (sc.soft_error ? `page status ${sc.page_status}` : "no content")), http, retry: true };
      };
      await pool(items, 2, async (it: any) => {
        const base = { item_id: it.item_id, model, prompt_version: prompt ? prompt.version : DESCRIPTION_PROMPT_VERSION, worker: WORKER.slice(0, 60) };
        if (late()) { out.push({ ...base, retry: true, reason: "time budget" }); return }
        const hosts: string[] = (it.hosts || []).map(String);
        let html = "", rec: any = {};
        try {
          // 1 reuse: the stored copy of the provider's own About page
          if (it.stored?.storage_path) {
            html = await readStoredCopy(String(it.stored.storage_path));
            rec = { stored_evidence_id: it.stored.evidence_id, url: it.stored.url };
            tally.stored = (tally.stored || 0) + 1;
          } else {
            if (!acquireDirect) { out.push({ ...base, retry: true, reason: "no stored copy and acquisition is off" }); return }
            // 2 discover: the About page the central page finder suggested, else the About / Overview link of the home page, on the provider's own hosts only
            const pageRule = w.page_rule || {};  // v0.58.0: the page rule's lists (settings), the same rule as the database
            const suggested: string[] = (it.candidates || []).map(String).filter((u: string) => aboutPageCheck(u, hosts, patterns, pageRule).ok);
            if (!it.website && !suggested.length) { out.push({ ...base, rule: "no_website", reason: "the provider has no website" }); return }
            // the site's own home page (a website held as a section, such as /international, is read from its origin)
            let target = suggested[0] || "";
            if (!target) {
              let home: string; try { home = new URL(/^https?:/i.test(it.website) ? String(it.website) : "https://" + it.website).origin + "/" } catch { out.push({ ...base, rule: "no_website", reason: "the website address cannot be read" }); return }
              const h = await readPage(home, it);
              if (!h.ok) { out.push(h.retry ? { ...base, retry: true, reason: `home page not read: ${h.why}` } : { ...base, rule: h.why === "robots_disallowed" ? "robots_disallowed" : "home_not_read", reason: `home page not read: ${h.why}` }); return }
              if (!ownHost(new URL(h.url || home).hostname, hosts)) { out.push({ ...base, rule: "wrong_host", reason: "The home page redirected away from the approved provider hosts." }); return }
              const links = aboutLinks(h.html, h.url || home, hosts, patterns, pageRule);
              if (!links.length) { out.push({ ...base, rule: "no_about_page", reason: "no About or Overview link on the home page" }); return }
              target = links[0].url;
            }
            const tc = aboutPageCheck(target, hosts, patterns, pageRule);
            if (!tc.ok) { out.push({ ...base, rule: tc.rule, reason: "the page found is not the provider's own About or Overview page" }); return }
            // 3 acquire: the About page, stored gzipped as evidence
            const a = await readPage(target, it);
            if (!a.ok) { out.push(a.retry ? { ...base, retry: true, reason: `About page not read: ${a.why}` } : { ...base, rule: a.why === "robots_disallowed" ? "robots_disallowed" : "about_not_read", reason: `About page not read: ${a.why}` }); return }
            const finalUrl = String(a.url || target), finalCheck = aboutPageCheck(finalUrl, hosts, patterns, pageRule);
            if (!finalCheck.ok) { out.push({ ...base, rule: finalCheck.rule, reason: "The final About-page address after redirects is not an approved institutional source.", fetch: { status: "refused", url: finalUrl } }); return }
            html = a.html;
            const sha = await sha256(new TextEncoder().encode(html));
            const path = `layer2/${it.country || "XX"}/provider-description/${it.provider_id}/${sha}.html.gz`;
            const up = await c.storage.from("evidence").upload(path, await gzip(html), { contentType: "application/gzip", upsert: true });
            if (up.error) { out.push({ ...base, retry: true, reason: "storage: " + up.error.message }); return }
            rec = { fetch: { status: "read", via: a.via, url: finalUrl, http: a.http, storage_path: path, sha256: sha, mime: "text/html" }, url: finalUrl };
            tally[a.via] = (tally[a.via] || 0) + 1;
          }
          // 4 extract: the pinned model; every sentence with the page's exact words
          const page = descriptionPageText(html, pageChars);
          const sourceCheck = aboutPageCheck(String(rec.url || ""), hosts, patterns, w.page_rule || {});
          if (!sourceCheck.ok) { out.push({ ...base, ...rec, rule: sourceCheck.rule, reason: "The stored source is not an approved About or Overview page." }); return }
          // v0.59.13: the strict proof first; when it fails, the registry evidence (the page is on the provider's own verified host, the headings name the provider or a registry abbreviation and nothing else)
          const proofTrace: IdentityTrace = {};  // v0.63.0: filled by the proof while it runs; diagnostics only
          const identity = descriptionSourceIdentity(html, page, Array.isArray(it.identity_names) ? it.identity_names.map(String) : [String(it.provider || "")], { url: String(rec.url || ""), hosts }, proofTrace);
          rec.identity_check = { ...identity, reader_behavior_version: "provider-description-source-guard-v5" };
          if (!identity.ok) rec.identity_check.seen = { ...descriptionIdentitySeen(html), proof: proofTrace };  // v0.62.0: a failed proof also records what the page showed it (checks.identity.seen); which pages pass is unchanged
          if (!identity.ok) { out.push({ ...base, ...rec, rule: identity.rule, reason: "The page does not prove the provider's current full institutional identity; no AI call was made." }); return }
          if (!prompt && (!Number.isInteger(Number(w.verbatim_span_max_chars)) || Number(w.verbatim_span_max_chars) < 1)) { out.push({ ...base, ...rec, rule: "invalid_verbatim_limit", reason: "The governed quotation-copy limit is unavailable; no AI call was made." }); return }
          const request = buildRequest(it, rec, page);
          const quote = descriptionCostQuote(request, await modelPrices());
          if (!quote.ok) { out.push({ ...base, ...rec, rule: quote.reason, reason: "The exact approved model has no verified non-negative pricing bound; no AI call was made." }); return }
          const reservation = await rpc("svc_provider_description_reserve_v1", { p_item: String(it.item_id), p_model: model, p_max_cost: quote.max_cost_usd, p_source_hash: String(rec.fetch?.sha256 || it.stored?.content_hash || "") || null });
          rec.ai_reservation = { ...quote, quote_source: "https://openrouter.ai/api/v1/models", quoted_at: new Date().toISOString(), reservation };
          if (reservation?.ok !== true) { out.push({ ...base, ...rec, rule: String(reservation?.reason || "ai_budget_refused"), reason: "The existing governed AI budget refused the conservative per-call reservation; no AI call was made." }); return }
          rec.cost_known = false; // Unknown charges retain their reservation until reconciled; a timeout is never assumed free.
          rec.ai_call_started = true;
          tally.ai_calls = (tally.ai_calls || 0) + 1;
          const r = await cascadeFetch(ors.fetch, { service: "provider_description" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify({ ...request, provider: { ...request.provider, max_price: quote.provider_max_price } }), signal: AbortSignal.timeout(60000) });  // fixed: API time-out of one call
          const d = await r.json().catch(() => ({}));
          rec.cost_known = d?.usage?.cost != null && String(d.usage.cost).trim() !== "" && Number.isFinite(Number(d.usage.cost)) && Number(d.usage.cost) >= 0;
          const ans = descriptionAnswer(d, maxTokens); cost += ans.cost;
          if (!r.ok) { out.push({ ...base, ...rec, error: `HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`, cost: ans.cost }); return }
          if (d?.model && !String(d.model).startsWith(model)) { out.push({ ...base, ...rec, error: `returned model ${d.model}, not ${model}`, cost: ans.cost }); return }  // pinned: no other model's answer is used
          if (!ans.ok) { out.push({ ...base, ...rec, error: ans.error, cost: ans.cost }); return }
          if (prompt) {
            // v0.69.0: the prompt carries the wording; every passage is checked against the page here and the database applies the prompt profile
            out.push({ ...base, ...rec, answer: promptSentences(ans.a, page, minQuote), cost: ans.cost });
            tally.read = (tally.read || 0) + 1; tally.prompt = (tally.prompt || 0) + 1;
            return;
          }
          const claimCheck = descriptionClaimCheck(ans.a, Number(w.verbatim_span_max_chars));
          // v0.60.0: a copied sentence (verbatim_passage) is not a reason to hold the whole answer; the database leaves that sentence out and keeps the rest. Any other failure still holds it.
          if (!claimCheck.ok && claimCheck.rule !== "verbatim_passage") { out.push({ ...base, ...rec, answer: providerDescriptionSentences(ans.a, page, minQuote, { fragments: Number(ws["reading.provider_quote_fragments_on"]) >= 1 }), quality_hold: claimCheck, cost: ans.cost }); return }
          // 5 the quotes are checked against the page here; the database repeats every other check
          out.push({ ...base, ...rec, answer: providerDescriptionSentences(ans.a, page, minQuote, { fragments: Number(ws["reading.provider_quote_fragments_on"]) >= 1 }), cost: ans.cost });
          tally.read = (tally.read || 0) + 1;
        } catch (e) { out.push({ ...base, ...rec, error: (e instanceof Error ? e.message : String(e)).slice(0, 300), cost: errorCost(e) }); tally.error = (tally.error || 0) + 1 }
      });
      for (const o of out) o.fc_reads = fcBy.get(String(o.item_id)) || 0;  // each Firecrawl read is counted against the ceiling
      // v0.61.0: one record call for each item, so one slow item cannot roll back the others' ai_calls, cost and reservation settle; a failed item is tried once more (the next fire settles what is still left)
      const recorded: Record<string, number> = {}, recordErrors: string[] = [];
      for (const o of out) {
        let done = false, last = "";
        for (let attempt = 0; attempt < 2 && !done; attempt++) {  // fixed: one retry of a failed record
          try {
            const part: any = await rpc("svc_provider_description_record", { p_results: noNul([o]) });
            for (const [k, v] of Object.entries(part || {})) recorded[k] = (recorded[k] || 0) + Number(v || 0);
            done = true;
            if (o.fetch?.via === "firecrawl" && o.fetch?.storage_path) await keepFormats(String(o.fetch.storage_path), descFc.get(String(o.item_id)));  // v0.99.0
          } catch (e) { last = (e instanceof Error ? e.message : String(e)).slice(0, 200) }
        }
        if (!done) recordErrors.push(`${String(o.item_id)}: ${last}`);
      }
      return j({ ok: recordErrors.length === 0, mode, model, items: items.length, tally, recorded, ...(recordErrors.length ? { record_errors: recordErrors } : {}), cost_usd: cost, openrouter: ors.summary(), ms: Date.now() - t0, worker: WORKER }, recordErrors.length ? 500 : 200);
    }
    if (mode === "enrich_ai") {
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      // v1.0.31 (s788): a claim refused because the database was busy is a structured, retryable status, not an uncaught 500 (no item was leased)
      let w: any;
      try { w = await rpc("svc_enrich_ai_next", { p_limit: Math.min(Number(body.limit || 12), 40) }) }
      catch (e) {
        const msg = e instanceof Error ? e.message : String(e);
        if (BUSY_DB.test(msg)) return j({ ok: false, mode, status: "busy", retry: true, error: msg.slice(0, 200), worker: WORKER }, 503);
        throw e;
      }
      // v0.85.0: the description, the entry requirements and the other fields each have their own route (w.routes); w.model is kept for a database
      // that does not hand out routes yet
      const routes: any = w?.routes || {};
      const model = String(routes.course_other_fields?.model || w?.model || ""), descModel = String(routes.course_description?.model || w?.model || ""), askModels = new Set<string>(), out: any[] = []; const tally: Record<string, number> = {}; let cost = 0; const ors = orStats();
      const on = (page: string, q: string) => { const fq = flat(q); return fq.length >= 4 && flat(page).includes(fq) };
      // v0.54.0 (CF-247 decision W32): the answer limit of each read is a setting (reading.answer_tokens.<read>, answer.ts; it was a fixed
      // 2,000 tokens here). A cut answer (finish_reason length, or not JSON at the limit) is held_partial: output_truncated and never parsed,
      // and the cost of every call is carried on its error so the failed items record it (it was lost: cost_usd 0 on every cut read).
      const ASK_READ: Record<string, ReadType> = { course_fields: "course_fields", titles: "course_titles", campus_regions: "campus_regions", campus_list: "campus_lists", address: "provider_address" };
      const ask = async (system: string, user: string, name: string, schema: unknown, mdl: string = model) => {
        const read = ASK_READ[name] || "course_fields", maxTokens = answerLimit(ws, read);
        const r = await cascadeFetch(ors.fetch, { models: mdl === model ? routes.course_other_fields?.models : null, deadline: t0 + BUDGET_MS - 25000, service: mdl === descModel && mdl !== model ? "course_description" : "course_other_fields" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
          body: JSON.stringify({ model: mdl, temperature: 0, max_tokens: maxTokens, provider: { data_collection: "deny", require_parameters: true }, response_format: { type: "json_schema", json_schema: { name, strict: true, schema } },
            messages: [{ role: "system", content: system }, { role: "user", content: user }] }), signal: AbortSignal.timeout(60000) });  // fixed: API time-out of one call
        const d = await r.json().catch(() => ({}));
        const ans = readAnswer(d, read, maxTokens, name); cost += ans.cost;
        if (!r.ok) throw readError(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`, ans.cost);
        if (d?.model && !String(d.model).startsWith(sentModel(d, mdl))) throw readError(`returned model ${d.model}, not ${mdl}`, ans.cost);
        if (!ans.ok) throw readError(ans.error, ans.cost);
        askModels.add(sentModel(d, mdl)); return { a: ans.a, cost: ans.cost };
      };
      // v0.49.0 (28 Oct 2026, Track C Step B B1): a course's academic entry requirements with the pinned entry model.
      // Rows keep the page's exact words; a row whose quote is not on the page is dropped here; the database applies the B1 rules
      // (basis printed with a score, band printed, no English test, audience from the quote) and proposes the rows for a person.
      // v0.53.0 (29 Oct 2026, CF-247 AER decision W29): the page is read in bounded slices (course-entry.ts). The answer limit was a fixed 2,000
      // tokens here, and three Monash pages with long per-country minimum lists were cut mid-answer ("Unterminated string in JSON"); a page
      // is now read whole or held, every slice answered whole or the read held (held_partial, retried by the database within its tries),
      // and the cost of every call made is recorded, also when the read fails.
      const ENTRY_PROMPT = COURSE_ENTRY_PROMPT_VERSION;
      // v0.59.4 (CF-247 Workstream C): a course's description and application deadline on the stored page only
      // v0.72.0 (12 Nov 2026, CF-247 F-CDESC, Admin PR #430): the description has its OWN call with the pinned prompt cdesc-source-grounded-v1 over the
      // page's numbered source spans (course-text.ts cdesc*); the deadline keeps prompt course-text-v2 in its own call. The length re-ask is retired.
      const textRead = async (pg: any, raw: string, items: any[]) => {
        const page = courseTextPage(raw, PAGE_CHARS), maxTokens = courseTextAnswerLimit(ws);
        const askText = async (req: unknown, service = "course_other_fields", models?: unknown) => {  // v1.0.4: models given for the description's quality retry
          const r = await cascadeFetch(ors.fetch, { models: models ?? ((req as any)?.model === descModel ? routes.course_description?.models : routes.course_other_fields?.models), deadline: t0 + BUDGET_MS - 25000, service }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify(req), signal: AbortSignal.timeout(60000) });  // fixed: API time-out of one call
          const d = await r.json().catch((e) => ({ unreadable: e instanceof Error ? e.message : String(e) }));
          const a = courseTextAnswer(d, maxTokens); cost += a.cost;
          if (!r.ok) throw readError(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`, a.cost);
          if (d?.model && !String(d.model).startsWith(sentModel(d, String((req as any)?.model || model)))) throw readError(`returned model ${d.model}, not ${model}`, a.cost);  // pinned: no other model's answer is used
          if (!a.ok) throw readError(a.error, a.cost);
          return Object.assign(a, { model: sentModel(d, String((req as any)?.model || model)) });
        };
        const descIt = items.filter((x: any) => String(x.field) === "description"), dlIt = items.filter((x: any) => String(x.field) === "deadline");
        // a failed call fails only its own items (the other call still records)
        if (descIt.length) {
          try {
            const spans = cdescSpans(page, wsNum("enrich.course_description_min_quote_chars", 20));
            const reach = { reachShare: wsNum("enrich.course_description_claim_reach_share", 0.5), reachMinWords: wsNum("enrich.course_description_claim_reach_min_words", 2) };
            let ans: any = await askText(cdescRequest(descModel, cdescUser({ course_id: String(pg.course_id), title: pg.title, provider: pg.provider, study_level: pg.level ?? null, official_course_id: pg.code ?? null, source_url: pg.url ?? null }, spans), maxTokens), "course_description");
            let used = String(ans.model || descModel), costAll = Number(ans.cost || 0);
            // v1.0.4 (Platform Admin 15 Nov 2026 15:14): an answer of the route's first model that the database's own description check would hold
            // (public.svc_course_description_check_v1, the check security.enrich_course_text_record_v1 applies; "not stated" is an answer, not a fault)
            // is asked once more of the next model of the course_description cascade; the second answer is kept only when it passes, otherwise the first
            // is recorded as before. Both costs go with the item. No model is added: the cascade is the route's, as security.ai_route_v1 hands it out.
            const descModels = (Array.isArray(routes.course_description?.models) ? routes.course_description.models : []).map((m: any) => String(m?.model_identifier || m || "")).filter(Boolean);
            const nextModel = descModels.length > 1 && used === descModels[0] ? descModels[1] : "";
            if (nextModel) {
              const v1 = cdescValue(ans.a, spans, String(pg.course_id), reach);
              const chk1: any = v1.reason ? null : await rpc("svc_course_description_check_v1", { p_course: pg.course_id, p_value: v1.value }).catch(() => null);
              // v1.0.5 (Platform Admin 16 Nov 2026 12:36, "smart retry gate"): the next model is asked only when the first answer's check fails for a rule
              // in enrich.cdesc_retry_rules (quote or identity grounding); a copied, structural, length or opener hold is the prompt's, not the model's,
              // and is recorded as it is. An empty or unreadable list keeps the default.
              const retryRules = (() => { const v = ws["enrich.cdesc_retry_rules"]; const l = Array.isArray(v) ? v.map((x: unknown) => String(x)).filter(Boolean) : []; return l.length ? l : ["quote_not_on_page", "identity_margin_thin"] })();
              const rule1 = chk1 && chk1.ok === false ? String(chk1.rule || "") : "";
              if (rule1 && rule1 !== "not_stated" && !retryRules.includes(rule1)) tally.desc_quality_retry_skipped = (tally.desc_quality_retry_skipped || 0) + 1;
              if (rule1 && rule1 !== "not_stated" && retryRules.includes(rule1)) {
                tally.desc_quality_retry = (tally.desc_quality_retry || 0) + 1;
                try {
                  const ans2: any = await askText(cdescRequest(nextModel, cdescUser({ course_id: String(pg.course_id), title: pg.title, provider: pg.provider, study_level: pg.level ?? null, official_course_id: pg.code ?? null, source_url: pg.url ?? null }, spans), maxTokens), "course_description", descModels.slice(1));
                  costAll += Number(ans2.cost || 0);
                  const v2 = cdescValue(ans2.a, spans, String(pg.course_id), reach);
                  const chk2: any = v2.reason ? null : await rpc("svc_course_description_check_v1", { p_course: pg.course_id, p_value: v2.value }).catch(() => null);
                  if (chk2 && chk2.ok === true) { ans = ans2; used = String(ans2.model || nextModel); tally.desc_quality_retry_passed = (tally.desc_quality_retry_passed || 0) + 1 }
                } catch (e) { if (isKeyLimit(e)) throw e; tally.desc_quality_retry_error = (tally.desc_quality_retry_error || 0) + 1 }
              }
            }
            out.push(...cdescResults(ans.a, spans, String(pg.course_id), descIt, { model: used, worker: WORKER.slice(0, 40), cost: costAll }, reach));
          } catch (e) { fail(descIt.map((x: any) => Number(x.item_id)), e) }
        }
        if (dlIt.length) {
          try {
            const ans = await askText(courseTextRequest(model, courseTextUser(pg.provider, pg.title, ["deadline"], page, courseTextLength(ws)), ["deadline"], maxTokens));
            out.push(...courseTextResults(ans.a, page, dlIt, { model: String((ans as any).model || model), worker: WORKER.slice(0, 40), cost: ans.cost }));
          } catch (e) { fail(dlIt.map((x: any) => Number(x.item_id)), e) }
        }
        tally.course_text = (tally.course_text || 0) + items.length;
      };
      const entryCall = async (user: string, mdl: string, maxTokens: number) => {
        const r = await cascadeFetch(ors.fetch, { models: routes.course_entry_requirements?.models, deadline: t0 + BUDGET_MS - 25000, service: "course_entry_requirements" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
          body: JSON.stringify(courseEntryRequest(mdl, user, maxTokens)), signal: AbortSignal.timeout(90000) });  // fixed: API time-out of one call
        const d = await r.json().catch((e) => ({ unreadable: e instanceof Error ? e.message : String(e) }));
        const c1 = Number(d?.usage?.cost || 0); cost += c1;
        if (!r.ok) throw Object.assign(Error(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 200)}`), { cost: c1 });
        if (d?.model && !String(d.model).startsWith(sentModel(d, mdl))) throw Object.assign(Error(`returned model ${d.model}, not ${mdl}`), { cost: c1 });  // pinned: no other model's answer is used
        return { d, cost: c1, model: sentModel(d, mdl) };
      };
      const entryRead = async (pg: any, raw: string, items: any[]) => {
        const em = String(w?.entry?.model || ""), chars = Number(w?.entry?.page_chars || 0);
        if (!em || !chars) { for (const x of items) out.push({ item_id: Number(x.item_id), error: "the entry model or page size is not set" }); return }
        // v0.49.1: the whole page text without navigation, header and footer (not only <main>); v0.53.0: never cut (the plan holds a longer page)
        const di = pageDataItems(raw), text = (di ? `Page data fields:\n${di}\n\n` : "") + htmlToText(raw.replace(/<(nav|header|footer)\b[\s\S]*?<\/\1>/gi, " "));
        const overlap = Number(ws["enrich.course_entry_slice_overlap_chars"]), ein = entryInputOf(raw, di, text);  // s1125: the selected sections, or the whole text
        tally[ein.input.sent === "sections" ? "entry_sections" : "entry_whole"] = (tally[ein.input.sent === "sections" ? "entry_sections" : "entry_whole"] || 0) + items.length;
        const plan = courseEntryPlan(ein.text, { pageChars: chars, sliceChars: wsNum("enrich.course_entry_slice_chars", 12000), maxSlices: wsNum("enrich.course_entry_max_slices", 10),
          overlapChars: Number.isFinite(overlap) && overlap >= 0 ? overlap : 600 });
        if (!plan.ok) {  // held before any AI call: nothing spent
          for (const x of items) out.push({ item_id: Number(x.item_id), error: `held_partial: ${plan.reason}`.slice(0, 300), cost: 0 });
          tally.entry_held = (tally.entry_held || 0) + items.length; return;
        }
        const n = plan.slices.length, maxTokens = wsNum("enrich.course_entry_max_tokens", 8000);
        // v0.59.11 (8 Nov 2026, CF-247 AER reader quality): the longest quote kept (enrich.course_entry_quote_chars, never above the 300-character column), a quote joined
        // from fragments proven fragment by fragment (switch reading.course_quote_fragments_on, ships off; each at least reading.course_entry_fragment_min_chars)
        const quoteOpts = { quoteChars: Math.min(300, wsNum("enrich.course_entry_quote_chars", 300)), fragments: Number(ws["reading.course_quote_fragments_on"]) >= 1,  // fixed: catalogue.course_entry_requirements.quote is at most 300 characters
                            minFragment: wsNum("reading.course_entry_fragment_min_chars", 6), nonRequirement: entryNonRequirementPatterns(ws["entry.nonrequirement_patterns"]) };  // s1491
        const outcomes: (CourseSliceOutcome | undefined)[] = new Array(n); const used = new Set<string>();  // the models that answered the slices
        let stop = false;  // a failed slice stops the slices not yet started (the read is held whole anyway)
        await pool(plan.slices, Math.max(1, Math.min(wsNum("enrich.course_entry_slice_concurrency", 4), 12)), async (s) => {  // fixed: the setting's upper bound (enrich.course_entry_slice_concurrency)
          if (stop) return;
          if (late()) { outcomes[s.index] = { index: s.index, ok: false, error: `time budget before slice ${s.index + 1} of ${n}`, cost: 0 }; stop = true; return }
          try {
            const { d, cost: c1, model: m1 } = await entryCall(courseEntryUser(pg.provider, pg.title, s, n, plan.page_chars), em, maxTokens); used.add(m1);
            const ans = courseEntryAnswer(d, s.index, n);
            outcomes[s.index] = ans.ok ? { index: s.index, ok: true, ...courseEntrySliceRows(ans.a, s.text, quoteOpts), cost: c1 } : { index: s.index, ok: false, error: ans.error, cost: c1 };
          } catch (e) { outcomes[s.index] = { index: s.index, ok: false, error: `slice ${s.index + 1} of ${n}: ${e instanceof Error ? e.message : String(e)}`.slice(0, 200), cost: Number((e as any)?.cost || 0) } }
          if (!outcomes[s.index]?.ok) stop = true;
        });
        const m = courseEntryMerge(plan.slices, outcomes, plan.page_chars);
        if (!m.complete) {
          for (const x of items) out.push({ item_id: Number(x.item_id), error: `held_partial: ${m.reason}`.slice(0, 300), cost: m.cost / items.length });
          tally.entry_held = (tally.entry_held || 0) + items.length; return;
        }
        const { rows, dropped } = m;
        for (const x of items) out.push({ item_id: Number(x.item_id), value: { rows, dropped, coverage: m.coverage, input: ein.input }, quote: rows[0]?.quote ?? null, model: used.size ? [...used].join("+") : em, worker: WORKER.slice(0, 40), prompt_version: ENTRY_PROMPT,
          reason: rows.length ? null : dropped.length ? "no quoted requirement was on the page" : "the page does not state it", cost: m.cost / items.length });
        tally.entry = (tally.entry || 0) + items.length;
      };
      // v0.54.0 (W32): a failed read records its cost, shared over its items
      const fail = (ids: number[], e: unknown) => { const c1 = errorCost(e) / Math.max(1, ids.length); for (const id of ids) out.push({ item_id: id, error: (e instanceof Error ? e.message : String(e)).slice(0, 300), cost: c1 }); tally.error = (tally.error || 0) + ids.length; if (/output_truncated/.test(String((e as any)?.message || ""))) tally.held_partial = (tally.held_partial || 0) + ids.length };
      const late = () => Date.now() - t0 > SOFT_STOP_MS;  // s1533: the worker soft stop (reading.worker_soft_stop_ms)
      const strOrNull = { type: ["string", "null"] };
      // v0.23.0 (v2.15.275): how much page text the AI reads and titles per call are settings (Settings › Pipeline settings)
      const PAGE_CHARS = wsNum("enrich.page_chars", 24000), TITLE_BATCH = wsNum("enrich.title_batch", 20);
      // v0.87.0 (CF-247 Lean AI Input Phase 1, Platform Admin 13 Nov 2026 22:51; admin docs/platform/LEAN-AI-INPUT-PHASE0-BASELINE-2026-11-13.md §4): each
      // course-page read is observed (lean-input.ts): the source text length, what is sent, whether and where it is cut, the high-recall preflight on
      // the text sent and on the whole page, the sent-input hash and fingerprint. Shadow only: no request, skip, value or admission changes.
      // Rows go to public.svc_ai_input_observe_v1 at the end of the call; a failure to observe never fails a read. Off with reading.input_observe_on 0.
      // v0.92.0: the switch is read as a switch (0 is off); before, wsNum turned a 0 into the default 1
      const OBSERVE = wsOn("reading.input_observe_on", 1), observed: any[] = [];
      // v0.92.0 (CF-247 Lean AI Input Phase 1b step 2, admin docs/platform/LEAN-AI-INPUT-PHASE1B-SECTION-SELECTION-DESIGN.md §5.2): shadow selection.
      // Each observed read also records what the section selector (lean-sections.ts, over aer-v2.ts lean-blocks-v1) would send for its field: the
      // block count, characters, block ids, whether it fell back to the whole page, the preflight on the selection and the selection's SHA-256.
      // The request sent is unchanged. Off with reading.selection_shadow_on 0.
      // A page whose structured text is longer than reading.selection_shadow_max_chars is not shadowed (recorded as skipped), so the shadow's CPU
      // time stays bounded inside a paid read (the offline check hit the edge CPU limit on large fee pages); sel_ms records what the shadow took.
      const SEL_SHADOW = wsOn("reading.selection_shadow_on", 1), SEL_MAX = wsNum("reading.selection_shadow_max_chars", 200000);
      const shadowSel = async (ab: any, f: string) => {
        const t1 = Date.now(), s = selectSections(ab, f, SEC_OPT);
        return { selector: LEAN_SECTIONS, sel_input: BLOCK_INPUT, sel_blocks: s.blocks, sel_chars: s.chars, sel_no_selection: s.no_selection,
          sel_block_ids: s.block_ids.slice(0, 400),  // fixed: the recorded id list's length, a storage bound
          preflight_selection: s.signal, sel_sha256: await sha256Hex(s.text), sel_ms: Date.now() - t1 };
      };
      const observeReads = async (pg: any, raw: string, data: string) => {
        const lean = leanText(raw), sourceSha = await sha256Hex(raw), stripped = raw.replace(/<(nav|header|footer)\b[\s\S]*?<\/\1>/gi, " ");
        const fieldsSrc = (data ? `Page data fields:\n${data}\n\n` : "") + mainText(raw), textSrc = courseTextPage(raw, Number.MAX_SAFE_INTEGER);
        const di = pageDataItems(raw), entrySrc = (di ? `Page data fields:\n${di}\n\n` : "") + htmlToText(stripped), entryChars = Number(w?.entry?.page_chars || 0) || null;
        const big = SEL_SHADOW && lean.text.length > SEL_MAX, t1 = Date.now(), ab = SEL_SHADOW && !big ? aerV3Blocks(lean, di) : null, blocksMs = Date.now() - t1;
        const fieldsWant = (pg.items || []).map((x: any) => String(x.field)).filter((f: string) => f !== "entry_requirements" && !(COURSE_TEXT_FIELDS as readonly string[]).includes(f)).sort().join(",");
        for (const x of pg.items || []) {
          const f = String(x.field);
          const o = f === "entry_requirements" ? { read: "course_entry", src: entrySrc, sent: entryChars && entrySrc.length > entryChars ? "" : entrySrc, limit: entryChars, prompt: COURSE_ENTRY_PROMPT_VERSION, model: String(w?.entry?.model || ""), schema: "course_entry" }
            : f === "description" ? { read: "course_description", src: textSrc, sent: courseTextPage(raw, PAGE_CHARS), limit: PAGE_CHARS, prompt: CDESC_PROMPT_VERSION, model: descModel, schema: "cdesc" }  // v0.88.0: the description route's model (#1128), as the read sends it
            : f === "deadline" ? { read: "course_deadline", src: textSrc, sent: courseTextPage(raw, PAGE_CHARS), limit: PAGE_CHARS, prompt: COURSE_TEXT_PROMPT_VERSION, model, schema: "course_text:deadline" }
            : { read: "course_fields", src: fieldsSrc, sent: fieldsSrc.slice(0, PAGE_CHARS), limit: PAGE_CHARS, prompt: `course-fields@${WORKER}`, model, schema: `course_fields:${fieldsWant}` };
          const obs = await observation({ read: o.read, field: f, item_id: Number(x.item_id), course_id: pg.course_id ?? null, storage_path: pg.storage_path ?? null, source_text: o.src,
            sent_text: o.sent, limit_chars: o.limit, lean, prompt_key: o.prompt, model: o.model, schema_key: o.schema, worker: WORKER }, sourceSha);
          observed.push(ab ? { ...obs, ...(await shadowSel(ab, f).then((x) => ({ ...x, sel_ms: x.sel_ms + blocksMs })).catch(() => ({}))) }
            : big ? { ...obs, selector: `${LEAN_SECTIONS}:skipped-size` } : obs);  // shadow only: a selector failure records no selection
        }
      };
      // v0.22.1: stored copies are gzip (course pages) or plain (contact page snapshots); read either
      const readStored = (path: string) => readEvidenceCopy(c, path);  // v0.79.0: the same loader, shared with mode aer_v2_shadow
      // 1 stored course pages: one call per course for the fields it still needs
      // v0.43.0: pages read at once is a setting (enrich.ai_pages_at_once), sent by the database
      await pool(w?.pages || [], Math.max(1, Math.min(Number(body.concurrency || 3), 12)), async (pg: any) => {  // fixed: the setting's upper bound
        const ids = (pg.items || []).map((x: any) => Number(x.item_id));
        if (late()) { for (const id of ids) out.push({ item_id: id, retry: true, reason: "time budget" }); return }
        try {
          // v0.42.3 (23 Oct 2026, Auckland diplomas read with no campus): the page's labelled data items come first, then its main text
          const raw = await readStored(pg.storage_path), data = pageDataItems(raw);
          if (OBSERVE) await observeReads(pg, raw, data).catch(() => {});  // shadow only: never fails or changes the read
          // v0.49.0: entry requirements are read in their own call; the other fields as before
          const entryIt = (pg.items || []).filter((x: any) => String(x.field) === "entry_requirements");
          if (entryIt.length) {
            await entryRead(pg, raw, entryIt);
            pg.items = (pg.items || []).filter((x: any) => String(x.field) !== "entry_requirements");
            if (!pg.items.length) { tally.pages = (tally.pages || 0) + 1; return }
          }
          // v0.59.4: description and deadline in their own call; a failed call fails only these items
          const textIt = (pg.items || []).filter((x: any) => (COURSE_TEXT_FIELDS as readonly string[]).includes(String(x.field)));
          if (textIt.length) {
            try { await textRead(pg, raw, textIt) } catch (e) { fail(textIt.map((x: any) => Number(x.item_id)), e) }
            pg.items = (pg.items || []).filter((x: any) => !(COURSE_TEXT_FIELDS as readonly string[]).includes(String(x.field)));
            if (!pg.items.length) { tally.pages = (tally.pages || 0) + 1; return }
          }
          const md = await storedMarkdown(pg.storage_path);  // v1.0.0: the stored markdown of the page when kept and switched on; quotes are checked on the same text
          const page = ((data ? `Page data fields:\n${data}\n\n` : "") + (md ? leanTextFromMarkdown(md).text : mainText(raw))).slice(0, PAGE_CHARS);
          const want: string[] = (pg.items || []).map((x: any) => String(x.field));
          const props: Record<string, unknown> = {};
          for (const f of want) props[f] = { type: "object", additionalProperties: false, required: ["value", "quote"], properties: { value: strOrNull, quote: { type: "string" } } };
          const { a, cost: c1 } = await ask(
            "You read one university course page and report only what the page itself states for the course. For each field give the value and quote the exact words from the page that state it; give null when the page does not state it. " +
            "Page data fields at the top of the page text are the page's own labelled values (label: value); they are stated by the page: quote the value as written. " +
            "campus: the campus or campuses where the course is taught, as the page names them (not 'online'); some pages give them only as a short data list of location names such as [\"City\",\"South Auckland\"]: give those names and quote the list exactly. duration: the full-time length with its unit, e.g. '3 years', also when given only as a short data label such as '1 Year'. " +
            "delivery: one of on_campus, online, blended, on_campus_and_online. blended means every student mixes campus and online study within the course (for example 70% face to face and 30% online, 14 hours on campus and 6 online, or online with on-campus block weeks); on_campus_and_online means the page offers a choice of modes (for example 'On campus, Online'); if online study is only for domestic students, answer on_campus. international: 'yes' if the page says international students can apply or lists international fees, 'no' if it says domestic students only. " +
            "level: one of " + (w.levels || []).map((l: any) => `${l.code} (${l.name})`).join(", ") + ". " +
            // v0.42.0 (23 Oct 2026, Platform Admin 10:25 "cross check the gaps and accommodate the ai reader"): English and intakes too
            "english: the IELTS (Academic) requirement for this course written as 'overall/lowest band', e.g. '6.5/6.0', or just the overall, e.g. '6.0', when no band is given; quote the sentence with the IELTS score; null when the page gives no IELTS score for this course. " +
            "intakes: the months the course starts, as month names separated by commas, e.g. 'February, July', or the semesters, trimesters or terms it starts in as the page names them, e.g. 'Semester 1, Semester 2'; quote the words naming them; null when the page does not say when it starts. Never guess.",
            `University: ${pg.provider}\nCourse: ${pg.title}\nFields: ${want.join(", ")}\n` +
              // v0.36.0 (22 Oct 2026, NZ review fix 4): a field whose last quote was not on the page is asked once more, saying so
              (pg.items || []).filter((x: any) => x.hint).map((x: any) => `Note for ${x.field}: ${x.hint}; copy the words exactly as they appear on the page, or give null.\n`).join("") +
              `\n${fenceUntrusted("page text", page)}`, "course_fields",
            { type: "object", additionalProperties: false, required: want, properties: props });
          for (const x of pg.items || []) {
            const v = a?.[x.field] || {}, val = v.value == null ? null : String(v.value).trim(), q = String(v.quote || "");
            // v0.22.2: "international" needs words about the course's students or fees, not a site footer ("International Enquiries")
            const strong = x.field === "english" ? /ielts/i.test(q) && /\b[4-9](\.[05])?\b/.test(q)
              : x.field === "intakes" ? /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b|\b(semester|trimester|term|quarter|block)\s*(\d|one|two|three|four)\b/i.test(q)
              : x.field === "delivery" ? deliveryQuoteFits(val, q)
              : x.field !== "international" || /international\s*(students?|applicants?|fees?|tuition)|international\s*:\s*\$|domestic\s+(students\s+)?only|not\s+(open|available)\s+to\s+international/i.test(q);
            // v0.23.2: a duration quote about the fee basis ("fee displayed is for 1 year of study") is not the course length
            const feeLine = x.field === "duration" && /fees?\s+(displayed|shown|quoted|listed)\s+(is|are)\s+for|fees?\s+(is|are)\s+(for|based\s+on)\s+(1|one)\s+year|(per|for)\s+(1|one)\s+year\s+of\s+study|equivalent\s+to\s+\d+\s+credits/i.test(q);
            const proven = val != null && on(page, q) && strong && !feeLine;
            const value = !proven ? null : x.field === "campus" ? { campus: val } : x.field === "delivery" ? { mode: val } : x.field === "level" ? { level: val } : x.field === "international" ? { open: val.toLowerCase() === "yes" ? "true" : val.toLowerCase() === "no" ? "false" : null } : { text: val };
            // v0.36.0: the first time a quote is not on the page, the item is asked once more with a note (svc_enrich_ai_next passes the hint)
            if (val != null && !proven && strong && !feeLine && !x.hint) { out.push({ item_id: Number(x.item_id), retry: true, reason: "the quote is not on the page", cost: c1 / Math.max(1, (pg.items || []).length) }); continue }
            out.push({ item_id: Number(x.item_id), value, quote: proven ? q.slice(0, 300) : null, reason: val == null ? "the page does not state it" : proven ? null : feeLine ? "the quote is about the fee basis, not the course length" : strong ? "the quote is not on the page" : x.field === "english" ? "the quote does not name IELTS with a score" : x.field === "intakes" ? "the quote names no start month or semester" : x.field === "delivery" ? "the quote does not state this delivery mode" : "only a site-wide line mentions international", cost: c1 / Math.max(1, (pg.items || []).length) });
          }
          tally.pages = (tally.pages || 0) + 1;
        } catch (e) { fail(ids, e) }
      });
      // 2 titles in batches of 20: field of study and level from the title and the level already known
      const titles: any[] = w?.titles || [];
      for (let b = 0; b < titles.length; b += TITLE_BATCH) {
        const batch = titles.slice(b, b + TITLE_BATCH), ids = batch.map((x) => Number(x.item_id));
        if (late()) { for (const id of ids) out.push({ item_id: id, retry: true, reason: "time budget" }); continue }
        try {
          const { a, cost: c1 } = await ask(
            "Classify each course from its title (and its level when given). field: the one closest field code from this list: " + (w.fields || []).map((f: any) => `${f.code} ${f.name}`).join("; ") +
            ". level: one code from: " + (w.levels || []).map((l: any) => `${l.code} ${l.name}`).join("; ") + ", or null when the title does not show it.",
            batch.map((x, i) => `${i + 1}. [${x.item_id}] ${x.title}${x.level ? ` (level: ${x.level})` : ""} — ${x.provider}`).join("\n"), "titles",
            { type: "object", additionalProperties: false, required: ["courses"], properties: { courses: { type: "array", items: { type: "object", additionalProperties: false, required: ["id", "field", "level"],
              properties: { id: { type: "integer" }, field: strOrNull, level: strOrNull } } } } });
          const by = new Map<number, any>(((a?.courses || []) as any[]).map((x) => [Number(x.id), x]));
          for (const x of batch) {
            const r = by.get(Number(x.item_id));
            // v1.0.2 (CF-247 audit 15 Nov 2026, defect 3): a level from the title alone must be named by the title ("Te Hono ki Toi (Poutiriao)" names no
            // award, and was set to Bachelor although its page is a Master's); a title without an award word, or naming another award, leaves the level to the page reader
            const lvl = r?.level ? (w.levels || []).find((l: any) => l.code === r.level) : null;
            const titleLevelOk = x.field !== "level" || !r?.level || titleNamesLevel(String(x.title), String(lvl?.name || r.level));
            const value = !r ? null : x.field === "field_of_study" ? (r.field ? { field: r.field } : null) : (r.level && titleLevelOk ? { level: r.level } : null);
            out.push({ item_id: Number(x.item_id), value, quote: String(x.title).slice(0, 300), reason: value ? null : r?.level && !titleLevelOk ? "the title does not name this level" : "not classified", cost: c1 / batch.length });
          }
          tally.titles = (tally.titles || 0) + batch.length;
        } catch (e) { fail(ids, e) }
      }
      // v0.42.0 (23 Oct 2026, Platform Admin 10:25: "Locations state and city are also missing"): the region (state, province, NZ
      // region) of each campus city, chosen from the country's own list; one call per university; the database keeps each city's
      // region so a city is asked once
      await pool(w?.regions || [], 2, async (u: any) => {
        if (late()) { out.push({ item_id: Number(u.item_id), retry: true, reason: "time budget" }); return }
        try {
          const names: string[] = (u.regions || []).map((r: any) => String(r));
          const { a, cost: c1 } = await ask(
            "For each campus city, give the region it is in, chosen exactly from the given list (the state, province or region of the country). Give null when the city is not clearly in one region of the list. Never guess.",
            `University: ${u.provider}\nCountry: ${u.country}\nRegions: ${names.join("; ")}\n\nCampus cities:\n${(u.cities || []).map((c: any) => `- ${c}`).join("\n")}`, "campus_regions",
            { type: "object", additionalProperties: false, required: ["cities"], properties: { cities: { type: "array", items: { type: "object", additionalProperties: false,
              required: ["city", "region"], properties: { city: { type: "string" }, region: strOrNull } } } } });
          const cities = ((a?.cities || []) as any[]).filter((x) => x && x.region && names.includes(String(x.region)) && (u.cities || []).includes(String(x.city)))
            .map((x) => ({ city: String(x.city), region: String(x.region) }));
          out.push({ item_id: Number(u.item_id), value: { cities }, quote: cities.map((x) => `${x.city}: ${x.region}`).join(" | ").slice(0, 300), cost: c1 });
          tally.regions = (tally.regions || 0) + 1;
        } catch (e) { fail([Number(u.item_id)], e) }
      });
      // 3 campus lists, one university at a time
      await pool(w?.campus_lists || [], 2, async (u: any) => {
        if (late()) { out.push({ item_id: Number(u.item_id), retry: true, reason: "time budget" }); return }
        try {
          const contact = u.storage_path ? mainText(await readStored(u.storage_path)).slice(0, Math.round(PAGE_CHARS * 2 / 3)) : "";
          const names: string[] = (u.names || []).map((n: any) => String(n.text));
          const { a, cost: c1 } = await ask(
            "These are the campus names a university's course pages give (with how many pages give each). Make the university's list of physical campuses: merge names for the same campus, " +
            "leave out 'online', distance study and anything that is not a campus. For each campus list the given names it stands for (copied exactly as given), its city, and its street address and postcode only when the contact page text quotes them.",
            `University: ${u.provider}\n\nCampus names from course pages:\n${(u.names || []).map((n: any) => `- ${n.text} (${n.pages} pages)`).join("\n")}\n\nContact page text:\n${contact || "(none stored)"}`, "campus_list",
            { type: "object", additionalProperties: false, required: ["campuses"], properties: { campuses: { type: "array", items: { type: "object", additionalProperties: false,
              required: ["name", "raw", "city", "street", "postcode", "quote"], properties: { name: { type: "string" }, raw: { type: "array", items: { type: "string" } }, city: strOrNull, street: strOrNull, postcode: strOrNull, quote: strOrNull } } } } });
          const campuses = ((a?.campuses || []) as any[]).map((x) => {
            // v0.42.4 (23 Oct 2026): a name given as a list (["City","South Auckland"]) stands for each campus in it; the database matches the same way
            const raw = (x.raw || []).filter((r: string) => names.some((n) => n === r || (flat(r).length >= 2 && flat(n).includes(flat(r)))));
            const proven = !!(contact && x.street && x.quote && on(contact, x.quote) && flat(x.quote).includes(flat(x.street)));
            const city = x.city && (names.some((n) => flat(n).includes(flat(x.city))) || (contact && on(contact, x.city))) ? x.city : null;
            return { name: String(x.name).slice(0, 120), raw, city, street: proven ? x.street : null, postcode: proven ? x.postcode : null };
          }).filter((x) => x.raw.length);
          out.push({ item_id: Number(u.item_id), value: { campuses }, quote: names.slice(0, 6).join(" | ").slice(0, 300), cost: c1 });
          tally.campus_lists = (tally.campus_lists || 0) + 1;
        } catch (e) { fail([Number(u.item_id)], e) }
      });
      // 4 provider addresses: stored contact page, else the home page read once through the scraper (when the job allows it)
      await pool(w?.addresses || [], 2, async (p: any) => {
        if (late()) { out.push({ item_id: Number(p.item_id), retry: true, reason: "time budget" }); return }
        try {
          let text = "", stored: Record<string, unknown> = {};
          if (p.storage_path) text = mainText(await readStored(p.storage_path));
          else if (p.website) {
            if (!(await useFc("enrich_address", p.provider_id, p.website, true))) { out.push({ item_id: Number(p.item_id), retry: true, reason: "no scraper credit" }); return }
            const sc = await fcx.scrape({ proxy: FC_PROXY, url: p.website, formats: ["markdown"], onlyMainContent: false, timeout: 30000 }, { use_case: "enrich_address", provider_id: p.provider_id }, { timeoutMs: 45000 });  // fixed: API time-out
            if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
            text = sc.markdown;
            if (!sc.accepted || !text) throw Error(`home page not read (HTTP ${sc.page_status ?? sc.http})`);
            const sha = await sha256(new TextEncoder().encode(text)), path = `layer2/${p.country || "XX"}/enrich/${p.provider_id}/${sha}.md.gz`;
            const up = await c.storage.from("evidence").upload(path, await gzip(text), { contentType: "application/gzip", upsert: true });
            if (up.error) throw Error(`copy not stored: ${up.error.message}`);
            stored = { storage_path: path, sha256: sha, url: p.website };
          } else { out.push({ item_id: Number(p.item_id), value: null, reason: "no stored page and no website" }); return }
          const page = text.slice(0, Math.round(PAGE_CHARS * 5 / 6));
          const { a, cost: c1 } = await ask(
            "Find the postal street address of this education provider's main campus or head office on the page. Quote the exact words of the address from the page. Give null when the page has no street address.",
            `Provider: ${p.provider}\n\n${fenceUntrusted("page text", page)}`, "address",
            { type: "object", additionalProperties: false, required: ["street", "city", "postcode", "quote"], properties: { street: strOrNull, city: strOrNull, postcode: strOrNull, quote: strOrNull } });
          const proven = !!(a?.street && a?.quote && on(page, a.quote) && flat(a.quote).includes(flat(a.street)));
          out.push({ item_id: Number(p.item_id), ...stored, value: proven ? { street: a.street, city: a.city, postcode: a.postcode } : null, quote: proven ? String(a.quote).slice(0, 300) : null, reason: proven ? null : "no street address quoted on the page", cost: c1 });
          tally.addresses = (tally.addresses || 0) + 1;
        } catch (e) { fail([Number(p.item_id)], e) }
      });
      // v0.23.1: a null character in page text or an AI reply cannot be stored; remove it before recording
      const noNul = (v: unknown): unknown => typeof v === "string" ? v.replace(/\u0000/g, "") : Array.isArray(v) ? v.map(noNul)
        : v && typeof v === "object" ? Object.fromEntries(Object.entries(v as Record<string, unknown>).map(([k, x]) => [k, noNul(x)])) : v;
      // v0.59.5 (workstream D interface request; mandate 15:37 §4 "do not incur a new paid read simply because a previous task failed to persist a
      // result"): the answers are kept first (public.svc_enrich_ai_stash_v1, one short insert), so a failed record is replayed from the copy, not
      // read again; a failed stash is reported and the record goes ahead
      // the model that answered goes with every result (public.svc_enrich_ai_record keeps it; the spend ledger reads it). The other-fields calls
      // name it only when every such call of this run was answered by the same model; otherwise it is left for the database to fill from the route.
      if (askModels.size === 1) for (const o of out) if (o && typeof o === "object" && !o.model && !o.error) o.model = [...askModels][0];
      // v1.0.3: an item an OpenRouter key limit refusal stopped (its read, or a slice of it) goes back to the queue waiting, its try given back
      const keyHeld = out.filter((o: any) => o && typeof o === "object" && isKeyLimit(String(o.error ?? (o.retry ? o.reason : "") ?? "")));
      if (keyHeld.length) {
        const released = await keyRelease("field_enrich_items", keyHeld.map((o: any) => ({ id: o.item_id, cost: o.cost })));
        tally.key_limit_released = Number((released as any)?.released ?? keyHeld.length);
        for (const o of keyHeld) out.splice(out.indexOf(o), 1);
      }
      const stash = out.length ? await rpc("svc_enrich_ai_stash_v1", { p_results: noNul(out) }).catch((e) => ({ error: (e instanceof Error ? e.message : String(e)).slice(0, 200) })) : {};
      const res = out.length ? await rpc("svc_enrich_ai_record", { p_results: noNul(out) }) : {};
      // v0.87.0 Lean AI Input Phase 1: the input observations, after the answers are kept and recorded (a failure is reported, never raised)
      const inputs = observed.length ? await rpc("svc_ai_input_observe_v1", { p_rows: noNul(observed) }).catch((e) => ({ error: (e instanceof Error ? e.message : String(e)).slice(0, 200) })) : { kept: 0 };
      return j({ ok: true, mode, model, items: out.length, tally, stash, recorded: res, inputs, cost_usd: cost, openrouter: ors.summary(), ms: Date.now() - t0, worker: WORKER });
    }
    if (mode === "scholarship_inspect") {
      const chars = Math.min(Number(body.chars || 2500), 8000);
      const paths = await rpc("svc_scholarship_inspect_paths", { p_scholarship_ids: body.scholarship_ids || [], p_candidate_ids: body.candidate_ids || [] });
      const rows: any[] = [...(paths?.scholarships || []), ...(paths?.candidates || []), ...((body.urls || []) as string[]).map((u) => ({ url: u, live: true, name: body.name || "" }))];
      const out: unknown[] = [];
      await pool(rows, 4, async (r) => {
        try {
          let html = "";
          if (r.live) { const pg = await readSch(r.url, null); html = pg.html; r.status = pg.status; r.url = pg.finalUrl }
          else if (r.storage_path) { const { data, error } = await c.storage.from("evidence").download(r.storage_path); if (error || !data) throw Error(error?.message || "missing"); html = await new Response(data.stream().pipeThrough(new DecompressionStream("gzip"))).text() }
          if (!html) { out.push({ ...r, error: "no page" }); return }
          const hd = pageHeadings(html), text = mainText(html);
          let host = ""; try { host = new URL(r.url).hostname } catch { /* */ }
          out.push({ scholarship_id: r.scholarship_id, candidate_id: r.candidate_id, url: r.url, name: r.name, headings: hd,
            name_check: r.name ? nameOnPage(r.name, hd.primary, providerTokens(r.names || []), hd.secondary) : null,
            admission: admissionCheck(html, r.url, host), facts: scholarshipFacts(html, titleOf(html) + " " + h1Of(html), r.name || ""), text: text.slice(0, chars) });
        } catch (e) { out.push({ ...r, error: e instanceof Error ? e.message : String(e) }) }
      });
      return j({ ok: true, mode, pages: out, readVia: "scraper", scholarshipFirecrawlLeft: schLeft, ms: Date.now() - t0, workerVersion: VERSION, scholarshipExtractor: SCH_VERSION });
    }
    // v0.10.0 (2 Oct 2026, map-first link matcher): for a course with no verified page, one pinned model picks the
    // course's own page from the 25 closest addresses in its university's stored site map, or none. The choice must be
    // one of those addresses (checked again in the database); the page is then read by mode read and accepted only under
    // the identity rule. Nothing is admitted here. No Firecrawl credit is used.
    if (mode === "ai_match") {
      // the account key: the Edge secret when set, otherwise the governed OpenRouter credential (vault) of the pinned
      // model's own Layer 3 profile, as layer3-model-routing resolves it
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) {
        const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE });
        if (!prof?.id) return j({ ok: false, mode, error: "credential profile not found", workerVersion: VERSION }, 503);
        const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof.id });
        key = typeof data === "string" ? data : "";
      }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", workerVersion: VERSION }, 503);
      const items: { id: number; title: string; code: string | null; level: string | null; provider: string; country: string; candidates: { url: string; title: string }[] }[] =
        await rpc("svc_coverage_ai_match_next", { p_limit: Math.min(Number(body.limit || 40), 80) });
      const matchTokens = answerLimit(ws, "course_page_match");
      const tally: Record<string, number> = {}; let cost = 0; const matchModel: Record<number, string> = {};  // the model that answered each item
      await pool(items, Math.min(Number(body.concurrency || 8), 12), async (it) => {
        if (!(it as any).model) { tally.no_model = (tally.no_model || 0) + 1; return }  // no model handed out (a database without the routes): nothing is recorded, the lease runs out and the item is offered again
        if (Date.now() - t0 > BUDGET_MS) { await rpc("svc_coverage_ai_match_record", { p_id: it.id, p_url: null, p_answer: null, p_model: String((it as any).model), p_cost: 0, p_error: "time budget" }); return }
        let url: string | null = null, answer: unknown = null, err: string | null = null, c1 = 0;
        try {
          const r = await cascadeFetch(fetch, { models: (it as any).models, deadline: t0 + BUDGET_MS - 25000, service: "course_matching", source: "coverage_ai_match", source_id: it.id }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
            body: JSON.stringify(aiMatchRequest(it, matchTokens)), signal: AbortSignal.timeout(45000) });
          const d = await r.json().catch(() => ({})); matchModel[it.id] = sentModel(d, String((it as any).model || ""));
          // v0.54.0 (W32): the cost is counted before any check; a cut or empty answer fails the match, named (an empty answer was read as "{}", choice 0)
          const ans = readAnswer(d, "course_page_match", matchTokens); c1 = ans.cost;
          if (!r.ok) throw Error(`HTTP ${r.status}: ${JSON.stringify(d?.error || d).slice(0, 160)}`);
          if (d?.model && !String(d.model).startsWith(sentModel(d, String((it as any).model || "")))) throw Error(`returned model ${d.model}`);
          if (!ans.ok) throw Error(ans.error);
          const a = ans.a;
          const n = Number(a?.choice);
          answer = { choice: n, reason: String(a?.reason || "").slice(0, 400) };
          if (Number.isInteger(n) && n >= 1 && n <= it.candidates.length) url = it.candidates[n - 1].url;
        } catch (e) { err = e instanceof Error ? e.message : String(e) }
        cost += c1;
        if (isKeyLimit(err)) { await keyRelease("coverage_ai_match", [{ id: it.id, cost: c1 }]); tally.key_limit_released = (tally.key_limit_released || 0) + 1; return }  // v1.0.3: back to the queue
        const st = await rpc("svc_coverage_ai_match_record", { p_id: it.id, p_url: url, p_answer: answer, p_model: matchModel[it.id] || String((it as any).model || ""), p_cost: c1, p_error: err });
        tally[st] = (tally[st] || 0) + 1;
      });
      return j({ ok: true, mode, items: items.length, tally, cost_usd: cost, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // v0.14.0 (Decision 253): a Firecrawl run (Read pages or Find pages) for target universities. Every option comes from
    // the run's settings and every call is logged (svc_fc_call_log) for the Firecrawl support report.
    // v0.14.1: read chosen pages with chosen Firecrawl options (Platform Admin test of read settings and university
    // adapters). Nothing is recorded on a course: only the call log and this reply.
    // v0.15.0 (Decision 253): university adapters, tried and applied on stored pages (no Firecrawl credits).
    // v1.0.60 (s1321): structured candidates (pipeline.structured_intake_items) are proved on the platform's own stored copies: each submitted
    // quote must be printed on the stored copy of the page it names (intake.ts, exact characters, white space left out). The stored copy is reused;
    // a page with none inside the freshness period is read once directly (robots.txt respected, no Firecrawl, no model, $0) and stored as evidence.
    // The database leases the items and decides (security.structured_intake_record_v1).
    // s1501 (S1-Build, Platform Admin 1 Dec 2026 12:06 AEDT, option b): native module native-l3-course-page, on demand for one course. The course's stored
    // page (CRICOS-proved binding) names its entry-requirements page by a link on its own site; that page is read once directly (robots.txt, $0, no
    // Firecrawl) and stored as evidence; the production course-entry reader (prompt course-entry-v1, the route course_entry_requirements, provider data
    // collection denied, pinned model) reads it within svc_native_l3_budget_v1; the rows, each quote proved on that text, go to the database, whose
    // registered caller submits them through security.native_intake_submit_v1. Nothing is admitted here: the intake verifier and Layer 4 decide.
    if (mode === "native_l3_course_read") {
      const tg: any = await rpc("svc_native_l3_course_target_v1", { p_course: String(body.course_id || "") });
      if (!tg?.ok) return j({ ok: false, mode, error: tg?.error || "no target", worker: WORKER });
      const bud: any = await rpc("svc_native_l3_budget_v1", {});
      if (bud?.on !== true || !(Number(bud?.room_usd) > 0)) return j({ ok: false, mode, held: "HELD:BUDGET_GATE", budget: bud, worker: WORKER });
      const route: any = tg.route || {};
      if (route.held || !route.model) return j({ ok: false, mode, held: "HELD:ROUTE", route: { held_reason: route.held_reason ?? null }, worker: WORKER });
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, mode, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const page0 = await readEvidenceCopy(c, String(tg.page.storage_path));
      const codeQuote = codeLineOf(htmlToText(page0), String(tg.course_code || ""));
      const record = (a: Record<string, unknown>) => rpc("svc_native_l3_course_read_v1", { p_args: { course_id: tg.course_id, course_page_evidence_id: tg.page.evidence_id, worker: WORKER, reader: NATIVE_COURSE_VERSION, code_quote: codeQuote, ...a } });
      const link = entryLinkOf(page0, String(tg.page.source_url));
      if (!link) return j({ ok: true, mode, result: await record({ status: "no_rows", read_url: tg.page.source_url, note: "the course page names no entry-requirements page on its own site" }), worker: WORKER });
      // s1503 (Charter Tier 1: the stored artifact first): a copy of the linked page held within aer.stale_source_days is read; only with none is the
      // page read once directly ($0, robots.txt) and stored
      const held: any = await rpc("svc_native_l3_course_stored_v1", { p_url: link });
      let html = "", finalUrl = link, sha = "", ev: any = null;
      if (held?.evidence_id && held?.storage_path) {
        try { html = await readEvidenceCopy(c, String(held.storage_path)); finalUrl = String(held.source_url); sha = String(held.content_hash); ev = { evidence_id: held.evidence_id } } catch { html = "" }
      }
      if (!html) {
        const d = await readDirect(link);
        if (d.status !== "read" || !d.html) return j({ ok: true, mode, result: await record({ status: "refused", read_url: link, note: `direct read: ${d.status} (HTTP ${d.http ?? "none"})` }), worker: WORKER });
        const bytes = new TextEncoder().encode(d.html), path = `layer2/native/${tg.provider_id}/${await sha256(bytes)}.html.gz`;
        finalUrl = String(d.finalUrl || link); sha = path.slice(path.lastIndexOf("/") + 1, -8); html = d.html;
        const up = await c.storage.from("evidence").upload(path, await gzip(bytes), { contentType: "application/gzip", upsert: true });
        if (up.error) return j({ ok: false, mode, error: "storage: " + up.error.message, worker: WORKER });
        ev = await rpc("svc_native_l3_course_store_v1", { p_course: tg.course_id, p_url: finalUrl, p_storage_path: path, p_sha: sha, p_http: d.http });
      }
      const stripped = stripHiddenContent(html).replace(/<(nav|header|footer)\b[\s\S]*?<\/\1>/gi, " ");
      const di = pageDataItems(stripped), text = (di ? `Page data fields:\n${di}\n\n` : "") + htmlToText(stripped);
      const ov = Number(ws["enrich.course_entry_slice_overlap_chars"]), maxTok = wsNum("enrich.course_entry_max_tokens", 8000);
      const qo = { quoteChars: Math.min(300, wsNum("enrich.course_entry_quote_chars", 300)), fragments: Number(ws["reading.course_quote_fragments_on"]) >= 1, minFragment: wsNum("reading.course_entry_fragment_min_chars", 6), nonRequirement: entryNonRequirementPatterns(ws["entry.nonrequirement_patterns"]) };  // fixed: the quote column's length, as entryRead
      const plan = courseEntryPlan(text, { pageChars: Number(tg.page_chars) || 100000, sliceChars: wsNum("enrich.course_entry_slice_chars", 12000), maxSlices: Math.min(wsNum("enrich.course_entry_max_slices", 10), Number(bud?.max_pages) || 6),
        overlapChars: Number.isFinite(ov) && ov >= 0 ? ov : 600 });
      if (!plan.ok) return j({ ok: true, mode, result: await record({ status: "refused", read_url: finalUrl, read_evidence_id: ev?.evidence_id ?? null, read_sha256: sha, note: `plan: ${plan.reason}` }), worker: WORKER });
      const n = plan.slices.length, outcomes: (CourseSliceOutcome | undefined)[] = new Array(n); let cost = 0, model = String(route.model);
      for (const s of plan.slices) {
        if (Date.now() - t0 > BUDGET_MS - 30000) { outcomes[s.index] = { index: s.index, ok: false, error: `time budget before slice ${s.index + 1} of ${n}`, cost: 0 }; continue }  // fixed: leave time to record
        try {
          const r = await cascadeFetch(fetch, { models: route.models, deadline: t0 + BUDGET_MS - 25000, service: "course_entry_requirements", source: "native_l3", source_id: `${tg.course_id}:${s.index}` }, "https://openrouter.ai/api/v1/chat/completions",
            { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(courseEntryRequest(model, courseEntryUser(String(tg.provider_name || ""), String(tg.title || ""), s, n, plan.page_chars), maxTok)), signal: AbortSignal.timeout(90000) });  // fixed: API time-out of one call
          const a: any = await r.json().catch(() => ({})), c1 = Number(a?.usage?.cost || 0); cost += c1; if (a?.model) model = sentModel(a, model);
          if (!r.ok) { outcomes[s.index] = { index: s.index, ok: false, error: `HTTP ${r.status}`, cost: c1 }; continue }
          const ans = courseEntryAnswer(a, s.index, n);
          if (!ans.ok) { outcomes[s.index] = { index: s.index, ok: false, error: ans.error, cost: c1 }; continue }
          const sr = courseEntrySliceRows(ans.a, s.text, qo); outcomes[s.index] = { index: s.index, ok: true, rows: sr.rows, dropped: sr.dropped, cost: c1 };
        } catch (e) { outcomes[s.index] = { index: s.index, ok: false, error: (e instanceof Error ? e.message : String(e)).slice(0, 160), cost: 0 } }
      }
      const merged: any = courseEntryMerge(plan.slices, outcomes, plan.page_chars);
      const result = await record({ status: merged.complete && merged.rows.length ? "read" : merged.complete ? "no_rows" : "refused", read_url: finalUrl, read_evidence_id: ev?.evidence_id ?? null, read_sha256: sha,
        model, prompt_version: COURSE_ENTRY_PROMPT_VERSION, rows: merged.rows, dropped: merged.dropped, complete: merged.complete, cost_usd: cost, note: merged.reason ?? null });
      return j({ ok: true, mode, link, rows: merged.rows.length, complete: merged.complete, cost_usd: cost, result, worker: WORKER });
    }
    if (mode === "intake_verify") {
      const lease = await rpc("svc_structured_intake_v1", { p_action: "next", p_args: {}, p_by: WORKER });
      const items: any[] = Array.isArray(lease?.items) ? lease.items : [];
      const copies = new Map<string, string>();
      const fetched = new Map<string, any>();
      const out: unknown[] = [];
      for (const it of items) {
        if (Date.now() - t0 > BUDGET_MS) break;  // the item stays leased and is leased again after the lease timer
        const proofs: unknown[] = [];
        for (const p of (Array.isArray(it.proofs) ? it.proofs : [])) {
          // s1414 (S2-Build, PC-20261130-1406-ALL-LANES: no newest-copy substitution): a proof that names its stored copy (sha256) is proved on exactly that
          // copy or not at all. The lease gives only the copy with that content hash; with none, the page is never read directly here (a direct read makes a
          // new copy, the substitution this prevents), and a copy whose hash differs is refused as a second check.
          if (p.sha256 && !p.storage_path) { proofs.push({ i: p.i, found: false, reason: "named_copy_not_held" }); continue }
          if (p.sha256 && p.content_hash && String(p.content_hash) !== String(p.sha256)) { proofs.push({ i: p.i, found: false, reason: "stored_copy_hash_differs" }); continue }
          if (!p.storage_path && !(Number(lease?.fetch_on) >= 1 && /^https:\/\//.test(String(p.url || "")))) { proofs.push({ i: p.i, found: false, reason: "no_stored_copy" }); continue }
          try {
            // no stored copy inside the freshness period: one plain read of the page (robots.txt respected, no Firecrawl, $0), once per address in
            // this call, stored as evidence and registered by the database; later candidates on the same page reuse it
            if (!p.storage_path) {
              let f = fetched.get(p.url);
              if (f === undefined) {
                const d = await readDirect(p.url);
                if (d.status !== "read" || !d.html) f = { error: d.status, http: d.http };
                else {
                  const bytes = new TextEncoder().encode(d.html), sha = await sha256(bytes), path = `layer2/intake/${it.provider_id}/${sha}.html.gz`;
                  const up = await c.storage.from("evidence").upload(path, await gzip(bytes), { contentType: "application/gzip", upsert: true });
                  if (up.error) f = { error: "storage: " + up.error.message, http: d.http };
                  else f = { ...(await rpc("svc_structured_intake_v1", { p_action: "store", p_args: { item_id: it.item_id, url: p.url, final_url: d.finalUrl, storage_path: path, sha256: sha, http: d.http, mime: "text/html" }, p_by: WORKER })), storage_path: path };
                }
                fetched.set(p.url, f);
              }
              if (!f?.evidence_id) { proofs.push({ i: p.i, found: false, reason: "no_stored_copy", fetch: f?.error || "not_stored", http: f?.http ?? null }); continue }
              p.storage_path = f.storage_path; p.evidence_id = f.evidence_id; p.mime = "text/html";
            }
            // s1413: pages the item's proofs on this stored copy name by locator beyond pdf_max_pages (at most pdf_locator_pages_max)
            const extra = isPdfCopy(p.mime, p.storage_path)
              ? pdfExtraPages((it.proofs || []).filter((x: any) => x.storage_path === p.storage_path).map((x: any) => x.locator), Number(lease?.pdf_max_pages) || 40, Number(lease?.pdf_locator_pages_max) || 0)
              : [];
            const copyKey = extra.length ? `${p.storage_path}#${extra.join(",")}` : p.storage_path;
            let page = copies.get(copyKey);
            if (page === undefined) {
              const { data, error } = await c.storage.from("evidence").download(p.storage_path); if (error || !data) throw Error(error?.message || "missing");
              const b = new Uint8Array(await data.arrayBuffer());
              const raw = b[0] === 0x1f && b[1] === 0x8b ? new Uint8Array(await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer()) : b;
              let text: string;
              if (isPdfCopy(p.mime, p.storage_path)) { const doc = await getDocumentProxy(raw); text = await pdfPlainText(doc, Number(lease?.pdf_max_pages) || 40, extra) }
              else { const t = new TextDecoder().decode(raw); text = /<\w+[\s>]/.test(t.slice(0, 2000)) ? htmlToText(t) : t }
              page = foldText(text); copies.set(copyKey, page);
            }
            const q = quoteOnPage(page, String(p.quote || ""), Number(lease?.min_quote_chars) || 8);
            proofs.push({ i: p.i, evidence_id: p.evidence_id, found: q.found, reason: q.reason });
          } catch (e) { proofs.push({ i: p.i, evidence_id: p.evidence_id, found: false, reason: "stored_copy_unreadable", error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
        }
        try { out.push(await rpc("svc_structured_intake_v1", { p_action: "record", p_args: { item_id: it.item_id, proofs, verifier: INTAKE_VERIFY }, p_by: WORKER })) }
        catch (e) { out.push({ item_id: it.item_id, error: (e instanceof Error ? e.message : String(e)).slice(0, 200) }) }
      }
      return j({ ok: true, mode, verifier: INTAKE_VERIFY, leased: items.length, results: out, worker: WORKER });
    }
    // v1.0.61 (s1324): one burst read on the isolated Cloudflare reader, started by hand (benchmark), after the platform's gate
    if (mode === "burst_read") {
      // v1.0.82 (s1512): a domain read names its domain (aer, fees, course_descriptions, provider_descriptions, scholarships, intakes); the gate
      // checks that domain's switch and yield breaker. With no domain it is a hand-started benchmark read, as before.
      const dom = String(body.domain || "").trim();
      const g = await rpc("svc_cloudflare_reader_v1", { p_action: "gate", p_args: dom ? { evidence_id: String(body.evidence_id || ""), route: dom } : { evidence_id: String(body.evidence_id || "") }, p_by: WORKER + (dom ? " " + dom : "") });
      if (!g?.ok) return j({ ok: false, mode, held: g?.held || "HELD:GATE", reason: g?.reason || null, worker: WORKER });
      const base = Deno.env.get("READER_BURST_URL") || "", key = Deno.env.get("READER_BURST_SIGNING_KEY") || "";
      const finish = async (http: number, wall: number | null, result: Record<string, unknown>) => { await rpc("svc_cloudflare_reader_v1", { p_action: "record", p_args: { run_id: g.run_id, http, wall_ms: wall, result }, p_by: WORKER }).catch(() => null) };
      if (!/^https:\/\//.test(base) || key.length < 32) { await finish(0, null, { error: "not_configured" }); return j({ ok: false, mode, held: "HELD:NOT_CONFIGURED", worker: WORKER }) }
      const { data, error } = await c.storage.from("evidence").download(g.storage_path);
      if (error || !data) { await finish(0, null, { error: "stored copy unreadable" }); return j({ ok: false, mode, error: "stored copy unreadable", worker: WORKER }) }
      const bytes = new Uint8Array(await data.arrayBuffer());
      const bodySha = await sha256(bytes), rid = crypto.randomUUID(), ts = Math.floor(Date.now() / 1000);
      const k = await crypto.subtle.importKey("raw", new TextEncoder().encode(key), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
      const sig = [...new Uint8Array(await crypto.subtle.sign("HMAC", k, new TextEncoder().encode(["POST", "/process", rid, String(ts), g.slot, bodySha].join("\n"))))].map((x) => x.toString(16).padStart(2, "0")).join("");
      const t1 = Date.now(); let http = 0, out: any = null;
      try {
        const r = await fetch(base.replace(/\/+$/, "") + "/process", { method: "POST", body: bytes, signal: AbortSignal.timeout(300000),  // fixed: API time-out of one burst read
          headers: { "content-type": "application/octet-stream", "x-ss-request-id": rid, "x-ss-ts": String(ts), "x-ss-slot": g.slot, "x-ss-body-sha256": bodySha, "x-ss-signature": sig, "x-ss-source-sha256": g.content_hash } });
        http = r.status; const t = await r.text(); try { out = JSON.parse(t) } catch { out = { error: t.slice(0, 200) } }
      } catch (e) { out = { error: (e instanceof Error ? e.message : String(e)).slice(0, 200) } }
      const wall = Date.now() - t1;
      const summary = { request_id: rid, slot: g.slot, stored_bytes: bytes.length, source_sha256_match: out?.source_sha256 === g.content_hash, method: out?.method ?? null,
        doc_pages: out?.doc_pages ?? null, read_pages: out?.read_pages ?? null, pdf_status: out?.pdf?.status ?? null, pdf_reason: String(out?.pdf?.reason ?? "").slice(0, 200),
        tables: Array.isArray(out?.pdf?.tables) ? out.pdf.tables.length : null, table_rows: Array.isArray(out?.pdf?.tables) ? out.pdf.tables.reduce((a: number, t: any) => a + (Number(t.rows) || 0), 0) : null,
        text_chars: typeof out?.pdf?.text === "string" ? out.pdf.text.length : null, container: out?.measured ?? null, error: out?.ok === false ? String(out?.error || "") : (out?.error ?? null) };
      // v1.0.82 (s1512): the container's positioned pages are kept beside the stored copy under the content-addressed name the entry reader
      // already uses (s1497), so the domain's own reader takes them from there instead of waking the container again; only when the hash matches.
      let pagesKey: string | null = null;
      if (http === 200 && out?.ok === true && out?.source_sha256 === g.content_hash && Array.isArray(out?.pdfPages)) {
        const up = await c.storage.from("evidence").upload(entryPagesKey(bodySha), await gzip(JSON.stringify({ source_sha256: bodySha, storage_path: g.storage_path, worker: WORKER, domain: dom || null, kept_at: new Date().toISOString(), pages: out.pdfPages })),
                                                         { contentType: "application/gzip", upsert: true }).catch(() => null);
        if (up && !up.error) pagesKey = entryPagesKey(bodySha);
      }
      await finish(http, wall, { ...summary, domain: dom || null, pages_key: pagesKey });
      return j({ ok: http >= 200 && http < 300, mode, http, wall_ms: wall, run_id: g.run_id, domain: dom || null, pages_key: pagesKey, summary, worker: WORKER });
    }
    if (mode === "adapter_preview") {
      const n = await rpc("svc_adapter_preview_next", { p_preview_id: String(body.preview_id || "") });
      if (!n) return j({ error: "unknown preview", worker: WORKER }, 404);
      const out: unknown[] = []; let shape: string[] | null = null;
      await pool(n.pages || [], 4, async (pg: any) => {
        try {
          const html = await storedHtml(pg.storage_path);
          const r = applyAdapter(n.adapter || {}, html, { title: pg.title, code: pg.code, country: pg.country, status: pg.status, known: pg.read_status === "read" ? pg.identity_basis : null }, VERSION);
          if (!shape && n.adapter?.json_source) { const d = pageJson(html, n.adapter.json_source); if (d) shape = n.adapter.json_find ? jsonFind(d, String(n.adapter.json_find)) : jsonShape(d, 5) }
          out.push({ course: pg.title, code: pg.code, url: pg.url, was: pg.read_status, identity_before: pg.identity_basis, identity: r.identity, how: r.how, json_found: r.json_found, course_title_seen: r.course_title_seen,
                     page: inspectPage(html), found: r.candidates ? { intakes: (r.candidates as any).intakes, intakes_by: (r.candidates as any).intakes_by ?? null, english: (r.candidates as any).english, fee: (r.candidates as any).fee?.value ?? null, fee_basis: (r.candidates as any).fee?.basis ?? null, extra: r.extra } : null, patterns_found: r.patterns_found });
        } catch (e) { out.push({ course: pg.title, url: pg.url, error: e instanceof Error ? e.message : String(e) }) }
      });
      await rpc("svc_adapter_preview_record", { p_preview_id: body.preview_id, p_result: { pages: out, json_shape: shape, worker: WORKER } });
      return j({ ok: true, mode, pages: out.length, worker: WORKER });
    }
    if (mode === "adapter_apply") {
      // v0.16.1: an edge call may use only about two seconds of processor time. Pages are read one after another and the
      // call stops after ADAPTER_CPU_MS of reading, then asks for the next call to carry on after the last page.
      const ADAPTER_CPU_MS = 900;
      const tally: Record<string, number> = {}; let after: string | null = body.after ? String(body.after) : null, pages = 0, cpu = 0, stopped = false;
      while (!stopped && Date.now() - t0 < BUDGET_MS - 20000) {
        const n = await rpc("svc_adapter_apply_next", { p_provider_id: String(body.provider_id || ""), p_after: after, p_limit: 20 });
        const list: any[] = n?.pages || []; if (!n?.adapter || !list.length) break;
        for (const pg of list) {
          try {
            const html = await storedHtml(pg.storage_path);
            const c0 = performance.now();
            const r = applyAdapter(n.adapter, html, { title: pg.title, code: pg.code, country: pg.country, status: pg.status, known: pg.read_status === "read" ? pg.identity_basis : null }, VERSION);
            cpu += performance.now() - c0;
            // a refused page the adapter confirms, or a confirmed page whose fields the adapter's mappings fill or replace
            const confirms = pg.read_status === "identity_mismatch" && !!r.identity?.startsWith("adapter_");
            const fills = pg.read_status === "read" && !!pg.identity_basis && !!r.candidates;
            const st = confirms || fills ? await rpc("svc_adapter_page_record", { p_course_id: pg.course_id, p_identity: confirms ? r.identity : "adapter_title", p_how: confirms ? r.how : `fields only, page already confirmed (${pg.identity_basis})`, p_candidates: r.candidates }) : "no_identity";
            tally[st] = (tally[st] || 0) + 1;
          } catch { tally.error = (tally.error || 0) + 1 }
          pages++; after = pg.course_id;
          if (cpu > ADAPTER_CPU_MS || Date.now() - t0 >= BUDGET_MS - 20000) { stopped = true; break }
        }
      }
      // carry on in a fresh call from the last page read (the cursor only moves forward, so the chain ends)
      const cont = stopped && after ? await rpc("svc_adapter_apply_continue", { p_provider_id: String(body.provider_id || ""), p_after: after }).catch(() => null) : null;
      return j({ ok: true, mode, pages, tally, more: stopped, continued: cont, after, cpu_ms: Math.round(cpu), worker: WORKER });
    }
    // v0.17.0 (Decision 254, Platform Admin 23:41): the visual adapter builder. Capture: Firecrawl reads each sample page
    // with a full-page screenshot; the page is kept (evidence bucket), the screenshot is kept (adapter-captures bucket) and
    // the page is shown as text blocks and page-data values. Propose: the pinned preferred model proposes the adapter from
    // the Platform Admin's marks and comments, and its output is worked out on the samples. Nothing is saved to the adapter.
    if (mode === "ondemand_engine") {
      // s1569: one engine call; everything it may do is bounded by the run (calls, credits) and this call's soft stop
      const runId = String(body.run_id || ""), receipt = String(body.receipt_id || ""), token = String(body.token || "");
      const conf: any = await rpc("svc_mdg_dispatch_confirm_v1", { p_receipt: receipt, p_token: token }).catch((e) => ({ ok: false, code: String(e?.message || e) }));
      if (!conf?.ok) return j({ ok: false, mode, error: conf?.code || "receipt", worker: WORKER }, 409);
      const WORST = wsNum("ondemand.scrape_worst_credits", 5);  // the reservation per page fetch (stealth proxy worst case)
      const tally: Record<string, number> = {};
      const bump = (k: string, n = 1) => { tally[k] = (tally[k] || 0) + n };
      let more = false, err: string | null = null, examined = 0;
      try {
        while (Date.now() - t0 < SOFT_STOP_MS) {
          const nx: any = await rpc("svc_ondemand_next_v1", { p_run: runId, p_token: token, p_limit: wsNum("ondemand.batch", 20) });
          const items: any[] = Array.isArray(nx?.items) ? nx.items : [];
          if (!items.length) { more = false; break }
          more = true;
          await rpc("svc_ondemand_heartbeat_v1", { p_run: runId, p_token: token });
          const rows: any[] = []; let credits = 0; let last: string | null = null; let stopped = false;
          for (const it of items) {
            if (Date.now() - t0 > SOFT_STOP_MS) { stopped = true; break }
            last = String(it.course_id); examined++;
            if (!it.fenced) { bump("held:fenced_out"); continue }
            let text = "", raw = "", from = "stored", pagePath = it.storage_path ? String(it.storage_path) : "";
            if (it.storage_path) { try { raw = await readEvidenceCopy(c, String(it.storage_path)); text = plainText(raw) } catch { text = ""; raw = "" } }
            let fee = text ? readFeeScoped(raw, text, nx.mapping, Number(nx.fee_year)) : null;  // s1588: html_scope
            // s1575: only the university's own course pages (the mapping's url_pattern) are fetched; any other bound page is held without spend
            if (!fee && it.url && !it.in_pattern) { bump("held:url_outside_mapping"); continue }
            if (!fee && it.url && fc?.secret && Number(nx.credits_left) - credits >= WORST) {
              const key = `ondemand:${runId}:${it.course_id}`;
              const rs: any = await rpc("svc_spend_reserve_v1", { p_key: key, p_units: WORST, p_purpose: "ondemand_engine", p_provider_id: nx.provider_id, p_url: String(it.url),
                                                                 p_on_demand_request: nx.request_id, p_owner: `ondemand:${runId}` });
              if (rs?.reserved && !rs?.repeat) {
                const sc = await fcx.scrape({ proxy: FC_PROXY, url: String(it.url), formats: ["rawHtml", "markdown"], onlyMainContent: false, waitFor: 3000, timeout: 60000 },
                                            { use_case: "course_read", run_id: runId, provider_id: nx.provider_id, course_id: it.course_id, url: String(it.url), fresh: true }, { timeoutMs: 90000, estimate: WORST });  // fixed: API time-out
                const used = sc.rec?.credits_used ?? null;
                await rpc("svc_spend_settle_v1", { p_key: key, p_actual: used, p_outcome: sc.html ? "page" : String(sc.rec?.error || "no page").slice(0, 150) });
                credits += used ?? WORST; bump("fetched");
                if (sc.html) {
                  // capture once: stored before it is read; a refused storage write fails this course's step (C31)
                  const path = `layer2/AU/ondemand/${nx.provider_id}/${runId}/${it.course_id}.html.gz`;
                  const up = await c.storage.from("evidence").upload(path, await gzip(sc.html), { contentType: "application/gzip", upsert: true });
                  const upMd = sc.markdown ? await c.storage.from("evidence").upload(path.replace(/\.html\.gz$/, ".md.gz"), await gzip(sc.markdown), { contentType: "application/gzip", upsert: true }) : { error: null };
                  if (up.error || upMd.error) { bump("failed:storage_refused"); continue }
                  raw = sc.html; text = plainText(sc.html); from = "fetched:" + path; pagePath = path;
                  fee = readFeeScoped(raw, text, nx.mapping, Number(nx.fee_year));
                } else bump("held:no_page");
              } else bump("held:spend_" + String(rs?.refusal || (rs?.repeat ? "repeat" : "refused")));
            }
            if (!fee) { bump(text ? "held:no_fee_block" : "held:no_stored_copy"); continue }
            // s1575: the course's own code must be among the codes its own page gives (C28 proof, recorded by svc_ondemand_admit_v1)
            const codes = readCricosCodes(raw, text, nx.mapping, Number(nx.cricos_window) || 400);
            if (!codes.length) { bump("held:no_cricos_on_page"); continue }
            const code = String(it.course_code || "").toUpperCase();
            if (!codes.includes(code)) { bump("held:cricos_differs"); continue }
            // CF-247 s2211 release 292 section 3: one-code test. A fee is bound only when every CRICOS label window on the page holds exactly one
            // code-shaped token, this course's own (the same list as cricos_label_list). A page with several codes, or no label window, waits for the
            // list route: a gap is better than a fee bound to another course.
            const labelled = readCricosCodes(raw, text, nx.mapping, Number(nx.cricos_window) || 400, { every: true });
            if (!labelled.length) { bump("held:no_cricos_label"); continue }
            if (labelled.length !== 1 || labelled[0] !== code) { bump("held:several_codes_on_page"); continue }
            // s1588 (SS-Pilot B3): a mapping with period_by_label takes the period from the fee's own label; no matching label holds the fee
            const lp = nx.mapping?.fee?.period_by_label?.length ? periodByLabel(fee.text || "", fee.index ?? 0, String(fee.quote || "").length, nx.mapping) : null;
            if (nx.mapping?.fee?.period_by_label?.length && !lp) { bump("held:no_period"); continue }
            const period = String(lp?.period || nx.mapping?.fee?.period || "year");
            rows.push({ course_id: it.course_id, fee_year: Number(nx.fee_year), amount: fee.amount, period, course_years: courseYears(it.duration_value, it.duration_unit),
                        periods_per_year: nx.mapping?.fee?.periods_per_year ?? null, currency_code: "AUD", source_id: nx.source_id,
                        evidence_id: from === "stored" ? it.evidence_id : null, row_text: fee.quote,
                        page_code: code, page_url: String(it.url || ""), page_storage_path: pagePath,
                        source_fee_key: `${code.toLowerCase()}:international:${nx.fee_year}:${period}:page`,
                        notes: `OnDemand engine run ${runId}: ${from === "stored" ? "stored capture" : from}; quote: ${fee.quote}`.slice(0, 900) });
          }
          const ad: any = await rpc("svc_ondemand_admit_v1", { p_run: runId, p_token: token, p_rows: rows, p_cursor: last, p_credits: credits, p_counts: tally });
          for (const k of Object.keys(tally)) delete tally[k];
          if (ad?.counts) for (const [k, n] of Object.entries(ad.counts)) bump("admit:" + k, Number(n) || 0);
          if (stopped || Number(nx.credits_left) - credits <= 0) break;
        }
      } catch (e) { err = String((e as Error)?.message || e).slice(0, 300) }
      const fin: any = await rpc("svc_ondemand_finish_v1", { p_run: runId, p_token: token, p_more: more, p_error: err }).catch((e) => ({ error: String(e?.message || e) }));
      return j({ ok: !err, mode, run_id: runId, examined, more, finish: fin, error: err, worker: WORKER });
    }
    if (mode === "adapter_capture") {
      if (!fc?.secret) return j({ error: "no Firecrawl key", worker: WORKER }, 500);
      const dr = await rpc("svc_adapter_draft_get", { p_draft_id: String(body.draft_id || "") });
      if (!dr?.id) return j({ error: "unknown draft", worker: WORKER }, 404);
      const caps: any[] = [];
      const capAdapters: Record<string, any> = (await rpc("svc_uni_adapters", {}).catch(() => null)) || {};
      const prior: any[] = Array.isArray(dr.captures) ? dr.captures : [];
      for (const [i, sm] of (dr.samples || []).entries()) {
        // v0.17.15: a sample added to the draft is captured on its own; pages already captured are kept, not paid for again
        const kept = prior.find((x: any) => x && x.url === sm.url && !x.error && x.html_path);
        if (kept) { caps.push(kept); continue }
        // v0.17.4: the builder captures the international view when the university's adapter names one
        const capPv = capAdapters?.[dr.provider_id]?.page_view;
        const reqBody = { proxy: FC_PROXY, url: viewApplies(sm.url, capPv) ? withView(sm.url, capPv) : sm.url, formats: ["rawHtml", { type: "screenshot", fullPage: true }], onlyMainContent: false, waitFor: Math.max(3000, Math.min(Number(capPv?.wait_ms ?? 3000), 8000)), timeout: 60000 };
        // v0.94.0 (R7): through the one client (logged as before); a sample page rendered with a 4xx/5xx status is not captured
        const sc = await fcx.scrape(reqBody, { use_case: "adapter_builder", provider_id: dr.provider_id, course_id: sm.course_id || null, url: sm.url }, { timeoutMs: 90000, estimate: 1 });  // fixed: API time-out
        const d = sc.d, rec = sc.rec, used = rec.credits_used ?? 1;
        await rpc("svc_coverage_usage", { p_units: used, p_purpose: "adapter_builder", p_provider_id: dr.provider_id, p_url: sm.url }).catch(() => null);
        const html = sc.html;
        if (!html) { caps.push({ ...sm, error: rec.error || (sc.soft_error ? `page status ${sc.page_status}` : "no page returned"), credits: used }); continue }
        const cc = ["NZ", "CA"].includes(dr.country) ? dr.country : "AU";
        const htmlPath = `layer2/${cc}/adapters/${dr.provider_id}/${dr.id}/${i + 1}.html.gz`;
        await c.storage.from("evidence").upload(htmlPath, await gzip(html), { contentType: "application/gzip", upsert: true });
        let shot: string | null = null, shotPath: string | null = null;
        const shotUrl = d?.data?.screenshot;
        if (typeof shotUrl === "string" && /^https:/.test(shotUrl)) {
          try {
            const img = await fetch(shotUrl, { signal: AbortSignal.timeout(30000) });
            if (img.ok) {
              shotPath = `${dr.provider_id}/${dr.id}/${i + 1}.png`;
              const up = await c.storage.from("adapter-captures").upload(shotPath, new Uint8Array(await img.arrayBuffer()), { contentType: img.headers.get("content-type") || "image/png", upsert: true });
              if (!up.error) { const sg = await c.storage.from("adapter-captures").createSignedUrl(shotPath, 60 * 60 * 24 * 30); shot = sg.data?.signedUrl || null } else shotPath = null;
            }
          } catch { shotPath = null }
        }
        const src = mainJsonScript(html);
        caps.push({ ...sm, title: titleOf(html).slice(0, 200), html_path: htmlPath, screenshot_path: shotPath, screenshot_url: shot, credits: used,
                    json_source: src, blocks: textBlocks(html), leaves: src ? jsonLeaves(pageJson(html, src)) : [] });
      }
      await rpc("svc_adapter_draft_record", { p_draft_id: dr.id, p_kind: "capture", p_data: { captures: caps, worker: WORKER }, p_cost: 0, p_model: null });
      // v0.53.1 (W30): the ledger counts what a capture did (items: sample pages, failed: pages Firecrawl returned none for); it read 0 of 0 before
      const capFailed = caps.filter((x) => x.error).length;
      return j({ ok: true, mode, items: caps.length, failed: capFailed, captured: caps.length - capFailed, worker: WORKER });
    }
    // CF-247 s1931 (design change part C, Platform Admin approval by name 12 Dec 2026 07:38 and 07:59): Layer 3 proposes a missing reading rule for one
    // university (pipeline.layer3_rule_proposals), on route adapter_builder's pinned model, data collection denied; the reader's own functions judge
    // the proposal on the samples (layer3-rules.ts) and the database saves only what they keep, as a draft mapping.
    if (mode === "rule_propose") {
      const pr: any = await rpc("svc_layer3_rule_proposal_get_v1", { p_id: String(body.proposal_id || "") });
      if (!pr?.id) return j({ error: "unknown proposal", worker: WORKER }, 404);
      const model = String(pr.model || ""), profile = String(pr.model_profile || "");
      const record = (result: Record<string, unknown>, cost: number) => rpc("svc_layer3_rule_proposal_record_v1", { p_id: pr.id, p_result: { ...result, prompt: LAYER3_RULES_PROMPT_VERSION, worker: WORKER }, p_cost: cost, p_model: model });
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) {
        const prof = await rpc("layer3_routing_profile_service", { p_code: profile });
        if (prof?.model_identifier === model) { const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof.id }); key = typeof data === "string" ? data : "" }
      }
      if (!model || !key) { await record({ error: !model ? "no pinned model" : "OpenRouter credential unavailable" }, 0); return j({ ok: false, error: "no model or credential", worker: WORKER }, 503) }
      const maxTokens = answerLimit(ws, "adapter_proposal");
      let ans: any = null, cost = 0, err: string | null = null;
      try {
        const r = await cascadeFetch(fetch, { service: "adapter_builder" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
          body: JSON.stringify(layer3RulesRequest(model, pr as Layer3Proposal, maxTokens)), signal: AbortSignal.timeout(90000) });  // fixed: API time-out
        const out = await r.json().catch(() => null);
        cost = callCost(out);
        if (out?.model && !String(out.model).startsWith(model)) err = `answered by ${out.model}, not the pinned model`;
        else if (!r.ok) err = out?.error?.message || `HTTP ${r.status}`;
        else { const ra = readAnswer(out, "adapter_proposal", maxTokens, "layer3 rules"); if (ra.ok) ans = ra.a; else err = ra.error }
      } catch (e) { err = e instanceof Error ? e.message : String(e) }
      if (!ans) { await record({ error: String(err || "no answer").slice(0, 300) }, cost); return j({ ok: false, mode, error: err, worker: WORKER }) }
      const checked = checkLayer3Proposal(ans, pr as Layer3Proposal);
      const saved = await record({ answer: { fee: ans.fee, period: ans.period, period_quote: ans.period_quote, intakes: ans.intakes, reason: String(ans.reason || "").slice(0, 400) }, ...checked }, cost);
      return j({ ok: true, mode, items: 1, kept: Object.keys(checked.blocks), dropped: checked.dropped.length, saved, cost, worker: WORKER });
    }
    if (mode === "adapter_propose") {
      const dr = await rpc("svc_adapter_draft_get", { p_draft_id: String(body.draft_id || "") });
      if (!dr?.id) return j({ error: "unknown draft", worker: WORKER }, 404);
      const model = String(dr.model || ""), profile = String(dr.model_profile || "");
      let key = Deno.env.get("OPENROUTER_API_KEY") || "";
      if (!key) {
        const prof = await rpc("layer3_routing_profile_service", { p_code: profile });
        if (prof?.model_identifier !== model) { await rpc("svc_adapter_draft_record", { p_draft_id: dr.id, p_kind: "error", p_data: { error: "the pinned model's profile was not found" }, p_cost: 0, p_model: model }); return j({ ok: false, error: "pinned model profile not found" }, 503) }
        const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof.id });
        key = typeof data === "string" ? data : "";
      }
      if (!key) { await rpc("svc_adapter_draft_record", { p_draft_id: dr.id, p_kind: "error", p_data: { error: "OpenRouter credential unavailable" }, p_cost: 0, p_model: model }); return j({ ok: false, error: "no credential" }, 503) }
      // v0.19.0 (11 Oct 2026, Platform Admin Fix 4): an answer cut off at the length limit is asked again once, automatically, with a
      // larger limit (4,000 then 8,000 tokens); the tokens and cost of every attempt are recorded, so nothing is spent unseen.
      let ans: any = null, cost = 0, err: string | null = null; const attempts: { max_tokens: number; finish: string | null; prompt_tokens: number | null; completion_tokens: number | null; cost: number }[] = [];
      // v0.54.0 (W32): the two answer limits are settings (reading.answer_tokens.adapter_proposal and _retry); the second is used only when it is larger
      const firstTokens = answerLimit(ws, "adapter_proposal"), retryTokens = answerLimit(ws, "adapter_proposal_retry");
      for (const maxTokens of retryTokens > firstTokens ? [firstTokens, retryTokens] : [firstTokens]) {
        err = null;
        try {
          const req: any = builderRequest(model, dr); req.max_tokens = maxTokens;
          const r = await cascadeFetch(fetch, { service: "adapter_builder" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(req), signal: AbortSignal.timeout(maxTokens > firstTokens ? 150000 : 90000) });  // fixed: API time-out of one call (the larger ask gets longer)
          const out = await r.json().catch(() => null);
          const c = Number(out?.usage?.cost || 0); cost += c;
          const finish = out?.choices?.[0]?.finish_reason ?? null;
          attempts.push({ max_tokens: maxTokens, finish, prompt_tokens: out?.usage?.prompt_tokens ?? null, completion_tokens: out?.usage?.completion_tokens ?? null, cost: c });
          if (out?.model && !String(out.model).startsWith(model)) err = `answered by ${out.model}, not the pinned model`;
          else if (!r.ok) err = out?.error?.message || `HTTP ${r.status}`;
          else if (finish === "length") { err = `the model's answer was too long and was cut off at ${maxTokens.toLocaleString("en-AU")} tokens`; continue }
          else { const ra = readAnswer(out, "adapter_proposal", maxTokens, "the proposal"); if (ra.ok) ans = ra.a; else if (ra.cut) { err = `the model's answer was too long and was cut off at ${maxTokens.toLocaleString("en-AU")} tokens`; continue } else err = "the model's answer was not complete JSON" }  // v0.54.0 (W32): unreadable at the limit counts as cut
        } catch (e) { err = e instanceof Error ? e.message : String(e) }
        break;
      }
      if (!ans && err && /cut off/.test(err)) err += " twice (asked again automatically with a larger limit). Name the fields you need in a comment, or use fewer samples, and ask again";
      else if (!ans && err) err += ". Ask for a proposal again";
      if (!ans) { await rpc("svc_adapter_draft_record", { p_draft_id: dr.id, p_kind: "error", p_data: { error: err || "no answer", attempts, worker: WORKER }, p_cost: cost, p_model: model }); return j({ ok: false, error: err }) }
      const { adapter, dropped } = proposalAdapter(ans);
      const output: any[] = [];
      for (const cp of (dr.captures || []).filter((x: any) => x.html_path)) {
        try { const html = await storedHtml(cp.html_path); output.push({ course: cp.course, code: cp.code, url: cp.url, ...adapterOutput(adapter, html, { title: cp.course, code: cp.code || "", country: dr.country }) }) }
        catch (e) { output.push({ course: cp.course, url: cp.url, error: e instanceof Error ? e.message : String(e) }) }
      }
      await rpc("svc_adapter_draft_record", { p_draft_id: dr.id, p_kind: "proposal", p_data: { reason: String(ans.reason || "").slice(0, 600), adapter, dropped, output, attempts, worker: WORKER }, p_cost: cost, p_model: model });
      return j({ ok: true, mode, items: 1, cost, dropped: dropped.length, worker: WORKER });  // v0.53.1 (W30): one proposal, counted in the ledger
    }
    // v1.0.7 (17 Nov 2026, CF-247 Wave 2, Platform Admin 20:30): the Layer 1 induction field mapping. Called by layer1-ai-induction-mapper with a
    // one-time nonce (public.svc_pilot_issue_nonce). The model is the route layer1_induction_map's one model; the route's caps and holds apply.
    // The answer is returned as given for the mapper to check against the allowed names and security.layer1_parser_spec_validate_v1.
    if (mode === "induction_map") {
      const route = await rpc("svc_layer1_induction_map_route_v1", {});
      const model = String(route?.model || "");
      if (!model) return j({ ok: false, error: "no qualified model is routed for the induction mapping", worker: WORKER }, 409);
      if (route?.held) return j({ ok: false, error: `the induction mapping is held: ${String(route?.held_reason || route?.held_kind || "route held")}`, worker: WORKER }, 409);
      let key = Deno.env.get("OPENROUTER_API_KEY") || ""; if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const maxTokens = inductionAnswerLimit(ws);
      const req = inductionRequest(model, inductionInput(body.input), maxTokens);
      let out: any = null;
      try {
        const r = await cascadeFetch(fetch, { service: "layer1_induction_map" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(req), signal: AbortSignal.timeout(90000) });  // fixed: API time-out
        out = await r.json().catch(() => null);
        if (!r.ok) return j({ ok: false, error: out?.error?.message || `HTTP ${r.status}`, model, worker: WORKER });
      } catch (e) { return j({ ok: false, error: e instanceof Error ? e.message : String(e), model, worker: WORKER }) }
      if (out?.model && !String(out.model).startsWith(model)) return j({ ok: false, error: `answered by ${out.model}, not the routed model`, model, worker: WORKER });
      const ra = readInductionAnswer(out, maxTokens);
      if (!ra.ok) return j({ ok: false, error: ra.error, cost: ra.cost, model, worker: WORKER });
      return j({ ok: true, mode, items: 1, answer: ra.a, cost: ra.cost, model, prompt_version: INDUCTION_PROMPT_VERSION, worker: WORKER });
    }
    // v1.0.9 (17 Nov 2026, CF-247 S2 - BOOST, Platform Admin 21:18 decision 1 and 22:05): Boost extraction through this worker and the Models &
    // services route boost_extract. Job boost-extract calls it inside the overnight window. Each call claims courses with no study load that
    // have a stored course page, in the order of the Boost priority matrix (public.svc_boost_extract_claim), reads each page from Storage, sends
    // only the parts around "full-time" and "part-time" to the route's one model, checks the answer against the WHOLE page (boost.ts) and
    // writes one result line per course to Storage staging-boost/inbound. worker-boost-bulk-ingest loads and settles that file: every row
    // stays shadow until the Platform Admin qualifies the model for the lane (pipeline.boost_model_qualifications). A page with neither word
    // gets its "not stated" row with no model call. A key limit refusal or a spent time budget gives the remaining courses back.
    if (mode === "boost_sentences") {
      // v1.0.18 (Platform Admin 18 Nov 2026 17:02 item 1): read only. For each stored page named by its path in the evidence bucket: the
      // sentences the study load reader takes as a statement for international students, and the load the page check requires for each.
      // No model call, no web fetch, no write to the database or to Storage.
      const paths: string[] = (Array.isArray(body.storage_paths) ? body.storage_paths : []).filter((p: unknown) => typeof p === "string" && p.length > 0 && p.length < 400 && !p.includes("..")).slice(0, BOOST_INSPECT_MAX_PAGES);
      const pages: unknown[] = new Array(paths.length);
      await pool(paths.map((p, i) => ({ p, i })), 4, async (x) => {
        try { pages[x.i] = { storage_path: x.p, ...boostSentenceInspection(await readEvidenceCopy(c, x.p)) } }
        catch (e) { pages[x.i] = { storage_path: x.p, error: (e instanceof Error ? e.message : String(e)).slice(0, 200) } }
      });
      return j({ ok: true, mode, items: pages.length, model_calls: 0, prompt_version: BOOST_STUDY_LOAD_PROMPT_VERSION, pages, worker: WORKER });
    }
    if (mode === "boost_fields_replay") {
      // v1.0.18 (Platform Admin 18 Nov 2026 17:02 item 3): the offline qualification replay of Boost multi-field reading. The caller names
      // stored pages of courses that already hold the field (the held value is the gold answer, chosen by the caller from the catalogue).
      // Each page is read exactly as mode boost_fields reads it (same sections, same prompt, the route's one model, never a fallback) and
      // the checked answer is returned beside nothing else: no claim, no staging file, no candidate row, no catalogue write. The spend is
      // recorded by the route like any call of it.
      const route = await rpc("svc_boost_fields_route_v1", {});
      const model = String(route?.model || "");
      if (!model) return j({ ok: false, error: "no qualified model is routed for Boost multi-field reading", worker: WORKER }, 409);
      if (route?.held) return j({ ok: true, mode, skipped: `the Boost fields route is held: ${String(route?.held_reason || route?.held_kind || "route held")}`, worker: WORKER });
      let key = Deno.env.get("OPENROUTER_API_KEY") || ""; if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const items: any[] = (Array.isArray(body.items) ? body.items : []).filter((x: any) => x && typeof x.storage_path === "string" && x.storage_path && !x.storage_path.includes("..")).slice(0, BOOST_REPLAY_MAX_PAGES);
      const maxTokens = boostFieldsAnswerLimit(ws), secChars = boostFieldsSectionChars(ws);
      const results: unknown[] = new Array(items.length), tally: Record<string, number> = { model_calls: 0, failed: 0, given_back: 0, verified: 0, rejected: 0, not_stated: 0 };
      let cost = 0, stopped: string | null = null;
      const readOne = async (x: { it: any; i: number }) => {
        const it = x.it, ref = it.ref ?? null;
        if (!stopped && Date.now() - t0 > BUDGET_MS - 30000) stopped = "time budget";  // fixed: leaves time to answer
        if (stopped) { results[x.i] = { ref, status: "given_back" }; tally.given_back++; return }
        const lanes: string[] = (Array.isArray(it.lanes) ? it.lanes : []).filter((l: string) => (BOOST_FIELD_LANES as readonly string[]).includes(l));
        try {
          const page = await readEvidenceCopy(c, String(it.storage_path));
          const sec = boostFieldSections(page, lanes, secChars);
          if (!lanes.length || !sec.text) { results[x.i] = { ref, status: "no_signal", selector: sec.selector, fields: lanes.map((l) => ({ lane: l, status: "not_stated", value: null, quote: null, problems: [] })) }; return }
          tally.model_calls++;
          const r = await cascadeFetch(fetch, { service: "boost_fields_extract" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(boostFieldsRequest(model, String(it.title || ""), lanes, sec.text, maxTokens)), signal: AbortSignal.timeout(60000) });  // fixed: API time-out
          const out: any = await r.json().catch(() => null);
          const ra = readBoostAnswer(out, maxTokens); cost += ra.usage.cost;
          const problem = !r.ok ? String(out?.error?.message || `HTTP ${r.status}`).slice(0, 200) : out?.model && !String(out.model).startsWith(model) ? `answered by ${out.model}, not the routed model` : !ra.ok ? ra.error : null;
          if (problem || !ra.ok) { results[x.i] = { ref, status: "failed", note: String(problem) }; tally.failed++; return }
          const flat = boostFlat(page), fields = lanes.map((l) => verifyBoostField(l, (ra as any).a?.[l], flat, page));
          for (const f of fields) tally[f.status] = (tally[f.status] || 0) + 1;
          results[x.i] = { ref, status: "read", selector: sec.selector, fields: fields.map((f) => ({ ...f, quote: f.quote ? f.quote.slice(0, BOOST_REPLAY_QUOTE_CHARS) : null })) };
        } catch (e) {
          if (isKeyLimit(e)) { stopped = String(keyStopped()?.why || KEY_LIMIT_MARK).slice(0, 200); results[x.i] = { ref, status: "given_back" }; tally.given_back++; return }
          results[x.i] = { ref, status: "failed", note: (e instanceof Error ? e.message : String(e)).slice(0, 200) }; tally.failed++;
        }
      }; const par = boostFieldsParallel(ws), list = items.map((it, i) => ({ it, i })); for (let i = 0; i < list.length; i += par) await Promise.all(list.slice(i, i + par).map(readOne));
      return j({ ok: true, mode, items: items.length, ...tally, cost, stopped, model, prompt_version: BOOST_FIELDS_PROMPT_VERSION, check_version: BOOST_FIELDS_CHECK_VERSION, results, worker: WORKER });
    }
    if (mode === "boost_extract") {
      let gate: any = null; for (let i = 0; i < 6; i++) { gate = await rpc("svc_boost_extract_gate", {}); if (gate?.ok || gate?.reason !== "a dispatcher tick is running") break; await new Promise((r) => setTimeout(r, 5000)) }  // fixed: a dispatcher tick lasts about a second; wait and look again, up to about 30 s (as worker-boost-bulk-ingest)
      if (!gate?.ok) return j({ ok: true, mode, skipped: String(gate?.reason || "gate closed"), worker: WORKER });
      const route = await rpc("svc_boost_extract_route_v1", {});
      const model = String(route?.model || "");
      if (!model) return j({ ok: false, error: "no qualified model is routed for Boost extraction", worker: WORKER }, 409);
      if (route?.held) return j({ ok: true, mode, skipped: `the Boost route is held: ${String(route?.held_reason || route?.held_kind || "route held")}`, worker: WORKER });
      let key = Deno.env.get("OPENROUTER_API_KEY") || ""; if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const claim = await rpc("svc_boost_extract_claim", { p_limit: Math.max(1, Math.floor(Number(body.limit) || 1)) });
      const items: any[] = Array.isArray(claim?.items) ? claim.items : [];
      if (!items.length) return j({ ok: true, mode, idle: true, worker: WORKER });
      const batch = String(claim.batch_id), maxTokens = boostAnswerLimit(ws), secChars = boostSectionChars(ws), promptSha = await sha256Hex(BOOST_STUDY_LOAD_SYSTEM);
      const lines: string[] = [], done: Record<string, unknown>[] = [], tally: Record<string, number> = { verified: 0, rejected: 0, failed: 0, released: 0, no_signal: 0, model_calls: 0 };
      let cost = 0, stopped: string | null = null;
      const readOne = async (it: any) => {  // v1.0.12: the pages of a run are read a few at a time (setting reading.boost_extract_parallel); each page is still one call to the one routed model
        if (!stopped && Date.now() - t0 > BUDGET_MS - 30000) stopped = "time budget";  // fixed: leaves time to write the file and settle the claim
        if (stopped) { done.push({ item_key: it.item_key, status: "released" }); tally.released++; return }
        const base = { batch_id: batch, item_key: it.item_key, lane: it.lane, entity: it.entity, entity_id: it.entity_id, evidence_id: it.evidence_id, source_url: it.source_url ?? null,
          prompt_id: BOOST_STUDY_LOAD_PROMPT_ID, prompt_version: BOOST_STUDY_LOAD_PROMPT_VERSION, prompt_sha256: promptSha, at: new Date().toISOString() };
        let row: Record<string, unknown>, called = false, itemCost = 0;
        try {
          const page = await readEvidenceCopy(c, String(it.storage_path));
          const sec = studyLoadSections(page, secChars);
          if (!sec.hits || !sec.text) {  // v1.0.17: a page whose study words are all in fee notes sends nothing, as a page with none
            tally.no_signal++;
            row = boostResultLine(base, { status: "verified", selector: sec.selector, model: null, answer: { study_load: null, basis: null, quote: null, reason: "not_stated" }, verdict: { ok: true, problems: [], quotes_checked: 0 } });
          } else {
            called = true; tally.model_calls++;
            const r = await cascadeFetch(fetch, { service: "boost_extract" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(boostStudyLoadRequest(model, String(it.context?.title || ""), sec.text, maxTokens)), signal: AbortSignal.timeout(60000) });  // fixed: API time-out
            const out: any = await r.json().catch(() => null);
            const ra = readBoostAnswer(out, maxTokens); itemCost = ra.usage.cost; cost += itemCost;
            const problem = !r.ok ? String(out?.error?.message || `HTTP ${r.status}`).slice(0, 200) : out?.model && !String(out.model).startsWith(model) ? `answered by ${out.model}, not the routed model` : !ra.ok ? ra.error : null;
            if (problem || !ra.ok) row = boostResultLine(base, { status: "failed", selector: sec.selector, model, answer: null, verdict: { ok: false, problems: [String(problem)], quotes_checked: 0 }, usage: ra.usage });
            else { const v = verifyStudyLoad(ra.a, boostFlat(page), page); row = boostResultLine(base, { status: v.ok ? "verified" : "rejected", selector: sec.selector, model, answer: ra.a, verdict: v, usage: ra.usage }) }
          }
        } catch (e) {
          if (isKeyLimit(e)) { stopped = String(keyStopped()?.why || KEY_LIMIT_MARK).slice(0, 200); done.push({ item_key: it.item_key, status: "released" }); tally.released++; return }
          row = boostResultLine(base, { status: "failed", selector: "error", model: called ? model : null, answer: null, verdict: { ok: false, problems: [(e instanceof Error ? e.message : String(e)).slice(0, 200)], quotes_checked: 0 } });
        }
        const status = String(row.status); tally[status] = (tally[status] || 0) + 1;
        lines.push(JSON.stringify(row)); done.push({ item_key: it.item_key, status, model_called: called, cost: itemCost });
      }; const par = boostParallel(ws); for (let i = 0; i < items.length; i += par) await Promise.all(items.slice(i, i + par).map(readOne));
      let path: string | null = null, uploadError: string | null = null;
      if (lines.length) {
        path = `inbound/${batch}.ndjson`;
        const up = await c.storage.from("staging-boost").upload(path, new TextEncoder().encode(lines.join("\n") + "\n"), { contentType: "application/x-ndjson", upsert: false });
        if (up.error) { uploadError = up.error.message.slice(0, 200); path = null; for (const d of done) if (d.status !== "released") { d.note = String(d.status); d.status = "released" } }  // nothing was delivered: the courses are read again
      }
      const settled = await rpc("svc_boost_extract_done", { p_batch: batch, p_items: done, p_path: path });
      return j({ ok: !uploadError, mode, items: lines.length, batch, path, ...tally, cost, stopped, ...(uploadError ? { error: `result file not written: ${uploadError}` } : {}), settled, model, worker: WORKER });
    }
    // v1.0.11 (18 Nov 2026, CF-247 S2 - BOOST, Platform Admin 17 Nov 2026 22:05 and 22:45): the Boost model benchmark. Job boost-benchmark calls it
    // while the run named by setting boost.benchmark_label has pages left. Each claimed page is read once and the same parts of it are asked of
    // each candidate model of the route boost_extract_benchmark, one direct call per model (never a fallback); each answer passes the same
    // check as Boost extraction (boost.ts). The answer, verdict, tokens, cost and time of every call are recorded in
    // pipeline.boost_benchmark_items. Nothing is written to Storage staging-boost, to staging or to the catalogue.
    if (mode === "boost_benchmark") {
      const gate = await rpc("svc_boost_benchmark_gate", {});
      if (!gate?.ok) return j({ ok: true, mode, skipped: String(gate?.reason || "gate closed"), worker: WORKER });
      const route = await rpc("svc_boost_benchmark_route_v1", {});
      if (route?.held) return j({ ok: true, mode, skipped: `the benchmark route is held: ${String(route?.held_reason || route?.held_kind || "route held")}`, worker: WORKER });
      const candidates = new Set<string>((Array.isArray(route?.models) ? route.models : []).map((m: any) => String(m?.model_identifier || "")).filter(Boolean));
      let key = Deno.env.get("OPENROUTER_API_KEY") || ""; if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const claim = await rpc("svc_boost_benchmark_claim", { p_pages: Math.max(1, Math.floor(Number(body.limit) || 1)) });
      const pages: any[] = Array.isArray(claim?.pages) ? claim.pages : [];
      if (!pages.length) return j({ ok: true, mode, idle: true, label: claim?.label ?? null, worker: WORKER });
      const maxTokens = boostAnswerLimit(ws), secChars = boostSectionChars(ws);
      const done: Record<string, unknown>[] = [], tally: Record<string, number> = { verified: 0, rejected: 0, failed: 0, no_signal: 0, given_back: 0, model_calls: 0 };
      let cost = 0, stopped: string | null = null;
      for (const pg of pages) {
        const rows: any[] = Array.isArray(pg?.rows) ? pg.rows : [];
        if (!stopped && Date.now() - t0 > BUDGET_MS - 30000) stopped = "time budget";  // fixed: leaves time to record the outcomes
        let page = "", sec: ReturnType<typeof studyLoadSections> | null = null, readError: string | null = null;
        if (!stopped) { try { page = await readEvidenceCopy(c, String(pg.storage_path)); sec = studyLoadSections(page, secChars) } catch (e) { readError = (e instanceof Error ? e.message : String(e)).slice(0, 200) } }
        const pageFlat = boostFlat(page);
        for (const row of rows) {
          if (stopped) { done.push({ id: row.id, state: "queued" }); tally.given_back++; continue }
          if (readError || !sec) { done.push({ id: row.id, state: "failed", selector: "error", verdict: { ok: false, problems: [`stored page not read: ${readError}`], quotes_checked: 0 } }); tally.failed++; continue }
          if (!sec.hits || !sec.text) { done.push({ id: row.id, state: "no_signal", selector: sec.selector, answer: { study_load: null, basis: null, quote: null, reason: "not_stated" }, verdict: { ok: true, problems: [], quotes_checked: 0 } }); tally.no_signal++; continue }
          const model = String(row.model || "");
          if (!candidates.has(model)) { done.push({ id: row.id, state: "failed", selector: sec.selector, verdict: { ok: false, problems: ["the model is not a candidate of the benchmark route"], quotes_checked: 0 } }); tally.failed++; continue }
          const t1 = Date.now();
          try {
            tally.model_calls++;
            const r = await cascadeFetch(fetch, { service: "boost_extract_benchmark" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(boostStudyLoadRequest(model, String(pg.title || ""), sec.text, maxTokens)), signal: AbortSignal.timeout(60000) });  // fixed: API time-out
            const out: any = await r.json().catch(() => null);
            const ra = readBoostAnswer(out, maxTokens), ms = Date.now() - t1; cost += ra.usage.cost;
            const problem = !r.ok ? String(out?.error?.message || `HTTP ${r.status}`).slice(0, 200) : out?.model && !String(out.model).startsWith(model) ? `answered by ${out.model}, not the model asked` : !ra.ok ? ra.error : null;
            if (problem || !ra.ok) { done.push({ id: row.id, state: "failed", selector: sec.selector, verdict: { ok: false, problems: [String(problem)], quotes_checked: 0 }, ...ra.usage, ms }); tally.failed++ }
            else { const v = verifyStudyLoad(ra.a, pageFlat, page); done.push({ id: row.id, state: v.ok ? "verified" : "rejected", selector: sec.selector, answer: ra.a, verdict: v, ...ra.usage, ms }); tally[v.ok ? "verified" : "rejected"]++ }
          } catch (e) {
            if (isKeyLimit(e)) { stopped = String(keyStopped()?.why || KEY_LIMIT_MARK).slice(0, 200); done.push({ id: row.id, state: "queued" }); tally.given_back++; continue }
            done.push({ id: row.id, state: "failed", selector: sec.selector, verdict: { ok: false, problems: [(e instanceof Error ? e.message : String(e)).slice(0, 200)], quotes_checked: 0 }, ms: Date.now() - t1 }); tally.failed++;
          }
        }
      }
      const settled = await rpc("svc_boost_benchmark_done", { p_items: done });
      return j({ ok: true, mode, label: claim?.label ?? null, pages: pages.length, ...tally, cost, stopped, settled, worker: WORKER });
    }
    // v1.0.16 (18 Nov 2026, CF-247 S2 - BOOST, Platform Admin 07:08 decision 3 and 10:10): Boost multi-field reading. Job boost-fields calls it.
    // Each claimed course's stored page is read once and one call to the route boost_fields_extract's one model asks for every Boost gap field
    // the course is missing (course description, delivery mode, intakes, tuition fee, entry requirements), in the order of the Boost priority
    // matrix (public.svc_boost_fields_claim). Each answer is checked against the WHOLE page (boost-fields.ts). The results are written to Storage
    // staging-boost/fields and to pipeline.boost_field_candidates, all shadow: nothing is admitted here; each field's owner rule decides.
    if (mode === "boost_fields") {
      const gate = await rpc("svc_boost_fields_gate", {});
      if (!gate?.ok) return j({ ok: true, mode, skipped: String(gate?.reason || "gate closed"), worker: WORKER });
      const route = await rpc("svc_boost_fields_route_v1", {});
      const model = String(route?.model || "");
      if (!model) return j({ ok: false, error: "no qualified model is routed for Boost multi-field reading", worker: WORKER }, 409);
      if (route?.held) return j({ ok: true, mode, skipped: `the Boost fields route is held: ${String(route?.held_reason || route?.held_kind || "route held")}`, worker: WORKER });
      let key = Deno.env.get("OPENROUTER_API_KEY") || ""; if (!key) { const prof = await rpc("layer3_routing_profile_service", { p_code: AI_MATCH_PROFILE }).catch(() => null); const { data } = await c.rpc("layer3_provider_credential_resolve_service", { p_profile_id: prof?.id }); key = typeof data === "string" ? data : "" }
      if (!key) return j({ ok: false, error: "OpenRouter credential unavailable", worker: WORKER }, 503);
      const claim = await rpc("svc_boost_fields_claim", { p_limit: Math.max(1, Math.floor(Number(body.limit) || 1)) });
      const items: any[] = Array.isArray(claim?.items) ? claim.items : [];
      if (!items.length) return j({ ok: true, mode, idle: true, worker: WORKER });
      const batch = String(claim.batch_id), maxTokens = boostFieldsAnswerLimit(ws), secChars = boostFieldsSectionChars(ws), promptSha = await sha256Hex(BOOST_FIELDS_SYSTEM);
      const lines: string[] = [], done: Record<string, unknown>[] = [], tally: Record<string, number> = { read: 0, no_signal: 0, failed: 0, released: 0, model_calls: 0, verified: 0, rejected: 0, not_stated: 0 };
      let cost = 0, stopped: string | null = null;
      const readOne = async (it: any) => {
        if (!stopped && Date.now() - t0 > BUDGET_MS - 30000) stopped = "time budget";  // fixed: leaves time to write the file and settle the claim
        if (stopped) { done.push({ item_key: it.item_key, status: "released" }); tally.released++; return }
        const lanes: string[] = (Array.isArray(it.lanes) ? it.lanes : []).filter((l: string) => (BOOST_FIELD_LANES as readonly string[]).includes(l));
        let status = "read", called = false, itemCost = 0, fields: BoostFieldVerdict[] = [], note: string | null = null, selector = "error";
        try {
          const page = await readEvidenceCopy(c, String(it.storage_path));
          const sec = boostFieldSections(page, lanes, secChars); selector = sec.selector;
          if (!sec.text) { status = "no_signal"; fields = lanes.map((l) => ({ lane: l, status: "not_stated", value: null, quote: null, problems: [] })) }
          else {
            called = true; tally.model_calls++;
            const r = await cascadeFetch(fetch, { service: "boost_fields_extract" }, "https://openrouter.ai/api/v1/chat/completions", { method: "POST", headers: { authorization: `Bearer ${key}`, "content-type": "application/json" }, body: JSON.stringify(boostFieldsRequest(model, String(it.context?.title || ""), lanes, sec.text, maxTokens)), signal: AbortSignal.timeout(60000) });  // fixed: API time-out
            const out: any = await r.json().catch(() => null);
            const ra = readBoostAnswer(out, maxTokens); itemCost = ra.usage.cost; cost += itemCost;
            const problem = !r.ok ? String(out?.error?.message || `HTTP ${r.status}`).slice(0, 200) : out?.model && !String(out.model).startsWith(model) ? `answered by ${out.model}, not the routed model` : !ra.ok ? ra.error : null;
            if (problem || !ra.ok) { status = "failed"; note = String(problem) }
            else { const flat = boostFlat(page); fields = lanes.map((l) => verifyBoostField(l, (ra as any).a?.[l], flat, page)) }  // v1.0.18: the page itself too (currency signs)
          }
        } catch (e) {
          if (isKeyLimit(e)) { stopped = String(keyStopped()?.why || KEY_LIMIT_MARK).slice(0, 200); done.push({ item_key: it.item_key, status: "released" }); tally.released++; return }
          status = "failed"; note = (e instanceof Error ? e.message : String(e)).slice(0, 200);
        }
        tally[status] = (tally[status] || 0) + 1; for (const f of fields) tally[f.status] = (tally[f.status] || 0) + 1;
        const line = { kind: "boost_fields", batch_id: batch, item_key: it.item_key, entity: "course", entity_id: it.entity_id, evidence_id: it.evidence_id, source_url: it.source_url ?? null,
          provider: called ? "openrouter" : null, model: called ? model : null, prompt_id: BOOST_FIELDS_PROMPT_ID, prompt_version: BOOST_FIELDS_PROMPT_VERSION, prompt_sha256: promptSha,
          selector, check_version: BOOST_FIELDS_CHECK_VERSION, status, note, fields, at: new Date().toISOString() };
        lines.push(JSON.stringify(line)); done.push({ item_key: it.item_key, status, model_called: called, cost: itemCost, note, selector, fields });
      }; const par = boostFieldsParallel(ws); for (let i = 0; i < items.length; i += par) await Promise.all(items.slice(i, i + par).map(readOne));
      let path: string | null = null, uploadError: string | null = null;
      if (lines.length) {
        path = `fields/${batch}.ndjson`;
        const up = await c.storage.from("staging-boost").upload(path, new TextEncoder().encode(lines.join("\n") + "\n"), { contentType: "application/x-ndjson", upsert: false });
        if (up.error) { uploadError = up.error.message.slice(0, 200); path = null }
      }
      const settled = await rpc("svc_boost_fields_done", { p_batch: batch, p_items: done, p_path: path, p_model: model, p_prompt_version: BOOST_FIELDS_PROMPT_VERSION });
      return j({ ok: !uploadError, mode, items: items.length, batch, path, ...tally, cost, stopped, ...(uploadError ? { error: `result file not written: ${uploadError}` } : {}), settled, model, worker: WORKER });
    }
    // v0.17.16 (CF-247, 8 Oct 2026): Storage & retention. Removes adapter builder screenshots older than 7 days for a purge run a Platform
    // Admin queued; files are removed through Storage (never by deleting storage rows), up to 20 batches of 100 a call, and every batch is reported.
    // v0.17.18 (CF-247 Rule 6, 8 Oct 2026): read the stored page of each listed course and report every CRICOS-shaped code on it
    // (six digits and a letter). Read only; the database decides whether the course's own code is there.
    // v0.17.19 (CF-247 Phase 2, 8 Oct 2026): side-by-side replay of a stored register archive. One engine per call (the
    // register adapter, or the copy of today's Layer 1 code); records are saved for the database to compare. Read only.
    if (mode === "register_replay") {
      const n = await rpc("svc_register_replay_next_v3", {});
      if (!n?.run_id) return j({ ok: true, mode, idle: true, worker: WORKER });
      try {
      // fields are compared by a cheap hash (FNV-1a, two 32-bit lanes); the full fields are sent only when the run keeps them
      const fnv = (t: string) => { let a = 0x811c9dc5, b = 0x01000193 ^ 0x5bd1e995; for (let i = 0; i < t.length; i++) { const c = t.charCodeAt(i); a = Math.imul(a ^ c, 0x01000193); b = Math.imul(b ^ c, 0x5bd1e995) } return (a >>> 0).toString(16).padStart(8, "0") + (b >>> 0).toString(16).padStart(8, "0") };
      const hashOf = (x: Record<string, string>) => fnv(JSON.stringify(Object.keys(x).sort().map((k) => [k, x[k]])));
      const save = async (recs0: any[], pos: number | null, final: boolean) => {
        const seenK = new Map<string, number>(), recs = recs0.map((r) => { const n = (seenK.get(r.k) || 0) + 1; seenK.set(r.k, n); return n === 1 ? r : { ...r, k: `${r.k}#${n}` } });
        for (let i = 0; i < recs.length; i += 1000)
          await rpc("svc_register_replay_save_v2", { p_run_id: n.run_id, p_engine: n.engine, p_rows: recs.slice(i, i + 1000), p_pos: pos, p_final: final && i + 1000 >= recs.length, p_error: null });
        if (!recs.length) await rpc("svc_register_replay_save_v2", { p_run_id: n.run_id, p_engine: n.engine, p_rows: [], p_pos: pos, p_final: final, p_error: null });
      };
      try {
        if (n.spec?.format === "html_pages") {
          // v0.17.21: a register published as web pages; the run lists its stored Layer 1 batch files, three are read a call
          const paths: string[] = Array.isArray(n.paths) ? n.paths : [];
          if (!paths.length) throw Error("replay run lists no stored files");
          const from = Number(n.pos || 0), to = Math.min(from + 3, paths.length);
          const batch: any[] = [];
          for (const path of paths.slice(from, to)) {
            const { data, error } = await c.storage.from("evidence").download(path);
            if (error || !data) throw Error(`stored file missing: ${path}`);
            const parsed = JSON.parse(await data.text());
            const list = Array.isArray(parsed) ? parsed : Array.isArray(parsed?.providers) ? parsed.providers : Array.isArray(parsed?.items) ? parsed.items : null;
            if (!list) throw Error(`stored file is not a provider batch: ${path}`);
            batch.push(...list);
          }
          const recs0 = n.engine === "adapter" ? htmlAdapterRecords(n.spec, batch) : n.code === "nz_nzqa" ? nzqaReferenceRecords(batch) : null;
          if (!recs0) throw Error(`no reference reader for ${n.code}`);
          const recs = recs0.map((r) => { const h = hashOf(r.x); return n.keep_fields ? { k: r.k, f: h, h, x: r.x } : { k: r.k, f: h, h } });
          const last = to >= paths.length;
          await save(recs, to, last);
          return j({ ok: true, mode, run_id: n.run_id, engine: n.engine, from, files: to - from, providers: batch.length, records: recs.length, total: paths.length, final: last, worker: WORKER });
        }
        if (n.spec?.format === "text_items") {
          // v0.17.26: a catalogue stored as one page or JSON file; the reference is a copy of the worker's own reader (cf247-register-ca-ref.ts)
          const path = String(n.storage_path);
          const { data, error } = await c.storage.from("evidence").download(path);
          if (error || !data) throw Error(error?.message || "stored file missing");
          const bytes = new Uint8Array(await data.arrayBuffer());
          const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))].map((x) => x.toString(16).padStart(2, "0")).join("");
          if (n.zip_hash && hash !== n.zip_hash) throw Error("stored file does not match its recorded hash");
          const text = new TextDecoder().decode(bytes), key = String(n.spec.key);
          let recs0: { k: string; x: Record<string, string> }[];
          if (n.engine === "adapter") recs0 = itemsAdapterRecords(n.spec, text);
          else {
            const fn = (caRef as any)["ref_" + String(n.code || "").replace(/^ca_/, "")];
            if (typeof fn !== "function") throw Error(`no reference reader for ${n.code}`);
            recs0 = (fn(text) as any[]).map((r) => { const x = { ...r }; if (key !== "provider_code") { delete x.provider_code; delete x.provider_name } return { k: String(r[key] ?? ""), x: itemsText(x) } });
          }
          const recs = recs0.map((r) => { const h = hashOf(r.x); return n.keep_fields ? { k: r.k, f: h, h, x: r.x } : { k: r.k, f: h, h } });
          await save(recs, 1, true);
          return j({ ok: true, mode, run_id: n.run_id, engine: n.engine, records: recs.length, final: true, worker: WORKER });
        }
        if (n.spec?.format === "xlsx_tables") {
          // v0.17.22: a statistics workbook (PRISMS, QILT); the whole stored workbook is read in one call
          const path = String(n.storage_path);
          const { data, error } = await c.storage.from("evidence").download(path);
          if (error || !data) throw Error(error?.message || "stored workbook missing");
          const bytes = new Uint8Array(await data.arrayBuffer());
          const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))].map((x) => x.toString(16).padStart(2, "0")).join("");
          if (n.zip_hash && hash !== n.zip_hash) throw Error("stored workbook does not match its recorded hash");
          const ctx = n.spec?.lookups ? await rpc("svc_prisms_context", {}) : {};
          const recs0 = n.engine === "adapter" ? xlsxAdapterRecords(n.spec, bytes, path, ctx)
            : n.code === "au_prisms_sa4" ? prismsReferenceRecords(bytes, ctx) : String(n.code || "").startsWith("au_qilt_") ? qiltReferenceRecords(bytes, path) : null;
          if (!recs0) throw Error(`no reference reader for ${n.code}`);
          const recs = recs0.map((r) => { const h = hashOf(r.x); return n.keep_fields ? { k: r.k, f: h, h, x: r.x } : { k: r.k, f: h, h } });
          await save(recs, 1, true);
          return j({ ok: true, mode, run_id: n.run_id, engine: n.engine, records: recs.length, final: true, worker: WORKER });
        }
        const { data, error } = await c.storage.from("evidence").download(String(n.storage_path));
        if (error || !data) throw Error(error?.message || "stored archive missing");
        const zipBytes = new Uint8Array(await data.arrayBuffer());
        const hash = [...new Uint8Array(await crypto.subtle.digest("SHA-256", zipBytes))].map((x) => x.toString(16).padStart(2, "0")).join("");
        if (n.zip_hash && hash !== n.zip_hash) throw Error("stored archive does not match its recorded hash");
        const from = Number(n.pos || 0), to = from + 4000;
        const out0 = n.engine === "adapter" ? await adapterRecords(n.spec, zipBytes, from, to) : await referenceRecords(zipBytes, from, to, Boolean(n.spec?.sets)), recs0 = out0.recs;
        const recs = recs0.map((r) => { const h = hashOf(r.x); return n.keep_fields ? { k: r.k, f: r.f, h, x: r.x } : { k: r.k, f: r.f, h } });
        const last = (out0 as any).done ?? (to >= out0.total);
        await save(recs, (out0 as any).next ?? Math.min(to, out0.total), last);
        return j({ ok: true, mode, run_id: n.run_id, engine: n.engine, from, records: recs.length, total: out0.total, final: last, worker: WORKER });
      } catch (e) {
        await rpc("svc_register_replay_save_v2", { p_run_id: n.run_id, p_engine: n.engine, p_rows: [], p_pos: null, p_final: true, p_error: String((e as Error)?.message || e).slice(0, 300) }).catch(() => null);
        return j({ ok: false, mode, error: String((e as Error)?.message || e), worker: WORKER });
      }
      } finally { await rpc("svc_register_replay_release", { p_run_id: n.run_id }).catch(() => null) }
    }
    // page_codes: retired 18 Oct 2026 (nothing ran it in 30 days; Platform Admin 11:58 "retire what is not used").
    if (mode === "retention_files") {
      const runId = String(body.run_id || "");
      let removed = 0, bytes = 0, finished = false, error: string | null = null;
      for (let b = 0; b < 20; b++) {
        const next: any[] = (await rpc("svc_retention_files_next", { p_run_id: runId, p_limit: 100 }).catch(() => [])) || [];
        if (!next.length) { finished = true; break }
        // v0.17.17: each file names its bucket (adapter-captures for screenshots, evidence for unreferenced evidence)
        const buckets = [...new Set(next.map((x) => String(x.bucket || "adapter-captures")))];
        for (const bk of buckets) {
          const { error: e } = await c.storage.from(bk).remove(next.filter((x) => String(x.bucket || "adapter-captures") === bk).map((x) => x.name));
          if (e) { error = e.message || String(e); break }
        }
        if (error) break
        const n = next.length, s = next.reduce((a, x) => a + Number(x.size || 0), 0);
        removed += n; bytes += s;
        await rpc("svc_retention_files_done", { p_run_id: runId, p_removed: n, p_bytes: s, p_finished: false, p_error: null }).catch(() => null);
      }
      if (finished || error) await rpc("svc_retention_files_done", { p_run_id: runId, p_removed: 0, p_bytes: 0, p_finished: finished && !error, p_error: error }).catch(() => null);
      return j({ ok: !error, mode, removed, bytes, finished, error, worker: WORKER });
    }
    if (mode === "fc_probe") {
      if (!fc?.secret) return j({ error: "no Firecrawl key", workerVersion: WORKER }, 500);
      const pages: { url: string; course?: string; code?: string; country?: string; provider_id?: string; course_id?: string }[] = (Array.isArray(body.pages) ? body.pages : []).slice(0, 10);
      const s = { read_proxy: "auto", read_wait_ms: 3000, read_timeout_ms: 60000, read_location: true, read_formats: ["rawHtml"], ...(body.options || {}) };
      const out: unknown[] = [];
      await pool(pages, 5, async (pg) => {
        if (!isTarget(pg.provider_id || null) && pg.provider_id) { out.push({ url: pg.url, skipped: "not a target university" }); return }
        const reqBody: Record<string, unknown> = scrapeBody(pg.url, s, pg.country || "");
        if (Array.isArray(s.actions)) reqBody.actions = s.actions;
        // v0.94.0 (R7): through the one client (logged with readOutcome as before). The probe shows what Firecrawl returned, error pages included;
        // it stores nothing, so it reads the reply's page itself (pageHtml) rather than the client's accepted page.
        const sc = await fcx.scrape(reqBody, { use_case: "probe", provider_id: pg.provider_id || null, course_id: pg.course_id || null, url: pg.url }, { timeoutMs: 100000, estimate: 1 });  // fixed: API time-out
        const d = sc.d, rec = sc.rec, http = sc.http;
        const html = pageHtml(d), text = html ? htmlToText(html) : "";
        const idb = html ? identity(html, text, String(pg.course || ""), String(pg.code || ""), false, pg.country || "") : null;
        const used = rec.credits_used ?? 1;
        await rpc("svc_coverage_usage", { p_units: used, p_purpose: "fc_probe", p_provider_id: pg.provider_id || null, p_url: pg.url }).catch(() => null);
        out.push({ url: pg.url, http, page_status: rec.page_status, error: rec.error, credits: used, proxy: rec.proxy_used, scrape_id: rec.scrape_id, title: titleOf(html).slice(0, 160) || d?.data?.metadata?.title || null, h1: h1Of(html).slice(0, 160), text_chars: text.length,
                   page: html ? inspectPage(html) : null, text_found: html && s.text_find ? (() => { let r: RegExp; try { r = new RegExp(String(s.text_find), "gi") } catch { return null } return [...text.matchAll(r)].slice(0, 12).map((m) => text.slice(Math.max(0, (m.index || 0) - 120), (m.index || 0) + 240)) })() : null, json_shape: html && s.json_source ? (s.json_find ? jsonFind(s.json_root ? jsonAt(pageJson(html, String(s.json_source)), String(s.json_root)) : pageJson(html, String(s.json_source)), String(s.json_find), Number(s.json_limit || 80)) : jsonShape(pageJson(html, String(s.json_source)), 5)) : null,
                   code_found: !!(pg.code && text.includes(String(pg.code))), identity: idb, warning: d?.data?.warning || rec.meta?.warning || null, intakes: idb ? intakes(text) : null, english: idb ? english(text) : null, fee: idb ? fee(text, currencyFor(pg.country)).value : null });
      });
      return j({ ok: true, mode, options: s, pages: out, ms: Date.now() - t0, worker: WORKER });
    }
    if (mode === "fc_run") {
      const runId = String(body.run_id || "");
      if (!/^[0-9a-f-]{36}$/i.test(runId)) return j({ error: "run_id required", workerVersion: WORKER }, 400);
      if (!fc?.secret) return j({ error: "no Firecrawl key", workerVersion: WORKER }, 500);
      const tally: Record<string, number> = {}; let credits = 0, calls = 0, stopReason: string | null = null;
      const WALL_MS = 95000; // under the database's 120-second wait for a worker call, so other scheduled calls are not held up
      // v0.94.0 (R7): through the one client; the run writes each call's log itself after the identity check (defer), with its final outcome
      const fcCall = async (endpoint: "scrape" | "search", reqBody: Record<string, unknown>, ctx: { run_id: string; item_id: string; use_case: string; provider_id: string | null; course_id: string | null; url: string | null }, estimate: number) => {
        const left = WALL_MS - (Date.now() - t0);
        if (reqBody.timeout) reqBody.timeout = Math.max(10000, Math.min(Number(reqBody.timeout), left - 15000));
        const timeoutMs = Math.max(5000, Math.min(Number(reqBody.timeout || 45000) + 15000, left - 3000));  // fixed: API time-out inside the worker call's wall clock
        const res = endpoint === "scrape" ? await fcx.scrape(reqBody, { ...ctx, url: ctx.url || null }, { timeoutMs, estimate, defer: true }) : await fcx.search(reqBody, { ...ctx, url: ctx.url || null }, { timeoutMs, estimate, defer: true });
        const used = res.rec.credits_used ?? 0;
        calls++; credits += used; fcRemaining -= used;
        if (used > 0) await rpc("svc_coverage_usage", { p_units: used, p_purpose: ctx.use_case === "read_page" ? "fc_read" : "fc_search", p_provider_id: ctx.provider_id, p_url: ctx.url || String(reqBody.query || "") }).catch(() => null);
        return { d: res.d, rec: res.rec, log: res.log, sc: res };
      };
      while (Date.now() - t0 < WALL_MS - 60000) {
        const next = await rpc("svc_fc_run_next", { p_run_id: runId, p_limit: 0 });
        const run = next?.run || {}; const s = run.settings || {};
        if (run.status !== "running") { stopReason = run.status || "not_running"; break }
        const batch = await rpc("svc_fc_run_next", { p_run_id: runId, p_limit: Math.min(Math.max(Number(s.run_batch_per_call || 40), 1), 200) });
        const items: { id: string; course_id: string; provider_id: string; country: string; url: string | null; input: any; result: any }[] = batch?.items || [];
        if (!items.length) { stopReason = batch?.run?.status === "running" ? "nothing_left" : batch?.run?.status || "done"; break }
        // v0.21.4: the day's Firecrawl share for reading (or the day's billed total) used: the run waits for tomorrow
        if (Number(await rpc("svc_fc_budget_left", { p_purpose: "fc_read" }).catch(() => 0)) < 10) { stopReason = "daily_budget"; for (const it of items) await rpc("svc_fc_run_record", { p_item_id: it.id, p_outcome: "retry", p_result: null, p_credits: 0 }); break }
        if (fcRemaining < 10) { stopReason = "plan_reserve"; for (const it of items) await rpc("svc_fc_run_record", { p_item_id: it.id, p_outcome: "retry", p_result: null, p_credits: 0 }); break }
        await pool(items, Math.min(Math.max(Number(s.run_concurrency || 12), 1), 50), async (it) => {
          const ctx = { run_id: runId, item_id: it.id, use_case: String(run.use_case), provider_id: it.provider_id, course_id: it.course_id, url: it.url };
          // not enough of this worker call's time left for one more Firecrawl call: back to the queue, untouched
          if (WALL_MS - (Date.now() - t0) < 30000) { await rpc("svc_fc_run_record", { p_item_id: it.id, p_outcome: "retry", p_result: it.result ?? null, p_credits: 0 }); tally.deferred = (tally.deferred || 0) + 1; return }
          let outcome = "error", result: Record<string, unknown> = {}, used = 0;
          try {
            if (run.use_case === "read_page") {
              const u = new URL(String(it.url));
              if (!robotsAllows(await robotsFor(u), u.pathname + u.search)) {
                outcome = "robots_disallowed";
                await rpc("svc_coverage_read_record", { p_course_id: it.course_id, p_read_status: "robots_disallowed", p_http_status: null, p_fetched_via: null, p_identity_basis: null, p_storage_path: null, p_sha256: null, p_candidates: null });
              } else {
                const proxy = String(s.read_proxy || "auto").toLowerCase();
                const { d, rec, log, sc: fcSc } = await fcCall("scrape", scrapeBody(String(it.url), s, it.country), ctx, /stealth|enhanced/.test(proxy) ? 5 : 1);
                used = rec.credits_used || 0;
                const html = pageHtml(d); const text = html ? htmlToText(html) : "";
                outcome = readOutcome(rec, html, text.length);
                let identityBasis: string | null = null, path: string | null = null, sha: string | null = null, candidates: unknown = null, readStatus: string | null = null;
                const finalUrl = String(d?.data?.metadata?.sourceURL || d?.data?.metadata?.url || it.url);
                const ad = adapters[it.provider_id];
                const adHit = ad && html ? applyAdapter(ad, html, { title: String(it.input?.course || ""), code: String(it.input?.code || ""), country: it.country || "", status: it.input?.page_status }, VERSION) : null;
                if (adHit?.json_found && adHit.identity && outcome === "thin") outcome = "read";
                if (outcome === "read") {
                  identityBasis = identity(html, text, String(it.input?.course || ""), String(it.input?.code || ""), it.input?.page_status === "ambiguous", it.country || "");
                  if (identityBasis === "field_award" && staleCalendarUrl(finalUrl)) identityBasis = null;
                  if (!identityBasis && adHit?.identity) identityBasis = adHit.identity;
                  readStatus = identityBasis ? "read" : "identity_mismatch"; outcome = identityBasis ? "read_course_page" : "read_other_page";
                  const textSha = await sha256(new TextEncoder().encode(normText(text)));
                  if (identityBasis && textSha === await rpc("svc_coverage_text_sha", { p_course_id: it.course_id }).catch(() => null)) { path = null; sha = null } // v0.32.0: unchanged page, copy in use kept
                  else {
                    const gz = await gzip(html); sha = await sha256(new TextEncoder().encode(html));
                    path = `layer2/${["NZ", "CA"].includes(it.country) ? it.country : "AU"}/coverage/${it.provider_id}/${it.course_id}/${sha}.html.gz`;
                    const up = await c.storage.from("evidence").upload(path, gz, { contentType: "application/gzip", upsert: true });
                    if (up.error) { path = null; sha = null }
                  }
                  candidates = identityBasis ? (adHit?.candidates && (adHit.json_found || identityBasis.startsWith("adapter_") || Object.keys(adHit.patterns_found || {}).length > 0) ? { ...(adHit.candidates as Record<string, unknown>), final_url: finalUrl }
                                                : { final_url: finalUrl, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), fee: fee(text, currencyFor(it.country)), english: english(text), intakes: intakes(text), intake_context: intakeEvidence(text), extractor: VERSION })
                                             : { final_url: finalUrl, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200) };
                  if (candidates && typeof candidates === "object") (candidates as Record<string, unknown>).text_sha = textSha;
                } else if (outcome === "blocked") readStatus = "blocked";
                else if (outcome === "not_found") readStatus = "fetch_failed";
                else if (outcome === "thin") readStatus = "too_thin";
                if (readStatus) await rpc("svc_coverage_read_record", { p_course_id: it.course_id, p_read_status: readStatus, p_http_status: rec.page_status ?? 200, p_fetched_via: "firecrawl", p_identity_basis: identityBasis, p_storage_path: path, p_sha256: sha, p_candidates: candidates });
                if (path && readStatus) await keepFormats(path, fcSc);  // v0.99.0: markdown (and a screenshot when the profile asks) kept beside the page HTML, same evidence
                await rpc("svc_fc_call_log", { p: { ...log, outcome } }).catch(() => null);
                result = { page_status: rec.page_status, proxy_used: rec.proxy_used, scrape_id: rec.scrape_id, identity_basis: identityBasis, error: rec.error, final_url: finalUrl,
                           found: candidates && identityBasis ? { intakes: (candidates as any).intakes, english: (candidates as any).english?.ielts_overall ?? null, fee: (candidates as any).fee?.value ?? null } : null };
              }
            } else if (run.use_case === "find_page") {
              const { d, rec, log } = await fcCall("search", searchBody(it.input || {}, s, it.country), { ...ctx, url: null }, 2);
              used = rec.credits_used || 0;
              if (!rec.success) { outcome = rec.http === 429 ? "rate_limited" : "fc_error"; result = { error: rec.error } }
              else {
                const found = searchCandidates(it.input || {}, searchResults(d), Number(s.find_min_title_match ?? 0.6));
                outcome = found.outcome; result = { candidates: found.candidates, top: found.top };
                // v0.17.0 (Platform Admin 23:41): every search result is kept in the evidence bucket with the run
                try {
                  const body = JSON.stringify({ run_id: runId, item_id: it.id, course_id: it.course_id, query: searchBody(it.input || {}, s, it.country).query, at: new Date().toISOString(), results: searchResults(d) });
                  const sp = `layer2/${["NZ", "CA"].includes(it.country) ? it.country : "AU"}/firecrawl/search/${runId}/${it.id}.json.gz`;
                  const up = await c.storage.from("evidence").upload(sp, await gzip(body), { contentType: "application/gzip", upsert: true });
                  if (!up.error) result.search_path = sp;
                } catch { /* the run carries on; the call log keeps the outcome */ }
                if (found.candidates.length) { const b = await rpc("svc_fc_find_bind", { p_item_id: it.id, p_candidates: found.candidates }); result.bind = b; if (b !== "bound") outcome = `found_not_bound_${b}` }
              }
              await rpc("svc_fc_call_log", { p: { ...log, outcome } }).catch(() => null);
            }
          } catch (e) { outcome = "error"; result = { error: e instanceof Error ? e.message : String(e) } }
          const retry = ["rate_limited", "timeout", "fc_error", "error", "server_error"].includes(outcome) && !(Number(it.result?.tries || 0) >= 1);  // v0.94.0 (R7): a page Firecrawl rendered with a 5xx status is tried once more, like a Firecrawl error
          if (retry) { result.tries = 1 }
          await rpc("svc_fc_run_record", { p_item_id: it.id, p_outcome: retry ? "retry" : outcome, p_result: result, p_credits: used });
          tally[outcome] = (tally[outcome] || 0) + 1;
        });
        if (tally.rate_limited && tally.rate_limited >= 3) { stopReason = "rate_limited"; break }
      }
      return j({ ok: true, mode, run_id: runId, tally, calls, credits, stop: stopReason, ms: Date.now() - t0, workerVersion: VERSION, worker: WORKER });
    }
    // s891 (20 Nov 2026, CF-247 session S1-CourseLink-2027-CRICOS, Platform Admin 22:58 AEDT): mode link_year_rollover. The caller (security.link_rollover_tick_v1,
    // run inside the job link-refresh) sends held official course pages whose address carries a past curriculum year. Each is tried at the upcoming year, the current
    // year, the year before and then at the held address (link-rollover.ts), each by a plain read only (robots.txt respected; never Firecrawl, never a model). The first
    // address that answers on the same host, is not a "not found" or "no longer offered" page and is proved this course's page by the platform's identity rule (the exact
    // CRICOS code in Australia) is kept as a stored copy (the read lane's own path and format) and returned; the database decides (security.link_rollover_record_v1).
    if (mode === "link_year_rollover") {
      const items: { item_id: string; course_id: string; provider_id: string; url: string; code: string; title: string; country: string; stored_path?: string | null; stored_sha?: string | null }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 40);  // fixed: bound on one call (fetches and response size)
      const now = Number(body.now_year) || new Date().getUTCFullYear();
      const minChars = Number(body.min_chars) > 0 ? Number(body.min_chars) : 1500;
      const markers: string[] = Array.isArray(body.markers) ? body.markers.map(String) : [];
      const out: unknown[] = [];
      await pool(items, Math.min(Math.max(1, Number(body.at_once) || 4), 8), async (it) => {  // fixed: at most 8 courses at once on one call
        const tries: { url: string; year: number | null; http: number | null; final_url: string | null; reason: string; identity?: string | null }[] = [];
        let chosen: Record<string, unknown> | null = null;
        for (const cand of yearCandidates(it.url, now)) {
          if (Date.now() - t0 > BUDGET_MS) { tries.push({ url: cand.url, year: cand.year, http: null, final_url: null, reason: "call_time_used" }); break }
          let http: number | null = null, finalUrl = cand.url, html = "";
          try {
            const u = new URL(cand.url);
            if (!robotsAllows(await robotsFor(u), u.pathname + u.search)) { tries.push({ url: cand.url, year: cand.year, http: null, final_url: null, reason: "robots_disallowed" }); continue }
            const r = await fetch(u, { headers: { "user-agent": UA, accept: "text/html,application/xhtml+xml" }, redirect: "follow", signal: AbortSignal.timeout(20000) });  // fixed: API time-out
            http = r.status; finalUrl = r.url || cand.url;
            if (r.ok && /html/i.test(r.headers.get("content-type") || "html")) html = await r.text();
          } catch { http = null }
          const text = html ? htmlToText(html) : "";
          const ad = html && adapters[it.provider_id] ? applyAdapter(adapters[it.provider_id], html, { title: it.title, code: it.code, country: it.country || "", status: "bound" }, VERSION) : null;
          const ans = pageAnswer({ http, requested: cand.url, finalUrl, year: cand.year, text, minChars, markers, jsonIdentity: !!(ad?.json_found && ad.identity) });
          if (!ans.ok) { tries.push({ url: cand.url, year: cand.year, http, final_url: finalUrl, reason: ans.reason }); continue }
          const basis = identity(html, text, it.title, it.code, false, it.country || "") || ad?.identity || null;
          if (!strongIdentity(basis, it.country || "")) { tries.push({ url: cand.url, year: cand.year, http, final_url: finalUrl, reason: "not_proved_this_course", identity: basis }); continue }
          const textSha = await sha256(new TextEncoder().encode(normText(text)));
          const gz = await gzip(html), sha = await sha256(new TextEncoder().encode(html));
          const path = `layer2/${["NZ", "CA"].includes(it.country) ? it.country : "AU"}/coverage/${it.provider_id}/${it.course_id}/${sha}.html.gz`;
          const up = await c.storage.from("evidence").upload(path, gz, { contentType: "application/gzip", upsert: true });
          if (up.error) { tries.push({ url: cand.url, year: cand.year, http, final_url: finalUrl, reason: "store_failed", identity: basis }); continue }
          const candidates = ad?.candidates && (ad.json_found || String(basis).startsWith("adapter_")) ? { ...(ad.candidates as Record<string, unknown>), final_url: finalUrl, text_sha: textSha }
            : { final_url: finalUrl, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), fee: fee(text, currencyFor(it.country)), english: english(text), intakes: intakes(text), intake_context: intakeEvidence(text), extractor: VERSION, text_sha: textSha };
          tries.push({ url: cand.url, year: cand.year, http, final_url: finalUrl, reason: "proved", identity: basis });
          chosen = { url: finalUrl, requested: cand.url, year: cand.year, held: cand.held, http, identity: basis, chars: text.length, storage_path: path, sha256: sha, candidates };
          break;
        }
        // s894 (Platform Admin 21 Nov 2026 07:35): no live read proved the course, so the stored copy already bound to the held address is read from the evidence
        // store ($0, no fetch); it proves the held address only by the same identity rule and with none of the "not found / no longer offered" words.
        // (deployed with migration 20261121093000: the first deploy of this change stopped on a shared migration version and deployed nothing)
        const heldCand = yearCandidates(it.url, now).find((x) => x.held);
        if (!chosen && heldCand && it.stored_path) {
          try {
            const html = await readEvidenceCopy(c, it.stored_path), text = htmlToText(html);
            const ad = adapters[it.provider_id] ? applyAdapter(adapters[it.provider_id], html, { title: it.title, code: it.code, country: it.country || "", status: "bound" }, VERSION) : null;
            const ans = storedCopyAnswer({ text, year: heldCand.year, markers });
            const basis = ans.ok ? (identity(html, text, it.title, it.code, false, it.country || "") || ad?.identity || null) : null;
            if (ans.ok && strongIdentity(basis, it.country || "")) {
              tries.push({ url: it.url, year: heldCand.year, http: null, final_url: it.url, reason: "proved_by_stored_copy", identity: basis });
              chosen = { url: it.url, requested: it.url, year: heldCand.year, held: true, http: null, identity: basis, chars: text.length, storage_path: null, sha256: it.stored_sha ?? null, source: "stored_copy" };
            } else tries.push({ url: it.url, year: heldCand.year, http: null, final_url: it.url, reason: ans.ok ? "stored_copy_not_proved" : `stored_copy_${ans.reason}`, identity: basis });
          } catch { tries.push({ url: it.url, year: heldCand.year, http: null, final_url: it.url, reason: "stored_copy_unreadable" }) }
        }
        out.push({ item_id: it.item_id, course_id: it.course_id, chosen, tries });
      });
      return j({ ok: true, mode, rule: LINK_ROLLOVER_VERSION, run_id: body.run_id ?? null, items: out, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    if (mode === "read") {
      const items: { course_id: string; provider_id: string; url: string; title: string; code: string; status: string; priority?: boolean; manual?: boolean; country?: string; basis?: string; rendered_before?: boolean; render_ok?: boolean ; direct_only?: boolean }[] = await rpc("svc_coverage_read_next", { p_limit: Math.min(Number(body.limit || 24), 200) }); // v0.44.0: up to the UI maximum of Read course pages (batch.coverage_read, 200); it was capped at 60 here // fixed: 200 is the setting's max_value
      const tally: Record<string, number> = {};
      await pool(items, Math.min(Math.max(1, wsNum("reading.pages_at_once", 8)), 32), async (it) => { // v0.44.0: pages fetched at once from Settings (reading.pages_at_once, 1 to 32; it was 8, fixed here)
        if (Date.now() - t0 > BUDGET_MS) { await rpc("svc_coverage_read_record", { p_course_id: it.course_id, p_read_status: "deferred", p_http_status: null, p_fetched_via: null, p_identity_basis: null, p_storage_path: null, p_sha256: null, p_candidates: null }); return }
        let status = "fetch_failed", http: number | null = null, via: string | null = null, html = "", finalUrl = it.url, fcRead: any = null;
        // v0.13.4: a search candidate (basis title_search / cricos_search, picked by a URL recipe and often not the course's
        // page) is read directly only; it is never rendered through Firecrawl. The matcher's pages and hand-entered pages keep the fallback.
        // v0.17.6: a search page that was rendered through Firecrawl before (or sent back by a view read) keeps that fallback
        const searchCandidate = (it.basis === "title_search" || it.basis === "cricos_search") && it.rendered_before !== true;
        // v0.21.3 (Platform Admin, 12 Oct 2026 21:21): a page found by a search is read directly first; Firecrawl only when the direct read is blocked or needs a browser
        const searchFound = ["title_search", "cricos_search", "firecrawl_search", "serper_search"].includes(it.basis || "");
        // v0.21.5 (Platform Admin, 12 Oct 2026 23:54): Firecrawl reads only pages found by their CRICOS code, listed on the university's own site, or entered by a person
        // v0.36.0 (22 Oct 2026, NZ review fix 3): a page that needed a browser in a country listed in pages.render_countries is rendered once (render_ok)
        // v0.55.0 (31 Oct 2026, decision D13): a page in the re-read pilot is read directly only; it never falls back to Firecrawl or the international view render
        const fcTrusted = it.direct_only !== true && (FC_TRUSTED_BASIS.includes(it.basis || "") || it.manual === true || it.render_ok === true);
        // v0.17.4: the university's international view (adapter page_view.render) is read through Firecrawl with the view
        // applied to the bound address (kept as the page's final address); a plain fetch would only see the domestic default.
        const pv = adapters[it.provider_id]?.page_view;
        const viewRender = viewApplies(it.url, pv) && !searchCandidate && fcTrusted;
        try {
          const u = new URL(it.url);
          if (!robotsAllows(await robotsFor(u), u.pathname + u.search)) status = "robots_disallowed";
          else if (viewRender) {
            const viewUrl = withView(it.url, pv);
            if (await useFc("scrape", it.provider_id, viewUrl)) {
              // v0.94.0 (R7): through the one client; a view rendered with a 4xx/5xx status is not a read (it was stored as one before)
              const sc = await fcx.scrape({ proxy: FC_PROXY, url: viewUrl, formats: ["rawHtml"], onlyMainContent: false, waitFor: Math.max(0, Math.min(Number(pv?.wait_ms ?? 3000), 8000)) }, { use_case: "course_read_view", provider_id: it.provider_id, course_id: it.course_id }, { timeoutMs: 90000 });  // fixed: API time-out
              if (sc.html) { html = sc.html; via = "firecrawl"; http = sc.page_status ?? 200; finalUrl = viewUrl; fcRead = sc }
              else http = sc.page_status ?? sc.http;
              status = html ? "read" : http && [401, 403, 406, 429].includes(http) ? "blocked" : "fetch_failed";
            } else status = "needs_render";
          }
          else {
            try {
              const r = await fetch(u, { headers: { "user-agent": UA, accept: "text/html,application/xhtml+xml" }, redirect: "follow", signal: AbortSignal.timeout(20000) });
              http = r.status; finalUrl = r.url || it.url;
              if (r.ok && /html/i.test(r.headers.get("content-type") || "html")) { html = await r.text(); via = "direct" }
            } catch { http = null }
            const thin = html && htmlToText(html).length < 1500;
            // v0.13.4: a search candidate (basis title_search / cricos_search, picked by a URL recipe and often not the course's
            // page) is read directly only; it is never rendered through Firecrawl. The matcher's pages and hand-entered pages keep the fallback.
            // v0.15.1: no Firecrawl call when the university's adapter already reads the page's own data from the plain fetch
            const adDirect = thin && adapters[it.provider_id] ? applyAdapter(adapters[it.provider_id], html, { title: it.title, code: it.code, country: it.country || "", status: it.status }, VERSION) : null;
            if (fcTrusted && (!searchCandidate || searchFound) && !(adDirect?.json_found && adDirect.identity) && (!html || thin) && (it.status === "bound" || it.priority === true || searchFound) && (http === null || [401, 403, 406, 429, 503].includes(http) || thin) && await useFc("scrape", it.provider_id, it.url)) {
              // v0.94.0 (R7): through the one client; a page rendered with a 4xx/5xx status is not a read (it was stored as one before)
              const sc = await fcx.scrape({ proxy: FC_PROXY, url: it.url, formats: ["rawHtml"], onlyMainContent: false }, { use_case: "course_read", provider_id: it.provider_id, course_id: it.course_id }, { timeoutMs: 60000 });  // fixed: API time-out
              if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
              if (sc.html) { html = sc.html; via = "firecrawl"; http = sc.page_status ?? 200; finalUrl = sc.d.data?.metadata?.sourceURL || it.url; fcRead = sc }
            }
            if (html && via === "direct" && htmlToText(html).length < 1500) status = "needs_render";
            else if (html) status = "read";
            else if (http && [401, 403, 406, 429].includes(http)) status = "blocked";
          }
        } catch { status = "fetch_failed" }
        // v0.15.1: a university adapter may read the page's own data (for example a handbook's __NEXT_DATA__), so a page
        // that would need a browser can be read from the plain fetch, at no Firecrawl cost.
        const ad = adapters[it.provider_id];
        const adHit = ad && html && (status === "read" || status === "needs_render") ? applyAdapter(ad, html, { title: it.title, code: it.code, country: it.country || "", status: it.status }, VERSION) : null;
        if (adHit?.json_found && adHit.identity && status === "needs_render") status = "read";
        let identityBasis: string | null = null, path: string | null = null, sha: string | null = null, candidates: unknown = null;
        if (status === "read" && via === "direct") {
          // v0.40.8 (23 Oct 2026, Platform Admin: "the university page for a course i checked had newer version link"): a page that links
          // to itself with a later year in its address (University of Auckland catalogue: p0_catalogue_year=2027), every other
          // parameter the same, is read at its newest version
          const nv = newestVersionUrl(html, finalUrl);
          if (nv) {
            const r2 = await fetch(nv, { headers: { "user-agent": UA, accept: "text/html,application/xhtml+xml" }, redirect: "follow", signal: AbortSignal.timeout(20000) }).catch(() => null);
            const h2 = r2?.ok ? await r2.text().catch(() => "") : "";
            if (h2 && htmlToText(h2).length >= 1500) { html = h2; finalUrl = r2?.url || nv; http = r2?.status ?? http }
          }
        }
        if (status === "read") {
          let text = htmlToText(html);
          // v0.6.3: a page a person entered on the course page is the course's page (Decision 179).
          // v0.17.4: a page bound by hand that the university's adapter confirms (code or title) keeps the adapter's identity,
          // so its readings go through the same admission rules as any adapter page; "manual" is the last resort.
          identityBasis = identity(html, text, it.title, it.code, it.status === "ambiguous", it.country || "") || adHit?.identity || (it.manual === true ? "manual" : null);
          // v0.6.2: a priority page read directly without the code may be a script-rendered handbook (UNSW, Melbourne):
          // render it once through Firecrawl before calling it a mismatch.
          if (!identityBasis && via === "direct" && it.priority === true && !searchCandidate && fcTrusted && await useFc("scrape", it.provider_id, it.url)) {
            // v0.94.0 (R7): through the one client; a page rendered with a 4xx/5xx status does not replace the direct copy
            const sc = await fcx.scrape({ proxy: FC_PROXY, url: it.url, formats: ["rawHtml"], onlyMainContent: false }, { use_case: "course_read_priority", provider_id: it.provider_id, course_id: it.course_id }, { timeoutMs: 60000 });  // fixed: API time-out
            if (sc.html) {
              html = sc.html; via = "firecrawl"; http = sc.page_status ?? http; finalUrl = sc.d.data?.metadata?.sourceURL || finalUrl; fcRead = sc;
              text = htmlToText(html); identityBasis = identity(html, text, it.title, it.code, it.status === "ambiguous", it.country || "");
            }
          }
          // Decision 235: a field + award match on an archived calendar page (a year in the address more than a year old) is not used
          if (identityBasis === "field_award" && staleCalendarUrl(finalUrl)) identityBasis = null;
          if (!identityBasis) status = "identity_mismatch";
          const textSha = await sha256(new TextEncoder().encode(normText(text)));
          if (identityBasis && textSha === await rpc("svc_coverage_text_sha", { p_course_id: it.course_id }).catch(() => null)) { path = null; sha = null } // v0.32.0: unchanged page, copy in use kept
          else {
            const gz = await gzip(html); sha = await sha256(new TextEncoder().encode(html));
            path = `layer2/${["NZ", "CA"].includes(it.country) ? it.country : "AU"}/coverage/${it.provider_id}/${it.course_id}/${sha}.html.gz`;
            const up = await c.storage.from("evidence").upload(path, gz, { contentType: "application/gzip", upsert: true });
            if (up.error) { path = null; sha = null }
          }
          candidates = identityBasis ? (adHit?.candidates && (adHit.json_found || identityBasis.startsWith("adapter_") || Object.keys(adHit.patterns_found || {}).length > 0) ? { ...(adHit.candidates as Record<string, unknown>), final_url: finalUrl }
                                        : { final_url: finalUrl, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200), fee: fee(text, currencyFor(it.country)), english: english(text), intakes: intakes(text), intake_context: intakeEvidence(text), extractor: VERSION })
                                     : { final_url: finalUrl, page_title: titleOf(html).slice(0, 200), h1: h1Of(html).slice(0, 200) };
          if (candidates && typeof candidates === "object") (candidates as Record<string, unknown>).text_sha = textSha;
        }
        await rpc("svc_coverage_read_record", { p_course_id: it.course_id, p_read_status: status, p_http_status: http, p_fetched_via: via, p_identity_basis: identityBasis, p_storage_path: path, p_sha256: sha, p_candidates: candidates });
        if (path && via === "firecrawl") await keepFormats(path, fcRead);  // v0.99.0: markdown (and a screenshot, if asked for) under the same evidence
        tally[status] = (tally[status] || 0) + 1;
      });
      return j({ ok: true, mode, items: items.length, tally, firecrawlRemainingAboveReserve: fcRemaining, ms: Date.now() - t0, workerVersion: VERSION });
    }
    // CF-247 s906 (S1-ELR-Bands-And-Crawl, 21 Nov 2026): read-only, $0 (no model, no fetch, no write). The English band each stored course page names, among the bands its
    // university's central English page defines (elr-band-reader.ts); the database records and gates the readings from this reply (security.elr_band_record_v1).
    if (mode === "elr_band_read") {
      const items: { course_id: string; evidence_id: string; storage_path: string; bands: string[] }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 40);  // fixed: bound on one call
      const pages: unknown[] = [];
      await pool(items, 4, async (it) => {
        try {
          if (Date.now() - t0 > BUDGET_MS) { pages.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: "call_time_used" }); return }
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer());
          const raw = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const text = /<\w+[\s>]/.test(raw.slice(0, 2000)) ? htmlToText(raw) : raw;
          pages.push({ course_id: it.course_id, evidence_id: it.evidence_id, chars: text.length, mentions: bandMentions(text, Array.isArray(it.bands) ? it.bands : []) });
        } catch (e) { pages.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
      });
      return j({ ok: true, mode, extractor: ELR_BAND_VERSION, pages, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    // CF-247 s907 (S1-ELR-Bands-And-Crawl, Platform Admin 21 Nov 2026 09:00): a one-off bounded fetch of known, unstored central English pages. Each page is read through the
    // one Firecrawl client under the same gate as provider-facts (useFcWhy: an open on-demand request scoped to central covers it; robots, directory and credit rules still hold),
    // stored as provider-facts evidence and recorded on its fact source. No model and no proposal: the stored page is read by the central English sweep (elr-central-v1.2).
    if (mode === "elr_central_fetch") {
      const items: { id: string; provider_id: string; url: string; country: string }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 12);  // fixed: bound on one call (scrape time)
      const out: unknown[] = [];
      await pool(items, 3, async (it) => {
        const g = Date.now() - t0 > BUDGET_MS ? { ok: false, why: "time budget" } : await useFcWhy("provider_facts_scrape", it.provider_id, it.url);
        if (!g.ok) {
          await rpc("svc_provider_facts_read_record", { p_id: it.id, p_status: "failed", p_http: null, p_storage_path: null, p_sha256: null, p_mime: null, p_rows: [], p_summary: { error: g.why, via: "elr_central_fetch" } }).catch(() => null);
          out.push({ id: it.id, outcome: "refused", why: g.why }); return
        }
        try {
          const sc = await fcx.scrape({ proxy: FC_PROXY, url: it.url, formats: ["markdown"], onlyMainContent: true }, { use_case: "provider_facts_read", provider_id: it.provider_id }, { timeoutMs: 90000 });  // fixed: API time-out
          if (fcFailed(sc)) throw new Error(sc.rec.error || "scrape failed");
          const d = sc.d, md: string = sc.markdown, http = Number(sc.page_status ?? sc.http);
          const extra = Math.max(0, Number(d?.data?.metadata?.creditsUsed ?? d?.creditsUsed ?? 1) - 1);
          if (extra > 0) await rpc("svc_coverage_usage", { p_units: extra, p_purpose: "provider_facts_scrape", p_provider_id: it.provider_id, p_url: it.url });
          if (!sc.accepted || md.length < 200) {
            await rpc("svc_provider_facts_read_record", { p_id: it.id, p_status: "failed", p_http: http, p_storage_path: null, p_sha256: null, p_mime: null, p_rows: [], p_summary: { error: d?.error || "no content", via: "elr_central_fetch" } });
            out.push({ id: it.id, outcome: "failed", http, why: "no content" }); return
          }
          const sha = await sha256(new TextEncoder().encode(md));
          const path = `layer2/${it.country || "XX"}/provider-facts/${it.provider_id}/${it.id}/${sha}.md.gz`;
          const up = await c.storage.from("evidence").upload(path, await gzip(md), { contentType: "application/gzip", upsert: true });
          if (up.error) throw new Error("upload: " + up.error.message);
          await rpc("svc_provider_facts_read_record_v2", { p_id: it.id, p_status: "read", p_http: http, p_storage_path: path, p_sha256: sha, p_mime: "text/markdown", p_rows: [],
            p_summary: { chars: md.length, title: String(d?.data?.metadata?.title || "").slice(0, 200), via: "elr_central_fetch" }, p_links: [] });
          out.push({ id: it.id, outcome: "read", http, chars: md.length, credits: 1 + extra });
        } catch (e) {
          const msg = (e instanceof Error ? e.message : String(e)).slice(0, 160);
          await rpc("svc_provider_facts_read_record", { p_id: it.id, p_status: "failed", p_http: null, p_storage_path: null, p_sha256: null, p_mime: null, p_rows: [], p_summary: { error: msg, via: "elr_central_fetch" } }).catch(() => null);
          out.push({ id: it.id, outcome: "failed", why: msg });
        }
      });
      return j({ ok: true, mode, extractor: "elr-central-fetch-v1.0", fetched: out, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    // v1.0.15 (18 Nov 2026, CF-247 S2-Build, Platform Admin 10:12): mode page_text turns the stored HTML copy of a bound course page (evidence
    // source_snapshot, written by mode read) into the plain-text page Boost reads (evidence provider_course_page_text at coverage-text/<course>/<hash>.txt),
    // for active courses still lacking a study load or a description, in Boost priority-matrix order (public.svc_page_text_next_v1). No Firecrawl and no
    // AI: the text is the readers' own htmlToText. A text shorter than the setting page_text.min_chars is recorded too_short and not offered again.
    // s840 (20 Nov 2026, CF-247 session S1-ELR, Platform Admin 15:10 and 15:21 AEDT): read-only mode elr_det_read. The caller (the job elr-det-sweep through
    // security.elr_det_sweep_tick_v1, or the workflow elr-det-read.yml) sends stored course pages (course_id, evidence_id, storage_path); each is read from storage, turned to text
    // and read by elr-det-reader.ts (English tests only; no model, no fetch). Nothing is written here: the database reads this answer back and its one writer,
    // security.elr_det_record_v1, records the readings and promotes only those that pass every gate. The worker's own version line is unchanged (the extractor is ELR_DET_VERSION).
    if (mode === "elr_det_read") {
      const items: { course_id: string; evidence_id: string; storage_path: string }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 40);  // fixed: bound on one call (CPU and response size)
      const pages: unknown[] = [];
      await pool(items, 4, async (it) => {
        try {
          if (Date.now() - t0 > BUDGET_MS) { pages.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: "call_time_used" }); return }
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer());
          const raw = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const text = /<\w+[\s>]/.test(raw.slice(0, 2000)) ? htmlToText(raw) : raw;
          pages.push({ course_id: it.course_id, evidence_id: it.evidence_id, chars: text.length, sha256: await sha256(new TextEncoder().encode(text)), readings: elrRead(text) });
        } catch (e) { pages.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
      });
      return j({ ok: true, mode, extractor: ELR_DET_VERSION, pages, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    // CF-247 s851 (S1-Fees-Intakes, 20 Nov 2026): read-only, $0 (no model, no page fetch, no write). The international fee, intake months and application closing date a
    // batch of stored course pages state in words (fid-det-reader.ts); the database records and gates the readings from this reply (security.fid_det_record_v1).
    if (mode === "fid_det_read") {
      const items: { course_id: string; evidence_id: string; storage_path: string; country: string }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 40);  // fixed: bound on one call (CPU and response size)
      const out: unknown[] = [];
      await pool(items, 4, async (it) => {
        try {
          if (Date.now() - t0 > BUDGET_MS) { out.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: "call_time_used" }); return }
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer());
          const raw = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const text = /<\w+[\s>]/.test(raw.slice(0, 2000)) ? htmlToText(raw) : raw;
          const r = fidRead(text, it.country);
          out.push({ course_id: it.course_id, evidence_id: it.evidence_id, chars: text.length, sha256: await sha256(new TextEncoder().encode(text)), readings: r.readings, ambiguous: r.ambiguous });
        } catch (e) { out.push({ course_id: it.course_id, evidence_id: it.evidence_id, error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
      });
      return j({ ok: true, mode, extractor: FID_DET_VERSION, run_id: body.run_id ?? null, pages: out, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    // s884 (20 Nov 2026, CF-247 session S1-ELR-Central, Platform Admin 22:07 AEDT): read-only mode elr_central_read. The caller (the job elr-det-sweep through
    // security.elr_det_sweep_tick_v1) sends stored central English requirement pages (fact_source_id, provider_id, evidence_id, storage_path); each is read from storage
    // and read by elr-central-reader.ts (tiers undergraduate, postgraduate, research, VET; no model, no fetch). Nothing is written here: the database reads the answer back
    // and security.elr_central_record_v1 turns it into a proposal on the governed English policy route.
    if (mode === "elr_central_read") {
      const items: { fact_source_id: string; provider_id: string; evidence_id: string; storage_path: string }[] = (Array.isArray(body.items) ? body.items : []).slice(0, 20);  // fixed: bound on one call
      const pages: unknown[] = [];
      await pool(items, 4, async (it) => {
        try {
          if (Date.now() - t0 > BUDGET_MS) { pages.push({ ...it, error: "call_time_used" }); return }
          const { data, error } = await c.storage.from("evidence").download(it.storage_path); if (error || !data) throw Error(error?.message || "missing");
          const b = new Uint8Array(await data.arrayBuffer());
          const raw = b[0] === 0x1f && b[1] === 0x8b ? await new Response(new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip"))).text() : new TextDecoder().decode(b);
          const text = /<\w+[\s>]/.test(raw.slice(0, 2000)) ? htmlToText(raw) : raw;
          pages.push({ fact_source_id: it.fact_source_id, provider_id: it.provider_id, evidence_id: it.evidence_id, chars: text.length, sha256: await sha256(new TextEncoder().encode(text)), reading: centralRead(text) });
        } catch (e) { pages.push({ fact_source_id: it.fact_source_id, provider_id: it.provider_id, evidence_id: it.evidence_id, error: (e instanceof Error ? e.message : String(e)).slice(0, 160) }) }
      });
      return j({ ok: true, mode, extractor: ELR_CENTRAL_VERSION, pages, ms: Date.now() - t0, worker: WORKER, workerVersion: VERSION });
    }
    // s1298 (S1-Build, design #1271 Phase B): read-only audience and identity signals of stored course pages (no model, no fetch, no write)
    // s1540 (capture-once R1+R2, Platform Admin decision 1A, 2 Dec 2026): the audience stamp of stored course-page copies. A bounded batch of evidence rows not yet
    // stamped by this detector version; each copy is read from storage and its detected signal recorded beside its evidence row. No fetch, no model, no admission:
    // the signal is for prioritising only and never sets audience_proof (the database refuses that write outside a qualified recipe).
    if (mode === "audience_stamp") {
      const next = await rpc("svc_audience_stamp_next_v1", { p_limit: Math.max(1, Math.floor(Number(body.limit) || 1)), p_detector_version: AUDIENCE_DETECTOR_VERSION });
      const items: { evidence_id: string; course_code: string | null; storage_path: string }[] = Array.isArray(next?.items) ? next.items : [];
      const tally: Record<string, number> = { stamped: 0, failed: 0 };
      const record = (id: string, view: string | null, signals: unknown, error: string | null) =>
        rpc("svc_audience_stamp_record_v1", { p_evidence_id: id, p_detector_version: AUDIENCE_DETECTOR_VERSION, p_view: view, p_signals: signals, p_error: error });
      await pool(items, 8, async (it) => {  // fixed: download concurrency
        try {
          const s = audienceSignals(await readEvidenceCopy(c, String(it.storage_path)), it.course_code ?? null);
          await record(it.evidence_id, s.view, { intl_words: s.intl_words, dom_words: s.dom_words, toggle: s.toggle, params: s.params, data_attrs: s.data_attrs,
            paths: s.paths, intl_links: s.intl_links, code_on_page: s.code_on_page, canonical: s.canonical, chars: s.chars }, null);
          tally.stamped++; tally[s.view] = (tally[s.view] || 0) + 1;
        } catch (e) {
          tally.failed++;
          await record(it.evidence_id, null, null, (e instanceof Error ? e.message : String(e)).slice(0, 300)).catch(() => null);
        }
      });
      return j({ ok: true, mode, items: items.length, ...tally, detector: AUDIENCE_DETECTOR_VERSION, worker: WORKER, workerVersion: VERSION });
    }
    if (mode === "audience_inspect") {
      const ids = (Array.isArray(body.course_ids) ? body.course_ids : []).slice(0, 20);  // fixed: diagnostic batch cap
      const rows: { course_id: string; course_code: string | null; url: string | null; storage_path: string | null; evidence_id: string | null; captured_at: string | null }[] =
        await rpc("svc_audience_inspect_paths_v1", { p_course_ids: ids });
      const out: unknown[] = [];
      for (const r of rows || []) {
        try {
          if (!r.storage_path) { out.push({ course_id: r.course_id, url: r.url, error: "no stored copy" }); continue }
          const html = await readEvidenceCopy(c, String(r.storage_path));
          out.push({ course_id: r.course_id, url: r.url, evidence_id: r.evidence_id, captured_at: r.captured_at, ...audienceSignals(html, r.course_code) });
        } catch (e) { out.push({ course_id: r.course_id, url: r.url, error: (e instanceof Error ? e.message : String(e)).slice(0, 200) }) }
      }
      return j({ ok: true, mode, pages: out, worker: WORKER, workerVersion: VERSION });
    }
    if (mode === "page_text") {
      const next = await rpc("svc_page_text_next_v1", { p_limit: Math.max(1, Math.floor(Number(body.limit) || 1)) });
      const items: { course_id: string; evidence_id: string; storage_path: string }[] = Array.isArray(next?.items) ? next.items : [];
      const minChars = Math.max(1, Number(next?.min_chars) || 1);
      const tally: Record<string, number> = { done: 0, too_short: 0, failed: 0 };
      const record = (it: { evidence_id: string }, outcome: string, path: string | null, hash: string | null, bytes: number | null, error: string | null) =>
        rpc("svc_page_text_record_v1", { p_source_evidence_id: it.evidence_id, p_outcome: outcome, p_storage_path: path, p_content_hash: hash, p_bytes: bytes, p_error: error });
      await pool(items, 8, async (it) => {  // fixed: download concurrency
        try {
          const text = htmlToText(await readEvidenceCopy(c, String(it.storage_path)));
          if (text.length < minChars) { await record(it, "too_short", null, null, text.length, null); tally.too_short++; return }
          const bytes = new TextEncoder().encode(text), hash = await sha256(bytes);
          const path = `coverage-text/${it.course_id}/${hash.slice(0, 32)}.txt`;
          const up = await c.storage.from("evidence").upload(path, bytes, { contentType: "text/plain", upsert: true });
          if (up.error) throw Error("upload: " + up.error.message);
          await record(it, "done", path, hash, bytes.length, null);
          tally.done++;
        } catch (e) {
          tally.failed++;
          await record(it, "failed", null, null, null, e instanceof Error ? e.message : String(e)).catch(() => null);
        }
      });
      return j({ ok: true, mode, items: items.length, tally, ms: Date.now() - t0, workerVersion: WORKER });
    }
    if (mode === "aer_quote_classify") {
      // s1487: read-only. One page of refused course reads (svc_aer_quote_drop_items_v1, keyset by item id), each dropped quote_not_on_page quote classified
      // against the stored copy the read used, with the reader's own text (hidden content, nav, header and footer removed) and the copy's whole text
      const limit = Math.min(Math.max(Number(body.limit) || 20, 1), 60);  // fixed: diagnostic batch cap
      const items: { item_id: number; course_id: string; storage_path: string | null; drops: string[] }[] = await rpc("svc_aer_quote_drop_items_v1", { p_limit: limit, p_after: Number(body.after) || 0 });
      const o = { minFragment: wsNum("reading.course_entry_fragment_min_chars", 6), nearShare: 0.85 };  // fixed: diagnostic share for a paraphrase
      const drops: Record<string, number> = Object.fromEntries(QUOTE_CLASSES.map((k) => [k, 0])), itemsBy: Record<string, number> = { ...drops };
      const samples: Record<string, { item_id: number; quote: string; detail?: string }[]> = Object.fromEntries(QUOTE_CLASSES.map((k) => [k, []]));
      let allProvable = 0, noCopy = 0, failed = 0, last = 0;
      for (const it of items) {
        last = Math.max(last, Number(it.item_id));
        if (!it.storage_path) { noCopy++; continue }
        try {
          const raw = await readEvidenceCopy(c, String(it.storage_path));
          const stripped = stripHiddenContent(raw).replace(/<(nav|header|footer)\b[\s\S]*?<\/\1>/gi, " ");
          const di = pageDataItems(stripped), readerText = (di ? `Page data fields:\n${di}\n\n` : "") + htmlToText(stripped);
          const dr = pageDataItems(raw), fullText = (dr ? `Page data fields:\n${dr}\n\n` : "") + htmlToText(raw);
          const seen = new Set<string>(); let provable = (it.drops || []).length > 0;
          for (const q of it.drops || []) {
            const r = classifyDroppedQuote(q, readerText, fullText, o);
            drops[r.class]++; seen.add(r.class);
            if (r.class !== "on_page_text" && r.class !== "ellipsis_in_order") provable = false;
            if (samples[r.class].length < 4) samples[r.class].push({ item_id: it.item_id, quote: String(q).slice(0, 160), ...(r.detail ? { detail: r.detail } : {}) });  // fixed: diagnostic sample size
          }
          for (const k of seen) itemsBy[k]++;
          if (provable) allProvable++;
        } catch { failed++ }
      }
      return j({ ok: true, mode, items: items.length, next_after: last || null, drops, items_by_class: itemsBy, items_all_provable: allProvable, no_copy: noCopy, failed, samples, worker: WORKER });
    }
    return j({ ok: false, error: "supported modes: aer_quote_classify, aer_det_read, aer_section_read, struct_det_read, elr_det_read, elr_central_read, page_text, credential_read, site_check, fee_ai, discover, read, central_find, ai_match, reidentify, directory_capture, id_qualify, openrouter_key, reference_capture, site_hint_verify, find_site, reextract, tuition_handoff, link_search, provider_facts, provider_facts_inspect, provider_facts_parse, scholarship_read, scholarship_discover, scholarship_reextract, scholarship_inspect, scholarship_listing, scholarship_ai, central_ai, entry_ai, entry_inspect, openrouter_balance", workerVersion: VERSION }, 422);
  } catch (e) {
    return j({ ok: false, error: e instanceof Error ? e.message : String(e), workerVersion: VERSION }, 500);
  }
}

