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

// The gateway selects passages. Only complete printed lines that our independent
// parser recognises can enter the same field-specific admission checks as a table.
export function providerQuotedFacts(source: string, classKey: string, quotes: { quote: string; scope_quote: string }[]) {
  const english: ReturnType<typeof englishFromBlock> = [];
  const matrix: ReturnType<typeof matrixFromTable> = [];
  const fees: { code: string; label: string; price: string; quote: string }[] = [];
  const calendar: { period: string; date: string; quote: string }[] = [];
  const lines = source.split(/\r?\n/).map(s => s.trim()).filter(Boolean);
  const caveats = /\b(except(?:ion|ions|ed)?|unless|exclud(?:e|es|ed|ing)|higher requirements?|course[- ]specific|different requirements?|does not apply|subject to|superseded|archived|no longer applies|may vary)\b/i.test(source);
  if (!caveats) for (const item of quotes) {
    const line = item.quote;
    const at = lines.indexOf(line);
    if (at < 0 || lines.lastIndexOf(line) !== at || (item.scope_quote && (at === 0 || lines[at - 1] !== item.scope_quote))) continue;
    const label = item.scope_quote;
    if (classKey === "english_policy" && label && !lines.some((s,i) => i !== at && /\b(IELTS|TOEFL|PTE|Cambridge)\b/i.test(s))) {
      english.push(...englishFromBlock(label, line));
    } else if (classKey === "entry_policy" && label) {
      const m = /^Country: ([^;:]{2,80}); Qualification: ([^;:]{2,140}); Minimum (?:grade|score): ([1-9]\d?(?:\.\d+)?%|100%)\.?$/i.exec(line);
      const scope = universalScope(label);
      if (m && scope?.level && scope.international) matrix.push({ ...scope, country: m[1], qualification: m[2], grade: m[3], value: Number.parseFloat(m[3]), quote: line });
    } else if (classKey === "fee_schedule") {
      const m = /^CRICOS(?: course)? code[: ]+([0-9]{6,7}[A-Z])[,; .]+((?:20[0-9]{2} international annual tuition fee)|(?:international annual tuition fee for 20[0-9]{2}))[: ]+(AUD\s*\$?\s*[0-9]+(?:,[0-9]{3})*(?:\.\d{2})?)\.?$/i.exec(line);
      if (m && lines.filter(s => s.includes(m[1])).length === 1) fees.push({ code: m[1], label: m[2], price: m[3], quote: line });
    } else if (classKey === "intake_calendar") {
      const m = /^((?:Semester|Term|Session|Trimester|Study Period|Teaching Period) [1-6]) (?:starts|commences|begins) (?:on )?(20[0-9]{2}-[0-9]{2}-[0-9]{2})\.?$/i.exec(line);
      if (m && lines.filter(s => s.toLowerCase().includes(m[1].toLowerCase())).length === 1) calendar.push({ period: m[1], date: m[2], quote: line });
    }
  }
  return { english, matrix, fees, calendar, scope_caveats: caveats, complete: true };
}
