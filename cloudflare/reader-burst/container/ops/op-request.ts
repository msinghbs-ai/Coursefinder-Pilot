// Untether-Core C1: the trusted caller's request builders (COORD-S1 release 82 §3). Every caller that dispatches an operation to /ops-v1 builds its input
// here, so a fee-schedule request always carries the registration's pinned period proof with its defined digest (split-block fees are then compared
// and admitted on proof, never excluded for want of one), and an anchored table request always carries its block bound (peer headings or a block end).
import { periodProofDigest } from "./op-fee-schedule-block.ts";

type Schedule = { fee_year: number; fee_period?: string; [k: string]: unknown };

/** The input of a fee_schedule_block request: the registration identity, its schedule and the registration's pinned period proof. */
export async function feeScheduleInput(identity: string, schedule: Schedule) {
  if (!identity || !identity.trim()) throw Error("REQUEST_IDENTITY_MISSING: registration identity");
  // S3-Build QA 21 Dec 03:27: the proof names only the registration's own nonblank period; with none registered no proof is made (a split block then
  // holds as PERIOD_NOT_PRINTED_OR_PINNED), so an annual basis is never inferred from missing metadata
  const period = typeof schedule.fee_period === "string" ? schedule.fee_period.trim() : "";
  if (!period) return { identity, schedule };
  return { identity, schedule, period_proof: { source: "registration", period, digest: await periodProofDigest("registration", identity, schedule.fee_year, period) } };
}

/** The input of a table request; an anchor without peer headings or a block end is refused here, before it is sent. */
export function tableInput(i: { identity: string; required_roles: string[]; anchor?: string; peers?: string[]; block_end?: string; label_role?: string; row_labels?: string[] }) {
  const peers = Array.isArray(i.peers) ? i.peers.map(String).filter((x) => x.trim()) : [];
  const blockEnd = typeof i.block_end === "string" && i.block_end.trim() ? i.block_end : null;
  if (i.anchor && i.anchor.trim() && !peers.length && !blockEnd) throw Error("REQUEST_IDENTITY_MISSING: an anchored table needs peers or block_end");
  return { ...i, ...(peers.length ? { peers } : {}), ...(blockEnd ? { block_end: blockEnd } : {}) };
}
