// Stream B reads the registered document itself. Redirects are checked before a second request.
import { robotsAllows } from "../coverage-sweep/extract.ts";
import { challengeMarker, pageIsEnglish } from "./page.ts";

export type ProviderDocument = { html: string; pdf?: Uint8Array; finalUrl: string };
type Request = (url: string, init: RequestInit) => Promise<Response>;

async function boundedBody(response: Response, limit: number): Promise<Uint8Array> {
  if (!response.body || Number(response.headers.get("content-length")) > limit) {
    await response.body?.cancel();
    throw new Error("DOCUMENT_SIZE");
  }
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let count = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      count += value.length;
      if (count > limit) {
        await reader.cancel();
        throw new Error("DOCUMENT_SIZE");
      }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(count);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  return bytes;
}

export async function readProviderDocument(start: string, hosts: string[], limit: number, timeout: number,
  redirects: number, userAgent: string, request: Request = fetch): Promise<ProviderDocument> {
  if (!Number.isSafeInteger(limit) || limit <= 0) throw new Error("DOCUMENT_SIZE_SETTING");
  const headers = { "user-agent": userAgent, "accept-language": "en-AU,en;q=0.9" };
  let url = new URL(start);
  const rules = new Map<string, string>();
  for (let hop = 0; hop <= redirects; hop++) {
    if (url.protocol !== "https:" || url.username || url.password || url.port ||
        !hosts.some(h => url.hostname === h || url.hostname.endsWith("." + h))) throw new Error("OFF_HOST_REDIRECT");
    const init: RequestInit = { headers, redirect: "manual", signal: AbortSignal.timeout(timeout) };
    if (!rules.has(url.origin)) {
      const r = await request(url.origin + "/robots.txt", init);
      if (!r.ok && r.status !== 404 && r.status !== 410) {
        await r.body?.cancel();
        throw new Error("ROBOTS_UNAVAILABLE");
      }
      const text = r.ok ? new TextDecoder().decode(await boundedBody(r, limit)) : "";
      if (!r.ok) await r.body?.cancel();
      if (challengeMarker(text)) throw new Error("ROBOTS_CHALLENGE");
      rules.set(url.origin, text);
    }
    if (!robotsAllows(rules.get(url.origin)!, url.pathname + url.search)) throw new Error("ROBOTS_DISALLOWED");
    const response = await request(url.href, { ...init, signal: AbortSignal.timeout(timeout) });
    const location = response.headers.get("location");
    if (response.status >= 300 && response.status < 400 && location) {
      await response.body?.cancel();
      url = new URL(location, url);
      continue;
    }
    if (!response.ok) { await response.body?.cancel(); throw new Error("DIRECT_HTTP_" + response.status); }
    const lang = response.headers.get("content-language");
    if (lang && !lang.split(",").some(l => /^en(?:-|$)/i.test(l.trim()))) {
      await response.body?.cancel(); throw new Error("NOT_ENGLISH");
    }
    const type = (response.headers.get("content-type") || "").toLowerCase();
    const bytes = await boundedBody(response, limit);
    if (new TextDecoder().decode(bytes.subarray(0, 5)) === "%PDF-") return { html: "", pdf: bytes, finalUrl: url.href };
    if (!type.includes("html")) throw new Error("DOCUMENT_TYPE");
    const html = new TextDecoder().decode(bytes);
    if (!html.trim()) throw new Error("EMPTY_DOCUMENT");
    if (challengeMarker(html)) throw new Error("DIRECT_CHALLENGE");
    if (!pageIsEnglish(html)) throw new Error("NOT_ENGLISH");
    return { html, finalUrl: url.href };
  }
  throw new Error("DIRECT_TOO_MANY_REDIRECTS");
}

export async function retainedDocumentBytes(blob: Blob, compressed: boolean, limit: number) {
  if (!Number.isSafeInteger(limit) || limit <= 0) throw new Error("DOCUMENT_SIZE_SETTING");
  const stream = compressed ? blob.stream().pipeThrough(new DecompressionStream("gzip")) : blob.stream();
  return await boundedBody(new Response(stream), limit);
}
