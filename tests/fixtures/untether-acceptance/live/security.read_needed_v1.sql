CREATE OR REPLACE FUNCTION security.read_needed_v1(p_evidence uuid, p_route text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- PR M: whether a read of this stored course page is needed: needed / already_filled_skip / reread_due, with the fields checked
declare e pipeline.evidence_artifacts; c catalogue.courses; fields jsonb; v_due jsonb; f text; filled jsonb := '{}'::jsonb; all_filled boolean := true; last_ok timestamptz;
  y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
begin
  -- "route=field,field" entries of read.skip_filled_fields
  select to_jsonb(array(select btrim(t) from unnest(string_to_array(split_part(x, '=', 2), ',')) t where btrim(t) <> '')) into fields
    from jsonb_array_elements_text(case when jsonb_typeof(security.toolset_setting('pipeline', 'read.skip_filled_fields')) = 'array'
                                        then security.toolset_setting('pipeline', 'read.skip_filled_fields') else '[]'::jsonb end) x
   where btrim(split_part(x, '=', 1)) = p_route limit 1;
  if jsonb_typeof(fields) is distinct from 'array' or jsonb_array_length(fields) = 0 then return jsonb_build_object('decision', 'needed', 'why', 'route_not_listed'); end if;
  select * into e from pipeline.evidence_artifacts where id = p_evidence;
  if e.id is null then return jsonb_build_object('decision', 'needed', 'why', 'no_evidence'); end if;
  select * into c from catalogue.courses where id = e.entity_id;
  if c.id is null then return jsonb_build_object('decision', 'needed', 'why', 'not_a_course_page'); end if;
  for f in select jsonb_array_elements_text(fields) loop
    filled := filled || jsonb_build_object(f, case f
      when 'fee' then exists (select from catalogue.course_fees x where x.course_id = c.id and x.status = 'active' and x.fee_year = y and x.audience = 'international')
      when 'intake' then exists (select from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active' and x.intake_year = y and x.start_date is not null)
      when 'english' then exists (select from catalogue.course_english_requirements x where x.course_id = c.id and x.status = 'active')
      when 'entry' then exists (select from catalogue.course_entry_requirements x where x.course_id = c.id and x.status = 'active')
      when 'description' then nullif(btrim(coalesce(c.description, '')), '') is not null
      else false end);
    if not (filled ->> f)::boolean then all_filled := false; end if;
  end loop;
  if not all_filled then return jsonb_build_object('decision', 'needed', 'why', 'field_missing', 'filled', filled, 'course_id', c.id); end if;
  select max(r.recorded_at) into last_ok from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = p_route and r.status = 'ok' and r.evidence_sha256 = e.content_hash;
  if last_ok is null then return jsonb_build_object('decision', 'reread_due', 'why', 'copy_never_read', 'filled', filled, 'course_id', c.id); end if;
  -- CF-247 s2121 (release 105 §1 B1): a held page is read again after its module's switch-on or a rule change, or while a field is partly held
  for f in select jsonb_array_elements_text(fields) loop
    v_due := security.read_due_v1(c.id, e.id, p_route, f);
    if coalesce((v_due ->> 'due')::boolean, false) then
      return jsonb_build_object('decision', 'reread_due', 'why', v_due ->> 'why', 'field', f, 'filled', filled, 'course_id', c.id, 'last_read', last_ok);
    end if;
  end loop;
  if last_ok < security.engine_yearly_refresh_since_v1() then  -- s1888 Engine control: Yearly refresh re-reads a filled page last read before the switch
    return jsonb_build_object('decision', 'reread_due', 'why', 'yearly_refresh', 'filled', filled, 'course_id', c.id, 'last_read', last_ok);
  end if;
  if last_ok < now() - make_interval(days => security.pipeline_num_v1('read.skip_filled_recheck_days', 30)::int) then
    return jsonb_build_object('decision', 'reread_due', 'why', 'recheck_due', 'filled', filled, 'course_id', c.id, 'last_read', last_ok);
  end if;
  return jsonb_build_object('decision', 'already_filled_skip', 'filled', filled, 'course_id', c.id, 'provider_id', c.provider_id, 'last_read', last_ok);
end $function$
