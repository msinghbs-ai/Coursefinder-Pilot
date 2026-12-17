-- CF-247 s2009 Engine-FieldScopedFingerprint (Platform Admin approval by name, 17 Dec 2026 23:13): a bounded changed-key rule for D74 row judgements
-- (PC-V743-AU53-04: no blanket re-judgement; PC-V743-AU53-10: preserve signed proof, no mass invalidation of the 25,559 intake keys).
-- Fault (measured live, Melbourne fees, jobs 69983e46 and ee0e42d8, 18 Dec 2026): D74's own proof was corrected (s2006) and now returns ROW_VERIFIED for
--   120886C and 121224M, but the rows were judged OFFICIAL_COURSE_BINDING_MISSING at 20:22 UTC. The judgement key is deliberately stable across D74 code
--   changes (s1957), so security.d74_row_unchanged_v1 says "unchanged" for 24 hours and the batch takes nothing (NO_STRUCTURED_FEE_ROWS): a corrected
--   verdict waits a day, and a stored refusal can hide a now-proved value.
-- Change:
--   1. security.d74_row_verdict_changed_v1(provider, field, year, evidence, row, reason): true only when the row's held judgement is a refusal and the
--      proof now verifies it (ROW_VERIFIED or ROW_SUPERSEDES). A refusal that stays a refusal, a verified row, or a row never judged is unchanged.
--   2. The four D74 batches (fees, English, English tests, intakes; guarded edits) take such a row beside the existing retry and recheck branches. The
--      writer, the validator, locks, receipts and the already-filled rule (admit_row_take) are unchanged; the batch records the new judgement, so the
--      branch fires once per change. No build key is declared or re-judged.
-- No catalogue value, job, schedule or spend.
-- Replaces: security.d74_fee_batch_v1 (9373d0cb5a0c8adc0c6aa219eb6400b7), security.d74_english_batch_v1 (c7c13fee663a989933e21973c9a06b83),
--   security.d74_english_test_batch_v1 (052a75975dcdeaf85bcdbb891cdd45f7), security.d74_intake_batch_v1 (564284a512b0b33a8f17ef7e9a6b373d), guarded edits
-- Retires: nothing
create or replace function security.d74_row_verdict_changed_v1(p_provider uuid, p_field text, p_year integer, p_evidence uuid, p_row bigint, p_reason text)
returns boolean language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2009: a held refusal that the current proof now verifies is a changed row (bounded: refusal to verified only)
  select p_reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and exists (
    select from pipeline.d74_row_judgements j
     where (j.provider_id, j.field, j.reporting_year, j.evidence_id, j.row_number) = (p_provider, p_field, p_year, p_evidence, p_row)
       and j.reason is not null and j.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES'))
$f$;
revoke all on function security.d74_row_verdict_changed_v1(uuid, text, integer, uuid, bigint, text) from public, anon, authenticated;
comment on function security.d74_row_verdict_changed_v1(uuid, text, integer, uuid, bigint, text) is 'CF-247 s2009: true when a row''s held D74 judgement is a refusal and the current proof verifies it; the bounded changed-key rule for D74 batches.';

do $e$
declare
  t record; d text; n int;
begin
  for t in select * from (values
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '9373d0cb5a0c8adc0c6aa219eb6400b7',
     $a$security.d74_row_retry_due_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or $a$,
     $b$security.d74_row_verdict_changed_v1(p_provider,'fees',p_year,p.evidence_id,p.row_number,p.reason) /* CF-247 s2009 */ or $b$),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'c7c13fee663a989933e21973c9a06b83',
     $a$security.d74_row_retry_due_v1(p_provider,p_job,'english',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or $a$,
     $b$security.d74_row_verdict_changed_v1(p_provider,'english',p_year,p.evidence_id,p.row_number,p.reason) /* CF-247 s2009 */ or $b$),
    ('security.d74_english_test_batch_v1(uuid,uuid,integer,integer)', '052a75975dcdeaf85bcdbb891cdd45f7',
     $a$security.d74_row_retry_due_v1(p_provider, p_job, 'english', p_year, p.evidence_id, p.row_number, p.course_id, p.quote) or $a$,
     $b$security.d74_row_verdict_changed_v1(p_provider, 'english', p_year, p.evidence_id, p.row_number, p.reason) /* CF-247 s2009 */ or $b$),
    ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)', '564284a512b0b33a8f17ef7e9a6b373d',
     $a$security.d74_row_retry_due_v1(p_provider,p_job,'intakes',p_year,v.evidence_id,v.row_number,v.course_id,v.quote) or $a$,
     $b$security.d74_row_verdict_changed_v1(p_provider,'intakes',p_year,v.evidence_id,v.row_number,v.reason) /* CF-247 s2009 */ or $b$)
  ) x(fn, want, anchor, added) loop
    d := replace(pg_get_functiondef(t.fn::regprocedure), chr(13), '');
    if md5(pg_get_functiondef(t.fn::regprocedure)) <> t.want then raise exception 's2009: % is not the expected body', t.fn; end if;
    n := (length(d) - length(replace(d, t.anchor, ''))) / length(t.anchor);
    if n <> 1 then raise exception 's2009: anchor in % found % times', t.fn, n; end if;
    execute replace(d, t.anchor, t.anchor || t.added);
  end loop;
end $e$;

-- read-back
do $r$
declare n int;
begin
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'security' and p.proname in ('d74_fee_batch_v1', 'd74_english_batch_v1', 'd74_english_test_batch_v1', 'd74_intake_batch_v1')
     and p.prosrc like '%d74_row_verdict_changed_v1(%/* CF-247 s2009 */ or %';
  if n <> 4 then raise exception 's2009 read-back: % of 4 batches carry the changed-verdict branch', n; end if;
end $r$;
