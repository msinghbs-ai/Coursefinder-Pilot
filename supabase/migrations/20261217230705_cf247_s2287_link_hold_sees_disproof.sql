-- CF-247 s2287 Binding-LinkHoldSeesDisproof (approved by COORD-S1, release 473 §5; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, code or word.
--   s2279 lets an automatic refusal of a page (pipeline.page_rejections, source binding_check) give way when a newer copy of that address prints the course's own register code. The page check
--   sees that; the link writers' hold (security.course_link_hold_basis_v1) still answered "rejected" for every refusal on file. It now asks the same proof, security.page_refusal_disproof_v1,
--   each time, and does not rest on the stored mark: when the proof no longer stands, the refusal holds again.
--   As before: a person's refusal and every other source, a page block, a Layer 4 decision, a remediation hold, a superseded or retired link, and an automatic refusal without that proof.
-- Consumer API: untouched (G3). No table, job, schedule, setting or rule value. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: security.course_link_hold_basis_v1 (one condition edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2287-link-hold-sees-disproof-contract.spec.mjs; rolled-back database test supabase/tests/s2287_link_hold_sees_disproof.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_link_hold_basis_v1(uuid,text,text,uuid)'::regprocedure) is distinct from 'fa0952b66ac866f955cb219fbbb2485b'
     or to_regprocedure('security.page_refusal_disproof_v1(uuid,text)') is null then raise exception 's2287 pre-flight: security.course_link_hold_basis_v1 is not the live definition this change edits, or s2279 is not live'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.course_link_hold_basis_v1(uuid,text,text,uuid)'::regprocedure); a text; b text;
begin
  a := $a$    from pipeline.page_rejections r where r.course_id = p_course and security.course_link_norm_v1(r.url) = v_norm limit 1;
$a$;
  b := $b$    from pipeline.page_rejections r where r.course_id = p_course and security.course_link_norm_v1(r.url) = v_norm
     -- CF-247 s2287: an automatic refusal that the course's own code on a newer copy disproves now is no hold (security.page_refusal_disproof_v1); any other source always is
     and case when r.source = 'binding_check' then security.page_refusal_disproof_v1(r.course_id, r.url) is null else true end limit 1;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2287: the statement to change is not found exactly once'; end if;
  execute replace(d, a, b);
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_link_hold_basis_v1(uuid,text,text,uuid)'::regprocedure) is distinct from 'a54cdf0a4aeddb4725bb05175b37c73a' then
    raise exception 's2287 read-back: security.course_link_hold_basis_v1 is not the definition of this change'; end if;
end $post$;
