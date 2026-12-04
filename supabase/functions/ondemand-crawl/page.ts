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
