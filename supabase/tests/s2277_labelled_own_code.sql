-- Guards: CF-247 s2277 Identity-LabelledOwnCode (COORD-S1 releases 450 section 3 and 451 section 3). Run after its migration in one transaction, then rolled back (scripts/ci/db-test.sh).
--   (A) with no value: a page read before the change is still reused by the same submission; (B) the rule is saved through its own route for two universities, one whose pages print the codes of
--   related courses and one whose label is its register code; from then on a name alone proves no course on a copy whose label is not read, and nothing else changes; (C) with the label read, every copy that proves a course proves the labelled one, a label that names no
--   course of the university proves none, also where the name matched before, and a copy without a label answers as before; (D) the rule makes that university's page be read again and carries its
--   value in the job; another university's page is still reused. The labelled reading is a stand-in here, made with the same pattern: the container's own reading is proved by its specs and
--   after the reader build. Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  u record; c record; v jsonb; v_build text := security.reader_build_intended_v1() ->> 'build'; v_days int := security.pipeline_num_v1('reader.reread_after_days', 7)::int; v_out text := '';
  p1 uuid; e1 uuid; p2 uuid; e2 uuid; v_tries int := 0; v_rule jsonb; v_n int; v_before jsonb; v_after jsonb; v_lab jsonb; v_bad text;
  v_shut int := 0;
  k_copies constant int := 210;  -- fixed: test sample size for each university, enough for every bound page of the two
begin
  if v_build is null then raise exception 's2277-setup: no confirmed intended build'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.rule_key = 'own_code_labels') then raise exception 's2277-setup: the key holds a value already'; end if;
  -- (A) pages of two universities whose fields_v1 result, made before this change, a submission reuses now (each try undone)
  for c in
    select distinct on (pipeline.evidence_provider_v1(ea.entity_id, ea.metadata, ea.id)) pi.evidence_id, pipeline.evidence_provider_v1(ea.entity_id, ea.metadata, ea.id) pid
      from (select * from pipeline.reader_item_inputs z where z.route = 'fields_v1' order by z.recorded_at desc limit 4000) pi  -- fixed: test sample size
      join pipeline.reader_job_items i on i.job_id = pi.job_id and i.evidence_id = pi.evidence_id and i.status = 'ok' and i.receipt = 'result'
      join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version and r.status = 'ok'
      join pipeline.evidence_artifacts ea on ea.id = pi.evidence_id
     where r.reader_build = v_build and r.recorded_at >= now() - (v_days - 1) * interval '1 day' and r.evidence_sha256 = ea.content_hash
     order by 2, r.recorded_at desc
  loop
    continue when c.pid is null; exit when v_tries >= 16;  -- fixed: each try is a full submission
    v_tries := v_tries + 1;
    begin
      v := public.svc_ondemand_submit_v1(c.pid, 'fields_v1', array[c.evidence_id], null, null, null, 's2277 rolled-back test', 'fields-v1', null);
      if coalesce((v ->> 'reused')::int, 0) = 1 and coalesce((v ->> 'read')::int, 0) = 0 then
        if e1 is null then p1 := c.pid; e1 := c.evidence_id; elsif e2 is null then p2 := c.pid; e2 := c.evidence_id; end if;
      end if;
      raise exception 's2277-undo';
    exception when raise_exception then if sqlerrm <> 's2277-undo' then raise; end if;
    end;
    exit when e2 is not null;
  end loop;
  if e2 is null then raise exception 's2277-setup: fewer than two pages whose result a submission reuses now (% tried)', v_tries; end if;

  for u in select * from (values
      ('739948f6-6338-4ee9-8d0c-a8c8e953c29d'::uuid, '["Program code: [A-Z]{2}-[0-9]{5}\\s+CRICOS code: ([0-9A-Z]{7})\\M"]'::jsonb),
      ('39301fa8-bff2-4389-bbcd-32d8415fae04'::uuid, '["Programme code:\\s*([A-Z]{2}[0-9A-Z]{3,4})\\M"]'::jsonb)) x(pid, rule) loop
    -- the newest copies with both signed readings, bound pages first
    select jsonb_object_agg(z.id, z.codes) into v_lab from (
      select e.id, (select coalesce(jsonb_agg(distinct m[1]), '[]'::jsonb) from regexp_matches(t.output ->> 'text', u.rule ->> 0, 'g') m) codes
        from (select a.id, a.content_hash, row_number() over (order by b.ev is not null desc, a.captured_at desc) o from (select distinct g.evidence_id ev from pipeline.coverage_course_pages g where g.provider_id = u.pid and g.status = 'bound') b
                full join (select z.id zid from pipeline.evidence_artifacts z where z.entity_id = u.pid) w on w.zid = b.ev join pipeline.evidence_artifacts a on a.id = coalesce(b.ev, w.zid) where a.content_hash ~ '^[0-9a-f]{64}$'
               order by o limit 700) e
        join lateral (select r.output from pipeline.reader_job_results r where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash order by r.recorded_at desc limit 1) t on true
       where exists (select 1 from pipeline.reader_job_results f join pipeline.reader_job_items i on i.evidence_id = f.evidence_id and i.route = f.route and i.result_reader_version = f.reader_version and i.fenced
                      where f.evidence_id = e.id and f.route = 'fields_v1' and f.status = 'ok' and f.evidence_sha256 = e.content_hash) order by e.o limit k_copies) z;
    select count(*) into v_n from jsonb_object_keys(coalesce(v_lab, '{}'::jsonb));
    if v_n < 10 then raise exception 's2277-setup: % copies of % with both readings', v_n, u.pid; end if;
    select jsonb_object_agg(k, (select jsonb_build_array(o.outcome, o.reason, o.course_id, o.basis) from security.course_identity_outcome_v2(u.pid, k::uuid) o)) into v_before from jsonb_object_keys(v_lab) k;
    -- (B)
    perform security.reader_rule_set_v1('provider', u.pid, 'all', 'own_code_labels', u.rule, 's2277 rolled-back test');
    if security.reader_rule_v1(u.pid, 'all', 'own_code_labels', null) is distinct from u.rule then raise exception 's2277 (B): the rule was not saved as written'; end if;
    select jsonb_object_agg(k, (select jsonb_build_array(o.outcome, o.reason, o.course_id, o.basis) from security.course_identity_outcome_v2(u.pid, k::uuid) o)) into v_after from jsonb_object_keys(v_lab) k;
    if exists (select 1 from jsonb_each(v_after) a where a.value is distinct from v_before -> a.key
                  and not (a.value ->> 1 = 'own_code_label_unread' and (v_before -> a.key ->> 3 like 'exact_title%' or v_before -> a.key ->> 0 <> 'matched')))
       or exists (select 1 from jsonb_each(v_after) a where a.value ->> 3 like 'exact_title%') then raise exception 's2277 (B): the rule alone changed more than the answers by name'; end if;
    -- (C) the stand-in reading
    update pipeline.reader_job_results r set output = r.output || jsonb_build_object('own_label', jsonb_build_object('rule', u.rule, 'codes',
             (select coalesce(jsonb_agg(jsonb_build_object('code', x)), '[]'::jsonb) from jsonb_array_elements_text(l.value) x)))
      from jsonb_each(v_lab) l where r.evidence_id = l.key::uuid and r.route = 'fields_v1' and r.status = 'ok';
    select jsonb_object_agg(k, (select jsonb_build_array(o.outcome, o.reason, o.course_id, o.basis) from security.course_identity_outcome_v2(u.pid, k::uuid) o)) into v_after from jsonb_object_keys(v_lab) k;
    select string_agg(left(l.key, 8) || ' ' || l.value::text || ' ' || (v_before -> l.key)::text || ' -> ' || (v_after -> l.key)::text, '; ') into v_bad from (select * from jsonb_each(v_lab) limit 1000) l
     where case
       when jsonb_array_length(l.value) = 0 then v_after -> l.key is distinct from v_before -> l.key
       when v_after -> l.key ->> 0 = 'matched' then not exists (select 1 from catalogue.course_registrations cr where cr.course_id = (v_after -> l.key ->> 2)::uuid and cr.status = 'active'
                                                                  and l.value ? upper(btrim(cr.registration_code)))
       when jsonb_array_length(l.value) = 1 then exists (select 1 from catalogue.course_registrations cr join catalogue.courses k on k.id = cr.course_id
                                                          where k.provider_id = u.pid and k.lifecycle_status = 'active' and cr.status = 'active' and upper(btrim(cr.registration_code)) = l.value ->> 0
                                                          having count(distinct k.id) = 1)
       else false end;
    if v_bad is not null then raise exception 's2277 (C): %', left(v_bad, 900); end if;
    v_shut := v_shut + (select count(*) from jsonb_each(v_after) a where v_before -> a.key ->> 0 = 'matched' and (a.value ->> 0 <> 'matched' or a.value -> 2 is distinct from v_before -> a.key -> 2));
    v_out := v_out || format(' | %s: %s copies, proved %s before and %s after, %s opened, %s closed, %s to another course', (select p.canonical_name from catalogue.providers p where p.id = u.pid), v_n,
      (select count(*) from jsonb_each(v_before) b where b.value ->> 0 = 'matched'), (select count(*) from jsonb_each(v_after) a where a.value ->> 0 = 'matched'),
      (select count(*) from jsonb_each(v_after) a where a.value ->> 0 = 'matched' and v_before -> a.key ->> 0 <> 'matched'),
      (select count(*) from jsonb_each(v_after) a where a.value ->> 0 <> 'matched' and v_before -> a.key ->> 0 = 'matched'),
      (select count(*) from jsonb_each(v_after) a where a.value ->> 0 = 'matched' and v_before -> a.key ->> 0 = 'matched' and a.value -> 2 is distinct from v_before -> a.key -> 2));
  end loop;
  -- the other side must be seen too: a page whose name matched and whose label names another course, or none of the university's
  if v_shut = 0 then raise exception 's2277-setup: no page whose label speaks against its name was read:%', v_out; end if;

  -- (D)
  perform security.reader_rule_set_v1('provider', p1, 'all', 'own_code_labels', '["s2277 rolled back ([0-9]{9})"]'::jsonb, 's2277 rolled-back test');
  v := public.svc_ondemand_submit_v1(p1, 'fields_v1', array[e1], null, null, null, 's2277 rolled-back test after the rule', 'fields-v1', null);
  if coalesce((v ->> 'read')::int, 0) <> 1 then raise exception 's2277 (D): the rule did not make its page be read again: %', left(v::text, 500); end if;
  if not exists (select 1 from pipeline.reader_dispatch_queue q where q.job_id = (v -> 'jobs' ->> 0)::uuid and q.body #>> array['settings', 'own_code_labels', p1::text, '0'] = 's2277 rolled back ([0-9]{9})') then
    raise exception 's2277 (D): the job does not carry the rule'; end if;
  v := public.svc_ondemand_submit_v1(p2, 'fields_v1', array[e2], null, null, null, 's2277 rolled-back test, another university', 'fields-v1', null);
  if coalesce((v ->> 'reused')::int, 0) <> 1 or coalesce((v ->> 'read')::int, 0) <> 0 then raise exception 's2277 (D): another university''s page is read again: %', left(v::text, 500); end if;
  raise exception 'CF-DBTEST-PASSED s2277: reuse unchanged for 2 universities (% tried)%', v_tries, v_out;
end $t$;
