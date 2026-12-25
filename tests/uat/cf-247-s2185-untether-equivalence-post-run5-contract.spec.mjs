// Guards: CF-247 s2185 Untether-Equivalence (COORD-S1 releases 196 §1, 197 §1, 200 §3 to §5, 201 §2, §3 and §5; acceptance cases T08, T14, T17, T18, T19, T20): the post-run-5 change set in one migration: scale maximum left to a person, Admit now campus and withdrawn copy holds, the queue rebuild acknowledges its revisions, the fee read-back judges the headline and D74 the basis, an unproved year keeps an absence class, and the country's currency and registers come from its configuration
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217223000_cf247_s2185_untether_equivalence_post_run5.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2185_untether_equivalence_post_run5.sql', 'utf8')
const fn = (sig) => {
  const i = code.indexOf(`CREATE OR REPLACE FUNCTION security.${sig}(`)
  expect(i, sig).toBeGreaterThan(-1)
  return code.slice(i, code.indexOf('$function$\n;', i))
}

test('pre-flight: each replaced definition is the text read live, or the migration stops', () => {
  for (const [sig, md5] of [
    ['aer_matrix_machine_exclusions_v1(uuid)', '969e88394398c025d30c2e66fec3dfbe'],
    ['reader_job_admit_intakes_v1(uuid,jsonb)', 'dc8add9ae5d8ac7baaad49bd8d4a61f4'],
    ['native_fee_admit_v1(jsonb,jsonb,text)', '2692f4f46de428cec5ca517d03ba1472'],
    ['search_refresh_requested_v1()', '6f3e46a79363d48ec13b9567de151429'],
    ['fee_readback_v2(uuid)', 'efa700d3b797ac93ccf5911195a85353'],
    ['d74_fee_proofs_v2(uuid,uuid,integer)', 'b2366c7fefa73908ece6073b7e141f11'],
    ['d74_intake_proofs_v1(uuid,uuid,integer)', '4edce7d54b3d64784556896f1bf539f4'],
    ['d74_course_pages_v1(uuid,uuid)', '2d815cba8c74c9a48b3a7979830688e2'],
    ['d74_fee_batch_v1(uuid,uuid,integer,integer)', '782545143d97df80378233a89036d084'],
    ['gap_decide_v1(uuid,text,integer,jsonb)', 'b45905bd83540385674801a1796f1006'],
  ]) expect(code).toContain(`md5(pg_get_functiondef('security.${sig}'::regprocedure)) <> '${md5}'`)
  expect(code.match(/CREATE OR REPLACE FUNCTION/g)).toHaveLength(10)
})

test('T08: a minimum above its scale\'s highest value is left to a person; the setting is registered empty (G2: label, unit, used_by)', () => {
  expect(fn('aer_matrix_machine_exclusions_v1').match(/then 'scale_out_of_range'/g)).toHaveLength(2)
  expect(code).toContain("security.toolset_setting('pipeline', 'entry.scale_max')")
  expect(code).toMatch(/values \('pipeline', 'entry\.scale_max', 'Highest possible value of each grade scale',[\s\S]*?'list', '\[\]'::jsonb, null, null, 'scale=value'[\s\S]*?'security\.aer_matrix_machine_exclusions_v1'\)/)
})

test('T14: Admit now places a campus as D74 does and holds what it cannot place or what was withdrawn from the same copy; the fee writer reads the withdrawal receipt', () => {
  const intakes = fn('reader_job_admit_intakes_v1')
  expect(intakes.match(/v_campus := security\.intake_named_campus_v1\(r\.provider_id, r\.campus\);/g)).toHaveLength(2)
  expect(intakes).not.toContain('lower(cp.name) = lower(r.campus)')
  expect(intakes).toContain("'reason', 'campus_unproved'")
  expect(intakes).toContain("w.status = 'withdrawn' and w.start_date = r.d and w.evidence_id = r.evidence_id")
  const fees = fn('native_fee_admit_v1')
  expect(fees).toContain("v.area = 'fees' and v.action = 'value_withdraw' and v.target = w.id::text")
  expect(fees).toContain("v.detail #>> '{before,evidence_id}' = r->>'evidence_id'")
  expect(code).toContain('create function security.intake_named_campus_v1(p_provider uuid, p_name text)')
})

test('T17: the queue rebuild acknowledges the revisions pending before it, and only those with a document', () => {
  const q = fn('search_refresh_requested_v1')
  expect(q.indexOf("where v.state = 'pending' and v.projection_contract = 'courses'")).toBeLessThan(q.indexOf('r := search.refresh_course_documents_v3(true);'))
  expect(q.indexOf('r := search.refresh_course_documents_v3(true);')).toBeLessThan(q.indexOf('perform security.refresh_revision_ack_v1('))
  expect(q).toContain('from search.course_documents doc where doc.course_id = (d->>\'c\')::uuid) dm on true')
})

test('T18: the read-back judges each consumer\'s headline; D74 fills the same amount only with the same basis and currency (C44 kept)', () => {
  const rb = fn('fee_readback_v2')
  expect(rb).toContain("v_web := v_web and security.fee_headline_current_v1(f.course_id, f.fee_year, w #> '{item,tuition}');")
  expect(rb).toContain("v_zoho := v_zoho and security.fee_headline_current_v1(f.course_id, f.fee_year, z #> '{item,tuition}');")
  const pr = fn('d74_fee_proofs_v2')
  expect(pr).toContain('row.amount=f.amount and trim(row.currency_code)=(select security.provider_country_currency_v1(p_provider))')
  expect(pr).toContain('security.course_under_a_year_v1(f.course_id)')
  expect(pr).toContain("or trim(row.currency_code)<>(select security.provider_country_currency_v1(p_provider)))) then 'FEE_BASIS_CONFLICT'")
})

test('T19: a pair whose read is already done closes with not_published_for_year', () => {
  expect(fn('gap_decide_v1')).toContain("if v_action = 'queue_read' and v_current then v_action := 'closed'; v_class := coalesce(v_class, 'not_published_for_year'); end if;")
})

test('T20: currency and registers from the country\'s active configuration row; no AUD or AU literal left; COUNTRY_NOT_CONFIGURED registered', () => {
  for (const sig of ['native_fee_admit_v1', 'd74_fee_batch_v1', 'd74_course_pages_v1', 'd74_fee_proofs_v2', 'd74_intake_proofs_v1']) {
    expect(fn(sig).replace(/AUD_VALUE_NOT_IN_QUOTE|AUD markers/g, '')).not.toMatch(/'AUD'|'AU'/)
  }
  expect(fn('d74_fee_batch_v1').match(/'currency_code',security\.provider_country_currency_v1\(p_provider\)/g)).toHaveLength(5)
  expect(fn('d74_course_pages_v1')).toContain('lower(cr.scheme)=any(scope.registers)')
  expect(fn('native_fee_admit_v1')).toContain("if v_cur is null then\n          v_res := jsonb_build_object('outcome', 'held', 'reason', 'COUNTRY_NOT_CONFIGURED');")
  for (const sig of ['d74_fee_proofs_v2', 'd74_intake_proofs_v1']) expect(fn(sig)).toContain("is null then 'COUNTRY_NOT_CONFIGURED'")
  expect(code).toContain('join pipeline.coverage_admission_countries a on a.country_id = p.country_id and a.active')
  expect(code).toMatch(/insert into pipeline\.admission_reason_catalogue[\s\S]*?'COUNTRY_NOT_CONFIGURED'/)
})

test('housekeeping; no catalogue value; G3 untouched; nothing deleted; no temporary objects; the rolled-back test covers each change', () => {
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|schema)\b|\btruncate\b|create\s+temp|pg_temp/i)
  expect(code).not.toMatch(/website_v2_(?!fee_basis\(r\.basis\))|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|'\d{4}-\d{2}-\d{2}'/i)  // RULE 0 §5
  for (const k of ['(a)', '(b)', '(c)', '(d)', '(e)', '(f)', '(g)']) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED")
})
