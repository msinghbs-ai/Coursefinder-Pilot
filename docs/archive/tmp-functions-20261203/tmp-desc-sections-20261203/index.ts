// TEMPORARY description-section survey (S1-Pilot-Descriptions chat, 3 Dec 2026 ~22:00 AEDT; start pack task 2).
// Not in git: live-only, READ-ONLY. Reads a provider's stored pilot course pages (pipeline.evidence_artifacts, tags au5/au10/au20-20261203)
// from the evidence bucket and returns, per page: the page's own meta/og description, its headings in order, and a text window after each
// candidate overview marker, so description-module markers can be designed from stored evidence at no Firecrawl cost.
// Writes nothing. One page at a time, at most 20 per call (RCA 3 Dec). Token hash only; token kept out of docs.
// Expires 8 Dec 2026 01:00 UTC. Delete with the pilot functions (S1 delete list).
import postgres from "npm:postgres@3.4.4";
import { createClient } from "jsr:@supabase/supabase-js@2";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });
const TOKEN_SHA = "e61d207fe133227622ec00522f576cf73cc09a1a76069ad138818ab9ad93d06a";
const EXPIRES = Date.parse("2026-12-08T01:00:00Z");
const TAGS = ["au5-20261203", "au10-20261203", "au20-20261203"];
const j = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { "content-type": "application/json" } });
const sha = async (s: string) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))).map((b) => b.toString(16).padStart(2, "0")).join("");
const ENT: Record<string, string> = { nbsp: " ", amp: "&", quot: '"', "#39": "'", apos: "'", rsquo: "'", lsquo: "'", ldquo: '"', rdquo: '"', ndash: "–", mdash: "—", lt: "<", gt: ">" };
const dec = (s: string) => s.replace(/&(#?[a-z0-9]+);/gi, (m, e: string) => ENT[e.toLowerCase()] ?? (/^#\d+$/.test(e) ? String.fromCharCode(Number(e.slice(1))) : m));
const flat = (s: string) => dec(s.replace(/<[^>]+>/g, " ")).replace(/\s+/g, " ").trim();

// text with line breaks at block ends (same shape as text-prep-v2) plus a heading list with offsets into that text
function prep(raw: string) {
  let s = raw.replace(/<(script|style|noscript|svg|template)\b[\s\S]*?<\/\1>/gi, " ");
  s = s.replace(/<h([1-4])\b[^>]*>([\s\S]*?)<\/h\1>/gi, (_m, l: string, inner: string) => `\n§H${l}§${flat(inner)}\n`);
  s = s.replace(/<br\s*\/?>/gi, "\n").replace(/<\/(p|div|li|tr|section|article|table|ul|ol|dt|dd|header|footer|nav)>/gi, "\n").replace(/<[^>]+>/g, " ");
  s = dec(s).replace(/[ \t]+/g, " ").replace(/ *\n */g, "\n").replace(/\n{2,}/g, "\n").trim();
  const heads: { level: number; text: string; at: number }[] = [];
  let out = "";
  for (const line of s.split("\n")) {
    const h = /^§H([1-4])§(.*)$/.exec(line);
    if (h) { heads.push({ level: Number(h[1]), text: h[2].slice(0, 90), at: out.length }); out += h[2] + "\n"; }
    else out += line + "\n";
  }
  return { text: out, heads };
}
const meta = (raw: string, re: RegExp) => { for (const m of raw.matchAll(/<meta\b[^>]*>/gi)) { if (re.test(m[0])) { const c = /\bcontent\s*=\s*("([^"]*)"|'([^']*)')/i.exec(m[0]); if (c) return dec(c[2] ?? c[3] ?? "").trim(); } } return null; };

Deno.serve(async (req) => {
  if (Date.now() > EXPIRES) return j({ error: "expired" }, 410);
  if ((await sha(req.headers.get("x-pilot-token") ?? "")) !== TOKEN_SHA) return j({ error: "forbidden" }, 403);
  const b: any = await req.json().catch(() => ({}));
  const lim = Math.min(Number(b.limit ?? 10), 20), off = Number(b.offset ?? 0);
  const after = Math.min(Number(b.after ?? 700), 3000);
  const rows: any[] = b.evidence_ids?.length
    ? await sql`select e.id, e.storage_path, e.content_hash, e.metadata->>'url' url, e.entity_id course_id, c.course_code, c.canonical_title
        from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id where e.id = any(${b.evidence_ids}::uuid[]) and e.storage_path like '%.html' limit ${lim}`
    : await sql`select e.id, e.storage_path, e.content_hash, e.metadata->>'url' url, e.entity_id course_id, c.course_code, c.canonical_title
        from pipeline.evidence_artifacts e join catalogue.courses c on c.id = e.entity_id
        where c.provider_id = ${b.provider_id} and e.metadata->>'pilot' = any(${TAGS}) and e.storage_path like '%.html'
          and coalesce(e.metadata->>'source_kind', '') not in ('fee_schedule', 'academic_calendar') and e.storage_path not like '%/schedules/%'
        order by md5(e.id::text) limit ${lim} offset ${off}`;
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const markers: RegExp[] = (b.markers ?? []).map((m: string) => new RegExp(m, "i"));
  const out = [];
  for (const r of rows) {
    const raw = await sb.storage.from("evidence").download(r.storage_path).then(async (x: any) => x.data ? await x.data.text() : "").catch(() => "");
    if (!raw) { out.push({ evidence_id: r.id, url: r.url, missing: true }); continue; }
    const body_sha = await sha(raw);
    const { text, heads } = prep(raw);
    const hits = markers.map((re, i) => {
      const h = heads.find((x) => re.test(x.text));
      if (!h) return { marker: i, found: false };
      const next = heads.find((x) => x.at > h.at && x.level <= Math.max(h.level, 2));
      const end = next ? next.at : Math.min(text.length, h.at + after);
      return { marker: i, found: true, heading: h.text, level: h.level, next_heading: next?.text ?? null, chars_to_next: next ? next.at - h.at : null, window: text.slice(h.at, Math.min(end, h.at + after)) };
    });
    out.push({ evidence_id: r.id, course_id: r.course_id, code: r.course_code, title: r.canonical_title, url: r.url, content_hash: r.content_hash, body_sha256: body_sha,
      meta_description: meta(raw, /\bname\s*=\s*["']description["']/i), og_description: meta(raw, /\bproperty\s*=\s*["']og:description["']/i),
      headings: b.headings === false ? undefined : heads.slice(0, Number(b.max_heads ?? 40)).map((h) => `${h.level}:${h.text}`), hits });
  }
  return j({ provider_id: b.provider_id ?? null, offset: off, n: out.length, rows: out });
});
