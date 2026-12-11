-- CF-247 s1915: a cut-off proof claim goes first in its run, alone among cut-off claims, and no longer limits the run to one claim (fix to the
-- proof runner, item 2 "parallel proof and judgement").
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 23:06/23:07 (items 1 to 3 of COORD-S1's 23:07 brief: item 2 parallel proof and
-- judgement). Generic engine work, no catalogue value.
--
-- Measured 01:35 AEDT 12 Dec: 261 open proof claims (about 1,700 quote re-checks wait on them). 31 of 36 proof runs in the last hour were
-- "isolated": while ANY open claim has been cut off before (attempts > 0; 30 do now), security.d74_proof_prove_v1 proves only that one claim and
-- stops, even when it takes 1 to 4 seconds of a 30-second run. So the runner proves one claim of 25 pages about every 2 minutes.
-- Change: the run takes claims in the same order (cut-off claims first); at most one cut-off claim a run, and it goes first, so a claim that may be
-- cut off again never shares a run with another cut-off claim; after it, claims never cut off fill the rest of the run under the existing time
-- rule (d74.proof_call_seconds, with 1.5 x the last claim's time as the margin). The proof key, the provers and the claim sizes are unchanged.
-- Replaces: isolation limiting a proof run to one claim
-- Retires: nothing
-- G1: no job. G2: no new value. G3: no consumer object. Nothing dropped or deleted.

do $$
declare v_def text; v_n integer;
  a1 text := E'  for c in select * from pipeline.d74_proof_claims k where k.state = ''claimed'' and (not v_iso or k.attempts > 0)\n'
          || E'            order by k.attempts desc, k.id limit case when v_iso then 1 end loop\n';
  b1 text := E'  for c in select * from pipeline.d74_proof_claims k where k.state = ''claimed''\n'
          || E'            order by k.attempts desc, k.id loop  -- CF-247 s1915: isolation no longer limits the run to one claim\n';
  a2 text := E'    exit when v_done > 0 and extract(epoch from clock_timestamp() - v_t0) * 1000 + 1.5 * v_last > v_budget_ms;\n';
  b2 text := a2
          || E'    continue when v_done > 0 and c.attempts > 0;  -- CF-247 s1915: at most one cut-off claim a run, and it goes first\n';
begin
  if (select md5(prosrc) from pg_proc where proname = 'd74_proof_prove_v1' and pronamespace = 'security'::regnamespace) <> '863d0b1b646b50c5d67a8d0732e2e146' then
    raise exception 's1915: security.d74_proof_prove_v1 is not the expected live body (CF-247 s1897)';
  end if;
  v_def := pg_get_functiondef((select oid from pg_proc where proname = 'd74_proof_prove_v1' and pronamespace = 'security'::regnamespace));
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1); if v_n <> 1 then raise exception 's1915: claim loop found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2); if v_n <> 1 then raise exception 's1915: time rule found % time(s)', v_n; end if;
  execute replace(replace(v_def, a1, b1), a2, b2);
  if position('CF-247 s1915' in (select prosrc from pg_proc where proname = 'd74_proof_prove_v1' and pronamespace = 'security'::regnamespace)) = 0 then
    raise exception 's1915: the edit did not take';
  end if;
end
$$;
