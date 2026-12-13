-- CF-247 s1899 "Stop proving pages twice" part 2: the reader container's proof as the single proof, made safe to switch on.
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT in the COORD-S1 chat (RULE 0.1), answering "which changes do
-- you approve?": "Stop proving pages twice" (use the reader container's proof once it matches the database on 20 jobs per field, and key proofs
-- to what they depend on). Lane S1-Build-Admission. Generic engine work: no university, course, address, pattern, amount, date or period wording.
--
-- Finding (11 Dec 2026 19:20 AEDT). The one English row the 10 Dec comparison flagged (database IELTS_COMPONENT_MINIMUM_UNPROVED, container none;
-- build 904a50366d00) is not a proof-logic difference: in that job the page's reading was reused from a reading made before readings carried a
-- proof, so the container never proved the page. The job still counted as fully covered, because security.d74_job_rules_v1 counts only readings
-- whose evidence is linked to the provider (pipeline.evidence_provider_v1), and that page's evidence had no provider link, while D74 proves every
-- page on the provider's own host (110 of 111 pages counted). With d74.proof_source = container such a page would have had no judgement at all.
-- The other 10 Dec differences predate the reader build now live (d844fd813447, with the IELTS every-band fix). On the live build the comparison,
-- run read-only, gives English 385 of 385 rows equal (34 jobs) and fees 666 of 666 equal (51 jobs on the providers' current rules, 21 universities).
-- 171 further fee jobs on the live build were read before their university's rules changed (for example total-fee rules added at 18:16); their
-- container proofs used the earlier rules, so they are not a fair comparison and would mark the build unclean for good under scope 'build'.
--
-- 1. security.d74_job_rules_v1 counts every reading D74 proves for the provider: linked to it, or on its own host. A page the container did not prove
--    makes the job not covered, so the job falls back to the database proof (existing behaviour) instead of losing the page.
-- 2. security.d74_proof_compare_tick_v1 compares only jobs whose container proofs were made on the provider's current rules
--    (security.d74_rules_sha_v1, read once per provider per tick).
-- 3. Rollup target d74-proof-compare is switched on again (read-only; it fills pipeline.d74_proof_equivalence on the live build).
-- Not in this migration: d74.proof_source stays 'db' and d74-promote stays off. They are switched by setting, with the Platform Admin's reason, only
-- when security.d74_proof_equivalence_clean_v1 is true for fees and English on the live build (at least d74.equivalence_min_jobs, 20, jobs each, no
-- difference); otherwise the differences are reported and the switch stays 'db'.
-- G1: no new job (an existing catalogued rollup target switched on). G2: no new value. G3: no consumer object. Nothing dropped or deleted.
-- Guards: each live body is md5-checked first (read 11 Dec 2026 18:55 AEDT) and each edit is found exactly once.
-- live md5 before: security.d74_job_rules_v1 dd263d82930537b59087ac1ad43e10cb; security.d74_proof_compare_tick_v1 88272b29df2db9d36aa7f9ca394e74b1.
-- Replaces: security.d74_job_rules_v1 (page coverage), security.d74_proof_compare_tick_v1 (current rules only); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.d74_job_rules_v1(uuid,uuid,text,integer)', 'md5', 'dd263d82930537b59087ac1ad43e10cb', 'pairs', jsonb_build_array(
      jsonb_build_array($a$    join pipeline.evidence_artifacts e on e.id = r.evidence_id and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
$a$,
                        $b$    join pipeline.evidence_artifacts e on e.id = r.evidence_id and (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
      or security.provider_page_host_v1(p_provider, e.source_url) = 'own')  -- CF-247 s1899: every page D74 proves for this provider (its own host), linked to it or not
$b$))),
    jsonb_build_object('fn', 'security.d74_proof_compare_tick_v1()', 'md5', '88272b29df2db9d36aa7f9ca394e74b1', 'pairs', jsonb_build_array(
      jsonb_build_array($a$    select z.* from (
      select c.provider_id, c.stored_by_job job_id, c.field, j.reader_build, c.rules_sha, max(c.created_at) at
$a$,
                        $b$    with z as materialized (select z0.* from (
      select c.provider_id, c.stored_by_job job_id, c.field, j.reader_build, c.rules_sha, max(c.created_at) at
$b$),
      jsonb_build_array($a$       group by 1, 2, 3, 4, 5) z
     order by z.at desc limit lim
$a$,
                        $b$       group by 1, 2, 3, 4, 5) z0),
    -- CF-247 s1899: only jobs the container read on the provider's current rules (a job read before a rule change is not a fair comparison)
    cur as materialized (select p.provider_id, security.d74_rules_sha_v1(p.provider_id, y) sha from (select distinct z.provider_id from z) p)
    select z.* from z join cur on cur.provider_id = z.provider_id and cur.sha = z.rules_sha
     order by z.at desc limit lim
$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 's1899: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 's1899: an edit of % is not found exactly once (% time(s))', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 s1899' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 's1899: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;

-- 3. the comparison runs again (read-only); the switch itself waits for a clean report
update pipeline.rollup_targets
   set enabled = true,
       note = coalesce(note, '') || ' | CF-247 s1899 (Platform Admin approval 11 Dec 2026 18:40, "Stop proving pages twice"): switched on again to compare on the live build and current rules.'
 where target_code = 'd74-proof-compare' and not enabled;
