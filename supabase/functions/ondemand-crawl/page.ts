// CF-247 s1614 (S2-Build, 4 Dec 2026): checks of a one-page capture (action "page" of ondemand-crawl). No imports, so the contract spec runs them.

// s1614: the same address: host (case-insensitive), path and query string exactly; a trailing slash on the path is the same page
export function sameAddress(a: string, b: string) {
  try {
    const x = new URL(a), y = new URL(b);
    const p = (u: URL) => u.pathname.replace(/\/+$/, "") || "/";
    return x.protocol === y.protocol && x.hostname.toLowerCase() === y.hostname.toLowerCase() && p(x) === p(y) && x.search === y.search;
  } catch { return false }
}
// s1614 (D41): the language the page declares on <html lang>; a page that declares none is taken as English
export function pageIsEnglish(html: string) {
  const m = String(html || "").match(/<html\b[^>]*\blang\s*=\s*["']?([A-Za-z]{2,3})/i);
  return !m || m[1].toLowerCase() === "en";
}
// s1647 (COORD-20261205-165 (3)): which challenge marker a page carries, or null. A bare /captcha/ match refused ordinary pages that carry a
// reCAPTCHA form (JCU, 5 Dec: Firecrawl read every page with HTTP 200, all refused as not readable). A challenge page's own title always counts;
// a platform marker or the word captcha counts only on a page with almost no visible text. A challenge is never bypassed: it is refused, with its marker.
const CHALLENGE_TITLE = /<title[^>]*>\s*(just a moment|pardon our interruption|attention required|access denied|security check|are you a robot|verify you are (?:a )?human)[^<]*<\/title>/i;
const CHALLENGE_MARK = /cf-chl-|cf_chl_opt|cf-challenge|challenge-platform|_incapsula_resource|px-captcha|perimeterx|hcaptcha|recaptcha|captcha/i;
const CHALLENGE_TEXT_MIN = 1500;  // fixed: a challenge page carries almost no text (characters of visible text), a technical value
export function visibleText(html: string) {
  return String(html || "").replace(/<script[\s\S]*?<\/script>|<style[\s\S]*?<\/style>|<noscript[\s\S]*?<\/noscript>|<[^>]+>/gi, " ").replace(/&nbsp;|&#160;/g, " ").replace(/\s+/g, " ").trim();
}
export function challengeMarker(html: string): string | null {
  const h = String(html || "");
  const t = h.match(CHALLENGE_TITLE);
  if (t) return "title:" + t[1].toLowerCase();
  const m = h.match(CHALLENGE_MARK);
  if (m && visibleText(h).length < CHALLENGE_TEXT_MIN) return "marker:" + m[0].toLowerCase();
  return null;
}
// v7.2 close item 4 (Platform Admin approval 10 Dec 2026 07:52 AEDT): a direct read accepts the university's own page served as HTML, JSON (a course data
// address) or plain text; the body is kept as text, as read ($0, no Firecrawl). Any other type (a PDF, an image) is not a page read.
export function readableType(contentType: string | null | undefined) {
  return /html|application\/(?:[a-z0-9.+-]*\+)?json|text\/plain/i.test(String(contentType || "text/html"));
}
// v7.2 close item 8: the Firecrawl steps a mapping page_view declares (checked again here; the database checked them first,
// security.page_view_actions_check_v1): click a selector, wait milliseconds or for a selector, scroll. Nothing is typed, pressed or submitted, so no
// sign-in is used and no challenge is passed. Returns the steps to send, or null when there are none or any step may not be sent.
const SELECTOR = /^[A-Za-z0-9_#.:='"()[\]>+~*^$|, -]{1,200}$/;
// CF-247 s2273 (COORD-S1 release 441 section 2 (b)): a step may choose one option of one list box (type choose: selector and value, from configuration), as a
// visitor does. Firecrawl has no such step, so the engine sends its own fixed script; configuration supplies only the two texts, sent as quoted strings, and
// can never supply script. It sets that list box and tells the page; a form the page would send in answer is stopped and refuses the capture. The script
// reports back, and a capture whose choices did not all report is not stored (choicesMade): the page's first view is never kept as the chosen one.
export const CHOICE_VALUE = /^[^\u0000-\u001f\u007f<>]{1,120}$/;
export function choiceScript(selector: string, value: string, n: number): string {
  return `(() => { const q = ${JSON.stringify(selector)}, v = ${JSON.stringify(value)};
const l = document.querySelectorAll(q); if (l.length !== 1 || l[0].tagName !== "SELECT" || l[0].disabled) return "CHOICE_NO_LIST:${n}";
const s = l[0], o = Array.from(s.options).filter((x) => x.value === v && !x.disabled); if (o.length !== 1) return "CHOICE_NO_OPTION:${n}";
let sent = false; const f = s.form;
if (f) { f.addEventListener("submit", (e) => { sent = true; e.preventDefault(); e.stopImmediatePropagation(); }, true); f.submit = () => { sent = true; }; f.requestSubmit = () => { sent = true; }; }
s.value = v; s.dispatchEvent(new Event("input", { bubbles: true })); s.dispatchEvent(new Event("change", { bubbles: true }));
return sent ? "CHOICE_SUBMITS:${n}" : s.value === v ? "CHOICE_MADE:${n}" : "CHOICE_NOT_KEPT:${n}"; })()`;
}
/** "" when every choice sent reported that it was made; otherwise why not. answers: Firecrawl's data.actions.javascriptReturns, in the order sent. */
export function choicesMade(actions: Record<string, unknown>[] | null, answers: unknown): string {
  const sent = (actions || []).filter((a) => a.type === "executeJavascript").length;
  if (!sent) return "";
  const got = (Array.isArray(answers) ? answers : []).map((x) => (JSON.stringify(x) || "").match(/CHOICE_[A-Z_]+:\d+/)?.[0] ?? "");
  for (let n = 0; n < sent; n++) if (got[n] !== `CHOICE_MADE:${n}`) return got[n] && got[n].endsWith(`:${n}`) ? got[n] : `CHOICE_NOT_REPORTED:${n}`;
  return "";
}
export function pageActions(x: unknown, maxSteps = 20, maxWaitMs = 60000): Record<string, unknown>[] | null {  // fixed: Firecrawl's own bounds; the database applies the settings
  if (!Array.isArray(x) || x.length === 0 || x.length > maxSteps) return null;
  const out: Record<string, unknown>[] = [];
  let choices = 0;
  for (const [i, a] of (x as any[]).entries()) {
    if (!a || typeof a !== "object" || Array.isArray(a)) return null;
    const keys = Object.keys(a);
    if (a.type === "click" && keys.every((k) => ["type", "selector", "all"].includes(k)) && SELECTOR.test(String(a.selector ?? "")) && (a.all === undefined || typeof a.all === "boolean")) {
      out.push({ type: "click", selector: String(a.selector), ...(a.all === true ? { all: true } : {}) });
    } else if (a.type === "wait" && keys.every((k) => ["type", "milliseconds", "selector"].includes(k)) && (("milliseconds" in a) !== ("selector" in a))) {
      if ("milliseconds" in a) { const ms = a.milliseconds; if (!Number.isInteger(ms) || ms < 1 || ms > maxWaitMs) return null; out.push({ type: "wait", milliseconds: ms }) }
      else if (SELECTOR.test(String(a.selector ?? ""))) out.push({ type: "wait", selector: String(a.selector) }); else return null;
    } else if (a.type === "scroll" && keys.every((k) => ["type", "direction"].includes(k)) && [undefined, "up", "down"].includes(a.direction)) {
      out.push({ type: "scroll", direction: a.direction ?? "down" });
    } else if (a.type === "choose" && keys.every((k) => ["type", "selector", "value"].includes(k)) && SELECTOR.test(String(a.selector ?? "")) && typeof a.value === "string" && CHOICE_VALUE.test(a.value)
               && (x as any[])[i + 1]?.type === "wait") {  // s2273: a wait follows, so the page has redrawn before it is read
      out.push({ type: "executeJavascript", script: choiceScript(String(a.selector), a.value, choices++) });
    } else return null;
  }
  return out;
}
// CF-247 s2170 (COORD-S1 release 160 P0): a read that ends on another host is checked against that host's robots.txt for the final address before
// anything is stored. A path it disallows, or a challenge in its place, refuses the capture (ROBOTS_DISALLOWED or ROBOTS_CHALLENGE); one the platform
// cannot read stops nothing (as the requested host's check, s1819). A redirect on the same host is not read again. readRobots answers the text of
// <origin>/robots.txt ("" when unreadable); allows is robotsAllows (coverage-sweep/extract.ts), passed in so this file keeps no imports.
export async function landingHostRefusal(requested: string, final: string, readRobots: (origin: string) => Promise<string>,
  allows: (robots: string, path: string) => boolean): Promise<"" | "ROBOTS_DISALLOWED" | "ROBOTS_CHALLENGE"> {
  let a: URL, b: URL;
  try { a = new URL(requested); b = new URL(final) } catch { return "" }
  if (a.hostname.toLowerCase() === b.hostname.toLowerCase()) return "";
  const robots = await readRobots(b.origin).catch(() => "");
  if (robots && challengeMarker(robots)) return "ROBOTS_CHALLENGE";
  if (!allows(robots, b.pathname + b.search)) return "ROBOTS_DISALLOWED";
  return "";
}
