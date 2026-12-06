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
const text = (value: unknown) => typeof value === "string" && value.trim().length > 0;
const number = (value: unknown) => typeof value === "number" && Number.isFinite(value) && value >= 0;
const list = (value: unknown): value is string[] => Array.isArray(value) && value.every(text);

const object = (value: unknown): value is Row => value !== null && typeof value === "object" && !Array.isArray(value);


function shape(field: CourseField, row: Row): boolean {
  if (field === "fee") return number(row.amount) && row.amount > 0 && row.year === 2027 &&
    [row.currency, row.basis, row.audience].every(text) && row.audience === "international";
  if (field === "intakes") return row.year === 2027 && list(row.dates) && row.dates.length > 0 && list(row.months);
  if (field === "english") return text(row.test) && (row.overall === null || number(row.overall)) &&
    object(row.bands) && Object.entries(row.bands).every(([band, value]) => text(band) && number(value)) &&
    (row.overall !== null || Object.keys(row.bands).length > 0);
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
      if (!object(row) || typeof row.quote !== "string" || !text(row.quote) || !shape(field, row) ||
          !passage.includes(row.quote)) { result.invalid++; continue; }
      result.proposals.push(row);
    }
    results[field] = result;
  }
  return results;
}
