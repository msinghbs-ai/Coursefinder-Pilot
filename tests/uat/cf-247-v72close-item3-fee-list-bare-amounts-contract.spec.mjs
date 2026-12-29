// Guards: CF-247 RULE 0.1 approval "v7.2 close: reader gaps and self-recovery" (Platform Admin, by name, in writing, 10 Dec 2026 07:52 AEDT), item 3: a registered fee list whose amount column header names the currency (fee_schedule_registrations.amount_header_quote with bare_amounts) reads bare amounts only when the reader found that header printed on the same stored document and it names the currency by the reader rule fees.schedule_currency_header_patterns (no foreign code); every other D-4 proof stays; and (COORD addition) public.svc_fee_schedule_apply, which it calls, no longer fails 42702 at its registration read; (COORD addition iii) the fees qualifier row rule proves a per-period fee by fees.period_patterns as D74 does, and the source agreement compares an annual admitted fee with a per-period list fee through periods_per_year (fees stay as printed).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const M = fs.readFileSync('supabase/migrations/20261214110200_cf247_v72close_fee_list_bare_amounts.sql', 'utf8')
const ETL = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

test('the apply keeps "$" as before and reads a bare amount only under the declared, printed, currency-naming header', () => {
  expect(M).toContain("if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '627c0b6028016934d387db40680877f1' then")
  expect(M).toContain("    ('[$][[:space:]]*'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))\n    -- v7.2 close item 3")
  expect(M).toContain("    or (v_hdr_ok and replace(x.quote,',','') ~ ('(^|[^0-9.])'||security.fee_amount_forms_rx_v1(x.printed_amount,fee_source.provider_id))))")
  expect(M).toContain("having count(distinct x->>'amount_header') = 1 and count(x->>'amount_header') = count(*))), false);")
  expect(M).toContain("and regexp_replace(btrim(p_printed), '\\s+', ' ', 'g') = regexp_replace(btrim(p_declared), '\\s+', ' ', 'g')")
  expect(M).toContain("security.reader_rule_v1(p_provider, 'fees', 'schedule_currency_header_patterns', null)")
  expect(M).toContain("and not coalesce(p_declared ~* security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words'), false)")
  // the D-4 checks before the amount are untouched (the CRICOS in the quote, the year context, the qualified source)
  expect(M).toContain("  where x.quote ~ ('\\m'||x.course_cricos||'\\M') and (replace(x.quote,',','') ~")
  expect(M).toContain("'amount_header',case when v_hdr_ok then reg.amount_header_quote end")
  // the header is set by a logged, reversible route; no registration is changed by the migration
  expect(M).toContain('create or replace function security.fee_schedule_registration_amount_header_set_v1(p_schedule text, p_header text, p_reason text)')
  expect(M.replace(/\$function\$[\s\S]*?\$function\$/g, '')).not.toMatch(/^\s*update pipeline\.fee_schedule_registrations/im)
  expect(M).toContain("'bareAmounts', case when r.bare_amounts then true end, 'amountHeader', r.amount_header_quote,")
})

test('COORD addition: the writer the verified apply calls no longer fails 42702 (its registration alias shadowed the loop variable r)', () => {
  expect(M).toContain("if md5(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) <> '8f8efc0ebc943498ec054629f69cd49f' then")
  expect(M).toContain("  select fr.* into v_reg from pipeline.fee_schedule_registrations fr where fr.schedule_key=p_schedule and fr.fee_year=p_fee_year")
  expect(M).toContain("if sqlstate = '42702' or sqlerrm not like 'no qualified fee schedule source for provider %' then")
})

test('the reader proves the header from the stored document itself (one line, or a header wrapped over up to three lines)', async () => {
  const { scheduleHeaderPrinted: f } = await import(pathToFileURL('supabase/functions/fee-schedule-etl/header.ts').href)
  expect(f(['A list', 'Year fee (CUR)/1.0 unit', '012345A | A course | 12,345'], 'Year fee (CUR)/1.0 unit')).toBe('Year fee (CUR)/1.0 unit')
  expect(f(['Year fee', '(CUR)/1.0 unit'], 'Year fee (CUR)/1.0 unit')).toBe('Year fee (CUR)/1.0 unit')
  expect(f(['Year fee (OTHER)'], 'Year fee (CUR)/1.0 unit')).toBeNull()
  expect(f(['x'], '')).toBeNull()
  expect(ETL).toContain('import { scheduleHeaderPrinted } from "./header.ts";')
  expect(ETL).toContain('const amountHeader = core ? (sc.amountHeader ? core.mapped.amount_header : null) : sc.amountHeader ? scheduleHeaderPrinted(scopeHeader ?? [...headingRows, ...pageRows], sc.amountHeader) : null;')  // s2017: the proven table's own header lines when the list is scoped
  // s1880 (PR C): the verified rows are built once and sent in chunks; each row still carries the header
  expect(ETL).toContain('? parsed.rows.map(({ raw, ...x }) => ({ ...x, quote: raw, ...(amountHeader ? { amount_header: amountHeader } : {}) }))')
  expect(Number(ETL.match(/const VERSION = "fee-schedule-etl-v0\.9\.(\d+)";/)?.[1])).toBeGreaterThanOrEqual(17)
})

test('COORD addition (iii): the qualifier proves a per-period fee as D74 does; the agreement compares annual and per-period fees through periods_per_year', () => {
  expect(M).toContain("or (security.fee_basis_family_v1(f.per_raw) is distinct from 'annual' and not coalesce(security.d74_fee_period_proved_v1(p_provider, f.per_raw, f.q, null), false))")
  expect(M).toContain("and coalesce(reg.periods_per_year,0)>0 and abs(f.amount-b.amount*reg.periods_per_year)<=1)),false)) agreed")
  expect(M).toContain("'6d5b4803d79928765d3ecae8e9a212ad'")
  expect(M).toContain("'481db74d9338ece5cc60d7202f63bb5b'")
})

test('COORD addition (B): the qualifier row rule proves the fee year with the reader job, as D74 does', () => {
  expect(M).toContain("security.d74_year_source_v2(p_provider, p_job, p_year, v_year_sources, f.q, f.url, f.t) is null then 'target_year_unproved'")
})
