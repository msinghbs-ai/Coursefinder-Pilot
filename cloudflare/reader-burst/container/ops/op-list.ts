// Untether-Core C1 operation 7: list (UNTETHER-01 phase 3; COORD-S1 UI-21 order 3, UI-22 §3; C1 spec §7 LI1 to LI3). One stored page's lists, read
// in the container, each with the heading it sits under, its items as printed, each item's level and parent, and spans into the stored page that
// re-slice to the same words.
//   - Markup lists (LI1): an HTML <ul> or <ol> and its <li> items (an omitted </li> closes at the next item or at the list's end), and a Markdown
//     list ("-", "*", "+", or "1." / "1)" markers, continuation lines kept with their item). Bulleted and numbered lists give the same items; only
//     `ordered` differs.
//   - Nesting (LI3): an item's own words are the words before its first nested list; the nested list's items follow it one level deeper, naming it as
//     their parent. Words printed after a nested list inside the same item are kept as that item's tail, with their own span.
//   - Inline lists (LI2): with english.band_list_connectors, a text is cut at every connector the rule names (the same alternation the database
//     functions build with security.reader_rule_regex_v1(…, 'alternation'), read with d74-proof.ts pgRegex, case ignored); a text that gives two parts
//     or more is an inline list of those parts. Every markup item's own words are cut this way (its `parts`); a paragraph is read as an inline list
//     only under a heading the rules select (input inline_scope "selected", the default) or, when asked, every paragraph (inline_scope "all_blocks").
//     Which part is which (a band, a test, a country) is the caller's job: the reader names none.
//   - A list's heading is the nearest heading printed before it (an HTML <h1> to <h6>, a paragraph printed wholly in bold, a Markdown "#" heading or a
//     line printed wholly in bold). A list is selected only by its heading, with all.section_heading_patterns (op 4's key, the same matching): the
//     words of an item never select a list.
// The printed words are op 4's reading (provider-document-structure.ts printed(): tags to spaces, &nbsp; and &amp;, spaces collapsed); Markdown is
// read as stored, spaces collapsed. No heading, word, connector or pattern of any university is written here.
import type { KeySpec, OpRequest, Span } from "./op-contract.ts";
import { masked, matchSections, printed } from "./op-accordion.ts";
import { pgRegex } from "./op-pg-regex.ts";
import { tagList, type Tag } from "./op-html.ts";

export const OP = "list";
export const OP_VERSION = 1;
export const FIELDS = ["english", "aer", "intakes", "fees", "all"];
export const INLINE_SCOPES = ["selected", "all_blocks"];
export const KEYS: KeySpec[] = [
  { key: "english.band_list_connectors", kind: "regex_list", required: false },  // what joins two parts of an inline list (live key)
  { key: "all.section_heading_patterns", kind: "pattern_list", required: false },  // headings that select a list (registered with op 4, accordion)
];
const PG_ONLY = /\[\[:|\\[mMyY]|^\(\?[a-z]+\)|^\*\*\*/;

type Cut = { text: string; at: [number, number][] };  // printed words, and for each character the stretch of the stored page it came from
/** Op 4's printed() of src[s, e), with where each character came from (a tag is a space; &nbsp; is a space; &amp; is "&"; spaces collapsed). */
// S3-Build QA 21 Dec 07:31 (LI1): every tag is read on the one quote-aware tag boundary (op-html.ts): a ">" inside an attribute value never ends a tag,
// and a list, item, anchor, heading or paragraph is a real tag, never tag-like text inside another tag's attribute value.
let tagCache: { src: string; tags: Tag[]; at: Map<number, Tag> } | null = null;
function tagsOf(src: string): { tags: Tag[]; at: Map<number, Tag> } {
  if (tagCache?.src !== src) { const tags = tagList(src); tagCache = { src, tags, at: new Map(tags.map((t) => [t.at, t])) }; }
  return tagCache;
}
function printedAt(src: string, s: number, e: number, html: boolean): Cut {
  const raw: { c: string; s: number; e: number }[] = [];
  const tagAt = html ? tagsOf(src).at : null;
  for (let i = s; i < e;) {
    if (tagAt && src[i] === "<") { const t = tagAt.get(i); if (t && t.end <= e) { raw.push({ c: " ", s: i, e: t.end }); i = t.end; continue } }
    if (html && src[i] === "&") {
      const m = src.slice(i, Math.min(e, i + 8)).match(/^&(?:nbsp|#160);/i) ?? src.slice(i, Math.min(e, i + 6)).match(/^&amp;/i);
      if (m) { raw.push({ c: /amp/i.test(m[0]) ? "&" : " ", s: i, e: i + m[0].length }); i += m[0].length; continue }
    }
    raw.push({ c: src[i], s: i, e: i + 1 }); i++;
  }
  let text = ""; const at: [number, number][] = [];
  for (const r of raw) {
    if (/\s/.test(r.c)) { if (text && !text.endsWith(" ")) { text += " "; at.push([r.s, r.e]) } else if (text) at[at.length - 1][1] = r.e; continue }
    text += r.c; at.push([r.s, r.e]);
  }
  if (text.endsWith(" ")) { text = text.slice(0, -1); at.pop() }
  return { text, at };
}
const mdPrinted = (t: string) => t.replace(/\s+/g, " ").trim();

type Item = { start: number; own: [number, number]; tail: [number, number] | null; level: number; parent: number | null; links: { href: string; text: string }[] };
type List = { kind: "markup" | "inline"; ordered: boolean; start: number; end: number; items: Item[]; unclosed: number; block?: [number, number] };
type Heading = { at: [number, number]; text: string };

/** HTML lists: every top-level <ul>/<ol>, its items in page order (nested lists flattened under it, one level deeper). */
function htmlLists(src: string): { lists: List[]; unclosed: number } {
  type Open = { tag: string; start: number; level: number; list: List; item: (Item & { inner: number; kids: [number, number][]; end?: number }) | null };
  const stack: Open[] = [], lists: List[] = [];
  let unclosed = 0;
  const closeItem = (o: Open, at: number) => { if (o.item) { o.item.end = at; o.item = null } };
  const all: (Item & { inner: number; kids: [number, number][]; end?: number })[] = [];
  const { tags } = tagsOf(src);
  for (const m of tags.filter((t) => t.name === "ul" || t.name === "ol" || t.name === "li")) {
    const close = m.close, tag = m.name, at = m.at, after = m.end;
    const top = stack[stack.length - 1];
    if (tag === "li") {
      if (!top) continue;  // an item outside any list is not a list
      if (close) { closeItem(top, at); continue }
      closeItem(top, at);
      const parentOpen = stack[stack.length - 2];
      const it = { start: at, own: [after, after] as [number, number], tail: null, level: top.level, inner: after, kids: [] as [number, number][],
        parent: parentOpen?.item ? top.list.items.indexOf(parentOpen.item) : null, links: [] };
      top.list.items.push(it); all.push(it); top.item = it;
      continue;
    }
    if (!close) {
      const parent = top?.item ?? null;
      const list: List = top && parent ? top.list : { kind: "markup", ordered: tag === "ol", start: at, end: at, items: [], unclosed: 0 };
      if (!(top && parent)) lists.push(list);
      stack.push({ tag, start: at, level: top && parent ? top.level + 1 : 1, list, item: null });
      if (parent) parent.kids.push([at, -1]);
      continue;
    }
    // a closing </ul> or </ol>: close the lists still open above the one it closes (their closing tags are missing)
    let k = stack.length - 1;
    while (k >= 0 && stack[k].tag !== tag) k--;
    if (k < 0) continue;
    while (stack.length > k) {
      const o = stack.pop()!;
      closeItem(o, at);
      if (stack.length > k) { unclosed++; o.list.unclosed++ }
      const outer = stack[stack.length - 1]?.item;
      if (outer) { const kid = outer.kids.find((x) => x[1] === -1); if (kid) kid[1] = m.end }
      if (stack.length === 0 || (o.level === 1)) o.list.end = after;
    }
  }
  while (stack.length) { const o = stack.pop()!; closeItem(o, src.length); unclosed++; o.list.unclosed++; o.list.end = src.length; const outer = stack[stack.length - 1]?.item; if (outer) { const kid = outer.kids.find((x) => x[1] === -1); if (kid) kid[1] = src.length } }
  for (const it of all) {
    const end = it.end ?? src.length, first = it.kids.length ? it.kids[0][0] : end, last = it.kids.length ? it.kids[it.kids.length - 1][1] : -1;
    it.own = [it.inner, Math.min(first, end)];
    if (last >= 0 && last < end && printed(src.slice(last, end))) it.tail = [last, end];
    // S3-Build QA 21 Dec 06:27: the link is the anchor's own href attribute, tokenised as HTML reads it (data-href or text inside another quoted
    // value is not one); an anchor with no href is no link, and its words stay in the item's printed text
    // QA 07:31: only a real anchor tag of the item's own stretch, to the first </a> after it; an anchor printed inside another tag's attribute value is
    // that value's text, never a link
    const own = tags.filter((t) => t.at >= it.own[0] && t.end <= it.own[1]);
    for (const [k, a] of own.entries()) {
      if (a.close || a.name !== "a") continue;
      const end = own.find((t, j) => j > k && t.close && t.name === "a");
      if (!end) continue;
      const href = a.attrs.get("href");
      if (href !== undefined) it.links.push({ href: href.replace(/&amp;/gi, "&"), text: printed(src.slice(a.end, end.at)) });
    }
  }
  // the items of each top-level list in page order (a nested item after its parent)
  for (const l of lists) {
    const order = l.items.map((x, i) => [x, i] as const).sort((a, b) => a[0].start - b[0].start);
    const re = new Map(order.map(([, i], n) => [i, n]));
    l.items = order.map(([x]) => ({ ...x, parent: x.parent === null ? null : re.get(x.parent)! }));
  }
  return { lists, unclosed };
}

/** HTML headings and paragraphs, with their stretches of the page. A paragraph inside a list item belongs to the item, not to the page's blocks. */
function htmlBlocks(src: string, lists: List[]): { headings: Heading[]; paragraphs: [number, number][] } {
  const inList = (at: number) => lists.some((l) => l.kind === "markup" && l.start <= at && at < l.end);
  const { tags } = tagsOf(src);
  // an element from its real start tag to the first real end tag of its name after it (today's non-greedy reading), on the one tag boundary
  const elements = (names: string[]) => tags.flatMap((t, k) => {
    if (t.close || !names.includes(t.name)) return [];
    const end = tags.find((x, j) => j > k && x.close && x.name === t.name);
    return end ? [{ open: t, close: end, s: t.end, e: end.at }] : [];
  });
  const headings: Heading[] = [];
  for (const m of elements(["h1", "h2", "h3", "h4", "h5", "h6"])) {
    const text = printed(src.slice(m.s, m.e));
    if (text) headings.push({ at: [m.s, m.e], text });
  }
  const paragraphs: [number, number][] = [];
  for (const m of elements(["p", "dd"])) {
    if (inList(m.open.at)) continue;
    const { s, e } = m;
    // a paragraph printed wholly in bold: its first tag a <strong> or <b> with only white space before, closed by its own first end tag with only white
    // space after
    let bold: [number, number] | null = null;
    if (m.open.name === "p") {
      const k = tags.indexOf(m.open), first = tags[k + 1];
      if (first && !first.close && (first.name === "strong" || first.name === "b") && first.end <= e && !src.slice(s, first.at).trim()) {
        const bend = tags.find((x, j) => j > k + 1 && x.close && x.name === first.name);
        if (bend && bend.end <= e && !src.slice(bend.end, e).trim()) bold = [first.end, bend.at];
      }
    }
    if (bold && printed(src.slice(bold[0], bold[1]))) { headings.push({ at: bold, text: printed(src.slice(bold[0], bold[1])) }); continue }
    if (printed(src.slice(s, e))) paragraphs.push([s, e]);
  }
  headings.sort((a, b) => a.at[0] - b.at[0]);
  return { headings, paragraphs };
}

/** Markdown lists, headings and paragraphs, each with its stretch of the stored text. */
function markdownRead(text: string): { lists: List[]; headings: Heading[]; paragraphs: [number, number][] } {
  const lines: { s: number; e: number; t: string }[] = [];
  for (let s = 0; s <= text.length;) { const n = text.indexOf("\n", s), e = n < 0 ? text.length : n; lines.push({ s, e: text[e - 1] === "\r" ? e - 1 : e, t: text.slice(s, text[e - 1] === "\r" ? e - 1 : e) }); if (n < 0) break; s = n + 1 }
  const MARK = /^( *)([-*+]|\d{1,9}[.)])( +)(\S.*)$/, HEAD = /^ {0,3}(#{1,6})[ \t]+(.*?)[ \t]*#*[ \t]*$/, BOLD = /^ {0,3}(\*\*|__)(\S(?:.*\S)?)\1[ \t]*:?[ \t]*$/, RULE = /^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$/;
  const lists: List[] = [], headings: Heading[] = [], paragraphs: [number, number][] = [];
  let cur: (List & { indents: number[]; content: number; mk: string }) | null = null, para: [number, number] | null = null, blank = false;
  const endPara = () => { if (para) { paragraphs.push(para); para = null } };
  for (const L of lines) {
    const t = L.t;
    if (!t.trim()) { blank = true; endPara(); continue }
    if (RULE.test(t)) { cur = null; endPara(); blank = false; continue }
    const h = t.match(HEAD) ?? t.match(BOLD);
    if (h && h[2].trim()) { cur = null; endPara(); const s = L.s + t.indexOf(h[2], t.match(HEAD) ? t.indexOf(h[1]) + h[1].length : t.indexOf(h[1]) + h[1].length); headings.push({ at: [s, s + h[2].length], text: mdPrinted(h[2]) }); blank = false; continue }
    const m = t.match(MARK);
    if (m) {
      endPara();
      const indent = m[1].length, ordered = /\d/.test(m[2]), cs = L.s + m[1].length + m[2].length + m[3].length;
      // a top-level item with another kind of marker ("-" after "*", "1." after "-", "1)" after "1.") starts a new list, as CommonMark reads it
      const mk = ordered ? m[2].slice(-1) : m[2];
      if (!cur || (blank && indent < cur.indents[0]) || (indent <= cur.indents[0] && mk !== cur.mk)) { cur = { kind: "markup", ordered, start: L.s, end: L.e, items: [], unclosed: 0, indents: [indent], content: 0, mk }; lists.push(cur) }
      while (cur.indents.length > 1 && indent < cur.indents[cur.indents.length - 1]) cur.indents.pop();
      if (indent > cur.indents[cur.indents.length - 1]) cur.indents.push(indent);
      const level = cur.indents.length;
      let parent: number | null = null;
      for (let k = cur.items.length - 1; k >= 0; k--) if (cur.items[k].level < level) { parent = k; break }
      cur.items.push({ start: L.s, own: [cs, L.e], tail: null, level, parent: level > 1 ? parent : null, links: [] });
      cur.content = m[1].length + m[2].length + m[3].length; cur.end = L.e; blank = false;
      continue;
    }
    const lead = t.match(/^ */)![0].length;
    if (cur && cur.items.length && (lead >= cur.content || (!blank && lead > 0))) { const it = cur.items[cur.items.length - 1]; if (it.own[1] === cur.end) it.own[1] = L.e; cur.end = L.e; blank = false; continue }
    cur = null;
    if (para && !blank) para[1] = L.e; else { endPara(); para = [L.s + lead, L.e] }
    blank = false;
  }
  endPara();
  return { lists, headings, paragraphs };
}

/** Cut a printed text at every connector match: the non-empty parts, each with its stretch of the page. */
function cutParts(c: Cut, rx: RegExp): { text: string; at: [number, number] }[] {
  const out: { text: string; at: [number, number] }[] = [];
  const push = (a: number, b: number) => {
    while (a < b && c.text[a] === " ") a++;
    while (b > a && c.text[b - 1] === " ") b--;
    if (b > a) out.push({ text: c.text.slice(a, b), at: [c.at[a][0], c.at[b - 1][1]] });
  };
  rx.lastIndex = 0;
  let from = 0;
  for (let m = rx.exec(c.text); m; m = rx.exec(c.text)) {
    if (!m[0].length) { rx.lastIndex++; continue }
    push(from, m.index); from = m.index + m[0].length;
  }
  push(from, c.text.length);
  return out;
}

/** The answer (op-index dispatches here). */
export function answer(req: OpRequest, bytes: Uint8Array): Record<string, unknown> {
  const type = String(req.evidence.content_type || "").toLowerCase().split(";")[0].trim();
  if (type !== "text/html" && type !== "text/markdown") return { ok: false, refusal: "CONTENT_TYPE_UNSUPPORTED" };
  const keys = req.rules.keys || {};
  for (const p of ((keys["all.section_heading_patterns"] as string[]) ?? [])) if (PG_ONLY.test(String(p))) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "all.section_heading_patterns", detail: "a PostgreSQL-only pattern" };
  const conns = ((keys["english.band_list_connectors"] as string[]) ?? []).filter((x) => String(x).trim() !== "");
  // security.reader_rule_regex_v1(…, 'alternation'): '(' || the fragments joined by '|' || ')'; a fragment that does not translate exactly is refused
  const rx = conns.length ? pgRegex("(" + conns.join("|") + ")", true, true) : null;
  if (conns.length && !rx) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "english.band_list_connectors", detail: "a pattern that does not translate exactly" };
  const scope = (req.input as Record<string, unknown> | undefined)?.inline_scope ?? "selected";
  if (!INLINE_SCOPES.includes(String(scope))) return { ok: false, refusal: "RULE_VALUE_INVALID", key: "input.inline_scope", detail: `one of ${INLINE_SCOPES.join(", ")}` };
  const html = type === "text/html";
  const raw = new TextDecoder().decode(bytes);
  const src = html ? masked(raw) : raw;
  const cut = (s: number, e: number): Cut => printedAt(src, s, e, html);
  const words = (s: number, e: number) => (html ? printed(src.slice(s, e)) : mdPrinted(src.slice(s, e)));
  let lists: List[], headings: Heading[], paragraphs: [number, number][], unclosed = 0;
  if (html) { const h = htmlLists(src); lists = h.lists; unclosed = h.unclosed; ({ headings, paragraphs } = htmlBlocks(src, lists)) }
  else ({ lists, headings, paragraphs } = markdownRead(src));
  const headingOf = (at: number) => { let h: Heading | null = null; for (const x of headings) { if (x.at[1] <= at) h = x; else break } return h };
  // a paragraph is an inline list when it gives two parts or more, under a selected heading (or every paragraph, when asked)
  const selectedHeading = (h: Heading | null) => !!h && matchSections([{ id: "h", heading: h.text } as never], keys).length > 0;
  if (rx) for (const p of paragraphs) {
    if (scope === "selected" && !selectedHeading(headingOf(p[0]))) continue;
    if (cutParts(cut(p[0], p[1]), rx).length < 2) continue;
    lists.push({ kind: "inline", ordered: false, start: p[0], end: p[1], items: [], unclosed: 0, block: p });
  }
  lists.sort((a, b) => a.start - b.start);
  const spans: Span[] = [], unbacked: unknown[] = [];
  const span = (id: string, at: [number, number], text: string) => { spans.push({ id, kind: "char", row: 0, start: at[0], end: at[1], text }); if (words(at[0], at[1]) !== text) unbacked.push({ span: id }) };
  const out = lists.map((l, n) => {
    const id = `l${n}`, h = headingOf(l.start);
    if (h) span(`${id}h`, h.at, h.text);
    let items: Record<string, unknown>[];
    if (l.kind === "inline") {
      span(`${id}b`, l.block!, words(l.block![0], l.block![1]));
      items = cutParts(cut(l.block![0], l.block![1]), rx!).map((p, k) => { span(`${id}i${k}`, p.at, p.text); return { text: p.text, span: `${id}i${k}`, level: 1, parent: null } });
    } else {
      items = l.items.map((it, k) => {
        const c = cut(it.own[0], it.own[1]), iid = `${id}i${k}`;
        span(iid, it.own, c.text);
        const o: Record<string, unknown> = { text: c.text, span: iid, level: it.level, parent: it.parent };
        if (it.tail) { const t = words(it.tail[0], it.tail[1]); span(`${iid}t`, it.tail, t); o.tail_text = t; o.tail_span = `${iid}t` }
        if (rx && c.text) { const parts = cutParts(c, rx); if (parts.length >= 2) o.parts = parts.map((p, j) => { span(`${iid}p${j}`, p.at, p.text); return { text: p.text, span: `${iid}p${j}` } }) }
        if (it.links.length) o.links = it.links;
        return o;
      });
    }
    return { id, kind: l.kind, ordered: l.ordered, heading: h ? h.text : null, heading_span: h ? `${id}h` : null, ...(l.kind === "inline" ? { block_span: `${id}b` } : {}),
      items, complete: l.unclosed === 0 };
  });
  // S3-Build QA 21 Dec 03:27: an unfinished list is never a usable match; it stays in lists (diagnostic, complete false) and is named in held
  const selected = out.filter((l) => l.heading !== null && matchSections([{ id: l.id, heading: l.heading } as never], keys).length > 0);
  const matched = selected.filter((l) => l.complete).map((l) => l.id), held = selected.filter((l) => !l.complete).map((l) => ({ list: l.id, reason: "LIST_INCOMPLETE" }));
  return { ok: true, spans, unbacked_values: unbacked,
    result: { hold: out.length ? (selected.length && !matched.length ? "LIST_INCOMPLETE" : null) : "no_lists", lists: out, matched, held, inline_scope: scope, unclosed, complete: unclosed === 0 } };
}
