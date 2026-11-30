-- CF-247 s1410 (30 Nov 2026, S2-Build, PC-20261130-S2-END-TO-END; shared-function claim admin #1293 comment 7265802000; merge and deploy S1-Build):
-- the s1403 adapters are wired into the structured intake. Two md5-guarded edits of S1-Build's shared functions, nothing else:
--   security.structured_intake_submit_v1: an academic entry candidate of scope provider_minimum (a provider entry matrix) need not name a course.
--   security.structured_intake_record_v1: a proved aer candidate of scope provider_minimum goes to security.gdam_entry_matrix_admit_v1 (the existing matrix
--     writer, Layer 4 and the matrix machine rules decide); a proved scholarship candidate goes to security.gdam_scholarship_admit_v1 (the existing lifecycle
--     writer decides; it replaces the HELD:SCHOLARSHIP hold). Exact-course aer and the other domains are unchanged. Publication stays with the Platform Admin.
-- Each edit replaces one exact text of the live definition and refuses to run when the definition is not the one it was written against: the submit
-- definition after S1-Build's s1398 native identity boundary (md5 463ecf2a; its native-* guard is untouched, so a native module still submits only through
-- security.native_intake_submit_v1) and the record definition unchanged since s1388 (md5 0fbc262b).
-- Replaces: the HELD:SCHOLARSHIP hold of security.structured_intake_record_v1; the course requirement for provider_minimum academic entry candidates
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $w$
declare d text; n text; v_old text; v_new text;
begin
  -- 1 submit: a provider entry matrix names no course
  d := pg_get_functiondef('security.structured_intake_submit_v1(text,text,jsonb,text)'::regprocedure);
  if md5(d) <> '463ecf2aa87104dbf2b8759342e4e8e6' then raise exception 'CF-247 s1410: structured_intake_submit_v1 is not the definition this edit was written against'; end if;
  v_old := $o$if v_err is null and v_dom = 'aer' and v_cid is null then v_err := 'an academic entry candidate names its course'; end if;$o$;
  v_new := $o$if v_err is null and v_dom = 'aer' and v_cid is null and v_scope <> 'provider_minimum' then v_err := 'an academic entry candidate names its course (a provider entry matrix is scope provider_minimum)'; end if;  -- s1410$o$;
  if (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 then raise exception 'CF-247 s1410: submit edit point not found exactly once'; end if;
  execute replace(d, v_old, v_new);

  -- 2 record: the two adapters
  d := pg_get_functiondef('security.structured_intake_record_v1(uuid,jsonb)'::regprocedure);
  if md5(d) <> '0fbc262b7afd65237df4c203b846d069' then raise exception 'CF-247 s1410: structured_intake_record_v1 is not the definition this edit was written against'; end if;
  v_old := substring(d from position($o$  elsif i.domain = 'scholarship' then$o$ in d) for position($o$  elsif i.domain <> 'aer' then$o$ in d) - position($o$  elsif i.domain = 'scholarship' then$o$ in d));
  if v_old not like '%HELD:SCHOLARSHIP%' or length(v_old) > 1500 then raise exception 'CF-247 s1410: record scholarship branch not found as expected'; end if;
  v_new := $o$  elsif i.domain = 'scholarship' then
    -- s1410: the existing lifecycle writer decides through the GDAM adapter (admit, re-apply or withdraw; publication stays with the Platform Admin)
    v_fa := security.gdam_scholarship_admit_v1(i.id, v_proofs);
    v_status := v_fa->>'status'; v_reason := v_fa->>'reason'; v_ver := v_ver || jsonb_build_object('admission', v_fa - 'status' - 'reason');
  elsif i.domain = 'aer' and i.scope = 'provider_minimum' then
    -- s1410: a provider entry matrix goes to the existing matrix writer through the GDAM adapter (Layer 4 and the matrix machine rules decide)
    v_fa := security.gdam_entry_matrix_admit_v1(i.id, v_proofs);
    v_status := v_fa->>'status'; v_reason := v_fa->>'reason'; v_ver := v_ver || jsonb_build_object('admission', v_fa - 'status' - 'reason');
    v_rev := nullif(v_fa->'writer_result'->>'review_item_id', '')::uuid;
$o$;
  n := replace(d, v_old, v_new);
  if n = d then raise exception 'CF-247 s1410: record edit made no change'; end if;
  execute n;
end $w$;
