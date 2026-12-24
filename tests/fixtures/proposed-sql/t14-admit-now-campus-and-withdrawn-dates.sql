-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T14). S1-Build numbers and writes the migration.
-- Why: a page can print a start for one campus only, for example an offshore partner. D74 finds the campus by its printed name (with the university's own
-- campus_aliases) and holds a name it cannot place (CAMPUS_UNPROVED). Admit now compares the exact name, and when that fails it writes the date with no
-- campus: for the whole course. It also writes again, under its own key, a date that was withdrawn from the very copy it reads.
-- What: Admit now finds the campus as D74 does and holds a named campus it cannot place (campus_unproved); and it holds a date withdrawn from the same stored
-- copy (withdrawn_from_this_copy). Another copy can still prove a withdrawn date again, as it should.
-- For S1-Build to settle: security.intake_named_campus_v1 repeats the match inside security.d74_intake_proofs_v1; one shared function would serve both, at
-- the cost of moving the D74 build key. Rows already stored with no campus are not changed.
create function security.intake_named_campus_v1(p_provider uuid, p_name text) returns uuid language sql stable security definer set search_path to '' as $$
  select (array_agg(c.id))[1] from catalogue.campuses c
   where c.provider_id = p_provider and c.status = 'active' and nullif(btrim(p_name), '') is not null
     and (lower(btrim(c.name)) = lower(btrim(p_name))
          or c.id::text = coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) ->> lower(btrim(p_name))
          or regexp_replace(c.name, '^[^-]+ - ', '') is distinct from c.name
             and array(select t from regexp_split_to_table(lower(regexp_replace(c.name, '^[^-]+ - ', '')), '[^[:alnum:]]+') t where t <> '' order by t)
               = array(select t from regexp_split_to_table(lower(p_name), '[^[:alnum:]]+') t where t <> '' order by t))
  having count(*) = 1
$$;
do $patch$
declare
  v_def text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid, jsonb)'::regprocedure);
  v_old text := 'select cp.id into v_campus from catalogue.campuses cp where cp.provider_id = r.provider_id and cp.status = ''active'' and lower(cp.name) = lower(r.campus) limit 1;';
  v_held text := 'elsif r.malformed then v_res := jsonb_build_object(''outcome'', ''held'', ''reason'', ''malformed_reading'');';
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 2 or (length(v_def) - length(replace(v_def, v_held, ''))) / length(v_held) <> 1 then
    raise exception 'reader_job_admit_intakes_v1 is not the expected text'; end if;
  v_def := replace(v_def, v_old, 'v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);');
  execute replace(v_def, v_held, v_held || E'\n    elsif r.campus is not null and security.intake_named_campus_v1(r.provider_id, r.campus) is null then v_res := jsonb_build_object(''outcome'', ''held'', ''reason'', ''campus_unproved'');\n'
    || E'    elsif r.d is not null and exists (select 1 from catalogue.course_intakes w where w.course_id = r.course_id and w.status = ''withdrawn'' and w.start_date = r.d and w.evidence_id = r.evidence_id) then\n'
    || E'      v_res := jsonb_build_object(''outcome'', ''held'', ''reason'', ''withdrawn_from_this_copy'');');
end $patch$;
