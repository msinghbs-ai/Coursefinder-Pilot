// TEMPORARY AU OnDemand pilot capture (AU5 + AU10; fee schedules) (SS-Pilot chat, Platform Admin direct-write override, 3 Dec 2026 10:01 AEDT).
// Not in git: live-only exception, to be recorded and removed (S1 delete list) after the pilot.
// Writes only: evidence bucket objects under pilot-au5/ and pipeline.evidence_artifacts rows (metadata.pilot = 'au5-20261203').
// It never writes catalogue tables; admission is a separate, reviewed SQL step.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { parseHTML } from "npm:linkedom@0.18.5";
import postgres from "npm:postgres@3.4.4";
const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 4, idle_timeout: 20 });

const TOKEN_SHA = "28a0aade9132c5dd96d33694607a38b1e980b63fe1ea9336d05e820990e7a723";
const EXPIRES = Date.parse("2026-12-08T01:00:00Z");
const PILOT = "au5-20261203";
const PROVIDERS: Record<string, { host: string[]; recipe: string }> = {
  "68022bdf-43e8-44b3-ac14-e9eed9f71e83": { host: ["www.sydney.edu.au"], recipe: "sydney_ls" },
  "de2201a1-69ee-40ff-b6aa-0e54e535e6c0": { host: ["adelaideuni.edu.au", "www.adelaideuni.edu.au", "adelaide.edu.au"], recipe: "adelaide_int" },
  "188103a5-1aba-4f99-bd3e-0416659086d3": { host: ["www.mq.edu.au", "coursehandbook.mq.edu.au"], recipe: "mq_click" },
  "9d22a19e-c3f7-4012-b738-17bc0b481e7f": { host: ["www.uts.edu.au"], recipe: "uts_cookie" },
  "349da14b-66b1-4c57-9dfd-6f9c36412432": { host: ["www.swinburne.edu.au"], recipe: "swinburne_actions" },
};
type Cfg = { host: string[]; recipe: string; headers?: Record<string, string>; actions?: any[]; suffix?: string; construct?: string[]; mapRewrite?: string };
async function loadCfg(sb: any): Promise<Record<string, Cfg>> {
  const extra = await sb.storage.from("evidence").download("pilot-au5/providers.json").then(async (x: any) => x.data ? JSON.parse(await x.data.text()) : {}).catch(() => ({}));
  return { ...PROVIDERS, ...extra } as Record<string, Cfg>;
}
const j = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { "content-type": "application/json" } });
const sha = async (s: string) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))).map((b) => b.toString(16).padStart(2, "0")).join("");
const clean = (s: string | null | undefined, n = 400) => (s ?? "").replace(/\s+/g, " ").trim().slice(0, n);
export const slug = (s: string) => s.toLowerCase().normalize("NFKD").replace(/[̀-ͯ]/g, "").replace(/&/g, " and ").replace(/\(([^)]*)\)/g, " $1 ").replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
const lastSeg = (u: string) => { try { const p = new URL(u).pathname.replace(/\/+$/, "").replace(/\.html?$/, ""); return p.split("/").pop() ?? ""; } catch { return ""; } };

const VIEW_JS = "(()=>{const t=document.body.innerText;const sl=(re,a,b)=>{const i=t.search(re);return i<0?null:t.slice(Math.max(0,i-a),i+b)};return {showing:sl(/Showing information for|I'm an? *\\s*(international|domestic) student|I am an? (international|domestic) student/i,10,160),fee:sl(/(20\\d\\d) tuition fees|Estimated annual fee|International course fees|Indicative annual fee|Indicative first-year|annual tuition fee|International fee/i,120,700),start:sl(/Location and start dates|Start dates?|Starting dates?|Intakes?\\b|Commencing/i,20,600)}})()";
function recipeBody(recipe: string, body: Record<string, unknown>, cfg?: Cfg) {
  if (recipe === "data" && cfg) {
    if (cfg.headers) body.headers = cfg.headers;
    body.actions = [...(cfg.actions ?? [{ type: "wait", milliseconds: 1500 }]), { type: "executeJavascript", script: VIEW_JS }];
    return body;
  }
  if (recipe === "uts_cookie") body.headers = { Cookie: "student-type=international" };
  if (recipe === "sydney_ls") {
    body.actions = [
      { type: "executeJavascript", script: "(()=>{localStorage.setItem('page-course-search.personalisation',JSON.stringify({selectedYear:2027,selectedNationality:'international',selectedStudyLevels:'all study'}));location.reload();return true})()" },
      { type: "wait", milliseconds: 5000 },
      { type: "executeJavascript", script: VIEW_JS },
      { type: "executeJavascript", script: "(()=>{const b=[...document.querySelectorAll('button.m-nav-tabs__button')].find(x=>/Fees/.test(x.textContent));if(b)b.click();return !!b})()" },
      { type: "wait", milliseconds: 2000 },
      { type: "executeJavascript", script: VIEW_JS },
    ];
  }
  if (recipe === "mq_click") {
    body.actions = [
      { type: "wait", milliseconds: 2500 },
      { type: "executeJavascript", script: "(()=>{const b=document.querySelector('[aria-label=\\'setInternational\\']');if(b)b.click();return !!b})()" },
      { type: "wait", milliseconds: 2500 },
      { type: "executeJavascript", script: VIEW_JS },
    ];
  }
  if (recipe === "adelaide_int") {
    body.actions = [{ type: "wait", milliseconds: 1500 }, { type: "executeJavascript", script: VIEW_JS }];
  }
  if (recipe === "swinburne_actions") {
    body.actions = [
      { type: "executeJavascript", script: "(()=>{const t=document.querySelector('#student-toggle--international');if(t){t.checked=true;t.dispatchEvent(new Event('change',{bubbles:true}));}const b=document.querySelector('#btn-apply-student-type');if(b)b.click();return !!t;})()" },
      { type: "wait", milliseconds: 1500 },
      { type: "executeJavascript", script: "(()=>{const x=document.querySelector('#customtabs-item-fees---scholarships-tab');if(x)x.click();return !!x;})()" },
      { type: "wait", milliseconds: 1500 },
      { type: "executeJavascript", script: "(()=>({ss:sessionStorage.getItem('swinburneStudentType'),intl:!!document.querySelector('.course-fees.international'),intlVisible:(()=>{const e=document.querySelector('.course-fees.international');return !!e&&e.offsetParent!==null})(),domVisible:(()=>{const e=document.querySelector('.course-fees.domestic');return !!e&&e.offsetParent!==null})(),feeText:(document.querySelector('.course-fees.international')?.innerText||'').slice(0,900)}))()" },
      { type: "executeJavascript", script: VIEW_JS },
    ];
  }
  return body;
}

function snippets(text: string) {
  const out: { fees: string[]; dates: string[]; years: Record<string, number> } = { fees: [], dates: [], years: {} };
  for (const m of text.matchAll(/(A\$|AUD\s?\$?|\$)\s?\d{1,3}(,\d{3})+(\.\d\d)?/g)) {
    if (out.fees.length >= 14) break;
    out.fees.push(clean(text.slice(Math.max(0, m.index! - 220), m.index! + 60), 300));
  }
  const dre = /(semester|trimester|term|session|intake|commenc|start date|starts|study period|key dates|census|orientation|applications? (close|open))[^.\n]{0,160}/gi;
  for (const m of text.matchAll(dre)) {
    if (out.dates.length >= 14) break;
    const s = clean(text.slice(Math.max(0, m.index! - 60), m.index! + 200), 260);
    if (/(20(2[5-8]))|(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*/i.test(s)) out.dates.push(s);
  }
  for (const m of text.matchAll(/\b20(2[4-9])\b/g)) out.years[m[0]] = (out.years[m[0]] ?? 0) + 1;
  return out;
}

const MONTHS: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
function parseView(recipe: string, js: any[], md: string, url = "") {
  const views = js.map((x: any) => x?.value).filter((v: any) => v && typeof v === "object");
  const pick = (k: string) => views.map((v: any) => v[k]).filter(Boolean).pop() ?? null;
  let showing = pick("showing"); let feeTxt = pick("feeText") || pick("fee"); let startTxt = pick("start");
  if (recipe === "uts_cookie" || !feeTxt) {
    const i = md.search(/20\d\d Indicative tuition fees for international students|Indicative First-Year tuition fee|Indicative annual fees?/i);
    if (i >= 0) feeTxt = md.slice(Math.max(0, i - 40), i + 600);
    const k = md.search(/### INTAKE|Start date|Intakes?/i);
    if (!startTxt && k >= 0) startTxt = md.slice(k, k + 1200);
    if (!showing && /international students/i.test(feeTxt ?? "")) showing = "international (page text)";
  }
  const clean2 = (x: string | null) => (x ?? "").replace(/\s+/g, " ").trim();
  feeTxt = clean2(feeTxt); startTxt = clean2(startTxt); showing = clean2(showing);
  const intlView = /international/i.test(showing) && !/domestic students?,/i.test(showing) || (recipe === "uts_cookie" && /international students/i.test(feeTxt)) || recipe === "adelaide_int" || (recipe === "data" && showing === "international (page text)");
  // fee: prefer first-year/annual figure near an international marker
  let amount: number | null = null, basis: string | null = null, year: number | null = null, quote: string | null = null;
  const fm = feeTxt.match(/(First-Year tuition fee\**:?\**\s*|Estimated annual fee\s*|(20\d\d) tuition fees\s*|annual fees?[^$]{0,200}|)(AUD\s?\$|A\$|\$)\s?([\d,]{4,}(?:\.\d\d)?)/i);
  if (fm) { amount = Number(fm[4].replace(/,/g, "")); quote = feeTxt.slice(Math.max(0, (fm.index ?? 0) - 60), (fm.index ?? 0) + fm[0].length + 120); basis = /total (tuition )?fee/i.test(fm[1] || "") ? "total" : (/first-year/i.test(fm[1] || "") ? "first_year" : "annual"); }
  if (amount === null) {
    const anu = md.match(/Annual indicative fee for international students\s*\$\s?([\d,]{4,}(?:\.\d\d)?)/i);
    const cur = md.match(/(20\d\d) International indicative fees[\s#*]*Indicative year 1 fee\s*\$\s?([\d,]{4,}(?:\.\d\d)?)/i);
    if (anu) { amount = Number(anu[1].replace(/,/g, "")); basis = "annual"; quote = md.slice(Math.max(0, (anu.index ?? 0) - 40), (anu.index ?? 0) + anu[0].length + 40).replace(/\s+/g, " "); showing = showing || "international (page text)"; feeTxt = quote; }
    else if (/First year fee \(international\)/i.test(md)) {
      const blk = md.match(/First year fee \(international\)([\s\S]{0,160}?)(?=Full course fee|Australian Qualifications|$)/i);
      const y27 = blk ? blk[1].match(/(2027)[\s*]*\$\s?([\d,]{4,})/) : null;
      if (y27) { amount = Number(y27[2].replace(/,/g, "")); basis = "first_year"; year = 2027; quote = ("First year fee (international) " + blk![1]).replace(/\s+/g, " ").trim().slice(0, 160); showing = showing || "international (page text)"; feeTxt = quote; }
    }
    if (amount === null && cur) { amount = Number(cur[2].replace(/,/g, "")); basis = "first_year"; year = Number(cur[1]); quote = md.slice(Math.max(0, cur.index ?? 0), (cur.index ?? 0) + cur[0].length + 80).replace(/\s+/g, " "); showing = showing || "international (page text)"; feeTxt = quote; }
  }
  const ym = (feeTxt + " " + showing).match(/\b(2026|2027|2028)\b/g);
  if (ym) year = Math.max(...ym.map(Number));
  if (!year || (recipe === "data" && /\/(2026|2027|2028)\//.test(url))) { const um = url.match(/\/(2026|2027|2028)\//); if (um) year = Number(um[1]); }
  // intakes
  const intakes: any[] = [];
  for (const m of startTxt.matchAll(/(Session|Semester|Trimester|Term)\s*(\d)\s*\((\d{1,2})\s+([A-Za-z]{3,9})\s+(20\d\d)\)/g)) {
    const mo = MONTHS[m[4].slice(0, 3).toLowerCase()]; if (mo) intakes.push({ label: `${m[1]} ${m[2]}`, start_date: `${m[5]}-${String(mo).padStart(2, "0")}-${String(m[3]).padStart(2, "0")}`, year: Number(m[5]) });
  }
  if (!intakes.length) {
    const seenL = new Set<string>();
    for (const m of startTxt.matchAll(/\b(Semester|Trimester|Term) (\d), (20\d\d) ([A-Z][A-Za-z()' ]{1,40}?) (?:Yes|No)\b/g)) { const k = `${m[1]} ${m[2]}|${m[3]}|${m[4]}`; if (!seenL.has(k)) { seenL.add(k); intakes.push({ label: `${m[1]} ${m[2]}`, start_date: null, year: Number(m[3]), location: m[4].trim() }); } }
  }
  if (!intakes.length) {
    for (const m of startTxt.matchAll(/(Autumn|Spring|Summer|Winter|July) Session (20\d\d)/g)) intakes.push({ label: `${m[1]} Session`, start_date: null, year: Number(m[2]) });
    if (!intakes.length) {
      const seen = new Set<number>();
      for (const m of startTxt.matchAll(/\b(January|February|March|April|May|June|July|August|September|October|November|December)\b(?!\s+\d)/g)) {
        const mo = MONTHS[m[1].slice(0, 3).toLowerCase()]; if (mo && !seen.has(mo)) { seen.add(mo); intakes.push({ label: m[1], start_date: null, month: mo, year: null }); }
      }
    }
  }
  return { showing, intlView, fee: { amount, basis, year, quote }, start_text: startTxt.slice(0, 400), intakes };
}

async function scrape(fcKey: string, url: string, recipe: string, cfg?: Cfg) {
  if (cfg?.suffix && !url.includes(cfg.suffix.replace(/^[?#&]/, ""))) url = url.split("#")[0] + (cfg.suffix.startsWith("?") && url.includes("?") ? "&" + cfg.suffix.slice(1) : cfg.suffix);
  const body = recipeBody(recipe, { url, formats: ["rawHtml", "markdown"], onlyMainContent: false, maxAge: 0, timeout: 60000, proxy: "basic" }, cfg);
  const r = await fetch("https://api.firecrawl.dev/v2/scrape", { method: "POST", headers: { authorization: `Bearer ${fcKey}`, "content-type": "application/json" }, body: JSON.stringify(body), signal: AbortSignal.timeout(90000) });
  const d: any = await r.json().catch(() => null);
  return { http: r.status, ok: !!d?.success, error: d?.error ?? null, html: (d?.data?.rawHtml ?? "") as string, md: (d?.data?.markdown ?? "") as string, meta: d?.data?.metadata ?? {}, js: d?.data?.actions?.javascriptReturns ?? [] };
}

function pageFacts(html: string, md: string, recipe: string) {
  const { document } = parseHTML(html || "<html></html>");
  const title = clean(document.querySelector("h1")?.textContent ?? document.title, 200);
  const body = clean(document.body?.textContent ?? "", 400000);
  const cricos = [...new Set([...body.matchAll(/\b(\d{6}[A-Z])\b/g)].map((m) => m[1]))].slice(0, 6);
  let feeText = md;
  if (recipe === "swinburne_actions") {
    const e = document.querySelector(".course-fees.international");
    if (e) feeText = clean(e.textContent, 20000);
  }
  return { title, cricos, intlWord: /international (student|applicant)s?/i.test(body), snippetsFee: snippets(feeText).fees, snippetsAll: snippets(md) };
}

Deno.serve(async (req) => {
  if (Date.now() > EXPIRES) return j({ error: "expired" }, 410);
  if ((await sha(req.headers.get("x-pilot-token") ?? "")) !== TOKEN_SHA) return j({ error: "forbidden" }, 403);
  const b: any = await req.json().catch(() => ({}));
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: fc, error: fcErr } = await sb.rpc("svc_coverage_firecrawl");
  if (fcErr || !fc?.secret) return j({ error: "no firecrawl key", detail: fcErr?.message }, 500);
  const fcKey = fc.secret as string;
  if (b.mode === "setcfg") {
    const cur = await sb.storage.from("evidence").download("pilot-au5/providers.json").then(async (x: any) => x.data ? JSON.parse(await x.data.text()) : {}).catch(() => ({}));
    const next = { ...cur, ...(b.cfg ?? {}) };
    const up = await sb.storage.from("evidence").upload("pilot-au5/providers.json", new Blob([JSON.stringify(next, null, 1)], { type: "application/json" }), { upsert: true });
    return j({ ok: !up.error, error: up.error?.message ?? null, providers: Object.keys(next).length });
  }
  const CFG = await loadCfg(sb);
  const prov = CFG[b.provider_id];
  const TAG: string = b.pilot ?? PILOT;
  if (!prov) return j({ error: "provider not in pilot" }, 400);

  if (b.mode === "probe") {
    const u = new URL(b.url);
    if (!prov.host.includes(u.host)) return j({ error: "host not allowed" }, 400);
    const s = await scrape(fcKey, u.toString(), b.recipe ?? prov.recipe, { ...prov, ...(b.cfg ?? {}) });
    const f = pageFacts(s.html, s.md, b.recipe ?? prov.recipe);
    const out: any = { http: s.http, ok: s.ok, error: s.error, status: s.meta?.statusCode, finalUrl: s.meta?.url, credits: s.meta?.creditsUsed, parsed: parseView(b.recipe ?? prov.recipe, s.js, s.md, s.meta?.url ?? u.toString()), title: f.title, cricos: f.cricos, mdLen: s.md.length, js: s.js };
    if (b.discover) { out.feeSnips = f.snippetsFee; out.dateSnips = f.snippetsAll.dates.slice(0, 8); out.intlCtl = [...new Set([...(s.html.matchAll(/<[^>]{0,200}(international|domestic)[^>]{0,200}>/gi))].map((m) => m[0].slice(0, 220)))].slice(0, 12); if (b.grep) { const re = new RegExp(b.grep, "gi"); out.grep = [...s.md.matchAll(re)].slice(0, 10).map((m) => s.md.slice(Math.max(0, m.index! - 200), m.index! + 400).replace(/\s+/g, " ")); } }
    return j(out);
  }

  if (b.mode === "run") {
    const self = `${Deno.env.get("SUPABASE_URL")}/functions/v1/tmp-au5-capture-20261203`;
    const tok = req.headers.get("x-pilot-token")!;
    const limit = b.limit ?? 18, offset = b.offset ?? 0;
    const work = (async () => {
      const stop = await sb.storage.from("evidence").download("pilot-au5/stop.json").then((x) => !!x.data).catch(() => false);
      if (stop) return;
      const r = await fetch(self, { method: "POST", headers: { "content-type": "application/json", "x-pilot-token": tok }, body: JSON.stringify({ ...b, mode: "capture", offset, limit }), signal: AbortSignal.timeout(145000) }).catch((e) => ({ json: async () => ({ error: String(e) }) } as any));
      const out = await r.json().catch(() => null);
      const m: any = await sb.storage.from("evidence").download(`pilot-au5/${b.file ?? "match"}/${b.provider_id}.json`).then(async (x) => JSON.parse(await x.data!.text()));
      const total = m.matches.length;
      await sb.storage.from("evidence").upload(`pilot-au5/progress/${b.provider_id}-${String(offset).padStart(5, "0")}.json`, new Blob([JSON.stringify({ at: new Date().toISOString(), offset, limit, total, out })], { type: "application/json" }), { upsert: true });
      if (offset + limit < total && b.chain !== false) await fetch(self, { method: "POST", headers: { "content-type": "application/json", "x-pilot-token": tok }, body: JSON.stringify({ ...b, mode: "run", offset: offset + limit, limit }) }).catch(() => null);
    })();
    // @ts-ignore EdgeRuntime is provided by Supabase
    EdgeRuntime.waitUntil(work);
    return j({ started: true, offset, limit });
  }

  if (b.mode === "map") {
    const r = await fetch("https://api.firecrawl.dev/v2/map", { method: "POST", headers: { authorization: `Bearer ${fcKey}`, "content-type": "application/json" }, body: JSON.stringify({ url: b.url, limit: 5000, search: b.search ?? undefined, includeSubdomains: false, sitemap: "include" }), signal: AbortSignal.timeout(120000) });
    const d: any = await r.json().catch(() => null);
    const links: string[] = (d?.links ?? []).map((x: any) => typeof x === "string" ? x : x?.url).filter(Boolean);
    const re = new RegExp(b.pattern ?? ".");
    const kept = [...new Set(links.filter((u) => re.test(u)).map((u) => u.split("#")[0].split("?")[0]))];
    const path = `pilot-au5/maps/${b.provider_id}.json`;
    const prev = await sb.storage.from("evidence").download(path).then(async (x) => x.data ? JSON.parse(await x.data.text()) : []).catch(() => []);
    const all = [...new Set([...(b.append ? prev : []), ...kept])];
    await sb.storage.from("evidence").upload(path, new Blob([JSON.stringify(all)], { type: "application/json" }), { upsert: true });
    const tpath = `pilot-au5/maps/${b.provider_id}-titles.json`;
    const tprev = b.append ? await sb.storage.from("evidence").download(tpath).then(async (x) => x.data ? JSON.parse(await x.data.text()) : {}).catch(() => ({})) : {};
    for (const x of (d?.links ?? [])) { if (x && typeof x === "object" && x.url && x.title && re.test(x.url)) tprev[String(x.url).split("#")[0].split("?")[0]] = String(x.title); }
    await sb.storage.from("evidence").upload(tpath, new Blob([JSON.stringify(tprev)], { type: "application/json" }), { upsert: true });
    return j({ http: r.status, success: d?.success, error: d?.error ?? null, total: links.length, kept: kept.length, stored: all.length, sample: kept.slice(0, 8) });
  }

  if (b.mode === "bound") {
    const rows: any[] = await sql`select distinct on (c.id) c.id course_id, p.url, c.course_code code, c.display_title title from catalogue.courses c join pipeline.coverage_course_pages p on p.course_id = c.id and p.status = 'bound' where c.provider_id = ${b.provider_id} and c.lifecycle_status = 'active' and p.url ~ ${b.url_re ?? '.'} order by c.id, p.bound_at desc nulls last`;
    const matches = rows.map((r) => ({ ...r, how: "bound_page" }));
    await sb.storage.from("evidence").upload(`pilot-au5/match/${b.provider_id}.json`, new Blob([JSON.stringify({ matches, unmatched: [] })], { type: "application/json" }), { upsert: true });
    return j({ provider_id: b.provider_id, matches: matches.length, sample: matches.slice(0, 3) });
  }
  if (b.mode === "match") {
    const path = `pilot-au5/maps/${b.provider_id}.json`;
    const urls: string[] = await sb.storage.from("evidence").download(path).then(async (x) => JSON.parse(await x.data!.text()));
    const courses: any[] = await sql`select id, display_title, canonical_title, course_code, course_url from catalogue.courses where provider_id = ${b.provider_id} and lifecycle_status = 'active'`;
    const bySeg = new Map<string, string[]>();
    for (const u of urls) { const s = lastSeg(u); if (!s) continue; bySeg.set(s, [...(bySeg.get(s) ?? []), u]); }
    const titles: Record<string, string> = await sb.storage.from("evidence").download(`pilot-au5/maps/${b.provider_id}-titles.json`).then(async (x) => x.data ? JSON.parse(await x.data.text()) : {}).catch(() => ({}));
    const byTitle = new Map<string, string[]>();
    for (const [u, t] of Object.entries(titles)) { const k = slug(t.split(/\s[|–—-]\s/)[0]); if (k) byTitle.set(k, [...(byTitle.get(k) ?? []), u]); }
    const prefer = (us: string[]) => us.sort((a, b2) => (/online|swinburne-online/.test(a) ? 1 : 0) - (/online|swinburne-online/.test(b2) ? 1 : 0) || a.length - b2.length)[0];
    const strip = (s: string) => s.replace(/-(international|online|swinburne-online|sydney|campus)$/g, "");
    const matches: any[] = []; const unmatched: any[] = [];
    for (const c of courses) {
      const keys = [...new Set([c.display_title, c.canonical_title].filter(Boolean).map((t: string) => slug(t)))];
      let hit: string | undefined; let how = "";
      for (const k of keys) { if (bySeg.has(k)) { hit = prefer(bySeg.get(k)!); how = "slug"; break; } }
      if (!hit) for (const k of keys) { for (const [s, us] of bySeg) { if (strip(s) === k) { hit = prefer(us); how = "slug_variant"; break; } } if (hit) break; }
      if (!hit) for (const k of keys) { if (byTitle.has(k)) { hit = prefer(byTitle.get(k)!); how = "title"; break; } }
      if (!hit && c.course_url && urls.includes(c.course_url.split("?")[0])) { hit = c.course_url.split("?")[0]; how = "existing_url"; }
      if (hit && prov.mapRewrite) hit = prov.mapRewrite.replace("{seg}", lastSeg(hit)).replace("{url}", hit);
      if (hit && b.provider_id === "de2201a1-69ee-40ff-b6aa-0e54e535e6c0") hit = `https://adelaide.edu.au/study/degrees/2027/${lastSeg(hit)}/int/`;
      if (hit) matches.push({ course_id: c.id, code: c.course_code, title: c.display_title, url: hit, how });
      else unmatched.push({ course_id: c.id, code: c.course_code, title: c.display_title, existing: c.course_url });
    }
    // detect many courses -> same url (combined offerings / duplicates)
    const cnt = new Map<string, number>(); for (const m of matches) cnt.set(m.url, (cnt.get(m.url) ?? 0) + 1);
    for (const m of matches) m.shared = cnt.get(m.url)! > 1;
    await sb.storage.from("evidence").upload(`pilot-au5/match/${b.provider_id}.json`, new Blob([JSON.stringify({ matches, unmatched })], { type: "application/json" }), { upsert: true });
    return j({ courses: courses.length, matched: matches.length, by_how: matches.reduce((a: any, m) => (a[m.how] = (a[m.how] ?? 0) + 1, a), {}), shared_urls: matches.filter((m) => m.shared).length, unmatched: unmatched.length, unmatched_sample: unmatched.slice(0, 15).map((u) => u.title), match_sample: matches.slice(0, 5) });
  }

  if (b.mode === "construct") {
    const m: any = await sb.storage.from("evidence").download(`pilot-au5/match/${b.provider_id}.json`).then(async (x) => JSON.parse(await x.data!.text()));
    const variants = (t: string) => [...new Set([slug(t), slug(t.replace(/\s*\/\s*/g, " and ")), slug(t.replace(/,\s*/g, " ")), slug(t.replace(/\s*\/\s*/g, " ").replace(/,\s*/g, " "))])].filter(Boolean);
    const lvl = (t: string) => /^(bachelor|associate|diploma of (business|design|it|information|engineering|science|arts|health|media)|undergraduate)/i.test(t) ? "ug" : (/^(master|graduate|doctor|executive)/i.test(t) ? "pg" : "vet");
    const base: Record<string, (sl: string, t: string) => string | null> = {
      "68022bdf-43e8-44b3-ac14-e9eed9f71e83": (sl, t) => `https://www.sydney.edu.au/courses/courses/${lvl(t) === "pg" ? "pc" : "uc"}/${sl}.html`,
      "de2201a1-69ee-40ff-b6aa-0e54e535e6c0": (sl) => `https://adelaide.edu.au/study/degrees/2027/${sl}/int/`,
      "188103a5-1aba-4f99-bd3e-0416659086d3": (sl) => `https://www.mq.edu.au/study/find-a-course/courses/${sl}`,
      "9d22a19e-c3f7-4012-b738-17bc0b481e7f": (sl) => `https://www.uts.edu.au/courses/${sl}`,
      "349da14b-66b1-4c57-9dfd-6f9c36412432": (sl, t) => lvl(t) === "vet" ? null : `https://www.swinburne.edu.au/course/${lvl(t) === "pg" ? "postgraduate" : "undergraduate"}/${sl}`,
    };
    const fn = base[b.provider_id] ?? (prov.construct ? ((sl: string, t: string) => prov.construct![lvl(t) === "pg" ? 1 : 0]?.replace("{slug}", sl) ?? null) : undefined);
    if (!fn) return j({ error: "no construct pattern" }, 400);
    const src: any[] = b.provider_id === "188103a5-1aba-4f99-bd3e-0416659086d3" ? [...m.unmatched, ...m.matches.map((x: any) => ({ ...x, title: x.title }))] : m.unmatched;
    const out: any[] = [];
    for (const u of src) {
      if (/study abroad|exchange|non-award|cross-institutional|foundation studies|exit only/i.test(u.title)) continue;
      const urls = variants(u.title).map((v) => fn(v, u.title)).filter(Boolean) as string[];
      if (!urls.length) continue;
      out.push({ course_id: u.course_id, code: u.code, title: u.title, url: urls[0], alts: urls.slice(1, 3), how: "constructed" });
    }
    const cnt = new Map<string, number>(); for (const x of out) cnt.set(x.url, (cnt.get(x.url) ?? 0) + 1);
    for (const x of out) x.shared = cnt.get(x.url)! > 1;
    await sb.storage.from("evidence").upload(`pilot-au5/match2/${b.provider_id}.json`, new Blob([JSON.stringify({ matches: out })], { type: "application/json" }), { upsert: true });
    return j({ constructed: out.length, sample: out.slice(0, 4) });
  }

  if (b.mode === "reparse") {
    const rows: any[] = await sql`select id, entity_id, storage_path from pipeline.evidence_artifacts e where metadata->>'pilot' = ${TAG} and storage_path like '%.html' and metadata->>'source_kind' is null and (metadata->'extra') is null and entity_id in (select id from catalogue.courses where provider_id = ${b.provider_id}) order by created_at limit ${b.limit ?? 300}`;
    const grab = (md: string) => {
      const t = md.replace(/\*\*/g, "").replace(/\s+/g, " ");
      const out: any = {};
      const ie = t.match(/IELTS[^.]{0,120}?\b(\d\.\d)\s*overall/i) ?? t.match(/IELTS[^.]{0,160}?(?:overall|score of|band score of)[^0-9]{0,25}(\d(?:\.\d)?)/i) ?? t.match(/IELTS(?: \(?Academic\)?)?\s*:?\s*(\d\.\d)/i);
      if (ie && Number(ie[1]) >= 4.5 && Number(ie[1]) <= 9) {
        out.ielts_overall = Number(ie[1]);
        const after = t.slice((ie.index ?? 0) + ie[0].length, (ie.index ?? 0) + ie[0].length + 200);
        const bd = after.match(/(?:no|each|all|every|minimum of|min\.?)[^.0-9]{0,40}?(\d\.\d)|(\d\.\d)\s*(?:in|for) (?:each|all|every|any)/i);
        const v = bd ? Number(bd[1] ?? bd[2]) : null;
        if (v && v <= out.ielts_overall) out.ielts_min_band = v;
        out.ielts_quote = t.slice(ie.index ?? 0, (ie.index ?? 0) + 220);
      }
      const dm = t.match(/(?:Delivery|Study mode|Mode of study|Attendance|Study options|Location and mode)[^.]{0,80}?\b(On campus|On-campus|Online|Blended|Multi-modal|Face to face|In person)\b/i);
      if (dm) out.delivery = dm[1];
      const dl = t.match(/(?:Applications? (?:close|closing)|Closing date|Apply by)[^.]{0,60}?(\d{1,2} (?:January|February|March|April|May|June|July|August|September|October|November|December) 20\d\d)/i);
      if (dl) { out.deadline = dl[1]; out.deadline_quote = t.slice(Math.max(0, (dl.index ?? 0) - 20), (dl.index ?? 0) + dl[0].length + 40); }
      return out;
    };
    let done = 0;
    for (let i = 0; i < rows.length; i += 4) {
      await Promise.all(rows.slice(i, i + 4).map(async (r) => {
        const html = await sb.storage.from("evidence").download(r.storage_path).then(async (x) => x.data ? await x.data.text() : "").catch(() => "");
        let txt = "";
        if (html) txt = html.replace(/<(script|style|noscript|svg)[\s\S]*?<\/\1>/gi, " ").replace(/<[^>]+>/g, " ").replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&#39;|&rsquo;/g, "'");
        const ex = txt ? grab(txt) : { missing: true };
        await sql`update pipeline.evidence_artifacts set metadata = metadata || ${sql.json({ extra: ex })} where id = ${r.id}`;
        done++;
      }));
    }
    return j({ provider_id: b.provider_id, reparsed: done, more: rows.length === (b.limit ?? 300) });
  }

  if (b.mode === "schedule") {
    const r = await fetch("https://api.firecrawl.dev/v2/scrape", { method: "POST", headers: { authorization: `Bearer ${fcKey}`, "content-type": "application/json" }, body: JSON.stringify({ url: b.url, formats: ["markdown"], maxAge: 0, timeout: 120000 }), signal: AbortSignal.timeout(140000) });
    const d: any = await r.json().catch(() => null);
    const md: string = d?.data?.markdown ?? "";
    if (!md) return j({ error: d?.error ?? `http ${r.status}` }, 502);
    const hash = await sha(md);
    const path = `pilot-au5/schedules/${b.provider_id}/${hash}.md`;
    await sb.storage.from("evidence").upload(path, new Blob([md], { type: "text/plain" }), { upsert: true });
    const rows = new Map<string, { amount: number; star: boolean; line: string }>();
    for (const line of md.split(/\n/)) {
      for (const m of line.matchAll(/\b(\d{6}[A-Z])\b/g)) {
        const rest = line.slice((m.index ?? 0) + 7);
        const a = rest.match(/(?:A?\$|AUD\s?\$?)\s?([\d,]{4,}(?:\.\d\d)?)(\s*\*)?/);
        if (a && !rows.has(m[1])) rows.set(m[1], { amount: Number(a[1].replace(/,/g, "")), star: !!a[2], line: line.replace(/\s+/g, " ").slice(0, 400) });
      }
    }
    const codes = [...rows.keys()];
    const courses: any[] = codes.length ? await sql`select id, course_code, display_title from catalogue.courses where provider_id = ${b.provider_id} and upper(course_code) = any(${codes})` : [];
    let ins = 0, skipped = 0;
    for (const c of courses) {
      const row = rows.get(c.course_code.toUpperCase())!;
      const done = await sql`select id from pipeline.evidence_artifacts where entity_id = ${c.id} and metadata->>'pilot' = ${TAG} and metadata->>'source_kind' = 'fee_schedule' limit 1`;
      if (done.length && !b.force) { skipped++; continue; }
      const meta = { pilot: TAG, source_kind: "fee_schedule", schedule_url: b.url, url: b.url, status: 200, course_id: c.id, course_code: c.course_code, course_title: c.display_title, page_title: c.display_title, page_cricos: [c.course_code.toUpperCase()], md_path: path, parsed: { showing: "international (fee schedule)", intlView: true, fee: { amount: row.amount, basis: b.basis ?? "annual", year: b.year ?? null, quote: row.line, star: row.star }, intakes: [] } };
      await sql`insert into pipeline.evidence_artifacts (entity_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata) values (${c.id}, 'source_snapshot', ${b.url}, ${path}, ${hash}, 'text/markdown', now(), ${sql.json(meta)})`;
      ins++;
    }
    return j({ md_len: md.length, head: md.slice(0, 1200), rows_found: rows.size, matched_courses: courses.length, inserted: ins, skipped, starred: [...rows.values()].filter((x) => x.star).length, sample: [...rows.entries()].slice(0, 4) });
  }

  if (b.mode === "capture") {
    const m: any = await sb.storage.from("evidence").download(`pilot-au5/${b.file ?? "match"}/${b.provider_id}.json`).then(async (x) => JSON.parse(await x.data!.text()));
    const slice = (m.matches as any[]).slice(b.offset ?? 0, (b.offset ?? 0) + (b.limit ?? 20));
    const recipe = b.recipe ?? prov.recipe;
    const run = async (it: any) => {
      try {
        const done = await sql`select id from pipeline.evidence_artifacts where entity_id = ${it.course_id} and metadata->>'pilot' = ${TAG} limit 1`;
        if (done.length && !b.force) return { course_id: it.course_id, skipped: "already" };
        let s = await scrape(fcKey, it.url, recipe, prov);
        for (const alt of (it.alts ?? [])) { if (s.ok && s.html && (s.meta?.statusCode ?? 200) < 400) break; it.url = alt; s = await scrape(fcKey, alt, recipe, prov); }
        if (!s.ok || !s.html) return { course_id: it.course_id, error: s.error ?? `http ${s.http}`, status: s.meta?.statusCode };
        if ((s.meta?.statusCode ?? 200) >= 400) return { course_id: it.course_id, error: `page ${s.meta?.statusCode}`, status: s.meta?.statusCode };
        const hash = await sha(s.html);
        const path = `pilot-au5/${b.provider_id}/${it.course_id}/${hash}.html`;
        const up = await sb.storage.from("evidence").upload(path, new Blob([s.html], { type: "text/html" }), { upsert: true });
        const mdPath = `pilot-au5/${b.provider_id}/${it.course_id}/${hash}.md`;
        await sb.storage.from("evidence").upload(mdPath, new Blob([s.md], { type: "text/plain" }), { upsert: true });
        const f = pageFacts(s.html, s.md, recipe);
        const pv = parseView(recipe, s.js, s.md, s.meta?.url ?? it.url);
        const meta = { pilot: TAG, parsed: pv, course_id: it.course_id, course_code: it.code, course_title: it.title, url: it.url, final_url: s.meta?.url, status: s.meta?.statusCode, match: it.how, shared_url: it.shared, recipe, recipe_js: s.js, md_path: mdPath, credits: s.meta?.creditsUsed, page_title: f.title, page_cricos: f.cricos, intl_word: f.intlWord, fee_snippets: f.snippetsFee, date_snippets: f.snippetsAll.dates, years: f.snippetsAll.years };
        let evId: string | null = null, evErr: string | null = null;
        try { const rows = await sql`insert into pipeline.evidence_artifacts (entity_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata) values (${it.course_id}, 'source_snapshot', ${it.url}, ${path}, ${hash}, 'text/html', now(), ${sql.json(meta)}) returning id`; evId = rows[0].id; } catch (e) { evErr = String(e).slice(0, 200); }
        return { course_id: it.course_id, evidence_id: evId, error: evErr ?? (up.error?.message ?? null), status: s.meta?.statusCode };
      } catch (e) { return { course_id: it.course_id, error: String(e).slice(0, 200) }; }
    };
    const res: any[] = []; const conc = b.concurrency ?? 6;
    for (let i = 0; i < slice.length; i += conc) res.push(...await Promise.all(slice.slice(i, i + conc).map(run)));
    return j({ offset: b.offset ?? 0, n: slice.length, ok: res.filter((r) => r.evidence_id).length, skipped: res.filter((r) => r.skipped).length, errors: res.filter((r) => r.error).slice(0, 10) });
  }
  return j({ error: "unknown mode" }, 400);
});
