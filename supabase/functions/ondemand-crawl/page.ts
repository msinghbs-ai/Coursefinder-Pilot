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
