-- CF-247 s2153 Engine-ReaderGateMaintenance: a page that prints the course's own CRICOS registration is the course's own page, whatever the code's
-- form; a title identity on a page that prints only other courses' CRICOS codes is not kept as healthy (COORD-S1 release 130, P0, 22 Dec 2026 07:27).
--   * Fault (live definitions read 22 Dec 2026 09:25 AEDT). A rebind of a course to its own page (printing the course's own active CRICOS registration
--     in a seven-digit form, which the CRICOS reader rule accepts since s1816) answered "kept": security.course_page_rebind_v1 proved cricos_code from
--     the university's stored copy, but the binding guard (trigger coverage_page_refused_host, E16) had already refused the new address at the upsert
--     with security.course_page_check_v1 rule "name": the check's own codes (k.own) hold only codes with a letter and a digit, so a printed
--     all-digit CRICOS registration was never "printed_own", and the s2144 printed-own pass did not apply. The binding was left status mismatch,
--     and the s1988 keep-healthy guard of security.course_page_rebind_v2 then rightly rolled the rebind back over the old binding, which was an
--     exact-title identity on a page whose own read prints only another course's CRICOS code.
--   * Fix:
--       - security.course_page_check_v1: printed_own also accepts the course's own active CRICOS registrations (catalogue.course_registrations,
--         scheme cricos, status active), any form; "every printed code is one of the course's own" is unchanged. k.own and its other uses
--         (address and title tokens, search and other-code rules) are unchanged.
--       - security.course_page_check_v1, release 130 (b): a title identity (setting binding.title_identity_bases) is refused as printed_other_code
--         (COURSE_IDENTITY_UNRESOLVED) on a page whose newest signed read prints CRICOS codes and none of them is the course's own, for a course that
--         holds an active CRICOS registration, unless the identity is proved by a code or a person (s2118 code_proved). Before, printed_other read
--         only the course's own bound copy and matched only another course's course code, so the same page passed once the course was not bound
--         to it (found by this change's rolled-back test). The binding trigger applies it when a binding is made or changed, not to bindings at rest.
--       - security.course_page_rebind_v2: a binding the check refuses as printed_other_code is not healthy, so the s1988 guard does not keep it
--         over the new page; a CRICOS or code identity, or a title identity the check passes, is kept as before.
--     security.stored_copy_identity_v1 already gives no exact-title identity on a copy that prints codes (s1994); unchanged.
--   * Reach (live, 22 Dec 2026 09:45 AEDT): 349 bound title-identity bindings at 35 universities are on pages whose signed read prints only other
--     courses' codes (331 print another active course's CRICOS at the same university). None is changed by this migration; each can now be moved
--     by a CRICOS-proved rebind, and is refused if it is re-bound by title.
-- No catalogue value: no university, address, course code or title in this file. G3 untouched. Nothing dropped or deleted. No job, schedule or
-- setting (binding.title_identity_bases is read as configured).
-- Replaces: the printed-own pass that skipped an all-digit CRICOS registration; the keep-healthy guard that protected a title identity contradicted by
--   the page's printed codes
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2153-printed-own-cricos-registration-contract.spec.mjs; rolled-back database test
--   supabase/tests/s2153_printed_own_cricos_registration.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $e$
declare v_sig regprocedure := 'security.course_page_check_v1(uuid,text,text,text)'::regprocedure;
        v_def text := replace(pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure), chr(13), '');
        v_old text[] := array[
          $o$    select coalesce(array_agg(distinct lower(v)) filter (where v ~ '[A-Za-z]' and v ~ '[0-9]'), '{}') own
$o$,
          $o$or not coalesce(lower(btrim(x #>> '{}')) = any (k.own), false))) printed_own,$o$,
          $o$        when ev.proved then array['pass', 'identity_proof', 'nothing on the page contradicts the course, and its identity is proved']$o$];
        v_new text[] := array[
          $o$    select coalesce(array_agg(distinct lower(v)) filter (where v ~ '[A-Za-z]' and v ~ '[0-9]'), '{}') own,
           -- CF-247 s2153 (release 130): the course's own active CRICOS registrations, any form, for the printed-own check only
           array(select distinct lower(btrim(cr.registration_code)) from catalogue.course_registrations cr
                  where cr.course_id = p_course and lower(cr.scheme) = 'cricos' and cr.status = 'active' and btrim(coalesce(cr.registration_code, '')) <> '') cricos
$o$,
          $o$or not coalesce(lower(btrim(x #>> '{}')) = any (k.own || k.cricos), false))) printed_own,
      -- CF-247 s2153 (release 130 (b)): a title identity on a page whose newest signed read prints CRICOS codes, none of them this course's own
      -- (only a course that holds an active CRICOS registration: for a course without one, "none is its own" proves nothing)
      (coalesce(p_identity, pc.identity_basis, '') = any (security.pipeline_list_v1('binding.title_identity_bases', '[]'::jsonb))
       and cardinality(k.cricos) > 0 and jsonb_typeof(pp.printed_codes) = 'array'
       and exists (select 1 from jsonb_array_elements(pp.printed_codes) x where jsonb_typeof(x) = 'string' and btrim(x #>> '{}') <> '')
       and not exists (select 1 from jsonb_array_elements(pp.printed_codes) x
                        where jsonb_typeof(x) = 'string' and lower(btrim(x #>> '{}')) = any (k.own || k.cricos))) title_over_other_code,$o$,
          $o$        -- CF-247 s2153 (release 130 (b)): a title identity is not proved on a page that prints only other courses' CRICOS codes (COURSE_IDENTITY_UNRESOLVED)
        when ev.title_over_other_code and not ev.code_proved then array['refuse', 'printed_other_code', 'the page prints CRICOS codes ('
             || (select string_agg(upper(btrim(x #>> '{}')), ', ') from jsonb_array_elements(ev.printed_codes) x where jsonb_typeof(x) = 'string')
             || ') and none is this course''s, so a title match does not prove it is this course''s page (COURSE_IDENTITY_UNRESOLVED)']
        when ev.proved then array['pass', 'identity_proof', 'nothing on the page contradicts the course, and its identity is proved']$o$];
        v_c int; i int;
begin
  if md5(v_def) <> 'be3b8f7ddc38a3bf95b4f56049218156' then
    raise exception 's2153 pre-check: % changed since it was read (definition md5 %)', v_sig, md5(v_def);
  end if;
  for i in 1 .. array_length(v_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]);
    if v_c <> 1 then raise exception 's2153 pre-check: %: fragment % must occur exactly once (found %)', v_sig, i, v_c; end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
end
$e$;

do $e$
declare v_sig regprocedure := 'security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure;
        v_def text := replace(pg_get_functiondef('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure), chr(13), '');
        v_old text[] := array[
          $o$  select (g.status = 'bound' and g.read_status = 'read') into v_healthy from pipeline.coverage_course_pages g where g.course_id = p_course_id;$o$];
        v_new text[] := array[
          $o$  -- CF-247 s2153 (release 130 (b)): a binding the page check refuses as printed_other_code (a title identity on a page that prints another course's
  -- code, or only other courses' CRICOS codes) is not a healthy binding, so the s1988 guard does not keep it over the new page
  select (g.status = 'bound' and g.read_status = 'read'
          and not coalesce(ck.v ->> 'verdict' = 'refuse' and ck.v ->> 'rule' = 'printed_other_code', false))
    into v_healthy
    from pipeline.coverage_course_pages g
    left join lateral (select security.course_page_check_v1(g.course_id, g.url, null, g.identity_basis) v) ck on g.url is not null
   where g.course_id = p_course_id;$o$];
        v_c int; i int;
begin
  if md5(v_def) <> '0e8dc175f74a60229125cb7ddda78050' then
    raise exception 's2153 pre-check: % changed since it was read (definition md5 %)', v_sig, md5(v_def);
  end if;
  for i in 1 .. array_length(v_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]);
    if v_c <> 1 then raise exception 's2153 pre-check: %: fragment % must occur exactly once (found %)', v_sig, i, v_c; end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
end
$e$;

comment on function security.course_page_check_v1(uuid, text, text, text) is
  'CF-247 course page identity check (s2144, s2147): a page whose newest eligible signed read prints only this course''s own code passes printed_own_code before the address rules; no codes on that read, or a null, blank or other element, is no such pass. s2153: the course''s own codes include its active CRICOS registrations in any form.';
comment on function security.course_page_rebind_v2(uuid, text, text, text) is
  'CF-247 s1988: course_page_rebind_v1 that never un-reads a healthy binding: when the new page''s identity is not proven, nothing changes. s2153: a title identity on a page that prints only other courses'' CRICOS codes is not healthy.';
