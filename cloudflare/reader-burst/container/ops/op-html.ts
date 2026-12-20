// Untether-Core C1: the one tag boundary every HTML operation reads (S3-Build QA 21 Dec 2026 07:31, Guards GOLD2, AC1, LV3, LI1, TB1 and BL4).
// A tag ends at the first ">" outside a quoted attribute value, as the HTML tokeniser reads it, so a ">" or "<" printed inside title="…" never ends a
// tag early or starts one, and the words inside an attribute value are never page text, a cell span, a link or an amount. Attributes are the tag's
// own, by exact lower-case name (the first of a repeated name wins, as in HTML); data-colspan, x-href or "colspan=2" inside another value are other
// attributes or text, never colspan or href. A "<" that does not open a tag (no letter after it) is text. Comments and bogus comments (<!…>, <?…>)
// are skipped whole; the contents of raw-text elements (script, style and the like) are not read as tags.
// Generic only: HTML element names and the tokeniser's own characters. No word, pattern or value of any university is written here.

export type Tag = { at: number; end: number; name: string; close: boolean; self: boolean; attrs: Map<string, string> };

const WS = (c: string | undefined) => c === " " || c === "\t" || c === "\n" || c === "\r" || c === "\f";
const LETTER = /^[A-Za-z]$/;
/** Elements whose contents the tokeniser reads as text up to their own end tag (fixed: the HTML standard's raw-text and RCDATA elements). */
const RAW = new Set(["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes"]);

/**
 * The tag that opens at `i`, or null when the "<" there is text (no letter after "<" or "</"), or the tag never closes before `limit` (an unclosed
 * quoted value or a missing ">": the tokeniser drops such a tag, so it opens nothing here).
 */
export function tagAt(src: string, i: number, limit = src.length): Tag | null {
  if (src[i] !== "<") return null;
  let k = i + 1;
  const close = src[k] === "/";
  if (close) k++;
  if (!LETTER.test(src[k] ?? "")) return null;
  const n0 = k;
  while (k < limit && !WS(src[k]) && src[k] !== "/" && src[k] !== ">") k++;
  const name = src.slice(n0, k).toLowerCase(), attrs = new Map<string, string>();
  let self = false;
  while (k < limit) {
    const c = src[k];
    if (WS(c)) { k++; continue; }
    if (c === ">") return { at: i, end: k + 1, name, close, self, attrs };
    if (c === "/") { self = src[k + 1] === ">"; k++; continue; }
    self = false;
    // an attribute name runs to white space, "/", ">" or "="; its first character may itself be "=" (the tokeniser keeps it in the name)
    const a0 = k;
    k++;
    while (k < limit && !WS(src[k]) && src[k] !== "/" && src[k] !== ">" && src[k] !== "=") k++;
    const an = src.slice(a0, k).toLowerCase();
    let p = k;
    while (p < limit && WS(src[p])) p++;
    let v = "";
    if (src[p] === "=") {
      p++;
      while (p < limit && WS(src[p])) p++;
      const q = src[p];
      if (q === '"' || q === "'") {
        const e = src.indexOf(q, p + 1);
        if (e < 0 || e >= limit) return null;
        v = src.slice(p + 1, e); k = e + 1;
      } else {
        let e = p;
        while (e < limit && !WS(src[e]) && src[e] !== ">") e++;
        v = src.slice(p, e); k = e;
      }
    }
    if (!attrs.has(an)) attrs.set(an, v);
  }
  return null;
}

/** Where a comment or bogus comment that opens at `i` ends, or -1 when none opens there. */
function commentEnd(src: string, i: number, limit: number): number {
  if (src.startsWith("<!--", i)) { const e = src.indexOf("-->", i + 4); return e < 0 || e + 3 > limit ? limit : e + 3; }
  if (src[i] === "<" && (src[i + 1] === "!" || src[i + 1] === "?" || (src[i + 1] === "/" && !LETTER.test(src[i + 2] ?? "") && src[i + 2] !== ">" && src[i + 2] !== undefined))) {
    const e = src.indexOf(">", i + 2); return e < 0 || e + 1 > limit ? limit : e + 1;
  }
  return -1;
}

/**
 * Every tag of `src` between `from` and `to`, in order, with comments as `name: "!"` (close false, no attributes). The contents of a raw-text element
 * are skipped to its own end tag, which is returned.
 */
export function tagList(src: string, from = 0, to = src.length): Tag[] {
  const out: Tag[] = [];
  let i = from;
  while (i < to) {
    const lt = src.indexOf("<", i);
    if (lt < 0 || lt >= to) break;
    const ce = commentEnd(src, lt, to);
    if (ce >= 0) { out.push({ at: lt, end: ce, name: "!", close: false, self: false, attrs: new Map() }); i = ce; continue; }
    const t = tagAt(src, lt, to);
    if (!t) { i = lt + 1; continue; }
    out.push(t);
    i = t.end;
    if (!t.close && !t.self && RAW.has(t.name)) {
      const re = new RegExp(`</${t.name}(?=[\\s/>])`, "gi");
      re.lastIndex = i;
      const m = re.exec(src);
      const e = m && m.index < to ? m.index : to;
      i = e;
    }
  }
  return out;
}

/** `src` with every tag (and comment) replaced by what `sub` gives for it; text between tags is kept as printed. */
export function replaceTags(src: string, sub: (t: Tag) => string): string {
  let out = "", at = 0;
  for (const t of tagList(src)) { out += src.slice(at, t.at) + sub(t); at = t.end; }
  return out + src.slice(at);
}

/** `src` with every tag (and comment) replaced by `with` (a space by default). */
export const stripTags = (src: string, wit = " ") => replaceTags(src, () => wit);

/** `src` with every tag (and comment) blanked to spaces of its own length, so every offset stays the stored page's own. */
export const blankTags = (src: string) => replaceTags(src, (t) => " ".repeat(t.end - t.at));

/** A whole-number attribute as HTML reads it: leading white space, then digits; anything else is absent (null). */
export function intAttr(t: Tag, name: string): number | null {
  const v = t.attrs.get(name);
  const m = v === undefined ? null : /^[\t\n\f\r ]*(\d+)/.exec(v);
  return m ? Number(m[1]) : null;
}

/** The element that opens with start tag `open` and the end tag that closes it, counting nested elements of the same name (tags from tagList). */
export function closeOf(tags: Tag[], open: Tag): { innerStart: number; innerEnd: number; end: number } | null {
  const k = tags.indexOf(open);
  if (k < 0 || open.close) return null;
  if (open.self) return null;
  let depth = 1;
  for (let j = k + 1; j < tags.length; j++) {
    const t = tags[j];
    if (t.name !== open.name || t.self) continue;
    depth += t.close ? -1 : 1;
    if (depth === 0) return { innerStart: open.end, innerEnd: t.at, end: t.end };
  }
  return null;
}

/** Elements whose contents a browser never shows as page text (fixed: HTML element names). */
const UNSHOWN = new Set(["script", "style"]);
/**
 * The words a page prints: comments and every tag removed (to nothing, so a word split by an inline tag stays one word), the contents of script and
 * style dropped, entities left as printed. Attribute values are never in it. Used to check that a value an operation credits is printed on the page.
 */
export function visibleText(src: string): string {
  const tags = tagList(src);
  let out = "", at = 0;
  for (let k = 0; k < tags.length; k++) {
    const t = tags[k];
    out += src.slice(at, t.at);
    at = t.end;
    if (!t.close && !t.self && UNSHOWN.has(t.name)) {
      const e = tags.findIndex((x, j) => j > k && x.close && x.name === t.name);
      if (e > k) { at = tags[e].end; k = e; } else { at = src.length; break; }
    }
  }
  return out + src.slice(at);
}
