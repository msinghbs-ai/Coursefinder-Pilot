-- CF-247 s2058: rolled back. (1) a declaration changing only a helper the fee proofs call (d74_fee_period_proved_v1) ages fees and no other field;
-- (2) a declaration removing a helper the fee proofs call (d74_fee_other_period_v1) ages fees; (3) a change to the intake proofs ages intakes, not fees
-- or english; (4) comparisons of jobs whose mapping is not active now are neither current nor stale, and are reported.
do $t$
declare r0 jsonb; r jsonb; m jsonb; k text; nid bigint; t0 timestamptz;
  fee_helper text; other_helper text; intake_key text;
begin
  r0 := security.reader_build_release_check_v1('c32e03af1086');
  if r0 -> 'equivalence' -> 'fees@c32e03af1086' -> 'inactive_mapping_jobs' is null then raise exception '(4) inactive_mapping_jobs not reported: %', r0 -> 'equivalence'; end if;
  select manifest into m from pipeline.d74_build_identity where active;
  select x into fee_helper from jsonb_object_keys(m) x where x like 'd74\_fee\_period\_proved\_v1(%';
  select x into other_helper from jsonb_object_keys(m) x where x like 'd74\_fee\_other\_period\_v1(%';
  select x into intake_key from jsonb_object_keys(m) x where x like 'd74\_intake\_proofs\_v1(%';
  if fee_helper is null or other_helper is null or intake_key is null then raise exception 'manifest keys not found'; end if;
  t0 := now();
  -- (1) helper changed
  select max(id) + 1 into nid from pipeline.d74_build_identity;
  insert into pipeline.d74_build_identity (id, build_key, manifest, reason, active, declared_at)
  values (nid, 's2058-test-1', m || jsonb_build_object(fee_helper, 'changed'), 's2058 test', false, t0);
  r := security.reader_build_release_check_v1('c32e03af1086');
  if (r -> 'proof_code_since' ->> 'fees')::timestamptz is distinct from t0 then raise exception '(1) fee helper change did not age fees: %', r -> 'proof_code_since'; end if;
  foreach k in array array['english', 'intakes', 'deadline', 'duration'] loop
    if (r -> 'proof_code_since' ->> k) is distinct from (r0 -> 'proof_code_since' ->> k) then raise exception '(1) fee helper aged %: %', k, r -> 'proof_code_since'; end if;
  end loop;
  -- (2) helper removed (the next declaration goes back to the real manifest minus the helper)
  insert into pipeline.d74_build_identity (id, build_key, manifest, reason, active, declared_at)
  values (nid + 1, 's2058-test-2', m || jsonb_build_object(fee_helper, 'changed'), 's2058 test', false, t0 + interval '1 second');
  insert into pipeline.d74_build_identity (id, build_key, manifest, reason, active, declared_at)
  values (nid + 2, 's2058-test-3', (m || jsonb_build_object(fee_helper, 'changed')) - other_helper, 's2058 test', false, t0 + interval '2 seconds');
  r := security.reader_build_release_check_v1('c32e03af1086');
  if (r -> 'proof_code_since' ->> 'fees')::timestamptz is distinct from t0 + interval '2 seconds' then raise exception '(2) removed helper did not age fees: %', r -> 'proof_code_since'; end if;
  -- (3) intake proofs changed
  insert into pipeline.d74_build_identity (id, build_key, manifest, reason, active, declared_at)
  values (nid + 3, 's2058-test-4', ((m || jsonb_build_object(fee_helper, 'changed')) - other_helper) || jsonb_build_object(intake_key, 'changed'), 's2058 test', false, t0 + interval '3 seconds');
  r := security.reader_build_release_check_v1('c32e03af1086');
  if (r -> 'proof_code_since' ->> 'intakes')::timestamptz is distinct from t0 + interval '3 seconds' then raise exception '(3) intake change did not age intakes: %', r -> 'proof_code_since'; end if;
  if (r -> 'proof_code_since' ->> 'fees')::timestamptz is distinct from t0 + interval '2 seconds'
     or (r -> 'proof_code_since' ->> 'english') is distinct from (r0 -> 'proof_code_since' ->> 'english') then
    raise exception '(3) intake change aged fees or english: %', r -> 'proof_code_since'; end if;
  raise exception 'CF-DBTEST-PASSED s2058 since %; fees eq %; intakes eq %', r0 -> 'proof_code_since', r0 -> 'equivalence' -> 'fees@c32e03af1086', r0 -> 'equivalence' -> 'intakes@c32e03af1086';
end $t$;
