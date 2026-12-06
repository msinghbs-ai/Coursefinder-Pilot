-- CF-247 s1763 (COORD-20261207-339, engine defect 5; C92): a sample_only qualification passes on proven rows, not on a 100% sample.
--   The Platform Admin's approval of 6 Dec 23:55 replaced "the reviewed-baseline and 100%-sample requirement with row-level admission on exact
--   evidence". The sample_only branch of security.uni_adapter_mapping_qualify_v2 still demanded that 90% of the sample rows prove out and that
--   90% of the pages with an intake block carry rows, and it never passed fees at all. With s1761 live, WSU v7 (20 pages, 43 rows, 20 ok, the
--   other 23 only lacking a stored page-text reading) and Bond v5 (41 rows, 31 ok) were still refused, and the activation service would have
--   refused them again (SAMPLE_PENDING, SAMPLE_CHECK_FAILED, AGREEMENT_BELOW).
--   security.mapping_sample_row_rule_v1 judges each module on its own rows of the same sampled stored pages:
--     intakes: a row is proven when the sample's existing verdict is ok or ok_calendar (quote printed on the stored page, its date printed in
--       the quote or given by the mapping's calendar period);
--     fees: a row is proven when the stored page text prints the quote, the fee is for the target year and the quote prints that year, and the
--       amount is printed in the quote as Australian dollars (AUD, AU$, A$ or $; never another currency);
--     a proven row contradicts an admitted value when its course (the D74 binding of security.d74_course_pages_v1, else the page's own course)
--       holds an active admitted value of the same year that differs (intakes: same month or same period, other date, and no admitted row on
--       the date; fees: international current tuition of a comparable basis, other amount, and no admitted fee of the amount).
--   A module passes when at least mapping.qualify_min_ok_rows rows are proven (new setting, G2, default 5) and no proven row contradicts an
--   admitted value. The page-count floor (s1675) still applies. Rows that are not proven stay held one by one with their D74 reason; D74
--   admits row by row exactly as before. Nothing is switched on: activation stays the separate D56/D72 step, which now reads the same row
--   figures for a sample_only qualification instead of re-demanding a 100% sample.
--   The requalification fingerprint (s1744, s1761) includes the row rule, so drafts refused under the old rule are judged once more.
-- Replaces: the sample_only pass rule in security.uni_adapter_mapping_qualify_v2; the sample_only figures and sample checks in
--           security.mapping_module_activate_service_v1; the fees and intakes comparator in security.workflow_requalify_input_fingerprint_v1
--           (each by exact replacements, each found the expected number of times).
-- Retires: the 90% sample agreement and page-coverage ratios for sample_only qualifications, and "sample_only never passes fees".
-- One new function and one new setting. No table, column, job or schedule. Nothing dropped or deleted. Consumer APIs untouched (G3).

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mapping.qualify_min_ok_rows', 'Mapping qualification (sample only): least proven rows per module',
   'A draft qualified on its sampled stored pages passes a module (fees or intakes) when at least this many of its rows are proven on the stored page and none contradicts an admitted value. Rows that are not proven stay held one by one.',
   'number', to_jsonb(5), 1, 100, 'rows', 3485, 'Job sizes',
   'security.mapping_sample_row_rule_v1; security.uni_adapter_mapping_qualify_v2 sample_only; security.mapping_module_activate_service_v1 (s1763)',
   'CF-247 s1763 (COORD-20261207-339)')
on conflict do nothing;

create function security.mapping_sample_row_rule_v1(p_provider uuid, p_job uuid, p_year integer, p_sample jsonb, p_pages jsonb)
returns jsonb language plpgsql stable security definer set search_path='' as $fn$
declare
  v_min integer := greatest(ceil(security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5))::integer, 1);
  v_int jsonb;
  v_fee jsonb;
  v_course jsonb;
begin
  -- the D74 binding of each sampled page to its course, else the page's own course
  select coalesce(jsonb_object_agg(e.id::text, coalesce(b.course_id, c.id)) filter (where coalesce(b.course_id, c.id) is not null), '{}'::jsonb) into v_course
    from pipeline.evidence_artifacts e
    left join catalogue.courses c on c.id = e.entity_id and c.provider_id = p_provider
    left join (select distinct on (d.evidence_id) d.evidence_id, d.course_id from security.d74_course_pages_v1(p_provider, p_job) d
                where d.bound and d.course_id is not null order by d.evidence_id, d.course_id) b on b.evidence_id = e.id
   where e.id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(p_pages, '[]'::jsonb)) x where pg_input_is_valid(x #>> '{}', 'uuid'));

  with s as (
    select (x->>'evidence_id')::uuid evidence_id, (x->>'date')::date d, nullif(btrim(x->>'period'), '') p, x->>'verdict' verdict
      from jsonb_array_elements(coalesce(p_sample, '[]'::jsonb)) x
     where x->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and pg_input_is_valid(x->>'evidence_id', 'uuid')),
  ok as (
    select s.*, (v_course->>s.evidence_id::text)::uuid course_id from s where s.verdict in ('ok', 'ok_calendar')),
  contra as (
    select ok.* from ok where ok.course_id is not null
       and exists (select from catalogue.course_intakes i where i.course_id = ok.course_id and i.status = 'active' and i.intake_year = p_year
                     and i.start_date is not null and i.start_date <> ok.d
                     and (extract(month from i.start_date) = extract(month from ok.d) or (ok.p is not null and lower(btrim(i.intake_label)) = lower(ok.p))))
       and not exists (select from catalogue.course_intakes i where i.course_id = ok.course_id and i.status = 'active' and i.intake_year = p_year
                         and i.start_date = ok.d))
  select jsonb_build_object(
           'rows', (select count(*) from s),
           'ok', (select count(*) from ok),
           'contradicting', (select count(*) from contra),
           'held', (select coalesce(jsonb_object_agg(h.verdict, h.n), '{}'::jsonb) from (select s.verdict, count(*) n from s where s.verdict not in ('ok', 'ok_calendar') group by 1) h),
           'contradictions', (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', c.evidence_id, 'course_id', c.course_id, 'date', c.d, 'period', c.p)
                                                order by c.evidence_id, c.d), '[]'::jsonb) from contra c),
           'min_ok_rows', v_min) into v_int;
  v_int := v_int || jsonb_build_object('passed', (v_int->>'ok')::integer >= v_min and (v_int->>'contradicting')::integer = 0);

  with f as (
    select res.evidence_id, (v_course->>res.evidence_id::text)::uuid course_id, (res.output->'fee'->>'amount')::numeric amount, res.output->'fee'->>'quote' q, res.output->'fee'->>'year' y,
           case lower(coalesce(res.output->'fee'->>'period', res.output->>'fee_period', '')) when 'year' then 'year' when 'annual' then 'year'
             when 'per_year' then 'year' when 'total' then 'total' when 'course_total' then 'total' when 'total_indicative' then 'total'
             when 'first_year' then 'first_year' end per,
           t.t
      from pipeline.reader_job_item_results res
      left join lateral (select r2.output->>'text' t from pipeline.reader_job_item_results r2 join pipeline.reader_jobs j2 on j2.id = r2.job_id
                          where j2.route = 'page_text_v1' and r2.evidence_id = res.evidence_id and r2.status = 'ok' and r2.output->>'text' is not null
                          order by r2.recorded_at desc limit 1) t on true
     where res.job_id = p_job and res.status = 'ok' and res.output->'fee'->>'amount' is not null
       and res.evidence_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(p_pages, '[]'::jsonb)) x where pg_input_is_valid(x #>> '{}', 'uuid'))
       and pg_input_is_valid(res.output->'fee'->>'amount', 'numeric')),
  v as (
    select f.*, case
        when f.t is null then 'no_page_text'
        when f.y is distinct from p_year::text or not coalesce(f.q ~ ('(^|[^0-9])' || p_year || '([^0-9]|$)'), false) then 'target_year_unproved'
        when coalesce(btrim(f.q), '') = '' or position(regexp_replace(lower(f.q), '\s+', ' ', 'g') in regexp_replace(lower(f.t), '\s+', ' ', 'g')) = 0 then 'quote_not_on_page'
        when f.amount is null or f.amount <= 0 or f.q ~* '\m(USD|NZD|CAD|SGD|EUR|GBP)\M'
          or not coalesce(replace(f.q, ',', '') ~* ('(\mAUD\M[[:space:]]*[$]?[[:space:]]*|\mAU?[$][[:space:]]*|(?<![[:alpha:]])[$][[:space:]]*)'
                                                   || replace(trim_scale(f.amount)::text, '.', '[.]') || '([.]00)?(?![0-9.])'), false)
          then 'aud_value_not_in_quote'
        else 'ok' end verdict
      from f),
  contra as (
    select v.* from v where v.verdict = 'ok' and v.course_id is not null
       and exists (select from catalogue.course_fees a where a.course_id = v.course_id and a.status = 'active' and a.audience = 'international'
                     and a.fee_type = 'provider_current_tuition' and a.fee_year = p_year and a.basis is distinct from 'registered_total_course'
                     and a.amount <> v.amount
                     and (v.per is null
                          or case lower(coalesce(a.basis, '')) when 'annual' then 'year' when 'year' then 'year' when 'per_year' then 'year'
                               when 'total' then 'total' when 'course_total' then 'total' when 'total_indicative' then 'total' when 'first_year' then 'first_year' end
                             is not distinct from v.per
                          or a.basis is null))
       and not exists (select from catalogue.course_fees a where a.course_id = v.course_id and a.status = 'active' and a.audience = 'international'
                         and a.fee_type = 'provider_current_tuition' and a.fee_year = p_year and a.amount = v.amount))
  select jsonb_build_object(
           'rows', (select count(*) from v),
           'ok', (select count(*) from v where v.verdict = 'ok'),
           'contradicting', (select count(*) from contra),
           'held', (select coalesce(jsonb_object_agg(h.verdict, h.n), '{}'::jsonb) from (select v.verdict, count(*) n from v where v.verdict <> 'ok' group by 1) h),
           'contradictions', (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', c.evidence_id, 'course_id', c.course_id, 'amount', c.amount, 'period', c.per)
                                                order by c.evidence_id), '[]'::jsonb) from contra c),
           'min_ok_rows', v_min) into v_fee;
  v_fee := v_fee || jsonb_build_object('passed', (v_fee->>'ok')::integer >= v_min and (v_fee->>'contradicting')::integer = 0);

  return jsonb_build_object('basis', 'row_level', 'year', p_year, 'intakes', v_int, 'fees', v_fee);
end $fn$;
comment on function security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb) is
  'CF-247 s1763 (COORD-339, engine defect 5): per module (fees, intakes), the proven rows of a sample_only qualification''s sampled stored pages and the rows that contradict an admitted value; passed when at least mapping.qualify_min_ok_rows are proven and none contradicts.';
revoke all on function security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb) from public, anon, authenticated, service_role;

do $qualify$
declare
  d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
  pairs text[][] := array[
    array[$o$'sample_pages', (select count(*) from sp), $o$,
          $n$'sample_pages', (select count(*) from sp), 'sample_page_ids', (select coalesce(jsonb_agg(sp.evidence_id order by sp.evidence_id), '[]'::jsonb) from sp), $n$],
    array[$o$    v_fee_pass := false;
    v_int_pass := (r->>'sample_rows')::int > 0
                  and (r->>'sample_ok')::numeric / greatest((r->>'sample_rows')::numeric,1)
                    >= security.pipeline_num_v1('mapping.qualify_intake_agree_min',0.9)
                  and (r->>'intake_pages_with_rows')::numeric / greatest((r->>'intake_pages_read')::numeric, 1) >= security.pipeline_num_v1('mapping.activate_min_coverage', 0.9);$o$,
          $n$    -- s1763 (COORD-339, engine defect 5; Platform Admin 6 Dec 23:55): each module passes on its own proven rows of the sampled stored pages:
    -- at least mapping.qualify_min_ok_rows proven and none contradicting an admitted value; rows not proven stay held one by one in D74
    r := r || jsonb_build_object('row_rule', security.mapping_sample_row_rule_v1(p_provider, p_job, v_year, r->'sample', r->'sample_page_ids'));
    v_fee_pass := coalesce((r #>> '{row_rule,fees,passed}')::boolean, false);
    v_int_pass := coalesce((r #>> '{row_rule,intakes,passed}')::boolean, false);$n$],
    array[$o$v_int_pass := false;$o$, $n$v_int_pass := false; v_fee_pass := false;$n$],
    array[$o$v_pass := v_int_pass;$o$, $n$v_pass := v_int_pass or v_fee_pass;$n$]];
  i integer;
begin
  for i in 1 .. array_length(pairs, 1) loop
    if (length(d) - length(replace(d, pairs[i][1], ''))) / length(pairs[i][1]) <> 1 then
      raise exception 's1763: qualify replacement % is not the expected one', i;
    end if;
    d := replace(d, pairs[i][1], pairs[i][2]);
  end loop;
  execute d;
end $qualify$;

do $activate$
declare
  d text := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure);
  o1 text := $o$  if p_module = 'fees' then
    v_agree := (r->>'fee_agree')$o$;
  n1 text := $n$  if r->>'baseline' = 'sample_only' and jsonb_typeof(r->'row_rule'->p_module) = 'object' then  -- s1763 (COORD-339): the module's proven rows
    v_agree := (r->'row_rule'->p_module->>'ok')::numeric
               / nullif((r->'row_rule'->p_module->>'ok')::numeric + (r->'row_rule'->p_module->>'contradicting')::numeric, 0);
    v_cov := least(1, (r->'row_rule'->p_module->>'ok')::numeric / nullif((r->'row_rule'->p_module->>'min_ok_rows')::numeric, 0));
  elsif p_module = 'fees' then
    v_agree := (r->>'fee_agree')$n$;
  o2 text := $o$and r->>'baseline' in ('admitted_subset', 'sample_only') and exists$o$;
  n2 text := $n$and r->>'baseline' in ('admitted_subset', 'sample_only') and jsonb_typeof(r->'row_rule'->'intakes') is distinct from 'object' and exists$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1763: the activation figures are not the expected ones'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 2 then raise exception 's1763: the activation sample checks are not the expected ones'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $activate$;

do $fingerprint$
declare
  d text := pg_get_functiondef('security.workflow_requalify_input_fingerprint_v1(uuid,text,jsonb,uuid[])'::regprocedure);
  o text := $o$||pg_get_functiondef('security.d74_baseline_v2(uuid,text,integer,integer)'::regprocedure));$o$;
  n text := $n$||pg_get_functiondef('security.d74_baseline_v2(uuid,text,integer,integer)'::regprocedure)
      ||pg_get_functiondef('security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure));$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then
    raise exception 's1763: the fees and intakes comparator is not the expected one';
  end if;
  execute replace(d, o, n);
end $fingerprint$;
