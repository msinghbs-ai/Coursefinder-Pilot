// AER HTML table geometry and source-contained HTML accordion sections. Output is evidence, never an admission.
import { elrRead } from "./elr-det-reader.ts";
import { htmlNearestHeading, htmlTableGrid } from "./entry-html-table.ts";

function printed(markup: string) {
  return markup.replace(/<[^>]+>/g, " ").replace(/&nbsp;|&#160;/gi, " ").replace(/&amp;/gi, "&").replace(/\s+/g, " ").trim();
}

// A scope must be printed on the source. SQL resolves the provider and study-level names against the live registry.
function universalScope(label: string) {
  const m = label.trim().match(/^all\s+(?:(international)\s+)?(?:(.{1,65}?)\s+)?(?:courses|programs|programmes|qualifications)\s+(?:at|offered by|provided by)\s+(.{2,180}?)\s*[.:]?$/i);
  return m ? { international: !!m[1], level: m[2] || null, provider: m[3], scope_quote: label.trim() } : null;
}

function englishFromBlock(label: string, body: string) {
  const scope = universalScope(label);
  if (!scope || !body || body.length > 1000) return [];
  return elrRead(body).filter(r => r.strength === "stated_minimum" && r.flags.length === 0 &&
      r.value.overall !== undefined && body.includes(r.quote))
    .map(r => ({ ...scope, test: r.key === "cambridge" ? (r.value.level === "C2" ? "CPE" : r.value.level === "C1" ? "CAE" : null) :
      r.key.toUpperCase(), overall: r.value.overall, components: r.value.components || {}, quote: r.quote }));
}

type SourceTable = { heading: string; caption: string; cells: string[][]; headerRows: boolean[] };

// C74 accepts country credentials at a named provider and level. An extra column can
// carry an exception or prerequisite, so these tables must go to the richer reader.
function matrixFromTable(table: SourceTable) {
  const scope = universalScope(table.caption || table.heading);
  if (!scope?.international || !scope.level || !table.headerRows[0]) return [];
  const header = table.cells[0].map(cell => cell.toLowerCase().trim());
  const country = header.findIndex(h => /^(country|country of qualification)$/.test(h));
  const qualification = header.findIndex(h => /^(qualification|qualification name|credential)$/.test(h));
  const grade = header.findIndex(h => /^(minimum grade|minimum score|minimum result)$/.test(h));
  if (header.length !== 3 || [country, qualification, grade].includes(-1)) return [];
  const rows = [];
  for (const [index, cells] of table.cells.slice(1).entries()) {
    if (table.headerRows[index + 1] || cells.length !== header.length || cells.some(cell => !cell.trim())) return [];
    const score = cells[grade].match(/^([0-9]{1,3}(?:\.[0-9]+)?)\s*%$/);
    const quote = cells.join(" ").replace(/\s+/g, " ").trim();
    if (!score || Number(score[1]) <= 0 || Number(score[1]) > 100 || quote.length < 8 || quote.length > 300) return [];
    rows.push({ ...scope, country: cells[country], qualification: cells[qualification],
      grade: cells[grade], value: Number(score[1]), quote });
  }
  return rows;
}

export function providerDocumentStructure(html: string, maxChars: number) {
  const source = html.replace(/<!--[\s\S]*?-->|<(script|style|template|noscript)\b[^>]*>[\s\S]*?<\/\1>/gi, " ");
  const tables: SourceTable[] = [];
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
  const caveats = /\b(except(?:ion|ions|ed)?|exclud(?:e|es|ed|ing)|higher requirements?|course[- ]specific|different requirements?|does not apply|superseded|archived|no longer applies)\b/i.test(printed(source));
  const policies = complete && !caveats ? [
    ...accordions.flatMap(section => englishFromBlock(section.heading, section.quote)),
    ...tables.flatMap(table => table.cells.flatMap((row, index) => {
      if (table.headerRows[index]) return [];
      if (row.length >= 2 && universalScope(row[0])) return englishFromBlock(row[0], row.slice(1).join(" "));
      return englishFromBlock(table.caption || table.heading, row.join(" "));
    })),
  ] : [];
  return { version: "provider-document-v1", complete, tables, accordions, scope_caveats: caveats, english: policies,
    matrix: complete && !caveats ? tables.flatMap(matrixFromTable) : [] };
}
