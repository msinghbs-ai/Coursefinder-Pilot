// s1640 (COORD-20261205-121 (2)): a job's claim is kept alive while its items run. The Durable Object sent its heartbeat only at the start of
// each chunk, and a chunk runs every item it starts to the end; one slow item (a stalled model answer took 191 s on 5 Dec) let the 120 s claim
// lease lapse, and the next heartbeat stopped the job (STALE_CLAIM) with its other items unread. The keep-alive sends a heartbeat every
// HEARTBEAT_EVERY_MS while items run, hands each answer back (so a renewed claim is adopted before the next result), and reports a stop the
// platform asks for; the job stops after the item in hand.
export const HEARTBEAT_EVERY_MS = 30000;  // fixed: a lease timer (a quarter of the 120 s claim lease), a safety value, not an operational one

export type KeepAlive = { stopRequested(): boolean; beats(): number; end(): Promise<void> };

export function startKeepAlive(beat: () => Promise<any>, onAnswer: (answer: any) => void, everyMs: number = HEARTBEAT_EVERY_MS): KeepAlive {
  let live = true, stop = false, n = 0, wake: (() => void) | null = null;
  const nap = (ms: number) => new Promise<void>((resolve) => { const t = setTimeout(resolve, ms); wake = () => { clearTimeout(t); resolve() } });
  const loop = (async () => {
    while (live) {
      await nap(everyMs);
      if (!live) break;
      const a = await beat().catch(() => null);  // a lost heartbeat is retried at the next beat; the lease covers one miss
      n++;
      if (!live) break;
      if (a) onAnswer(a);
      if (a?.stop) { stop = true; break }
    }
  })();
  return { stopRequested: () => stop, beats: () => n, end: async () => { live = false; wake?.(); await loop } };
}
