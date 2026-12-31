// Guards: COORD-S1 release 569 section 2 (AdmitNow-FeePageByExactTitle, 31 Dec 2026): the fee writer takes a declared fee page that prints no register code of any course, when the one identity
// check names the very course whose bound page the address belongs to, by the university's own code or its exact, unique name. A page that prints another course's code stays refused; a fee
// taken this way is held for every answer of the level check but OK; every other page is judged as before.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217231002_cf247_s2340_fee_page_by_exact_title.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = ['by_exact_title', 'write', 'repeat'].map((f) => fs.readFileSync(`supabase/tests/s2340_fee_page_${f}.sql`, 'utf8')).join('\n')
const part = (from, to) => { const i = code.indexOf(from); const j = code.indexOf(to, i); expect(i).toBeGreaterThan(-1); expect(j).toBeGreaterThan(i); return code.slice(i, j) }
const named = part('create function security.fee_view_named_course_v1', '$function$;')
const view = part('CREATE OR REPLACE FUNCTION security.field_view_bound_course_v1', '$function$;')
const writer = part('CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1', '$function$;')

test('the page prints no register code: the reading, the signed text of the same bytes and its words are each asked; no text or no register gives no answer', () => {
  for (const k of ['coalesce(cardinality(v_schemes), 0) = 0 then return null',
    "nullif(btrim(coalesce(security.read_register_code_v1(p_provider, p_output), '')), '') is not null then return null",
    "coalesce(jsonb_typeof(v_list), 'null') <> 'null' and v_list <> '[]'::jsonb then return null",
    "r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = v_hash", 'i.result_reader_version = r.reader_version and i.fenced',
    "regexp_split_to_table(upper(v_text ->> 'text'), '[^A-Z0-9]+') w where length(w) >= 6",
    "nullif(btrim(coalesce(v_text ->> 'text', '')), '') is null then return null", "lower(x ->> 'kind') = any (v_schemes)) then return null",
    'from catalogue.course_registrations cr where cr.scheme = any (v_schemes) and cr.registration_code = any (v_words)']) expect(named).toContain(k)
})

test('the course comes from the one identity check, by own code or exact name only', () => {
  expect(named).toContain('from security.course_identity_outcome_v2(p_provider, p_evidence) i limit 1')
  expect(named).toContain("o.outcome is distinct from 'matched' or o.course_id is null or coalesce(o.step, 0) not in (2, 3) then return null")
  expect(named).not.toMatch(/similarity|levenshtein|like '%|cricos/i)
})

test('the address must belong to one course, and to the very course the page names; fees only; a printed code goes the old way', () => {
  expect(view).toContain("if p_module = 'fees' then v_named := security.fee_view_named_course_v1(v_prov, p_evidence, p_output); end if;")
  expect(view).toContain("and (upper(coalesce(p_output ->> 'cricos', '')) = upper(btrim(c.course_code)) or v_named is not null)")
  expect(view).toContain('if coalesce(cardinality(v_hits), 0) <> 1 then return null; end if;')
  expect(view).toContain('if v_named is not null and v_hits[1] is distinct from v_named then return null; end if;')
  expect(view).toContain('else security.intake_read_names_course_v1(g.course_id, c.course_code, p_output, g.url) end;')
})

test('the writer: the name proof counts only on that page; it is held for every level answer but OK; the others as before', () => {
  expect(writer).toContain("when idn.id_step > 1 and r.evidence_id is distinct from g.bound_evidence_id and not nm.by_name then 'IDENTITY_REFUSED:name_proof_not_on_bound_page' end id_block")
  // a copy other than the bound page reaches the writer only through the view function; with no register code read, only by the named course
  expect(writer).toContain("select g1.course_id, g1.evidence_id, g1.url\n                       from (select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) cid) vw")
  expect(writer).toContain("coalesce(idn.id_step > 1, false) and r.evidence_id is distinct from g.bound_evidence_id")
  expect(writer).toContain("and nullif(btrim(coalesce(security.read_register_code_v1(c.provider_id, r.output), '')), '') is null by_name) nm")
  expect(writer).toContain("coalesce(k0.level_reason = 'FEE_OUTSIDE_LEVEL_BAND', false) or (k0.by_name and k0.level_reason is distinct from 'OK') off_level")
  expect(writer).toContain("when k.off_level then coalesce(k.level_reason, 'FEE_LEVEL_BAND_MISSING')")
  for (const k of ["'MAPPING_VERSION_NOT_ACTIVE'", "'TYPED_HELD'", "'IDENTITY_HELD:identity_names_another_course'", 'security.page_audience_outcome_v1(b.provider_id, b.bound_evidence_id) aud',
    'where k.id_block is null and k.map_ok and k.no_offer is null and k.typed_ok and not k.off_level and']) expect(writer).toContain(k)
})

test('housekeeping: pre-flight on each definition read, read-back, no catalogue value, nothing dropped, G3 untouched, the source approval is not touched', () => {
  for (const k of ["'2946c85769cfa556ec7d9620f4eb9903'", "'3fd32490511783044be8c133f1c402b9'", "'2970453732e470e2f4e64b1bd67006aa'", "raise exception 's2340 read-back:"]) expect(code).toContain(k)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(code).not.toMatch(/https?:\/\/[a-z]|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b20[0-9]{2}\b/i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate|alter)\b/im)
  expect(code).not.toMatch(/create (or replace )?function (public|api)\.|website_v2_|zoho_edge|website_edge|website_api_v2|enrichment_source_gates|pg_temp|temp(orary)? table/i)
})

test('the rolled-back test covers the naming, each refusal by plant, the unapproved source, the write and its repeat', () => {
  for (const k of ["'code read', 'code list', 'own code read', 'not international', 'no fee', 'another job', 'text list', 'text word', 'text word far', 'own word', 'no text', 'two courses', 'another course'",
    "if n_ref <> 39 then", 'held:source_not_approved', "h->>'reason' = 'FEE_LEVEL_BAND_MISSING'", "jsonb_build_object('unchanged', 5)", 'CF-DBTEST-PASSED s2340']) expect(DBT).toContain(k)
})
