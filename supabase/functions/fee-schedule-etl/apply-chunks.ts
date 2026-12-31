// CF-247 s1880, PR C "Fee-list apply in chunks" (approved by name, Platform Admin 10 Dec 2026 10:42 AEDT; COORD-20261210-1045-DEVB).
// A registered fee list was applied in one database call, and a long list (Melbourne, 294 rows) passed the 8 s statement limit. The rows are now
// sent in chunks of the pipeline setting reading.fee_schedule_apply_rows (read through svc_worker_settings_v1; no size is written here), each its
// own call to the same function with the same proofs and outcomes per row. A chunk is cut only between course codes, so every row of one code is in
// the same call (the per-code checks, such as "listed twice with different fees", still see them all). Each chunk commits on its own; a request sent
// again skips the rows already written, because a fee of that year then exists.

type Row = { course_cricos: string };

// rows grouped by course code (codes in ascending order, each code's rows in the order given), packed into chunks of at most `size` rows;
// a code with more rows than `size` is a chunk of its own
// key: another key than the code, for a list whose rows carry none (CF-247 s2349)
export function applyChunks<T extends Row>(rows: T[], size: number, key?: (r: T) => string): T[][] {
  if (!Number.isInteger(size) || size < 1) throw Error("the chunk size must be a whole number of rows of at least 1");
  const byCode = new Map<string, T[]>();
  for (const r of rows) {
    const k = key ? key(r) : String(r.course_cricos ?? "").toUpperCase();
    const g = byCode.get(k);
    if (g) g.push(r); else byCode.set(k, [r]);
  }
  const chunks: T[][] = [];
  let cur: T[] = [];
  for (const k of [...byCode.keys()].sort()) {
    const g = byCode.get(k)!;
    if (cur.length > 0 && cur.length + g.length > size) { chunks.push(cur); cur = []; }
    cur = cur.concat(g);
  }
  if (cur.length > 0) chunks.push(cur);
  return chunks;
}

// the refusals of the verified apply that hold for the whole list (they stop the request, as a single call did); a chunk with no eligible row
// (NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS) does not
export function stopsTheList(result: { reason?: string } | null | undefined): boolean {
  const r = result?.reason;
  return typeof r === "string" && r !== "" && r !== "NO_BLANK_OR_OLDER_VERIFIED_FEE_ROWS";
}

type NativeResult = { applied?: number; superseded_older?: number; skipped?: number; skipped_detail?: unknown[]; source_id?: string; evidence_id?: string };

// the chunks' answers added up into the one answer the request gives (the same keys a single call gave, with chunks, chunk_rows and per_chunk)
export function sumNative(parts: NativeResult[], chunkRows: number) {
  const first = parts.find((p) => p?.source_id) ?? {};
  return {
    applied: parts.reduce((s, p) => s + Number(p?.applied ?? 0), 0),
    superseded_older: parts.reduce((s, p) => s + Number(p?.superseded_older ?? 0), 0),
    skipped: parts.reduce((s, p) => s + Number(p?.skipped ?? 0), 0),
    skipped_detail: parts.flatMap((p) => Array.isArray(p?.skipped_detail) ? p.skipped_detail : []),
    source_id: (first as NativeResult).source_id ?? null,
    evidence_id: (first as NativeResult).evidence_id ?? null,
    chunks: parts.length,
    chunk_rows: chunkRows,
  };
}

// CF-247 s2169 Engine-EvidenceRefresh: an unchanged value read from a newer copy of the same registered address moves its evidence (evidence_refresh_v1
// receipts, never a fill); the chunks' counts add up, and the first refusal (the copy does not read back, another form, a held golden page) is kept
type EvidenceRefresh = { moved?: number; receipts?: unknown[]; closed?: number; refused?: string };
type VerifiedResult = { applied?: number; reason?: string; receipts?: unknown[]; native_result?: NativeResult; publication?: unknown; evidence_refresh?: EvidenceRefresh };

export function sumVerified(parts: VerifiedResult[], chunkRows: number) {
  const stop = parts.find((p) => stopsTheList(p));
  return {
    applied: parts.reduce((s, p) => s + Number(p?.applied ?? 0), 0),
    ...(stop ? { reason: stop.reason } : parts.every((p) => p?.reason) ? { reason: parts[parts.length - 1]?.reason } : {}),
    receipts: parts.flatMap((p) => Array.isArray(p?.receipts) ? p.receipts : []),
    native_result: sumNative(parts.map((p) => p?.native_result).filter((x): x is NativeResult => !!x), chunkRows),
    publication: parts.map((p) => p?.publication).filter((x) => x != null),
    evidence_refresh: (() => {
      const rs = parts.map((p) => p?.evidence_refresh).filter((x): x is EvidenceRefresh => !!x);
      const refused = rs.find((x) => typeof x.refused === "string" && x.refused !== "")?.refused;
      return { moved: rs.reduce((s, x) => s + Number(x.moved ?? 0), 0), receipts: rs.flatMap((x) => Array.isArray(x.receipts) ? x.receipts : []),
        closed: rs.reduce((s, x) => s + Number(x.closed ?? 0), 0), ...(refused ? { refused } : {}) };
    })(),
    chunks: parts.length,
    chunk_rows: chunkRows,
    per_chunk: parts.map((p) => ({ applied: Number(p?.applied ?? 0), ...(p?.reason ? { reason: p.reason } : {}) })),
  };
}
