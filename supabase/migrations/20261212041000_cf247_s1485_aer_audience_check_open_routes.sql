-- CF-247 s1485 (2 Dec 2026, S2-Build, AER Priority 2 reader and completeness fixes; StudySearch AER Gridlock Assessment v3, 2 Dec 2026 15:45 AEDT, priority 2,
-- audience scoping): security.course_entry_read_check_v1 flagged a kept row as "domestic row stored for everyone" whenever its quote named ATAR, VCE, VTAC,
-- selection rank or domestic, even when the same sentence names an international route ("International ATAR 90.0", published by UQ and Monash) or accepts an
-- equivalent qualification (s1280: a route open to every applicant). Live at 2 Dec 2026 16:30 AEDT, 69 of the 187 flagged rows on 103 refused corrected reads were
-- such rows: the check, not the reader, refused them. The check now leaves out a quote that also matches a word of the new setting entry.open_audience_words
-- (international, overseas, non-Australian, IELTS, TOEFL, PTE, student visa, "or equivalent"). Every other part of the check, its settings and its callers
-- (course_entry_correction_check_v1, course_entry_gate_v1, aer_machine_history_v1) are unchanged. The reader side of the same fix is in the worker (course-entry.ts
-- entryDomesticRouteNamed: an "all" row naming a domestic route word and no open-route word is domestic; a kept cut-off statistic is dropped as
-- domestic_route_statistic; aer-det-reader.ts leaves out cut-off statistics and adjustment factors). Admitted rows are never read by this check.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'CF-247 s1485: consumer API is not 75/48 with no drift: %', v; end if;
  if md5(pg_get_functiondef('security.course_entry_read_check_v1(jsonb,jsonb)'::regprocedure)) <> 'd80a7fee8ce853354a3ccb228d927f8d' then raise exception 'CF-247 s1485: course_entry_read_check_v1 is not the live definition this change was written against'; end if;
end $pre$;

create temp table s1485_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
         (select count(*) from catalogue.course_entry_requirements where status = 'active') active_rows;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'entry.open_audience_words', 'AER: words that make a route open to every applicant',
   'A kept entry row whose quote names a domestic route word (entry.domestic_audience_words) is not counted as a domestic row stored for everyone when its quote also matches one of these patterns (an international route, or an equivalent qualification accepted).',
   'list', '["\\minternational\\M(?!\\s+baccalaureate)", "\\moverseas\\M", "\\mnon[- ]australian\\M", "\\mIELTS\\M", "\\mTOEFL\\M", "\\mPTE\\M", "student visa", "\\mor (an |any )?equivalent\\M"]'::jsonb,
   null, null, 'patterns', 937, 'Entry requirements', 'security.course_entry_read_check_v1 (audience)', 'CF-247 s1485 AER Priority 2 audience scoping (gridlock assessment v3)')
on conflict do nothing;

create or replace function security.course_entry_read_check_v1(p_rows jsonb, p_dropped jsonb)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  with s as (select coalesce(security.toolset_setting('pipeline', 'entry.gate_hold_reasons'), '[]'::jsonb) hold,
                    coalesce(security.toolset_setting('pipeline', 'entry.nonrequirement_patterns'), '[]'::jsonb) pat,
                    coalesce(security.toolset_setting('pipeline', 'entry.domestic_audience_words'), '[]'::jsonb) dom,
                    coalesce(security.toolset_setting('pipeline', 'entry.open_audience_words'), '[]'::jsonb) opn,  -- s1485
                    security.pipeline_num_v1('entry.gate_cover_chars', 40)::int n, security.pipeline_num_v1('entry.gate_cover_min_chars', 12)::int m),
  r as (select x, lower(regexp_replace(coalesce(x->>'quote', ''), '[^[:alnum:]]', '', 'g')) fq from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) x),
  d as (select y, lower(regexp_replace(coalesce(y->>'quote', ''), '[^[:alnum:]]', '', 'g')) fq
          from jsonb_array_elements(coalesce(p_dropped, '[]'::jsonb)) y, s where s.hold ? coalesce(y->>'reason', '')),
  dc as (select d.y, exists (select 1 from r, s where length(d.fq) >= s.m and strpos(r.fq, left(d.fq, s.n)) > 0) cov from d)
  select jsonb_build_object(
    'drops_uncovered', (select coalesce(jsonb_agg(jsonb_build_object('reason', y->>'reason', 'kind', y->>'kind', 'quote', left(y->>'quote', 160))), '[]'::jsonb) from dc where not cov),
    'drops_covered', (select count(*) from dc where cov),
    'not_requirement', (select coalesce(jsonb_agg(jsonb_build_object('id', r.x->>'id', 'quote', left(r.x->>'quote', 160))), '[]'::jsonb) from r, s
                         where exists (select 1 from jsonb_array_elements_text(s.pat) p where btrim(p) <> '' and coalesce(r.x->>'quote', '') ~* p)),
    'audience', (select coalesce(jsonb_agg(jsonb_build_object('id', r.x->>'id', 'audience', r.x->>'audience', 'quote', left(r.x->>'quote', 160))), '[]'::jsonb) from r, s
                  where coalesce(r.x->>'audience', 'all') <> 'domestic'
                    and exists (select 1 from jsonb_array_elements_text(s.dom) w where btrim(w) <> '' and coalesce(r.x->>'quote', '') ~* w)
                    and not exists (select 1 from jsonb_array_elements_text(s.opn) w where btrim(w) <> '' and coalesce(r.x->>'quote', '') ~* w)))  -- s1485: an open route is not a domestic row
$function$;

do $p$
declare v jsonb := security.consumer_api_check_v1(); b record; c jsonb;
begin
  select * into b from s1485_before;
  c := security.course_entry_read_check_v1(jsonb_build_array(
         jsonb_build_object('id', 'a', 'audience', 'international', 'quote', 'International ATAR 90.0'),
         jsonb_build_object('id', 'b', 'audience', 'all', 'quote', 'Australian Year 12 or equivalent with an ATAR of 70'),
         jsonb_build_object('id', 'c', 'audience', 'all', 'quote', 'Selection rank 77.00'),
         jsonb_build_object('id', 'd', 'audience', 'all', 'quote', 'International Baccalaureate Diploma with a minimum ATAR equivalent of 80'),
         jsonb_build_object('id', 'e', 'audience', 'domestic', 'quote', 'Minimum ATAR 75')), '[]'::jsonb);
  if (select array_agg(e->>'id' order by e->>'id') from jsonb_array_elements(c->'audience') e) is distinct from array['c', 'd'] then
    raise exception 'post-check: audience flags are %, expected c and d', c->'audience';
  end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron
     or (select count(*) from catalogue.course_entry_requirements where status = 'active') <> b.active_rows then raise exception 'post-check: locks, cron or admitted rows changed'; end if;
end $p$;
