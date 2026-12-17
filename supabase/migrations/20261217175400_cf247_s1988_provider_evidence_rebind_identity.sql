-- CF-247 s1988 Engine-ProviderEvidenceRebindIdentity (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT, Rule 0).
-- The fault: security.course_page_rebind_v1 took a course's identity only from a stored copy filed under that course (or with no entity), so a copy
--   the university's site capture filed under the university (most of Sydney's and Melbourne's, 533 bulk-held courses) left the page unread; and a
--   rebind that could not prove identity cleared the existing read, so a healthy binding could be un-read.
-- Change:
--   1. security.stored_copy_identity_v1(provider, evidence): the one course a stored copy identifies, only when ALL hold: the copy is stored and owned
--      by the university (filed under the course, the university, or no entity with the university in its metadata); a signed reading of the same bytes
--      (fenced reader item, evidence_sha256 = content_hash); exactly one active course matches by its CRICOS code, else its own course code, else its
--      exact title (page title before " | ", or a level-1 heading) unique among the university's active courses. A shared page gives no identity.
--   2. security.course_page_rebind_v1, one guarded edit: when the existing course-filed CRICOS check does not prove identity, the stored copy of the
--      same address proves it through (1) for this course, and the page is read on that basis. Nothing else changes for its callers.
--   3. security.course_page_rebind_v2(course, url, basis, reason): the same rebind, except that a healthy binding (bound and read) is never un-read: if
--      the new page's identity is not proven, nothing changes and the result says so.
--   4. security.d74_candidate_rows_pages_v1 (intakes only): a companion copy the university owns is bound to the course it proves (see below).
--   A wrong-identity or unread page is never treated as read. No catalogue value; no job; no setting. The D74 build is declared after deploy.
-- Replaces: security.course_page_rebind_v1(uuid, text, text, text) (live md5 7eea56ae21b4141530c0e7085f3c8687; two guarded text edits);
--   security.d74_candidate_rows_pages_v1(uuid, uuid, text, integer) (live md5 8492d6c5fb3ef2fec0f8fe01b9a030b3; one guarded text edit)
-- Retires: nothing
-- the one course a stored copy identifies, with its basis (0 or 1 row): ALL of
--   the copy is stored, owned by this university (filed under the course, the university, or no entity with the university in its metadata);
--   a signed reading of the same bytes (reader item fenced, evidence_sha256 = content_hash);
--   exactly one active course matches, tried in order and never mixed:
--     cricos_code  one course's active CRICOS registration is printed (and no other course's);
--     own_code     one course's own (non-CRICOS) course code is printed as a whole word (and no other course's);
--     exact_title  the page title (site suffix removed) or a level-1 heading is one course's exact title, unique among the university's active courses.
--   Several courses on one basis: no identity (shared page), and the next basis is not tried.
create or replace function security.stored_copy_identity_v1(p_provider uuid, p_evidence uuid)
returns table(course_id uuid, basis text) language plpgsql stable security definer set search_path = '' as $f$
declare e record; v_f jsonb; v_t jsonb; v_codes text[]; v_titles text[]; v_text text; v_ids uuid[];
begin
  select x.id, x.content_hash, x.entity_id, x.metadata into e from pipeline.evidence_artifacts x
   where x.id = p_evidence and x.storage_path is not null and x.content_hash is not null;
  if e.id is null or pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) is distinct from p_provider then return; end if;
  if e.entity_id is not null and e.entity_id <> p_provider
     and not exists (select 1 from catalogue.courses c where c.id = e.entity_id and c.provider_id = p_provider) then return; end if;
  select r.output into v_f from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  select r.output into v_t from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  if v_f is null and v_t is null then return; end if;
  v_text := coalesce(v_t->>'text', '');
  v_codes := array(select distinct upper(btrim(k)) from (
      select jsonb_array_elements_text(case when jsonb_typeof(v_f->'cricos_codes') = 'array' then v_f->'cricos_codes' else '[]'::jsonb end) k
      union all select v_f->>'cricos'
      union all select x->>'code' from jsonb_array_elements(case when jsonb_typeof(v_t->'codes') = 'array' then v_t->'codes' else '[]'::jsonb end) x
       where coalesce(x->>'kind', 'cricos') = 'cricos') z where nullif(btrim(k), '') is not null);
  -- cricos_code
  v_ids := array(select distinct c.id from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
                  where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and cr.status = 'active'
                    and upper(btrim(cr.registration_code)) = any (v_codes));
  if cardinality(v_ids) = 1 then return query select v_ids[1], 'cricos_code'::text; return; end if;
  if cardinality(v_ids) > 1 then return; end if;
  -- own_code: the course's own code when it is not a CRICOS form, printed as a whole word (4 or more letters or digits)
  if v_text <> '' then
    v_ids := array(select distinct c.id from catalogue.courses c
                    where c.provider_id = p_provider and c.lifecycle_status = 'active' and length(btrim(coalesce(c.course_code, ''))) >= 4
                      and btrim(c.course_code) ~ '^[A-Za-z0-9-]+$' and not security.cricos_code_ok_v1(p_provider, upper(btrim(c.course_code)))
                      and upper(btrim(c.course_code)) in (select distinct t from regexp_split_to_table(upper(v_text), '[^A-Z0-9-]+') t where length(t) >= 4));
    if cardinality(v_ids) = 1 then return query select v_ids[1], 'own_code'::text; return; end if;
    if cardinality(v_ids) > 1 then return; end if;
  end if;
  -- exact_title: the page title (before " | ") or a level-1 heading equals one course's title, and that title is unique among the active courses
  v_titles := array(select distinct lower(regexp_replace(t, '[^[:alnum:]]', '', 'g')) from (
      select v_t->>'title' t union all select split_part(v_t->>'title', ' | ', 1)
      union all select x->>'text' from jsonb_array_elements(case when jsonb_typeof(v_t->'headings') = 'array' then v_t->'headings' else '[]'::jsonb end) x
       where coalesce((x->>'level')::int, 1) = 1) z where length(lower(regexp_replace(coalesce(t, ''), '[^[:alnum:]]', '', 'g'))) >= 6);
  if cardinality(v_titles) = 0 then return; end if;
  v_ids := array(select c.id from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'
                    and lower(regexp_replace(c.canonical_title, '[^[:alnum:]]', '', 'g')) = any (v_titles));
  if cardinality(v_ids) = 1 then return query select v_ids[1], 'exact_title'::text; end if;
end $f$;
revoke all on function security.stored_copy_identity_v1(uuid, uuid) from public, anon, authenticated;
comment on function security.stored_copy_identity_v1(uuid, uuid) is 'CF-247 s1988: the one active course a stored copy owned by the university identifies (signed reading of the same bytes; CRICOS, else own code, else exact unique title), or no row.';

do $e$
declare d text := replace(pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure), chr(13), '');
        a_old constant text := $o$declare v_old text; v_pid uuid; v_code text; v_ev uuid; v_out jsonb; v_res text;$o$;
        a_new constant text := $n$declare v_old text; v_pid uuid; v_code text; v_ev uuid; v_out jsonb; v_res text; v_id record;  -- s1988$n$;
        b_old constant text := $o$  elsif v_ev is not null then
    v_res := 'identity not proven: the stored copy (' || v_ev || ') does not print the course''s own code; identity left empty';$o$;
        b_new constant text := $n$  elsif (select true from (select x.id from pipeline.evidence_artifacts x where x.source_url = p_url and x.storage_path is not null
                                     order by x.created_at desc limit 5) z
                    cross join lateral security.stored_copy_identity_v1(v_pid, z.id) i where i.course_id = p_course_id limit 1) then
    -- s1988: the university's stored copy of this address proves this one course (signed reading, same bytes)
    select z.id, i.basis into v_id from (select x.id, x.created_at from pipeline.evidence_artifacts x where x.source_url = p_url and x.storage_path is not null
                                          order by x.created_at desc limit 5) z
      cross join lateral security.stored_copy_identity_v1(v_pid, z.id) i where i.course_id = p_course_id order by z.created_at desc limit 1;
    update pipeline.coverage_course_pages set identity_basis = v_id.basis, evidence_id = v_id.id, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_ev := v_id.id;
    v_res := 'identity ' || v_id.basis || ' from the university''s stored copy';
  elsif v_ev is not null then
    v_res := 'identity not proven: the stored copy (' || v_ev || ') does not print the course''s own code; identity left empty';$n$;
begin
  if md5(pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) <> '7eea56ae21b4141530c0e7085f3c8687' then
    raise exception 's1988: security.course_page_rebind_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1 then
    raise exception 's1988: anchor not found once';
  end if;
  execute replace(replace(d, a_old, a_new), b_old, b_new);
end $e$;

create or replace function security.course_page_rebind_v2(p_course_id uuid, p_url text, p_basis text, p_reason text)
returns text language plpgsql security definer set search_path = '' as $f$
-- CF-247 s1988: rebind, but a healthy binding (bound and read) is never un-read; the rebind and its record roll back when the new page is not proven
declare v_healthy boolean; v_res text;
begin
  select (g.status = 'bound' and g.read_status = 'read') into v_healthy from pipeline.coverage_course_pages g where g.course_id = p_course_id;
  begin
    v_res := security.course_page_rebind_v1(p_course_id, p_url, p_basis, p_reason);
    if coalesce(v_healthy, false)
       and not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = p_course_id and g.status = 'bound' and g.read_status = 'read') then
      raise exception using errcode = 'P0001', message = 'S1988_KEEP_HEALTHY', detail = v_res;
    end if;
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'S1988_KEEP_HEALTHY' then raise; end if;
    return 'kept: the current binding is read and the new page''s identity is not proven (' || coalesce(v_res, '') || ')';
  end;
  return v_res;
end $f$;
revoke all on function security.course_page_rebind_v2(uuid, text, text, text) from public, anon, authenticated;
comment on function security.course_page_rebind_v2(uuid, text, text, text) is 'CF-247 s1988: course_page_rebind_v1 that never un-reads a healthy binding: when the new page''s identity is not proven, nothing changes.';

-- 4. (#3452, Melbourne intake recovery) security.d74_candidate_rows_pages_v1, intakes only, one guarded edit: a provider-owned companion copy (for
--    example the international how-to-apply page) on the university's own host is bound to the course the row already identifies when
--    security.stored_copy_identity_v1 proves exactly that course from the same signed bytes, even when the active official link is another page
--    (an older Handbook binding). The link itself is not replaced; domestic views, conflicting or ambiguous identity stay refused by the existing checks.
do $e$
declare d text := replace(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure), chr(13), '');
        a_old constant text := $o$      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))) bound,$o$;
        a_new constant text := $n$      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))
        -- s1988 (#3452): intakes only, a companion copy the university owns that proves this one course from the same signed bytes
        or (p_field = 'intakes' and identity.course_id is not null
            and exists (select from security.stored_copy_identity_v1(p_provider, e.id) s where s.course_id = identity.course_id))) bound,$n$;
begin
  if md5(pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure)) <> '8492d6c5fb3ef2fec0f8fe01b9a030b3' then
    raise exception 's1988: security.d74_candidate_rows_pages_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1988: companion anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure) !~ 'security\.stored_copy_identity_v1\(v_pid, z\.id\)' then raise exception 's1988 read-back: rebind'; end if;
  if to_regprocedure('security.course_page_rebind_v2(uuid,text,text,text)') is null then raise exception 's1988 read-back: rebind v2'; end if;
  if pg_get_functiondef('security.d74_candidate_rows_pages_v1(uuid,uuid,text,integer)'::regprocedure) !~ 'p_field = ''intakes'' and identity\.course_id is not null' then
    raise exception 's1988 read-back: companion binding';
  end if;
end $rb$;
