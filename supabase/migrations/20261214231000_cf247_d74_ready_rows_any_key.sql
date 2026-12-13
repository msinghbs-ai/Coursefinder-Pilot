-- CF-247 PR O correction "ready rows across a re-key". Under PR O's approval by name (Platform Admin, 10 Dec 2026 21:13 AEDT, "correct your
-- mistakes and admit the data asap", relay 2509): a correctness fix to PR O's own function. Admin docs/platform/globaled-pim/v7.2/D74-READY-ROWS-FIRST.md.
--
-- Fault (found live 10 Dec 21:47 AEDT): security.d74_ready_rows_v1 counted only stored page proofs of the CURRENT inputs key. Any D74 release or
-- d74.* setting change re-keys every stored proof, so a job with proved rows waiting (La Trobe 163505bc: 104 ROW_VERIFIED) counted 0, was not
-- picked first, and so was never claimed and proved again under the new key.
-- Fix: the count is an ordering hint only (it admits nothing; the batch still proves under the current key before it writes), so it reads each
-- page's newest stored proof of the job and kind whatever its key. Same signature; p_key is kept and no longer narrows the count.
-- Guards: the live body is md5-checked first (read 10 Dec 2026 21:48 AEDT). G1: no new job. G2: nothing new. G3: untouched. Nothing dropped.
-- live md5 before: security.d74_ready_rows_v1 33d3c7b6751af22b8bf75dd691bcc288.
-- Replaces: security.d74_ready_rows_v1 (newest stored proof of each page, any inputs key); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $chk$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_ready_rows_v1(uuid,uuid,text,integer,text)'::regprocedure) <> '33d3c7b6751af22b8bf75dd691bcc288' then
    raise exception 'PR O fix: security.d74_ready_rows_v1 is not the expected live body';
  end if;
end
$chk$;

create or replace function security.d74_ready_rows_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text)
returns integer language sql stable security definer set search_path = '' as $fn$
  -- CF-247 PR O fix: each page's newest stored proof of the job and kind, whatever its inputs key (an ordering hint only; the batch proves under
  -- the current key before it writes)
  with newest as (
    select distinct on (c.evidence_id) c.evidence_id, c.proof_rows from pipeline.d74_proof_checkpoints c
     where c.job_id = p_job and c.kind = p_field and c.reporting_year = p_year
     order by c.evidence_id, c.proved_at desc)
  select count(*)::integer from newest c cross join lateral jsonb_array_elements(c.proof_rows) x
   where x->>'reason' in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
     and not exists (select from pipeline.d74_field_batches b join pipeline.d74_row_dispositions d on d.batch_id = b.id
                      where (b.reporting_year, b.field, b.provider_id) = (p_year, p_field, p_provider) and b.job_id = p_job
                        and d.evidence_id = c.evidence_id and d.row_number = (x->>'row_number')::bigint)
$fn$;
comment on function security.d74_ready_rows_v1(uuid, uuid, text, integer, text) is 'CF-247 PR O (fix): the proved rows (ROW_VERIFIED, ROW_SUPERSEDES) of a job and field, from the newest stored page proof of each page whatever its inputs key, that have no disposition yet; an ordering hint for the D74 pickers.';
