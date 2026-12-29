// ondemand-crawl (CF-247 s1572, S1-Build, 3 Dec 2026; Platform Admin direction 13:15 AEDT, Stage 4e; admin ONDEMAND-ENGINE-DESIGN v0.3).
// Whole-site discovery for one mapped university, behind pipeline setting ondemand.crawl_on (off): security.ondemand_crawl_start_v1 refuses while it is
// off, reserves the whole page limit first (C10, L39) and only then calls this function.
// 1. Platform call (POST with a one-time x-cf-run-nonce from pipeline.svc_pilot_submit_nonce): {"action": "start", crawl_id, url, include_paths, limit}
//    starts one Firecrawl crawl (POST /v2/crawl) with this function as its webhook and records the job (svc_ondemand_crawl_started_v1).
// 2. Firecrawl webhook (POST with X-Firecrawl-Signature): the signature is checked first (HMAC-SHA256 of the raw body with FIRECRAWL_WEBHOOK_SECRET,
//    constant-time); a missing or wrong signature is refused with 401 and nothing is read. Each delivered page is stored once in evidence
//    (layer2/AU/ondemand-crawl/<provider>/<crawl>/<sha256>.html.gz, the markdown beside it as .md.gz) and only then recorded
//    (svc_ondemand_crawl_page_v1); a refused storage write is not recorded (C31). Results expire on Firecrawl after 24 hours, so nothing is read later.
//    crawl.completed or crawl.failed settles the reservation at the credits reported (svc_ondemand_crawl_finish_v1).
// Parsing happens from storage in the reader container (domain ondemand). Errors to callers carry fixed codes only.
// 3. v1.1.0 (s1614, S2-Build, 4 Dec 2026): {"action": "page", crawl_id, provider_id, url, read} (from security.ondemand_page_capture_v1) captures exactly
//    that one address, query string kept: a direct read first ($0, robots.txt respected; read "direct_first"), then one Firecrawl scrape (read
//    "firecrawl", or when the direct read is refused). A redirect to another address or a page in another language (D41) is not stored. The page is
//    stored like a crawl page (C31: stored before recorded) and recorded at the requested address; the reservation settles at the credits used.
// 4. v1.3.0 (s1654, S2-Build, 6 Dec 2026; C73, D58): {"action": "map", map_id, provider_id, url, site, include_paths, limit} (from
//    security.ondemand_site_map_v1) makes one Firecrawl map of the university's own site (POST /v2/map through fcClient, use case course_site_map,
//    site map and subdomains included) and answers with every address it returned (public.svc_ondemand_site_map_store_v1), which keeps the
//    university's own addresses, settles the one credit and fills the download plan. A failed or unanswered map is recorded with a fixed code.
// 5. v1.4.0 (s1673, S2-Build, 6 Dec 2026; AER-049): {"action": "scripts", read_id, evidence_id, storage_path, bucket, sha256} (from
//    security.page_scripts_read_v1) reads one stored page from storage (no fetch, D58), lists its <script src> values and the URL-like strings in its
//    inline scripts (scripts.ts), checks the stored copy's sha256, and answers through public.svc_page_scripts_store_v1.
// 6. v1.5.0 (s1675, ENG-012): a page capture whose address redirects to an https address on one of the provider's hosts (passed by
//    security.ondemand_page_capture_v1) records the target (public.svc_ondemand_crawl_redirect_v1) and stores the page at the final address; any
//    other redirect is refused as "REDIRECTED: <target>".
// 7. v1.6.0 (s1678, COORD-20261206-216; Carleton): a page capture may carry one Cookie header (from security.ondemand_page_capture_v2, checked there:
//    name=value pairs only). It is sent on the direct read only, never to Firecrawl (no fallback: the capture fails with the direct read's reason), and
//    never to another host: redirects are followed by hand, only to https addresses on the provider's hosts, robots.txt read again on a new origin.
// 8. v1.10.0 (s1802, COORD-20261208-425, Platform Admin 8 Dec 2026 07:39): a page capture with read "original_file" stores the university's document
//    itself: the direct read first ($0, robots.txt respected, the provider's hosts only, at most document_max_bytes), then, only when that fails, one
//    Firecrawl scrape asking for rawBase64 (the original response body) with parsers [] through the format profiles (lane ondemand_original_file).
//    v1.10.1 (COORD-20261208-437): when the platform cannot fetch the host's robots.txt (ROBOTS_UNAVAILABLE), the capture falls through to that Firecrawl
//    scrape (Firecrawl applies robots.txt itself); a robots.txt that disallows the path, or a challenge, still stops it.
//    A challenge page is never accepted. The decoded bytes are the evidence: a file that begins %PDF is stored as the PDF, otherwise as the page.
// 9. v1.11.0 (s1819, COORD-20261208-440; Platform Admin 8 Dec 2026 10:52): every page capture ("direct_first" and "original_file") reads in one order,
//    the reader rule all.read_order (default firecrawl, stored_capture, direct), editable per provider on Settings › Toolsets & limits › Reader rules.
//    robots.txt is read first: a disallowed path or a challenge stops every route; one the platform cannot read stops none. A cookie capture stays direct.
// 10. v1.12.0 (v7.2 close, Platform Admin approval by name 10 Dec 2026 07:52 AEDT): (item 4) a direct read keeps a page served as JSON or plain text
//    (a university's own course data address), stored as text, so it no longer falls to a Firecrawl credit; (item 8) a page capture may carry the
//    Firecrawl steps its mapping page_view declares (click, wait, scroll; checked again by pageActions): it is then one Firecrawl scrape with those
//    steps, robots.txt read first, a challenge refused, nothing typed or submitted.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.4";
import { checkProfiles, fcClient, fcFailed, type FcProfiles, type ScrapeProfile } from "../coverage-sweep/firecrawl.ts";  // the one Firecrawl client (logged in pipeline.firecrawl_calls)
import { htmlToText, pageDataItems, robotsAllows } from "../coverage-sweep/extract.ts";
import { challengeMarker, choicesMade, landingHostRefusal, pageActions, pageIsEnglish, readableType, sameAddress } from "./page.ts";  // s2170: landingHostRefusal  // v7.2 close items 4 and 8: readableType, pageActions
import { providerDocumentStructure } from "../coverage-sweep/provider-document-structure.ts";
import { isSpreadsheet, readProviderDocument, retainedDocumentBytes } from "./provider-document.ts";
import { pageScripts } from "./scripts.ts";  // s1673  // s1614; s1647 challengeMarker

// s1677 (6 Dec 2026, COORD-20261206-213): v1.4.0 deploys with s1677; s1673's Deploy on merge stopped at its migration, before any edge function.
const VERSION = "ondemand-crawl-v1.15.0";  // CF-247 s2273 (COORD-S1 release 441 section 2 ): original_file stores a spreadsheet as the file itself; a declared page view may choose one option of a list box // v1.14.0: CF-247 s2170 (COORD-S1 release 160 P0): a read that ends on another host is checked against that host's robots.txt before anything is stored
// was v1.13.0:  // CF-247 s1930 (part A, Platform Admin 12 Dec 2026 07:38 and 07:59): a page capture asks Firecrawl for what its capture lane's format profile says (lanes capture_<via>, or the lane the database names); a screenshot the profile asks for is fetched at once and kept beside the stored page, never a value source
// was v1.12.0:  // v7.2 close (Platform Admin 10 Dec 2026 07:52): a direct read keeps JSON and plain text; declared Firecrawl steps
// was v1.11.0 (s1819, COORD-20261208-440): one read order for every capture (reader rule all.read_order; Firecrawl first by default)
// was v1.9.0 (s1753): the university's own sitemap read by plain HTTP ($0)
// was v1.8.0 (s1738): direct checks of admitted course pages
// Previously v1.6.0.  // v1.6.0 (s1678): a page capture may carry a Cookie header, direct read only, never to another host
// was v1.5.0 (s1675): a page capture follows a redirect on the provider's own hosts; otherwise its target is recorded
// was v1.4.0 (s1673): action scripts, the script addresses of a stored page (no fetch)
// was v1.3.0 (s1654): action map, the university site map that fills the download plan
// was v1.2.0 (s1647): challenge pages told apart from pages with a captcha form; every refusal's reason recorded on the crawl
const FC = "https://api.firecrawl.dev/v2";
const FC_TIMEOUT_MS = 20000;  // fixed: Firecrawl API time-out
const PAGE_FC_TIMEOUT_MS = 45000;  // fixed: API time-out of one Firecrawl page read
const MAP_FC_TIMEOUT_MS = 60000;  // fixed: API time-out of one Firecrawl site map
const DIRECT_TIMEOUT_MS = 15000;  // fixed: direct page read time-out
const ROBOTS_TIMEOUT_MS = 8000;  // fixed: robots.txt read time-out
const COOKIE_MAX_HOPS = 5;  // fixed: redirects followed by hand on a cookie capture (fire guard)
const UA = "CourseFinder-Pilot/ondemand-page-1.1";
const ACCEPT = "text/html, application/json;q=0.9, text/plain;q=0.8";  // v7.2 close item 4: a page, a course data address, or plain text

type Outcome = { ok: boolean; code?: string; credits?: number; [k: string]: unknown };
type Capture = { pdf?: Uint8Array; sheet?: Uint8Array; html: string; markdown: string; via: "direct" | "firecrawl"; credits: number; finalUrl: string; error?: string;
                 screenshot?: string | null; fc?: Record<string, unknown> | null };  // CF-247 s1930: the screenshot link Firecrawl returned (24 hours) and the request it answered

const ownHost = (target: string, hosts: string[]): boolean => {
  let host = ""; try { host = new URL(target).hostname.toLowerCase() } catch { return false }
  return /^https:\/\//i.test(target) && !!host && hosts.some((h) => host === h || host.endsWith("." + h));
};

// s1678: a direct read that carries a Cookie header. Redirects are followed by hand and only on the provider's hosts, so the cookie never leaves them;
// robots.txt is read again when the origin changes. No Firecrawl fallback.
async function readWithCookie(url: string, cookie: string, hosts: string[]): Promise<Capture> {
  let at = url, origin = "";
  for (let hop = 0; hop <= COOKIE_MAX_HOPS; hop++) {
    const u = new URL(at);
    if (!ownHost(at, hosts)) return { html: "", markdown: "", via: "direct", credits: 0, finalUrl: at, error: `REDIRECTED: ${at}`.slice(0, 200) };
    if (u.origin !== origin) {
      const robots = await fetch(u.origin + "/robots.txt", { headers: { "user-agent": UA }, signal: AbortSignal.timeout(ROBOTS_TIMEOUT_MS) }).then((r) => r.ok ? r.text() : "").catch(() => "");
      if (!robotsAllows(robots, u.pathname + u.search)) return { html: "", markdown: "", via: "direct", credits: 0, finalUrl: at, error: "ROBOTS_DISALLOWED" };
      origin = u.origin;
    }
    let r: Response;
    try {
      r = await fetch(u, { redirect: "manual", headers: { "user-agent": UA, "accept-language": "en-AU,en;q=0.9", accept: ACCEPT, cookie }, signal: AbortSignal.timeout(DIRECT_TIMEOUT_MS) });
    } catch { return { html: "", markdown: "", via: "direct", credits: 0, finalUrl: at, error: "DIRECT_FAILED" } }
    const loc = r.headers.get("location");
    if (r.status >= 300 && r.status < 400 && loc) { await r.body?.cancel(); at = new URL(loc, at).toString(); continue }
    const html = r.ok && readableType(r.headers.get("content-type")) ? await r.text() : "";  // v7.2 close item 4
    const mark = html ? challengeMarker(html) : null;
    if (html && !mark) return { html, markdown: "", via: "direct", credits: 0, finalUrl: at };
    return { html: "", markdown: "", via: "direct", credits: 0, finalUrl: at, error: !r.ok ? `DIRECT_HTTP_${r.status}` : mark ? `DIRECT_CHALLENGE:${mark}` : "DIRECT_NOT_READABLE" };
  }
  return { html: "", markdown: "", via: "direct", credits: 0, finalUrl: at, error: "DIRECT_TOO_MANY_REDIRECTS" };
}

// s1819 (COORD-20261208-440; Platform Admin 8 Dec 2026 10:52, "use firecrawl as first choice; leave this a configurable order in the UI"): one read order
// for every capture, the reader rule all.read_order (the provider's own or the global one; Settings › Toolsets & limits › Reader rules). Routes: firecrawl,
// direct, stored_capture (a stored copy named by the request; a fresh capture names none, so it is passed over). An explicit read "firecrawl" reads only that.
const READ_ROUTES = ["firecrawl", "stored_capture", "direct"];
async function readOrder(c: any, provider: string, read: string): Promise<string[]> {
  if (read === "firecrawl") return ["firecrawl"];
  const { data, error } = await c.rpc("svc_reader_rule_v1", { p_provider: /^[0-9a-f-]{36}$/i.test(provider) ? provider : null, p_provider_cricos: null,
    p_field: "all", p_key: "read_order" });
  const order = !error && Array.isArray(data?.value) ? (data.value as unknown[]).map(String).filter((r) => READ_ROUTES.includes(r)) : [];
  return order.length ? order : ["firecrawl", "direct"];  // fixed: the Platform Admin's order when the rule cannot be read
}
// s1819: robots.txt is read once, before any route. A path it disallows, or a challenge in its place, stops every route; one the platform cannot read
// stops none (Firecrawl applies robots.txt itself; RFC 9309 treats an unavailable robots.txt as unavailable, not as a refusal)
// s2170: the text of <origin>/robots.txt, "" when the platform cannot read it
const robotsText = (origin: string): Promise<string> => fetch(origin + "/robots.txt", { headers: { "user-agent": UA }, signal: AbortSignal.timeout(ROBOTS_TIMEOUT_MS) })
  .then(async (r) => r.ok ? await r.text() : (await r.body?.cancel().catch(() => {}), "")).catch(() => "");
async function robotsGate(url: string): Promise<"" | "ROBOTS_DISALLOWED" | "ROBOTS_CHALLENGE"> {
  const u = new URL(url);
  const robots = await robotsText(u.origin);
  if (robots && challengeMarker(robots)) return "ROBOTS_CHALLENGE";
  if (!robotsAllows(robots, u.pathname + u.search)) return "ROBOTS_DISALLOWED";
  return "";
}

async function readPage(c: any, url: string, read: string, provider: string, cookie = "", hosts: string[] = [], actions: Record<string, unknown>[] | null = null, lane = ""): Promise<Capture> {
  if (cookie) return await readWithCookie(url, cookie, hosts);  // s1678
  const u = new URL(url);
  const stop = await robotsGate(url);  // s1819
  if (stop) return { html: "", markdown: "", via: "direct", credits: 0, finalUrl: url, error: stop };
  const errors: string[] = [];
  let credits = 0, via: "direct" | "firecrawl" = "direct";
  // v7.2 close item 8: declared steps need a browser, so a capture with steps is read only through Firecrawl
  for (const route of actions ? ["firecrawl"] : await readOrder(c, provider, read)) {
    if (route === "direct") {
      via = "direct";
      let directError = "";
      try {
        const r = await fetch(u, { redirect: "follow", headers: { "user-agent": UA, "accept-language": "en-AU,en;q=0.9", accept: ACCEPT }, signal: AbortSignal.timeout(DIRECT_TIMEOUT_MS) });
        const html = r.ok && readableType(r.headers.get("content-type")) ? await r.text() : "";  // v7.2 close item 4: HTML, JSON or plain text
        const mark = html ? challengeMarker(html) : null;  // s1647
        if (html && !mark) return { html, markdown: "", via: "direct", credits, finalUrl: r.url || url };
        directError = !r.ok ? `DIRECT_HTTP_${r.status}` : mark ? `DIRECT_CHALLENGE:${mark}` : "DIRECT_NOT_READABLE";
      } catch { directError = "DIRECT_FAILED" }
      errors.push(directError);
    } else if (route === "firecrawl") {
      via = "firecrawl";
      const { data: fc } = await c.rpc("svc_coverage_firecrawl", {});  // the platform's Firecrawl key, as every lane reads it
      if (!fc?.secret) { errors.push("NO_KEY"); continue }
      // CF-247 s1930: the capture lane's format profile (Toolsets & limits › Firecrawl › Format profiles); a lane with none sends the request below as before
      const fcx = fcClient({ headers: { authorization: `Bearer ${fc.secret}`, "content-type": "application/json" }, log: async (p) => { await c.rpc("svc_fc_call_log", { p }) },
                            profiles: lane ? captureLaneProfiles(await fcProfilesFrom(c).catch(() => null), lane) : null });
      const r: any = await fcx.scrape({ url, formats: ["rawHtml", "markdown"], onlyMainContent: false, location: { country: "AU", languages: ["en-AU"] }, ...(actions ? { actions } : {}) },
        { use_case: "ondemand_page_capture", provider_id: provider, url, fresh: true }, { timeoutMs: PAGE_FC_TIMEOUT_MS });  // v7.2 close item 8: the declared steps
      credits += Number.isFinite(Number(r?.rec?.credits_used)) ? Number(r.rec.credits_used) : 0;
      const html = String(r?.html || "");
      // s1647: the reason names what failed (not accepted, empty, or the challenge marker); a challenge is never accepted
      const mark = html ? challengeMarker(html) : null;
      const why = !r?.accepted ? `FIRECRAWL_NOT_ACCEPTED_${r?.code ?? "NO_ANSWER"}` : !html ? "FIRECRAWL_EMPTY" : mark ? `FIRECRAWL_CHALLENGE:${mark}` : "";
      const unmade = why ? "" : choicesMade(actions, r?.d?.data?.actions?.javascriptReturns);  // s2273: a choice that did not report is never stored
      if (unmade) { errors.push(unmade); continue }
      if (why) { errors.push(why); continue }
      return { html, markdown: String(r?.markdown || ""), via: "firecrawl", credits, finalUrl: String(r?.finalUrl || url), screenshot: r?.screenshot ?? null,
               fc: r?.profile ? { profile: r.profile.key, profile_version: r.profile.version, formats: r.profile.formats, max_age_ms: r.profile.max_age_ms, fresh: r.profile.fresh,
                                  page_status: r.page_status ?? null, credits_used: r.rec?.credits_used ?? null, scrape_id: r.rec?.scrape_id ?? null, lane } : null };
    }  // stored_capture: a fresh capture names no stored copy
  }
  // s1647, s1819: every route's reason, in the order tried
  return { html: "", markdown: "", via, credits, finalUrl: url, error: (errors.join("; ") || "NO_READ_ROUTE").slice(0, 200) };
}

// CF-247 s1930: the profiles a page capture uses: its capture lane's profile (and a university override for that lane) as the profile of the
// logged use case ondemand_page_capture, so the call log and spend keep their use case; a capture lane with no profile sends its own request
export function captureLaneProfiles(all: FcProfiles | null, lane: string): FcProfiles | null {
  if (!all || !/^[a-z][a-z0-9_]{0,40}$/.test(lane)) return null;
  const prof = all.lanes?.[lane];
  const overrides = (all.overrides || []).filter((o) => o.lane === lane).map((o) => ({ ...o, lane: "ondemand_page_capture" }));
  if (!prof && !overrides.length) return null;
  return { ...all, lanes: prof ? { ondemand_page_capture: prof } : {}, overrides };
}

// s1802: the format profiles as every lane reads them (Toolsets & limits › Firecrawl › Format profiles); a set that does not pass the check is not used
async function fcProfilesFrom(c: any): Promise<FcProfiles | null> {
  const { data: ws } = await c.rpc("svc_worker_settings_v1", {});
  const P = ws?.scrape_profiles, L = ws?.scrape_profile_lanes, O = ws?.scrape_profile_overrides;
  if (!P || typeof P !== "object" || Array.isArray(P)) return null;
  const all = { version: Number(ws.scrape_profiles_version) || 0, profiles: P as Record<string, ScrapeProfile>, lanes: (L && typeof L === "object" ? L : {}) as Record<string, string>,
                overrides: (Array.isArray(O) ? O : []) as FcProfiles["overrides"] };
  return checkProfiles(all).length ? null : all;
}
const b64Bytes = (v: string) => { const bin = atob(v); const out = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i); return out };
const isPdf = (x: Uint8Array) => x.length > 4 && x[0] === 0x25 && x[1] === 0x50 && x[2] === 0x44 && x[3] === 0x46;  // fixed: "%PDF", the file's own signature

// s1802: the university's document itself; s1819: in the read order (all.read_order), Firecrawl asked for rawBase64 with parsers []
async function readOriginal(c: any, url: string, provider: string, hosts: string[], maxBytes: number): Promise<Capture> {
  const stop = await robotsGate(url);  // s1819: a disallowed path or a challenge stops every route
  if (stop) return { html: "", markdown: "", via: "direct", credits: 0, finalUrl: url, error: stop };
  const errors: string[] = [];
  let credits = 0, via: "direct" | "firecrawl" = "direct";
  const fail = (why: string): Capture => ({ html: "", markdown: "", via, credits, finalUrl: url, error: [...errors, why].join("; ").slice(0, 200) });
  for (const route of await readOrder(c, provider, "original_file")) {
    if (route === "direct") {
      via = "direct";
      let directError = "";
      try {
        const doc = await readProviderDocument(url, hosts, maxBytes, DIRECT_TIMEOUT_MS, COOKIE_MAX_HOPS, UA, fetch, true);
        return { ...doc, markdown: "", via: "direct", credits };
      } catch (error) {
        directError = (error instanceof Error ? error.message : "DIRECT_FAILED").slice(0, 120);
      }
      // a policy refusal is final: robots.txt that disallows the path or answers with a challenge, an address off the provider's hosts, another language, a
      // document over the size cap, the size setting unset. v1.10.1 (COORD-20261208-437): a robots.txt the platform cannot fetch (ROBOTS_UNAVAILABLE, e.g. 403;
      // RFC 9309 treats it as unavailable, not as a refusal) goes on to the next route
      if (/^(ROBOTS_(DISALLOWED|CHALLENGE)|OFF_HOST_REDIRECT|NOT_ENGLISH|DOCUMENT_SIZE)/.test(directError)) return fail(directError);
      errors.push(directError);
    } else if (route === "firecrawl") {
      via = "firecrawl";
      const { data: fc } = await c.rpc("svc_coverage_firecrawl", {});
      if (!fc?.secret) { errors.push("NO_KEY"); continue }
      const fcx = fcClient({ headers: { authorization: `Bearer ${fc.secret}`, "content-type": "application/json" }, log: async (p) => { await c.rpc("svc_fc_call_log", { p }) },
                            profiles: await fcProfilesFrom(c).catch(() => null) });
      const r: any = await fcx.scrape({ url, formats: ["rawBase64"], parsers: [], onlyMainContent: false, location: { country: "AU", languages: ["en-AU"] } },
        { use_case: "ondemand_original_file", provider_id: provider, url, fresh: true }, { timeoutMs: PAGE_FC_TIMEOUT_MS });
      credits += Number.isFinite(Number(r?.rec?.credits_used)) ? Number(r.rec.credits_used) : 0;
      if (!r?.accepted || !r.raw_base64) { errors.push(`FIRECRAWL_NOT_ACCEPTED_${r?.code ?? "NO_ANSWER"}`); continue }
      let bytes: Uint8Array;
      try { bytes = b64Bytes(String(r.raw_base64)) } catch { errors.push("FIRECRAWL_NOT_BASE64"); continue }
      if (!bytes.length) { errors.push("FIRECRAWL_EMPTY"); continue }
      if (bytes.length > maxBytes) return fail("DOCUMENT_SIZE");
      const finalUrl = String(r?.finalUrl || url);
      if (isPdf(bytes)) return { html: "", pdf: bytes, markdown: "", via: "firecrawl", credits, finalUrl };
      if (isSpreadsheet(bytes)) return { html: "", sheet: bytes, markdown: "", via: "firecrawl", credits, finalUrl };  // s2273
      if (!/html/i.test(String(r.content_type || ""))) { errors.push(`FIRECRAWL_DOCUMENT_TYPE:${String(r.content_type || "unknown").slice(0, 40)}`); continue }
      const html = new TextDecoder().decode(bytes);
      const mark = challengeMarker(html);
      if (mark) { errors.push(`FIRECRAWL_CHALLENGE:${mark}`); continue }  // never bypassed
      return { html, markdown: "", via: "firecrawl", credits, finalUrl };
    }  // stored_capture: a fresh capture names no stored copy
  }
  return fail("NO_READ_ROUTE");
}

async function capturePage(c: any, b: any): Promise<Outcome> {
  const crawl = String(b.crawl_id), provider = String(b.provider_id), url = String(b.url), read = String(b.read || "direct_first");
  const hosts: string[] = Array.isArray(b.hosts) ? b.hosts.map((h: unknown) => String(h).toLowerCase()) : [];
  // s1678: the cookie the platform checked (name=value pairs); a malformed one is refused before anything is read
  const cookie = typeof b.cookie === "string" ? b.cookie : "";
  if (cookie && !/^[A-Za-z0-9_-]+=[^;\s]*(; [A-Za-z0-9_-]+=[^;\s]*)*$/.test(cookie)) {  // CF-247 s1916: standard cookie names (letters, digits, _ and -), as the platform check (s1914)
    await c.rpc("svc_ondemand_crawl_started_v1", { p_crawl: crawl, p_job: null, p_error: "COOKIE_INVALID" }); return { ok: false, code: "COOKIE_INVALID" }
  }
  // v7.2 close item 8: declared steps (checked again); a capture that names steps it may not send, or steps with a cookie or a document read, is refused
  const actions = b.actions === undefined || b.actions === null ? null : pageActions(b.actions);
  if ((b.actions !== undefined && b.actions !== null && !actions) || (actions && (cookie || read === "original_file" || b.provider_small || b.action === "mapping_document"))) {
    await c.rpc("svc_ondemand_crawl_started_v1", { p_crawl: crawl, p_job: null, p_error: "ACTIONS_INVALID" }); return { ok: false, code: "ACTIONS_INVALID" }
  }
  let cap: Capture;
  if (read === "original_file") {  // s1802
    try { cap = await readOriginal(c, url, provider, hosts, Number(b.document_max_bytes)) }
    catch { cap = { html: "", markdown: "", via: "direct", credits: 0, finalUrl: url, error: "READ_FAILED" } }
  } else if (b.provider_small || b.action === "mapping_document") {
    try {
      const doc = await readProviderDocument(url, hosts, Number(b.document_max_bytes), DIRECT_TIMEOUT_MS, COOKIE_MAX_HOPS, UA);
      cap = { ...doc, markdown: "", via: "direct", credits: 0 };
    } catch (error) {
      cap = { html: "", markdown: "", via: "direct", credits: 0, finalUrl: url, error: (error instanceof Error ? error.message : "READ_FAILED").slice(0, 150) };
    }
  } else try { cap = await readPage(c, url, read, provider, cookie, hosts, actions, typeof b.lane === "string" ? b.lane : "") } catch { cap = { html: "", markdown: "", via: read === "firecrawl" ? "firecrawl" : "direct", credits: 0, finalUrl: url, error: "READ_FAILED" } }
  const job = `page:${crawl}:${cap.via}`;
  // nothing read and nothing charged: the start fails and settles at 0
  if (cap.error && cap.credits === 0) { await c.rpc("svc_ondemand_crawl_started_v1", { p_crawl: crawl, p_job: null, p_error: cap.error }); return { ok: false, code: cap.error } }
  await c.rpc("svc_ondemand_crawl_started_v1", { p_crawl: crawl, p_job: job, p_error: null });
  const fail = async (code: string): Promise<Outcome> => {
    await c.rpc("svc_ondemand_crawl_finish_v1", { p_job: job, p_ok: false, p_credits: cap.credits, p_refused: 1 });
    await c.rpc("svc_ondemand_crawl_reason_v1", { p_crawl: crawl, p_code: code });  // s1647: the refusal's reason is kept on the crawl
    return { ok: false, code, credits: cap.credits };
  };
  if (cap.error) return await fail(cap.error);
  if (!sameAddress(cap.finalUrl, url)) {
    // s1675 (ENG-012): a redirect to an https address on one of the provider's hosts is followed and stored at the final address;
    // any other redirect is refused with its target, so the lane sees where the address went
    const target = String(cap.finalUrl || "");
    if (!ownHost(target, hosts)) return await fail(`REDIRECTED: ${target}`.slice(0, 200));
    const { data: rd } = await c.rpc("svc_ondemand_crawl_redirect_v1", { p_crawl: crawl, p_target: target });
    if (!rd?.ok) return await fail(`REDIRECTED: ${target}`.slice(0, 200));
    // CF-247 s2170 (release 160 P0): on another host, that host's robots.txt is read for the final address; a refusal keeps redirected_to (recorded
    // above) and stores nothing, for every route (direct, Firecrawl, original file)
    const landing = await landingHostRefusal(url, target, robotsText, robotsAllows);
    if (landing) return await fail(landing);
    if (!pageIsEnglish(cap.html)) return await fail("NOT_ENGLISH");  // D41, on the final page
    try { return { ...(await storePage(c, cap, job, crawl, provider, String(rd.redirected_to), fail)), redirected_to: String(rd.redirected_to) } } catch { return await fail("STORE_FAILED") }
  }
  if (!pageIsEnglish(cap.html)) return await fail("NOT_ENGLISH");  // D41
  try { return await storePage(c, cap, job, crawl, provider, url, fail) } catch { return await fail("STORE_FAILED") }
}

async function storePage(c: any, cap: Capture, job: string, crawl: string, provider: string, url: string, fail: (code: string) => Promise<Outcome>): Promise<Outcome> {
  const file = cap.pdf ?? cap.sheet, bytes = file ? new Uint8Array(file) : new TextEncoder().encode(cap.html);
  const sha = hex(await crypto.subtle.digest("SHA-256", bytes));
  const path = `layer2/AU/ondemand-crawl/${provider}/${crawl}/${sha}.${cap.pdf ? "pdf" : cap.sheet ? "xlsx" : "html"}.gz`;
  const up = await c.storage.from("evidence").upload(path, await gzip(bytes), { contentType: "application/gzip", upsert: true });
  const upMd = cap.markdown ? await c.storage.from("evidence").upload(path.replace(/\.html\.gz$/, ".md.gz"), await gzip(cap.markdown), { contentType: "application/gzip", upsert: true }) : { error: null };
  if (up.error || upMd.error) return await fail("STORAGE_REFUSED");  // C31: a refused storage write is not recorded
  const { data: rec, error: recError } = await c.rpc("svc_ondemand_crawl_page_v1", { p_job: job, p_url: url, p_storage_path: path, p_sha256: sha });
  // v7.2 UniFinder run engine: a page the database did not record keeps the database's own answer, so the run knows why
  if (!rec?.ok) return await fail(String(rec?.code || (recError ? `NOT_RECORDED: ${String(recError.code || "")} ${String(recError.message || "")}`.trim() : "NOT_RECORDED")).slice(0, 200));
  await c.rpc("svc_ondemand_crawl_finish_v1", { p_job: job, p_ok: true, p_credits: cap.credits, p_refused: 0 });
  const files = cap.fc ? await keepFormats(c, cap, path).catch(() => null) : null;  // CF-247 s1930: after the page is recorded; a failure here never fails the capture
  return { ok: true, read_via: cap.via, credits: cap.credits, sha256: sha, storage_path: path, evidence_id: rec?.evidence_id ?? null, ...(files ? { files } : {}) };
}

// CF-247 s1930 (part A): Firecrawl keeps a screenshot for 24 hours, so it is fetched now and kept beside the stored page as received (size cap: setting
// screenshot_max_mb); the evidence row records the files and the request (svc_evidence_formats_attach_v1, as coverage-sweep does). Evidence only:
// no reader takes a value from it.
async function keepFormats(c: any, cap: Capture, path: string): Promise<Record<string, string>> {
  const base = path.replace(/\.html\.gz$|\.gz$/, ""), files: Record<string, string> = { stored: path };
  if (cap.markdown) files.markdown = path.replace(/\.html\.gz$/, ".md.gz");
  if (cap.screenshot) {
    const { data: ws } = await c.rpc("svc_worker_settings_v1", {});
    const maxBytes = (Number(ws?.screenshot_max_mb) > 0 ? Number(ws.screenshot_max_mb) : 15) * 1048576;
    try {
      const r = await fetch(cap.screenshot, { signal: AbortSignal.timeout(30000) });  // fixed: API time-out
      const ct = (r.headers.get("content-type") || "image/png").split(";")[0];
      const bytes = r.ok && /^image\//.test(ct) ? new Uint8Array(await r.arrayBuffer()) : null;
      if (bytes && bytes.length <= maxBytes) {
        const p = `${base}.screenshot.${ct === "image/jpeg" ? "jpg" : ct === "image/webp" ? "webp" : "png"}`;
        const up = await c.storage.from("evidence").upload(p, bytes, { contentType: ct, upsert: true });
        if (!up.error) files.screenshot = p; else files.screenshot_skipped = "not stored";
      } else files.screenshot_skipped = bytes ? `larger than ${Math.round(maxBytes / 1048576)} MB` : "not fetched";
    } catch { files.screenshot_skipped = "not fetched" }
  }
  await c.rpc("svc_evidence_formats_attach_v1", { p_rows: [{ storage_path: path, files, firecrawl: cap.fc }] });
  return files;
}

const j = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { "content-type": "application/json" } });
const svc = () => createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");

export function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
export async function signatureOk(raw: Uint8Array<ArrayBuffer>, header: string | null, secret: string | undefined) {
  if (!secret || !header) return false;
  const [alg, sig] = header.trim().split("=", 2);
  if (alg !== "sha256" || !/^[0-9a-f]{64}$/i.test(sig || "")) return false;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return safeEqual(hex(await crypto.subtle.sign("HMAC", key, raw)), sig.toLowerCase());
}
async function gzip(s: string | Uint8Array<ArrayBuffer>) {
  const cs = new CompressionStream("gzip"); const w = cs.writable.getWriter(); w.write(typeof s === "string" ? new TextEncoder().encode(s) : s); w.close();
  return new Uint8Array(await new Response(cs.readable).arrayBuffer());
}

type CourseMonitorItem = {
  link_id: string;
  course_id: string;
  provider_id: string;
  url: string;
  fingerprint: string | null;
  hosts: string[];
};

async function checkCourseMonitors(
  c: ReturnType<typeof svc>,
  body: { ticket: string; document_bytes: number; items: CourseMonitorItem[] },
) {
  const { ticket, items, document_bytes: documentBytes } = body;
  if (!Array.isArray(items) || !items.length || items.length > 8) return { ok: false, code: "INVALID_BATCH" };
  const results = await Promise.all(items.map(async (item) => {
    const record = async (status: string, reason: string | null, fingerprint?: string, sha256?: string) => {
      const { data, error } = await c.rpc("svc_d74_course_monitor_record_v1", {
        p_link: item.link_id, p_ticket: ticket, p_status: status, p_reason: reason,
        p_fingerprint: fingerprint ?? null, p_sha256: sha256 ?? null,
      });
      return error ? { ok: false, reason: "RECORD_FAILED" } : data;
    };
    try {
      const document = await readProviderDocument(item.url, item.hosts, documentBytes, DIRECT_TIMEOUT_MS, 0, UA);
      if (document.pdf || document.finalUrl !== new URL(item.url).href) return await record("held", "NOT_EXACT_COURSE_HTML");
      const visible = htmlToText(document.html).replace(/\s+/g, " ").trim();
      const structured = pageDataItems(document.html);
      if (!visible && !structured.length) return await record("held", "NO_COURSE_PAGE_TEXT");
      const encoder = new TextEncoder();
      const fingerprint = hex(await crypto.subtle.digest("SHA-256", encoder.encode(JSON.stringify([visible, structured]))));
      let sha256: string | undefined;
      if (item.fingerprint && item.fingerprint !== fingerprint) {
        const bytes = encoder.encode(document.html);
        sha256 = hex(await crypto.subtle.digest("SHA-256", bytes));
        const path = `aer-artifacts/${item.provider_id}/d74-monitor/${item.course_id}/${sha256}.html.gz`;
        const saved = await c.storage.from("evidence").upload(path, await gzip(bytes), { contentType: "application/gzip", upsert: true });
        if (saved.error) return await record("held", "STORAGE_REFUSED");
      }
      return await record("read", null, fingerprint, sha256);
    } catch (error) {
      const reason = error instanceof Error && /^[A-Z0-9_]+$/.test(error.message) ? error.message : "DIRECT_READ_FAILED";
      return await record("held", reason);
    }
  }));
  return { ok: results.every((result) => result?.ok), results };
}

// The service sends one provider batch. Storage addresses and hashes are fixed by its queued rows.
async function readProviderStructures(c: any, b: any): Promise<Outcome> {
  let recorded = 0;
  for (const item of b.items || []) {
    let result = null, error = null, hash = null;
    try {
      const { data: blob, error: storageError } = await c.storage.from(item.bucket).download(item.path);
      if (storageError || !blob) throw new Error("STORAGE_READ_FAILED");
      const bytes = await retainedDocumentBytes(blob, item.path.endsWith(".gz"), Number(b.byte_limit));
      hash = hex(await crypto.subtle.digest("SHA-256", new Uint8Array(bytes)));
      if (hash !== item.sha256) throw new Error("SOURCE_HASH_MISMATCH");
      const html = new TextDecoder().decode(bytes);
      if (challengeMarker(html)) throw new Error("DIRECT_CHALLENGE");
      if (!pageIsEnglish(html)) throw new Error("NOT_ENGLISH");
      result = providerDocumentStructure(html, Number(b.text_limit));
    } catch (e) { error = (e instanceof Error ? e.message : "READ_FAILED").slice(0, 150); }
    const answer = await c.rpc("svc_small_provider_structure_record_v1", {
      p_id: item.id, p_dispatch: b.dispatch, p_hash: hash, p_result: result, p_error: error,
    });
    if (answer.error) return { ok: false, code: "RESULT_RECORD_FAILED", recorded };
    if (answer.data === true) recorded++;
  }
  return { ok: true, recorded };
}

// s1673 (AER-049, D58): the script addresses of a stored page, read from storage (no fetch); the database keeps them
async function readScripts(c: any, b: any): Promise<Outcome> {
  const id = String(b.read_id || "");
  const answer = async (out: unknown, error: string | null) => (await c.rpc("svc_page_scripts_store_v1", { p_read: id, p_out: out, p_error: error })).data;
  const { data: blob, error } = await c.storage.from(String(b.bucket || "evidence")).download(String(b.storage_path || ""));
  if (error || !blob) { await answer(null, "STORAGE_READ_FAILED"); return { ok: false, code: "STORAGE_READ_FAILED" } }
  let bytes = new Uint8Array(await blob.arrayBuffer());
  if (/\.gz$/.test(String(b.storage_path || ""))) {
    try { bytes = new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer()) }
    catch { await answer(null, "GUNZIP_FAILED"); return { ok: false, code: "GUNZIP_FAILED" } }
  }
  const sha = hex(await crypto.subtle.digest("SHA-256", bytes));
  const out = { ...pageScripts(new TextDecoder().decode(bytes)), sha256: sha, sha256_matches: sha === String(b.sha256 || "") };
  const rec = await answer(out, null);
  return { ok: !!rec?.ok, scripts: out.scripts.length, inline_urls: out.inline_urls.length, sha256_matches: out.sha256_matches };
}

// s1753 (COORD-20261207-324, Tier 1, $0): the university's own sitemap read by plain HTTP. robots.txt first (its Sitemap: lines name the files;
// otherwise /sitemap.xml); a sitemap index is followed only to files on the provider's hosts, at most b.child_max files; only addresses on the
// provider's hosts are kept, at most b.url_max. Each file read is stored once (sha256) and recorded with its address before the plan is filled.
// No Firecrawl; a challenge or refusal is reported, never bypassed.
async function sitemapSite(c: any, b: any): Promise<Outcome> {
  const id = String(b.map_id || ""), provider = String(b.provider_id || "")
  const hosts: string[] = Array.isArray(b.hosts) ? b.hosts.map((h: unknown) => String(h).toLowerCase()) : []
  const answer = async (urls: string[], error: string | null) => (await c.rpc("svc_ondemand_site_map_store_v1", { p_map: id, p_urls: urls, p_credits: 0, p_error: error })).data
  const childMax = Math.max(1, Math.min(Number(b.child_max) || 1, 500)), urlMax = Math.max(1, Number(b.url_max) || 1)
  let origin = ""; try { origin = new URL(String(b.url)).origin } catch { await answer([], "BAD_URL"); return { ok: false, code: "BAD_URL" } }
  if (!ownHost(origin + "/", hosts)) { await answer([], "NOT_OWN_HOST"); return { ok: false, code: "NOT_OWN_HOST" } }
  const robots = await fetch(origin + "/robots.txt", { headers: { "user-agent": UA }, signal: AbortSignal.timeout(ROBOTS_TIMEOUT_MS) }).then((r) => r.ok ? r.text() : "").catch(() => "")
  const named = [...robots.matchAll(/^\s*sitemap:\s*(\S+)/gim)].map((m) => m[1]).filter((u) => ownHost(u, hosts))
  const queue: string[] = named.length ? named : [origin + "/sitemap.xml"]
  const seen = new Set<string>(), urls = new Set<string>(), sources: any[] = []
  while (queue.length && seen.size < childMax && urls.size < urlMax) {
    const at = queue.shift()!; if (seen.has(at)) continue; seen.add(at)
    let u: URL; try { u = new URL(at) } catch { continue }
    if (!ownHost(at, hosts) || !robotsAllows(robots, u.pathname + u.search)) { sources.push({ url: at, error: "ROBOTS_OR_HOST" }); continue }
    let bytes = new Uint8Array(), status = 0
    try {
      const r = await fetch(u, { redirect: "manual", headers: { "user-agent": UA, accept: "application/xml,text/xml,*/*" }, signal: AbortSignal.timeout(DIRECT_TIMEOUT_MS) })
      status = r.status
      const loc = r.headers.get("location")
      if (r.status >= 300 && r.status < 400 && loc) { await r.body?.cancel(); const next = new URL(loc, at).toString(); if (ownHost(next, hosts)) queue.unshift(next); continue }
      if (r.ok) bytes = new Uint8Array(await r.arrayBuffer())
    } catch { sources.push({ url: at, error: "DIRECT_FAILED" }); continue }
    if (!bytes.length) { sources.push({ url: at, error: `DIRECT_HTTP_${status}` }); continue }
    if (at.endsWith(".gz")) { try { bytes = new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(new DecompressionStream("gzip"))).arrayBuffer()) } catch { sources.push({ url: at, error: "GZIP_UNREADABLE" }); continue } }
    const xml = new TextDecoder().decode(bytes)
    if (!/<(urlset|sitemapindex)\b/i.test(xml)) { sources.push({ url: at, error: challengeMarker(xml) ? "CHALLENGE" : "NOT_A_SITEMAP" }); continue }
    const locs = [...xml.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/gi)].map((m) => m[1].replace(/&amp;/g, "&")).filter((x) => ownHost(x, hosts))
    const index = /<sitemapindex\b/i.test(xml)
    if (index) for (const x of locs) { if (!seen.has(x)) queue.push(x) } else for (const x of locs) { if (urls.size < urlMax) urls.add(x.split("#")[0]) }
    const sha = hex(await crypto.subtle.digest("SHA-256", bytes))
    const path = `layer2/sitemaps/${provider}/${id}/${sha}.xml.gz`
    const up = await c.storage.from("evidence").upload(path, await gzip(bytes), { contentType: "application/gzip", upsert: true })
    sources.push({ url: at, sha256: sha, storage_path: up.error ? null : path, kind: index ? "index" : "urlset", locs: locs.length, error: up.error ? "STORAGE_REFUSED" : null })
  }
  const rec = await c.rpc("svc_site_map_sources_v1", { p_map: id, p_sources: sources })
  if (rec.error) { await answer([], "SOURCES_NOT_RECORDED"); return { ok: false, code: "SOURCES_NOT_RECORDED" } }
  const list = [...urls]
  if (!list.length) { await answer([], sources.find((x) => x.error)?.error || "NO_ADDRESSES"); return { ok: false, code: "NO_ADDRESSES", sources: sources.length } }
  const saved = await c.rpc("svc_site_map_return_v1", { p_map: id, p_urls: list, p_credits: 0 })
  if (saved.error || saved.data !== true) return { ok: false, code: saved.error?.code || "MAP_RETURN_REFUSED", urls: list.length }
  const stored = (await answer(list, null))
  return { ok: !!stored?.ok, code: stored?.ok ? undefined : String(stored?.code || "STORE_REFUSED"), urls: list.length, sources: sources.length, planned: stored?.planned ?? 0 }
}

// s1654 (C73, D58): one Firecrawl map of the university's own site; the database keeps its own addresses and fills the plan
async function mapSite(c: any, b: any): Promise<Outcome> {
  const id = String(b.map_id || "");
  const answer = async (urls: string[], credits: number, error: string | null) => (await c.rpc("svc_ondemand_site_map_store_v1", { p_map: id, p_urls: urls, p_credits: credits, p_error: error })).data;
  const { data: fc } = await c.rpc("svc_coverage_firecrawl", {});  // the platform's Firecrawl key, as every lane reads it
  if (!fc?.secret) { await answer([], 0, "NO_KEY"); return { ok: false, code: "NO_KEY" } }
  const fcx = fcClient({ headers: { authorization: `Bearer ${fc.secret}`, "content-type": "application/json" }, log: async (p) => { await c.rpc("svc_fc_call_log", { p }) } });
  const m = await fcx.map({ url: String(b.url), limit: Number(b.limit), sitemap: "include", includeSubdomains: true },
                          { use_case: "course_site_map", provider_id: b.provider_id ? String(b.provider_id) : null, url: String(b.url) }, { timeoutMs: MAP_FC_TIMEOUT_MS });
  if (fcFailed(m) || !m.ok) { const code = `FIRECRAWL_MAP_${m.http ?? "NO_ANSWER"}`; await answer([], m.http === null ? 0 : 1, code); return { ok: false, code } }
  const urls = (m.raw as unknown[]).map((x: any) => (typeof x === "string" ? x : String(x?.url || ""))).filter((u: string) => /^https?:\/\//.test(u));
  const saved = await c.rpc("svc_site_map_return_v1", {p_map:id, p_urls:urls, p_credits:1});
  if (saved.error || saved.data !== true) return {ok:false,code:saved.error?.code || "MAP_RETURN_REFUSED",urls:urls.length};
  const stored = await c.rpc("svc_ondemand_site_map_store_v1", {p_map:id,p_urls:urls,p_credits:1,p_error:null});
  if (stored.error) return {ok:false,code:stored.error.code || "MAP_CLASSIFICATION_FAILED",urls:urls.length,retained:true};
  const rec = stored.data;
  return { ok: !!rec?.ok, code: rec?.ok ? undefined : String(rec?.code || "STORE_REFUSED"), urls: urls.length, on_site: rec?.on_site ?? 0, planned: rec?.planned ?? 0 };
}

Deno.serve(async (req) => { console.log(JSON.stringify({ run_id: req.headers.get("x-run-id"), fn: "ondemand-crawl" }));  // s1579 (DR-1): x-run-id first, so a runtime kill (546) joins to its run
  if (req.method !== "POST") return j({ error: "POST_REQUIRED", workerVersion: VERSION }, 405);
  const c = svc();
  const raw = new Uint8Array(await req.arrayBuffer());
  const nonce = (req.headers.get("x-cf-run-nonce") || "").trim();
  try {
    if (nonce) {
      const { data: ok } = await c.rpc("svc_pilot_consume_nonce", { p_function: "ondemand-crawl", p_nonce: nonce });
      if (!ok) return j({ error: "UNAUTHORISED", workerVersion: VERSION }, 401);
      const b = JSON.parse(new TextDecoder().decode(raw) || "{}");
      if (b.action === "page") { const out = await capturePage(c, b); return j({ ...out, workerVersion: VERSION }, out.ok ? 200 : 422) }  // s1614
      if (b.action === "course_monitor") {
        const out = await checkCourseMonitors(c, b);
        return j({ ...out, workerVersion: VERSION }, out.ok ? 200 : 422);
      }
      if (b.action === "mapping_document") { const out = await capturePage(c, b); return j({ ...out, workerVersion: VERSION }, out.ok ? 200 : 422) }
      if (b.action === "map") { const out = await mapSite(c, b); return j({ ...out, workerVersion: VERSION }, out.ok ? 200 : 422) }  // s1654
      if (b.action === "sitemap") { const out = await sitemapSite(c, b); return j({ ...out, workerVersion: VERSION }, out.ok ? 200 : 422) }  // s1753
      if (b.action === "provider_health") {
        const { data, error } = await c.rpc("svc_small_provider_runtime_v1", { p_version: VERSION, p_ticket: b.ticket });
        return j({ ok: data === true && !error, workerVersion: VERSION }, error || !data ? 409 : 200);
      }
      if (b.action === "provider_structures") { const out = await readProviderStructures(c, b); return j({ ...out, workerVersion: VERSION }, out.ok ? 200 : 422) }
      if (b.action === "scripts") { const out = await readScripts(c, b); return j({ ...out, workerVersion: VERSION }, out.ok ? 200 : 422) }  // s1673
      if (b.action !== "start") return j({ error: "UNKNOWN_ACTION", workerVersion: VERSION }, 400);
      const self = `${Deno.env.get("SUPABASE_URL")}/functions/v1/ondemand-crawl`;
      const { data: fc } = await c.rpc("svc_coverage_firecrawl", {});  // the platform's Firecrawl key, as every lane reads it
      if (!fc?.secret) return j({ error: "NO_KEY", workerVersion: VERSION }, 503);
      const r = await fetch(`${FC}/crawl`, {
        method: "POST", signal: AbortSignal.timeout(FC_TIMEOUT_MS),
        headers: { authorization: `Bearer ${fc.secret}`, "content-type": "application/json" },
        body: JSON.stringify({ url: String(b.url), includePaths: (b.include_paths || []).map(String), limit: Number(b.limit),
                               scrapeOptions: { formats: ["rawHtml", "markdown"], onlyMainContent: false },
                               webhook: { url: self, events: ["page", "completed", "failed"], metadata: { crawl_id: String(b.crawl_id), provider_id: String(b.provider_id) } } }),
      });
      const d = await r.json().catch(() => ({}));
      const job = r.ok && d?.id ? String(d.id) : null;
      await c.rpc("svc_ondemand_crawl_started_v1", { p_crawl: String(b.crawl_id), p_job: job, p_error: job ? null : `HTTP ${r.status}` });
      return j({ ok: !!job, workerVersion: VERSION }, job ? 200 : 502);
    }
    if (!(await signatureOk(raw, req.headers.get("x-firecrawl-signature"), Deno.env.get("FIRECRAWL_WEBHOOK_SECRET")))) return j({ error: "UNAUTHORISED" }, 401);
    const ev = JSON.parse(new TextDecoder().decode(raw) || "{}");
    const type = String(ev.type || ""), job = String(ev.id || ev.jobId || "");
    if (type === "crawl.page") {
      let refused = 0;
      for (const p of Array.isArray(ev.data) ? ev.data : []) {
        const html = String(p.rawHtml || p.html || ""), url = String(p?.metadata?.sourceURL || p?.metadata?.url || "");
        if (!html || !url) continue;
        const sha = hex(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(html)));
        const provider = String(ev?.metadata?.provider_id || "unknown"), crawl = String(ev?.metadata?.crawl_id || job);
        const path = `layer2/AU/ondemand-crawl/${provider}/${crawl}/${sha}.html.gz`;
        const up = await c.storage.from("evidence").upload(path, await gzip(html), { contentType: "application/gzip", upsert: true });
        const upMd = p.markdown ? await c.storage.from("evidence").upload(path.replace(/\.html\.gz$/, ".md.gz"), await gzip(String(p.markdown)), { contentType: "application/gzip", upsert: true }) : { error: null };
        if (up.error || upMd.error) { refused++; continue }  // C31: a refused storage write is not recorded
        await c.rpc("svc_ondemand_crawl_page_v1", { p_job: job, p_url: url, p_storage_path: path, p_sha256: sha });
      }
      return j({ ok: true, refused });
    }
    if (type === "crawl.completed" || type === "crawl.failed") {
      const credits = Number.isFinite(Number(ev?.creditsUsed)) ? Number(ev.creditsUsed) : null;  // unknown stays reserved
      await c.rpc("svc_ondemand_crawl_finish_v1", { p_job: job, p_ok: type === "crawl.completed", p_credits: credits, p_refused: 0 });
      return j({ ok: true });
    }
    return j({ ok: true, ignored: type });
  } catch {
    return j({ error: "FAILED", workerVersion: VERSION }, 500);
  }
});
