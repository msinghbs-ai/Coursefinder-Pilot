CREATE OR REPLACE FUNCTION security.d74_receipt_withdraw_v1(p_receipt_ids bigint[], p_reason text, p_actor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
end $function$
