-- CF-247 s2189 Untether-Core, fix inside the approved item (COORD-S1 release 495 §4, Platform Admin chat 30 Dec 2026 12:49: "yes, build it inside s2189"; author and integrator S1-Build).
-- Generic engine: no country, university, address, pattern, course or code.
--   s2189 says a domestic or unproved view is held, never written. The start writer took the reading's own `international_view` and never asked the address: a university whose settings declare
--   every bound page international (page_view none) had starts written from course pages at its domestic address (S1-Acceptance 12:12 §2; S1-Build 12:22: one university, 26 rows on 8 courses).
--   (1) security.reader_job_admit_intakes_v1: a start read from a copy whose own address the university's domestic page patterns name (rule key all.domestic_view_patterns, through
--       security.d74_domestic_course_url_v2) is held by name `audience_domestic_view`, never written or confirmed, whatever view the reading declares. The calendar fill gate's step 3 already holds
--       the same address (AUDIENCE_DOMESTIC_VIEW). Admit now's insert path calls this writer, so it holds the same way.
--   (2) security.admit_now_intakes_v1: a row whose own copy is such an address never replaces or fills another; held by name AUDIENCE_DOMESTIC_VIEW.
--   A university with no domestic page pattern: nothing changes. No live row is changed by this migration; the rows already written stay for the lane that withdraws them (Build withdraws nothing).
-- Consumer API: untouched (G3). No table, job, schedule, setting or rule key. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.reader_job_admit_intakes_v1, security.admit_now_intakes_v1, each edited in place; every other line is the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2189-intake-domestic-address-hold-contract.spec.mjs; rolled-back database test supabase/tests/s2189_intake_domestic_address_hold.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.reader_job_admit_intakes_v1(uuid,jsonb)', 'd6f707f4d3b2f023b340ee29a23be4be'),
      ('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)', 'a030fa269dec754a2afa32098024a5c4')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2189 domestic hold pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
  a := $a$           security.page_audience_outcome_v1(c.provider_id, g.bound_evidence_id) aud, res.evidence_id is distinct from g.bound_evidence_id via_view,
$a$;
  b := $b$           security.page_audience_outcome_v1(c.provider_id, g.bound_evidence_id) aud, res.evidence_id is distinct from g.bound_evidence_id via_view,
           -- CF-247 s2189 (release 495 §4): the read copy's own address against the university's domestic page patterns (rule key all.domestic_view_patterns)
           security.d74_domestic_course_url_v2(c.provider_id, (select ea.source_url from pipeline.evidence_artifacts ea where ea.id = res.evidence_id)) dom_view,
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2189 domestic hold: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    elsif r.aud is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'not_offered_to_international', 'detail', r.aud->>'words');
$a$;
  b := $b$    elsif r.aud is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'not_offered_to_international', 'detail', r.aud->>'words');
    -- CF-247 s2189 (Untether-Core, release 495 §4): a start read from an address the university's own domestic page patterns name is held by name, never
    -- written or confirmed, whatever international view the reading declares; the same rule as the calendar fill gate's step 3 (AUDIENCE_DOMESTIC_VIEW)
    elsif r.dom_view then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_domestic_view');
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2189 domestic hold: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
  a := $a$      if n.course_id = any (v_held) then v := security.admit_now_hold_v1(v, 'HELD:FENCED'); continue; end if;
$a$;
  b := $b$      if n.course_id = any (v_held) then v := security.admit_now_hold_v1(v, 'HELD:FENCED'); continue; end if;
      -- CF-247 s2189 (Untether-Core, release 495 §4): a row whose own copy is an address the university's domestic page patterns name
      -- (all.domestic_view_patterns) never replaces or fills another; held by name, as the start writer and the calendar fill gate hold it
      if security.d74_domestic_course_url_v2(p_provider, (select ea.source_url from pipeline.evidence_artifacts ea where ea.id = n.evidence_id)) then
        v := security.admit_now_hold_v1(v, 'AUDIENCE_DOMESTIC_VIEW'); continue;
      end if;
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2189 domestic hold: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.reader_job_admit_intakes_v1(uuid,jsonb)', '9ca48b96d7129cdd6b069b9b7c4083ec'),
      ('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)', 'bdc6338351abba41d43066ac8ef9b638')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2189 domestic hold read-back: % is not the definition of this change', f.sig; end if;
  end loop;
end $post$;
