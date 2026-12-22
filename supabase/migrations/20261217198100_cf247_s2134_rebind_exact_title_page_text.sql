-- CF-247 s2134 Engine-ReaderGateMaintenance: a course page rebind asks for the page text its exact-title proof needs, says why a read copy proves
-- nothing, and refuses an empty address (COORD-S1 release 120 §1 and §2, P0; MARATHON-PLAN-22-23-DEC §4 top).
--   * Faults (live definitions read 22 Dec 2026 00:20 AEDT):
--       - security.course_page_rebind_v2 / _v1 prove identity from the address's stored copy: the course's own CRICOS on a signed fields_v1 read,
--         else security.stored_copy_identity_v1 (own code, then the exact unique title, both from the copy's signed page_text_v1 read). A copy
--         with only fields_v1 reads (they carry no title) can never prove an exact title, and nothing asks for the page text, so the rebind
--         answers "identity not proven ... identity left empty" for ever (release 120 §1: 49 courses of one university; its regression copy has
--         fields_v1 reads only, no page_text_v1 read). The exact-title rule itself is right and stays as it is: course_page_check_v1's
--         "pass / identity_proof" with p_identity 'exact_title' is the caller's assertion (proved := p_identity is not null), not a title proof
--         on the copy, so it is not used as one; 12 of the 49 copies that do have page text are the university's course-search or
--         page-unavailable page, and two of the 49 share one title.
--       - a NULL address binds: course_page_rebind_v1 writes a coverage_course_pages row with url NULL and status bound (release 120 §2).
--       - security.page_text_ensure_v1 counts a read in flight only once the container has claimed its job (an inner join to reader_jobs), so a
--         second call before the claim sends the same copy again (found by this change's rolled-back test).
--   * Fix:
--       - page_text_ensure_v1: a page_text_v1 manifest naming the copy is in flight from its creation (left join; the job's created_at, else the
--         manifest's, inside the existing reader.page_text_ensure_wait_minutes window);
--       - course_page_rebind_v1: a NULL or blank address is refused with INVALID_INPUT (SQLSTATE 22023) before any read or write (every caller:
--         rebind_v2, course_page_refind_v1, course_page_refind_reverse_v1, which already skips a NULL address);
--       - course_page_rebind_v2: when the new address is not proved and its newest stored copy has no signed (fenced, same bytes) page_text_v1
--         read, the read is requested through security.page_text_ensure_v1 ($0, the reader container; a read in flight is not sent twice) and the
--         answer says to rebind again once it is read; the exact unique title then proves identity through stored_copy_identity_v1 as before.
--         When the read exists and proves nothing, the answer says why: the page's title is this course's but other active courses share it
--         (Layer 4), or the page's title is not this course's exact title (a partial title, another page: capture the course's own page again).
--         A healthy binding is still never un-read (s1988).
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the rebind that leaves an exact-title identity unread for want of page text; a rebind that binds a NULL address
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2134-rebind-exact-title-page-text-contract.spec.mjs; rolled-back database test supabase/tests/s2134_rebind_exact_title_page_text.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2134 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. coalesce(array_length(p_old, 1), 0) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2134 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  if coalesce(array_length(p_old, 1), 0) > 0 then execute v_def; end if;
end $f$;

-- (0) security.page_text_ensure_v1: a read is in flight from its manifest on, not only once the container has claimed it (a manifest has no
--     reader_jobs row until it is claimed, so a second call in that gap sent the same copy again); the wait window setting is unchanged
select pg_temp.cf_edit_def('security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure, 'a284d997db813daf001172bb45d6d47a',
  array[
$o0a$pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id = m.job_id$o0a$,
$o0b$and j.created_at >= now() - make_interval(mins => security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)::integer)$o0b$],
  array[
$n0a$pipeline.reader_job_manifests m left join pipeline.reader_jobs j on j.id = m.job_id  -- CF-247 s2134: not yet claimed is in flight too$n0a$,
$n0b$and coalesce(j.created_at, m.created_at) >= now() - make_interval(mins => security.pipeline_num_v1('reader.page_text_ensure_wait_minutes', 30)::integer)$n0b$]);

-- (1) course_page_rebind_v1: an address is required
select pg_temp.cf_edit_def('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure, 'db9a874637267e7d2401e0ebf78e010a',
  array[
$oa$  select provider_id, upper(course_code) into v_pid, v_code from catalogue.courses where id = p_course_id;
  if v_pid is null then return 'unknown course'; end if;$oa$],
  array[
$na$  -- CF-247 s2134 (release 120 §2): a NULL or blank address is never bound
  if p_url is null or p_url !~ '\S' then
    raise exception 'INVALID_INPUT: a course page address is required (none or a blank one was given)' using errcode = '22023';
  end if;
  select provider_id, upper(course_code) into v_pid, v_code from catalogue.courses where id = p_course_id;
  if v_pid is null then return 'unknown course'; end if;$na$]);

-- (2) course_page_rebind_v2: pre-check on the live definition, then replaced whole
select pg_temp.cf_edit_def('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure, '29a11e460f766b01c7b39a26f88948b4', '{}', '{}');

create or replace function security.course_page_rebind_v2(p_course_id uuid, p_url text, p_basis text, p_reason text)
 returns text
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s1988: rebind, but a healthy binding (bound and read) is never un-read; the rebind and its record roll back when the new page is not proven
-- CF-247 s2134 (release 120 §1, §2): an address is required; when the new address is not proved and its newest stored copy has no signed page text,
-- the page text read is requested (the exact unique title is proved from it by security.stored_copy_identity_v1); a read copy that proves nothing
-- is explained (a title shared with other active courses goes to Layer 4; a partial title or another page proves nothing)
declare v_healthy boolean; v_res text; v_pid uuid; v_key text; v_ev uuid; v_pt jsonb; v_ens jsonb; v_titles text[]; v_n int;
begin
  if p_url is null or p_url !~ '\S' then
    raise exception 'INVALID_INPUT: a course page address is required (none or a blank one was given)' using errcode = '22023';
  end if;
  select (g.status = 'bound' and g.read_status = 'read') into v_healthy from pipeline.coverage_course_pages g where g.course_id = p_course_id;
  begin
    v_res := security.course_page_rebind_v1(p_course_id, p_url, p_basis, p_reason);
    if coalesce(v_healthy, false)
       and not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = p_course_id and g.status = 'bound' and g.read_status = 'read') then
      raise exception using errcode = 'P0001', message = 'S1988_KEEP_HEALTHY', detail = v_res;
    end if;
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'S1988_KEEP_HEALTHY' then raise; end if;
    v_res := 'kept: the current binding is read and the new page''s identity is not proven (' || coalesce(v_res, '') || ')';
  end;
  -- s2134: only a rebind that reached the identity step (not unknown, locked or blocked) and left this address unproved
  if v_res !~ '^(relinked|read again|kept): '
     or exists (select 1 from pipeline.coverage_course_pages g where g.course_id = p_course_id and g.url = p_url and g.identity_basis is not null) then
    return v_res;
  end if;
  select c.provider_id, lower(regexp_replace(coalesce(c.canonical_title, ''), '[^[:alnum:]]', '', 'g')) into v_pid, v_key
    from catalogue.courses c where c.id = p_course_id;
  select e.id into v_ev from pipeline.evidence_artifacts e
   where e.source_url = p_url and e.storage_path is not null and e.content_hash is not null order by e.created_at desc limit 1;
  if v_ev is null then return v_res; end if;  -- no stored copy: the answer already says identity waits for one
  -- the copy's signed page text: the same read security.stored_copy_identity_v1 proves the exact title from
  select r.output into v_pt from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id
   where r.evidence_id = v_ev and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                   and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  if v_pt is null then
    v_ens := security.page_text_ensure_v1(v_pid, array[v_ev], 'course page rebind: exact-title identity (s2134): ' || coalesce(nullif(btrim(p_reason), ''), 'rebind'),
                                          1);  -- fixed: the one newest stored copy of this address
    v_res := v_res || '; the exact-title proof needs the page text of the stored copy (' || v_ev || '): read requested '
             || coalesce(v_ens ->> 'submitted', '0') || ', in flight ' || coalesce(v_ens ->> 'in_flight', '0') || ', failed before ' || coalesce(v_ens ->> 'failed', '0')
             || coalesce(', refused: ' || (v_ens ->> 'refused'), '') || '; rebind again once it is read';
  else
    v_titles := array(select distinct lower(regexp_replace(t, '[^[:alnum:]]', '', 'g')) from (
        select v_pt ->> 'title' t union all select split_part(v_pt ->> 'title', ' | ', 1)
        union all select x ->> 'text' from jsonb_array_elements(case when jsonb_typeof(v_pt -> 'headings') = 'array' then v_pt -> 'headings' else '[]'::jsonb end) x
         where coalesce((x ->> 'level')::int, 1) = 1) z where t is not null);
    select count(*) into v_n from catalogue.courses c
     where c.provider_id = v_pid and c.lifecycle_status = 'active' and lower(regexp_replace(coalesce(c.canonical_title, ''), '[^[:alnum:]]', '', 'g')) = v_key;
    if v_key <> '' and v_key = any (v_titles) and v_n > 1 then
      v_res := v_res || '; the stored copy''s page text (' || v_ev || ') names this course''s title, but ' || v_n
               || ' active courses of the university share it, so a title is not unique and identity goes to Layer 4';
    else
      v_res := v_res || '; the stored copy''s page text (' || v_ev || ', title "' || left(coalesce(v_pt ->> 'title', ''), 120)
               || '") does not show this course''s exact title (a partial title goes to Layer 4; another page needs the course''s own page captured again)';
    end if;
  end if;
  return v_res;
end $function$;

-- read-back
do $rb$
declare d1 text := pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure);
        d2 text := pg_get_functiondef('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure);
begin
  if strpos(d1, 'INVALID_INPUT: a course page address is required') = 0 or strpos(d2, 'INVALID_INPUT: a course page address is required') = 0 then
    raise exception 's2134 read-back: a rebind can still take an empty address'; end if;
  if strpos(d2, 'security.page_text_ensure_v1(v_pid, array[v_ev]') = 0 then
    raise exception 's2134 read-back: the rebind does not ask for the page text its exact-title proof needs'; end if;
  if strpos(d2, 'S1988_KEEP_HEALTHY') = 0 then raise exception 's2134 read-back: the healthy-binding guard is gone'; end if;
  if strpos(pg_get_functiondef('security.page_text_ensure_v1(uuid,uuid[],text,integer)'::regprocedure), 'coalesce(j.created_at, m.created_at) >= now()') = 0 then
    raise exception 's2134 read-back: an unclaimed page text read is still sent twice'; end if;
end $rb$;
