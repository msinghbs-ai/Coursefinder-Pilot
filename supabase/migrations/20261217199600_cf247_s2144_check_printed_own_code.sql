-- CF-247 s2144 Engine-ReaderGateMaintenance: the course page check decides a page that prints this course's own code, and no other, before the
-- address sibling rule; what a page prints is read from the newest signed read of any open stored copy at the address (COORD-S1 release 120 §3;
-- Sydney 083633B, 093857C, 105220D, 21 Dec 2026).
--   * Fault (live definition read 22 Dec 2026 03:30 AEDT, security.course_page_check_v1): the printed code came only from a copy already bound to
--     the course at this address, and only as a reason to refuse (printed_other). For a course not yet bound there, the newest signed read of the
--     page printing exactly the course's own code was never seen, so the address rule answered refuse / sibling (083633B on copy 2023c454 and
--     093857C on 0d4c7c0f print only their own code, read live).
--   * Fix: what the page prints is the newest signed (fenced) fields_v1 read of any open stored copy at the address (or one of its variants)
--     owned by the course or its university, the copy a bind or rebind takes. When it prints this course's own code and no other code, the check
--     passes printed_own_code right after the own-code and other-code rules, before level, variant, sibling, name and campus. A page printing
--     another code as well (105220D's page prints 105222B and 105220D) is decided as before.
--   No caller keys on the check's rule names (read live), so the new rule only lets through what the strongest identity proves.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the bound-copy-only printed code of course_page_check_v1 for an own-code decision
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2144-check-printed-own-code-contract.spec.mjs; rolled-back database test supabase/tests/s2144_check_printed_own_code.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2144 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2144 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

select pg_temp.cf_edit_def('security.course_page_check_v1(uuid,text,text,text)'::regprocedure, 'ac5b920deaf3537ef63c737a5f46dfc6',
  array[
$oa$         limit 1) z on true),
  ev as (
$oa$,
$ob$      (t.tokens && k.own) own_code,
$ob$,
$oc$    from t, s, k, lv, vm, nm, yr, sh, sib, cp, pc),
$oc$,
$od$      sib.other_title, cp.other_campus, s.max_age, pc.page_code
$od$,
$oe$        when ev.other_code then array['refuse', 'other_code', 'the page address or title shows another course''s code']
$oe$,
$of$             'own_code', v.own_code, 'printed_code', v.page_code,$of$],
  array[
$na$         limit 1) z on true),
  pp as (
    -- CF-247 s2144 (release 120 §3): what the page prints: the newest signed (fenced) fields_v1 read of any open stored copy at this address (or
    -- one of its variants) owned by the course or its university, the copy a bind or rebind takes; not only a copy already bound to the course
    select z.codes printed_codes
      from (select 1) one
      left join lateral (
        select r.output -> 'cricos_codes' codes
          from pipeline.evidence_artifacts e
          join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
         where (e.source_url = p_url
                or e.source_url = any ((select security.course_page_url_variants_v1(co.provider_id, p_url) from catalogue.courses co where co.id = p_course)::text[]))
           and e.storage_path is not null and (e.valid_to is null or e.valid_to > now())
           and jsonb_typeof(r.output -> 'cricos_codes') = 'array'
           and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                         and i.result_reader_version = r.reader_version and i.fenced and i.job_id = r.job_id)
           and exists (select 1 from catalogue.courses co where co.id = p_course
                         and (e.entity_id = co.id or e.entity_id = co.provider_id
                              or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = co.provider_id)))
         order by r.recorded_at desc limit 1) z on true),
  ev as (
$na$,
$nb$      -- CF-247 s2144: the newest signed read of the page prints this course's own code and no other code
      (jsonb_typeof(pp.printed_codes) = 'array' and jsonb_array_length(pp.printed_codes) > 0
       and not exists (select 1 from jsonb_array_elements_text(pp.printed_codes) x where not lower(btrim(x)) = any (k.own))) printed_own,
      (t.tokens && k.own) own_code,
$nb$,
$nc$    from t, s, k, lv, vm, nm, yr, sh, sib, cp, pc, pp),
$nc$,
$nd$      sib.other_title, cp.other_campus, s.max_age, pc.page_code, pp.printed_codes
$nd$,
$ne$        when ev.other_code then array['refuse', 'other_code', 'the page address or title shows another course''s code']
        -- CF-247 s2144 (release 120 §3): a page printing this course's own code and no other is decided before level, variant and the address rules
        when ev.printed_own then array['pass', 'printed_own_code', 'the newest signed read of the page prints this course''s own code and no other code']
$ne$,
$nf$             'own_code', v.own_code, 'printed_own', v.printed_own, 'printed_codes', v.printed_codes, 'printed_code', v.page_code,$nf$]);

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_check_v1(uuid,text,text,text)'::regprocedure);
begin
  if strpos(d, 'when ev.printed_own then array[''pass'', ''printed_own_code''') = 0 or strpos(d, '  pp as (') = 0
     or strpos(d, 'when ev.printed_own then') > strpos(d, 'when ev.other_title is not null then') then
    raise exception 's2144 read-back: a printed own code is not decided before the sibling rule'; end if;
end $rb$;
