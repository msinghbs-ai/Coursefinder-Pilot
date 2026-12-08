-- CF-247 s1855 (8 Dec 2026, S1-Portal; COORD-20261208-476 on FBC-20261208-050 item 3; D-FB-TZ, FB-8A.01). Portal reads only.
-- The time-zone picker says "Use the branch default (Melbourne)". The Portal holds no zone name (s1471 guard), so the default comes from the
-- setting portal.default_timezone through the Portal's own reads: security.portal_display_v1 returns it as default_timezone (null when the
-- setting names no valid zone), and public.portal_context_v1 passes it in display. Nothing else changes.
-- Guards: both live bodies are md5-checked first and each edit must be found exactly once. G1: no job. G2: no value (the zone is the setting).
-- G3: no consumer object. No spend. Nothing is dropped or deleted.
-- (2) FBC-20261208-052 item 3: Course details showed counsellors the internal note on English rows ("Course page (CRICOS code on page), coverage
--     sweep | superseded in place by D74 ...", model names, decision numbers) and on fee rows ("source value=$0.00; not annualised"). The Portal's
--     reads now return a plain source label instead of the note: portal.course_english_json_v1 (Course details and Entry Requirements) and the
--     fees of portal.course_detail_v1. The notes stay in the tables for staff; they no longer reach the browser.
-- Replaces: security.portal_display_v1 (prosrc md5 07c93ee58375de136b969701b047194d) and public.portal_context_v1 (prosrc md5
--   579a7da7bd61d974ef75331af784afeb): the display object gains default_timezone; portal.course_english_json_v1 (prosrc md5
--   cacac6fac137d83d505e9094fa421f5e) and portal.course_detail_v1 (prosrc md5 9c09ad28ff7eea089cf50a2759786844): notes become a plain source label
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
declare
  v_fn text; v_md5 text; v_old text; v_new text; v_def text;
begin
  for v_fn, v_md5, v_old, v_new in values
    ('security.portal_display_v1(uuid)', '07c93ee58375de136b969701b047194d',
     $o$'timezone', v_tz, 'timezone_source', v_src, 'stored_timezone', v_row.timezone,$o$,
     $n$'timezone', v_tz, 'timezone_source', v_src, 'stored_timezone', v_row.timezone,
                            'default_timezone', case when security.portal_timezone_ok_v1(v_def) then v_def end,  /* s1855: the branch default, named on the picker */$n$),
    ('public.portal_context_v1()', '579a7da7bd61d974ef75331af784afeb',
     $o$'display', jsonb_build_object('timezone', v_d->>'timezone', 'timezone_source', v_d->>'timezone_source',$o$,
     $n$'display', jsonb_build_object('timezone', v_d->>'timezone', 'timezone_source', v_d->>'timezone_source', 'default_timezone', v_d->>'default_timezone',  /* s1855 */$n$),
    ('portal.course_english_json_v1(uuid)', 'cacac6fac137d83d505e9094fa421f5e',
     $o$'subtest_grades', r.subtest_grades, 'notes', r.notes,$o$,
     $n$'subtest_grades', r.subtest_grades,
           'source', case when r.notes is null then null
                          when r.notes ilike 'Default for %English language policy%' then 'University-wide English policy (no course-specific scores published)'
                          when r.notes ilike '%English language requirements (%' then 'University English requirements page'
                          when r.notes ilike 'Course page%' or r.notes ilike 'University adapter reading of the course page%'
                               or r.notes ilike '%first-party Evidence%' then 'University course page'
                          else 'University source' end,  /* s1855: a plain source, never the internal note (fixed: label words) */$n$),
    ('portal.course_detail_v1(uuid)', '9c09ad28ff7eea089cf50a2759786844',
     $o$'campus', ca.name, 'notes', f.notes,$o$,
     $n$'campus', ca.name,
               'source', case when f.notes is null then null
                              when f.notes ilike 'CRICOS registered total-course amount%' then 'CRICOS register (total course amount)'
                              when f.notes ilike '%course page%' then 'University course page'
                              else 'University source' end,  /* s1855: a plain source, never the internal note (fixed: label words) */$n$)
  loop
    if (select md5(prosrc) from pg_proc where oid = v_fn::regprocedure) <> v_md5 then
      raise exception 's1855: % is not the expected live body', v_fn;
    end if;
    v_def := pg_get_functiondef(v_fn::regprocedure);
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
      raise exception 's1855: the edit in % is not found exactly once', v_fn;
    end if;
    execute replace(v_def, v_old, v_new);
  end loop;
end $do$;

-- read back
do $chk$
begin
  if (select prosrc from pg_proc where oid = 'security.portal_display_v1(uuid)'::regprocedure) not like '%s1855: the branch default%'
     or (select prosrc from pg_proc where oid = 'public.portal_context_v1()'::regprocedure) not like '%''default_timezone'', v_d->>''default_timezone''%' then
    raise exception 's1855: edits not applied';
  end if;
  if (select prosrc from pg_proc where oid = 'portal.course_english_json_v1(uuid)'::regprocedure) like '%''notes'', r.notes%'
     or (select prosrc from pg_proc where oid = 'portal.course_detail_v1(uuid)'::regprocedure) like '%''notes'', f.notes%' then
    raise exception 's1855: a note still reaches the Portal';
  end if;
end $chk$;
