CREATE OR REPLACE FUNCTION security.entry_matrix_identity_tg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  -- RMIT band fix (26 Oct 2026): the level label is one of the row's condition keys (two levels can map to one study level)
  new.row_hash := security.entry_matrix_row_hash_v1(new.provider_id, new.course_id, new.country_code, new.study_level_id, new.benchmark_band, new.qualification_name,
    (case when jsonb_typeof(new.conditions) = 'array' then new.conditions else '[]'::jsonb end)
    || case when nullif(btrim(new.level_label), '') is not null then jsonb_build_array(jsonb_build_object('key', 'level: ' || btrim(new.level_label))) else '[]'::jsonb end
    -- F-AER.08 (12 Nov 2026): the printed course (a stream of one catalogue course has its own minimum)
    || case when nullif(btrim(new.course_label), '') is not null then jsonb_build_array(jsonb_build_object('key', 'course: ' || btrim(new.course_label))) else '[]'::jsonb end);
  if tg_op = 'INSERT' then
    new.version := coalesce(new.version, 1);
  elsif new.row_hash is not distinct from old.row_hash
        and (new.min_grade, new.min_value, new.grade_scale, new.conditions, new.routes, new.qualification_name, new.quote, new.edition)
            is distinct from (old.min_grade, old.min_value, old.grade_scale, old.conditions, old.routes, old.qualification_name, old.quote, old.edition) then
    new.version := coalesce(old.version, 1) + 1;  -- same identity, changed content: a delta
  end if;
  return new;
end $function$
