-- CF-247 s2105 Admit now link provenance (COORD-S1 release 93 §4; S3-Build QA-8 05:14), rolled back. A course with a bound page, an allowed
-- identity and its stored evidence is picked at run time (no fixed id); every change is planted inside this transaction.
--   (1) the bound page's final address differs from the read evidence's address: held URL_NOT_THE_READ_EVIDENCE, nothing written, no receipt;
--   (2) no final address and a bound address (the fallback) that differs: held the same way;
--   (3) a final address that differs from the evidence only in path case (equal under the link normaliser): held the same way;
--   (3b, s2108) the evidence's address with a routed fragment added (#/course/...): held the same way;
--   (4) the matching address: written (replaced), the receipt keeps the previous address;
--   (5) a mismatch on a manually locked course and on a course with a pending Layer 4 link item: held, nothing written.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_c uuid; v_p uuid; v_ev uuid; v_url text; v_other text; v_case text; v_prev text; r jsonb; n0 bigint; pos int; i int;
begin
  select p.course_id, c.provider_id, p.evidence_id, e.source_url into v_c, v_p, v_ev, v_url
    from pipeline.coverage_course_pages p join catalogue.courses c on c.id = p.course_id and c.lifecycle_status = 'active'
    join pipeline.evidence_artifacts e on e.id = p.evidence_id
   where p.status = 'bound' and p.identity_basis in ('cricos_code', 'exact_title') and e.source_url ~* '^https://[^/]+/.*[a-z]' and e.source_url !~ '#'
     and e.source_url = btrim(coalesce(nullif(p.candidates->>'final_url', ''), p.url))  -- s2108: the exact address
     and coalesce(security.coverage_identity_allowed(c.provider_id, p.identity_basis, 'official_url'), false)
     and not coalesce(security.d74_domestic_course_url_v2(c.provider_id, e.source_url), false)
     and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = c.id)
     and not exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c.id and i.status = 'pending')
     and security.course_link_hold_basis_v1(c.id, 'official_course', e.source_url,
           coalesce(security.coverage_sweep_source(c.provider_id), (select s.id from pipeline.sources s where s.provider_id = c.provider_id and s.source_type = 'provider_course_page_sweep' and s.status = 'active' order by s.created_at limit 1))) is null
   order by p.course_id limit 1;
  if v_c is null then raise exception 'test setup: no bound course page to plant on'; end if;
  v_other := regexp_replace(v_url, '/[^/]*$', '/') || 's2105-other-page';
  pos := length(v_url) - length(substring(v_url from '[a-z][^a-z]*$')) + 1;
  v_case := overlay(v_url placing upper(substr(v_url, pos, 1)) from pos for 1);
  if v_case = v_url or security.course_link_norm_v1(v_case) <> security.course_link_norm_v1(v_url) then
    raise exception 'test setup: the case variant is not equal under the normaliser (%)', v_case; end if;
  -- the course currently holds another address, so a correct write is a replace
  v_prev := v_other || '-previous';
  update catalogue.courses set course_url = v_prev where id = v_c;
  select count(*) into n0 from pipeline.admin_control_events e where e.area = 'course_links' and e.target = v_c::text;

  for i in 1 .. 4 loop
    if i = 4 then  -- s2108 (release 95 §2(e)): the same address with a routed fragment is another page
      update pipeline.coverage_course_pages set candidates = coalesce(candidates, '{}'::jsonb) || jsonb_build_object('final_url', v_url || '#/course/s2108-other'), url = v_url where course_id = v_c;
    elsif i = 1 then update pipeline.coverage_course_pages set candidates = coalesce(candidates, '{}'::jsonb) || jsonb_build_object('final_url', v_other) where course_id = v_c;
    elsif i = 2 then update pipeline.coverage_course_pages set candidates = coalesce(candidates, '{}'::jsonb) - 'final_url', url = v_other where course_id = v_c;
    else update pipeline.coverage_course_pages set candidates = coalesce(candidates, '{}'::jsonb) || jsonb_build_object('final_url', v_case), url = v_url where course_id = v_c;
    end if;
    r := security.admit_now_links_v1(v_p, array[v_c], gen_random_uuid(), null);
    if coalesce((r #>> '{held,URL_NOT_THE_READ_EVIDENCE}')::int, 0) <> 1 or (r->>'filled')::int + (r->>'replaced')::int + (r->>'unchanged')::int <> 0 then
      raise exception '(%) a link that is not the read page was not held: %', i, r; end if;
    if (select course_url from catalogue.courses where id = v_c) <> v_prev
       or (select count(*) from pipeline.admin_control_events e where e.area = 'course_links' and e.target = v_c::text) <> n0 then
      raise exception '(%) something was written for a held link', i; end if;
  end loop;

  -- (5) a mismatch on a locked course, then on a course with a pending Layer 4 link item
  update pipeline.coverage_course_pages set candidates = coalesce(candidates, '{}'::jsonb) || jsonb_build_object('final_url', v_other) where course_id = v_c;
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_c, 'course_url', 'value');
  r := security.admit_now_links_v1(v_p, array[v_c], gen_random_uuid(), null);
  if (r->>'filled')::int + (r->>'replaced')::int <> 0 or (select course_url from catalogue.courses where id = v_c) <> v_prev then raise exception '(5) a locked course was written: %', r; end if;
  delete from pipeline.manual_locks where entity = 'course' and entity_id = v_c and field = 'course_url';
  insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, status) values ('course', v_c, 'official_course_url', 'pending');
  r := security.admit_now_links_v1(v_p, array[v_c], gen_random_uuid(), null);
  if (r->>'filled')::int + (r->>'replaced')::int <> 0 or (select course_url from catalogue.courses where id = v_c) <> v_prev then raise exception '(5) a Layer 4 pending course was written: %', r; end if;
  delete from pipeline.layer4_review_items where entity_type = 'course' and entity_id = v_c and field_code = 'official_course_url' and status = 'pending';

  -- (4) the matching address is written, and the receipt keeps the previous address
  update pipeline.coverage_course_pages set candidates = coalesce(candidates, '{}'::jsonb) || jsonb_build_object('final_url', v_url), url = v_url where course_id = v_c;
  r := security.admit_now_links_v1(v_p, array[v_c], gen_random_uuid(), null);
  if (r->>'replaced')::int <> 1 or (select course_url from catalogue.courses where id = v_c) <> v_url then raise exception '(4) the matching link was not written: %', r; end if;
  if (select e.detail #>> '{before,course_url}' from pipeline.admin_control_events e where e.area = 'course_links' and e.target = v_c::text order by e.id desc limit 1) is distinct from v_prev then
    raise exception '(4) the receipt does not keep the previous address'; end if;

  raise exception 'CF-DBTEST-PASSED s2105: a link that is not the read page (final, fallback, path case) is held with nothing written; locked and Layer 4 held; the read page is written with the previous address kept';
end $t$;
