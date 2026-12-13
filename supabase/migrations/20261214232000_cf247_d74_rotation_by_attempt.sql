-- CF-247 PR O follow-up "rotation by last attempt". APPROVED BY NAME: Platform Admin, 10 Dec 2026 22:22 AEDT ("Ready rows first": ship the picker
-- rotation fix as part of PR O), relayed by COORD-S1 (relay 2525, answering relay 2521). Admin D74-READY-ROWS-FIRST.md.
--
-- Fault (found live 10 Dec 22:08 AEDT): the D74 pickers rotate universities by their last BATCH. A university whose jobs end
-- NO_STRUCTURED_INTAKE_ROWS (no batch) keeps its old place and stays at the front every tick, one empty job per tick, so a university with proved
-- rows waiting (La Trobe, job 163505bc) never reaches the top of the list.
-- Fix: universities rotate by their last ATTEMPT for the field: the later of the last batch and the last judgement. No admission change.
-- Guards: each live body is md5-checked first (read 10 Dec 2026 22:10 AEDT); each edit point is found exactly once. G1: no new job. G2: nothing
-- new. G3: untouched. Nothing dropped.
-- live md5 before: security.d74_field_candidates_v1 28c3dd2321ec2145f320f601e321d272; security.d74_intake_candidates_v1 ce47fdc5deb26c773b79e42c7e56d50f.
-- Replaces: security.d74_field_candidates_v1, security.d74_intake_candidates_v1 (university rotation by last attempt); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.d74_field_candidates_v1(integer,integer)', 'md5', '28c3dd2321ec2145f320f601e321d272', 'pairs', jsonb_build_array(
      jsonb_build_array($a$             (select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, f.fld, p.id)
               order by b.created_at desc limit 1) last_batch_at$a$,
                        $b$             greatest((select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, f.fld, p.id)
               order by b.created_at desc limit 1),
               (select max(j.last_judged_at) from pipeline.d74_job_judgements j where j.provider_id = p.id and j.field = f.fld and j.reporting_year = p_year)) last_batch_at  /* CF-247 PR O: the last attempt (batch or judgement) */$b$))),
    jsonb_build_object('fn', 'security.d74_intake_candidates_v1(integer,integer)', 'md5', 'ce47fdc5deb26c773b79e42c7e56d50f', 'pairs', jsonb_build_array(
      jsonb_build_array($a$             (select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, 'intakes', p.id)
               order by b.created_at desc limit 1) last_batch_at$a$,
                        $b$             greatest((select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, 'intakes', p.id)
               order by b.created_at desc limit 1),
               (select max(j.last_judged_at) from pipeline.d74_job_judgements j where j.provider_id = p.id and j.field = 'intakes' and j.reporting_year = p_year)) last_batch_at  /* CF-247 PR O: the last attempt (batch or judgement) */$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR O rotation: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR O rotation: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('the last attempt (batch or judgement)' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR O rotation: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;
