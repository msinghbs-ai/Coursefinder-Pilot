// CF-247 s2400 Loader-OneInstitution: the list of one institution. The institution comes from the source's own settings (security.layer1_source_institution_v1),
// never from the list, and the size of the whole list is known before anything is written. No institution, country, code or count stands here.
import { applySpec, rowKeyAndHash, type Spec } from "./cf247-layer1-spec.ts";

export type Institution = { provider_id: string; provider_name: string; provider_code: string; course_scheme: string; problem: string | null };
export const INSTITUTION_FN = "svc_layer1_apply_institution_courses_v1";

export const isOneInstitution = (spec: Spec | null | undefined) => spec?.source?.provider === "fixed";

// Why this source cannot be read as its spec says; null when it can.
export function institutionProblem(spec: Spec, inst: Institution | null | undefined): string | null {
  const one = isOneInstitution(spec);
  if (one && !inst) return "The parser reads the list of one institution, but the source names no institution with a course scheme.";
  if (!one && inst) return "The source belongs to one institution, but the parser expects the institution on every row.";
  return one && inst?.problem ? `The source cannot be read: ${inst.problem}.` : null;
}

// How many different records the whole list holds: what the count check judges, before the first row is staged.
export async function listedRecords(spec: Spec, rows: Record<string, unknown>[], scheme: string): Promise<number> {
  const keys = new Set<string>();
  for (const rec of applySpec(spec, rows, 0, scheme).records) {
    const { key } = await rowKeyAndHash(spec, rec);
    if (key.replace(/\|/g, "")) keys.add(key);
  }
  return keys.size;
}

// The answer of the existing judge (svc_layer1_record_validation) as a stop, or null to go on. An empty list is always a stop.
export function countStop(listed: number, judged: { variance_decision?: string; previous_accepted_count?: number | null; variance_percent?: number | null } | null): string | null {
  if (listed < 1) return "The list holds no record the parser can read; nothing was staged.";
  if (judged?.variance_decision !== "block") return null;
  const before = judged?.previous_accepted_count, pc = judged?.variance_percent;
  return `The list holds ${listed} records${before ? `, ${before} the last time` : ""}${pc === null || pc === undefined ? "" : ` (${Math.round(Number(pc) * 10) / 10} per cent)`}: outside the source's limits, nothing was staged. A person checks the list first.`;
}
