// s1643 (COORD-20261205-147 (2), S2-20261205-023): every item's object is signed before the job opens. One batch call per SIGN_BATCH paths, then
// one retry of each path the batch did not sign. Signing one path at a time dropped an item on any failure (7 items on 5 Dec, recorded later as
// missing) and ran a 1,168-item dispatch out of compute after the job had opened, leaving it open with no worker.
const SIGN_BATCH = 200;  // fixed: storage request size, a technical value
export type SignStore = {
  createSignedUrls(paths: string[], ttl: number): Promise<{ data: { path: string | null; signedUrl: string | null; error?: string | null }[] | null; error: unknown }>;
  createSignedUrl(path: string, ttl: number): Promise<{ data: { signedUrl: string } | null; error: unknown }>;
};
export async function signAll(store: SignStore, paths: string[], ttl: number): Promise<Map<string, string>> {
  const out = new Map<string, string>();
  const uniq = [...new Set(paths)];
  for (let i = 0; i < uniq.length; i += SIGN_BATCH) {
    const part = uniq.slice(i, i + SIGN_BATCH);
    const r = await store.createSignedUrls(part, ttl).catch(() => ({ data: null, error: "BATCH" }));
    for (const x of r.data || []) if (x?.path && x.signedUrl && !x.error) out.set(x.path, x.signedUrl);
  }
  for (const p of uniq) {
    if (out.has(p)) continue;
    const s = await store.createSignedUrl(p, ttl).catch(() => ({ data: null, error: "ONE" }));
    if (s.data?.signedUrl && !s.error) out.set(p, s.data.signedUrl);
  }
  return out;
}
