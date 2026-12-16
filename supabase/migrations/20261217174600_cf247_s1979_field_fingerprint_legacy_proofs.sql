-- CF-247 s1979: field-level fingerprint correction for proofs made before field fingerprints (Platform Admin 17 Dec 2026 07:32, P0 rapid delivery
--   item 3: "Complete the field-level fingerprint correction"; PC-PR-DELIVERY-20261217-01; COORD-S1 08:16 item 3).
-- The fault, measured live 17 Dec 08:45: 18,777 parked bulk-admit rows wait on rules_changed (English 11,295 in 805 jobs, fees 7,482 in 414 jobs).
--   Of those 1,219 jobs, 1,215 have readings whose proof carries only the whole-snapshot fingerprint (rules_sha, no field_shas): a change to ANY
--   field's rules at the university (or to a shared list another field reads) since the read makes the proof of EVERY field look changed.
--   Every one of these jobs still has its own dispatched proof snapshot (reader_dispatch_queue.body.settings.proof[provider]).
-- Change: security.d74_proof_source_v1. When a job's proof fingerprint is not accepted, and it is the whole-snapshot fingerprint of the snapshot the
--   job was dispatched with (that snapshot's rules_sha equals it), the field's own fingerprint is taken from that snapshot with the same function the
--   proof snapshot uses (security.d74_field_shas_v1). The proof stands only when that field fingerprint is one accepted now for the field; every later
--   check (active mapping, the bulk modules' fail-closed rule, proof equivalence on the reader build and that field fingerprint) is unchanged.
--   A snapshot of an older shape, a different snapshot, or a field whose own rules changed still gives rules_changed: the row stays parked for the
--   stored-only re-proof. Nothing is admitted here; the bulk route offers the rows again on its own re-check (they are set due now, below).
-- Expected yield, measured read-only on the 8 universities with most parked rows (10,468 rows, 435 jobs): every job's snapshot is kept and its field
--   fingerprint derives, but only 62 English rows (3 jobs) carry a field fingerprint accepted now; the rest changed for real (or were proved on an
--   older snapshot shape) and need the stored-only re-proof on current rules. This change removes the false rules_changed; it does not replace that re-proof.
-- Not changed: the gate's other reasons, the writers, the validator, any setting, cron or queue. No catalogue value.
-- Replaces: security.d74_proof_source_v1 (live md5 8249551391a48cfcf6761c99daeaf2ba; one guarded text edit).
-- Retires: nothing

do $e$
declare d text := replace(pg_get_functiondef('security.d74_proof_source_v1(uuid,uuid,text,integer)'::regprocedure), chr(13), '');
        a_old constant text := $o$declare k jsonb; cur text;$o$;
        a_new constant text := $n$declare k jsonb; cur text; v_field_sha text;$n$;
        b_old constant text := $o$  if cur is null or not coalesce(security.d74_current_shas_v1(p_provider, p_year)->p_field ? cur, false) then return 'rules_changed'; end if;$o$;
        b_new constant text := $n$  -- s1979: a proof made before field fingerprints carries the whole snapshot's; its field's own fingerprint is read from the snapshot the job was
  -- dispatched with (only when that snapshot is the one the proof names), and stands only when it is accepted for the field now
  if cur is not null and not coalesce(security.d74_current_shas_v1(p_provider, p_year)->p_field ? cur, false) then
    select security.d74_field_shas_v1(q.body->'settings'->'proof'->(p_provider::text))->>p_field into v_field_sha
      from pipeline.reader_dispatch_queue q
     where q.job_id = p_job and q.body->'settings'->'proof'->(p_provider::text)->>'rules_sha' = cur limit 1;
    if v_field_sha is not null and coalesce(security.d74_current_shas_v1(p_provider, p_year)->p_field ? v_field_sha, false) then cur := v_field_sha; end if;
  end if;
  if cur is null or not coalesce(security.d74_current_shas_v1(p_provider, p_year)->p_field ? cur, false) then return 'rules_changed'; end if;$n$;
begin
  if md5(pg_get_functiondef('security.d74_proof_source_v1(uuid,uuid,text,integer)'::regprocedure)) <> '8249551391a48cfcf6761c99daeaf2ba' then
    raise exception 's1979: security.d74_proof_source_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1 then
    raise exception 's1979: anchor not found once';
  end if;
  execute replace(replace(d, a_old, a_new), b_old, b_new);
end $e$;

-- the parked rows that waited on a changed fingerprint are re-checked on the next bulk-admit runs (bounded by bulk_admit.reoffer_per_tick)
update pipeline.bulk_admit_skipped s set next_check_at = now()
 where s.offered_at is null and s.reason = 'rules_changed' and coalesce(s.next_check_at, '-infinity') > now();

do $rb$
begin
  if pg_get_functiondef('security.d74_proof_source_v1(uuid,uuid,text,integer)'::regprocedure) !~ 's1979: a proof made before field fingerprints' then
    raise exception 's1979 read-back: the legacy field fingerprint is missing';
  end if;
end $rb$;
