-- CF-247 s2147 Engine-ReaderGateMaintenance and Engine-EvidenceRefresh: the S3-Build QA HOLDs of 22 Dec 2026 04:20:52 that could write a wrong
-- value or keep a wrong binding (COORD-S1 release 124 item 4 and release 125 §2, taken at once; MARATHON-PLAN §4 queue item 2).
--   * #2482 s2144 (a), security.course_page_check_v1: the printed code was read from the newest read that HAS a cricos_codes array, so when the
--     newest signed read of the page omits the codes an older read's own-code array still passed printed_own_code. Now the newest eligible read
--     is chosen first (the same filters, without the array filter) and only then are its codes judged: no array, no printed_own_code.
--   * #2482 s2144 (b): a [null] or [own, null] array passed, because the element test gave SQL NULL and NOT EXISTS saw no failing element. Now
--     every element must be a JSON string, non-blank and one of the course's own codes, and at least one element must exist.
--   * #2481 s2143, security.course_page_bind_copy_revert_v1: the bind event keeps the old status (mismatch) but the revert put back only the
--     copy, basis and read fields, leaving the old mismatched copy marked bound. Now the revert restores the saved status too; 'bound' only for a
--     legacy event that saved none.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the array-first printed-code read and the NULL-blind own-code test of s2144; the status-less revert of s2122/s2143
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2147-printed-own-strict-revert-status-contract.spec.mjs; rolled-back database tests supabase/tests/s2144_check_printed_own_code.sql
-- and supabase/tests/s2147_revert_restores_status.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2147 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2147 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.course_page_check_v1(uuid,text,text,text)'::regprocedure, '9f88799b0dc9e84287b1b28f50ae15c3',
  array[
$oa$           and jsonb_typeof(r.output -> 'cricos_codes') = 'array'
           and exists (select 1 from catalogue.courses co where co.id = p_course
                         and (e.entity_id = co.id or e.entity_id = co.provider_id
                              or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = co.provider_id)))
         order by r.recorded_at desc limit 1) z on true),
  ev as ($oa$,
$ob$       and not exists (select 1 from jsonb_array_elements_text(pp.printed_codes) x where not lower(btrim(x)) = any (k.own))) printed_own,$ob$],
  array[
$na$           and exists (select 1 from catalogue.courses co where co.id = p_course
                         and (e.entity_id = co.id or e.entity_id = co.provider_id
                              or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = co.provider_id)))
         -- CF-247 s2147 (QA HOLD #2482 a): the newest eligible read first; its codes are judged after, so an older read never stands in
         order by r.recorded_at desc limit 1) z on true),
  ev as ($na$,
$nb$       -- CF-247 s2147 (QA HOLD #2482 b): every element a non-blank JSON string that is one of the course's own codes; [null] never passes
       and not exists (select 1 from jsonb_array_elements(pp.printed_codes) x
                         where jsonb_typeof(x) is distinct from 'string' or btrim(x #>> '{}') = ''
                            or not coalesce(lower(btrim(x #>> '{}')) = any (k.own), false))) printed_own,$nb$]);

select pg_temp.cf_edit_def('security.course_page_bind_copy_revert_v1(bigint,text)'::regprocedure, 'ee19c31c5cef7c2877b895771d71eb5d',
  array[
$oc$         read_status = a.detail #>> '{old,read_status}', read_at = (a.detail #>> '{old,read_at}')::timestamptz
   where course_id = g.course_id;$oc$],
  array[
$nc$         read_status = a.detail #>> '{old,read_status}', read_at = (a.detail #>> '{old,read_at}')::timestamptz,
         -- CF-247 s2147 (QA HOLD #2481): the saved old status (a recovered mismatch row goes back to mismatch); bound for a legacy event
         status = coalesce(nullif(a.detail #>> '{old,status}', ''), 'bound')
   where course_id = g.course_id;$nc$]);

comment on function security.course_page_check_v1(uuid, text, text, text) is 'CF-247 course page identity check (s2144, s2147): a page whose newest eligible signed read prints only this course''s own code passes printed_own_code before the address rules; no codes on that read, or a null, blank or other element, is no such pass.';
comment on function security.course_page_bind_copy_revert_v1(bigint, text) is 'CF-247 s2122/s2147: puts back what one bind_copy replaced (copy, basis, read fields and the saved status), while the binding is still the one that event set.';

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
        r text := pg_get_functiondef('security.course_page_bind_copy_revert_v1(bigint,text)'::regprocedure);
begin
  if strpos(d, 'jsonb_typeof(x) is distinct from ''string''') = 0 or strpos(d, 'when ev.printed_own then') = 0 then
    raise exception 's2147 read-back: the strict own-code test is missing'; end if;
  if strpos(r, 'status = coalesce(nullif(a.detail #>> ''{old,status}'', ''''), ''bound'')') = 0 then
    raise exception 's2147 read-back: the revert does not restore the saved status'; end if;
end $rb$;
