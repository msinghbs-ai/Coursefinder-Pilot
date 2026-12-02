-- CF-247 s1491 (2 Dec 2026, S2-Build; prompt 20:30 AEDT "Reader, Parser & Row-Rule Fixes", reason 4 "not entry requirements"): 29 refused corrected course reads
-- (2 Dec 2026 20:45 AEDT) were refused only because they kept rows the setting entry.nonrequirement_patterns names as not entry requirements (marketing lines,
-- LANTITE, "if you have qualifications from another country"); security.course_entry_read_check_v1 flags every such row. The worker now drops those rows under
-- the non-holding reason not_requirement (course-entry.ts entryNonRequirementPatterns), from the same setting, so the reader and the check agree. The worker reads
-- its settings through public.svc_worker_settings_v1, which does not return that key; it now does (one key, md5-guarded one-place edit). The check, the
-- patterns, the hold reasons and the admission bar are unchanged.
-- G1: no job. G2: the patterns stay one setting. G3: no frozen object. Locks, cron and spend unchanged.
-- Replaces: nothing
-- Retires: nothing

do $edit$
declare v_def text := pg_get_functiondef('public.svc_worker_settings_v1()'::regprocedure);
  v_old text := E'or (s.toolset_key = ''pipeline'' and s.key like ''admission.%''));';
  v_new text := E'or (s.toolset_key = ''pipeline'' and s.key like ''admission.%'')\n              or (s.toolset_key = ''pipeline'' and s.key = ''entry.nonrequirement_patterns''));  -- CF-247 s1491: the reader drops what the read check names as not a requirement';
begin
  if md5(v_def) <> '328f0fae93ee68297e1f45f1ea5e427f' then raise exception 'CF-247 s1491: svc_worker_settings_v1 is not the live definition this change was written against'; end if;
  if (select count(*) from regexp_matches(v_def, 'or \(s\.toolset_key = ''pipeline'' and s\.key like ''admission\.%''\)\);', 'g')) <> 1 then raise exception 'CF-247 s1491: the admission clause is not there once'; end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

do $p$
declare v jsonb := security.consumer_api_check_v1(); w jsonb := public.svc_worker_settings_v1();
begin
  if jsonb_typeof(w->'entry.nonrequirement_patterns') <> 'array' or jsonb_array_length(w->'entry.nonrequirement_patterns') = 0 then raise exception 'post-check: the worker does not read entry.nonrequirement_patterns'; end if;
  if not (w ? 'enrich.course_entry_quote_chars') then raise exception 'post-check: an existing worker setting is missing'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
end $p$;
