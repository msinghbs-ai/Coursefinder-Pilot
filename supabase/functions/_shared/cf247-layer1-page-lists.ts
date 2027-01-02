// CF-247 s2401 Loader-PageLists (engine test 5, way A): lists that are no table, read by settings. Three forms:
//   html_list      repeated entries of a page: source.item says which elements they are, source.columns where each value stands in one
//   embedded_json  data inside a page: source.script (an element) or source.marker (the text before it), source.attribute when it stands in an attribute,
//                  and rows_path to the list; nested names are written with a dot (title.rendered)
//   sitemap        the addresses of a site map, source.contains keeps those with a text, source.columns cuts values out of the address
// A place is a tag, classes and attributes in one word (li, .card.open, a[href], div[data-kind=course]). No pattern and no code comes from a setting.
// Nothing is run, loaded or followed. A page without entries is an error, never an empty list. No institution, country or address stands here.
import { decodeEntities } from "./cf247-html-table.js";

export type Place = { at?: string; take?: string; after?: string; before?: string; part?: number };
// a page on which nothing was found: the end of a list read page by page, an error everywhere else
export class EmptyList extends Error {}
type Node = { tag: string; attrs: Record<string, string>; kids: (Node | string)[] };
export type PageList = { headers: string[]; rows: Record<string, unknown>[] };

const LIMITS = { nodes: 400000, depth: 400, chars: 2000 }; // fixed: input-safety bounds
const VOID = new Set("area base br col embed hr img input link meta source track wbr".split(" "));
const RAW = new Set("script style".split(" "));
const BREAKS = new Set("br p div li ul ol dt dd tr td th h1 h2 h3 h4 h5 h6 section article".split(" "));
// an element that the next one of its kind closes when the page leaves the end tag out, and the parent at which the search stops
const CLOSES: Record<string, string> = { li: "ul ol menu", dt: "dl", dd: "dl", tr: "table", td: "tr table", th: "tr table", option: "select", p: "" };
const clean = (s: string) => decodeEntities(s).replace(/\s+/g, " ").trim().slice(0, LIMITS.chars);

function attributes(text: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const m of text.matchAll(/([^\s=/"'<>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>]+)))?/g)) {
    const k = m[1].toLowerCase();
    if (!Object.prototype.hasOwnProperty.call(out, k)) out[k] = decodeEntities(m[2] ?? m[3] ?? m[4] ?? "");
  }
  return out;
}

export function pageTree(html: string): Node {
  const root: Node = { tag: "", attrs: {}, kids: [] }, open: Node[] = [root];
  const re = /<!\[CDATA\[([\s\S]*?)\]\]>|<!--[\s\S]*?(?:-->|$)|<![^>]*>|<(\/?)([A-Za-z][A-Za-z0-9-]*)((?:"[^"]*"|'[^']*'|[^"'>])*)>|[^<]+|</g;
  let m: RegExpExecArray | null, n = 0;
  while ((m = re.exec(html))) {
    const here = open[open.length - 1];
    if (m[1] !== undefined) { here.kids.push(m[1]); continue; }
    if (!m[3]) { if (!m[0].startsWith("<!")) here.kids.push(m[0]); continue; }
    const tag = m[3].toLowerCase();
    if (m[2]) { const i = open.map((x) => x.tag).lastIndexOf(tag); if (i > 0) open.length = i; continue; }
    if (++n > LIMITS.nodes) throw new Error("the page holds more elements than can be read");
    if (tag in CLOSES) {
      const stop = CLOSES[tag].split(" "), same = tag === "dt" || tag === "dd" ? ["dt", "dd"] : tag === "td" || tag === "th" ? ["td", "th"] : [tag];
      for (let i = open.length - 1; i > 0 && !(stop[0] && stop.includes(open[i].tag)); i--) { if (same.includes(open[i].tag)) { open.length = i; break; } if (tag === "p") break; }
    }
    const node: Node = { tag, attrs: attributes(m[4]), kids: [] };
    open[open.length - 1].kids.push(node);
    if (RAW.has(tag)) {
      let end = html.indexOf("</", re.lastIndex);
      while (end >= 0 && html.slice(end + 2, end + 2 + tag.length).toLowerCase() !== tag) end = html.indexOf("</", end + 2);
      if (end < 0) end = html.length;
      node.kids.push(html.slice(re.lastIndex, end)); re.lastIndex = end;
    } else if (!VOID.has(tag) && !m[4].trimEnd().endsWith("/") && open.length < LIMITS.depth) open.push(node);
  }
  return root;
}

export const PLACE_RE = /^(?=.)([a-z][a-z0-9-]*)?((?:\.[A-Za-z0-9_-]+)*)((?:\[[a-z][a-z0-9_:-]*(?:=[^\]"']{1,100})?\])*)$/;
function matcher(place: string): (n: Node) => boolean {
  const m = String(place ?? "").match(PLACE_RE);
  if (!m) throw new Error(`"${String(place).slice(0, 60)}" is not a place on a page`);
  const tag = m[1], classes = m[2].split(".").filter(Boolean), attrs = [...m[3].matchAll(/\[([^\]=]+)(?:=([^\]]*))?\]/g)];
  return (n) => (!tag || n.tag === tag) && classes.every((c) => (n.attrs.class || "").split(/\s+/).includes(c))
    && attrs.every(([, k, v]) => Object.prototype.hasOwnProperty.call(n.attrs, k) && (v === undefined || n.attrs[k] === v));
}
// the outermost elements that match, in page order; an entry inside an entry belongs to the outer one
function find(from: Node, test: (n: Node) => boolean, first = false): Node[] {
  const out: Node[] = [], walk = (n: Node): boolean => {
    for (const k of n.kids) { if (typeof k === "string") continue; if (test(k)) { out.push(k); if (first) return true; } else if (walk(k)) return true; }
    return false;
  };
  walk(from);
  return out;
}
function textOf(n: Node): string {
  let s = "";
  const walk = (x: Node) => { if (RAW.has(x.tag)) return; if (BREAKS.has(x.tag)) s += " "; for (const k of x.kids) typeof k === "string" ? s += k : walk(k); if (BREAKS.has(x.tag)) s += " "; };
  walk(n);
  return clean(s);
}

// after and before are plain texts; a value that does not hold the named text is not there. part is the n-th piece of an address (from the end when negative)
export function cut(value: string | null, p: Place): string | null {
  if (value === null) return null;
  let v = value;
  if (p.after !== undefined) { const i = v.indexOf(p.after); if (i < 0) return null; v = v.slice(i + p.after.length); }
  if (p.before !== undefined) { const i = v.indexOf(p.before); if (i < 0) return null; v = v.slice(0, i); }
  if (p.part !== undefined) {
    const bits = v.replace(/^[a-z]+:\/\/[^/]+/i, "").split(/[?#]/)[0].split("/").filter(Boolean);
    const raw = bits[p.part > 0 ? p.part - 1 : bits.length + p.part]; if (raw === undefined) return null;
    try { v = decodeURIComponent(raw); } catch { v = raw; }
  }
  return v.trim() || null;
}
function valueAt(entry: Node, p: Place): string | null {
  const n = p.at ? find(entry, matcher(p.at), true)[0] : entry;
  if (!n) return null;
  const take = p.take || "text";
  return cut(take === "text" ? textOf(n) : Object.prototype.hasOwnProperty.call(n.attrs, take.slice(1)) ? clean(n.attrs[take.slice(1)]) : null, p);
}
const placesOf = (source: Record<string, unknown>) => Object.entries((source.columns || {}) as Record<string, Place>);
// a column is a header only when at least one entry has it, so that a page that moved stops the run as layout drift
const withHeaders = (names: string[], rows: Record<string, unknown>[]): PageList => ({ headers: names.filter((h) => rows.some((r) => r[h] !== null && r[h] !== undefined && r[h] !== "")), rows });
const notEmpty = (r: Record<string, unknown>) => Object.values(r).some((v) => v !== null && v !== undefined && v !== "");

function htmlList(text: string, source: Record<string, unknown>, max: number): PageList {
  const places = placesOf(source), rows: Record<string, unknown>[] = [];
  for (const entry of find(pageTree(text), matcher(String(source.item ?? "")))) {
    if (rows.length >= max) break;
    const r = Object.fromEntries(places.map(([name, p]) => [name, valueAt(entry, p)]));
    if (notEmpty(r)) rows.push(r);
  }
  if (!rows.length) throw new EmptyList(`no entry "${String(source.item).slice(0, 60)}" with a value was found on the page`);
  return withHeaders(places.map(([n]) => n), rows);
}

// the first whole JSON value in a text, from its first bracket to the one that closes it
function firstJson(s: string): unknown {
  const start = s.search(/[[{]/); if (start < 0) throw new Error("no data was found at the named place");
  let depth = 0, quoted = false;
  for (let i = start; i < s.length; i++) {
    const c = s[i];
    if (quoted) { if (c === "\\") i++; else if (c === '"') quoted = false; continue; }
    if (c === '"') quoted = true; else if (c === "{" || c === "[") depth++; else if (c === "}" || c === "]") { if (--depth === 0) return JSON.parse(s.slice(start, i + 1)); }
  }
  throw new Error("the data on the page is cut off");
}
function flat(o: unknown, prefix = "", out: Record<string, unknown> = {}, depth = 0): Record<string, unknown> {
  if (o && typeof o === "object" && !Array.isArray(o)) for (const [k, v] of Object.entries(o)) {
    if (v && typeof v === "object" && !Array.isArray(v) && depth < 5) flat(v, `${prefix}${k}.`, out, depth + 1); // fixed: input-safety bound
    else if (v === null || typeof v !== "object") out[prefix + k] = typeof v === "string" ? clean(v) : v;
  }
  return out;
}
function embeddedJson(text: string, source: Record<string, unknown>, max: number): PageList {
  let s = text;
  if (source.script) {
    const n = find(pageTree(text), matcher(String(source.script)), true)[0];
    if (!n) throw new Error(`"${String(source.script).slice(0, 60)}" was not found on the page`);
    s = source.attribute ? n.attrs[String(source.attribute)] ?? "" : n.kids.filter((k) => typeof k === "string").join("");
  }
  if (source.marker) { const i = s.indexOf(String(source.marker)); if (i < 0) throw new Error("the named text before the data was not found on the page"); s = s.slice(i + String(source.marker).length); }
  let v = firstJson(s);
  for (const step of String(source.rows_path || "$").replace(/\[\*\]/g, "").split(".").slice(1)) v = v && typeof v === "object" ? (v as Record<string, unknown>)[step] : undefined;
  if (!Array.isArray(v)) throw new Error("the named path does not lead to a list");
  const rows = v.slice(0, max).map((x) => flat(x)).filter(notEmpty);
  if (!rows.length) throw new EmptyList("the data on the page holds no entry");
  return withHeaders([...new Set(rows.flatMap((r) => Object.keys(r)))], rows);
}

function sitemap(text: string, source: Record<string, unknown>, max: number): PageList {
  const places = placesOf(source), want = source.contains === undefined ? "" : String(source.contains), rows: Record<string, unknown>[] = [], seen = new Set<string>();
  const tree = pageTree(text);
  if (find(tree, matcher("sitemapindex"), true).length) throw new Error("this is a list of site maps; name the one that holds the courses");
  for (const u of find(tree, matcher("url"))) {
    if (rows.length >= max) break;
    const loc = find(u, matcher("loc"), true)[0], address = loc ? textOf(loc) : "";
    if (!address || !address.includes(want) || seen.has(address)) continue;
    seen.add(address);
    rows.push({ address, ...Object.fromEntries(places.map(([name, p]) => [name, cut(address, p)])) });
  }
  if (!rows.length) throw new EmptyList("the site map holds no address that fits");
  return withHeaders(["address", ...places.map(([n]) => n)], rows);
}

const READERS: Record<string, (t: string, s: Record<string, unknown>, max: number) => PageList> = { html_list: htmlList, embedded_json: embeddedJson, sitemap };
export const isPageList = (format: string) => Object.prototype.hasOwnProperty.call(READERS, format);
export const readPageList = (text: string, format: string, source: Record<string, unknown>, max = Infinity) => READERS[format](text, source, max);
