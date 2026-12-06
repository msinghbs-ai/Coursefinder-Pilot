import { SOURCE_TEXT_RULE } from "../../../supabase/functions/coverage-sweep/untrusted.ts";

export const COURSE_PROMPT_VERSION = "field-extract-ai-v1";
export const COURSE_FIELDS = ["fee", "intakes", "english"] as const;
export type CourseField = typeof COURSE_FIELDS[number];

export const COURSE_PROMPT = [
  "Read the supplied passage from one Australian university course page. Return one JSON object with exactly the requested field keys.",
  "Each field is an array. Use [] if the passage does not explicitly state a value. For each item copy a complete verbatim quote which supports the item, including any qualifications.",
  "fee items contain amount (number), currency, year (integer or null), basis and audience. intakes items contain dates (array of strings), months (array of strings) and year (integer or null).",
  "english items contain test, overall (number or null) and bands (an object of named numeric scores). Only quote a 2027 international tuition amount when its currency and billing unit are printed. Only return explicitly dated 2027 intakes.",
  "Each item also contains quote. Use null for an unstated fee currency, basis or audience. Preserve the printed year. Never infer a year or admission date, convert a month to a date, or calculate a fee.",
  SOURCE_TEXT_RULE,
].join(" ");

export function validFields(value: unknown): value is CourseField[] {
  return Array.isArray(value) && value.length > 0 && new Set(value).size === value.length &&
    value.every(field => COURSE_FIELDS.includes(field));
}

type Row = Record<string, unknown>;
const text = (value: unknown): value is string => typeof value === "string" && value.trim().length > 0;
const number = (value: unknown): value is number => typeof value === "number" && Number.isFinite(value) && value >= 0;
const list = (value: unknown): value is string[] => Array.isArray(value) && value.every(text);

const object = (value: unknown): value is Row => value !== null && typeof value === "object" && !Array.isArray(value);


const months = ["january","february","march","april","may","june","july","august","september","october","november","december"];

function printedDate(value: string): boolean {
  let day: number;
  let month: number;
  const iso = /^2027-(\d{2})-(\d{2})$/.exec(value);
  const numeric = /^(\d{1,2})([/-])(\d{1,2})\2(2027)$/.exec(value);
  if (iso) {
    month = Number(iso[1]);
    day = Number(iso[2]);
  } else if (numeric) {
    day = Number(numeric[1]);
    month = Number(numeric[3]);
  } else {
    const written = /^(\d{1,2})(?:st|nd|rd|th)?\s+([A-Za-z]+)\.?,?\s+2027$/i.exec(value);
    const reversed = /^([A-Za-z]+)\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+2027$/i.exec(value);
    if (!written && !reversed) return false;
    day = Number(written ? written[1] : reversed![2]);
    const name = (written ? written[2] : reversed![1]).toLowerCase();
    month = months.findIndex(m => m === name || m.slice(0, 3) === name || (m === "september" && name === "sept")) + 1;
  }
  return month >= 1 && month <= 12 && day >= 1 && day <= new Date(Date.UTC(2027, month, 0)).getUTCDate();
}

function citedScore(quote: string, label: string, value: unknown): boolean {
  if (!number(value) || !/^[a-z][a-z -]{0,30}$/i.test(label)) return false;
  const score = String(value).replace(".", "\\.") + (Number.isInteger(value) ? "(?:\\.0+)?" : "");
  const word = "\\b" + label + "\\b";
  const separator = "(?:\\s+(?:band|score|minimum|of|at least|in|for)){0,4}\\s*[:=(\\-]?\\s*";
  return new RegExp(word + separator + score + "(?!\\d|\\.\\d)", "i").test(quote) ||
    new RegExp("(?<![\\d.])" + score + separator + word, "i").test(quote);
}

function supported(field: CourseField, row: Row, quote: string): boolean {
  if (field === "fee") {
    if (!number(row.amount) || row.amount <= 0 || row.year !== 2027 || !/\b2027\b/.test(quote) ||
        !/\binternational\b/i.test(quote) || row.audience !== "international" || !text(row.basis) || !text(row.currency)) return false;
    const amounts = Array.from(quote.matchAll(/(?:[A-Z]{3}\s*\$?|[A-Z]?\$)\s*([0-9]+(?:,[0-9]{3})*(?:\.[0-9]{2})?)/g));
    const currency = String(row.currency).toUpperCase();
    const labelled = amounts.filter(match => match[0].startsWith(currency) || (currency === "AUD" && match[0].startsWith("A$")));
    const units: Record<string, RegExp> = {
      year: /\b(annual|year(?:ly)?|annum)\b/i, first_year: /\b(?:first|1st)[ -]year\b/i,
      semester: /\bsemester\b/i, trimester: /\btrimester\b/i, term: /\bterm\b/i,
      session: /\bsession\b/i, total: /\b(total|entire course)\b/i, credit: /\bcredit(?: point)?\b/i,
    };
    const unit = String(row.basis).toLowerCase().trim().replace(/^per[ _-]/, "").replace(/[ -]/g, "_");
    const key = ["annual", "yearly", "annum"].includes(unit) ? "year" : unit;
    return labelled.length === 1 && Number(labelled[0][1].replace(/,/g, "")) === row.amount && !!units[key]?.test(quote);
  }
  if (field === "intakes") {
    return row.year === 2027 && /\b2027\b/.test(quote) && list(row.dates) && row.dates.length > 0 &&
      row.dates.every(date => printedDate(date) && new RegExp("\\b" + date.replaceAll(".", "\\.") + "\\b", "i").test(quote) && quote.includes(date)) && list(row.months) && row.months.every(month => quote.includes(month));
  }
  if (field === "english") {
    if (!text(row.test) || !quote.toLowerCase().includes(String(row.test).toLowerCase()) ||
        !(row.overall === null || number(row.overall)) || !object(row.bands)) return false;
    return (row.overall !== null || Object.keys(row.bands).length > 0) &&
      (row.overall === null || citedScore(quote, "overall", row.overall)) &&
      Object.entries(row.bands).every(([band, value]) => citedScore(quote, band, value));
  }
  return false;
}

export function courseFieldProposals(answer: unknown, fields: CourseField[], source: string) {
  if (!object(answer) || Object.keys(answer).some(key => !fields.some(field => field === key))) return null;
  const passage = source;
  const results: Partial<Record<CourseField, { proposals: Row[]; invalid: number }>> = {};
  for (const field of fields) {
    const rows = answer[field];
    const result = { proposals: [] as Row[], invalid: 0 };
    if (!Array.isArray(rows)) result.invalid++;
    else for (const row of rows) {
      if (!object(row) || typeof row.quote !== "string" || !text(row.quote) || !supported(field, row, row.quote) ||
          !passage.includes(row.quote)) { result.invalid++; continue; }
      result.proposals.push(row);
    }
    results[field] = result;
  }
  return results;
}
