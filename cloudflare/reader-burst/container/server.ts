// Reader container server (CF-247 s1320, S1-Build, 27 Nov 2026). PREPARED, NOT DEPLOYED: HELD:DEPLOYMENT_APPROVAL.
// Reached only from the gateway's Durable Object on the internal port; the container has no internet access.
// It runs the existing stored-PDF read of the coverage-sweep worker (index.ts storedText, PDF branch, s1253 scope retry) with the same
// modules, copied into the image from supabase/functions/coverage-sweep at build time, never rewritten: pdf.ts (ruled-cells-v1) and
// entry-pdf-scope.ts. It returns the proven tables and positioned pages; the trusted caller runs the existing readers, verifier and
// admission writer on them. It fetches nothing, writes nothing and holds no credential.
import { getDocumentProxy, getResolvedPDFJS } from "npm:unpdf@0.12.1";
import { pdfPages, pdfTables, PDF_METHOD } from "./reader/pdf.ts";
import type { PdfTableOptions } from "./reader/pdf.ts";  // v7.2 PR-A A3
import { clipRunningFooter, entryTablePageScope } from "./reader/entry-pdf-scope.ts";
import { keepLabelledNoscript, plainText, readFields, type NoscriptKeep } from "./reader/ondemand.ts";  // s1571/s1575: the OnDemand readers, copied byte for byte; s2233
import { CALENDAR_V1, readCalendar } from "./reader/ondemand-calendar.ts";  // s1575: calendar-v1
// s1592 (D26, D21): page-meta-v1 and description-v1, copied byte for byte
import { readPageMeta } from "./reader/page-meta.ts";
import { readDescription } from "./reader/ondemand-description.ts";
// s1628 (COORD-20261205-067 (2a)): page-text-v1, copied byte for byte
import { readPageText } from "./reader/page-text.ts";
// PR J (APPROVED BY NAME, Platform Admin 10 Dec 2026 15:33 AEDT): the page-local D74 checks at read time, from the job's proof snapshot
import { d74Proof } from "./reader/d74-proof.ts";
import { ownCodeLabels } from "./reader/op-own-code-label.ts";  // s2277: the register code the page labels as its own
import { closingRows } from "./reader/op-closing-rows.ts";  // s2311: the closing-date rows a page prints, as printed
import { ownCodePairs } from "./reader/op-own-code-pair.ts";  // s2288: the own code and the registry code the page prints as one pair
import { typedCandidates } from "./reader/typed-candidates.ts";  // Engine-V74-ReaderNormalisation: typed-candidate-v1
// s1590 (AER and scholarship pilot, Platform Admin PC-20261203-PILOT-CONTAINER-FIRST): the AER table readers, copied byte for byte (route entry_tables_v1)
import { entryMatrixParsed, type EntryLineSet } from "./reader/entry.ts";
import { ENTRY_HTML_TABLE_READER, entryHtmlTableCompleteness, entryHtmlTableRead } from "./reader/entry-html-table.ts";
import { htmlTableGrid } from "./reader/entry-html-table.ts";
import { AER_TABLE_MAP_READER, aerPdfRowsRead, aerTableMapCompleteness, aerTableMapRead } from "./reader/aer-table-map.ts";
import { entryMinimumsUse } from "./reader/entry-cells.ts";  // gold1-fix item 10: minimum patterns are reader rules the job carries
// s2241 Reader-EntryGridOnDemand (release 352 §1): the aligned course-by-qualification grid reader (pdf-grid-v1) the edge entry-matrix job used, copied byte for byte
import { pdfGrids2 } from "./reader/pdf-grid.ts";
import { ENTRY_GRID_READER, entryGridCompleteness, entryGridHeadingList, entryGridRead } from "./reader/entry-grid.ts";

// Untether-Core C1 (COORD-S1 UI-6 B): the generic read operations, chosen and parameterised only by reader rule keys (route /ops-v1)
import { answer as jsonRows, entryAnswer as jsonRowsEntry, JSON_ROWS_READER, jsonRowsProblem } from "./reader/op-json-rows.ts";  // s2272 Reader-JsonRows (mapping shape json_rows)
import { scopePages, scopeRules } from "./reader/op-pdf-cell-grid.ts";  // s2276: the page scope by configuration, the same selection as the operation
import { runOp } from "./reader/op-index.ts";  // copied with the readers, so the image code hash covers it (s1999)
const MAX_RAW = 200 * 1024 * 1024;  // fixed: decompression guard (a stored copy that inflates past this is refused)
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
const out = (status: number, o: Record<string, unknown>) => Response.json(o, { status });

// s1831: one PDF page's text items as lines (a new line where the item says so or where the baseline moves)
function pdfPageText(items: any[]): string {
  let out = "", y: number | null = null;
  for (const it of items) {
    if (typeof it?.str !== "string") continue;
    const iy = Array.isArray(it.transform) ? Math.round(Number(it.transform[5])) : y;
    if (y !== null && iy !== y && out && !out.endsWith("\n")) out += "\n";
    else if (out && !out.endsWith("\n") && !out.endsWith(" ") && it.str && !it.str.startsWith(" ")) out += " ";
    out += it.str;
    if (it.hasEOL) out += "\n";
    y = iy;
  }
  return out;
}

async function gunzipCapped(b: Uint8Array): Promise<Uint8Array> {
  const r = new Blob([b]).stream().pipeThrough(new DecompressionStream("gzip")).getReader();
  const parts: Uint8Array[] = []; let n = 0;
  for (;;) { const { done, value } = await r.read(); if (done) break; n += value.length; if (n > MAX_RAW) { await r.cancel(); throw new Error("INFLATED_SIZE") } parts.push(value) }
  const all = new Uint8Array(n); let o = 0; for (const p of parts) { all.set(p, o); o += p.length }
  return all;
}

// the s1253 scope retry, exactly as coverage-sweep index.ts storedText (s1774: moved here unchanged from /process, so entry-tables-v1 reads a PDF the same way)
// v7.2 PR-A A3: opts (a pdf_rows mapping's header_columns) reach every pdfTables call; with none, the read is exactly as before
function pdfTablesScoped(pages0: Awaited<ReturnType<typeof pdfPages>>, opts: PdfTableOptions = {}) {
  let pages = pages0, t = pdfTables(pages, opts);
  if (t.status !== "ok") { const sc = entryTablePageScope(pages); if (sc && (sc.first > pages[0].p || sc.last < pages[pages.length - 1].p)) { let sp = pages.filter((q) => q.p >= sc.first && q.p <= sc.last), st = pdfTables(sp, opts); if (st.status !== "ok") { const cp = clipRunningFooter(sp); if (cp !== sp) { sp = cp; st = pdfTables(sp, opts) } } if (st.status === "ok") { pages = sp; t = { ...st, reason: `scoped to pages ${sc.first}-${sc.last}` } } } }
  return { pages, t };
}

// CF-247 s2276 (COORD-S1 release 443 §5): the pages the university's own rule all.pdf_page_scope_patterns selects, read by the same proven reader. Used only when
// the whole document and today's titled scope are both held; a scope that is still not proven changes nothing, and the pages read are named in the reason.
function pdfTablesByScope(pages: Awaited<ReturnType<typeof pdfPages>>, scope: RegExp[], opts: PdfTableOptions = {}) {
  const sel = scope.length ? scopePages(pages, scope) : [];
  if (!sel.length || sel.length === pages.length) return null;
  let sp = pages.filter((q) => sel.includes(q.p)), t = pdfTables(sp, opts);
  if (t.status !== "ok") { const cp = clipRunningFooter(sp); if (cp !== sp) { sp = cp; t = pdfTables(sp, opts) } }
  return t.status === "ok" ? { pages: sp, t: { ...t, reason: `scoped by rule to pages ${sel.join(", ")}` } } : null;
}

// CF-247 s1999 Engine-ReaderImageBuildBinding: the hash of this image's reader code, written when the image is built (Dockerfile)
// CF-247 s2233 Reader-LabelledNoscriptBlock: the stored page as every route reads it. The university's page_source key (from its mapping) names the
// labelled noscript blocks read as page text; without it the page is the stored text unchanged. The SHA-256 is always checked on the stored bytes first.
const pageSource = (raw: Uint8Array, ps: unknown): NoscriptKeep =>
  keepLabelledNoscript(new TextDecoder().decode(raw), (ps && typeof ps === "object" ? (ps as { noscript_keep_patterns?: unknown }).noscript_keep_patterns : undefined));
const pageSourceNote = (k: NoscriptKeep) => k.status === "off" ? {} : { page_source: { reader: k.reader, status: k.status, kept: k.kept, dropped: k.dropped } };
// s2311: a page read for its text only (a central key-dates page) returns its closing-date rows beside the text; with no rule, the answer is exactly as before
const withClosing = <T extends { text: string }>(p: T, rule: unknown) => { const c = closingRows(p.text, rule); return c ? { ...p, closing_rows: c } : p };
const CODE_SHA = (() => { try { return Deno.readTextFileSync("/app/code.sha").trim() } catch { return "unknown" } })();

Deno.serve({ port: 8080 }, async (req) => {
  const url = new URL(req.url);
  if (req.method === "GET" && url.pathname === "/health") return out(200, { ok: true, method: PDF_METHOD, code: CODE_SHA });  // s1999: the image's own code hash
  // s1571 (OnDemand engine, domain ondemand): /fields-v1 reads one stored page capture (gzip HTML or markdown) with a university's mapping and returns
  // the fee, CRICOS code and intakes the mapping's year-anchored patterns find. Body: {"mapping": {...}, "fee_year": 2027, "capture": "<base64 gzip>"};
  // x-ss-source-sha256 is the SHA-256 of the inflated capture. It fetches nothing and writes nothing.
  if (req.method === "POST" && url.pathname === "/fields-v1") {
    const rid = req.headers.get("x-ss-request-id") || "", want = req.headers.get("x-ss-source-sha256") || "";
    try {
      const j = await req.json();
      const b = Uint8Array.from(atob(String(j.capture || "")), (ch) => ch.charCodeAt(0));
      const raw = b[0] === 0x1f && b[1] === 0x8b ? await gunzipCapped(b) : b;
      if (hex(await crypto.subtle.digest("SHA-256", raw)) !== want) return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });
      const ps = pageSource(raw, j.mapping?.page_source), page = ps.page, text = plainText(page), year = Number(j.fee_year);  // s2233
      const fields = { ...readFields(text, j.mapping || {}, year, j.url || null, page) }  // s1576: markup for the cricos meta tag
      // PR J: with a proof snapshot, the D74 page checks run on the page_text_v1 text of this same copy (the text D74 proves against); the fields above
      // are unchanged, so every current reader of fields_v1 reads the same result
      // CF-247 s1936 (Engine-OnePreparedPage, plan item E3): the page is prepared once, as page_text_v1 prepares it, and the same prepared text serves the
      // D74 proof here and is returned with the reading (prepared_page), so the database stores it as this copy's page_text_v1 text. The fields read above
      // is unchanged, so no pattern sees the page differently. A PDF copy is not prepared here (page_text_v1 reads it as a document).
      const isPdf = raw[0] === 0x25 && raw[1] === 0x50 && raw[2] === 0x44 && raw[3] === 0x46  // fixed: "%PDF", the file's own signature
      const prepared = j.prepared === true || (j.proof && typeof j.proof === "object") ? readPageText(page, j.url || null, j.page_text || {}) : null
      const proof = j.proof && typeof j.proof === "object" && prepared ? d74Proof(fields, prepared.text, j.url || null, j.proof) : undefined
      // a job that carries its typed context gets one typed record per value beside the reading; the source hash is the one
      // verified above and the evidence is the one this request names (x-ss-request-id, the item's evidence id), never the caller's
      const typed = j.typed && typeof j.typed === "object" ? typedCandidates(fields, j.mapping || {},
        { ...(j.typed.context || {}), url: j.url || null, source_sha256: want, evidence_id: rid || undefined, target_year: year }, j.typed.rules || {}, { text, raw: page }) : undefined
      // s2277: the university's own rule, read on the same prepared text; with none, or for a PDF copy, the answer is exactly as before
      const own = prepared && !isPdf ? ownCodeLabels(prepared.text, j.own_code_labels) : null
      const pair = prepared && !isPdf ? ownCodePairs(prepared.text, j.own_code_pairs) : null  // s2288: the same way
      const closing = prepared && !isPdf ? closingRows(prepared.text, j.closing_rows) : null  // s2311: the same way
      return out(200, { ok: true, request_id: rid, ...fields, ...(proof ? { d74_proof: proof } : {}), ...(typed ? { typed_candidates: typed } : {}), ...(j.prepared === true && prepared && !isPdf ? { prepared_page: { ...prepared, ...pageSourceNote(ps) } } : {}), ...pageSourceNote(ps), ...(own ? { own_label: own } : {}), ...(pair ? { own_pair: pair } : {}), ...(closing ? { closing_rows: closing } : {}) });
    } catch (e) {
      return out(422, { ok: false, error: String((e as Error).message || "READ_FAILED").slice(0, 120), request_id: rid });
    }
  }
  // s1592 (D26): /page-meta-v1 reads one stored page's title, h1, codes and same-host links with offsets; (D21) /description-v1 reads its overview passage
  // s1628: /page-text-v1 returns one stored page's prepared text, title, h1 to h3 headings, same-host links and printed CRICOS codes (no AI)
  if (req.method === "POST" && url.pathname === "/page-text-v1") {
    const rid = req.headers.get("x-ss-request-id") || "", want = req.headers.get("x-ss-source-sha256") || "";
    try {
      const j = await req.json();
      const b = Uint8Array.from(atob(String(j.capture || "")), (ch) => ch.charCodeAt(0));
      const raw = b[0] === 0x1f && b[1] === 0x8b ? await gunzipCapped(b) : b;
      if (hex(await crypto.subtle.digest("SHA-256", raw)) !== want) return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });
      // s1831 (COORD-20261208-446; SPRINT-CAL: VU, Newcastle, Notre Dame, SCU, Federation): a stored PDF (an original_file capture) is read as its text,
      // page by page in reading order, never as its bytes; the same text preparation, codes and limits follow. No tables are proven here (pdf_tables does)
      if (raw[0] === 0x25 && raw[1] === 0x50 && raw[2] === 0x44 && raw[3] === 0x46) {  // fixed: "%PDF", the file's own signature
        const doc = await getDocumentProxy(raw);
        const read = Math.min(doc.numPages, Number(j.opts?.max_pages) > 0 ? Math.floor(Number(j.opts.max_pages)) : 400);  // fixed: the Worker's MAX_PAGES bound
        const pages: string[] = [];
        for (let i = 1; i <= read; i++) pages.push(pdfPageText((await (await doc.getPage(i)).getTextContent()).items));
        return out(200, { ok: true, request_id: rid, ...withClosing(readPageText(pages.join("\n"), j.url || null, j.opts || {}), j.closing_rows), format: "pdf", pdf_pages: doc.numPages, pdf_pages_read: read });
      }
      const ps = pageSource(raw, j.page_source);  // s2233: the item's university's page_source key, sent by the gateway
      return out(200, { ok: true, request_id: rid, ...withClosing(readPageText(ps.page, j.url || null, j.opts || {}), j.closing_rows), ...pageSourceNote(ps) });
    } catch (e) {
      return out(422, { ok: false, error: String((e as Error).message || "READ_FAILED").slice(0, 120), request_id: rid });
    }
  }
  if (req.method === "POST" && (url.pathname === "/page-meta-v1" || url.pathname === "/description-v1")) {
    const rid = req.headers.get("x-ss-request-id") || "", want = req.headers.get("x-ss-source-sha256") || "";
    try {
      const j = await req.json();
      const b = Uint8Array.from(atob(String(j.capture || "")), (ch) => ch.charCodeAt(0));
      const raw = b[0] === 0x1f && b[1] === 0x8b ? await gunzipCapped(b) : b;
      if (hex(await crypto.subtle.digest("SHA-256", raw)) !== want) return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });
      const ps = pageSource(raw, url.pathname === "/page-meta-v1" ? j.mapping?.page_source : j.page_source), page = ps.page;  // s2233
      if (url.pathname === "/page-meta-v1") return out(200, { ok: true, request_id: rid, ...readPageMeta(page, j.url || null, j.mapping || {}), ...pageSourceNote(ps) });
      return out(200, { ok: true, request_id: rid, ...(await readDescription(page, j.mapping || {}, j.ctx || {})), ...pageSourceNote(ps) });
    } catch (e) {
      return out(422, { ok: false, error: String((e as Error).message || "READ_FAILED").slice(0, 120), request_id: rid });
    }
  }
  // s1575 (D8): /calendar-v1 reads an academic calendar capture (HTML or markdown) into period start dates per campus, each with its quote (L44, L45)
  if (req.method === "POST" && url.pathname === "/calendar-v1") {
    const rid = req.headers.get("x-ss-request-id") || "", want = req.headers.get("x-ss-source-sha256") || "";
    try {
      const j = await req.json();
      const b = Uint8Array.from(atob(String(j.capture || "")), (ch) => ch.charCodeAt(0));
      const raw = b[0] === 0x1f && b[1] === 0x8b ? await gunzipCapped(b) : b;
      if (hex(await crypto.subtle.digest("SHA-256", raw)) !== want) return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });
      return out(200, { ok: true, request_id: rid, reader: CALENDAR_V1, rows: readCalendar(plainText(new TextDecoder().decode(raw)), Number(j.fee_year), (j.campuses || []).map(String)) });
    } catch (e) {
      return out(422, { ok: false, error: String((e as Error).message || "READ_FAILED").slice(0, 120), request_id: rid });
    }
  }
  // s1590 (route entry_tables_v1): one stored provider entry page (gzip HTML) read by the AER table readers. With a mapping (pipeline.aer_table_mappings, data)
  // the mapping reader (aer-table-map.ts); without one the existing html-table-v1 reader. Every row goes through entryMatrixParsed unchanged. The answer is
  // the entry-matrix result the platform's writer takes (public.svc_entry_matrix_record via security.aer_container_admit_v1), plus the page's table
  // outline for mapping work. It fetches nothing and writes nothing.
  if (req.method === "POST" && url.pathname === "/entry-tables-v1") {
    const rid = req.headers.get("x-ss-request-id") || "", want = req.headers.get("x-ss-source-sha256") || "";
    const t0 = performance.now();
    try {
      const j = await req.json();
      const b = Uint8Array.from(atob(String(j.capture || "")), (ch) => ch.charCodeAt(0));
      const raw = b[0] === 0x1f && b[1] === 0x8b ? await gunzipCapped(b) : b;
      if (hex(await crypto.subtle.digest("SHA-256", raw)) !== want) return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });
      const isPdf = raw[0] === 0x25 && raw[1] === 0x50 && raw[2] === 0x44 && raw[3] === 0x46;
      // s1774 (COORD-20261207-399, PDF_TABLE): a PDF is read only with a pdf_rows mapping, through pdf.ts (ruled cells proven, the s1253 scope retry)
      // s2241 (release 352 §1): or, when the job's settings switch the aligned grid reader on (grid.on, from reading.entry_grid_reader_on), by that reader
      const gridOn = j.grid?.on === true;
      if (isPdf && j.mapping?.shape !== "pdf_rows" && !gridOn) return out(415, { ok: false, error: "NOT_HTML", request_id: rid });
      const refs = Array.isArray(j.refs) ? j.refs : [], quals = Array.isArray(j.quals) ? j.quals : [];
      // gold1-fix item 10: the job's reader rules aer.minimum_patterns and aer.grade_scale_patterns (settings snapshot); set right before each
      // synchronous read below, so a concurrent request never reads with another job's rules
      const minRules = [j.minimum_patterns ?? null, j.grade_scale_patterns ?? null] as const;
      // s2272 (release 441 §1): a stored JSON answer, or a sheet of a stored spreadsheet, read by the source's own mapping (shape json_rows). Its rows go through
      // entryMatrixParsed unchanged and to the same writer; a mark that is held or gives no row makes the read incomplete, as for the other shapes.
      if (j.mapping?.shape === "json_rows") {
        const ms = () => Math.round(performance.now() - t0), none = (reason: string) => out(200, { ok: true, request_id: rid, proven: false, reader: JSON_ROWS_READER, reason: reason.slice(0, 300), outline: [], wall_ms: ms() });
        const problem = jsonRowsProblem(j.mapping);
        if (problem) return none(`mapping refused: ${problem}`);
        const a = await jsonRows(j.mapping.records, raw, MAX_RAW);
        if (!a.ok) return none(`${a.refusal}: ${a.detail}`);
        const e = jsonRowsEntry(a.result.rows, j.mapping, refs, quals, j.aliases && typeof j.aliases === "object" ? j.aliases : {});
        if (!e.answer.rows.length) return none(e.completeness.reason ?? "no row");
        const p = entryMatrixParsed(e.answer, e.text, Object.assign([], { forms: [] }) as EntryLineSet, { ...(quals.length ? { qualifications: quals } : {}), ...(j.opts?.parse || {}) });
        const result = { rows: p.rows, ...(p.qualification_rows?.length ? { qualification_rows: p.qualification_rows } : {}), dropped: [...p.dropped, ...e.dropped], edition: p.edition ?? null, intake_year: p.intake_year ?? null,
                         slices: 0, worker: "reader-container", reader: JSON_ROWS_READER, page_basis: JSON_ROWS_READER, completeness: e.completeness, records: a.result.records, counts: a.result.counts,
                         ...(j.mapping_version ? { mapping_version: j.mapping_version } : {}) };
        return out(200, { ok: true, request_id: rid, proven: p.rows.length > 0, reader: JSON_ROWS_READER, reason: null, result, outline: [], wall_ms: ms() });
      }
      if (isPdf) {
        const aliases0 = j.aliases && typeof j.aliases === "object" ? j.aliases : {}, opts0 = j.opts && typeof j.opts === "object" ? j.opts : {};
        const doc = await getDocumentProxy(raw); const { OPS } = await getResolvedPDFJS();
        const hc = Array.isArray(j.mapping?.header_columns) ? j.mapping.header_columns.map(String) : [];  // PR-A A3: the mapping's column names by position
        const all = await pdfPages(doc, OPS, Number(opts0.maxPages) || 400);  // fixed: the Worker's MAX_PAGES bound
        let { pages, t } = pdfTablesScoped(all, { columns: hc });
        // s2276: the university's own page scope, carried by the job; with none, exactly as before
        const scope = scopeRules(j.page_scope_patterns);
        if (!scope) return out(200, { ok: true, request_id: rid, proven: false, reader: AER_TABLE_MAP_READER, reason: "page scope refused: a pattern that does not translate exactly", outline: [], wall_ms: Math.round(performance.now() - t0) });
        if (t.status !== "ok") { const s = pdfTablesByScope(all, scope, { columns: hc }); if (s) ({ pages, t } = s) }
        const outline = t.tables.slice(0, 60).map((tb, i) => ({ index: i, page: tb.page, rows: tb.rows, head: [tb.header.join(" | ").slice(0, 200)] }));  // fixed: outline bounds
        // s2241 (release 352 §1): a PDF with no proven ruled table, or none its pdf_rows mapping reads, is tried by the aligned grid reader when the job switches
        // it on: the same pdf-grid-v1 proof and cell reader as the edge entry-matrix job (fail closed per page), with the job's governed heading list
        // (grid.headings, from reading.entry_grid_headings); its rows go through entryMatrixParsed unchanged and to the same writer. Off: exactly as before.
        const gridTry = (why: string) => {
          if (!gridOn) return null;
          const g = pdfGrids2(pages);
          if (g.status !== "ok" || !g.tables.length) return out(200, { ok: true, request_id: rid, proven: false, reader: ENTRY_GRID_READER, reason: `${why}; grid ${g.status}: ${g.reason}`.slice(0, 300), outline, read_pages: pages.length, wall_ms: Math.round(performance.now() - t0) });
          entryMinimumsUse(minRules[0], minRules[1]);
          const gr = entryGridRead(g.tables, refs, quals, entryGridHeadingList(j.grid?.headings), aliases0);
          const p = entryMatrixParsed(gr.answer, g.text, Object.assign([], { forms: [] }) as EntryLineSet, { ...(quals.length ? { qualifications: quals } : {}), ...(opts0.parse || {}) });
          const result = { rows: p.rows, ...(p.qualification_rows?.length ? { qualification_rows: p.qualification_rows } : {}), dropped: [...p.dropped, ...gr.dropped],
                           edition: p.edition ?? null, intake_year: p.intake_year ?? null, slices: 0, worker: "reader-container", reader: ENTRY_GRID_READER, page_basis: PDF_METHOD,
                           cell_reader: { ...gr.stats, tables: g.tables.length, method: g.method, columns_unmapped: gr.columns.filter((c) => c.kind === "unknown").map((c) => c.head) },
                           completeness: entryGridCompleteness(gr) };
          return out(200, { ok: true, request_id: rid, proven: p.rows.length > 0, reader: ENTRY_GRID_READER, reason: why.slice(0, 300), result, outline, read_pages: pages.length, wall_ms: Math.round(performance.now() - t0) });
        };
        if (j.mapping?.shape !== "pdf_rows") return gridTry("no pdf_rows mapping")!;
        if (t.status !== "ok") return gridTry(`pdf ${t.status}: ${t.reason}`) ?? out(200, { ok: true, request_id: rid, proven: false, reader: AER_TABLE_MAP_READER, reason: `pdf ${t.status}: ${t.reason}`.slice(0, 300), outline, read_pages: pages.length, wall_ms: Math.round(performance.now() - t0) });
        entryMinimumsUse(minRules[0], minRules[1]);
        const m = aerPdfRowsRead(t.text, t.forms, j.mapping, refs, quals, aliases0);
        if (!m.answer.rows.length) return gridTry(`pdf_rows: ${m.reason}`) ?? out(200, { ok: true, request_id: rid, proven: false, reader: AER_TABLE_MAP_READER, reason: m.reason, ...(t.reason ? { pdf_note: t.reason } : {}), outline, read_pages: pages.length, wall_ms: Math.round(performance.now() - t0) });
        // s1779: the job's international qualifications reach the parser, so a mapped row of a recognised qualification with no country is kept as a qualification row
        const p = entryMatrixParsed(m.answer, m.text, Object.assign([], { forms: [] }) as EntryLineSet, { ...(quals.length ? { qualifications: quals } : {}), ...(opts0.parse || {}), rowNotes: j.mapping?.notes != null });  // s2278
        const result = { rows: p.rows, ...(p.qualification_rows?.length ? { qualification_rows: p.qualification_rows } : {}), dropped: [...p.dropped, ...m.dropped],
                         edition: p.edition ?? null, intake_year: p.intake_year ?? null, slices: 0, worker: "reader-container", reader: AER_TABLE_MAP_READER, page_basis: PDF_METHOD,
                         completeness: aerTableMapCompleteness(m), ...(j.mapping_version ? { mapping_version: j.mapping_version } : {}) };
        return out(200, { ok: true, request_id: rid, proven: p.rows.length > 0, reader: AER_TABLE_MAP_READER, reason: m.reason, ...(t.reason ? { pdf_note: t.reason } : {}), result, outline, read_pages: pages.length, wall_ms: Math.round(performance.now() - t0) });
      }
      const html = new TextDecoder().decode(raw);
      const aliases = j.aliases && typeof j.aliases === "object" ? j.aliases : {}, opts = j.opts && typeof j.opts === "object" ? j.opts : {};
      const outline = (html.match(/<table\b[\s\S]*?<\/table>/gi) || []).slice(0, 60).map((tb, i) => { const g = htmlTableGrid(tb); return { index: i, rows: g.grid.length, head: g.grid.slice(0, 2).map((r) => r.join(" | ").slice(0, 200)) } });  // fixed: outline bounds
      const empty = Object.assign([], { forms: [] }) as EntryLineSet;
      let reader = "", text = "", answer: any = null, dropped: any[] = [], compl: any = null, reason: string | null = null, mapping_version = j.mapping_version || null;
      if (j.mapping) {
        entryMinimumsUse(minRules[0], minRules[1]);
        const m = aerTableMapRead(html, String(j.url || ""), j.mapping, refs, quals, aliases);
        reader = AER_TABLE_MAP_READER; reason = m.reason;
        if (m.answer.rows.length) { answer = m.answer; text = m.text; dropped = m.dropped; compl = aerTableMapCompleteness(m) }
      } else {
        entryMinimumsUse(minRules[0], minRules[1]);
        const h = entryHtmlTableRead(html, refs, quals, aliases, { minRows: Number(opts.minRows) || 5, providerCountry: String(j.provider_country || "") });
        reader = ENTRY_HTML_TABLE_READER;
        if (h) { answer = h.answer; text = h.text; dropped = [...h.dropped, ...h.skipped.map((k) => ({ reason: k.reason, country: k.heading || `table ${k.index + 1}`, quote: `table ${k.index + 1}: ${k.reason}` }))]; compl = entryHtmlTableCompleteness(h) }
        else reason = "html-table-v1 proved no table";
      }
      if (!answer) return out(200, { ok: true, request_id: rid, proven: false, reader, reason, outline, wall_ms: Math.round(performance.now() - t0) });
      // s1779: with a mapping, the job's international qualifications reach the parser (qualification rows with no country are kept, not dropped)
      const p = entryMatrixParsed(answer, text, empty, { ...(j.mapping && quals.length ? { qualifications: quals } : {}), ...(opts.parse || {}) });
      const result = { rows: p.rows, ...(p.qualification_rows?.length ? { qualification_rows: p.qualification_rows } : {}), dropped: [...p.dropped, ...dropped],
                       edition: p.edition ?? null, intake_year: p.intake_year ?? null, slices: 0, worker: "reader-container", reader, page_basis: reader,
                       completeness: compl, ...(mapping_version ? { mapping_version } : {}) };
      return out(200, { ok: true, request_id: rid, proven: p.rows.length > 0, reader, reason, result, outline, wall_ms: Math.round(performance.now() - t0) });
    } catch (e) {
      return out(422, { ok: false, error: String((e as Error).message || "READ_FAILED").slice(0, 120), request_id: rid });
    }
  }
  // Untether-Core C1: one read operation on one stored copy. Body: {"op", "op_version", "evidence": {"sha256", "content_type", "text" | "bytes_b64"},
  // "rules": {"field", "keys"}, "rule_digest", "input"}. The answer names the evidence, rule digest and this image's code; the gateway signs it.
  // It fetches nothing and writes nothing; an unknown or missing key, a changed evidence hash or rule digest is refused.
  if (req.method === "POST" && url.pathname === "/ops-v1") {
    const rid = req.headers.get("x-ss-request-id") || "";
    try {
      const body = await req.json();
      const maxPages = Number(req.headers.get("x-ss-max-pages") || 0);
      // op 5 (PDF cell grid): the same extraction as /process (unpdf, pdf.ts pdfPages), bounded by the page allowance the caller sends (entry.pdf_max_pages)
      const pdfPositioned = async (b: Uint8Array, n: number) => { const doc = await getDocumentProxy(b); const { OPS } = await getResolvedPDFJS(); return { numPages: doc.numPages, pages: await pdfPages(doc, OPS, n) } };
      const answer = await runOp(body, { build: CODE_SHA, maxBytes: MAX_RAW, maxPages, pdf: (b) => getDocumentProxy(b), pdfPositioned });
      return out(answer.ok ? 200 : 422, { ...answer, request_id: rid });
    } catch (e) {
      return out(400, { ok: false, error: String((e as Error).message || "BAD_REQUEST").slice(0, 120), request_id: rid });
    }
  }
  if (req.method !== "POST" || url.pathname !== "/process") return out(404, { ok: false, error: "NOT_FOUND" });
  const rid = req.headers.get("x-ss-request-id") || "", want = req.headers.get("x-ss-source-sha256") || "", maxPages = Number(req.headers.get("x-ss-max-pages") || 0);
  const t0 = performance.now();
  try {
    const b = new Uint8Array(await req.arrayBuffer());
    const raw = b[0] === 0x1f && b[1] === 0x8b ? await gunzipCapped(b) : b;
    const sha = hex(await crypto.subtle.digest("SHA-256", raw));
    if (sha !== want) return out(400, { ok: false, error: "SOURCE_HASH_MISMATCH", request_id: rid });
    if (!(raw[0] === 0x25 && raw[1] === 0x50 && raw[2] === 0x44 && raw[3] === 0x46)) return out(415, { ok: false, error: "NOT_PDF", request_id: rid });
    const rawBytes = raw.length;  // read before pdf.js takes the buffer
    const doc = await getDocumentProxy(raw); const { OPS } = await getResolvedPDFJS();
    let { pages, t } = pdfTablesScoped(await pdfPages(doc, OPS, maxPages));
    const mem = Deno.memoryUsage();
    return out(200, {
      ok: true, request_id: rid, method: PDF_METHOD, source_sha256: sha, raw_bytes: rawBytes, doc_pages: doc.numPages, read_pages: pages.length,
      pdf: t, pdfPages: pages,
      measured: { wall_ms: Math.round(performance.now() - t0), rss_bytes: mem.rss, heap_used_bytes: mem.heapUsed },
    });
  } catch (e) {
    return out(422, { ok: false, error: String((e as Error).message || "READ_FAILED").slice(0, 120), request_id: rid, wall_ms: Math.round(performance.now() - t0) });
  }
});
