// TEMPORARY AU5 pilot report export (SS-Pilot chat, 3 Dec 2026). Read-only on catalogue; writes one CSV to evidence/pilot-au5/report/ and returns a 7-day signed link.
import { createClient } from "jsr:@supabase/supabase-js@2";
import postgres from "npm:postgres@3.4.4";
const sql = postgres(Deno.env.get("SUPABASE_DB_URL")!, { prepare: false, max: 2, idle_timeout: 20 });
const TOKEN_SHA = "28a0aade9132c5dd96d33694607a38b1e980b63fe1ea9336d05e820990e7a723";
const sha = async (s: string) => Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))).map((b) => b.toString(16).padStart(2, "0")).join("");
const csvCell = (v: unknown) => { const s = v === null || v === undefined ? "" : String(v); return /[",\n\r]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; };

Deno.serve(async (req) => {
  if ((await sha(req.headers.get("x-pilot-token") ?? "")) !== TOKEN_SHA) return new Response("forbidden", { status: 403 });
  const rows = await sql`
with pv(pid, uni) as (values ('68022bdf-43e8-44b3-ac14-e9eed9f71e83'::uuid,'The University of Sydney'),('de2201a1-69ee-40ff-b6aa-0e54e535e6c0'::uuid,'Adelaide University'),('188103a5-1aba-4f99-bd3e-0416659086d3'::uuid,'Macquarie University'),('9d22a19e-c3f7-4012-b738-17bc0b481e7f'::uuid,'UTS'),('349da14b-66b1-4c57-9dfd-6f9c36412432'::uuid,'Swinburne')),
c as (select co.id, co.course_code, co.display_title, pv.uni from catalogue.courses co join pv on pv.pid=co.provider_id where co.lifecycle_status='active'),
ev as (select distinct on (e.entity_id) e.id ev_id, e.entity_id course_id, e.created_at, e.metadata m from pipeline.evidence_artifacts e where e.metadata->>'pilot'='au5-20261203' order by e.entity_id, e.created_at desc),
nf as (select distinct on (f.course_id) f.course_id, f.amount, f.status, f.id from catalogue.course_fees f where f.source_fee_key like '%:au5' order by f.course_id, (f.status='active') desc, f.created_at desc),
oxx as (select distinct on (f.course_id) f.course_id, f.amount, f.fee_year, f.status from catalogue.course_fees f where f.fee_type='provider_current_tuition' and f.source_fee_key not like '%:au5' and f.status in ('superseded','active') and f.fee_year=2027 order by f.course_id, f.updated_at desc),
oyy26 as (select distinct on (f.course_id) f.course_id, f.amount from catalogue.course_fees f where f.fee_type='provider_current_tuition' and f.status='active' and f.fee_year=2026 order by f.course_id, f.updated_at desc),
lk as (select l.course_id, l.url, l.label, l.created_at from catalogue.course_links l where l.link_type='official_course' and l.status='active' and l.is_primary),
it as (select i.course_id, string_agg(coalesce(to_char(i.start_date,'DD Mon YYYY'), i.intake_label), '; ' order by i.start_date nulls last, i.intake_label) added from catalogue.course_intakes i where i.source_intake_key like '%:au5:%' group by 1)
select c.uni, c.course_code, c.display_title,
  case when ev.ev_id is null then 'No' else 'Yes' end captured,
  to_char(ev.created_at at time zone 'Australia/Melbourne','DD Mon YYYY HH24:MI') captured_at,
  coalesce(ev.m->>'final_url', ev.m->>'url') page_url,
  ev.m->>'status' page_status, ev.m->>'page_title' page_title,
  case ev.m->>'recipe' when 'uts_cookie' then 'Choose International Student on the page' when 'sydney_ls' then 'Showing information for > Change > International' when 'mq_click' then 'Choose International student' when 'swinburne_actions' then 'Change > I am an international student > Apply > Fees tab' when 'adelaide_int' then 'URL is the 2027 international page' end how_to_view_international,
  case when ev.m->'page_cricos' ? c.course_code then 'CRICOS code on page' when ev.ev_id is not null then 'Title only' end identity_proof,
  ev.m->'parsed'->'fee'->>'amount' page_fee_2027, ev.m->'parsed'->'fee'->>'basis' page_fee_basis, left(ev.m->'parsed'->'fee'->>'quote', 200) page_fee_quote,
  oxx.amount previous_2027_fee, oyy26.amount active_2026_fee,
  nf.amount admitted_fee, case nf.status when 'active' then 'Admitted' when 'unverified' then 'Held in Layer 4 (title-only identity)' end fee_outcome,
  case when nf.id is null and ev.ev_id is not null then case when (ev.m->>'status')::int<>200 then 'Page not found' when not coalesce((ev.m->'parsed'->>'intlView')::boolean,false) then 'International view not proven' when ev.m->'parsed'->'fee'->>'amount' is null then 'No fee on page' when (ev.m->'parsed'->'fee'->>'year')::int is distinct from 2027 then 'Fee not marked 2027' when oxx.amount = (ev.m->'parsed'->'fee'->>'amount')::numeric then 'Same as existing 2027 fee (re-verified)' else 'Not admitted (check)' end when ev.ev_id is null then 'No page found yet' end fee_note,
  lk.url official_link_now, case when lk.created_at > now()-interval '6 hours' then 'New' when lk.url is not null then 'Existing (re-verified if captured)' end link_status,
  it.added intakes_added, ev.ev_id evidence_id
from c left join ev on ev.course_id=c.id left join nf on nf.course_id=c.id left join oxx on oxx.course_id=c.id left join oyy26 on oyy26.course_id=c.id left join lk on lk.course_id=c.id left join it on it.course_id=c.id
order by c.uni, c.display_title`;
  const cols = Object.keys(rows[0] ?? {});
  const csv = "﻿" + [cols.join(","), ...rows.map((r: any) => cols.map((k) => csvCell(r[k])).join(","))].join("\r\n");
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const path = `pilot-au5/report/au5-report-${new Date().toISOString().replace(/[:.]/g, "-")}.csv`;
  const up = await sb.storage.from("evidence").upload(path, new Blob([csv], { type: "text/csv" }), { upsert: true });
  const { data: signed } = await sb.storage.from("evidence").createSignedUrl(path, 7 * 24 * 3600);
  return new Response(JSON.stringify({ rows: rows.length, path, error: up.error?.message ?? null, url: signed?.signedUrl }), { headers: { "content-type": "application/json" } });
});
