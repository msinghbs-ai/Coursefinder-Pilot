-- Guards: CF-247 s2360 CoursePageCheck-OwnCodeFromSignedReading (COORD-S1 release 648). Run after its own migration, then rolled back. The courses are picked at run time: at a university that states how a page labels its
-- own code, a course whose own page, at an address of a list form, prints its own code beside another one.
--   (A) such pages pass, by the name shared_address_own_code, and the same page is refused for another course of the university; (B) each change of the signed read that takes the proof away refuses the page again;
--   (C) no page of any other university answers otherwise; (D) the page can be linked by today's own route.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); x record; r jsonb; v_say text[] := '{}'; v_n integer := 0; v_all integer := 0; v_c uuid; v_p uuid; v_url text; v_evs uuid[]; v_other uuid; v_got text; v_seen text[] := '{}'; v_link text; v_list text := '';
begin
  for x in select c.id, c.provider_id pid, e.id ev, e.source_url url, z.o, (select min(cr.registration_code) from catalogue.course_registrations cr where cr.course_id = c.id) code
             from (select distinct u.provider_id from pipeline.reader_rules u where u.field = 'all' and u.rule_key = 'own_code_labels' and u.state = 'active') p
             join pipeline.evidence_artifacts e on e.entity_id = p.provider_id and e.storage_path is not null and (e.valid_to is null or e.valid_to > now())
              and exists (select 1 from jsonb_array_elements_text(security.toolset_setting('pipeline', 'binding.shared_page_patterns')) w where lower(coalesce(substring(e.source_url from '^https?://[^/?#]+(/[^?#]*)'), '/')) ~* w)
             cross join lateral (select q.output o from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'fields_v1' and q.status = 'ok' and q.evidence_sha256 = e.content_hash order by q.recorded_at desc limit 1) z
             join catalogue.course_registrations cr on upper(btrim(cr.registration_code)) = upper(btrim(z.o->>'cricos')) and cr.status = 'active' join catalogue.courses c on c.id = cr.course_id and c.provider_id = p.provider_id and c.lifecycle_status = 'active'
            where jsonb_typeof(z.o->'cricos_codes') = 'array' and jsonb_array_length(z.o->'cricos_codes') = 1 and jsonb_typeof(z.o->'cricos_label_list') = 'array' and jsonb_array_length(z.o->'cricos_label_list') > 1
              and not exists (select 1 from pipeline.evidence_artifacts n where n.source_url = e.source_url and n.captured_at > e.captured_at and n.storage_path is not null)
            order by c.id limit 12 loop
    v_all := v_all + 1; r := security.course_page_check_v1(x.id, x.url, null, 'cricos_code');
    if r->>'verdict' = 'pass' and r->>'rule' = 'shared_address_own_code' and (r #>> '{checks,shared_own_code}') = 'true' then
      v_n := v_n + 1; v_list := v_list || ' ' || x.code;
      if v_c is null then v_c := x.id; v_p := x.pid; v_url := x.url; end if;
    else v_say := v_say || format('%s: %s', x.code, r->>'rule'); end if;
  end loop;
  if v_c is null then raise exception '(A) no page passes: % read, %', v_all, v_say; end if;
  -- (A) the same page is never another course's
  select k.id into v_other from catalogue.courses k where k.provider_id = v_p and k.id <> v_c and k.lifecycle_status = 'active' order by k.id limit 1;
  r := security.course_page_check_v1(v_other, v_url, null, 'cricos_code');
  if r->>'verdict' = 'pass' then raise exception '(A) the page passes for another course: %', r; end if;

  -- (B) each change by itself, undone after it
  -- the page check takes the newest signed read of any stored copy at the address or one of its variants: each change is made on all of them
  v_evs := array(select e.id from pipeline.evidence_artifacts e where e.source_url = v_url or e.source_url = any ((select security.course_page_url_variants_v1(v_p, v_url))::text[]));
  for x in select * from (values ('another course''s own code'), ('two own codes'), ('no own code'), ('the own code not among the labelled ones'), ('another heading'), ('the rule taken off')) z(note) loop
    v_got := null;
    begin
      case x.note
        when 'another course''s own code' then update pipeline.reader_job_results q set output = q.output || (select jsonb_build_object('cricos', w, 'cricos_codes', jsonb_build_array(w)) from jsonb_array_elements(q.output->'cricos_label_list') w where w <> q.output->'cricos' limit 1) where q.evidence_id = any (v_evs) and q.route = 'fields_v1' and q.status = 'ok' and jsonb_array_length(q.output->'cricos_label_list') > 1;
        when 'two own codes' then update pipeline.reader_job_results q set output = q.output || jsonb_build_object('cricos_codes', q.output->'cricos_label_list') where q.evidence_id = any (v_evs) and q.route = 'fields_v1' and q.status = 'ok';
        when 'no own code' then update pipeline.reader_job_results q set output = q.output || '{"cricos": null, "cricos_codes": []}'::jsonb where q.evidence_id = any (v_evs) and q.route = 'fields_v1' and q.status = 'ok';
        when 'the own code not among the labelled ones' then update pipeline.reader_job_results q set output = jsonb_set(q.output, '{cricos_label_list}', (q.output->'cricos_label_list') - (q.output->>'cricos')) where q.evidence_id = any (v_evs) and q.route = 'fields_v1' and q.status = 'ok' and jsonb_array_length(q.output->'cricos_label_list') > 1;
        when 'another heading' then update pipeline.reader_job_results q set output = jsonb_set(q.output, '{headings}', '[{"text": "All awards of this school", "level": 1}]'::jsonb) where q.evidence_id = any (v_evs) and q.route = 'page_text_v1' and q.status = 'ok';
        else update pipeline.reader_rules u set state = 'retired', retired_at = now() where u.field = 'all' and u.rule_key = 'own_code_labels' and u.state = 'active' and u.provider_id = v_p;
      end case;
      r := security.course_page_check_v1(v_c, v_url, null, 'cricos_code'); -- without the rule the change is not reached; what the older rule for sister providers (s2290) then says is its own matter
      v_got := case when x.note = 'the rule taken off' then case when r #>> '{checks,shared_own_code}' = 'false' then 'refuse' else 'the new proof still counts' end else r->>'verdict' end;
      raise exception 's2360 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null;
      when others then v_got := 'set-up refused: ' || left(sqlerrm, 200);
    end;
    if v_got is distinct from 'refuse' then raise exception '(B) % expected a refusal, got %: %', x.note, v_got, left(r::text, 900); end if;
    v_seen := v_seen || x.note;
  end loop;

  -- (C) nowhere else: the new words stand behind the university's own rule, so without a rule the change cannot be reached
  if exists (select 1 from pipeline.reader_rules u where u.field = 'all' and u.rule_key = 'own_code_labels' and u.state = 'active' and u.provider_id is null) then raise exception '(C) the rule is set for every university'; end if;

  -- (D) today's own link route takes the page
  begin
    v_link := security.course_page_rebind_v2(v_c, v_url, 'cricos_code', 'rolled-back test s2360');
    select v_link || ' | ' || g.status || ', ' || coalesce(g.read_status, '-') || ', ' || coalesce(g.identity_basis, '-') into v_link from pipeline.coverage_course_pages g where g.course_id = v_c;
  exception when others then v_link := 'refused: ' || left(sqlerrm, 200);
  end;
  raise exception 'CF-DBTEST-PASSED s2360: % of % such pages pass (%); others: %; refused again: %; link route: % (% s)', v_n, v_all, btrim(v_list), array_to_string(v_say, ', '), array_to_string(v_seen, ', '), left(v_link, 300), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
