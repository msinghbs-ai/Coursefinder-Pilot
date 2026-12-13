-- CF-247 s1934 (design change part C item 6, quarterly re-qualification; Platform Admin approval by name 12 Dec 2026 07:38 and 07:59).
-- Replaces: re-qualification that happened only when the reader build changed
-- Retires: nothing
--
-- An active mapping version whose last qualification is older than layer3_rules.requalify_days (setting, 90) is read again on its freshest stored
-- pages (security.mapping_requalify_reads_v1) and judged again (security.mapping_qualification_carry_forward_v1), on the confirmed reader build,
-- exactly as a version qualified before a build confirmation is. A version re-qualified inside the window is not read again until the window
-- passes. Nothing is switched on or off by this step: a version that no longer passes is recorded with its result. No d74_ function; no catalogue
-- value; nothing dropped.

do $$
begin
  if (select md5(prosrc) from pg_proc where proname = 'mapping_requalify_reads_v1' and pronamespace = 'security'::regnamespace) <> '528c2bf69dde3bcd8155a706f43f5b45' then
    raise exception 's1934: security.mapping_requalify_reads_v1 is not the version this change was written against'; end if;
  if (select md5(prosrc) from pg_proc where proname = 'mapping_qualification_carry_forward_v1' and pronamespace = 'security'::regnamespace) <> 'b4cdc416f25e29f0f29318e26c18b19a' then
    raise exception 's1934: security.mapping_qualification_carry_forward_v1 is not the version this change was written against'; end if;
end $$;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'layer3_rules.requalify_days', 'Mapping re-qualification: every so many days',
        'An active mapping version whose last qualification is older than this is read again on its freshest stored pages and judged again on the confirmed reader build.',
        'number', to_jsonb(90), 7, 365, 'days', 'Layer 3 reading rules', 'security.mapping_requalify_reads_v1; security.mapping_qualification_carry_forward_v1', 3970,
        'CF-247 s1934 (Platform Admin approval 12 Dec 2026 07:38 and 07:59: quarterly re-qualification)')
on conflict (toolset_key, key) do nothing;

do $$
declare v_def text; f text; v_n int;
  v_ex_old text := $o$and x.reader_build = v_build and x.saved_at >= v_conf.confirmed_at)$o$;
  v_ex_new text := $n$and x.reader_build = v_build
                        and x.saved_at >= greatest(v_conf.confirmed_at, now() - make_interval(days => security.pipeline_num_v1('layer3_rules.requalify_days', 90)::integer)))  -- CF-247 s1934$n$;
  v_pr_old text := $o$and (coalesce(v.qualification->>'reader_build', '') <> v_build or nullif(v.qualification->>'bound_at', '')::timestamptz < v_conf.confirmed_at)$o$;
  v_pr_new text := $n$and (coalesce(v.qualification->>'reader_build', '') <> v_build or nullif(v.qualification->>'bound_at', '')::timestamptz < v_conf.confirmed_at
            -- CF-247 s1934: an active version is judged again once its last qualification is older than layer3_rules.requalify_days
            or (v.state = 'active' and coalesce(v.qualified_at, '-infinity'::timestamptz)
                                         < now() - make_interval(days => security.pipeline_num_v1('layer3_rules.requalify_days', 90)::integer)))$n$;
begin
  foreach f in array array['security.mapping_requalify_reads_v1(integer)', 'security.mapping_qualification_carry_forward_v1(integer)'] loop
    v_def := pg_get_functiondef(f::regprocedure);
    v_n := (length(v_def) - length(replace(v_def, v_ex_old, ''))) / length(v_ex_old);
    if v_n <> 1 or (length(v_def) - length(replace(v_def, v_pr_old, ''))) / length(v_pr_old) <> 1 then
      raise exception 's1934: the version selection of % was not found once', f;
    end if;
    execute replace(replace(v_def, v_ex_old, v_ex_new), v_pr_old, v_pr_new);
  end loop;
end $$;
