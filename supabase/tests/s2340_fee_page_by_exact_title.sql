-- CF-247 s2340 AdmitNow-FeePageByExactTitle (COORD-S1 release 569 section 2), rolled back, on the signed fields job release 569 names (by id prefix 95347f3a), read with the fees version that declares the
-- course's second page. The version is set active for fees inside this transaction only.
--   (1) every reading with a fee whose page names one course is named for exactly that course, and it is the course of the bound page its address belongs to; the others are counted;
--   (2) refusals, each planted in a sub-block that is undone, on three pages: another course's code read, in the code list, in the text's code list, in the text with no label (of this and of another
--       university); no signed text; the address on two courses' bound pages; the address on another course's bound page; a read that is not the international view; no fee; another job. Two that stay
--       named: the course's own code read (the old way), and its own code in the text with no label;
--   (3) the governed writer with the source not approved writes nothing: every fee it would write is held source_not_approved (undone);
--   (4) with the source's tuition approval set inside this transaction, the governed writer writes every yearly and study-period fee and holds every whole-course price FEE_LEVEL_BAND_MISSING; each written
--       row carries the amount, year and period its page prints, the page's copy as evidence and the note; the same job again writes nothing new;
--   (5) the newest fee readings of every other university whose fees version declares a view: how many are named by name or own code now, each for the course of its bound page.
-- The list of written fees is printed as one count and md5, to be compared with a separate read of the job. A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare jb uuid; pv uuid; ver int; x record; y record; r jsonb; n int; n_named int := 0; n_not int := 0; n_ref int := 0; n_total int; n_part int; v_course uuid; v_other uuid; v_code text; v_own text; v_far text;
        v_src uuid; v_md5 text; v_admit jsonb; v_held jsonb; n5 int := 0; n5all int := 0; t0 timestamptz := clock_timestamp(); v_t text := ''; k text; v_null boolean;
begin
  select j.id, (m->>'provider_id')::uuid, (m->>'mapping_version')::int into jb, pv, ver
    from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id cross join lateral jsonb_array_elements(mf.mappings) m
   where left(j.id::text, 8) = '95347f3a' and j.route = 'fields_v1' and j.state = 'done';
  if jb is null then raise exception 'test setup: the named job was not found'; end if;
  update pipeline.mapping_module_state s set active_version = ver where s.provider_id = pv and s.module = 'fees';
  if not found then raise exception 'test setup: the university has no fees module row'; end if;

  -- (1)
  for x in select i.evidence_id, i.output, o.outcome, o.course_id, o.step, a.source_url from pipeline.reader_job_item_results i join pipeline.evidence_artifacts a on a.id = i.evidence_id
             cross join lateral security.course_identity_outcome_v2(pv, i.evidence_id) o
            where i.job_id = jb and i.status = 'ok' and jsonb_typeof(i.output->'fee') = 'object' loop
    v_course := security.field_view_bound_course_v1('fees', jb, x.evidence_id, x.output);
    if v_course is null then n_not := n_not + 1; continue; end if;
    if x.outcome <> 'matched' or x.step not in (2, 3) or v_course is distinct from x.course_id then raise exception '(1) a page was named for another course than its own name: %', x.source_url; end if;
    if (select count(distinct g.course_id) from pipeline.coverage_course_pages g where g.provider_id = pv and g.status = 'bound' and security.d74_same_course_page_v2(pv, g.url, x.source_url)) <> 1
       or not exists (select 1 from pipeline.coverage_course_pages g where g.provider_id = pv and g.status = 'bound' and g.course_id = v_course and security.d74_same_course_page_v2(pv, g.url, x.source_url)) then
      raise exception '(1) the address is not the one of the course''s bound page: %', x.source_url; end if;
    n_named := n_named + 1;
  end loop;
  if n_named < 100 then raise exception '(1) only % pages were named, % not', n_named, n_not; end if;
  v_t := v_t || format('(1) %s named, %s not, %s s; ', n_named, n_not, round(extract(epoch from clock_timestamp() - t0)::numeric, 1));

  -- (2)
  for x in select i.evidence_id, i.output, a.source_url, a.content_hash, security.field_view_bound_course_v1('fees', jb, i.evidence_id, i.output) cid from pipeline.reader_job_item_results i join pipeline.evidence_artifacts a on a.id = i.evidence_id
            where i.job_id = jb and i.status = 'ok' and jsonb_typeof(i.output->'fee') = 'object' and security.field_view_bound_course_v1('fees', jb, i.evidence_id, i.output) is not null
            order by i.evidence_id limit 3 loop
    select c.course_code into v_own from catalogue.courses c where c.id = x.cid;
    select c.id, c.course_code into v_other, v_code from catalogue.courses c join pipeline.coverage_course_pages g on g.course_id = c.id and g.status = 'bound'
     where c.provider_id = pv and c.lifecycle_status = 'active' and c.id <> x.cid and exists (select 1 from catalogue.course_registrations cr where cr.course_id = c.id and cr.registration_code = c.course_code) order by c.id limit 1;
    select cr.registration_code into v_far from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id <> pv
     where cr.scheme = (select o.scheme from catalogue.course_registrations o where o.course_id = v_other and o.registration_code = v_code limit 1) and length(cr.registration_code) = length(v_code)
       and not exists (select 1 from catalogue.course_registrations z join catalogue.courses zc on zc.id = z.course_id and zc.provider_id = pv where z.registration_code = cr.registration_code) order by cr.registration_code limit 1;
    if v_other is null or v_far is null then raise exception 'test setup: no other course with a code'; end if;
    foreach k in array array['code read', 'code list', 'own code read', 'not international', 'no fee', 'another job', 'text list', 'text word', 'text word far', 'own word', 'no text', 'two courses', 'another course'] loop
      begin
        v_null := k not in ('own code read', 'own word');
        r := case k when 'code read' then x.output || jsonb_build_object('cricos', v_code) when 'code list' then x.output || jsonb_build_object('cricos_codes', jsonb_build_array(v_code))
                    when 'own code read' then x.output || jsonb_build_object('cricos', v_own) when 'not international' then x.output || jsonb_build_object('international_view', false)
                    when 'no fee' then x.output - 'fee' else x.output end;
        if k in ('text list', 'text word', 'text word far', 'own word', 'no text') then
          update pipeline.reader_job_results t
             set output = case k when 'text list' then jsonb_set(t.output, '{codes}', jsonb_build_array(jsonb_build_object('kind', 'cricos', 'code', v_code)))
                                 when 'text word' then jsonb_set(t.output, '{text}', to_jsonb((t.output->>'text') || E'\nSee also ' || v_code || '.'))
                                 when 'text word far' then jsonb_set(t.output, '{text}', to_jsonb((t.output->>'text') || E'\n(' || lower(v_far) || ')'))
                                 when 'own word' then jsonb_set(t.output, '{text}', to_jsonb((t.output->>'text') || E'\n' || v_own)) else jsonb_set(t.output, '{text}', '""'::jsonb) end
           where t.evidence_id = x.evidence_id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = x.content_hash;
          get diagnostics n = row_count;
          if n = 0 then raise exception 'test setup: no signed text for %', x.source_url; end if;
        elsif k in ('two courses', 'another course') then
          update pipeline.coverage_course_pages g set url = (select b.url from pipeline.coverage_course_pages b where b.course_id = x.cid and b.status = 'bound' and security.d74_same_course_page_v2(pv, b.url, x.source_url) limit 1)
           where g.course_id = v_other and g.status = 'bound';
          if k = 'another course' then update pipeline.coverage_course_pages g set url = g.url || '-set-aside' where g.course_id = x.cid and g.status = 'bound'; end if;
        end if;
        v_course := security.field_view_bound_course_v1('fees', case when k = 'another job' then gen_random_uuid() else jb end, x.evidence_id, r);
        if v_null and v_course is not null then raise exception '(2) % was named: %', k, x.source_url; end if;
        if not v_null and v_course is distinct from x.cid then raise exception '(2) % was not named for its own course: %', k, x.source_url; end if;
        n_ref := n_ref + 1;
        raise exception 's2340-undo';
      exception when raise_exception then if sqlerrm <> 's2340-undo' then raise; end if;
      end;
    end loop;
  end loop;
  if n_ref <> 39 then raise exception '(2) % of 39 planted cases ran', n_ref; end if;
  v_t := v_t || format('(2) 33 refusals and 6 kept, %s s; ', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));

  -- the readings the writer sees, by kind of price
  select count(*) filter (where i.output->'fee'->>'period' = 'total'), count(*) filter (where i.output->'fee'->>'period' <> 'total') into n_total, n_part
    from pipeline.reader_job_item_results i where i.job_id = jb and i.status = 'ok' and jsonb_typeof(i.output->'fee') = 'object' and security.field_view_bound_course_v1('fees', jb, i.evidence_id, i.output) is not null;
  v_src := security.coverage_sweep_source(pv);
  -- (3)
  begin
    if exists (select 1 from search.enrichment_source_gates g where g.source_id = v_src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') then
      delete from search.enrichment_source_gates g where g.source_id = v_src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition'; end if;
    r := security.reader_job_admit_fees_governed_v2(jb, 's2340-test', null);
    if r #>> '{admit,counts}' is distinct from jsonb_build_object('held:source_not_approved', n_part)::text then raise exception '(3) with no source approval the writer answered: %', left((r #> '{admit,counts}')::text, 400); end if;
    raise exception 's2340-undo';
  exception when raise_exception then if sqlerrm <> 's2340-undo' then raise; end if;
  end;
  v_t := v_t || format('(3) %s held source_not_approved, %s s; ', n_part, round(extract(epoch from clock_timestamp() - t0)::numeric, 1));

  -- (4) the approval is set for this transaction only
  insert into search.enrichment_source_gates (projection_code, domain_code, source_id, gate_status, approval_ref, approved_at, created_at, updated_at)
  values ('courses', 'provider_current_tuition', v_src, 'approved', 's2340 rolled-back test', now(), now(), now()) on conflict do nothing;
  r := security.reader_job_admit_fees_governed_v2(jb, 's2340-test', null);
  v_admit := r->'admit'; v_held := v_admit->'page_fee_year_held';
  select count(*) into n from jsonb_array_elements(v_held) h where h->>'reason' = 'FEE_LEVEL_BAND_MISSING';
  if n <> n_total or jsonb_array_length(v_held) <> n_total then raise exception '(4) held % of % whole-course prices: %', n, n_total, left(v_held::text, 900); end if;
  if coalesce((v_admit #>> '{counts,admitted}')::int, 0) <> n_part or jsonb_array_length(v_admit->'rows') <> n_part then raise exception '(4) % fees expected, counts %', n_part, left((v_admit->'counts')::text, 600); end if;
  select count(*), md5(string_agg(concat_ws(' ', c.course_code, f.amount::numeric(12, 2), f.basis, f.fee_year, left(f.evidence_id::text, 8)), '|' order by c.course_code)) into n, v_md5
    from jsonb_array_elements(v_admit->'rows') w join catalogue.course_fees f on f.id = (w->>'fee_id')::uuid join catalogue.courses c on c.id = f.course_id
    join pipeline.reader_job_item_results i on i.job_id = jb and i.evidence_id = f.evidence_id
   where f.status = 'active' and f.audience = 'international' and f.amount = (i.output #>> '{fee,amount}')::numeric and f.fee_year = (i.output #>> '{fee,year}')::int
     and security.fee_basis_family_v1(f.basis) is not distinct from security.fee_basis_family_v1(i.output->>'fee_period')
     and f.notes like 'declared fees view of the bound page %' and f.notes like '%the fee page prints no register code; its own course code or exact name names the course%';
  if n <> n_part then raise exception '(4) % of % written fees carry what their page prints', n, n_part; end if;
  v_t := v_t || format('(4) %s written, %s whole-course held, list md5 %s, read-back %s, %s s; ', n, n_total, v_md5, v_admit #> '{readback,by_class}', round(extract(epoch from clock_timestamp() - t0)::numeric, 1));
  r := security.reader_job_admit_fees_governed_v2(jb, 's2340-test-again', null);
  if r #>> '{admit,counts}' is distinct from jsonb_build_object('unchanged', n_part)::text then raise exception '(4) the same job again answered: %', left((r #> '{admit,counts}')::text, 400); end if;

  -- (5)
  for y in select distinct on (i.evidence_id) s.provider_id, i.job_id, i.evidence_id, i.output from pipeline.mapping_module_state s
             join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version and v.mapping #>> '{page_view,type}' in ('data_path', 'query')
             join pipeline.reader_job_manifests mf on true join pipeline.reader_jobs j on j.id = mf.job_id and j.route = 'fields_v1' and j.created_at > now() - interval '14 days'
             cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
             join pipeline.reader_job_item_results i on i.job_id = j.id and i.status = 'ok' and jsonb_typeof(i.output->'fee') = 'object' and i.output->>'cricos' is null
            where s.module = 'fees' and s.provider_id <> pv and m->>'provider_id' = s.provider_id::text and m->>'mapping_version' = s.active_version::text
            order by i.evidence_id, i.recorded_at desc loop
    n5all := n5all + 1;
    v_course := security.field_view_bound_course_v1('fees', y.job_id, y.evidence_id, y.output);
    if v_course is not null then
      n5 := n5 + 1;
      if v_course is distinct from (select o.course_id from security.course_identity_outcome_v2(y.provider_id, y.evidence_id) o) then raise exception '(5) a page of another university was named for a course it does not name'; end if;
    end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2340: %the same job again: % unchanged; (5) other universities: % fee readings with no code, % named; % s', v_t, n_part, n5all, n5, round(extract(epoch from clock_timestamp() - t0)::numeric, 1);
end $t$;
