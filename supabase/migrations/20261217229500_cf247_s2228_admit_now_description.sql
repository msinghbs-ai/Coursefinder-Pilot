-- CF-247 s2228 AdmitNow-Field-Description (approved 20 Dec 2026, release 116 item 4; scope release 342 §6, decision A15; brought forward by
-- COORD-S1 release 370 §1, 28 Dec 2026 22:05 AEDT). General writer; no catalogue value (no university, address, code, word list, amount or date).
--   * What it writes: a course's own overview passage, read by the description_v1 reader from the course's own bound page, into
--     catalogue.courses.description when that is blank. Only `read` passages from a section (`source = section`); a `read_meta` passage (the
--     page's summary line) and every other reader status stay held, by name.
--   * The text is the passage's whole opening sentences, in order, within the live limits (settings enrich.course_description_max_chars and
--     enrich.course_description_max_sentences, unchanged). Never cut inside a sentence, never reworded; runs of white space become one space.
--     A passage whose first sentence alone is over the limit is held (DESCRIPTION_FIRST_SENTENCE_OVER_LIMIT).
--   * Proofs, each held by name when it fails (the existing D74 description writer's proofs, on the course's own passage):
--     the course is active, its description blank, no manual lock and no waiting description item in Layer 4; its page is bound
--     (pipeline.coverage_course_pages) to a retained own-host copy; identity on that copy names exactly this course
--     (security.stored_copy_identity_v1); the newest description_v1 reading and a complete page_text_v1 reading are of those same bytes;
--     every kept sentence is printed on that page text; the shape and wording check security.description_text_check_v1 passes (A15: no
--     copy-run check, so a sentence is never refused for matching its page); no other active course of the university has the same text,
--     and no earlier course in the same call.
--   * The write, as the existing writer: the machine-rule Layer 4 decision under the standing policy (Platform Admin decision 10 Nov 2026;
--     system account, actor_kind machine, never a person's identity), the one guarded update read back (a manual lock or another owner's
--     fence puts the old text back, and that holds the course: FIELD_NOT_WRITTEN), a pilot_write_v1 receipt with its reverse, and a row in
--     pipeline.course_description_machine_admissions so security.course_description_machine_withdraw_v1 (a named person, a reason) puts
--     the blank back. Published with security.gdam_publish_v1 (courses, descriptions); both consumer feeds read back (website v2 and v3,
--     read only): `matched`, `lag` or `not_in_feed` is recorded; a feed showing different text stops that course and nothing is kept.
--   * Called on demand for named courses (service role); at most admit_now.description_courses_per_call courses a call (G2 setting, new).
--     No job, no schedule, no switch. Nothing is written by this migration.
-- G3 untouched: the consumer functions are only called to read back. Nothing dropped or deleted. No temporary objects. No table.
-- Replaces: nothing (the D74 description writer on description_summary_v1 readings stays as it is)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2228-admit-now-description-contract.spec.mjs; rolled-back database test supabase/tests/s2228_admit_now_description.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.stored_copy_identity_v1(uuid,uuid)') is null
     or to_regprocedure('security.description_text_check_v1(text,text)') is null
     or to_regprocedure('security.gdam_printed_v1(text,text)') is null
     or to_regprocedure('security.gdam_publish_v1(uuid[],text,text)') is null
     or to_regprocedure('security.page_text_complete_v1(uuid,text)') is null
     or to_regprocedure('security.provider_page_host_v1(uuid,text)') is null
     or to_regprocedure('security.course_description_machine_withdraw_v1(uuid,text,uuid)') is null
     or to_regprocedure('security.system_actor_id()') is null
     or to_regprocedure('public.website_v2_course(text)') is null
     or to_regprocedure('public.website_v3_course(text)') is null then
    raise exception 's2228 pre-flight: a function this writer calls is missing';
  end if;
  if to_regprocedure('security.admit_now_description_v1(uuid[],text)') is not null then
    raise exception 's2228 pre-flight: security.admit_now_description_v1 already exists';
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'admit_now.description_courses_per_call', 'Admit now descriptions: courses in one call',
        'The most courses one call of the Admit now description writer takes. A longer list is sent in several calls.',
        'number', '200'::jsonb, '1', '1000', 'courses', 627, 'Descriptions', 'security.admit_now_description_v1',
        'CF-247 s2228 AdmitNow-Field-Description (COORD-S1 release 370 §1)')
on conflict do nothing;

-- the passage's whole opening sentences within the live limits; never cut inside a sentence, never reworded
create or replace function security.description_passage_lead_v1(p_passage text)
returns jsonb
language plpgsql
stable
set search_path = ''
as $f$
declare
  v_norm text := btrim(regexp_replace(coalesce(p_passage, ''), '\s+', ' ', 'g'));
  v_max int := security.pipeline_num_v1('enrich.course_description_max_chars', 360)::int;
  v_smax int := security.pipeline_num_v1('enrich.course_description_max_sentences', 2)::int;
  v_pieces text[]; v_sents text[] := '{}'; v_kept text[] := '{}'; v_text text := ''; v_carry text := ''; s text;
begin
  if v_norm = '' then return jsonb_build_object('text', null, 'reason', 'DESCRIPTION_EMPTY', 'available', 0); end if;
  -- a sentence ends at a run of . ! or ? followed by a space and a capital letter or digit (an opening quote or bracket allowed), or the end.
  -- A piece ending in a short capitalised word or a dotted abbreviation ("Dr.", "UK.", "B.A.") is joined to the next piece: joining never
  -- cuts a sentence, it only keeps two together. Words after a run that does not end a sentence ("e.g. the") stay in the same sentence.
  -- only the opening is read: the limit and a little more, to see where the next sentence starts. When the passage is longer than that, the
  -- end of the window is not the end of a sentence, so only a capital or digit after the run ends one there.
  if length(v_norm) > v_max + 400 then  -- fixed: the window past the limit, enough to see the next sentence start
    v_pieces := array(select btrim(m[1]) from regexp_matches(left(v_norm, v_max + 400), '(\S.*?[.!?]+)(?=\s+["''(\[]?[[:upper:][:digit:]])', 'g') m);  -- fixed: same window
  else
    v_pieces := array(select btrim(m[1]) from regexp_matches(v_norm, '(\S.*?[.!?]+)(?=\s+["''(\[]?[[:upper:][:digit:]]|\s*$)', 'g') m);
  end if;
  foreach s in array coalesce(v_pieces, '{}'::text[]) loop
    v_carry := case when v_carry = '' then s else v_carry || ' ' || s end;
    if v_carry !~ '(^|\s)([[:upper:]][[:alpha:]]?|([[:alpha:]]\.)+[[:alpha:]]?)\.$' then
      v_sents := v_sents || v_carry; v_carry := '';
    end if;
  end loop;
  foreach s in array v_sents loop
    exit when cardinality(v_kept) >= v_smax;
    exit when length(case when v_text = '' then s else v_text || ' ' || s end) > v_max;
    v_kept := v_kept || s;
    v_text := case when v_text = '' then s else v_text || ' ' || s end;
  end loop;
  if cardinality(v_kept) = 0 then
    return jsonb_build_object('text', null, 'available', coalesce(cardinality(v_sents), 0),
                              'reason', case when coalesce(cardinality(v_sents), 0) = 0 then 'DESCRIPTION_NO_SENTENCES' else 'DESCRIPTION_FIRST_SENTENCE_OVER_LIMIT' end);
  end if;
  -- the kept text is the passage's own opening, as printed (only white space made single)
  if position(v_text in v_norm) <> 1 then
    return jsonb_build_object('text', null, 'reason', 'DESCRIPTION_NOT_OPENING', 'available', cardinality(v_sents));
  end if;
  return jsonb_build_object('text', v_text, 'sentences', to_jsonb(v_kept), 'kept', cardinality(v_kept), 'available', cardinality(v_sents),
                            'limits', jsonb_build_object('max_chars', v_max, 'max_sentences', v_smax));
end $f$;

comment on function security.description_passage_lead_v1(text) is
  'CF-247 s2228: the whole opening sentences of a description_v1 passage within enrich.course_description_max_chars and _max_sentences; never cut inside a sentence, never reworded.';

-- the proofs for named courses: one row each, ROW_VERIFIED or the named reason it is held
create or replace function security.admit_now_description_proofs_v1(p_courses uuid[])
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, sha256 text, storage_path text, captured_at timestamptz,
               description text, sentences jsonb, reason text, detail text)
language sql
stable
set search_path = ''
as $f$
  with req as materialized (
    select distinct x id from unnest(coalesce(p_courses, '{}'::uuid[])) x where x is not null),
  base as materialized (
    select r.id course_id, c.provider_id, c.lifecycle_status, nullif(btrim(coalesce(c.description, '')), '') cur,
           g.status bind_status, g.evidence_id,
           e.source_url, e.content_hash, e.storage_path, e.captured_at
      from req r
      left join catalogue.courses c on c.id = r.id
      left join pipeline.coverage_course_pages g on g.course_id = r.id and g.status = 'bound'
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id),
  judged as materialized (
    select b.*,
           (select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = b.course_id), 'basis', min(i.basis))
              from security.stored_copy_identity_v1(b.provider_id, b.evidence_id) i where b.evidence_id is not null) ident,
           (select jsonb_build_object('job_id', q.job_id, 'output', q.output) from pipeline.reader_job_results q
             where q.evidence_id = b.evidence_id and q.route = 'description_v1' and q.status = 'ok' and q.evidence_sha256 is not distinct from b.content_hash
             order by q.recorded_at desc limit 1) rd,
           (select t.output from pipeline.reader_job_results t
             where t.evidence_id = b.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from b.content_hash
             order by t.recorded_at desc limit 1) pt
      from base b),
  lead as materialized (
    select j.*, case when j.rd->'output'->>'status' = 'read' and j.rd->'output'->>'source' = 'section'
                     then security.description_passage_lead_v1(j.rd->'output'->>'passage') end ld
      from judged j),
  checked as materialized (
    select l.*, case when l.ld->>'text' is not null then security.description_text_check_v1('course', l.ld->>'text') end shape
      from lead l),
  decided as materialized (
    select k.*, case
           when k.provider_id is null then 'COURSE_UNKNOWN'
           when k.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
           when k.cur is not null then 'FIELD_ALREADY_FILLED'
           when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = k.course_id and m.field in ('description', 'course_description', 'all')) then 'MANUAL_LOCK'
           when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = k.course_id
                          and i.field_code = 'course_description_first_read' and i.status = 'pending') then 'LAYER4_PENDING'
           when k.evidence_id is null then 'NO_BOUND_PAGE'
           when k.storage_path is null or k.content_hash is null then 'RETAINED_HASH_MISMATCH'
           when security.provider_page_host_v1(k.provider_id, k.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
           when coalesce((k.ident->>'n')::int, 0) <> 1 or (k.ident->>'this')::boolean is distinct from true then 'IDENTITY_NOT_THIS_COURSE'
           when k.rd is null then 'DESCRIPTION_NOT_READ'
           when k.rd->'output'->>'status' is distinct from 'read' then 'DESCRIPTION_' || upper(coalesce(k.rd->'output'->>'status', 'no_status'))
           when k.rd->'output'->>'source' is distinct from 'section' then 'DESCRIPTION_SOURCE_' || upper(coalesce(k.rd->'output'->>'source', 'none'))
           when k.ld->>'text' is null then coalesce(k.ld->>'reason', 'DESCRIPTION_NO_SENTENCES')
           when k.pt is null or coalesce(k.pt->>'text', '') = '' or not coalesce(security.page_text_complete_v1(k.evidence_id, k.content_hash), false) then 'PAGE_TEXT_NOT_READ'
           when exists (select 1 from jsonb_array_elements_text(k.ld->'sentences') s where not coalesce(security.gdam_printed_v1(k.pt->>'text', s), false))
             then case when coalesce((k.pt->>'text_truncated')::boolean, false) then 'PAGE_TEXT_TRUNCATED' else 'QUOTE_NOT_ON_PAGE' end
           when coalesce(jsonb_array_length(k.shape->'banned'), 0) > 0 then 'DESCRIPTION_POLICY'
           when not coalesce((k.shape->>'ok')::boolean, false) then 'DESCRIPTION_SHAPE'
           when exists (select 1 from catalogue.courses o where o.provider_id = k.provider_id and o.id <> k.course_id and o.lifecycle_status = 'active'
                          and lower(btrim(o.description)) = lower(k.ld->>'text')) then 'DUPLICATE_TEXT'
           else 'ROW_VERIFIED' end reason
      from checked k)
  select d.course_id, d.provider_id, d.evidence_id, nullif(d.rd->>'job_id', '')::uuid, d.source_url, d.content_hash, d.storage_path, d.captured_at,
         d.ld->>'text', coalesce(d.ld->'sentences', '[]'::jsonb), d.reason,
         case
           when d.reason = 'IDENTITY_NOT_THIS_COURSE' then 'identity rows ' || coalesce(d.ident->>'n', '0') || case when (d.ident->>'this')::boolean is false then ', names another course' else '' end
           when d.reason in ('DESCRIPTION_SHAPE', 'DESCRIPTION_POLICY') then d.shape->>'problems'
           when d.reason in ('ROW_VERIFIED', 'DUPLICATE_TEXT', 'QUOTE_NOT_ON_PAGE', 'PAGE_TEXT_TRUNCATED')
             then 'sentences kept ' || coalesce(d.ld->>'kept', '0') || ' of ' || coalesce(d.ld->>'available', '0')
           when d.reason in ('DESCRIPTION_FIRST_SENTENCE_OVER_LIMIT', 'DESCRIPTION_NO_SENTENCES', 'DESCRIPTION_NOT_OPENING')
             then 'sentences in the opening read ' || coalesce(d.ld->>'available', '0')
         end
    from decided d
$f$;

comment on function security.admit_now_description_proofs_v1(uuid[]) is
  'CF-247 s2228: proofs for the Admit now description writer, one row per named course: ROW_VERIFIED or the named reason it is held.';

-- the writer: the proven opening of the course's own passage into a blank description, with receipt, reverse and both feeds read back
create or replace function security.admit_now_description_v1(p_courses uuid[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $f$
declare
  item record; c catalogue.courses%rowtype; v_item uuid; v_dec uuid; v_receipt bigint; v_adm uuid; n int; v_msg text; v_disp text;
  v_max int := greatest(1, security.pipeline_num_v1('admit_now.description_courses_per_call', 200)::int);
  v_sys uuid := security.system_actor_id();  -- the system automation account that records machine-rule Layer 4 decisions
  v_rule constant text := 'admitnow-description-v1';
  v_ref constant text := 'CF-247 s2228 AdmitNow-Field-Description (approved 20 Dec 2026, release 116 item 4; A15; COORD-S1 release 370 §1); machine admission of first course descriptions: Platform Admin decision 10 Nov 2026';
  v_rows jsonb := '[]'::jsonb; v_counts jsonb := '{}'::jsonb; v_done uuid[] := '{}'; v_texts text[] := '{}'; v_pub jsonb; v2 jsonb; v3 jsonb; v_c2 text; v_c3 text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if v_sys is null then raise exception 'the system automation account is not set up; nothing was written'; end if;
  if cardinality(p_courses) > v_max then
    raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.description_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023';
  end if;
  for item in select * from security.admit_now_description_proofs_v1(p_courses) p order by p.provider_id, p.course_id loop
    v_disp := item.reason; v_item := null; v_dec := null; v_receipt := null;
    -- no two courses of a university get the same text in one call
    if v_disp = 'ROW_VERIFIED' and lower(item.description) = any (v_texts) then v_disp := 'DUPLICATE_TEXT'; end if;
    if v_disp = 'ROW_VERIFIED' then
      begin
        select * into c from catalogue.courses where id = item.course_id for update;
        insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
        values ('course', item.course_id, 'course_description_first_read', item.evidence_id, jsonb_build_object('description', null),
                jsonb_build_object('description', item.description, 'reader', 'description_v1', 'reader_job_id', item.job_id, 'sentences', item.sentences, 'url', item.url),
                jsonb_build_object('source', 'admit_now_description', 'reason', btrim(p_reason)), '{}'::jsonb, 'pending',
                'Admit now proved the course''s own overview passage on its bound page (identity, every sentence printed on the same copy, shape and wording, no duplicate)', v_ref)
        returning id into v_item;
        update catalogue.courses x set description = item.description, updated_at = now()
         where x.id = item.course_id and nullif(btrim(coalesce(x.description, '')), '') is null;
        get diagnostics n = row_count;
        if n <> 1 or (select x.description from catalogue.courses x where x.id = item.course_id) is distinct from item.description then
          raise exception 'adesc:FIELD_NOT_WRITTEN';
        end if;
        update pipeline.layer4_review_items set status = 'approved', decided_at = now() where id = v_item;
        insert into pipeline.layer4_decisions(review_item_id, action, actor_id, reason, before_value, proposed_value, final_value, evidence_id, layer2_state, layer3_state, change_control_ref)
        values (v_item, 'approve', v_sys,
                'Auto (Admit now description writer): the opening sentences of the course''s own overview passage, read from its bound own page and proven on the same copy (identity, every sentence printed, shape and wording, no duplicate). Not a person''s decision.',
                jsonb_build_object('description', null), jsonb_build_object('description', item.description), jsonb_build_object('description', item.description), item.evidence_id,
                jsonb_build_object('machine_rule', v_rule, 'actor_kind', 'machine'), '{}'::jsonb, v_ref)
        returning id into v_dec;
        insert into pipeline.admin_control_events(area, action, target, detail)
        values ('courses', 'pilot_write_v1', item.course_id::text,
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'AdmitNow', 'method', 'passage_opening', 'table', 'catalogue.courses', 'field', 'description',
                  'write', 'update', 'row_id', item.course_id, 'course_id', item.course_id, 'provider_id', item.provider_id, 'reader_job_id', item.job_id,
                  'review_item_id', v_item, 'decision_id', v_dec, 'before', jsonb_build_object('description', null), 'after', jsonb_build_object('description', item.description),
                  'quotes', item.sentences,
                  'evidence', jsonb_build_object('id', item.evidence_id, 'sha256', item.sha256, 'url', item.url, 'storage_path', item.storage_path, 'captured_at', item.captured_at),
                  'decision', v_ref, 'reason', btrim(p_reason), 'reversible', true, 'reverse', jsonb_build_object('description', null),
                  'reverse_route', 'security.course_description_machine_withdraw_v1'))
        returning id into strict v_receipt;
        insert into pipeline.course_description_machine_admissions (course_id, provider_id, review_item_id, rule, outcome, reason_code, reason, before_description, after_description, text_md5,
               evidence_id, content_hash, source_url, storage_path, worker, checks, recovery, actor)
        values (item.course_id, item.provider_id, v_item, v_rule, 'admitted', 'admitted', btrim(p_reason), null, item.description, md5(item.description),
                item.evidence_id, item.sha256, item.url, item.storage_path, 'description_v1',
                jsonb_build_object('decision_id', v_dec, 'receipt_id', v_receipt, 'reader_job_id', item.job_id, 'sentences', item.sentences, 'detail', item.detail),
                'Withdraw with public.admin_course_description_machine_withdraw_v1(course, reason) (Platform Admin): puts the empty description back if no person changed it and no lock was added since.',
                v_sys)
        returning id into v_adm;
        v_disp := 'ADMITTED';
        v_done := v_done || item.course_id; v_texts := v_texts || lower(item.description);
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := case when v_msg like 'adesc:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end;
        v_item := null; v_dec := null; v_receipt := null; v_adm := null;
      end;
    end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    v_rows := v_rows || jsonb_build_object('course_id', item.course_id, 'provider_id', item.provider_id, 'outcome', v_disp,
                                           'detail', case when v_disp = 'WRITE_REFUSED' then left(v_msg, 300) else item.detail end,  -- fixed: display width of a refusal message
                                           'evidence_id', item.evidence_id, 'receipt_id', v_receipt, 'decision_id', v_dec,
                                           'chars', case when v_disp = 'ADMITTED' then length(item.description) end);
  end loop;
  if cardinality(v_done) > 0 then
    v_pub := security.gdam_publish_v1(v_done, 'courses', 'descriptions');
    -- both consumer feeds read back (read only); a feed showing other text stops the whole call, so nothing is kept
    for c in select * from catalogue.courses x where x.id = any (v_done) loop
      begin v2 := public.website_v2_course(c.stable_key); exception when others then v2 := null; end;
      begin v3 := public.website_v3_course(c.stable_key); exception when others then v3 := null; end;
      v_c2 := case when v2 is null then 'error' when v2 ? 'error' then 'not_in_feed' when v2->'item'->>'description' = c.description then 'matched'
                   when nullif(btrim(v2->'item'->>'description'), '') is null then 'lag' else 'mismatch' end;
      v_c3 := case when v3 is null then 'error' when v3 ? 'error' then 'not_in_feed' when v3->'item'->>'description' = c.description then 'matched'
                   when nullif(btrim(v3->'item'->>'description'), '') is null then 'lag' else 'mismatch' end;
      if 'mismatch' in (v_c2, v_c3) then
        raise exception 'adesc:CONSUMER_MISMATCH: a feed shows other text for course % after the write (v2 %, v3 %); nothing was kept', c.id, v_c2, v_c3;
      end if;
      update pipeline.course_description_machine_admissions a set consumer_check = v_c2, consumer_checked_at = now(),
             checks = a.checks || jsonb_build_object('consumer_v2', v_c2, 'consumer_v3', v_c3)
       where a.course_id = c.id and a.rule = v_rule and a.outcome = 'admitted' and a.withdrawn_at is null;
      v_rows := (select jsonb_agg(case when r->>'course_id' = c.id::text then r || jsonb_build_object('consumer_v2', v_c2, 'consumer_v3', v_c3) else r end)
                   from jsonb_array_elements(v_rows) r);
    end loop;
  end if;
  return jsonb_build_object('rule', v_rule, 'counts', v_counts, 'admitted', coalesce((v_counts->>'ADMITTED')::int, 0), 'rows', v_rows, 'publish', v_pub);
end $f$;

comment on function security.admit_now_description_v1(uuid[], text) is
  'CF-247 s2228 AdmitNow-Field-Description: writes the proven opening sentences of each named course''s own description_v1 passage into a blank description, with a machine-rule Layer 4 decision, a pilot_write_v1 receipt, a withdraw route and both feeds read back. Service role only.';

revoke all on function security.description_passage_lead_v1(text) from public;
revoke all on function security.admit_now_description_proofs_v1(uuid[]) from public;
revoke all on function security.admit_now_description_v1(uuid[], text) from public;
grant execute on function security.description_passage_lead_v1(text) to service_role;
grant execute on function security.admit_now_description_proofs_v1(uuid[]) to service_role;
grant execute on function security.admit_now_description_v1(uuid[], text) to service_role;
