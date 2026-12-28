-- CF-247 s2230 EntryGate-ProvenRowsGoLive (named by COORD-S1 under item 2 of 26 Dec 2026, release 354 §2, brought forward by release 380 §3;
-- Platform Admin 26 Dec 2026 decision 9: entry rows go live when each one matches a quote on the stored page). General engine fix; no catalogue
-- value (no university, address, code, word list, amount or date); no screen, no consumer object, setting, table, index, job or schedule.
--   * Cause: security.entry_matrix_gate_v1 (D-R3) held a whole entry table when the reader dropped one printed row that no admitted row covers
--     (for example a country it could not name). Every row that passes every row rule waited with it, for the machine path
--     (security.aer_matrix_machine_check_v1: gate_incomplete) and for a person's Approve or Approve except
--     (security.entry_matrix_review_apply_v1).
--   * Now: the dropped rows (`dropped_lost`) and the countries left with no row (`countries_missing`) stay on the gate's result, and are named
--     in a new `gaps` list; they no longer make the read incomplete and no longer stop Approve except. The machine check records the gate's
--     gaps, dropped rows and missing countries in the checks of its decision.
--   * Still a full stop, unchanged: a read that has not finished, a read not of the source's current stored copy, the reader's own
--     completeness verdict, rows changed since the read, a qualification row whose course is not linked, two waiting rows with one identity;
--     and every row rule (flagged rows still wait, or are left out by Approve except or the machine's exclusions).
--   * Not changed: the machine check's every other rule (a change to an admitted table stays with a person; confidence, quote, level,
--     minimum, duplicates, conflicts, the audit sample). No row is written, withdrawn or moved here.
-- Live definitions replaced (read 29 Dec 2026 03:1x AEDT; the migration stops if either differs):
--   security.entry_matrix_gate_v1(uuid, uuid[])   prosrc md5 3f71a68f69866c3f784431c970353f3a (functiondef 57b0560c); new 832496f19d3e3f8b79c82f402d4f50e7
--   security.aer_matrix_machine_check_v1(uuid)    prosrc md5 bcd549d429c3f35f6f1be026245c3f57 (functiondef 31d61426); new aecf6de31bad400aabc01924c71a8464
-- G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects. No table.
-- Replaces: the dropped-row stop of security.entry_matrix_gate_v1 (D-R3)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2230-entry-gate-proven-rows-contract.spec.mjs; rolled-back database test supabase/tests/s2230_entry_gate_proven_rows.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function change

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.entry_matrix_gate_v1(uuid,uuid[])'::regprocedure;
  if v is distinct from '3f71a68f69866c3f784431c970353f3a' then raise exception 's2230: security.entry_matrix_gate_v1 is not the body read (%)', v; end if;
  select md5(prosrc) into v from pg_proc where oid = 'security.aer_matrix_machine_check_v1(uuid)'::regprocedure;
  if v is distinct from 'bcd549d429c3f35f6f1be026245c3f57' then raise exception 's2230: security.aer_matrix_machine_check_v1 is not the body read (%)', v; end if;
  perform set_config('s2230.cron', (select count(*)::text from cron.job where active), true);
end $guard$;

CREATE OR REPLACE FUNCTION security.entry_matrix_gate_v1(p_run uuid, p_exclude uuid[] DEFAULT '{}'::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r pipeline.entry_matrix_runs%rowtype; s pipeline.entry_matrix_sources%rowtype; v_ex uuid[] := coalesce(p_exclude, '{}'::uuid[]);
        v_why text[] := '{}'; v_fix boolean := true; v_rows int; v_wait int; v_lost jsonb; v_cov int; v_missing jsonb; v_flag jsonb; v_dup jsonb; v_qc int; v_gaps text[] := '{}';
        v_n int := security.pipeline_num_v1('entry.gate_cover_chars', 40)::int; v_m int := security.pipeline_num_v1('entry.gate_cover_min_chars', 12)::int;
        v_ignore jsonb := coalesce(security.toolset_setting('pipeline', 'entry.matrix_gate_ignore_reasons'), '[]'::jsonb);
        v_rank text := (select string_agg('(' || w || ')', '|') from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.matrix_rank_words'), '[]'::jsonb)) w where btrim(w) <> '');
        v_score text := (select string_agg('(' || w || ')', '|') from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.matrix_score_words'), '[]'::jsonb)) w where btrim(w) <> '');
begin
  select * into r from pipeline.entry_matrix_runs where id = p_run;
  if r.id is null then return null; end if;
  if security.pipeline_num_v1('entry.matrix_gate', 1) < 1 then
    return jsonb_build_object('rule', 'D-R3', 'complete', true, 'off', true, 'reasons', '[]'::jsonb);
  end if;
  select * into s from pipeline.entry_matrix_sources where id = r.source_id;
  -- the read is of the source's current stored copy and finished
  if r.state is distinct from 'done' then v_why := v_why || format('the read has not finished (%s)', coalesce(r.state, 'no state')); v_fix := false; end if;
  if s.id is null or r.content_hash is distinct from s.content_hash then
    v_why := v_why || 'the read is not of the source''s current stored copy: read the current copy before deciding'::text; v_fix := false;
  end if;
  -- the reader's own verdict, where it made one
  if coalesce(r.result->'completeness'->>'status', 'not_applicable') not in ('not_applicable', 'complete') then
    v_why := v_why || format('the reader''s completeness check did not pass (%s)', r.result->'completeness'->>'status'); v_fix := false;
  end if;
  -- rows changed since the read: every row the read proposed still waits (admitted or left out by the reviewer)
  -- s1776: proposals a re-read kept for the countries it missed (reread_missing_country) are not rows of this reading
  select count(*) filter (where m.status = 'proposed' and not coalesce(m.provenance ? 'reread_missing_country', false)), count(*) filter (where m.status = 'proposed' and not (m.id = any (v_ex))) into v_wait, v_rows
    from catalogue.provider_entry_matrix m where m.run_id = r.id;
  if v_wait is distinct from coalesce(r.rows_admitted, 0) then
    v_why := v_why || format('%s row(s) wait but the read proposed %s: rows changed since the read', v_wait, coalesce(r.rows_admitted, 0)); v_fix := false;
  end if;
  -- dropped published rows that no admitted row covers (left out rows do not cover anything)
  with a as (select lower(regexp_replace(coalesce(m.quote, ''), '[^[:alnum:]]', '', 'g')) fq, m.country_code
               from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed' and not (m.id = any (v_ex))),
       d as (select x, lower(regexp_replace(coalesce(x->>'quote', ''), '[^[:alnum:]]', '', 'g')) fq
               from jsonb_array_elements(coalesce(r.result->'dropped', '[]'::jsonb)) x where not (v_ignore ? coalesce(x->>'reason', ''))),
       dc as (select d.x, exists (select 1 from a where length(d.fq) >= v_m and strpos(a.fq, left(d.fq, v_n)) > 0) cov from d)
  select coalesce(jsonb_agg(jsonb_build_object('reason', x->>'reason', 'country', x->>'country', 'quote', left(x->>'quote', 120))) filter (where not cov), '[]'::jsonb),
         count(*) filter (where cov),
         coalesce((select jsonb_agg(distinct dc2.x->>'country') from dc dc2 where not dc2.cov and coalesce(dc2.x->>'country', '') <> ''
                     and not exists (select 1 from a where a.country_code = upper(dc2.x->>'country'))), '[]'::jsonb)
    into v_lost, v_cov, v_missing from dc;
  -- EntryGate-ProvenRowsGoLive (s2230, COORD-S1 releases 354 §2 and 380 §3; Platform Admin 26 Dec 2026 decision 9): a printed row the reader
  -- dropped, and a country left with no row, stay on the result as named gaps; they no longer hold the rows that pass
  if jsonb_array_length(v_lost) > 0 then
    v_gaps := v_gaps || format('the reader dropped %s published row(s) that no admitted row covers (%s)%s: a named gap, recorded with the decision; the rows that pass are not held',
                             jsonb_array_length(v_lost),
                             (select string_agg(k || ' ' || c, ', ') from (select l->>'reason' k, count(*) c from jsonb_array_elements(v_lost) l group by 1 order by 1) z),
                             case when jsonb_array_length(v_missing) > 0 then '; left with no row at all: ' || (select string_agg(c, ', ' order by c) from jsonb_array_elements_text(v_missing) c) else '' end);
  end if;
  -- row-level problems (each can be left out with Approve except)
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'why', w.why) order by m.id), '[]'::jsonb) into v_flag
    from catalogue.provider_entry_matrix m
    cross join lateral (select array(select (regexp_matches(coalesce(m.quote, ''), '[0-9]+(?:\.[0-9]+)?', 'g'))[1]) nums) n
    cross join lateral (select case
        when m.provider_id is distinct from r.provider_id or m.source_id is distinct from r.source_id or m.content_hash is distinct from r.content_hash
          then 'another provider, source or stored copy'
        -- F-AER.08 (12 Nov 2026, decision 1): every course minimum belongs to exactly one catalogue course
        when m.course_label is not null and m.course_id is null and security.pipeline_num_v1('aer.course_link_on', 1) >= 1
          then 'the course is not linked to a catalogue course (Layer 4 course links)'
        when btrim(coalesce(m.qualification_name, '')) = '' or (v_rank is not null and m.qualification_name ~* v_rank) or (v_score is not null and m.qualification_name ~* v_score)
          then 'qualification named by a column label'
        when m.grade_scale = 'rank' and v_score is not null and coalesce(m.quote, '') ~* v_score
          then 'the provider''s rank is stored as the qualification''s minimum'
        when v_rank is not null and v_score is not null and coalesce(m.min_grade, '') ~* v_rank and coalesce(m.quote, '') ~* v_score
          then 'the provider''s rank is stored as the qualification''s minimum'
        -- a ladder quote printing the rank and the score: the minimum is the score's own cell (the second number when the rank is printed first)
        when v_rank is not null and v_score is not null and m.min_value is not null and coalesce(m.quote, '') ~* v_rank and coalesce(m.quote, '') ~* v_score
             and cardinality(n.nums) = 2
             and m.min_value <> (case when strpos(lower(m.quote), lower(substring(m.quote from '(?i)(' || v_rank || ')')))
                                         < strpos(lower(m.quote), lower(substring(m.quote from '(?i)(' || v_score || ')'))) then n.nums[2] else n.nums[1] end)::numeric
          then 'the provider''s rank is stored as the qualification''s minimum'
        when coalesce(m.benchmark_band, '') <> '' and ((v_rank is not null and m.benchmark_band ~* v_rank) or (v_score is not null and m.benchmark_band ~* v_score))
          then 'the band holds label text, not a band'
        when m.min_value is not null and (coalesce(m.grade_scale, 'none') = 'none' or strpos(coalesce(m.quote, ''), trim_scale(m.min_value)::text) = 0)
          then 'the value has no scale or is not printed in its quote'
        when length(regexp_replace(coalesce(m.quote, ''), '[^[:alnum:]]', '', 'g')) < v_m / 2
          then 'the quote is too short to prove the row'
        end why) w
   where m.run_id = r.id and m.status = 'proposed' and not (m.id = any (v_ex)) and w.why is not null;
  if jsonb_array_length(v_flag) > 0 then
    v_why := v_why || format('%s waiting row(s) cannot be admitted as read (%s): leave them out with Approve except, or replace the read with a corrected one',
                             jsonb_array_length(v_flag), (select string_agg(k || ' ' || c, '; ') from (select f->>'why' k, count(*) c from jsonb_array_elements(v_flag) f group by 1 order by 1) z));
  end if;
  -- F-AER.08 (12 Nov 2026): a qualification minimum printed for one course waits until that course is linked (it is never admitted as the provider's)
  if security.pipeline_num_v1('aer.course_link_on', 1) >= 1 then
    select count(*) into v_qc from catalogue.provider_qualification_requirements q where q.run_id = r.id and q.status = 'proposed' and q.course_label is not null and q.course_id is null and not (q.id = any (v_ex));
    if v_qc > 0 then
      v_why := v_why || format('%s qualification row(s) belong to a course not linked to a catalogue course: link the course in Layer 4 course links, then decide', v_qc); v_fix := false;
    end if;
  end if;
  select coalesce(jsonb_agg(g.ids), '[]'::jsonb) into v_dup
    from (select jsonb_agg(m.id order by m.id) ids from catalogue.provider_entry_matrix m
           where m.run_id = r.id and m.status = 'proposed' and not (m.id = any (v_ex)) group by m.row_hash having count(*) > 1) g;
  if jsonb_array_length(v_dup) > 0 then
    v_why := v_why || format('%s group(s) of waiting rows share one identity (%s rows): leave out all but one of each, or replace the read with a corrected one',
                             jsonb_array_length(v_dup), (select sum(jsonb_array_length(g)) from jsonb_array_elements(v_dup) g));
  end if;
  return jsonb_build_object('rule', 'D-R3', 'complete', cardinality(v_why) = 0, 'rows', v_rows, 'waiting', v_wait, 'read_rows', r.rows_admitted,
                            'dropped_lost', v_lost, 'dropped_covered', v_cov, 'countries_missing', v_missing, 'flagged', v_flag, 'same_identity', v_dup,
                            'except_fixable', v_fix, 'gaps', to_jsonb(v_gaps), 'no_table', coalesce(r.result->>'outcome', '') = 'no_requirements_table',
                            'reasons', to_jsonb(v_why));
end $function$
;

CREATE OR REPLACE FUNCTION security.aer_matrix_machine_check_v1(p_item uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare i pipeline.layer4_review_items%rowtype; r pipeline.entry_matrix_runs%rowtype; f pipeline.entry_matrix_sources%rowtype; v_web text; v_sh text; v_ph text; g jsonb;
        v_conf numeric := security.pipeline_num_v1('aer.matrix_machine_min_confidence', 0.9); v_qmin int := security.pipeline_num_v1('aer.machine_min_quote_chars', 8)::int;
        v_pct numeric := security.pipeline_num_v1('aer.matrix_machine_audit_pct', 5); v_nm int; v_nq int; v_bad text; v_checks jsonb; v_ex jsonb; v_exids uuid[] := '{}'::uuid[]; v_inf jsonb; v_inh uuid[] := '{}'::uuid[]; v_cmp uuid[] := '{}'::uuid[]; -- S671
        decline constant text := 'A person decides this in Layer 4 (Approve, Approve except or Reject).';
begin
  select * into i from pipeline.layer4_review_items where id = p_item;
  if i.id is null or i.status <> 'pending' then return jsonb_build_object('ok', false, 'rule', 'item_not_pending', 'reason', 'The item is no longer waiting.'); end if;
  if i.field_code = 'entry_matrix_change' then return jsonb_build_object('ok', false, 'rule', 'change_of_admitted_table', 'reason', 'A change to an admitted table stays with a person.', 'next_action', decline); end if;
  if i.field_code <> 'entry_matrix_first_run' or i.entity_type <> 'provider' then return jsonb_build_object('ok', false, 'rule', 'not_this_class', 'reason', 'Not an entry-matrix first read.'); end if;
  if i.claimed_at is not null or i.assigned_to is not null then return jsonb_build_object('ok', false, 'rule', 'claimed_by_person', 'reason', 'A person has taken this item.'); end if;
  if exists (select 1 from pipeline.layer4_decisions d where d.review_item_id = i.id) then return jsonb_build_object('ok', false, 'rule', 'decided', 'reason', 'The item already has a decision.'); end if;
  select * into r from pipeline.entry_matrix_runs where review_item_id = i.id;
  if r.id is null then return jsonb_build_object('ok', false, 'rule', 'no_run', 'reason', 'No read is linked to this item.', 'next_action', decline); end if;
  select * into f from pipeline.entry_matrix_sources where id = r.source_id;
  v_checks := jsonb_build_object('run_id', r.id, 'source_id', f.id, 'source_url', f.url, 'content_hash', r.content_hash, 'evidence_id', f.evidence_id);
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'provider' and l.entity_id = i.entity_id and l.field in ('entry_requirements', 'all')) then
    return jsonb_build_object('ok', false, 'rule', 'manual_lock', 'reason', 'The provider''s entry requirements are locked by a person.', 'next_action', decline, 'checks', v_checks); end if;
  -- protected rejection: a person rejected or returned an earlier read of THIS source (a provider that publishes one page per country keeps its other pages on their merits)
  if exists (select 1 from pipeline.layer4_review_items o where o.entity_id = i.entity_id and o.field_code like 'entry_matrix%' and o.id <> i.id
               and o.status in ('rejected', 'more_evidence', 'returned_layer2', 'returned_layer3')
               and (o.layer2_state->>'entry_matrix_source_id' = f.id::text or o.proposed_value->>'url' = f.url)) then
    return jsonb_build_object('ok', false, 'rule', 'earlier_rejection', 'reason', 'A person rejected or returned an earlier entry-matrix read of this source.', 'next_action', decline, 'checks', v_checks); end if;
  if f.evidence_id is null or not exists (select 1 from pipeline.evidence_artifacts e where e.id = f.evidence_id and e.storage_path is not null) then
    return jsonb_build_object('ok', false, 'rule', 'evidence_missing', 'reason', 'The stored copy of the source is missing.', 'next_action', decline, 'checks', v_checks); end if;
  -- 12 Nov 2026 (D3): a copy a person uploaded is not proven to be what the official address serves; it stays with a person
  if f.read_via is null and exists (select 1 from pipeline.aer_source_attachments a where a.source_id = f.id and a.how = 'pdf_upload' and a.content_hash = f.content_hash) then
    return jsonb_build_object('ok', false, 'rule', 'uploaded_copy', 'reason', 'The stored copy was uploaded by a person, not fetched from the official address.', 'next_action', decline, 'checks', v_checks); end if;
  if r.content_hash is distinct from f.content_hash then
    return jsonb_build_object('ok', false, 'rule', 'stale_copy', 'reason', 'The read is not of the source''s current stored copy.', 'next_action', decline, 'checks', v_checks); end if;
  select p.website into v_web from catalogue.providers p where p.id = i.entity_id;
  v_sh := security.site_host_v1(f.url); v_ph := security.site_host_v1(v_web);
  if v_sh is null or v_ph is null or not (v_sh = v_ph or v_sh like '%.' || v_ph or exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'aer.provider_host_aliases'), '[]'::jsonb)) x(al) where split_part(x.al, ':', 1) = i.entity_id::text and v_sh is not null and (v_sh = split_part(x.al, ':', 2) or v_sh like '%.' || split_part(x.al, ':', 2)))) then
    return jsonb_build_object('ok', false, 'rule', 'source_not_official_host', 'reason', format('The source host %s is not the provider''s own website host %s.', coalesce(v_sh, '?'), coalesce(v_ph, '?')),
                              'next_action', decline, 'checks', v_checks); end if;
  if exists (select 1 from catalogue.providers o where o.id <> i.entity_id and o.lifecycle_status = 'active' and security.site_host_v1(o.website) = v_ph) and not (security.pipeline_num_v1('aer.host_shared_primary_on', 1) >= 1 and not exists (select 1 from catalogue.providers o2 where o2.id <> i.entity_id and o2.lifecycle_status = 'active' and security.site_host_v1(o2.website) = v_ph and (select count(*) from catalogue.courses c2 where c2.provider_id = o2.id and c2.lifecycle_status = 'active') >= (select count(*) from catalogue.courses c1 where c1.provider_id = i.entity_id and c1.lifecycle_status = 'active'))) then
    return jsonb_build_object('ok', false, 'rule', 'host_shared', 'reason', 'Another active provider uses the same website host.', 'next_action', decline, 'checks', v_checks); end if;
  -- 12 Nov 2026 (Platform Admin 22:25, machine Approve except): rows that fail a row rule are held back; the gate is judged on the rows admitted
  if security.pipeline_num_v1('aer.matrix_machine_except_on', 0) >= 1 then
    v_ex := security.aer_matrix_machine_exclusions_v1(r.id);
    v_exids := coalesce(array(select jsonb_array_elements_text(v_ex->'ids')::uuid), '{}'::uuid[]);
  end if;
  -- S671 (18 Nov 2026): rows that take the level printed over the table, and completion-only rows, are not row failures
  v_inf := security.aer_matrix_machine_exclusions_v1(r.id);
  v_inh := coalesce(array(select jsonb_array_elements_text(v_inf->'level_inherit_ids')::uuid), '{}'::uuid[]);
  v_cmp := coalesce(array(select jsonb_array_elements_text(v_inf->'completion_only_ids')::uuid), '{}'::uuid[]);
  g := security.entry_matrix_gate_v1(r.id, v_exids);
  if g is not null and not coalesce((g->>'complete')::boolean, true) then
    return jsonb_build_object('ok', false, 'rule', 'gate_incomplete', 'reason', 'The read cannot be shown complete (D-R3).', 'next_action', decline, 'checks', v_checks || jsonb_build_object('gate', g)); end if;
  if coalesce(r.result->'completeness'->>'status', 'missing') in ('incomplete', 'unparsed')
     or (security.entry_completeness_required_v1(i.entity_id) and coalesce(r.result->'completeness'->>'status', 'missing') <> 'complete') then
    return jsonb_build_object('ok', false, 'rule', 'completeness', 'reason', 'The read has not passed the completeness guard.', 'next_action', decline, 'checks', v_checks); end if;
  select count(*) into v_nm from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed';
  select count(*) into v_nq from catalogue.provider_qualification_requirements q where q.run_id = r.id and q.status = 'proposed';
  -- F-AER.08 (12 Nov 2026, decision 1): a read of an aligned PDF grid stays with a person until aer.grid_machine_admission_on (shadow validation first)
  if coalesce(r.result->>'reader', '') = 'pdf-grid-v1' and security.pipeline_num_v1('aer.grid_machine_admission_on', 0) < 1 then
    return jsonb_build_object('ok', false, 'rule', 'grid_reader_shadow', 'reason', 'A read of an aligned PDF grid stays with a person until its first reads are validated (aer.grid_machine_admission_on).',
                              'next_action', decline, 'checks', v_checks); end if;
  if v_ex is not null and v_nm + v_nq > 0 and v_nm + v_nq - cardinality(v_exids) <= 0 then
    return jsonb_build_object('ok', false, 'rule', 'all_rows_held', 'reason', 'Every proposed row fails a row rule, so nothing can be admitted automatically.', 'next_action', decline,
                              'checks', v_checks || jsonb_build_object('held_back_by_rule', v_ex->'by_rule')); end if;
  if v_nm + v_nq = 0 then return jsonb_build_object('ok', false, 'rule', 'no_rows', 'reason', 'The read proposes no row.', 'next_action', decline, 'checks', v_checks); end if;
  -- every row: confidence, quote, destination level, a published minimum (never inferred)
  select x.why into v_bad from (
    select case when coalesce(m.confidence, 0) < v_conf then 'low_confidence' when length(btrim(coalesce(m.quote, ''))) < v_qmin then 'short_quote'
                when m.study_level_id is null and not (m.id = any(v_inh)) then 'level_unmapped'
                when not (m.id = any(v_cmp)) and not ((m.min_value is not null and coalesce(m.grade_scale, 'none') <> 'none') or nullif(btrim(coalesce(m.min_grade, '')), '') is not null) then 'no_minimum'
                when not (m.id = any(v_cmp)) and not security.aer_quote_has_value_v1(m.quote, m.min_grade, m.min_value) then 'minimum_not_in_quote' end why
      from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed'
    union all
    select case when q.applicability = 'unresolved' then 'applicability_unresolved' when coalesce(q.confidence, 0) < v_conf then 'low_confidence'
                when length(btrim(coalesce(q.quote, ''))) < v_qmin then 'short_quote' when q.study_level_id is null and not (q.id = any(v_inh)) then 'level_unmapped'
                when not (q.id = any(v_cmp)) and not ((q.min_value is not null and coalesce(q.grade_scale, 'none') <> 'none') or nullif(btrim(coalesce(q.min_grade, '')), '') is not null) then 'no_minimum'
                when not (q.id = any(v_cmp)) and not security.aer_quote_has_value_v1(q.quote, q.min_grade, q.min_value) then 'minimum_not_in_quote' end
      from catalogue.provider_qualification_requirements q where q.run_id = r.id and q.status = 'proposed') x
   where x.why is not null limit 1;
  if v_bad is not null and v_ex is null then return jsonb_build_object('ok', false, 'rule', 'row_' || v_bad, 'reason', 'At least one proposed row fails ' || v_bad || '.', 'next_action', decline,
                                                       'checks', v_checks || jsonb_build_object('rows', v_nm, 'qualification_rows', v_nq)); end if;
  if v_ex is null and (exists (select 1 from catalogue.provider_entry_matrix m where m.run_id = r.id and m.status = 'proposed' group by m.row_hash having count(*) > 1)
     or exists (select 1 from catalogue.provider_qualification_requirements q where q.run_id = r.id and q.status = 'proposed' group by q.qualification_code, q.level_label having count(*) > 1)) then
    return jsonb_build_object('ok', false, 'rule', 'duplicate_identity', 'reason', 'Two proposed rows share one identity.', 'next_action', decline, 'checks', v_checks); end if;
  if v_ex is null and (exists (select 1 from catalogue.provider_entry_matrix p join catalogue.provider_entry_matrix a on a.row_hash = p.row_hash and a.status = 'active' and a.id <> p.id
              where p.run_id = r.id and p.status = 'proposed' and a.source_id is distinct from r.source_id)
     or exists (select 1 from catalogue.provider_qualification_requirements p join catalogue.provider_qualification_requirements a
                  on a.provider_id = p.provider_id and a.qualification_code = p.qualification_code and a.level_label is not distinct from p.level_label and a.status = 'active'
              where p.run_id = r.id and p.status = 'proposed' and a.source_id is distinct from r.source_id)) then
    return jsonb_build_object('ok', false, 'rule', 'conflicting_active', 'reason', 'A proposed row has the identity of an active row from another source.', 'next_action', decline, 'checks', v_checks); end if;
  v_checks := v_checks || jsonb_build_object('rows', v_nm, 'qualification_rows', v_nq, 'host', v_sh, 'min_confidence', v_conf,
                                          'level_inherited', cardinality(v_inh), 'completion_only', cardinality(v_cmp), 'level_from', v_inf->'inherit',
                                          'course_linked', jsonb_array_length(coalesce(v_inf->'course_links', '[]'::jsonb)),
                                          -- s2230: the gate's named gaps (dropped printed rows, countries with no row) recorded with the decision
                                          'gaps', coalesce(g->'gaps', '[]'::jsonb), 'dropped_lost', coalesce(g->'dropped_lost', '[]'::jsonb),
                                          'countries_missing', coalesce(g->'countries_missing', '[]'::jsonb))
              || case when v_ex is not null then jsonb_build_object('exclude_row_ids', coalesce(v_ex->'ids', '[]'::jsonb), 'held_back', cardinality(v_exids),
                                                                    'held_back_by_rule', coalesce(v_ex->'by_rule', '{}'::jsonb)) else '{}'::jsonb end;
  if abs(hashtext(i.id::text)) % 100 < v_pct then  -- fixed: a per cent sample
    return jsonb_build_object('ok', false, 'audit', true, 'rule', 'audit_sample', 'reason', 'Chosen for the audit sample: a person checks this passing item.', 'next_action', decline, 'checks', v_checks); end if;
  return jsonb_build_object('ok', true, 'rule', case when cardinality(v_exids) > 0 then 'aer-matrix-machine-v1-except' else 'aer-matrix-machine-v1' end, 'checks', v_checks);
end $function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_matrix_gate_v1(uuid,uuid[])'::regprocedure) is distinct from '832496f19d3e3f8b79c82f402d4f50e7' then
    raise exception 's2230: security.entry_matrix_gate_v1 is not the body written'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.aer_matrix_machine_check_v1(uuid)'::regprocedure) is distinct from 'aecf6de31bad400aabc01924c71a8464' then
    raise exception 's2230: security.aer_matrix_machine_check_v1 is not the body written'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2230.cron', true) then
    raise exception 's2230: the active jobs moved'; end if;
end $post$;
