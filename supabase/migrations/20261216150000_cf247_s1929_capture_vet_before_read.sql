-- CF-247 s1929: design change part H, step 5: every capture of the course page cycle is vetted before it is read.
-- Approval by name, Platform Admin, 12 Dec 2026 07:59 AEDT, in the S1-Build-Admission chat: "the eight-part pull request in COORD-S1's 07:40 line (A to H)
-- ...". Design: claude/design-change-2026-12-12-screenshots-watch-readers.md, part H ("At scale, every capture gets the same vet before it is read. A failure
-- is held with its reason (INTL_MARKER_MISSING, DOMESTIC_VIEW, YEAR_NOT_PRINTED, VARIANT_MISMATCH, SECTION_MISSING:<field>, EMPTY_FRAME), retried once, and
-- never sent to extraction."). Generic engine work; every word is configuration.
--
-- security.capture_vet_v1(course, page text, mapping) checks the stored page text of a fresh capture:
--   EMPTY_FRAME        the text is shorter than capture_vet.min_chars;
--   VARIANT_MISMATCH   the page does not print the course's own CRICOS or course code (GOLD2; security.uniscout_own_code_kind_v1);
--   INTL_MARKER_MISSING the mapping's international marker (page_view.marker, else the setting uniscout.default_marker) is not on the page, unless the
--                      mapping declares no special view (page_view type none or not_found);
--   DOMESTIC_VIEW      the page prints a domestic phrase (reader rule all.capture_domestic_patterns, configuration; empty = no check);
--   SECTION_MISSING:<field> a field's section words (mapping page_view.sections, else uniscout.expected_sections, "field=words") are not on the page.
-- YEAR_NOT_PRINTED is not a vet failure: the reader records "absent on page" for the field (s1902/s1924).
-- In the cycle's read step (security.course_page_cycle_tick_v1, md5-checked), a capture is read only once its page text exists (asked first, $0); a
-- whole-page failure (the first four) is held in the field check ledger for fees, intakes and English (CAPTURE_<REASON>, source capture_vet), captured
-- again once (capture_vet.retries) and never sent to extraction; a SECTION_MISSING field is held for that field only, and the page is still read for the
-- others. A page with no page text after capture_vet.text_wait_minutes is held NO_PAGE_TEXT. capture_vet.enabled switches the vet off (read as before).
-- Steps 1 to 4 of part H (representative sample and one recipe-and-mapping verdict before release) are not in this change.
-- Replaces: fresh captures sent to extraction unvetted
-- Retires: nothing
-- G1: no new job (the cycle's own read step). G2: settings below. G3: no consumer object. Nothing dropped or deleted. No security.d74_ function changed.

do $$
begin
  if (select md5(prosrc) from pg_proc where proname = 'course_page_cycle_tick_v1' and pronamespace = 'security'::regnamespace) <> '996da6084b019e8fa18d7d10a08bd97a' then
    raise exception 's1929: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1920)';
  end if;
end $$;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'capture_vet.enabled', 'Capture vet: on', '1 vets every fresh capture of the course page cycle before it is read; 0 reads it unvetted (as before).',
        'number', to_jsonb(1), 0, 1, 'switch', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3980, 'CF-247 s1929 (Platform Admin approval 12 Dec 2026 07:59, part H)'),
       ('pipeline', 'capture_vet.min_chars', 'Capture vet: shortest page text that is not an empty frame',
        'A stored page whose text is shorter than this is EMPTY_FRAME and is not read.', 'number', to_jsonb(500), 50, 20000, 'characters', 'Course page cycle',
        'security.capture_vet_v1', 3981, 'CF-247 s1929 (part H)'),
       ('pipeline', 'capture_vet.retries', 'Capture vet: captures again after a failed vet',
        'How many times a course page that failed the vet is captured again before it stays held.', 'number', to_jsonb(1), 0, 5, 'captures', 'Course page cycle',
        'security.course_page_cycle_tick_v1', 3982, 'CF-247 s1929 (part H)'),
       ('pipeline', 'capture_vet.text_wait_minutes', 'Capture vet: minutes to wait for page text',
        'A fresh capture with no page text after this many minutes is held NO_PAGE_TEXT.', 'number', to_jsonb(60), 5, 1440, 'minutes', 'Course page cycle',
        'security.course_page_cycle_tick_v1', 3983, 'CF-247 s1929 (part H)')
on conflict do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'capture_domestic_patterns', 'Capture vet: words that show a domestic page',
        'Regular expression fragments (case ignored). A fresh capture that prints one of these is DOMESTIC_VIEW and is not read. Empty: no check.',
        'regex_list', null, 0, 'patterns', 'security.capture_vet_v1', true, 95, 'CF-247 s1929')
on conflict do nothing;

alter table pipeline.course_page_cycle_state add column if not exists vet_failures integer not null default 0;
alter table pipeline.course_page_cycle_state add column if not exists vet_reason text;

create or replace function security.capture_vet_v1(p_course uuid, p_text text, p_mapping jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'pg_catalog', 'public'
as $function$
-- CF-247 s1929 (part H): the vet of a fresh capture's page text: {"fail": whole-page reason or null, "sections_missing": [fields]}
declare v_provider uuid := (select c.provider_id from catalogue.courses c where c.id = p_course);
  v_type text := lower(coalesce(p_mapping->'page_view'->>'type', ''));
  v_marker text := coalesce(nullif(p_mapping->'page_view'->>'marker', ''), security.toolset_setting('pipeline', 'uniscout.default_marker') #>> '{}');
  v_dom text := security.mapping_autobuild_alt_v1(security.reader_rule_v1(v_provider, 'all', 'capture_domestic_patterns', '[]'::jsonb));
  v_sections jsonb := case when jsonb_typeof(p_mapping->'page_view'->'sections') = 'array' then p_mapping->'page_view'->'sections'
                           else coalesce(security.toolset_setting('pipeline', 'uniscout.expected_sections'), '[]'::jsonb) end;
  v_missing jsonb := '[]'::jsonb; x text;
begin
  if coalesce(length(p_text), 0) < security.pipeline_num_v1('capture_vet.min_chars', 500) then return jsonb_build_object('fail', 'EMPTY_FRAME'); end if;
  if security.uniscout_own_code_kind_v1(p_course, p_text) is null then return jsonb_build_object('fail', 'VARIANT_MISMATCH'); end if;
  if v_type not in ('none', 'not_found') and v_marker is not null and not (p_text ~* v_marker) then return jsonb_build_object('fail', 'INTL_MARKER_MISSING'); end if;
  if v_dom is not null and p_text ~* v_dom then return jsonb_build_object('fail', 'DOMESTIC_VIEW'); end if;
  for x in select jsonb_array_elements_text(case when jsonb_typeof(v_sections) = 'array' then v_sections else '[]'::jsonb end) loop
    if strpos(x, '=') > 1 and not (p_text ~* substr(x, strpos(x, '=') + 1)) then v_missing := v_missing || to_jsonb(split_part(x, '=', 1)); end if;
  end loop;
  return jsonb_build_object('fail', null, 'sections_missing', v_missing);
end
$function$;
revoke all on function security.capture_vet_v1(uuid, text, jsonb) from public, anon, authenticated;

do $$
declare v_def text; v_a int; v_b int; v_new text;
  v_start text := E'  for s in\n    select t.provider_id, array_agg(t.evidence_id order by o.rk, t.course_id) ids\n';
  v_end text := E'  -- CF-247 s1914: courses due for a capture now';
begin
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_start, ''))) / length(v_start) <> 1 or (length(v_def) - length(replace(v_def, v_end, ''))) / length(v_end) <> 1 then
    raise exception 's1929: the read step of security.course_page_cycle_tick_v1 was not found once';
  end if;
  v_a := strpos(v_def, v_start); v_b := strpos(v_def, v_end);
  v_new := $blk$  -- CF-247 s1929 (part H): page text first; each capture is vetted on it; a whole-page failure is held, captured again once and never read
  perform set_config('cf.capture_vet_error', '0', true);
  if security.pipeline_num_v1('capture_vet.enabled', 1) >= 1 then
    declare vt record; v_vet jsonb; v_held jsonb := '[]'::jsonb; v_secs jsonb := '[]'::jsonb; v_wait integer := security.pipeline_num_v1('capture_vet.text_wait_minutes', 60)::integer;
            v_retries integer := security.pipeline_num_v1('capture_vet.retries', 1)::integer;
    begin
      for vt in
        select t.course_id, t.provider_id, t.evidence_id, t.updated_at, t.vet_failures,
               (select r.output->>'text' from pipeline.reader_job_results r where r.evidence_id = t.evidence_id and r.route = 'page_text_v1' and r.status = 'ok'
                 order by r.recorded_at desc limit 1) txt,
               security.d74_active_mapping_v1(t.provider_id, 'fees') m
          from pipeline.course_page_cycle_state t join unnest(v_prov, v_rk, v_open) o(provider_id, rk, view_open) using (provider_id)
         where t.evidence_id is not null and t.read_at is null and t.vet_reason is null
         order by o.rk, t.course_id
         limit greatest(1, v_reads)
      loop
        exit when clock_timestamp() >= v_cut;
        if vt.txt is null then
          if vt.updated_at < now() - make_interval(mins => v_wait) then
            update pipeline.course_page_cycle_state set vet_reason = 'NO_PAGE_TEXT', read_at = now(), updated_at = now() where course_id = vt.course_id;
            v_held := v_held || jsonb_build_array(jsonb_build_object('c', vt.course_id, 'p', vt.provider_id, 'e', vt.evidence_id, 'r', 'NO_PAGE_TEXT'));
          end if;
          continue;  -- its page text is asked below; it is vetted once the text exists
        end if;
        v_vet := security.capture_vet_v1(vt.course_id, vt.txt, coalesce(vt.m, '{}'::jsonb));
        if v_vet->>'fail' is not null then
          if vt.vet_failures < v_retries then
            update pipeline.course_page_cycle_state set vet_failures = vet_failures + 1, capture_at = null, capture_crawl_id = null, evidence_id = null,
                   capture_outcome = 'vet_' || lower(v_vet->>'fail'), updated_at = now() where course_id = vt.course_id;
          else
            update pipeline.course_page_cycle_state set vet_reason = v_vet->>'fail', read_at = now(), capture_outcome = 'vet_' || lower(v_vet->>'fail'), updated_at = now()
             where course_id = vt.course_id;
          end if;
          v_held := v_held || jsonb_build_array(jsonb_build_object('c', vt.course_id, 'p', vt.provider_id, 'e', vt.evidence_id, 'r', v_vet->>'fail'));
        elsif jsonb_array_length(coalesce(v_vet->'sections_missing', '[]'::jsonb)) > 0 then
          update pipeline.course_page_cycle_state set vet_reason = 'ok', updated_at = now() where course_id = vt.course_id;
          v_secs := v_secs || jsonb_build_array(jsonb_build_object('c', vt.course_id, 'p', vt.provider_id, 'e', vt.evidence_id, 'f', v_vet->'sections_missing'));
        else
          update pipeline.course_page_cycle_state set vet_reason = 'ok', updated_at = now() where course_id = vt.course_id;
        end if;
      end loop;
      -- the outcome of each held capture (whole page: fees, intakes and English; a missing section: that field) in the field check ledger
      perform security.field_check_apply_v1(coalesce((
        select jsonb_agg(jsonb_build_object('course_id', h->>'c', 'field', f, 'reporting_year', v_year, 'provider_id', h->>'p', 'evidence_id', h->>'e',
                 'outcome', 'held', 'held_reason', 'CAPTURE_' || (h->>'r'), 'changed_by', 'engine', 'source_kind', 'capture_vet', 'source_id', h->>'e',
                 'detail', jsonb_build_object('vet', h->>'r')))
          from jsonb_array_elements(v_held) h cross join unnest(array['fees', 'intakes', 'english']) f) || coalesce((
        select jsonb_agg(jsonb_build_object('course_id', h->>'c', 'field', f, 'reporting_year', v_year, 'provider_id', h->>'p', 'evidence_id', h->>'e',
                 'outcome', 'held', 'held_reason', 'CAPTURE_SECTION_MISSING', 'changed_by', 'engine', 'source_kind', 'capture_vet', 'source_id', h->>'e',
                 'detail', jsonb_build_object('vet', 'SECTION_MISSING:' || f)))
          from jsonb_array_elements(v_secs) h cross join jsonb_array_elements_text(h->'f') f), '[]'::jsonb), '[]'::jsonb));
    exception when others then
      -- a vet that cannot run never stops the reads: this tick reads as before and the error is reported
      perform set_config('cf.capture_vet_error', '1', true);
      v_errs := v_errs || jsonb_build_array(jsonb_build_object('step', 'capture_vet', 'why', left(sqlerrm, 200)));
    end;
  end if;
  for s in
    select t.provider_id, array_agg(t.evidence_id order by o.rk, t.course_id) ids
$blk$;
  v_def := substr(v_def, 1, v_a - 1) || v_new || substr(v_def, v_a + length(v_start));
  -- the read itself takes only vetted captures (or every capture when the vet is off); captures with no page text yet get it asked
  v_def := replace(v_def, E'     where t.evidence_id is not null and t.read_at is null\n     group by t.provider_id, o.rk order by o.rk\n',
                          E'     where t.evidence_id is not null and t.read_at is null\n       and (security.pipeline_num_v1(''capture_vet.enabled'', 1) < 1 or t.vet_reason = ''ok'' or current_setting(''cf.capture_vet_error'', true) = ''1''\n            or not exists (select 1 from pipeline.reader_job_results r where r.evidence_id = t.evidence_id and r.route = ''page_text_v1''))  -- CF-247 s1929\n     group by t.provider_id, o.rk order by o.rk\n');
  v_def := replace(v_def, E'    begin\n      v_res := public.svc_ondemand_submit_v1(s.provider_id, ''fields_v1'', v_ids, null, null, v_year,',
                          E'    -- CF-247 s1929: a capture still waiting for its page text is not read yet\n    v_ids := array(select e from unnest(v_ids) e where security.pipeline_num_v1(''capture_vet.enabled'', 1) < 1 or current_setting(''cf.capture_vet_error'', true) = ''1''\n                     or exists (select 1 from pipeline.course_page_cycle_state t2 where t2.evidence_id = e and t2.vet_reason = ''ok''));\n    continue when cardinality(v_ids) = 0;\n    begin\n      v_res := public.svc_ondemand_submit_v1(s.provider_id, ''fields_v1'', v_ids, null, null, v_year,');
  execute v_def;
  if (select count(*) from regexp_matches((select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure), 'CF-247 s1929', 'g')) <> 3 then
    raise exception 's1929: the read step change did not take in full';
  end if;
end $$;

-- a capture taken again after a failed vet starts its vet afresh; a vet result is kept until the course is captured again
create or replace function security.capture_vet_reset_tg_v1()
returns trigger
language plpgsql
set search_path to 'pg_catalog', 'public'
as $function$
begin
  -- CF-247 s1929: a new evidence row for the course's capture clears the last vet result (the new page is vetted on its own)
  if new.evidence_id is distinct from old.evidence_id and new.evidence_id is not null then new.vet_reason := null; end if;
  return new;
end
$function$;
create or replace trigger capture_vet_reset before update of evidence_id on pipeline.course_page_cycle_state for each row execute function security.capture_vet_reset_tg_v1();
