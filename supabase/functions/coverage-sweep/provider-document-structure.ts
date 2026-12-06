// AER HTML table geometry and source-contained HTML accordion sections. Output is evidence, never an admission.
import { htmlNearestHeading, htmlTableGrid } from "./entry-html-table.ts";

function printed(markup: string) {
  return markup.replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;/gi, " ").replace(/&amp;/gi, "&").replace(/\s+/g, " ").trim();
}

export function providerDocumentStructure(html: string, maxChars: number) {
  const source = html.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, " ");
  const tables: { heading: string; caption: string; cells: string[][]; headerRows: boolean[] }[] = [];
  const accordions: { heading: string; quote: string }[] = [];
  let used = 0;
  let complete = true;
  function fits(size: number) {
    used += size;
    if (used <= maxChars) return true;
    complete = false;
    return false;
  }
  let previous = 0;
  for (const m of source.matchAll(/<table\b[^>]*>[\s\S]*?<\/table>/gi)) {
    const heading = htmlNearestHeading(source.slice(previous, m.index));
    previous = m.index! + m[0].length;
    if (/<table\b/i.test(m[0].slice(6))) { complete = false; continue; }
    const { grid, th } = htmlTableGrid(m[0]);
    if (!grid.length) continue;
    const caption = printed(m[0].match(/<caption\b[^>]*>([\s\S]*?)<\/caption>/i)?.[1] || "");
    if (!fits(JSON.stringify(grid).length + heading.length + caption.length)) break;
    tables.push({ heading, caption, cells: grid, headerRows: th });
  }
  for (const m of source.matchAll(/<details\b[^>]*>\s*<summary\b[^>]*>([\s\S]*?)<\/summary>([\s\S]*?)<\/details>/gi)) {
    if (/<details\b/i.test(m[2])) { complete = false; continue; }
    const heading = printed(m[1]), quote = printed(m[2]);
    if (!heading || !quote) continue;
    if (!fits(heading.length + quote.length)) break;
    accordions.push({ heading, quote });
  }
  return { version: "provider-document-v1", complete, tables, accordions };
}
