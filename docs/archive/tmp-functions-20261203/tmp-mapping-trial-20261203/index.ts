// TEMPORARY mapping trial (SS-Pilot chat, 3 Dec 2026 18:20 AEDT; Platform Admin direction 18:03: author mappings for all providers for S1 to load).
// Not in git: live-only, read-only. Runs S1's own fields-v1 readers (ondemand.ts, byte-for-byte copy of main afe01945,
// sha256 997c2311… plus the SS-Pilot D11 proposal (year_context; session and month intake kinds) and D13 (fee year from the page)) over a provider's stored pilot pages with a draft mapping, and returns the result next to the pilot's parse.
// Writes nothing. Same token as tmp-au5-capture-20261203; expires with it. Delete with the pilot functions (S1 delete list).
import postgres from "npm:postgres@3.4.4";
import { createClient } from "jsr:@supabase/supabase-js@2";
import { plainText, readFields } from "./ondemand.ts";

const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 3, idle_timeout: 20 });
const TOKEN_SHA = "28a0aade9132c5dd96d33694607a38b1e980b63fe1ea9336d05e820990e7a723";
const EXPIRES = Date.parse("2026-12-08T01:00:00Z");
const j = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { "content-type": "application/json" } });
const sha = async (s: string) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))).map((b) => b.toString(16).padStart(2, "0")).join("");

Deno.serve(async (req) => {
  if (Date.now() > EXPIRES) return j({ error: "expired" }, 410);
  if ((await sha(req.headers.get("x-pilot-token") ?? "")) !== TOKEN_SHA) return j({ error: "forbidden" }, 403);
  const b: any = await req.json().catch(() => ({}));
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const lim = Math.min(Number(b.limit ?? 10), 20), off = Number(b.offset ?? 0), yr = Number(b.year ?? 2027);
  const rows: any[] = await sql`select e.id, e.storage_path, e.metadata->>'url' url, c.course_code, e.metadata->'parsed' parsed
    from pipeline.evidence_artifacts e join catalogue.courses c on c.id = e.entity_id
    where c.provider_id = ${b.provider_id} and e.metadata->>'pilot' is not null and e.storage_path like '%.html'
      and coalesce(e.metadata->>'source_kind', '') not in ('fee_schedule', 'academic_calendar') and e.storage_path not like '%/schedules/%'
    order by e.id limit ${lim} offset ${off}`;
  const kw: RegExp[] = (b.windows ?? []).map((w: string) => new RegExp(w, "gi"));
  const out = [];
  for (const r of rows) {  // one page at a time: keeps CPU per request low (RCA 3 Dec)
    const raw = await sb.storage.from("evidence").download(r.storage_path).then(async (x: any) => x.data ? await x.data.text() : "").catch(() => "");
    const text = raw ? plainText(raw) : "";
    const f: any = raw ? readFields(text, b.mapping ?? {}, yr, r.url, raw) : { missing: true };
    const win: string[] = [];
    for (const re of kw) { let n = 0; for (const m of text.matchAll(re)) { win.push(text.slice(Math.max(0, m.index! - (b.before ?? 60)), m.index! + (b.after ?? 240))); if (++n >= (b.per ?? 1)) break; } }
    out.push({ code: r.course_code, url: r.url, fee: f.fee?.amount ?? null, fs: f.fee_status ?? null, fyb: f.fee?.year_basis ?? null, fyq: f.fee?.year_quote ?? null, is: f.intake_status ?? null, tp: f.text_prep ?? null, intl: f.international_view ?? null,
      cricos: f.cricos_codes ?? [], intakes: (f.intakes ?? []).map((x: any) => `${x.period}|${x.campus}|${x.date ?? ""}|${x.year ?? ""}|${x.kind ?? ""}${x.year_basis ? "|page" : ""}`), ielts: f.ielts?.overall ?? null,
      pilot_fee: r.parsed?.fee?.amount ?? null, pilot_intakes: (r.parsed?.intakes ?? []).map((x: any) => `${x.label}|${x.location ?? ""}|${x.year ?? ""}`), win });
  }
  return j({ provider_id: b.provider_id, offset: off, n: out.length, rows: out });
});
