// CF-247 s1501 (S1-Build, Platform Admin 1 Dec 2026 12:06 AEDT, option b): native module native-l3-course-page. Pure helpers, no fetch, no model.
// A course page that does not print its entry requirements links to the page that does; the reader takes that one link (on the course page's own
// registrable host, its words or address naming entry or admission requirements) and reads it once directly ($0, robots.txt respected).
export const NATIVE_COURSE_VERSION = "native-l3-course-v1";

const ENTRY_LINK = /\b(entry|admission|academic)[\s_-]*(requirements?|information|criteria)\b|\bhow to (apply|enrol)\b/i;
const ENTRY_PATH = /(entry|admission)[-_]?(requirements?|information|criteria)/i;

// the registrable host as the platform compares it elsewhere: the last two labels, three for a second-level public suffix (edu.au, com.au and the like)
export function siteOf(u: string): string {
  try {
    const h = new URL(u).hostname.toLowerCase().replace(/^www\./, "");
    const p = h.split(".");
    return (p.length >= 3 && /^(edu|com|org|net|gov|ac|co)$/.test(p[p.length - 2]) ? p.slice(-3) : p.slice(-2)).join(".");
  } catch { return "" }
}

// the first link whose text or address names entry or admission requirements, on the course page's own site, never the page itself or an anchor on it
export function entryLinkOf(html: string, pageUrl: string): string | null {
  const site = siteOf(pageUrl), seen = new Set<string>(), found: { url: string; score: number; at: number }[] = [];
  const re = /<a\b[^>]*\bhref\s*=\s*["']([^"'#][^"']*)["'][^>]*>([\s\S]*?)<\/a>/gi;
  let m: RegExpExecArray | null;
  while ((m = re.exec(String(html || "")))) {
    let url: string;
    try { url = new URL(m[1], pageUrl).toString() } catch { continue }
    if (!/^https:\/\//.test(url) || siteOf(url) !== site) continue;
    const bare = url.replace(/#.*$/, "");
    if (bare.replace(/\/$/, "") === pageUrl.replace(/#.*$/, "").replace(/\/$/, "") || seen.has(bare)) continue;
    // the link's words with the words just before it ("To view our Entry Requirements, click here"); an address naming entry requirements ranks first
    const before = String(html).slice(Math.max(0, m.index - 300), m.index).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").slice(-80);
    const text = (before + " " + m[2].replace(/<[^>]+>/g, " ")).replace(/\s+/g, " ").trim(), path = new URL(bare).pathname;
    const score = (/entry[-_]?requirements?/i.test(path) ? 3 : ENTRY_PATH.test(path) ? 2 : 0) + (ENTRY_LINK.test(text) ? 1 : 0);
    if (score === 0) continue;
    seen.add(bare); found.push({ url: bare, score, at: m.index });
  }
  found.sort((a, b) => b.score - a.score || a.at - b.at);
  return found.length ? found[0].url : null;
}

// the course page's own line that prints the course code (the identity proof the record step needs), cut to at most 200 characters around the code
export function codeLineOf(text: string, code: string): string | null {
  const k = String(code || "").trim().toUpperCase();
  if (k.length < 4) return null;
  for (const raw of String(text || "").split(/\n+/)) {
    const line = raw.replace(/\s+/g, " ").trim(), at = line.toUpperCase().indexOf(k);
    if (at < 0 || line.length < 8) continue;
    if (line.length <= 200) return line;
    const from = Math.max(0, at - 80);
    return line.slice(from, from + 200).replace(/^\S*\s/, "").replace(/\s\S*$/, "") || line.slice(at, at + k.length);
  }
  return null;
}
