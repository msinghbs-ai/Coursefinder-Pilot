// s1673 (S2-Build, 6 Dec 2026; AER-049, COORD-20261206-204): the script addresses of a stored page, read from storage with no fetch (D58).
// Returns each <script src> value and each URL-like string inside inline scripts (absolute https addresses, and same-site paths that name an
// api, json, graphql, ajax, service, data, feed or endpoint segment), in page order, without duplicates. Nothing on the page is run or followed.
export const SCRIPTS_MAX = 500;  // fixed: the most addresses one page returns (a safety bound on the answer)

export function pageScripts(html: string): { scripts: string[]; inline_urls: string[]; inline_scripts: number } {
  const scripts: string[] = []; const urls: string[] = []; let inline = 0;
  const seenS = new Set<string>(); const seenU = new Set<string>();
  for (const m of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script\s*>/gi)) {
    const attrs = m[1] || ""; const body = m[2] || "";
    const src = /\bsrc\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i.exec(attrs);
    const s = src ? (src[1] ?? src[2] ?? src[3] ?? "").trim() : "";
    if (s) { if (!seenS.has(s) && scripts.length < SCRIPTS_MAX) { seenS.add(s); scripts.push(s) } continue }
    if (!body.trim()) continue
    inline++;
    for (const u of body.matchAll(/https?:\/\/[^\s"'`<>\\)]+|(?<![A-Za-z0-9])\/[A-Za-z0-9_\-./]*\b(?:api|json|graphql|ajax|service|services|data|feed|endpoint)s?\b[A-Za-z0-9_\-./?=&%]*/gi)) {
      const v = u[0].replace(/[.,;]+$/, "");
      if (v.length < 4 || seenU.has(v) || urls.length >= SCRIPTS_MAX) continue
      seenU.add(v); urls.push(v);
    }
  }
  return { scripts, inline_urls: urls, inline_scripts: inline };
}
