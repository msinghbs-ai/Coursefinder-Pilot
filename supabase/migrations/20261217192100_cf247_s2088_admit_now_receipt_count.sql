-- CF-247 s2088 Admit now receipt counter (COORD-S1 release 81, 20 Dec 2026; S3-UniAdmit, a request's status counted examined rows as receipts).
-- Inside the approved Admit now item (permanent on-demand tool).
--   * public.admit_now_status_v1: a university's 'receipts' is now the receipts written, the sum over its fields of filled + replaced from the
--     unit's own per-field counts. What the unit examined stays visible as 'examined' (the stored admit_now_units.receipts, unchanged).
-- Status read only: no write path, table, setting, job or schedule change. G3 untouched. Nothing dropped or deleted. Spend: none.
-- Replaces: the status's 'receipts' taken from the unit's examined-row counter
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2088-admit-now-receipt-count-contract.spec.mjs; rolled-back database test supabase/tests/s2088_admit_now_receipt_count.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2088 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2088 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('public.admit_now_status_v1(uuid)'::regprocedure, 'd8baa594402252b727e6215b15b38ffe',
  array[$oa$                                          'receipts', u.receipts, 'chunks', u.chunks, 'failed_chunks', u.failed_chunks, 'last_error', u.last_error)$oa$],
  array[$na$                                          -- s2088 (COORD-S1 release 81): receipts written = filled + replaced over the unit's fields; what it examined is 'examined'
                                          'receipts', (select coalesce(sum(coalesce((u.counts->f->>'filled')::int, 0) + coalesce((u.counts->f->>'replaced')::int, 0)), 0)
                                                         from unnest(u.fields) f),
                                          'examined', u.receipts,
                                          'chunks', u.chunks, 'failed_chunks', u.failed_chunks, 'last_error', u.last_error)$na$]);

do $rb$
begin
  if strpos(pg_get_functiondef('public.admit_now_status_v1(uuid)'::regprocedure), $x$'examined', u.receipts,$x$) = 0 then
    raise exception 's2088 read-back: the status does not count receipts as filled + replaced'; end if;
end $rb$;
