// CF-247 s2402 Loader-SourceSteps (engine test 5, way A): a list that one address does not give. By settings alone (source.steps):
//   request  the question a form or a search service is asked: POST with a fixed body; {page} in it stands for the page
//   pages    page after page: a query parameter (param) or {page} in the body, either counted (from, and to when the end is known) or named (values, such as
//            letters). Without to or values the list ends at the first page that brings nothing new
//   detail   the page of each entry: the column that holds its address, and how its values are read (format and source as for a list; its first entry counts).
//            Its values are columns named detail.<name>
// Every page stands on the host of the source, over https. robots.txt and its delay are followed, one page at a time. A refusal or a challenge stops the run.
// More pages than the setting allows stop it too: a list that was not read to its end is never taken for the whole. No host, institution or count stands here.
import type { Table } from "./cf247-layer1-read.ts";
import { EmptyList } from "./cf247-layer1-page-lists.ts";
import { robotsAllows, robotsRules } from "../ranking-layer1-etl/public-readers.ts";
import type { Spec } from "./cf247-layer1-spec.ts";

type Steps = {
  request?: { method?: string; body?: string; content_type?: string };
  pages?: { param?: string; from?: number; to?: number; values?: string[] };
  detail?: { address: string; format: string; source?: Record<string, unknown> };
};
export type Limits = { maxPages: number; pauseMs: number; dryPages: number; maxBytes: number };
export type Reply = { status: number; url: string; bytes: Uint8Array };
export type Ask = (url: string, init: { method: string; body?: string; type?: string; maxBytes: number }) => Promise<Reply>;
export type Walk = Table & { pages: number };
// the caller's own table reader (cf247-layer1-read.ts); ask and wait are replaced in tests
export type Tools = { readTable: (bytes: Uint8Array, format: string, source?: Record<string, unknown>, maxRows?: number) => Table; ask?: Ask; wait?: (ms: number) => Promise<unknown> };

const AGENT = "coursefinder-layer1-declarative/1.0";
const TYPES: Record<string, string> = { form: "application/x-www-form-urlencoded; charset=UTF-8", json: "application/json" };
const LIMIT_MS = 300000, TIMEOUT_MS = 30000, LONGEST_PAUSE_MS = 10000; // fixed: API time-outs and the longest delay a site may ask of one run

export const stepsOf = (spec: Spec | null | undefined): Steps | null => {
  const s = (spec?.source as Record<string, unknown> | undefined)?.steps;
  return s && typeof s === "object" && !Array.isArray(s) ? s as Steps : null;
};

export const askSite: Ask = async (url, init) => {
  const r = await fetch(url, { method: init.method, body: init.body, redirect: "follow", signal: AbortSignal.timeout(TIMEOUT_MS), headers: { "user-agent": AGENT, ...(init.type ? { "content-type": init.type } : {}) } });
  if (Number(r.headers.get("content-length") || 0) > init.maxBytes) throw new Error(`a page is over the limit of ${init.maxBytes} bytes`);
  return { status: r.status, url: r.url || url, bytes: new Uint8Array(await r.arrayBuffer()) };
};

const pageTokens = function* (p: Steps["pages"]): Generator<string | null> {
  if (!p) { yield null; return; }
  if (Array.isArray(p.values)) { for (const v of p.values) yield String(v); return; }
  for (let n = Number(p.from ?? 1); p.to === undefined || n <= Number(p.to); n++) yield String(n);
};

export async function collect(spec: Spec, start: string, limits: Limits, tools: Tools, opts: { trial?: boolean; maxRows?: number } = {}): Promise<Walk> {
  const { readTable, ask = askSite, wait = (ms: number) => new Promise((r) => setTimeout(r, ms)) } = tools;
  const steps = stepsOf(spec) as Steps, { steps: _omit, ...source } = (spec.source || {}) as Record<string, unknown>;
  const home = new URL(start), began = Date.now(), cap = opts.trial ? Math.min(limits.dryPages, limits.maxPages) : limits.maxPages;
  if (home.protocol !== "https:") throw new Error("a list read in steps needs an https address");
  let asked = 0, size = 0;
  const robots = await ask(`${home.origin}/robots.txt`, { method: "GET", maxBytes: limits.maxBytes }).catch(() => null);
  if (robots && (robots.status === 401 || robots.status === 403 || robots.status === 429)) throw new Error(`the site refuses its robots.txt (HTTP ${robots.status}); nothing was read`);
  const rules = robots && robots.status === 200 ? new TextDecoder("utf-8").decode(robots.bytes) : "";
  const pause = Math.max(limits.pauseMs, (robotsRules(rules).crawlDelaySeconds || 0) * 1000);
  if (pause > LONGEST_PAUSE_MS) throw new Error("the site asks for a longer pause between pages than one run can keep");

  const read = async (url: URL, method = "GET", body?: string, type?: string): Promise<Reply> => {
    if (url.protocol !== "https:" || url.host !== home.host) throw new Error("a page of the list stands on another host");
    if (!robotsAllows(rules, url.href)) throw new Error("the site's robots.txt does not allow a page of this list");
    if (asked > 0) await wait(pause);
    if (Date.now() - began > LIMIT_MS) throw new Error("the list takes longer than one run may take; nothing was loaded");
    asked++;
    const r = await ask(url.href, { method, body, type, maxBytes: limits.maxBytes });
    if (new URL(r.url).host !== home.host) throw new Error("a page of the list leads to another host");
    const head = new TextDecoder("utf-8").decode(r.bytes.slice(0, 20000)); // fixed: where a challenge page says so
    if (head.includes("challenges.cloudflare.com") || head.includes("cf-chl-")) throw new Error("the site answers with a challenge; it is not passed");
    size += r.bytes.length;
    if (size > limits.maxBytes) throw new Error(`the pages are over the limit of ${limits.maxBytes} bytes together`);
    return r;
  };

  const rows: Record<string, unknown>[] = [], headers: string[] = [], seen = new Set<string>(), want = opts.maxRows ?? Infinity;
  const add = (names: string[]) => { for (const h of names) if (!headers.includes(h)) headers.push(h); };
  const method = String(steps.request?.method || "GET").toUpperCase(), type = method === "POST" ? TYPES[steps.request?.content_type || "form"] : undefined;
  const open = Boolean(steps.pages) && steps.pages?.to === undefined && !Array.isArray(steps.pages?.values);
  let ended = false;
  for (const token of pageTokens(steps.pages)) {
    if (asked >= cap) break;
    const url = new URL(start);
    if (token !== null && steps.pages?.param) url.searchParams.set(steps.pages.param, token);
    const body = method === "POST" ? String(steps.request?.body ?? "").split("{page}").join(type === TYPES.form ? encodeURIComponent(token ?? "") : token ?? "") : undefined;
    const first = asked === 0, r = await read(url, method, body, type);
    if (r.status === 404 && open && !first) { ended = true; break; }
    if (r.status < 200 || r.status > 299) throw new Error(`HTTP ${r.status} from a page of the list`);
    let t: Table | null = null;
    try { t = readTable(r.bytes, spec.format, source); } catch (e) { if (!(e instanceof EmptyList) || (!steps.pages || (open && first))) throw e; }
    const fresh = (t?.rows || []).filter((x) => { const k = JSON.stringify(x); return seen.has(k) ? false : (seen.add(k), true); });
    if (!fresh.length && open) { if (first) throw new EmptyList("the first page of the list holds no entry"); ended = true; break; }
    if (t) add(t.headers);
    rows.push(...fresh);
    if (opts.trial && rows.length >= want) break;
  }
  if (!opts.trial) {
    const all = Array.isArray(steps.pages?.values) ? steps.pages!.values!.length : steps.pages?.to !== undefined ? Number(steps.pages.to) - Number(steps.pages.from ?? 1) + 1 : steps.pages ? null : 1;
    if (all === null ? !ended : asked < all) throw new Error(`the list has more pages than the limit of ${limits.maxPages}; nothing was loaded`);
    if (steps.detail && asked + rows.length > limits.maxPages) throw new Error(`the list and its ${rows.length} entries need more pages than the limit of ${limits.maxPages}; nothing was loaded`);
  }
  if (!rows.length) throw new EmptyList("the pages of the list hold no entry");
  let kept = Number.isFinite(want) ? rows.slice(0, want) : rows;
  if (steps.detail) {
    const d = steps.detail, done: Record<string, unknown>[] = []; let opened = 0;
    for (const row of kept) {
      const at = String(row[d.address] ?? "").trim();
      // a trial opens the first pages only and leaves the other entries out, so that a value of the page is not counted as missing
      if (at && opts.trial && opened >= limits.dryPages) break;
      done.push(row); if (!at) continue;
      opened++;
      const r = await read(new URL(at, start));
      if (r.status === 404 || r.status === 410) continue; // the entry stays, without the values of its page
      if (r.status < 200 || r.status > 299) throw new Error(`HTTP ${r.status} from the page of an entry`);
      let t: Table | null = null;
      try { t = readTable(r.bytes, d.format, d.source || {}, 1); } catch (e) { if (!(e instanceof EmptyList)) throw e; }
      if (!t?.rows.length) continue;
      add(t.headers.map((h) => `detail.${h}`));
      for (const h of t.headers) row[`detail.${h}`] = t.rows[0][h];
    }
    kept = done;
  }
  return { headers, rows: kept, arrays: kept.map((x) => headers.map((h) => String(x[h] ?? ""))), bytes: new TextEncoder().encode(JSON.stringify(kept)), pages: asked };
}
