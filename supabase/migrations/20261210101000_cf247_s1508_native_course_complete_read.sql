-- CF-247 s1508 (1 Dec 2026, S1-Build; Platform Admin 14:53 AEDT: a clean native receipt that satisfies E13, complete read or hold with reason).
-- E13 holds a read that leaves out a printed requirement. The structured intake made one row a candidate, and the native module (s1506) could then submit
-- only reads of exactly one row: the trial reads (Gamma 103988E: three rows; William Angliss 0101251: two; CIT 108479H: two) were all held. Most entry
-- pages print several alternative routes, so a complete read is usually more than one row.
-- Change:
--   1. security.native_l3_course_page_v1 sends a complete read whole: the first row as before, and every other row in facts.extra_rows, each with its
--      own quote as a proof on the same stored copy (facts.complete is true). The shared-page hold (s1506) is unchanged; an incomplete read is never sent.
--   2. security.structured_intake_record_v1 (seven checked fragments, md5 read 1 Dec 2026 16:10 AEDT), for native-l3-course-page items only: each extra
--      row waits beside the first (status proposed, the same review item) when its quote was proved on that stored copy; one that was not proved is listed
--      as dropped, so the Layer 4 item shows the read as incomplete rather than shortened. The Layer 4 item names every row (rows, sample). Every other
--      submitter is decided exactly as before.
-- A person decides in Layer 4; approving applies every row of the item (security.course_entry_review_apply_v1 reads them by review_item_id).
-- G1: no job. G2: no value. G3: no consumer object (checked). Locks and cron unchanged. No spend.
-- Replaces: security.native_l3_course_page_v1 as changed by 20261210091000 (s1506); security.structured_intake_record_v1 as changed by 20261210050000 (s1501)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('security.structured_intake_record_v1(uuid,jsonb)'::regprocedure)) <> 'dde4a27adb11a7eb4d1d967be10f419b' then
    raise exception 'pre-check: structured_intake_record_v1 changed since it was read';
  end if;
end $g$;

create or replace function security.native_l3_course_page_v1()
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s1501: registered caller of native module native-l3-course-page (see the migration header). One exact-course candidate a course a run.
declare
  v_lim int := greatest(1, security.pipeline_num_v1('batch.native_l3_course_page', 5)::int);
  r record; w jsonb; v_key text; v_items jsonb := '[]'::jsonb; v_reads uuid[] := '{}'; v_keys text[] := '{}'; v_skip jsonb := '[]'::jsonb; v_res jsonb; c record;
begin
  for r in
    select x.* from pipeline.native_l3_course_reads x
     where x.status = 'read' and x.complete and x.submitted_at is null and jsonb_array_length(x.rows) > 0
       and x.read_evidence_id is not null and coalesce(x.code_quote, '') <> ''
     order by x.created_at limit v_lim
  loop
    select k.id, k.course_code, k.provider_id into c from catalogue.courses k where k.id = r.course_id;
    if position(upper(coalesce(c.course_code, '#')) in upper(r.code_quote)) = 0 then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: the course page line does not print the course code' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'code quote')); continue;
    end if;
    -- s1506 (E13): one exact-course row is proposed a course, so only a read that is that one row whole is submitted, and only from a course page that
    -- is no other programme's bound page; any other read is held with the reason, for a person or a corrected read
    -- s1508: a complete read is sent whole (every row, each quote proved again on the stored copy); a read that is not complete is never submitted
    if exists (select 1 from pipeline.coverage_course_pages o where o.course_id <> r.course_id and o.status = 'bound'
                  and security.structured_intake_url_v1(o.url) = security.structured_intake_url_v1(r.course_page_url)) then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'held: the course page is also another programme''s bound page (E13)' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'shared page')); continue;
    end if;
    if exists (select 1 from pipeline.native_l3_course_reads y where y.course_id = r.course_id and y.id <> r.id and y.intake_item_id is not null) then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: an earlier read of this course was submitted' where id = r.id;
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('read', r.id, 'reason', 'course already submitted')); continue;
    end if;
    select z.e into w from jsonb_array_elements(r.rows) with ordinality z(e, o)
     where coalesce(z.e->>'quote', '') <> '' and coalesce(z.e->>'description', '') <> ''
     order by case z.e->>'audience' when 'international' then 0 when 'all' then 1 else 2 end, (z.e->>'kind' = 'general_note'), z.o limit 1;
    if w is null then
      update pipeline.native_l3_course_reads set submitted_at = now(), submit_note = 'not submitted: no row with a quote and a description' where id = r.id;
      continue;
    end if;
    v_key := 'native-l3-course-v1:' || r.id::text || ':' || left(r.read_sha256, 16);
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'domain', 'aer', 'scope', 'exact_course', 'status', 'READY', 'provider_id', c.provider_id, 'course_id', c.id, 'course_code', c.course_code,
      'provider_code', null, 'study_level', null, 'edition', null, 'audience', coalesce(w->>'audience', 'all'), 'unresolved', null, 'provisional_key', v_key,
      'facts', jsonb_build_object('basis', replace(coalesce(w->>'kind', 'general_note'), '_', ' '), 'minimum', left(w->>'description', 300),
                                  'complete', true, 'comparison_only', false, 'rows_read', jsonb_array_length(r.rows),
                                  -- s1508: the read's other rows, each with its own proof (index into proof; 0 is the first row, 1 the course code)
                                  'extra_rows', (select coalesce(jsonb_agg(jsonb_build_object('kind', coalesce(x.e->>'kind', 'general_note'), 'audience', coalesce(x.e->>'audience', 'all'),
                                                         'description', left(x.e->>'description', 300), 'proof', 1 + x.n) order by x.n), '[]'::jsonb)
                                                   from (select e, row_number() over (order by o) n from jsonb_array_elements(r.rows) with ordinality z(e, o) where e is distinct from w) x),
                                  'source_url', r.read_url, 'reader', 'native-l3-course-v1', 'prompt_version', r.prompt_version, 'native_read', r.id),
      'proof', jsonb_build_array(
        jsonb_build_object('mime', 'text/html', 'quote', w->>'quote', 'sha256', r.read_sha256, 'final_url', r.read_url, 'retrieved_at', r.created_at,
                           'source', 'native course-page read ' || left(r.id::text, 8), 'locator', 'entry-requirements page linked from the course page — ' || coalesce(w->>'kind', '')),
        jsonb_build_object('mime', 'text/html', 'quote', r.code_quote, 'sha256', r.course_page_sha256, 'final_url', r.course_page_url, 'retrieved_at', r.created_at,
                           'source', 'bound course page ' || left(r.course_page_evidence_id::text, 8), 'locator', 'course page — exact course code'))
        || (select coalesce(jsonb_agg(jsonb_build_object('mime', 'text/html', 'quote', x.e->>'quote', 'sha256', r.read_sha256, 'final_url', r.read_url, 'retrieved_at', r.created_at,
                                     'source', 'native course-page read ' || left(r.id::text, 8), 'locator', 'entry-requirements page linked from the course page — ' || coalesce(x.e->>'kind', ''))
                                     order by x.n), '[]'::jsonb)
              from (select e, row_number() over (order by o) n from jsonb_array_elements(r.rows) with ordinality z(e, o) where e is distinct from w) x)));
    v_reads := v_reads || r.id; v_keys := v_keys || v_key;
  end loop;
  if jsonb_array_length(v_items) = 0 then return jsonb_build_object('submitted', 0, 'skipped', v_skip); end if;
  v_res := security.native_intake_submit_v1('native-l3-course-page',
             'native-l3-course-page:' || to_char(now() at time zone 'Australia/Melbourne', 'YYYYMMDD"T"HH24MI'), v_items);
  update pipeline.native_l3_course_reads x
     set submitted_at = now(),
         intake_item_id = (select i.id from pipeline.structured_intake_items i where i.submitter = 'native-l3-course-page' and i.candidate_key = v_keys[array_position(v_reads, x.id)]),
         submit_note = 'submitted'
   where x.id = any(v_reads);
  return jsonb_build_object('submitted', jsonb_array_length(v_items), 'reads', to_jsonb(v_reads), 'skipped', v_skip, 'intake', v_res);
end $f$;
revoke all on function security.native_l3_course_page_v1() from public, anon, authenticated, service_role;

do $r$
-- the fragments are text of the function body, dollar-quoted as function bodies are
declare d text := pg_get_functiondef('security.structured_intake_record_v1(uuid,jsonb)'::regprocedure);
        f text[] := array[
$function$v_why text[] := '{}'; v_fa jsonb;$function$,
$function$          returning id into v_row;
          insert into pipeline.layer4_review_items($function$,
$function$'url', g.url, 'rows', 1, 'notes'$function$,
$function$|| ')', 300))) end,$function$,
$function$'min_entry_score_basis', v_basis, 'quote', left(v_q, 300)))),$function$,
$function$set provenance = provenance || jsonb_build_object('review_item_id', v_rev) where id = v_row;$function$,
$function$row_ids = case when v_row is null then row_ids else row_ids || v_row end$function$];
        t text[] := array[
$function$v_why text[] := '{}'; v_fa jsonb; v_more jsonb := '[]'::jsonb; v_more_drop jsonb := '[]'::jsonb; v_more_ids uuid[] := '{}'; v_row2 uuid; x2 record; v_pi int; v_pq jsonb;$function$,
$function$          returning id into v_row;
          -- s1508 (native-l3-course-page): the other rows of a complete read wait beside the first, each only when its own quote was proved on the same
          -- stored copy; a row whose quote was not proved is listed as dropped, so the read shows as incomplete (E13) rather than being shortened
          if i.submitter = 'native-l3-course-page' and jsonb_typeof(v_f->'extra_rows') = 'array' then
            for x2 in select e.value r from jsonb_array_elements(v_f->'extra_rows') e loop
              v_pi := case when x2.r->>'proof' ~ '^[0-9]{1,3}$' then (x2.r->>'proof')::int end;
              v_pq := case when v_pi is not null then i.candidate->'proof'->v_pi end;
              if v_pq is not null and v_pq->>'final_url' = v_req->>'final_url'
                 and exists (select 1 from jsonb_array_elements(v_proofs) z where (z.value->>'i')::int = v_pi and (z.value->>'found')::boolean)
                 and coalesce(x2.r->>'kind', '') in ('prior_qualification', 'minimum_grade', 'subject_prerequisite', 'portfolio_interview', 'work_experience', 'other', 'override', 'general_note')
                 and coalesce(x2.r->>'audience', '') in ('international', 'domestic', 'all') then
                insert into catalogue.course_entry_requirements(course_id, kind, audience, description, min_grade, min_entry_score, min_entry_score_basis, quote, source_url, evidence_id, confidence, as_at, status, provenance)
                values (i.course_id, x2.r->>'kind', x2.r->>'audience', left(coalesce(nullif(x2.r->>'description', ''), v_pq->>'quote'), 300), null, null, null, left(v_pq->>'quote', 300),
                        coalesce(v_srcurl, g.url), v_req_ev, v_conf, coalesce(v_cap, current_date), 'proposed',
                        jsonb_build_object('reader', 'structured_intake', 'submitter', i.submitter, 'intake_item_id', i.id, 'verifier', p_result->>'verifier', 'field', 'entry_requirements', 'proof', v_pi))
                returning id into v_row2;
                v_more_ids := v_more_ids || v_row2;
                v_more := v_more || jsonb_build_array(jsonb_build_object('id', v_row2, 'kind', x2.r->>'kind', 'audience', x2.r->>'audience',
                            'description', left(coalesce(nullif(x2.r->>'description', ''), v_pq->>'quote'), 300), 'min_entry_score', null, 'min_entry_score_basis', null, 'quote', left(v_pq->>'quote', 300)));
              else
                v_more_drop := v_more_drop || jsonb_build_array(jsonb_build_object('reason', 'det_other_requirement', 'kind', coalesce(x2.r->>'kind', 'other'),
                                 'quote', left(coalesce(v_pq->>'quote', 'a printed requirement whose quote was not proved on the stored copy'), 300)));
              end if;
            end loop;
          end if;
          insert into pipeline.layer4_review_items($function$,
$function$'url', g.url, 'rows', 1 + jsonb_array_length(v_more), 'notes'$function$,
$function$|| ')', 300))) end || v_more_drop,$function$,
$function$'min_entry_score_basis', v_basis, 'quote', left(v_q, 300))) || v_more),$function$,
$function$set provenance = provenance || jsonb_build_object('review_item_id', v_rev) where id = v_row or id = any(v_more_ids);$function$,
$function$row_ids = case when v_row is null then row_ids else row_ids || v_row || v_more_ids end$function$];
        i int;
begin
  for i in 1 .. array_length(f, 1) loop
    if (length(d) - length(replace(d, f[i], ''))) / length(f[i]) <> 1 then raise exception 'pre-check: fragment % is not where it was read', i; end if;
    d := replace(d, f[i], t[i]);
  end loop;
  execute d;
end $r$;

do $p$
begin
  if position('v_more_ids' in pg_get_functiondef('security.structured_intake_record_v1(uuid,jsonb)'::regprocedure)) = 0 then raise exception 'post-check: the record step is unchanged'; end if;
  if exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r(n)
              where pg_catalog.has_function_privilege(r.n, 'security.native_l3_course_page_v1()'::regprocedure, 'execute')) then
    raise exception 'post-check: a client role can execute the native caller';
  end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
end $p$;
