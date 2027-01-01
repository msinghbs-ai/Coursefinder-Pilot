-- CF-247 s2392 CycleReceipt-ReplacedRow (named by COORD-S1, release 698, 1 Jan 2027 22:13, under the Platform Admin's answer of 26 Dec 2026, item 2; fault U3 of rehearsal 2, found by S2-UniAdmit 20:46; author lane S2-Build).
-- Generic engine: no university, country, address, amount or year.
--   When a run replaces a live fee, the old row is superseded in the same step. The receipt said "nothing was there before", and its way back only switched the new fee off: the course would then show none.
--   Now the receipt of such a write says replace, keeps the superseded rows under "before", names them (superseded_row_ids), and lists them under reverse.reactivate as the objects the
--   fee slot receipts hold (fee_id, amount, basis, currency and proof). It says reversible: false with the reason, because no governed route takes such a receipt back today; that route is ReceiptReverse-CycleFee (release 699, item 3). A fee of a year that has ended is kept under "before" but not promised back: the fee year gate lets no such fee become live again. A first fill, a row that was not made by this write, and every start keep the receipt they had.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule or value; earlier receipts are not changed. Spend: none.
-- Replaces: security.mdg_cycle_receipts_v1 (md5 6adff4c1), by three exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2392-cycle-receipt-replaced-row-contract.spec.mjs; rolled-back database test supabase/tests/s2392_cycle_receipt_replaced_row.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $edit$
declare
  d text := pg_get_functiondef('security.mdg_cycle_receipts_v1(uuid,uuid)'::regprocedure); n text; i integer;
  a text[] := array[
    $a$to_jsonb(f) j, f.created_at
      from pipeline.mdg_cycle_writes w join catalogue.course_fees f on f.id = w.row_id$a$,
    $a$to_jsonb(i), null::timestamptz$a$,
    $a$         || case when w.created_at >= now()$a$];
  b text[] := array[
    $b$to_jsonb(f) j, f.created_at, p.old  -- CF-247 s2392: the rows this same write superseded
      from pipeline.mdg_cycle_writes w join catalogue.course_fees f on f.id = w.row_id
      left join lateral (select jsonb_agg(jsonb_build_object('fee_id', o.id, 'amount', o.amount, 'currency_code', o.currency_code, 'basis', o.basis, 'fee_year', o.fee_year, 'source_id', o.source_id,
                                                             'evidence_id', o.evidence_id, 'source_fee_key', o.source_fee_key) order by o.fee_year desc nulls last, o.created_at desc) old
                           from catalogue.course_fees o where o.course_id = f.course_id and o.id <> f.id and o.status = 'superseded' and o.updated_at >= now()
                            and o.fee_type = f.fee_type and o.audience is not distinct from f.audience and o.campus_id is not distinct from f.campus_id) p on true$b$,
    $b$to_jsonb(i), null::timestamptz, null::jsonb$b$,
    $b$         || case when w.created_at >= now() and jsonb_array_length(w.old) > 0  -- CF-247 s2392
                 then jsonb_build_object('write', 'replace', 'before', w.old, 'reversible', false, 'not_reversible_why', 'no governed route takes back a fee replaced by a run', 'superseded_row_ids', jsonb_path_query_array(w.old, '$[*].fee_id'),
                                         'reverse', jsonb_build_object('status', 'inactive', 'reactivate',
                                           coalesce((select jsonb_agg(z) from jsonb_array_elements(w.old) z where (z->>'fee_year')::integer >= extract(year from now() at time zone 'Australia/Melbourne')), '[]'::jsonb)))
                 when w.created_at >= now()$b$];
begin
  if md5(d) is distinct from '6adff4c15f3a1d1ab2a1cd6b5d09068c' then raise exception 's2392 pre-flight: the live definition is not the one this change reads'; end if;
  n := d;
  for i in 1 .. 3 loop
    if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2392: place % is not found exactly once', i; end if;
    n := replace(n, a[i], b[i]);
  end loop;
  execute n;
  n := pg_get_functiondef('security.mdg_cycle_receipts_v1(uuid,uuid)'::regprocedure);
  for i in reverse 3 .. 1 loop n := replace(n, b[i], a[i]); end loop;
  if n is distinct from d then raise exception 's2392 read-back: more than the three places changed'; end if;
  if has_function_privilege('anon', 'security.mdg_cycle_receipts_v1(uuid,uuid)', 'execute') or has_function_privilege('authenticated', 'security.mdg_cycle_receipts_v1(uuid,uuid)', 'execute') then
    raise exception 's2392 read-back: open to a caller it should not be'; end if;
end $edit$;
