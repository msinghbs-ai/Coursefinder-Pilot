-- CF-247 s2269 fixture: security.aer_matrix_machine_exclusions_v1 as live on 30 Dec 2026 (md5 6e0774b3). A scratch database only.
CREATE OR REPLACE FUNCTION security.aer_matrix_machine_exclusions_v1(p_run uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- the proposed rows of one read that fail a row rule of the machine check, each with its rule (the same rules, in the same order); S671 (18 Nov 2026): the level printed
  -- over the table, "Year N equivalent" labels and completion-only rows
  with cfg as materialized (select security.pipeline_num_v1('aer.matrix_machine_min_confidence', 0.9) conf, security.pipeline_num_v1('aer.machine_min_quote_chars', 8)::int qmin,
                                   security.pipeline_num_v1('aer.course_link_on', 1) >= 1 link_on,
                                   security.pipeline_num_v1('aer.matrix_level_inherit_on', 0) >= 1 inh_on,
                                   security.pipeline_num_v1('aer.matrix_completion_only_on', 0) >= 1 cmp_on,
                                   security.pipeline_num_v1('aer.matrix_completion_clauses_on', 0) >= 1 cl_on,
                                   security.pipeline_num_v1('aer.matrix_course_link_rules_on', 0) >= 1 clk_on,
                                   coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'aer.matrix_course_link_awards'
                                              and jsonb_typeof(s.value) = 'array'), '[]'::jsonb) awards,
                                   coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'aer.matrix_level_inherit_codes'
                                              and jsonb_typeof(s.value) = 'array'), '[]'::jsonb) inh_codes),
  run as materialized (select r.id, r.source_id, coalesce(r.result->'completeness'->>'heading', '') heading,
                              regexp_replace(regexp_replace(rtrim(regexp_replace(coalesce(f.url, ''), '[?#].*$', ''), '/'), '^.*/', ''), '\.[A-Za-z0-9]{2,5}$', '') slug
                         from pipeline.entry_matrix_runs r left join pipeline.entry_matrix_sources f on f.id = r.source_id where r.id = p_run),
  words as materialized (select distinct l.id, l.code from run, regexp_split_to_table(lower(run.heading || ' ' || run.slug), '[^a-z]+') w
                           join ref.study_levels l on l.id = security.entry_level_map_v1(w) where w <> ''),
  m0 as materialized (select m.*, m.level_label is not null and m.level_label ~* '^\s*(australian\s+)?year\s*1[0-2]\s+equivalent\s*$' eqv
                        from catalogue.provider_entry_matrix m join run on m.run_id = run.id where m.status = 'proposed'),
  q0 as materialized (select q.*, q.level_label is not null and q.level_label ~* '^\s*(australian\s+)?year\s*1[0-2]\s+equivalent\s*$' eqv
                        from catalogue.provider_qualification_requirements q join run on q.run_id = run.id where q.status = 'proposed'),
  lvl as materialized (select case when cfg.inh_on and (select count(*) from words) = 1 and cfg.inh_codes ? (select min(w.code) from words w)
                                    and not exists (select 1 from m0 where m0.level_label is not null and not m0.eqv)
                                    and not exists (select 1 from q0 where q0.level_label is not null and not q0.eqv)
                               then (select (array_agg(w.id))[1] from words w) end id,
                              (select min(w.code) from words w) code, (select run.heading from run) heading, (select run.slug from run) slug
                         from cfg),
  -- S741 (19 Nov 2026, aer.matrix_course_link_rules_on): a course row the insert-time linker left unlinked links to exactly one active course of the provider when
  --   (a) its label, less a leading national training package code ("CPC30220 – "), is that course's exact title, or
  --   (b) the level printed for it names one award of aer.matrix_course_link_awards and "<award> of|in <label>" is that course's exact title, the label naming no stream ([...] or (...));
  -- never where a person recorded "no catalogue course" for the label, and never where a twin of the course is active ("<title> (...)", "<title> - ...", "<title> [...]"), so
  -- variant twins stay apart (Decision 276). The title key is the insert-time linker's own (security.entry_course_title_key_v1).
  lk0 as materialized (select m0.id, c.id course_id, b.basis
                         from m0 cross join cfg
                         cross join lateral (select 'title' basis, security.entry_course_title_key_v1(regexp_replace(m0.course_label, '^\s*[A-Za-z]{3}[0-9]{5}\s*[–-]\s*', '')) k
                                             union all
                                             select 'award_field', security.entry_course_title_key_v1(a.aw || ' ' || p.pre || ' ' || m0.course_label)
                                               from jsonb_array_elements_text(cfg.awards) a(aw) cross join (values ('of'), ('in')) p(pre)
                                              where m0.level_label ~* ('^\s*' || a.aw || '(\s+(program(me)?s?|courses?))?\s*$') and m0.course_label !~ '[\[\]()]') b
                         join catalogue.courses c on c.provider_id = m0.provider_id and c.lifecycle_status = 'active'
                                                 and (security.entry_course_title_key_v1(c.canonical_title) = b.k or security.entry_course_title_key_v1(c.display_title) = b.k)
                        where cfg.clk_on and cfg.link_on and m0.course_id is null and nullif(btrim(m0.course_label), '') is not null and b.k is not null
                          and not exists (select 1 from catalogue.entry_course_links x where x.provider_id = m0.provider_id
                                             and x.label_key = security.entry_course_title_key_v1(m0.course_label) and x.state = 'rejected')
                          and not exists (select 1 from catalogue.courses t where t.provider_id = m0.provider_id and t.lifecycle_status = 'active' and t.id <> c.id
                                             and (lower(t.canonical_title) like lower(c.canonical_title) || ' (%' or lower(t.canonical_title) like lower(c.canonical_title) || ' - %'
                                                  or lower(t.canonical_title) like lower(c.canonical_title) || ' [%'))),
  lnk as materialized (select id, min(course_id::text)::uuid course_id, min(basis) basis from lk0 group by id having count(distinct course_id) = 1),
  -- a completion requirement with no score: completion words, no percentage, no number but a schooling year/grade/form/level or a duration, no score words
  m as materialized (select m0.*, (m0.study_level_id is null and (m0.level_label is null or m0.eqv) and lvl.id is not null) inh,
                            -- S741 (19 Nov 2026, aer.matrix_completion_clauses_on): the academic part is read without the English-language clause the reader carried into the quote; an age,
                            -- a CRICOS code or a training package code is not a score; the English clause itself may hold no percentage or academic score word
                            coalesce(cfg.cmp_on and m0.min_value is null and (nullif(btrim(coalesce(m0.min_grade, '')), '') is null or m0.min_grade ~* '^\s*(successful(ly)?\s+)?complet')
                             and (case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end) ~* '\m(successful(ly)?\s+)?complet(e|ed|ion)\M' and (case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end) !~ '%'
                             and regexp_replace(lower((case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end)), case when cfg.cl_on then '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+[\s-]*(years?|semesters?|months?|terms?|sessions?|weeks?)|\m(19|20)\d\d\M|cricos(\s+course)?\s+code\s*:?\s*\d{5,6}[a-z]?|\m[a-z]{3}\d{5}\M' else '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+\s*(years?|semesters?|months?|terms?|sessions?)|\m(19|20)\d\d\M' end, ' ', 'g') !~ '\d'
                             and (case when cfg.cl_on then regexp_replace(m0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else m0.quote end) !~* '\m(gpa|cgpa|average|aggregate|marks?|scores?|points?|pass(es)?|credits?|distinctions?|division|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|\m[a-e]\s+grade|''[a-e]'''
                             and (not cfg.cl_on or ((case when cfg.cl_on then coalesce(substring(m0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~ '%' and (case when cfg.cl_on then coalesce(substring(m0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~* '\m(gpa|cgpa|average|aggregate|marks?|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|''[a-e]''')), false) cmp,
                            -- S741: a linked row's identity is the one the identity trigger will give it with its course (same keys as security.entry_matrix_identity_tg)
                            case when lnk.course_id is not null
                                 then security.entry_matrix_row_hash_v1(m0.provider_id, lnk.course_id, m0.country_code,
                                        coalesce(m0.study_level_id, case when (m0.level_label is null or m0.eqv) then lvl.id end), m0.benchmark_band, m0.qualification_name,
                                        (case when jsonb_typeof(m0.conditions) = 'array' then m0.conditions else '[]'::jsonb end)
                                        || case when nullif(btrim(m0.level_label), '') is not null then jsonb_build_array(jsonb_build_object('key', 'level: ' || btrim(m0.level_label))) else '[]'::jsonb end
                                        || case when nullif(btrim(m0.course_label), '') is not null then jsonb_build_array(jsonb_build_object('key', 'course: ' || btrim(m0.course_label))) else '[]'::jsonb end)
                                 when m0.study_level_id is null and (m0.level_label is null or m0.eqv) and lvl.id is not null
                                 then security.entry_matrix_row_hash_v1(m0.provider_id, m0.course_id, m0.country_code, lvl.id, m0.benchmark_band, m0.qualification_name, m0.conditions)
                                 else m0.row_hash end h2,
                            lnk.course_id link, lnk.basis link_basis
                       from m0 cross join lvl cross join cfg left join lnk on lnk.id = m0.id),
  q as materialized (select q0.*, (q0.study_level_id is null and (q0.level_label is null or q0.eqv) and lvl.id is not null) inh,
                            -- S741 (19 Nov 2026, aer.matrix_completion_clauses_on): the academic part is read without the English-language clause the reader carried into the quote; an age,
                            -- a CRICOS code or a training package code is not a score; the English clause itself may hold no percentage or academic score word
                            coalesce(cfg.cmp_on and q0.min_value is null and (nullif(btrim(coalesce(q0.min_grade, '')), '') is null or q0.min_grade ~* '^\s*(successful(ly)?\s+)?complet')
                             and (case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end) ~* '\m(successful(ly)?\s+)?complet(e|ed|ion)\M' and (case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end) !~ '%'
                             and regexp_replace(lower((case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end)), case when cfg.cl_on then '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+[\s-]*(years?|semesters?|months?|terms?|sessions?|weeks?)|\m(19|20)\d\d\M|cricos(\s+course)?\s+code\s*:?\s*\d{5,6}[a-z]?|\m[a-z]{3}\d{5}\M' else '(year|yr|grade|form|level|class|standard|std)\s*\d+|\d+\s*(years?|semesters?|months?|terms?|sessions?)|\m(19|20)\d\d\M' end, ' ', 'g') !~ '\d'
                             and (case when cfg.cl_on then regexp_replace(q0.quote, '(?i)\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*$', '') else q0.quote end) !~* '\m(gpa|cgpa|average|aggregate|marks?|scores?|points?|pass(es)?|credits?|distinctions?|division|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|\m[a-e]\s+grade|''[a-e]'''
                             and (not cfg.cl_on or ((case when cfg.cl_on then coalesce(substring(q0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~ '%' and (case when cfg.cl_on then coalesce(substring(q0.quote from '(?i)(\m(english\s+(language\s+)?(requirements?|proficiency)|ielts|toefl|pte|duolingo)\M.*)$'), '') else '' end) !~* '\m(gpa|cgpa|average|aggregate|marks?|atar|percent(age)?)\M|\mgrade\s+[a-e]\M|''[a-e]''')), false) cmp
                       from q0, lvl, cfg),
  why as (
    select m.id, case when coalesce(m.confidence, 0) < cfg.conf then 'low_confidence' when length(btrim(coalesce(m.quote, ''))) < cfg.qmin then 'short_quote'
                      when m.study_level_id is null and not m.inh and m.eqv then 'level_equivalence_only'
                      when m.study_level_id is null and not m.inh then 'level_unmapped'
                      when not m.cmp and not ((m.min_value is not null and coalesce(m.grade_scale, 'none') <> 'none') or nullif(btrim(coalesce(m.min_grade, '')), '') is not null) then 'no_minimum'
                      when not m.cmp and not security.aer_quote_has_value_v1(m.quote, m.min_grade, m.min_value) then 'minimum_not_in_quote'
                      -- s2185 T08: a number above the highest value its scale can have (setting entry.scale_max) is left to a person
                      when exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.scale_max'), '[]'::jsonb)) x
                                    where split_part(x, '=', 1) = m.grade_scale
                                      and m.min_value > case when split_part(x, '=', 2) ~ '^[0-9]+(\.[0-9]+)?$' then split_part(x, '=', 2)::numeric end) then 'scale_out_of_range'
                      when cfg.link_on and m.course_label is not null and m.course_id is null and m.link is null then 'course_unlinked'
                      when exists (select 1 from m m2 where m2.h2 = m.h2 and m2.id <> m.id) then 'duplicate_identity'
                      when exists (select 1 from catalogue.provider_entry_matrix a, run where a.row_hash = m.h2 and a.status = 'active' and a.id <> m.id
                                      and a.source_id is distinct from run.source_id) then 'conflicting_active' end w
      from m, cfg
    union all
    select q.id, case when q.applicability = 'unresolved' then 'applicability_unresolved' when coalesce(q.confidence, 0) < cfg.conf then 'low_confidence'
                      when length(btrim(coalesce(q.quote, ''))) < cfg.qmin then 'short_quote'
                      when q.study_level_id is null and not q.inh and q.eqv then 'level_equivalence_only'
                      when q.study_level_id is null and not q.inh then 'level_unmapped'
                      when not q.cmp and not ((q.min_value is not null and coalesce(q.grade_scale, 'none') <> 'none') or nullif(btrim(coalesce(q.min_grade, '')), '') is not null) then 'no_minimum'
                      when not q.cmp and not security.aer_quote_has_value_v1(q.quote, q.min_grade, q.min_value) then 'minimum_not_in_quote'
                      -- s2185 T08: a number above the highest value its scale can have (setting entry.scale_max) is left to a person
                      when exists (select 1 from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.scale_max'), '[]'::jsonb)) x
                                    where split_part(x, '=', 1) = q.grade_scale
                                      and q.min_value > case when split_part(x, '=', 2) ~ '^[0-9]+(\.[0-9]+)?$' then split_part(x, '=', 2)::numeric end) then 'scale_out_of_range'
                      when cfg.link_on and q.course_label is not null and q.course_id is null then 'course_unlinked'
                      when exists (select 1 from q q2 where q2.qualification_code = q.qualification_code and q2.level_label is not distinct from q.level_label
                                      and q2.course_label is not distinct from q.course_label and q2.id <> q.id) then 'duplicate_identity'
                      when exists (select 1 from catalogue.provider_qualification_requirements a, run where a.provider_id = q.provider_id and a.qualification_code = q.qualification_code
                                      and a.level_label is not distinct from q.level_label and a.course_label is not distinct from q.course_label and a.status = 'active'
                                      and a.source_id is distinct from run.source_id) then 'conflicting_active' end
      from q, cfg)
  select jsonb_build_object('ids', coalesce(jsonb_agg(why.id order by why.id) filter (where why.w is not null), '[]'::jsonb),
                            'by_rule', coalesce((select jsonb_object_agg(z.w, z.n) from (select w, count(*) n from why where w is not null group by w) z), '{}'::jsonb),
                            'level_inherit_ids', coalesce((select jsonb_agg(x.id order by x.id) from (select id from m where inh union all select id from q where inh) x
                                                          where not exists (select 1 from why where why.id = x.id and why.w is not null)), '[]'::jsonb),
                            'completion_only_ids', coalesce((select jsonb_agg(x.id order by x.id) from (select id from m where cmp union all select id from q where cmp) x
                                                            where not exists (select 1 from why where why.id = x.id and why.w is not null)), '[]'::jsonb),
                            'course_links', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'course_id', m.link, 'basis', m.link_basis, 'rule', 'S741') order by m.id) from m
                                                       where m.link is not null and not exists (select 1 from why where why.id = m.id and why.w is not null)), '[]'::jsonb),
                            'inherit', (select case when lvl.id is not null then jsonb_build_object('study_level_id', lvl.id, 'code', lvl.code, 'rule', 'S671 level printed over the table',
                                                       'heading', nullif(lvl.heading, ''), 'file_title', nullif(lvl.slug, '')) end from lvl))
    from why
$function$;
