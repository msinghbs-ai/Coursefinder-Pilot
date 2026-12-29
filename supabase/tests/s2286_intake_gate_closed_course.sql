-- Guards: CF-247 s2286 IntakeGate-ClosedCourseHold (COORD-S1 releases 467 section 4 (b), 471 section 1). Run after its migration in one transaction, then rolled back.
--   (A) at every university with a not_offered phrase in force: a row whose own copy, or whose course's bound page, prints the phrase never passes, and the rows that passed every other step
--       answer AUDIENCE_NOT_OFFERED; no other row of those universities answers one of the new holds, except a copy that cannot be checked (AUDIENCE_UNREAD);
--   (B) the bound page alone: a phrase that stands on the bound page and not on the row's own copy holds a row that passes without it;
--   (C) the order's own courses: the university's draft phrase is set and one undated row is written on a copy already read as the international view. The two closed courses are refused, the control
--       answers exactly as without the phrase. One of the closed courses has its own page link made active first, so that its row reaches the new step.
--   (D) release 473 section 4: the three courses of one page (109404H, 109405G, 109406F) whose newest reading is a description pass on the page reading behind it; a copy with no page reading
--       stays held, and so does one whose newest page reading does not prove the view, whatever was read later.
-- Ends with CF-DBTEST-PASSED and the counts. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare r record; q record; v_u uuid; v_a jsonb; v_b jsonb; v_own text; v_bnd text; v_y int := extract(year from now())::int + 1; n_closed int := 0; n_new int := 0; n_other int := 0; n_unread int := 0; n_uni int := 0;
        v_w text; v_c uuid[]; v_id uuid; v_fence jsonb; v_ans jsonb := '{}'; v_ev uuid; v_link text; k text; n_vp int := 0; n_notread int := 0; n_noview int := 0; v_vp jsonb;
begin
  -- (A)
  for v_u in select distinct x.provider_id from pipeline.reader_rules x where x.scope = 'provider' and x.field = 'all' and x.rule_key = 'audience_patterns' and x.state = 'active' and x.value::text like '%not_offered%' loop
    n_uni := n_uni + 1;
    for r in select i.id, c.course_code, i.evidence_id, g.evidence_id bound, security.page_audience_outcome_v1(c.provider_id, i.evidence_id)->>'outcome' o1, security.page_audience_outcome_v1(c.provider_id, g.evidence_id)->>'outcome' o2
               from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = v_u and c.lifecycle_status = 'active' left join pipeline.coverage_course_pages g on g.course_id = c.id
              where i.status = 'active' loop
      if r.o1 = 'not_offered' or r.o2 = 'not_offered' then
        v_a := security.intake_fill_gate_v2(r.id, '{}', '', null, false, '{}', v_y); n_closed := n_closed + 1;
        if not v_a ? 'hold' then raise exception 's2286 (A): a start passes for a course its page says is not offered (%)', r.course_code; end if;
        if v_a->>'hold' = 'AUDIENCE_NOT_OFFERED' then n_new := n_new + 1; end if;
      elsif r.o1 is not null then n_unread := n_unread + 1;
      elsif n_other < 300 and abs(hashtext(r.id::text)) % 6 = 0 then
        v_a := security.intake_fill_gate_v2(r.id, '{}', '', null, false, '{}', v_y); n_other := n_other + 1;
        if v_a->>'hold' in ('AUDIENCE_NOT_OFFERED', 'AUDIENCE_UNREAD', 'AUDIENCE_HOLD') then raise exception 's2286 (A): % is held % though its copy does not say so', r.course_code, v_a; end if;
      end if;
    end loop;
  end loop;
  if n_new = 0 then raise exception 's2286 (A): no row reaches the new step'; end if;

  -- (B)
  for q in select i.id, c.provider_id, c.course_code, t1.output->>'text' own, t2.output->>'text' bnd
             from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active' join pipeline.coverage_course_pages g on g.course_id = c.id and g.evidence_id <> i.evidence_id
             join pipeline.evidence_artifacts e1 on e1.id = i.evidence_id join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
             join pipeline.reader_job_results t1 on t1.evidence_id = e1.id and t1.route = 'page_text_v1' and t1.status = 'ok' and t1.evidence_sha256 = e1.content_hash
             join pipeline.reader_job_results t2 on t2.evidence_id = e2.id and t2.route = 'page_text_v1' and t2.status = 'ok' and t2.evidence_sha256 = e2.content_hash
            where i.status = 'active' and i.start_date is not null and security.reader_rule_v1(c.provider_id, 'all', 'audience_patterns', null) is null order by i.id limit 60 loop
    if security.intake_fill_gate_v2(q.id, '{}', '', null, false, '{}', v_y) ? 'hold' then continue; end if;
    select btrim(l) into v_w from regexp_split_to_table(q.bnd, '\n') l where btrim(l) ~ '^[A-Za-z][A-Za-z ]{14,60}[A-Za-z]$' and strpos(lower(regexp_replace(q.own, '\s+', ' ', 'g')), lower(btrim(l))) = 0 limit 1;
    if v_w is null then continue; end if;
    perform security.reader_rule_set_v1('provider', q.provider_id, 'all', 'audience_patterns', jsonb_build_array('not_offered=' || v_w), 's2286 rolled-back proof');
    v_a := security.intake_fill_gate_v2(q.id, '{}', '', null, false, '{}', v_y);
    if v_a->>'hold' is distinct from 'AUDIENCE_NOT_OFFERED' then raise exception 's2286 (B): the bound page of % says so and the row answers %', q.course_code, v_a; end if;
    v_bnd := q.course_code; exit;
  end loop;
  if v_bnd is null then raise exception 's2286 (B): no row to prove the bound page on'; end if;

  -- (D)
  select g.evidence_id, c.provider_id into v_ev, v_u from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id where c.course_code = '109406F' and c.lifecycle_status = 'active';
  if (select x.route from pipeline.reader_job_item_results x where x.evidence_id = v_ev and x.status = 'ok' order by x.recorded_at desc limit 1) = 'fields_v1' then raise exception 's2286 (D): the case is gone, its newest reading is a page reading'; end if;
  perform security.reader_rule_set_v1('provider', v_u, 'intakes', 'award_cards', '["start=^start dates?:", "code=^cricos code:", "end=^further information on fees listed", "international=^cricos code:", "domestic=^satac code"]'::jsonb, 's2286 rolled-back proof');
  perform security.reader_rule_set_v1('provider', v_u, 'intakes', 'year_context_words', '["\\mstart dates?\\M"]'::jsonb, 's2286 rolled-back proof');
  update catalogue.course_intakes i set evidence_id = v_ev from catalogue.courses c where c.id = i.course_id and c.provider_id = v_u and c.course_code in ('109404H', '109405G', '109406F') and i.status = 'active' and i.start_date is null;
  select count(distinct z.course_id) filter (where z.h = 'pass'), jsonb_object_agg(z.course_code || ' ' || z.intake_label, z.h) into n_vp, v_vp from (select i.course_id, c.course_code, i.intake_label, coalesce(security.intake_fill_gate_v2(i.id, '{}', '', null, false, '{}', v_y)->>'hold', 'pass') h
    from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = v_u and c.course_code in ('109404H', '109405G', '109406F') where i.status = 'active' and i.start_date is null) z;
  if n_vp <> 3 then raise exception 's2286 (D): % of 3 courses pass: %', n_vp, v_vp; end if;
  for r in select i.id, y.iv from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
             cross join lateral (select x.route from pipeline.reader_job_item_results x where x.evidence_id = i.evidence_id and x.status = 'ok' order by x.recorded_at desc limit 1) nw
             left join lateral (select x.output->'international_view' iv from pipeline.reader_job_item_results x where x.evidence_id = i.evidence_id and x.status = 'ok' and x.route = 'fields_v1' order by x.recorded_at desc limit 1) y on true
            where i.status = 'active' and i.start_date is null and nw.route like 'description%' and y.iv is distinct from 'true'::jsonb limit 120 loop
    v_a := security.intake_fill_gate_v2(r.id, '{}', '', null, false, '{}', v_y);
    if not v_a ? 'hold' then raise exception 's2286 (D): row % passes without a page reading that proves the view', r.id; end if;
    if v_a->>'hold' = 'INTAKE_EVIDENCE_NOT_READ' then n_notread := n_notread + 1; elsif r.iv is not null then n_noview := n_noview + 1; end if;
  end loop;
  if n_notread = 0 then raise exception 's2286 (D): no copy with only a description reading was tried'; end if;

  -- (C)
  select c.provider_id into v_u from catalogue.courses c where c.course_code = '0100884' and c.lifecycle_status = 'active';
  select array_agg(c.id) into v_c from catalogue.courses c where c.provider_id = v_u and c.course_code in ('105697M', '085430G', '0100884');
  begin
    update catalogue.course_links l set status = 'active' from catalogue.courses c where c.id = l.course_id and c.provider_id = v_u and c.course_code = '105697M' and l.link_type = 'official_course' and l.status = 'inactive'
       and exists (select 1 from catalogue.course_links s join catalogue.courses c2 on c2.id = s.course_id where c2.provider_id = v_u and c2.course_code = '085430G' and s.status = 'active' and s.url = l.url);
    v_link := 'made active';
  exception when others then v_link := 'not made active: ' || left(sqlerrm, 90);
  end;
  v_fence := security.mdg_governed_begin_v1('s2286-proof', v_c, array['intakes'], null);
  for r in select c.id, c.course_code, l.url from catalogue.courses c join lateral (select s.url from catalogue.course_links s join catalogue.courses c2 on c2.id = s.course_id where s.status = 'active' and s.link_type = 'official_course'
              and c2.provider_id = v_u and c2.course_code = case when c.course_code = '105697M' then '085430G' else c.course_code end limit 1) l on true where c.id = any (v_c) loop
    select e.id into v_ev from pipeline.evidence_artifacts e where e.source_url like split_part(rtrim(r.url, '/'), '?', 1) || '%'
       and (select x.output->'international_view' from pipeline.reader_job_item_results x where x.evidence_id = e.id and x.status = 'ok' order by x.recorded_at desc limit 1) = 'true'::jsonb
       and exists (select 1 from pipeline.reader_job_results t where t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash)
     order by length(e.source_url), e.captured_at desc limit 1;
    if v_ev is null then raise exception 's2286 (C): no international copy of %', r.course_code; end if;
    insert into catalogue.course_intakes (course_id, intake_year, intake_label, status, evidence_id, source_intake_key) values (r.id, v_y, 's2286 planted', 'active', v_ev, 's2286-proof:' || r.id) returning id into v_id;
    v_ans := v_ans || jsonb_build_object(r.course_code, jsonb_build_object('row', v_id, 'before', security.intake_fill_gate_v2(v_id, '{}', '', null, false, '{}', v_y)));
  end loop;
  perform security.reader_rule_set_v1('provider', v_u, 'all', 'audience_patterns', (select d.value from pipeline.reader_rule_drafts d where d.provider_id = v_u and d.field = 'all' and d.rule_key = 'audience_patterns' order by d.id desc limit 1), 's2286 rolled-back proof');
  foreach k in array array(select jsonb_object_keys(v_ans)) loop
    v_a := security.intake_fill_gate_v2((v_ans->k->>'row')::uuid, '{}', '', null, false, '{}', v_y); v_b := v_ans->k->'before';
    if k = '0100884' and v_a is distinct from v_b then raise exception 's2286 (C): the control answers % with the phrase and % without', v_a, v_b; end if;
    if k <> '0100884' and not v_a ? 'hold' then raise exception 's2286 (C): % passes', k; end if;
    v_ans := v_ans || jsonb_build_object(k, jsonb_build_object('without the phrase', coalesce(v_b->>'hold', 'pass'), 'with it', coalesce(v_a->>'hold', 'pass')));
  end loop;
  if (select count(*) from jsonb_object_keys(v_ans)) <> 3 then raise exception 's2286 (C): % of 3 courses', v_ans; end if;
  raise exception 'CF-DBTEST-PASSED s2286: (A) % universities with a phrase, % rows on a page that says not offered, 0 pass, % held by the new step; % other rows never held by it; % rows whose copy cannot be checked; (B) bound page alone holds %; (C) link %; %; (D) % of 3 courses pass on the page reading behind a description; % copies without a page reading and % whose page reading does not prove the view stay held',
    n_uni, n_closed, n_new, n_other, n_unread, v_bnd, v_link, v_ans, n_vp, n_notread, n_noview;
end $t$;
