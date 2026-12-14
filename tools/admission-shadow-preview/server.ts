// Engine-AdmissionShadowPreview: local-only POST /v7.3/admission/preview adapter (PC-V73-20261214-15 step 2).
// Binds to the loopback interface only. The snapshot is fixed at start-up by the operator; a client cannot choose, change or upload one.
// Errors carry fixed codes and a request id only, never a raw message. No secret, database, network call out, job, timer or write.
// Run:  node --experimental-strip-types server.ts <snapshot.json> [port]
import { createServer, type IncomingMessage, type ServerResponse, type Server } from "node:http"
import { compare } from "./compare.ts"
import { randomUUID } from "node:crypto"
import { readFileSync } from "node:fs"
import { loadSnapshot, type LoadedSnapshot } from "./snapshot.ts"
import { preview, PreviewError, DECISION_VERSION } from "./preview.ts"

export const ROUTE = "/v7.3/admission/preview"
const STATUS: Record<string, number> = { INVALID_INPUT: 400, TOO_MANY_ITEMS: 413, PAYLOAD_TOO_LARGE: 413, UNSUPPORTED_MEDIA_TYPE: 415,
  NOT_FOUND: 404, METHOD_NOT_ALLOWED: 405, SNAPSHOT_MISMATCH: 409, CURSOR_STALE: 409, CANCELLED: 499, INTERNAL: 500 }

function send(res: ServerResponse, status: number, body: unknown, rid: string) {
  const s = JSON.stringify(body)
  res.writeHead(status, { "content-type": "application/json; charset=utf-8", "x-request-id": rid, "cache-control": "no-store", "x-content-type-options": "nosniff" })
  res.end(s)
}
const fail = (res: ServerResponse, code: string, rid: string) => send(res, STATUS[code] ?? 500, { error: code, request_id: rid }, rid)

export function handler(loaded: LoadedSnapshot) {
  return (req: IncomingMessage, res: ServerResponse) => {
    const rid = randomUUID()
    const url = (req.url || "").split("?")[0]
    if (url === ROUTE + "/health" && req.method === "GET")
      return send(res, 200, { version: DECISION_VERSION, snapshot_sha: loaded.sha, label: loaded.snapshot.label, scope: loaded.snapshot.scope, writes: 0 }, rid)
    const comparison = url === ROUTE + "/compare"
    if (url !== ROUTE && !comparison) return fail(res, "NOT_FOUND", rid)
    if (req.method !== "POST") return fail(res, "METHOD_NOT_ALLOWED", rid)
    if (!/^application\/json\b/i.test(String(req.headers["content-type"] || ""))) return fail(res, "UNSUPPORTED_MEDIA_TYPE", rid)
    const ac = new AbortController()
    res.on("close", () => { if (!res.writableEnded) ac.abort() })  // a client that goes away cancels the evaluation
    const chunks: Buffer[] = []; let n = 0, over = false
    req.on("data", (c: Buffer) => {
      if (over) return
      n += c.length
      if (n > loaded.settings.max_body_bytes) {
        over = true; chunks.length = 0
        res.setHeader("connection", "close"); fail(res, "PAYLOAD_TOO_LARGE", rid)
        res.on("finish", () => req.destroy())
      } else chunks.push(c)
    })
    req.on("end", () => {
      if (over) return
      let body: unknown
      try { body = JSON.parse(Buffer.concat(chunks).toString("utf8")) } catch { return fail(res, "INVALID_INPUT", rid) }
      try {
        const out = preview(loaded, body as any, { signal: ac.signal })
        if (out.cancelled === true) { if (!res.writableEnded) send(res, 499, out, rid); return }
        send(res, 200, comparison ? { ...out, comparison: compare(loaded.snapshot, out) } : out, rid)
      } catch (e) {
        fail(res, e instanceof PreviewError ? e.code : "INTERNAL", rid)
      }
    })
  }
}

export function start(loaded: LoadedSnapshot, port = 0): Promise<Server> {
  const srv = createServer(handler(loaded))
  return new Promise((ok) => srv.listen(port, "127.0.0.1", () => ok(srv)))  // fixed: loopback only, never another interface
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [file, port] = process.argv.slice(2)
  if (!file) { console.error("usage: server.ts <snapshot.json> [port]"); process.exit(2) }
  const loaded = loadSnapshot(JSON.parse(readFileSync(file, "utf8")))
  start(loaded, Number(port) || 8787).then((s) => {  // fixed: local development port
    const a = s.address() as { port: number }
    console.log(`admission preview on http://127.0.0.1:${a.port}${ROUTE} snapshot ${loaded.sha.slice(0, 12)} (${loaded.snapshot.label}); writes 0`)
  })
}
