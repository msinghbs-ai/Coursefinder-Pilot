-- CF-247 s1982: fee proof equivalence, two refusals compare as equal (COORD-S1 #3410, option 2; Platform Admin 17 Dec 2026 12:32 standing approval).
-- The fault (17 Dec 12:22 AEDT): the fee gate (security.d74_proof_source_v1 -> security.d74_proof_equivalence_clean_v1, scope build) needs every fees
--   comparison on the reader build to be equal. One Monash job compared unequal on 21 rows where D74 refused QUOTE_NOT_ON_PAGE and the
--   container refused FIELD_ALREADY_FILLED: both refuse, same course, amount, quote and period. That one job held every university's fee candidates.
-- Change: security.d74_proof_compare_v1, fees branch only. A row is equal as before (same reason, course, amount, quote, period), or when BOTH proofs
--   refuse (a reason that is not an admitting one: ROW_VERIFIED, ROW_SUPERSEDES) for the same course. Both reasons stay recorded (d74_reason,
--   candidate_reason) and the new column equal_rule says which rule made it equal. Any row where either side admits still needs reason, course, amount,
--   quote and period to agree, so any difference in an admitted value, basis (period), year (the reason) or identity (course) still shuts the gate.
--   Existing fees rows that meet the both-refuse rule are re-marked equal with equal_rule 'both_refuse' (no other row changes).
-- Not changed: English, intakes, deadlines, durations; the gate; the writers; settings. No catalogue value.
-- Replaces: security.d74_proof_compare_v1 (live md5 6dd17d6f9d79c35676e178faf132927d; one guarded text edit).
-- Retires: nothing

alter table pipeline.d74_proof_equivalence add column if not exists equal_rule text;
comment on column pipeline.d74_proof_equivalence.equal_rule is 'CF-247 s1982: why a fees row is equal: same_outcome (reason and value agree) or both_refuse (both proofs refuse the same course; both reasons recorded); null before s1982 and for other fields.';

do $e$
declare d text := replace(pg_get_functiondef('security.d74_proof_compare_v1(uuid,uuid,text,integer)'::regprocedure), chr(13), '');
        a_old constant text := $o$    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'fees', p_year, coalesce(a.evidence_id, b.evidence_id), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,$o$;
        a_new constant text := $n$    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal, equal_rule)
    select p_provider, p_job, 'fees', p_year, coalesce(a.evidence_id, b.evidence_id), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,$n$;
        b_old constant text := $o$           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.amount is not distinct from b.amount
             and a.quote is not distinct from b.quote and a.period is not distinct from b.period
      from security.d74_fee_proofs_v2(p_provider, p_job, p_year) a$o$;
        b_new constant text := $n$           (a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.amount is not distinct from b.amount
             and a.quote is not distinct from b.quote and a.period is not distinct from b.period)
           -- s1982: both proofs refuse the same course (any reason that admits nothing): equal, both reasons recorded
           or (a.reason is not null and b.reason is not null and a.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and b.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
               and a.course_id is not distinct from b.course_id),
           case when a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.amount is not distinct from b.amount
                     and a.quote is not distinct from b.quote and a.period is not distinct from b.period then 'same_outcome'
                when a.reason is not null and b.reason is not null and a.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and b.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
                     and a.course_id is not distinct from b.course_id then 'both_refuse' end
      from security.d74_fee_proofs_v2(p_provider, p_job, p_year) a$n$;
begin
  if md5(pg_get_functiondef('security.d74_proof_compare_v1(uuid,uuid,text,integer)'::regprocedure)) <> '6dd17d6f9d79c35676e178faf132927d' then
    raise exception 's1982: security.d74_proof_compare_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1 then
    raise exception 's1982: anchor not found once';
  end if;
  execute replace(replace(d, a_old, a_new), b_old, b_new);
end $e$;

-- the fees rows already recorded that meet the both-refuse rule (the Monash 8992504a rows among them)
update pipeline.d74_proof_equivalence q set equal = true, equal_rule = 'both_refuse'
 where q.field = 'fees' and not q.equal and q.d74_reason is not null and q.candidate_reason is not null
   and q.d74_reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and q.candidate_reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
   and q.d74_value->>'course_id' is not distinct from q.candidate_value->>'course_id';

do $rb$
begin
  if pg_get_functiondef('security.d74_proof_compare_v1(uuid,uuid,text,integer)'::regprocedure) !~ 's1982: both proofs refuse' then raise exception 's1982 read-back: compare'; end if;
  if exists (select 1 from pipeline.d74_proof_equivalence q where q.field = 'fees' and not q.equal and q.d74_reason is not null and q.candidate_reason is not null
             and q.d74_reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and q.candidate_reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
             and q.d74_value->>'course_id' is not distinct from q.candidate_value->>'course_id') then raise exception 's1982 read-back: a both-refuse fees row is still unequal'; end if;
end $rb$;
