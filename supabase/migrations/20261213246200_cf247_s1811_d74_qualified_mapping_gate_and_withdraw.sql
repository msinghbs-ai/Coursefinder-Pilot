-- CF-247 s1811 (S2-Dev-B, 8 Dec 2026; COORD-20261208-427 item 9 and COORD-20261208-430; Platform Admin "Yes to all", 8 Dec 2026 09:24):
--   1. D74 admits only from reader jobs whose mapping version is qualified or active (11 CSU rows went live from a v4 draft; live 8 Dec:
--      544 D74 receipts in the last 7 days came from jobs on draft versions, 12 universities). security.d74_job_mapping_qualified_v1(provider,
--      job) is true when the job's manifest names that university's mapping version and the version is now qualified or active, or is the
--      active version of a module. The two D74 candidate lists leave other jobs out, and the three D74 batches (intakes, fees, English) hold
--      with MAPPING_VERSION_NOT_QUALIFIED when called for one directly. Five guarded in-place edits (live body md5 checked first).
--   2. security.d74_receipt_withdraw_v1(receipt_ids, reason, actor): the service withdraw of D74 admissions. Each receipt must be a D74
--      pilot_write_v1 insert into course_intakes, course_fees or course_english_requirements whose row is still active as admitted. The row is
--      set withdrawn (intakes, English) or inactive (fees: the table has no withdrawn status), never deleted, under the governed fence for
--      intakes and fees, with a d74_receipt_withdraw event (before, after, reason, actor) per receipt; search is refreshed for the courses.
--      At most d74.withdraw_max_receipts receipts a call (new setting), so it is never a bulk withdrawal. No manual lock is set.
--   3. COORD-20261208-430: the fee check of sample_only qualification (security.mapping_sample_row_rule_v1) applies the fee reader rules that
--      admission applies (security.d74_fee_proofs_v1, s1801): fees.allowed_periods and fees.basis_patterns (new verdict fee_basis_unproved),
--      and fees.aud_markers and fees.foreign_currency_codes in place of the words written in the function. Three guarded in-place edits.
-- Replaces: security.d74_intake_candidates_v1, security.d74_field_candidates_v1, security.d74_intake_batch_v1, security.d74_fee_batch_v1,
--   security.d74_english_batch_v1 and security.mapping_sample_row_rule_v1 as live on 8 Dec 2026 (body md5 checked below).
-- Retires: nothing.
-- G1: no job. G2: one setting (d74.withdraw_max_receipts). G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

create or replace function security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select exists (
    select 1 from pipeline.reader_job_manifests m
     cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) map
     where m.job_id = p_job and map->>'provider_id' = p_provider::text
       and pg_input_is_valid(map->>'mapping_version', 'integer')
       and (exists (select 1 from pipeline.uni_adapter_mapping_versions v
                     where v.provider_id = p_provider and v.version = (map->>'mapping_version')::integer and v.state in ('qualified', 'active'))
            or exists (select 1 from pipeline.mapping_module_state s
                        where s.provider_id = p_provider and s.active_version = (map->>'mapping_version')::integer)))
$function$;
comment on function security.d74_job_mapping_qualified_v1(uuid, uuid) is
  'CF-247 s1811 (COORD-20261208-427 item 9): true when the reader job ran on a mapping version of the university that is now qualified or active (or a module''s active version). D74 admits only from such jobs.';
revoke all on function security.d74_job_mapping_qualified_v1(uuid, uuid) from public, anon, authenticated;

do $m$
declare
  d text;
  c1_old constant text := $o$    where j.state='done' and j.route='fields_v1' and manifest.fee_year=p_year$o$;
  c1_new constant text := $o$    where j.state='done' and j.route='fields_v1' and manifest.fee_year=p_year
      and security.d74_job_mapping_qualified_v1(p.id,j.id)  -- s1811 (item 9): only jobs on a qualified or active mapping version$o$;
  c2_old constant text := $o$    where j.state='done' and j.route='fields_v1' and m.fee_year=p_year$o$;
  c2_new constant text := $o$    where j.state='done' and j.route='fields_v1' and m.fee_year=p_year
      and security.d74_job_mapping_qualified_v1(p.id,j.id)  -- s1811 (item 9): only jobs on a qualified or active mapping version$o$;
  b_gate constant text := $o$
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job) then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;  -- s1811 (item 9)$o$;
  b1_old constant text := $o$  if not pg_try_advisory_xact_lock(hashtext('d74-intakes:'||p_provider)) then return jsonb_build_object('state','busy'); end if;$o$;
  b2_old constant text := $o$  if not pg_try_advisory_xact_lock(security.course_fee_writer_key_v1(p_provider)) then return jsonb_build_object('state','busy'); end if;$o$;
  b3_old constant text := $o$  if not pg_try_advisory_xact_lock(hashtext('d74-english:'||p_provider)) then return jsonb_build_object('state','busy'); end if;$o$;
  s1_old constant text := $o$  v_course jsonb;
begin$o$;
  s1_new constant text := $o$  v_course jsonb;
  -- s1811 (COORD-20261208-430): the fee reader rules admission applies (security.d74_fee_proofs_v1, s1801)
  v_periods text[] := array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null)));
  v_basis_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words');
  v_aud_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation');
  v_foreign_rx text := security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words');
begin$o$;
  s2_old constant text := $o$res.output->'fee'->>'quote' q, res.output->'fee'->>'year' y,$o$;
  s2_new constant text := $o$res.output->'fee'->>'quote' q, res.output->'fee'->>'year' y, coalesce(res.output->'fee'->>'period', res.output->>'fee_period', '') per_raw,$o$;
  s3_old constant text := $o$        when f.amount is null or f.amount <= 0 or f.q ~* '\m(USD|NZD|CAD|SGD|EUR|GBP)\M'
          or not coalesce(replace(f.q, ',', '') ~* ('(\mAUD\M[[:space:]]*[$]?[[:space:]]*|\mAU?[$][[:space:]]*|(?<![[:alpha:]])[$][[:space:]]*)'
                                                   || replace(trim_scale(f.amount)::text, '.', '[.]') || '([.]00)?(?![0-9.])'), false)
          then 'aud_value_not_in_quote'$o$;
  s3_new constant text := $o$        when f.amount is null or f.amount <= 0 or coalesce(f.q ~* v_foreign_rx, false)
          or not coalesce(replace(f.q, ',', '') ~* (v_aud_rx || replace(trim_scale(f.amount)::text, '.', '[.]') || '([.]00)?(?![0-9.])'), false)
          then 'aud_value_not_in_quote'
        when not (f.per_raw = any (v_periods)) or not coalesce(f.q ~* v_basis_rx, false)
          then 'fee_basis_unproved'  -- s1811 (COORD-20261208-430): the period and basis rules admission applies$o$;
begin
  -- pre-checks: the live bodies are the ones these edits were written against
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_intake_candidates_v1(integer,integer)'::regprocedure) <> '26cfbe506bbc6b30f904c5b77baed9a0' then raise exception 'pre-check: d74_intake_candidates_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_field_candidates_v1(integer,integer)'::regprocedure) <> '898aee1b51d862c43f89c79b7090d2ec' then raise exception 'pre-check: d74_field_candidates_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure) <> '9cfcd4573adc8fbc9685646e8f46ee00' then raise exception 'pre-check: d74_intake_batch_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure) <> '297a141d16a99d2dcd879b37efa5820d' then raise exception 'pre-check: d74_fee_batch_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure) <> 'd7130a1c05bf66b1a5e1af5e7d41929f' then raise exception 'pre-check: d74_english_batch_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure) <> '398a87df581750f4635fd818a241cd76' then raise exception 'pre-check: mapping_sample_row_rule_v1 changed'; end if;

  d := pg_get_functiondef('security.d74_intake_candidates_v1(integer,integer)'::regprocedure);
  if (length(d) - length(replace(d, c1_old, ''))) / length(c1_old) <> 1 then raise exception 'edit c1: anchor not found exactly once'; end if;
  execute replace(d, c1_old, c1_new);
  d := pg_get_functiondef('security.d74_field_candidates_v1(integer,integer)'::regprocedure);
  if (length(d) - length(replace(d, c2_old, ''))) / length(c2_old) <> 1 then raise exception 'edit c2: anchor not found exactly once'; end if;
  execute replace(d, c2_old, c2_new);
  d := pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  if (length(d) - length(replace(d, b1_old, ''))) / length(b1_old) <> 1 then raise exception 'edit b1: anchor not found exactly once'; end if;
  execute replace(d, b1_old, b1_old || b_gate);
  d := pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  if (length(d) - length(replace(d, b2_old, ''))) / length(b2_old) <> 1 then raise exception 'edit b2: anchor not found exactly once'; end if;
  execute replace(d, b2_old, b2_old || b_gate);
  d := pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure);
  if (length(d) - length(replace(d, b3_old, ''))) / length(b3_old) <> 1 then raise exception 'edit b3: anchor not found exactly once'; end if;
  execute replace(d, b3_old, b3_old || b_gate);
  d := pg_get_functiondef('security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure);
  if (length(d) - length(replace(d, s1_old, ''))) / length(s1_old) <> 1 then raise exception 'edit s1: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, s2_old, ''))) / length(s2_old) <> 1 then raise exception 'edit s2: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, s3_old, ''))) / length(s3_old) <> 1 then raise exception 'edit s3: anchor not found exactly once'; end if;
  execute replace(replace(replace(d, s1_old, s1_new), s2_old, s2_new), s3_old, s3_new);

  -- post-checks: every edit is in the live body
  if position('s1811 (item 9)' in (select prosrc from pg_proc where oid = 'security.d74_intake_candidates_v1(integer,integer)'::regprocedure)) = 0
     or position('s1811 (item 9)' in (select prosrc from pg_proc where oid = 'security.d74_field_candidates_v1(integer,integer)'::regprocedure)) = 0
     or position('MAPPING_VERSION_NOT_QUALIFIED' in (select prosrc from pg_proc where oid = 'security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('MAPPING_VERSION_NOT_QUALIFIED' in (select prosrc from pg_proc where oid = 'security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('MAPPING_VERSION_NOT_QUALIFIED' in (select prosrc from pg_proc where oid = 'security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('fee_basis_unproved' in (select prosrc from pg_proc where oid = 'security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure)) = 0 then
    raise exception 'post-check: an s1811 edit is not in the live body';
  end if;
end $m$;

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','d74.withdraw_max_receipts','D74 withdraw: receipts in one call',
  'The most D74 admission receipts one service withdrawal may take. A larger withdrawal is a bulk withdrawal and goes to the Platform Admin.',
  'number','50',1,500,'receipts',3660,'D74','security.d74_receipt_withdraw_v1','s1811 COORD-20261208-427 item 9')
on conflict do nothing;

create or replace function security.d74_receipt_withdraw_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_reason text := btrim(coalesce(p_reason, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_ids bigint[];
  v_max integer := greatest(1, security.pipeline_num_v1('d74.withdraw_max_receipts', 50)::integer);
  v_courses uuid[];
  v_domains text[];
  v_fence jsonb;
  v_claimed uuid[] := '{}';
  r record;
  v_status text; v_after text; v_why text; v_event bigint; v_done boolean;
  v_res jsonb := '[]'::jsonb;
  v_pub jsonb := '{}'::jsonb;
  v_scope text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the withdrawal' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who withdraws' using errcode = '22023'; end if;
  select array_agg(distinct x order by x) into v_ids from unnest(coalesce(p_receipt_ids, '{}'::bigint[])) x where x is not null;
  if coalesce(cardinality(v_ids), 0) = 0 then raise exception 'INVALID_INPUT: name the receipts to withdraw' using errcode = '22023'; end if;
  if cardinality(v_ids) > v_max then
    raise exception 'INVALID_INPUT: % receipts is more than d74.withdraw_max_receipts (%); a bulk withdrawal goes to the Platform Admin', cardinality(v_ids), v_max using errcode = '22023';
  end if;

  -- the governed fence for the intake and fee rows (the English table is not fenced)
  select array_agg(distinct (e.detail->>'course_id')::uuid), array_agg(distinct case e.detail->>'table' when 'catalogue.course_intakes' then 'intakes' when 'catalogue.course_fees' then 'fees' end)
         filter (where e.detail->>'table' in ('catalogue.course_intakes', 'catalogue.course_fees'))
    into v_courses, v_domains
    from pipeline.admin_control_events e
   where e.id = any (v_ids) and e.action = 'pilot_write_v1' and e.detail->>'by' = 'D74' and e.detail->>'write' = 'insert'
     and e.detail->>'table' in ('catalogue.course_intakes', 'catalogue.course_fees') and pg_input_is_valid(e.detail->>'course_id', 'uuid');
  v_domains := array_remove(v_domains, null);
  if coalesce(cardinality(v_domains), 0) > 0 then
    v_fence := security.mdg_governed_begin_v1('d74-withdraw:' || txid_current(), v_courses, v_domains, null);
    v_claimed := array(select x::uuid from jsonb_array_elements_text(coalesce(v_fence->'claimed', '[]'::jsonb)) x);
    perform security.mdg_present_v1(v_fence);
  end if;

  for r in
    select i.id receipt_id, e.id event_id, e.area, e.detail, e.detail->>'table' tbl,
           case when pg_input_is_valid(e.detail->>'row_id', 'uuid') then (e.detail->>'row_id')::uuid end row_id,
           case when pg_input_is_valid(e.detail->>'course_id', 'uuid') then (e.detail->>'course_id')::uuid end course_id
      from unnest(v_ids) i(id)
      left join pipeline.admin_control_events e on e.id = i.id and e.action = 'pilot_write_v1' and e.detail->>'by' = 'D74' and e.detail->>'write' = 'insert'
     order by i.id
  loop
    v_done := false; v_why := null; v_event := null; v_status := null; v_after := null;
    if r.event_id is null then
      v_why := 'not a D74 admission receipt';
    elsif r.tbl not in ('catalogue.course_intakes', 'catalogue.course_fees', 'catalogue.course_english_requirements') then
      v_why := 'not an intake, fee or English row (' || coalesce(r.tbl, 'no table') || ')';
    elsif r.row_id is null or r.course_id is null then
      v_why := 'the receipt names no row or course';
    elsif not security.d74_receipt_payload_active_v1(r.detail, r.course_id) then
      v_why := 'the row is no longer active as admitted';
    elsif r.tbl in ('catalogue.course_intakes', 'catalogue.course_fees') and not (r.course_id = any (v_claimed)) then
      v_why := 'the course is held by another governed writer; try again';
    else
      begin
        if r.tbl = 'catalogue.course_intakes' then
          v_status := 'active'; v_after := 'withdrawn';
          update catalogue.course_intakes set status = v_after where id = r.row_id and course_id = r.course_id and status = v_status;
        elsif r.tbl = 'catalogue.course_english_requirements' then
          v_status := 'active'; v_after := 'withdrawn';
          update catalogue.course_english_requirements set status = v_after where id = r.row_id and course_id = r.course_id and status = v_status;
        else
          v_status := 'active'; v_after := 'inactive';  -- fixed: course_fees has no withdrawn status (check constraint)
          update catalogue.course_fees set status = v_after, updated_at = now() where id = r.row_id and course_id = r.course_id and status = v_status;
        end if;
        if found then
          insert into pipeline.admin_control_events(area, action, target, detail, actor)
          values (r.area, 'd74_receipt_withdraw', r.row_id::text,
                  jsonb_build_object('decision', 'COORD-20261208-427 item 9: service withdraw of a D74 admission', 'receipt_id', r.receipt_id,
                                     'table', r.tbl, 'row_id', r.row_id, 'course_id', r.course_id, 'provider_id', r.detail->>'provider_id',
                                     'reader_job_id', r.detail->>'reader_job_id', 'before', jsonb_build_object('status', v_status),
                                     'after', jsonb_build_object('status', v_after), 'reason', v_reason, 'actor', v_actor), null)
          returning id into v_event;
          v_done := true;
          v_scope := case r.tbl when 'catalogue.course_intakes' then 'intakes' when 'catalogue.course_fees' then 'fees' else 'english' end;
          v_pub := jsonb_set(v_pub, array[v_scope], coalesce(v_pub->v_scope, '[]'::jsonb) || to_jsonb(r.course_id::text));
        else
          v_why := 'the row changed while it was being withdrawn';
        end if;
      exception when others then
        v_why := left(sqlerrm, 300);
      end;
    end if;
    v_res := v_res || jsonb_build_array(jsonb_build_object('receipt_id', r.receipt_id, 'withdrawn', v_done, 'table', r.tbl, 'row_id', r.row_id,
                                                           'course_id', r.course_id, 'event_id', v_event, 'why', v_why));
  end loop;

  if v_fence is not null then perform security.mdg_governed_end_v1(v_fence, 'd74_receipt_withdraw'); end if;
  -- search follows the withdrawn rows
  foreach v_scope in array coalesce(array(select k from jsonb_object_keys(v_pub) k order by k), '{}'::text[]) loop
    v_pub := jsonb_set(v_pub, array[v_scope], security.gdam_publish_v1(array(select distinct (x #>> '{}')::uuid from jsonb_array_elements(v_pub->v_scope) x), 'courses', v_scope));
  end loop;

  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids),
                            'withdrawn', (select count(*) from jsonb_array_elements(v_res) x where (x->>'withdrawn')::boolean),
                            'receipts', v_res, 'search', v_pub);
end $function$;
comment on function security.d74_receipt_withdraw_v1(bigint[], text, text) is
  'CF-247 s1811 (COORD-20261208-427 item 9): service withdraw of D74 admission receipts (intakes, fees, English). The row is set withdrawn (fees: inactive), never deleted, with a d74_receipt_withdraw event; search is refreshed. At most d74.withdraw_max_receipts a call.';
revoke all on function security.d74_receipt_withdraw_v1(bigint[], text, text) from public, anon, authenticated;
grant execute on function security.d74_receipt_withdraw_v1(bigint[], text, text) to service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.d74_job_mapping_qualified_v1', 'L4 admit', 'Admission', 'D74 gate: the reader job ran on a qualified or active mapping version', 'active', 's1811', 'COORD-20261208-427 item 9'),
  ('function', 'security.d74_receipt_withdraw_v1', 'L4 admit', 'Admission', 'Service withdraw of D74 admission receipts (intakes, fees, English), logged, never deleted', 'active', 's1811', 'COORD-20261208-427 item 9'),
  ('setting', 'd74.withdraw_max_receipts', 'L4 admit', 'Admission', 'The most D74 receipts one service withdrawal may take', 'active', 's1811', 'COORD-20261208-427 item 9')
on conflict do nothing;
