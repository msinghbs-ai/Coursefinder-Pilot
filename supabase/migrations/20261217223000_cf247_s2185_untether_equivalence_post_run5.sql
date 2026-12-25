-- CF-247 s2185 Untether-Equivalence (UNTETHER-01 §6, approved by name 19 Dec 2026 20:15): the post-run-5 change set in one migration, so the D74
-- build key moves once (COORD-S1 releases 196 §1, 197 §1, 200 §3 to §5, 201 §2, §3 and §5). Defects in the generic writers and checks found by the
-- v7.4.3 acceptance cases T08, T14, T17, T18, T19 and T20 (S1-Build-Tests, Pilot #2563, #2557, #2558, #2560, #2561, #2562; their proposals in
-- tests/fixtures/proposed-sql/ on those branches). Generic engine rules only: no country, university, address, course code, amount or date.
--   T08 (release 200 §3): security.aer_matrix_machine_exclusions_v1 leaves out a row whose minimum is above the highest value its grade scale can have
--       (scale_out_of_range), so a person decides it. The highest values are the G2 setting entry.scale_max (a list of <grade_scale>=<number>),
--       registered here EMPTY: nothing changes on apply; COORD-S1 sets the values on Settings with a reason.
--   T14 (releases 196 §1, 201 §2): Admit now (security.reader_job_admit_intakes_v1) finds a printed campus as D74 does (exact name, the university's
--       campus_aliases reader rule, or the same words after the campus prefix), holds a named campus it cannot place (campus_unproved) instead of
--       writing the date for the whole course, and holds a start withdrawn from the very copy it reads (withdrawn_from_this_copy). The one fee writer
--       (security.native_fee_admit_v1) holds a fee withdrawn through security.value_withdraw_v1 when the next reading is of the same copy, same
--       amount and basis; the withdrawal is recognised by the route's receipt row (pipeline.admin_control_events, area fees, action value_withdraw,
--       the row and the copy it had), not by any note text. Another amount, basis or copy is judged as before.
--   T17 (release 197 §1): the queue rebuild (security.search_refresh_requested_v1) acknowledges exactly the revisions pending before it rebuilt; a
--       revision requested meanwhile waits for its own run; an older revision closes without moving the head. Its first run closes the revisions
--       left pending so far (550 on 25 Dec; a revision whose course has no search document after the rebuild, 26 then, has nothing
--       to acknowledge and stays pending: without this the first queue run would fail on the manifest's not-null body, so it differs from the proposal).
--   T18 part 1 (release 200 §4): the fee read-back (security.fee_readback_v2) also needs each consumer's headline to be a live fee of the course in
--       amount, year, currency and basis, and not older than the fee checked (a fee always found itself in tuition_history).
--   T18 part 2 (release 200 §4): D74 (security.d74_fee_proofs_v2) calls the same amount already filled only with the same basis and currency;
--       otherwise the registered FEE_BASIS_CONFLICT holds the reading. C44: a course shorter than a year keeps its whole-course fee, so the page's
--       annual amount of the same number is the same fee, not a Layer 4 item.
--   T19 (release 200 §5): security.gap_decide_v1 closes a pair whose last read is already done on the intended build with the absence class
--       not_published_for_year instead of no class.
--   T20 (release 201 §3): the country comes from its active row of pipeline.coverage_admission_countries. Currency: the one fee writer (D74 and
--       Admit now) and security.d74_fee_batch_v1 take its currency_code (a currency a caller gives is used as before); no active row:
--       COUNTRY_NOT_CONFIGURED, nothing written. Register: security.d74_course_pages_v1 matches a printed code to the registers whose
--       <scheme>_code is among the row's identities (no register named in code) and no longer names a country; which providers D74 reads stays the
--       setting d74.countries. D74 fees and starts of a provider whose country has no active row are judged COUNTRY_NOT_CONFIGURED (registered here).
--       No 'AUD' or 'AU' literal is left in the changed functions.
--   Nothing already live changes: no catalogue row is written, withdrawn or moved by this migration.
--   New: security.intake_named_campus_v1, security.fee_headline_current_v1, security.course_under_a_year_v1, security.provider_country_currency_v1,
--   security.provider_country_registers_v1; setting entry.scale_max (empty); reason COUNTRY_NOT_CONFIGURED in pipeline.admission_reason_catalogue.
--   Live definitions replaced (read 25 Dec 2026 14:3x AEDT, live head 20261217222000; the migration stops if any differs):
--       security.aer_matrix_machine_exclusions_v1(uuid)                            definition md5 969e88394398c025d30c2e66fec3dfbe
--       security.reader_job_admit_intakes_v1(uuid, jsonb)                          definition md5 dc8add9ae5d8ac7baaad49bd8d4a61f4
--       security.native_fee_admit_v1(jsonb, jsonb, text)                           definition md5 2692f4f46de428cec5ca517d03ba1472
--       security.search_refresh_requested_v1()                                     definition md5 6f3e46a79363d48ec13b9567de151429
--       security.fee_readback_v2(uuid)                                             definition md5 efa700d3b797ac93ccf5911195a85353
--       security.d74_fee_proofs_v2(uuid, uuid, integer)                            definition md5 b2366c7fefa73908ece6073b7e141f11
--       security.d74_intake_proofs_v1(uuid, uuid, integer)                         definition md5 4edce7d54b3d64784556896f1bf539f4
--       security.d74_course_pages_v1(uuid, uuid)                                   definition md5 2d815cba8c74c9a48b3a7979830688e2
--       security.d74_fee_batch_v1(uuid, uuid, integer, integer)                    definition md5 782545143d97df80378233a89036d084
--       security.gap_decide_v1(uuid, text, integer, jsonb)                         definition md5 b45905bd83540385674801a1796f1006
--   No table, job or schedule. G3 untouched (api.website_v2_fee_basis is called, not changed). Nothing dropped or deleted. No temporary objects.
-- Replaces: the 10 functions listed above, in place
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2185-untether-equivalence-post-run5-contract.spec.mjs; the acceptance cases T08, T14, T17, T18, T19, T20 (Pilot #2563,
--   #2557, #2558, #2560, #2561, #2562); rolled-back database test supabase/tests/s2185_untether_equivalence_post_run5.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.aer_matrix_machine_exclusions_v1(uuid)'::regprocedure)) <> '969e88394398c025d30c2e66fec3dfbe' then
    raise exception 's2185 pre-flight: security.aer_matrix_machine_exclusions_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> 'dc8add9ae5d8ac7baaad49bd8d4a61f4' then
    raise exception 's2185 pre-flight: security.reader_job_admit_intakes_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure)) <> '2692f4f46de428cec5ca517d03ba1472' then
    raise exception 's2185 pre-flight: security.native_fee_admit_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.search_refresh_requested_v1()'::regprocedure)) <> '6f3e46a79363d48ec13b9567de151429' then
    raise exception 's2185 pre-flight: security.search_refresh_requested_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.fee_readback_v2(uuid)'::regprocedure)) <> 'efa700d3b797ac93ccf5911195a85353' then
    raise exception 's2185 pre-flight: security.fee_readback_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure)) <> 'b2366c7fefa73908ece6073b7e141f11' then
    raise exception 's2185 pre-flight: security.d74_fee_proofs_v2 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> '4edce7d54b3d64784556896f1bf539f4' then
    raise exception 's2185 pre-flight: security.d74_intake_proofs_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure)) <> '2d815cba8c74c9a48b3a7979830688e2' then
    raise exception 's2185 pre-flight: security.d74_course_pages_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) <> '782545143d97df80378233a89036d084' then
    raise exception 's2185 pre-flight: security.d74_fee_batch_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure)) <> 'b45905bd83540385674801a1796f1006' then
    raise exception 's2185 pre-flight: security.gap_decide_v1 differs from the definition read'; end if;
end $pre$;

-- ---- G2 setting (T08), registered empty ----------------------------------------------------------------------------------------------------
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'entry.scale_max', 'Highest possible value of each grade scale',
        'One entry per grade scale, written <grade_scale>=<number>. A country-table row whose minimum is above its scale''s highest value is left to a person (scale_out_of_range). Empty: no row is left out for this reason.',
        'list', '[]'::jsonb, null, null, 'scale=value', 941, 'CF-247 s2185 T08 (COORD-S1 release 200 §3): registered empty; COORD-S1 sets the values', 'Entry requirements',
        'security.aer_matrix_machine_exclusions_v1')
on conflict (toolset_key, key) do nothing;

-- ---- registered reason (T20) ----------------------------------------------------------------------------------------------------------------
insert into pipeline.admission_reason_catalogue (reason, stage, class, owner, explanation, retry_condition) values
  ('COUNTRY_NOT_CONFIGURED', 'eligible', 'policy_hold', 'Platform Admin', 'The university''s country has no active row in the country admission configuration (currency, identity order); nothing is written for it.', 'an active country admission row for the country')
on conflict (reason) do nothing;

-- ---- new helpers ----------------------------------------------------------------------------------------------------------------------------
-- T14: the campus a page names, found as D74 finds it (exact name, the university's campus_aliases rule, or the same words after the campus prefix);
-- null unless exactly one active campus matches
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

-- T18 (1): a consumer's headline fee is a live fee of the course in amount, year, currency and basis, and not older than the year checked
create function security.fee_headline_current_v1(p_course uuid, p_year integer, p_headline jsonb) returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_typeof(p_headline) = 'object' and (p_headline->>'year')::int >= p_year and exists (
    select from catalogue.course_fees r where r.course_id = p_course and r.status = 'active' and r.fee_type = 'provider_current_tuition' and r.fee_year = (p_headline->>'year')::int
       and r.amount = (p_headline->>'amount')::numeric and trim(r.currency_code) = p_headline->>'currency' and api.website_v2_fee_basis(r.basis) = p_headline->>'basis'), false)
$$;

-- T18 (2), C44: a course shorter than a year (its own duration)
create function security.course_under_a_year_v1(p_course uuid) returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select case lower(c.duration_unit) when 'years' then c.duration_value when 'semesters' then c.duration_value / 2 when 'months' then c.duration_value / 12
    when 'weeks' then c.duration_value / 52 end < 1 from catalogue.courses c where c.id = p_course), false)
$$;

-- T20: the currency of the university's country, from its active row of pipeline.coverage_admission_countries; null when there is none
create function security.provider_country_currency_v1(p_provider uuid) returns text language sql stable security definer set search_path to '' as $$
  select nullif(btrim(a.currency_code), '') from catalogue.providers p join pipeline.coverage_admission_countries a on a.country_id = p.country_id and a.active where p.id = p_provider
$$;

-- T20: the registers a printed code is matched against: each identity <scheme>_code of the country's active row (adapter_code is not a register)
create function security.provider_country_registers_v1(p_provider uuid) returns text[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(distinct regexp_replace(b, '_code$', '')), '{}') from catalogue.providers p join pipeline.coverage_admission_countries a on a.country_id = p.country_id and a.active
    cross join jsonb_each(a.identities) e cross join jsonb_array_elements_text(e.value) b where p.id = p_provider and b like '%\_code' and b <> 'adapter_code'
$$;

revoke all on function security.intake_named_campus_v1(uuid, text), security.fee_headline_current_v1(uuid, integer, jsonb), security.course_under_a_year_v1(uuid),
  security.provider_country_currency_v1(uuid), security.provider_country_registers_v1(uuid) from public, anon, authenticated;

-- security.aer_matrix_machine_exclusions_v1(uuid)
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
$function$
;

-- security.reader_job_admit_intakes_v1(uuid, jsonb)
CREATE OR REPLACE FUNCTION security.reader_job_admit_intakes_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each dated intake read on the course's own page (bound, its own CRICOS code) of a university whose
-- intakes module is active is admitted once; a date already live is unchanged; Rule B: a month-only reading takes its calendar date only when
-- that date falls in the month the page states (a day is never inferred from a month alone)
declare j pipeline.reader_jobs%rowtype; r record; v_id uuid; v_campus uuid; v_res jsonb; v_out jsonb := '[]'::jsonb; v_n jsonb := '{}'::jsonb; k text; v_courses uuid[] := '{}'; v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127
        v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int; v_pub jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in
    select g.course_id, c.provider_id, c.course_code, res.evidence_id, x.v, case when pg_input_is_valid(x.v->>'date', 'date') then (x.v->>'date')::date end d,
           case when pg_input_is_valid(x.v->>'year', 'integer') then (x.v->>'year')::int end y,
           -- CF-247 s2183 T10: a start whose date or year is no date or number is held (malformed_reading), never corrected; the others go on
           (x.v->>'date' is not null and not pg_input_is_valid(x.v->>'date', 'date')) or (x.v->>'year' is not null and not pg_input_is_valid(x.v->>'year', 'integer')) malformed,
           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126
           x.v->'calendar_scope' cscope,  -- CF-247 s2127
           security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active  -- CF-247 s2182 T09: read with the start dates version that is active
      from pipeline.reader_job_item_results res
      -- CF-247 s2161 (release 142): the course's bound page, or the bound page whose switched-on intakes view this signed copy is
      join lateral (select g0.course_id, g0.url from pipeline.coverage_course_pages g0 where g0.evidence_id = res.evidence_id and g0.status = 'bound'
                    union all
                    select g1.course_id, g1.url
                      from (select security.intake_view_bound_course_v1(res.job_id, res.evidence_id, res.output) cid) vw
                      join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound') g on true
      join catalogue.courses c on c.id = g.course_id
      cross join lateral jsonb_array_elements(case when jsonb_typeof(res.output->'intakes') = 'array' then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)
     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and security.intake_read_names_course_v1(g.course_id, c.course_code, res.output, g.url)  -- CF-247 s2156 (release 137)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date')  -- CF-247 s1966 part 2
  loop
    v_res := null; v_id := null; v_campus := null;
    -- CF-247 s2123 (release 111 §1(b)): the one calendar month the entry's own period names, if it names exactly one
    v_mon := (select min(m) from generate_series(1, 12) m
               where lower(coalesce(r.period, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1);
    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    if not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif r.malformed then v_res := jsonb_build_object('outcome', 'held', 'reason', 'malformed_reading');
    -- s2185 T14: a named campus that cannot be placed is held, never written for the whole course; a date withdrawn from this very copy is held
    elsif r.campus is not null and security.intake_named_campus_v1(r.provider_id, r.campus) is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'campus_unproved');
    elsif r.d is not null and exists (select 1 from catalogue.course_intakes w where w.course_id = r.course_id and w.status = 'withdrawn' and w.start_date = r.d and w.evidence_id = r.evidence_id) then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'withdrawn_from_this_copy');  -- CF-247 s2183 T10
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);
    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then
      -- CF-247 s2123 (release 111 §1(b), 113 §2): a month-only entry is a month-only row, the month and year as printed, no day (Rule B: a day is
      -- never inferred from a month); an active row of the same year and month (dated in it, or undated and labelled with it) is unchanged
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.intake_year = r.y
         and (extract(month from x.start_date) = v_mon
              or (x.start_date is null and lower(coalesce(x.intake_label, '')) ~ ('\m' || lower(to_char(make_date(2000, v_mon, 1), 'FMMonth')) || '\M')))
         and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(make_date(r.y, v_mon, 1), 'FMMonth YYYY')), null, v_campus, 'active', security.coverage_sweep_source(r.provider_id),
                  r.evidence_id, 0.9, lower(r.course_code) || ':page:month:' || r.y::text || '-' || lpad(v_mon::text, 2, '0') || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    elsif r.d is null or r.y is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'no_date');
    elsif r.kind = 'month' and lower(coalesce(r.quote, '')) !~ ('\m' || lower(to_char(r.d, 'FMMonth')) || '\M|\m' || lower(to_char(r.d, 'Mon')) || '\M') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'rule_b_month_differs');
    else
      if r.campus is not null then
        v_campus := security.intake_named_campus_v1(r.provider_id, r.campus);  -- s2185 T14: the campus is found as D74 finds it
      end if;
      select x.id into v_id from catalogue.course_intakes x
       where x.course_id = r.course_id and x.status = 'active' and x.start_date = r.d and (v_campus is null or x.campus_id is null or x.campus_id = v_campus) limit 1;
      if v_id is not null then v_res := jsonb_build_object('outcome', 'unchanged', 'intake_id', v_id);
      else
        begin
          insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
          values (r.course_id, r.y, coalesce(r.period, to_char(r.d, 'FMMonth')), r.d, v_campus, 'active', security.coverage_sweep_source(r.provider_id), r.evidence_id, 0.9,
                  lower(r.course_code) || ':page:' || r.d::text || ':' || coalesce(v_campus::text, 'all'))
          on conflict (course_id, source_id, source_intake_key) where source_id is not null and source_intake_key is not null do nothing
          returning id into v_id;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_fence_or_existing');
          else v_res := jsonb_build_object('outcome', 'admitted', 'intake_id', v_id,
    'first_cycle_after',jsonb_build_object('course_id',r.course_id,'intake_year',r.y,
      'intake_label',coalesce(r.period,to_char(r.d,'FMMonth')),'start_date',r.d,'campus_id',v_campus,
      'status','active','source_id',security.coverage_sweep_source(r.provider_id),'evidence_id',r.evidence_id)); v_courses := v_courses || r.course_id; end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'held', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'intakes');
  return jsonb_build_object('job', p_job, 'rows', v_out, 'counts', v_n, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.intake_readback_v1((x->>'intake_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

-- security.native_fee_admit_v1(jsonb, jsonb, text)
CREATE OR REPLACE FUNCTION security.native_fee_admit_v1(p_rows jsonb, p_fence jsonb DEFAULT NULL::jsonb, p_owner text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- s1567: one writer for new or changed fee rows: C27, C26, approved source, write (gates, locks, fence), C29, refresh intent, C30
-- s1601: an unchanged fee is re-confirmed, never re-admitted; publication through refresh revisions; read-back judged by Website v3 and Zoho v3
-- s1604: a reading never overwrites a value written after it was read (newer_value_kept)
-- s2184 (T12): a reading of an older stored copy never replaces a value proved from a newer copy of the same address (newer_copy_kept)
declare r jsonb; a jsonb; v_id uuid; v_status text; v_slot jsonb; v_prev jsonb; v_same uuid; v_newer uuid; v_cur text; v_older boolean := false; v_out jsonb := '[]'::jsonb; v_res jsonb; v_courses uuid[] := '{}'; v_n jsonb := '{}'::jsonb; k text;
        v_pub jsonb; v_sample int := security.pipeline_num_v1('gdam.readback_consumer_sample', 50)::int;
begin
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    v_res := null; v_id := null; v_same := null; v_newer := null;
    -- s2185 T20: the currency a caller gives, else the course's country's (pipeline.coverage_admission_countries); none: COUNTRY_NOT_CONFIGURED
    v_cur := coalesce(nullif(btrim(r->>'currency_code'), ''), (select security.provider_country_currency_v1(c.provider_id) from catalogue.courses c where c.id = (r->>'course_id')::uuid)); v_older := false;
    if security.fee_row_is_vet_v1(r->>'row_text', r->>'source_fee_key') then v_res := jsonb_build_object('outcome', 'skipped', 'reason', 'vet_row');  -- C27
    else
      a := security.fee_annualise_v1((r->>'amount')::numeric, coalesce(r->>'period', 'year'), (r->>'periods_per_year')::numeric, (r->>'course_years')::numeric);  -- C26
      if a->>'held' is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', a->>'held');
      elsif not exists (select 1 from search.enrichment_source_gates g where g.source_id = (r->>'source_id')::uuid and g.projection_code = 'courses'
                         and g.domain_code = coalesce(r->>'fee_type', 'provider_current_tuition') and g.gate_status = 'approved') then
        v_res := jsonb_build_object('outcome', 'held', 'reason', 'source_not_approved');  -- never admit a row the projection would drop
      else
        -- s1601 (a): the same amount, basis, year, audience and type already live is re-confirmed, not superseded by an identical row
        select x.id into v_same from catalogue.course_fees x
         where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
           and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
           and x.amount = (a->>'amount')::numeric and x.basis is not distinct from a->>'basis'
         order by x.last_verified_at desc nulls last limit 1;
        -- s1604 (Platform Admin 4 Dec 14:17, D40): a value written after this reading was taken (a pilot's direct write) is never overwritten:
        -- the newer live row is kept and the reading counts as unchanged (newer_value_kept)
        if v_same is null and nullif(r->>'read_at', '') is not null then
          select x.id into v_newer from catalogue.course_fees x
           where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
             and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
             and greatest(x.created_at, coalesce(x.updated_at, x.created_at)) > (r->>'read_at')::timestamptz
           order by greatest(x.created_at, coalesce(x.updated_at, x.created_at)) desc limit 1;
        end if;
        -- CF-247 s2184 (T12, release 193 §2): a live value of the same slot proved from a newer stored copy of the same address is kept; copies are
        -- compared by when they were stored, not when they were read, so reading an older copy again never puts its amount back (newer_copy_kept)
        if v_same is null and v_newer is null and nullif(r->>'evidence_id', '') is not null then
          select x.id into v_newer from catalogue.course_fees x
            join pipeline.evidence_artifacts live on live.id = x.evidence_id join pipeline.evidence_artifacts mine on mine.id = (r->>'evidence_id')::uuid
           where x.course_id = (r->>'course_id')::uuid and x.status = 'active' and x.fee_year = (r->>'fee_year')::int
             and x.audience = coalesce(r->>'audience', 'international') and x.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
             and split_part(live.source_url, '#', 1) = split_part(mine.source_url, '#', 1) and live.created_at > mine.created_at
           order by live.created_at desc limit 1;
          v_older := v_newer is not null;
        end if;
        if v_cur is null then
          v_res := jsonb_build_object('outcome', 'held', 'reason', 'COUNTRY_NOT_CONFIGURED');
        elsif v_newer is not null then
          v_res := jsonb_build_object('outcome', 'unchanged', 'reason', case when v_older then 'newer_copy_kept' else 'newer_value_kept' end, 'fee_id', v_newer);
        -- s2185 T14: a fee withdrawn through security.value_withdraw_v1 (its receipt: area fees, action value_withdraw, the row and the copy it had)
        -- is not written again by a reading of the very copy it was withdrawn from; another amount, basis or copy is judged as before
        elsif exists (select 1 from catalogue.course_fees w where w.course_id = (r->>'course_id')::uuid and w.status = 'inactive' and w.fee_year = (r->>'fee_year')::int
                         and w.audience = coalesce(r->>'audience', 'international') and w.fee_type = coalesce(r->>'fee_type', 'provider_current_tuition')
                         and w.amount = (a->>'amount')::numeric and w.basis is not distinct from a->>'basis' and w.evidence_id = (r->>'evidence_id')::uuid
                         and exists (select 1 from pipeline.admin_control_events v where v.area = 'fees' and v.action = 'value_withdraw' and v.target = w.id::text
                                       and v.detail #>> '{before,evidence_id}' = r->>'evidence_id')) then
          v_res := jsonb_build_object('outcome', 'held', 'reason', 'withdrawn_from_this_copy');
        elsif v_same is not null then
          -- nothing is written: a write, even of last_verified_at, would mark the key dirty again (course_fees_mdg_capture)
          -- CF-247 s2093: unless the slot still holds another active row; then that row is superseded (receipt) and the live value re-confirmed
          begin
            v_slot := security.fee_slot_supersede_v1(v_same, p_owner, null, r->>'row_text');
            if v_slot is null then
              v_res := jsonb_build_object('outcome', 'unchanged', 'fee_id', v_same);
            else
              update catalogue.course_fees x set last_verified_at = now() where x.id = v_same;
              v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_same) || v_slot; v_courses := v_courses || (r->>'course_id')::uuid;
            end if;
          exception when others then
            v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200), 'sqlstate', sqlstate);
          end;
        else
        begin  -- C31: a write the database refused fails this row's step, not the batch
          -- CF-247 s2093: the value this key already holds, kept in the receipt when an active value changes in place
          select jsonb_build_object('fee_id', x.id, 'amount', x.amount, 'currency_code', x.currency_code, 'basis', x.basis, 'source_id', x.source_id,
                                    'source_fee_key', x.source_fee_key, 'evidence_id', x.evidence_id) into v_prev
            from catalogue.course_fees x
           where x.course_id = (r->>'course_id')::uuid and x.source_id = (r->>'source_id')::uuid and x.source_fee_key = r->>'source_fee_key' and x.status = 'active'
             and (x.amount is distinct from (a->>'amount')::numeric or x.basis is distinct from a->>'basis');
          insert into catalogue.course_fees as f (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, evidence_id, source_fee_key,
                                                  status, notes, confidence, last_verified_at, valid_from)
          values ((r->>'course_id')::uuid, (r->>'fee_year')::int, coalesce(r->>'audience', 'international'), coalesce(r->>'fee_type', 'provider_current_tuition'),
                  (a->>'amount')::numeric, v_cur, a->>'basis', (r->>'source_id')::uuid, (r->>'evidence_id')::uuid, r->>'source_fee_key',
                  'active', left(r->>'notes', 1000), coalesce((r->>'confidence')::numeric, 0.95), now(), current_date)
          on conflict (course_id, source_id, source_fee_key) where source_id is not null and source_fee_key is not null do update
             set amount = excluded.amount, currency_code = excluded.currency_code, basis = excluded.basis, fee_year = excluded.fee_year, audience = excluded.audience,
                 evidence_id = coalesce(excluded.evidence_id, f.evidence_id), status = 'active', notes = coalesce(excluded.notes, f.notes), last_verified_at = now()
          returning f.id, f.status into v_id, v_status;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_or_fence');
          elsif v_status = 'active' then
            perform security.l4_close_own_value_v1((r->>'course_id')::uuid, coalesce(r->>'fee_type', 'provider_current_tuition'), (a->>'amount')::numeric,
                                                   (r->>'fee_year')::int, 's1567 C29: own value live via native_fee_admit_v1');
            -- CF-247 s2093 (release 87 item 1): one value per slot; the other active rows of the slot are superseded whatever their key, old values receipted
            v_slot := security.fee_slot_supersede_v1(v_id, p_owner, v_prev, r->>'row_text');
            v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id) || coalesce(v_slot, '{}'::jsonb);
    if p_owner like 'reader_job:%' then
      v_res := v_res || jsonb_build_object('first_cycle_after',jsonb_build_object(
        'course_id',r->>'course_id','fee_year',(r->>'fee_year')::integer,'audience',coalesce(r->>'audience','international'),
        'fee_type',coalesce(r->>'fee_type','provider_current_tuition'),'amount',(a->>'amount')::numeric,
        'currency_code',v_cur,'basis',a->>'basis','status','active',
        'source_id',r->>'source_id','evidence_id',r->>'evidence_id'));
    end if; v_courses := v_courses || (r->>'course_id')::uuid;
          else v_res := jsonb_build_object('outcome', 'held', 'reason', 'identity_gate', 'fee_id', v_id, 'status', v_status);
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200), 'sqlstate', sqlstate);  -- s1957 Engine-TransientWriteRetry
        end;
        end if;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r->>'course_id', 'source_fee_key', r->>'source_fee_key') || v_res);
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  v_pub := security.gdam_publish_v1(v_courses, 'courses', 'fees');  -- (c) revisions requested, refreshed and acknowledged with the values
  return jsonb_build_object('rows', v_out, 'counts', v_n, 'owner', p_owner, 'publish', v_pub,
    'readback', (select jsonb_build_object('sampled', coalesce(sum(z.n), 0), 'by_class', coalesce(jsonb_object_agg(z.c, z.n), '{}'::jsonb)) from (
                   select coalesce(b->>'class', '?') || coalesce(':' || (b->>'reason'), '') c, count(*) n
                     from (select security.fee_readback_v2((x->>'fee_id')::uuid) b
                             from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' limit v_sample) s group by 1) z));
end $function$
;

-- security.search_refresh_requested_v1()
CREATE OR REPLACE FUNCTION security.search_refresh_requested_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'search'
AS $function$
declare v_ids bigint[]; r jsonb; v_due jsonb; x record;
begin
  select array_agg(id) into v_ids from search.refresh_requests where processed_at is null;
  if v_ids is null then return jsonb_build_object('pending',0); end if;
  -- v2.15.307: requests from Enrich fields tasks and enrichment plans only: at most one full comparison every search.refresh_min_gap_minutes
  if not exists (select 1 from search.refresh_requests q where q.id = any(v_ids) and q.requested_by !~ '^(enrich fields task|enrichment plan) ')
     and exists (select 1 from search.refresh_requests q where q.processed_at > now() - make_interval(mins => security.pipeline_num_v1('search.refresh_min_gap_minutes', 30)::int)) then
    return jsonb_build_object('pending', cardinality(v_ids), 'held', 'automatic requests wait for the refresh gap');
  end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer')) then  -- fixed: the one writer lock (W27)
    return jsonb_build_object('pending', cardinality(v_ids), 'held', 'another search-document writer is running; the requests wait for the next run');
  end if;
  -- s2185 T17: the revisions pending before the rebuild are the ones it covers; each is acknowledged after it, a later one waits for its own run
  select jsonb_agg(jsonb_build_object('c', v.course_id, 'k', v.projection_contract, 's', v.scope_key, 'r', v.input_revision) order by v.input_revision) into v_due
    from pipeline.refresh_revisions v where v.state = 'pending' and v.projection_contract = 'courses';
  r := search.refresh_course_documents_v3(true);
  -- a revision of a course with no search document after the rebuild has nothing to acknowledge and stays pending (as before)
  for x in select (d->>'c')::uuid c, d->>'k' k, d->>'s' s, (d->>'r')::bigint r, dm.m from jsonb_array_elements(coalesce(v_due, '[]'::jsonb)) with ordinality t(d, o)
             join lateral (select jsonb_build_object('document_md5', md5(to_jsonb(doc)::text), 'generated_at', doc.generated_at, 'publication_status', doc.publication_status, 'by', 'queue') m
                             from search.course_documents doc where doc.course_id = (d->>'c')::uuid) dm on true order by o loop
    perform security.refresh_revision_ack_v1(x.c, x.k, x.s, x.r, x.m,
      (select h.generation from pipeline.refresh_heads h where h.course_id = x.c and h.projection_contract = x.k and h.scope_key = x.s));
  end loop;
  update search.refresh_requests set processed_at=now(), result=jsonb_build_object('base_applied',r->'base'->'applied_rows','base_changed',r->'base'->'changed','generation',r->'base'->'generation') where id = any(v_ids);
  return jsonb_build_object('processed',cardinality(v_ids),'base_applied',r->'base'->'applied_rows');
end $function$
;

-- security.fee_readback_v2(uuid)
CREATE OR REPLACE FUNCTION security.fee_readback_v2(p_fee uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare f catalogue.course_fees%rowtype; v_code text; w jsonb; z jsonb; v_web boolean; v_zoho boolean;
begin
  select * into f from catalogue.course_fees x where x.id = p_fee;
  if f.id is null then return jsonb_build_object('class', 'not_admitted', 'reason', 'no_row'); end if;
  if f.status is distinct from 'active' then return jsonb_build_object('class', 'not_admitted', 'reason', 'held_' || coalesce(f.status, 'unknown')); end if;
  select c.course_code into v_code from catalogue.courses c where c.id = f.course_id;
  if v_code is null then return jsonb_build_object('class', 'not_showing', 'reason', 'no_course_code'); end if;
  begin w := public.website_v3_course(v_code, 'IN'); exception when others then w := null; end;
  begin z := public.zoho_v3_course(v_code); exception when others then z := null; end;
  v_web := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(w #> '{item,tuition_history}') = 'array' then w #> '{item,tuition_history}' else '[]'::jsonb end
                                                      || case when jsonb_typeof(w #> '{item,tuition}') = 'object' then jsonb_build_array(w #> '{item,tuition}') else '[]'::jsonb end) t
                    where (t->>'year')::int = f.fee_year and ((t->>'amount')::numeric = f.amount or (t->>'annual_amount')::numeric = f.amount));
  v_zoho := exists (select 1 from jsonb_array_elements(case when jsonb_typeof(z #> '{item,tuition_history}') = 'array' then z #> '{item,tuition_history}' else '[]'::jsonb end
                                                      || case when jsonb_typeof(z #> '{item,tuition}') = 'object' then jsonb_build_array(z #> '{item,tuition}') else '[]'::jsonb end) t
                    where (t->>'year')::int = f.fee_year and ((t->>'amount')::numeric = f.amount or (t->>'annual_amount')::numeric = f.amount));
  -- s2185 T18 (1): the headline a student sees must itself be a live fee of the course (amount, year, currency, basis), not older than this one
  v_web := v_web and security.fee_headline_current_v1(f.course_id, f.fee_year, w #> '{item,tuition}');
  v_zoho := v_zoho and security.fee_headline_current_v1(f.course_id, f.fee_year, z #> '{item,tuition}');
  if v_web and v_zoho then return jsonb_build_object('class', 'showing'); end if;
  return jsonb_build_object('class', 'not_showing',
    'reason', case when jsonb_typeof(w->'item') is distinct from 'object' and jsonb_typeof(z->'item') is distinct from 'object' then 'course_not_served'
                   when not v_web and not v_zoho then 'neither_consumer'
                   when not v_web then 'website_v3_missing' else 'zoho_v3_missing' end);
end $function$
;

-- security.d74_fee_proofs_v2(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_fee_proofs_v2(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (security.reader_rule_v1: R1 periods, R2 basis wording, R3 AUD markers,
  -- R4 foreign codes, R5 year sources, R6 domestic addresses, R10 on_filled); the proof checks themselves stay fixed.
  -- PR-A A5: also returns the period the reader gave; a period outside the annual family is proved by fees.period_patterns and banded by its own
  -- settings; a fee is compared only with live fees of its own period family (never converted). PR-A A4: the year proof has the reader job.
  with cfg as materialized (
    select array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null))) periods,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words') basis_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation') aud_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words') foreign_rx,
      security.reader_rule_v1(p_provider, 'fees', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*,p.output->'fee' fee,p.output#>>'{fee,quote}' quote,
      case when p.output#>>'{fee,amount}' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p.output#>>'{fee,amount}')::numeric end amount,
      coalesce(p.output#>>'{fee,period}',p.output->>'fee_period','') fee_period_read,
      p.output#>>'{fee,period_quote}' fee_period_quote,
      -- CF-247 s2006: the course's own fee page, configured as a companion (s1997), proving the same one course
      (p.bound is distinct from true and security.d74_fee_companion_bound_v1(p_provider, p.evidence_id, p.source_url, p.course_id)) companion
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'fee')='object'
  )
  select f.evidence_id,1::bigint,f.course_id,f.amount,f.quote,f.content_hash,
    case
      when (select security.provider_country_currency_v1(p_provider)) is null then 'COUNTRY_NOT_CONFIGURED'  -- s2185 T20: the country's active row of pipeline.coverage_admission_countries
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,f.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true and not f.companion then coalesce(case when f.course_id is null then security.d74_inactive_course_reason_v1(p_provider, f.evidence_id, f.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      -- v7.2 writers (Platform Admin 11 Dec 2026 11:20, "Keep 2026 labelled"): the university's own international page, bound to the course, prints
      -- only an earlier year's fee (the quote prints that year and is on the page): the reporting year is not published; the earlier value stays
      when f.fee->>'year' ~ '^[0-9]{4}$' and (f.fee->>'year')::integer < p_year
        and coalesce(security.gdam_printed_v1(f.quote, f.fee->>'year'), false)
        and f.printed is not null and coalesce(security.gdam_printed_v1(f.printed, f.quote), false) then 'FEE_YEAR_NOT_PUBLISHED'
      when f.fee->>'year' is distinct from p_year::text
        or security.d74_quote_other_year_only_v1(f.quote,p_year)  -- s1959 F: a quote printing another year never borrows the target year
        or (f.fee->>'year_basis' is distinct from 'fee_schedule'  -- CF-247 s2151: a page fee with no printed year takes its year from the fee list below
            and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null) then 'TARGET_YEAR_UNPROVED'
      -- CF-247 s2151 (release 115b): the year of a page fee printed with no year comes only from the university's registered fee list
      when f.fee->>'year_basis' = 'fee_schedule' and not coalesce((security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'ok')::boolean,false)
        then coalesce(security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'reason','TARGET_YEAR_UNPROVED')
      -- s1823 (COORD-20261208-448): a page that says its fee is not for the target year (reader rule fees.year_disclaimer_patterns) never proves it
      when exists(select from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_disclaimer_patterns', null), '[]'::jsonb)) dx
        where coalesce(f.printed, '') ~* replace(dx, '{year}', p_year::text)) then 'TARGET_YEAR_UNPROVED'
      when f.printed is null or not coalesce(security.gdam_printed_v1(f.printed,f.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when f.amount is null or f.amount<=0 or coalesce(f.quote ~* cfg.foreign_rx,false)
        or not coalesce(replace(f.quote,',','') ~* (cfg.aud_rx||security.fee_amount_forms_rx_v1(f.amount,p_provider)),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      -- CF-247 s2006: a companion amount is first-year by its own wording (s1997, s2000), or it is held
      when f.companion and not security.d74_fee_first_year_v1(p_provider, f.quote) then 'FEE_BASIS_UNPROVED'
      when not (f.fee_period_read = any (cfg.periods)) then 'FEE_BASIS_UNPROVED'
      -- s1967 Engine-FirstYearFeeBasis step 1: an annual reading whose quote or period quote prints another period's wording is unproved
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual'
        and security.d74_fee_other_period_v1(p_provider,f.quote,f.fee_period_quote) then 'FEE_BASIS_UNPROVED'
      -- PR-A A5: the annual family is proved by fees.basis_patterns; any other printed period by its own fees.period_patterns wording
      -- v7.2 close item 6: or the reader's period quote (fee.period_quote), printed on the same stored page, carries the basis wording
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)
        and not security.d74_fee_first_year_v1(p_provider, f.quote)  -- CF-247 s2006: first-year wording proves a first-year basis
        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote)
          and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx),false) then 'FEE_BASIS_UNPROVED'
      when security.fee_basis_family_v1(f.fee_period_read) is distinct from 'annual'
        and not security.d74_fee_period_proved_v1(p_provider,f.fee_period_read,f.quote,
          case when coalesce(security.gdam_printed_v1(f.printed,f.fee_period_quote),false) and security.d74_period_quote_owned_v1(f.printed,f.quote,f.fee_period_quote,cfg.aud_rx)
            and not coalesce(f.quote ~* cfg.basis_rx,false) then f.fee_period_quote end) then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      -- s1805 (COORD-20261208-426 item 6): supersede_if_differs holds the same amount, and supersedes a different one once the level check passes
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and (row.fee_type<>'provider_current_tuition' or row.amount=f.amount and trim(row.currency_code)=(select security.provider_country_currency_v1(p_provider)) and (security.fee_basis_family_v1(row.basis) is not distinct from security.fee_basis_family_v1(f.fee_period_read) or security.fee_basis_family_v1(row.basis)='total' and security.fee_basis_family_v1(f.fee_period_read)='annual' and security.course_under_a_year_v1(f.course_id)))) then 'FIELD_ALREADY_FILLED'  -- s2185 T18 (2): the same amount is filled only with the same basis and currency (C44: a course under a year keeps its whole-course fee)
      when band.reason<>'OK' then band.reason
      -- s1829 (COORD-20261208-460, P0); PR-A A5: a live tuition row of another period family (a course total, a semester fee) is a conflict for a
      -- person, never a supersede
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international' and row.fee_type='provider_current_tuition'
        and (security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read) or trim(row.currency_code)<>(select security.provider_country_currency_v1(p_provider)))) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled='supersede_if_differs' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    -- CF-247 s2006: a stated first-year fee is first_year, never annual
    case when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and security.d74_fee_first_year_v1(p_provider, f.quote)
         then 'first_year' else f.fee_period_read end
  from fees f cross join cfg cross join lateral(select security.d74_fee_level_reason_v2(f.course_id,f.amount,f.fee_period_read) reason) band
  order by f.evidence_id
$function$
;

-- security.d74_intake_proofs_v1(uuid, uuid, integer)
CREATE OR REPLACE FUNCTION security.d74_intake_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 RETURNS TABLE(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (R5 year sources, R6 domestic addresses, R7 date formats, R8 campus
  -- aliases, R10 on_filled); the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats,
      security.reader_rule_v1(p_provider, 'intakes', 'year_sources', null) year_sources,
      coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), pages0 as (select * from security.d74_course_pages_v1(p_provider,p_job)), pages as (
    -- CF-247 s2056 Engine-IntakeTitleIdentityParity: where the shared page resolver found no course, the intakes title identity (same rule as the
    -- candidate path); binding as the candidate path binds (own host; active official link of the same page, or a configured companion page)
    select p0.evidence_id, p0.output, p0.content_hash, p0.source_url, p0.storage_path, p0.evidence_sha256, p0.printed,
      coalesce(p0.course_id, tt.course_id) course_id,
      case when p0.course_id is not null or tt.course_id is null then p0.bound
           else security.provider_page_host_v1(p_provider, p0.source_url) = 'own' and (
             exists (select from catalogue.course_links l where l.course_id = tt.course_id and l.status = 'active' and l.link_type in ('official_course', 'official')
                       and security.d74_same_course_page_v1(p_provider, l.url, p0.source_url))
             or (exists (select from catalogue.course_links l2 where l2.course_id = tt.course_id and l2.status = 'active' and l2.link_type in ('official_course', 'official'))
                 and exists (select from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb)) = 'array'
                                                                     then security.reader_rule_v1(p_provider, 'intakes', 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                              where p0.source_url ~ cp)
                 and exists (select from security.stored_copy_identity_v1(p_provider, p0.evidence_id) s where s.course_id = tt.course_id))) end bound
      from pages0 p0
      left join lateral (select security.d74_intake_title_identity_v1(p_provider, p0.evidence_id, p0.output->>'cricos', p0.source_url) course_id
                          where p0.course_id is null) tt on true
  ), reads as (
    select p.*,r.fact,r.ordinal,
      case when pg_input_is_valid(r.fact->>'date','date') then (r.fact->>'date')::date end read_date
    from pages p cross join lateral jsonb_array_elements(  -- s1767 (D80): calendar-default rows when the page prints none
      security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,p.output)) with ordinality r(fact,ordinal)
  ), scoped as (
    select r.*,location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id=p_provider and c.status='active' and nullif(btrim(r.fact->>'campus'),'') is not null
        and (lower(btrim(c.name))=lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or  -- s1801 (R8): the provider's printed campus names
          regexp_replace(c.name,'^[^-]+ - ','') is distinct from c.name and  -- fixed: a register name "University - Campus" keeps the campus words
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name,'^[^-]+ - ','')),'[^[:alnum:]]+') t
            where t<>'' order by t)=array(select t from regexp_split_to_table(lower(r.fact->>'campus'),'[^[:alnum:]]+') t
            where t<>'' order by t))
      having count(*)=1
    ) location on true
  )
  select r.evidence_id,r.ordinal,r.course_id,r.campus_id,r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),r.fact->>'quote',r.content_hash,
    case
      when (select security.provider_country_currency_v1(p_provider)) is null then 'COUNTRY_NOT_CONFIGURED'  -- s2185 T20: the country's active row of pipeline.coverage_admission_countries
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,r.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then coalesce(case when r.course_id is null then security.d74_inactive_course_reason_v1(p_provider, r.evidence_id, r.output->>'cricos') end, 'OFFICIAL_COURSE_BINDING_MISSING')  -- s2180 GATE-03: a course that is not active is named
      when r.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when r.read_date is null or extract(year from r.read_date)<>p_year or r.fact->>'year' is distinct from p_year::text
        then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence
        security.d74_calendar_default_v1(p_provider,p_year,r.fact)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'),'') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(  -- s1760 (Charter 4): the approved calendar proves the named period or month
        security.d74_rule_b_v1(p_provider,p_year,r.fact->>'kind',r.fact->>'period',r.fact->>'quote',r.read_date)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,false),'ROW_VERIFIED'))  -- s1805: a calendar row never supersedes
      -- s1801 (R7, R5): the start printed in one of the date formats; a start printed without its year passes only when another listed source proves the year
      when not (exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                        where coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,fmt)),false))
             or (not security.d74_quote_other_year_only_v1(r.fact->>'quote',p_year)  -- s1959 F: a quote printing another year never borrows the target year
                 and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed) is not null
                 and exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                             where coalesce(security.gdam_printed_v1(r.fact->>'quote',
                               to_char(r.read_date,btrim(regexp_replace(fmt,'[[:space:],]*YYYY','','g')))),false))))
        then 'DATE_NOT_IN_QUOTE'
      -- s1805 (COORD-20261208-426 item 6): a start dated on the course page supersedes the same intake with a different date (supersede_if_differs)
      when security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
        r.campus_id,r.read_date,true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled,r.course_id,p_year,coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),
          r.campus_id,r.read_date,true)
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id,r.ordinal
$function$
;

-- security.d74_course_pages_v1(uuid, uuid)
CREATE OR REPLACE FUNCTION security.d74_course_pages_v1(p_provider uuid, p_job uuid)
 RETURNS TABLE(evidence_id uuid, output jsonb, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed text, course_id uuid, bound boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select result.evidence_id,result.output,e.content_hash,e.source_url,e.storage_path,
      result.evidence_sha256,retained.printed,identity.course_id,
      security.provider_page_host_v1(p_provider,e.source_url)='own' and (
        exists(select from catalogue.course_links l where l.course_id=identity.course_id
          and l.status='active' and l.link_type in ('official_course','official') and security.d74_same_course_page_v1(p_provider,l.url,e.source_url))) bound
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id=job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts, nullif(current_setting('cf.d74_proof_pages', true), '') pages, (select security.provider_country_registers_v1(p_provider)) registers) scope  -- s2185 T20: registers from the country's identities  -- gold1-fix item 3: read once per call (D74 one judgement: a scalar subquery, so the planner runs it once, not once per page)
    join catalogue.providers provider on provider.id=p_provider and provider.lifecycle_status='active'
    join ref.provider_types provider_type on provider_type.id=provider.provider_type_id
      and provider_type.code in ('university','university_college')
    join pipeline.reader_job_item_results result on result.job_id=job.id and result.status='ok'
    join pipeline.evidence_artifacts e on e.id=result.evidence_id
    left join lateral (
      select t.output->>'text' printed from pipeline.reader_job_results t  -- v7.2 close: the reading itself, not once per job item
      where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
        and t.status='ok' and nullif(t.output->>'text','') is not null
      order by t.recorded_at desc limit 1
    ) retained on true
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id=cr.course_id and c.provider_id=p_provider and c.lifecycle_status='active'
        where lower(cr.scheme)=any(scope.registers) and upper(btrim(cr.registration_code))=upper(result.output->>'cricos')
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider,p_job,e.id,e.content_hash,e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t  -- v7.2 close: the reading itself; a fenced item of it is still required
           where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
            and t.status='ok' and nullif(btrim(t.output->>'text'),'') is not null
            and exists(select from pipeline.reader_job_items i where i.evidence_id=t.evidence_id and i.route=t.route
                         and i.result_reader_version=t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists(select from printed_code)
        union all
        -- s1828 (COORD-20261208-452 item 3): the university's own course code in the page address, when the job's mapping declares identity.rule
        -- course_code: the one active course whose active official link address carries the same code (exact, case ignored)
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id=l.course_id and c2.provider_id=p_provider and c2.lifecycle_status='active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists(select from printed_code) and cc.re is not null
           and l.status='active' and l.link_type in ('official_course','official')
           and exists(select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings)='array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id=p_provider and pg_input_is_valid(mm->>'mapping_version','integer')
                          and mv.version=(mm->>'mapping_version')::integer
                       where mm->>'provider_id'=p_provider::text and mv.mapping #>> '{identity,rule}'='course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re))=upper(substring(e.source_url from cc.re))
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id)=1
    ) identity on true
    where job.id=p_job and job.route='fields_v1' and job.state='done'
      and (scope.pages is null or e.id = any (string_to_array(scope.pages, ',')::uuid[]))  -- CF-247 PR L: a proof chunk's pages only (unset: every page)
      and coalesce(job.finished_at,job.created_at)>=now()-make_interval(days=>security.pipeline_num_v1('d74.intake_lookback_days',7)::integer)
      and exists(select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id'=p_provider::text)
      -- gold1-fix item 3 (GOLD2): only the university's own pages; on a host another university shares, only pages its mapping names
      and security.provider_page_host_v1(p_provider,e.source_url)='own'
      and (not security.d74_host_in_v1(e.source_url,scope.hosts) or security.d74_url_in_mapping_v1(p_provider,manifest.mappings,e.source_url))
$function$
;

-- security.d74_fee_batch_v1(uuid, uuid, integer, integer)
CREATE OR REPLACE FUNCTION security.d74_fee_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  batch uuid;
  selected jsonb;
  requests jsonb;
  written jsonb;
  fenced jsonb;
  source uuid;
  courses uuid[];
  item record;
  writer_row jsonb;
  event_id bigint;
  disposition text;
  expected jsonb;
  sup record; sup_result jsonb:='{}'::jsonb; sup_one jsonb; sup_before jsonb; sup_n integer;  -- s1805
begin
  if not pg_try_advisory_xact_lock(security.course_fee_writer_key_v1(p_provider)) then return jsonb_build_object('state','busy'); end if;
  if not security.d74_job_mapping_qualified_v1(p_provider,p_job,'fees') then return jsonb_build_object('state','held','reason','MAPPING_VERSION_NOT_QUALIFIED'); end if;  -- s1811 (item 9)
  -- CF-247 PR N: no prior-batch gate; a university's writes stop only by its invalid share (security.d74_write_stop_v1) or the row holds below
  if security.d74_write_stop_v1(p_provider,'fees',p_year) is not null then
    return jsonb_build_object('state','busy','reason',security.d74_write_stop_v1(p_provider,'fees',p_year));
  end if;
  -- CF-247 PR L: the page proofs are made in stored chunks first (claimed here, proved by the d74-proof-chunks target)
  if not security.d74_proof_ready_v1(p_provider,p_job,'fees',p_year) then  -- CF-247 PR N: the database pages only (container pages are not proved again)
    return security.d74_proof_claim_v1(p_provider,p_job,'fees',p_year);
  end if;
  with proofs as (
    select p.* from security.d74_fee_proofs_pick_v1(p_provider,p_job,p_year) p  -- PR-A A5: with the printed period; PR J: from candidates or D74
      where security.admit_row_take_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote)  -- CF-247 s1944: the fast path's scope; unchanged already-filled rows rest
        and (security.d74_official_link_recheck_ready_v1(p_provider,p_job,p_year,'fees',p.evidence_id,p.row_number) or security.d74_row_retry_due_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) or security.d74_row_verdict_changed_v1(p_provider,'fees',p_year,p.evidence_id,p.row_number,p.reason) /* CF-247 s2009 */ or security.admit_row_rewrite_due_v1(p_provider,'fees',p_year,p.evidence_id,p.row_number,p.course_id) or not security.d74_row_unchanged_v1(p_provider,p_job,'fees',p_year,p.evidence_id,p.row_number,p.course_id,p.quote) and not exists(select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id=d.batch_id
        where b.provider_id=p_provider and b.job_id=p_job and b.field='fees' and b.reporting_year=p_year
          and (d.evidence_id,d.row_number)=(p.evidence_id,p.row_number)))
  ), unique_fees as (
    select p.course_id,(array_agg(p.evidence_id order by p.evidence_id))[1] chosen,count(distinct p.amount) amounts
    from proofs p where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') group by p.course_id
  )
  select jsonb_agg(to_jsonb(p) order by p.evidence_id),
    array_agg(distinct p.course_id) filter(where p.reason in ('ROW_VERIFIED','ROW_SUPERSEDES'))
    into selected,courses
  from (select v.evidence_id,v.row_number,v.course_id,v.amount,v.quote,v.sha256,v.period,
    case when u.amounts>1 then 'CONFLICTING_VERIFIED_AMOUNTS'
      when u.chosen is distinct from v.evidence_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES') then 'DUPLICATE_VERIFIED_FEE'
      else v.reason end reason
    from proofs v left join unique_fees u on u.course_id=v.course_id and v.reason in ('ROW_VERIFIED','ROW_SUPERSEDES')
    order by v.evidence_id limit greatest(0,least(coalesce(p_limit,0),security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer))) p;
  if selected is null then return jsonb_build_object('state','done','written',0,'reason','NO_STRUCTURED_FEE_ROWS'); end if;
  insert into pipeline.d74_field_batches(provider_id,job_id,field,reporting_year,state)
    values(p_provider,p_job,'fees',p_year,'running') returning id into batch;
  if cardinality(courses)>0 then
    fenced:=security.mdg_governed_begin_v1('d74:'||batch,courses,array['fees'],null);
    source:=security.coverage_sweep_source(p_provider);
    -- PR-A A5: the fee is written with the period it was printed with (security.fee_annualise_v1 keeps it as printed)
    select jsonb_agg(jsonb_build_object('course_id',p.course_id,'amount',p.amount,'audience','international',
      'fee_type','provider_current_tuition','fee_year',p_year,'period',p.period,'currency_code',security.provider_country_currency_v1(p_provider),
      'source_id',source,'evidence_id',p.evidence_id,'row_text',p.quote,
      'source_fee_key',upper(c.course_code)||':d74:'||p_year,
      'notes',case when security.fee_basis_family_v1(p.period)='annual' then 'D74 quote-backed annual international fee'
        else 'D74 quote-backed international fee per '||security.fee_basis_family_v1(p.period)||', as printed' end,
      'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),
      'course_years',case lower(c.duration_unit) when 'years' then c.duration_value
        when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
        when 'weeks' then c.duration_value/52 end) order by p.evidence_id)
      into requests
    from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text,period text)
    join catalogue.courses c on c.id=p.course_id
    where p.reason='ROW_VERIFIED' and source is not null and c.course_code is not null
      and not exists(select from catalogue.course_fees f where f.course_id=p.course_id
        and (f.status='active' and f.audience='international' and f.fee_year=p_year
          or f.source_id=source and f.source_fee_key=upper(c.course_code)||':d74:'||p_year
            and not (f.status='superseded' and security.admit_fee_restorable_v1(p.course_id,p_year))));  -- s1957: the engine's own superseded row is restored
    if requests is not null then written:=security.native_fee_admit_v1(requests,fenced,'d74:'||batch); end if;
    -- s1805 (COORD-20261208-426 item 6): a different proven amount supersedes the live row. The new row is admitted under its own key, then the old row is
    -- superseded; if either step does not happen, both roll back (a live value is never removed without its replacement)
    for sup in select p.course_id,p.amount,p.evidence_id,p.quote,p.period,c.course_code,
        case lower(c.duration_unit) when 'years' then c.duration_value when 'semesters' then c.duration_value/2 when 'months' then c.duration_value/12
          when 'weeks' then c.duration_value/52 end course_years
      from jsonb_to_recordset(selected) p(course_id uuid,amount numeric,evidence_id uuid,quote text,reason text,period text)
      join catalogue.courses c on c.id=p.course_id
      where p.reason='ROW_SUPERSEDES' and source is not null and c.course_code is not null
    loop
      begin
        select coalesce(jsonb_agg(to_jsonb(f) order by f.id),'[]'::jsonb) into sup_before from catalogue.course_fees f
          where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year and f.fee_type='provider_current_tuition';
        sup_one:=security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id',sup.course_id,'amount',sup.amount,'audience','international',
          'fee_type','provider_current_tuition','fee_year',p_year,'period',sup.period,'currency_code',security.provider_country_currency_v1(p_provider),'source_id',source,'evidence_id',sup.evidence_id,
          'row_text',sup.quote,'source_fee_key',upper(sup.course_code)||':d74:'||p_year||':'||left(sup.evidence_id::text,8),
          'notes','D74 quote-backed international fee, as printed (supersedes a different live amount, s1805)',
          'confidence',security.pipeline_num_v1('structured_intake.confidence_verified',0.9),'course_years',sup.course_years)),fenced,'d74:'||batch)->'rows'->0;
        if sup_one->>'outcome'='admitted' then
          update catalogue.course_fees f set status='superseded',updated_at=now(),
            notes=left(coalesce(f.notes,'')||' | superseded by D74 fee '||(sup_one->>'fee_id')||' (s1805 supersede_if_differs) '||to_char(now(),'YYYY-MM-DD'),1000)
            where f.course_id=sup.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year
              and f.fee_type='provider_current_tuition' and f.id<>(sup_one->>'fee_id')::uuid;
          -- CF-247 s2182 T07 (a): since s2093 the shared writer may already have replaced the old value of the slot; roll back only when an old value
          -- is still live (or there was none to replace)
          select count(*) into sup_n from catalogue.course_fees f
            where f.status='active' and f.id in (select (x->>'id')::uuid from jsonb_array_elements(sup_before) x);
          if sup_n>0 or jsonb_array_length(sup_before)=0 then raise exception 's1805: the live fee was not superseded'; end if;
          insert into pipeline.field_supersessions(field,provider_id,course_id,batch_id,superseded_row_ids,new_row_id,mode,before,after_evidence_id,quote)
            values('fees',p_provider,sup.course_id,batch,array(select (x->>'id')::uuid from jsonb_array_elements(sup_before) x),(sup_one->>'fee_id')::uuid,
                   'new_row',sup_before,sup.evidence_id,sup.quote);
        end if;
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,sup_one||jsonb_build_object('before',sup_before));
      exception when others then
        sup_result:=sup_result||jsonb_build_object(sup.course_id::text,jsonb_build_object('outcome','held','reason','supersede_rolled_back','detail',left(sqlerrm,200)));
      end;
    end loop;
    perform security.mdg_governed_end_v1(fenced,'d74_fees');
  end if;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid,row_number bigint,course_id uuid,
    amount numeric,quote text,sha256 text,reason text,period text)
  loop
    disposition:=item.reason;
    event_id:=null;
    if disposition='ROW_SUPERSEDES' then  -- s1805
      sup_one:=sup_result->(item.course_id::text);
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when sup_one is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when sup_one->>'outcome'='admitted' then 'ADMITTED'
        when sup_one->>'outcome'='unchanged' then 'FIELD_ALREADY_FILLED'
        when sup_one->>'reason'='supersede_rolled_back' then 'SUPERSEDE_ROLLED_BACK'
        when sup_one->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when sup_one->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when sup_one->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when sup_one->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        else 'NATIVE_FEE_ROW_REFUSED' end;
      if disposition='ADMITTED' then
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',sup_one->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',sup_one->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','supersede','quote',item.quote,
            'before',sup_one->'before',
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',nf.amount,'basis',nf.basis,
              'currency_code',security.provider_country_currency_v1(p_provider),'status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e join catalogue.course_fees nf on nf.id=(sup_one->>'fee_id')::uuid
          where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into event_id;
        if event_id is null then disposition:='SUPERSEDE_RECEIPT_MISSING'; end if;
      end if;
    end if;
    if disposition='ROW_VERIFIED' then
      select x into writer_row from jsonb_array_elements(written->'rows') x
        where x->>'course_id'=item.course_id::text;
      disposition:=case when source is null then 'NATIVE_SOURCE_MISSING'
        when writer_row is null and exists(select from catalogue.course_fees f
          where f.course_id=item.course_id and f.status='active' and f.audience='international' and f.fee_year=p_year)
          then 'FIELD_ALREADY_FILLED'
        when writer_row is null then 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING'
        when writer_row->>'outcome'='admitted' then 'ADMITTED'
        when writer_row->>'reason'='identity_gate' then 'NATIVE_FEE_IDENTITY_HELD'
        when writer_row->>'reason'='refused_by_lock_or_fence' then 'NATIVE_FEE_LOCK_OR_FENCE'
        when writer_row->>'reason'='source_not_approved' then 'NATIVE_FEE_SOURCE_NOT_APPROVED'
        when writer_row->>'reason'='vet_row' then 'NATIVE_FEE_VET_ROW'
        when writer_row->>'outcome'='failed' and security.admit_write_transient_v1(writer_row->>'sqlstate')
          then security.admit_transient_reason_v1(p_provider,p_job,'fees',p_year,item.evidence_id,item.row_number)  -- s1957
        else 'NATIVE_FEE_ROW_REFUSED' end;
      if disposition='ADMITTED' then
        select security.fee_annualise_v1(item.amount,item.period,null,(x->>'course_years')::numeric)  -- PR-A A5: the printed period
          into strict expected from jsonb_array_elements(requests) x where x->>'course_id'=item.course_id::text;
        insert into pipeline.admin_control_events(area,action,target,detail)
          select 'fees','pilot_write_v1',writer_row->>'fee_id',jsonb_build_object('contract','pilot_write_v1','by','D74',
            'method','row_verified','table','catalogue.course_fees','row_id',writer_row->>'fee_id','provider_id',p_provider,
            'course_id',item.course_id,'source_id',source,'batch',batch,'reader_job_id',p_job,'write','insert','quote',item.quote,
            'restored',(select rf.created_at<now() from catalogue.course_fees rf where rf.id=(writer_row->>'fee_id')::uuid),  -- s1957
            'after',jsonb_build_object('course_id',item.course_id,'fee_year',p_year,'audience','international',
              'fee_type','provider_current_tuition','amount',expected->'amount','basis',expected->'basis',
              'currency_code',security.provider_country_currency_v1(p_provider),'status','active','source_id',source,'evidence_id',item.evidence_id),
            'evidence',jsonb_build_object('id',e.id,'sha256',item.sha256,'url',e.source_url,'storage_path',e.storage_path))
          from pipeline.evidence_artifacts e where e.id=item.evidence_id and e.content_hash=item.sha256
          returning id into strict event_id;
      end if;
    end if;
    insert into pipeline.d74_row_dispositions(batch_id,evidence_id,row_number,course_id,quote,sha256,reason,receipt_id,proof_ok,proposed_value,writer_reason)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,
      item.reason in ('ROW_VERIFIED','ROW_SUPERSEDES','FIELD_ALREADY_FILLED'),jsonb_build_object('fee_year',p_year,'amount',item.amount,'currency_code',security.provider_country_currency_v1(p_provider),
        'basis',coalesce(security.fee_annualise_v1(item.amount,item.period,null,null)->>'basis','annual'),'period',item.period,
        'audience','international','fee_type','provider_current_tuition','status','active')
      ||jsonb_build_object('year_source',security.d74_year_source_evidence_v2(p_provider,p_job,'fees',p_year,item.evidence_id,item.quote)),  -- s1801 (R5); PR-A A4
      -- D74 fixes (11 Dec 2026, item 1): the writer's own outcome and reason, kept beside the disposition
      left(case item.reason when 'ROW_SUPERSEDES' then nullif(concat_ws(':',sup_one->>'outcome',sup_one->>'reason'),'')
        when 'ROW_VERIFIED' then nullif(concat_ws(':',writer_row->>'outcome',writer_row->>'reason'),'') end,500));  -- fixed: the stored reason's length
  end loop;
  update pipeline.d74_field_batches b
    set publication=jsonb_build_object('readback',written->'readback','native_counts',written->'counts')
    where b.id=batch;
  return security.d74_batch_readback_v1(batch);
end $function$
;

-- security.gap_decide_v1(uuid, text, integer, jsonb)
CREATE OR REPLACE FUNCTION security.gap_decide_v1(p_course uuid, p_attribute text, p_year integer, p_lists jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  f pipeline.closure_fields; v_provider uuid; v_adm boolean; v_held boolean; v_link record; v_ev record; v_read record; v_ver integer; v_rules text;
  v_d74 record; v_map pipeline.gap_reason_actions; v_open record; v_current boolean; v_in_list boolean; v_in_finder boolean;
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_action text; v_class text; v_reason text; v_evidence uuid; v_status text;
  v_src jsonb := '{}'::jsonb;  -- CF-247 s1938
begin
  select * into f from pipeline.closure_fields x where x.attribute = p_attribute and x.active;
  if f.field is null then return null; end if;
  select co.provider_id into v_provider from catalogue.courses co where co.id = p_course;
  v_adm := security.field_closure_admitted_v1(p_course, f.field, p_year);
  v_held := security.field_closure_held_v1(p_course, f.field);
  select l.id, l.url, l.status, l.evidence_id into v_link from catalogue.course_links l
   where l.course_id = p_course and l.link_type = 'official_course' and l.status = 'active'
   order by l.is_primary desc nulls last, l.updated_at desc nulls last, l.id limit 1;
  select e.id, e.content_hash into v_ev from pipeline.evidence_artifacts e
   where e.storage_path is not null
     and (e.id = v_link.evidence_id or e.id = (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = p_course and g.status = 'bound')
          -- CF-247 s1938: the course page cycle's copy of the course's own link is a stored copy too
          or (security.pipeline_num_v1('gap.source_order_on', 1) >= 1
              and e.id = (select cs.evidence_id from pipeline.course_page_cycle_state cs where cs.course_id = p_course and cs.link_url = v_link.url)))
   order by security.page_copy_rank_v1(v_provider, e.id), e.captured_at desc nulls last, e.id limit 1;  -- v7.2 close item 7
  select r.reader_build, r.output, mp.v->>'mapping_version' mv into v_read
    from pipeline.reader_job_results r join pipeline.reader_job_manifests mf on mf.job_id = r.job_id
    left join lateral (select x v from jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) x
                        where x->>'provider_id' = v_provider::text limit 1) mp on true
   where v_ev.id is not null and r.evidence_id = v_ev.id and r.route = 'fields_v1' and r.status = 'ok'
     and r.evidence_sha256 is not distinct from v_ev.content_hash and mf.fee_year = p_year
   order by r.recorded_at desc limit 1;
  v_ver := (select max(v.version) from pipeline.uni_adapter_mapping_versions v where v.provider_id = v_provider and v.state in ('qualified', 'active'));
  v_current := v_read.output is not null and (v_build is null or v_read.reader_build is not distinct from v_build)
               and (v_ver is null or v_read.mv is not distinct from v_ver::text);
  v_rules := (select md5(coalesce(string_agg(r.id::text || ':' || coalesce(r.state, '') || ':' || coalesce(r.retired_at::text, ''), ',' order by r.id), ''))
                from pipeline.reader_rules r where r.field in (f.field, coalesce(f.d74_field, f.field), 'all') and (r.provider_id is null or r.provider_id = v_provider))
             || security.reader_rules_country_fp_v1(v_provider, array[f.field, coalesce(f.d74_field, f.field), 'all']);  -- v7.2 close item 5
  -- gold1-fix item 7: a D74 reason counts only when it was judged on the page the active official link names
  select d.reason, b.created_at into v_d74 from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
    join pipeline.evidence_artifacts de on de.id = d.evidence_id
   where f.d74_field is not null and v_link.url is not null and d.course_id = p_course and b.field = f.d74_field and b.reporting_year = p_year
     and security.d74_same_course_page_v1(v_provider, v_link.url, de.source_url)
   order by b.created_at desc, d.row_number limit 1;
  select a.absence_class cls, (a.reader_version = 'gap-controller-v1') ours, k.verified_negative neg into v_open
    from pipeline.course_field_absence a left join pipeline.field_absence_classes k on k.code = a.absence_class
   where a.course_id = p_course and a.field = f.field and a.resolved_at is null;
  v_in_list := case when p_lists->>'list_state' = 'checked' then not (coalesce(p_lists->'not_in_list', '[]'::jsonb) ? p_course::text) end;
  v_in_finder := case when p_lists->>'finder_state' = 'checked' then not (coalesce(p_lists->'not_in_finder', '[]'::jsonb) ? p_course::text) end;

  v_src := security.gap_source_pick_v1(p_course, f.field, p_year, v_provider, p_lists, v_ev.id is not null,  -- CF-247 s1938
             case f.d74_field when 'intakes' then v_read.output->>'intake_status' when 'fees' then v_read.output->>'fee_status' end);
  if v_adm then v_action := 'resolve';
  elsif v_held then v_action := 'held';
  elsif v_open.cls is not null and not coalesce(v_open.ours, false) and coalesce(v_open.neg, false) then
    v_action := 'closed'; v_class := v_open.cls; v_reason := 'Reader verdict on the stored page kept';
  elsif f.year_list and f.field = 'fees' and v_in_list is false then  -- s1991: the year list is the fee list; it closes the fee field only
    v_action := 'closed'; v_class := 'not_published_for_year'; v_evidence := nullif(p_lists->>'list_evidence', '')::uuid;
    v_reason := 'Not in the university''s own ' || p_year || ' list (' || coalesce(p_lists->>'list_keys', '') || ')';
  elsif v_link.id is null then
    v_action := 'refind_page'; v_class := case when f.field = 'official_url' then 'needs_source_discovery' else 'identity_unresolved' end;
    v_reason := 'No own course page is bound: course-scoped re-find';
  elsif v_d74.reason is not null and v_d74.reason not in ('ROW_VERIFIED', 'ROW_SUPERSEDES', 'ADMITTED') then
    select * into v_map from pipeline.gap_reason_actions g where g.reason = v_d74.reason;
    v_action := coalesce(v_map.action, 'closed'); v_class := coalesce(v_map.absence_class, case when v_map.action is null then 'evidence_pending' end);
    v_reason := 'D74: ' || v_d74.reason;
    -- v7.2 close item 2: a reason whose row names view_action recapture_declared_view re-captures the course page through the university's declared
    -- international view first, when one can be built and none was captured within gap.recapture_view_retry_hours; otherwise the row's own action
    if v_map.view_action = 'recapture_declared_view' and security.declared_view_capture_due_v1(v_provider, v_link.url, p_year) then
      v_action := 'recapture_declared_view';
    end if;
    if v_action = 'queue_read' and v_current then v_action := 'closed'; v_class := coalesce(v_class, 'not_published_for_year'); end if;  -- s2185 T19  -- read on the intended build already: recorded, not read again
    if v_action = 'resolve' then v_action := 'closed'; v_class := 'evidence_pending'; end if;  -- filled in another row or year: a person looks
  elsif v_src->>'source' = 'fee_list' then
    -- CF-247 s1938: the university's own fee list names the course and its fee-list step is queued: no capture or read until it has run
    v_action := 'fee_list_wait'; v_class := 'evidence_pending';
    v_reason := 'The university''s ' || p_year || ' fee list (' || coalesce(v_src->>'schedule_key', '') || ') names the course; its fee-list step is queued';
  elsif v_src->>'source' = 'approved_calendar' then
    -- CF-247 s1938: a month or session with no printed year: the approved calendar decision is the next source (no value is made here)
    v_action := 'calendar_decision'; v_class := 'evidence_pending'; v_evidence := v_ev.id;
    v_reason := 'Intakes read with no printed year: an approved ' || p_year || ' calendar decision is needed';
  elsif v_src->>'source' = 'fresh_capture' and v_ev.id is not null and security.declared_view_capture_due_v1(v_provider, v_link.url, p_year) then
    -- CF-247 s1938: the order puts a fresh capture before the stored copy
    v_action := 'recapture_declared_view'; v_class := 'evidence_pending'; v_reason := 'Source order: a fresh capture before the stored copy';
  elsif v_ev.id is null then
    v_action := 'capture_needed'; v_class := 'evidence_pending'; v_reason := 'Own page bound but no stored copy';
  elsif v_ver is null then
    v_action := 'rule_needed'; v_class := 'evidence_pending'; v_reason := 'No qualified or active mapping for the university';
  elsif not v_current then
    v_action := 'queue_read'; v_class := 'evidence_pending'; v_evidence := v_ev.id; v_reason := 'Own page stored, not read on the intended build and mapping for ' || p_year;
  elsif f.field = 'fees' and jsonb_array_length(coalesce(p_lists->'lists', '[]'::jsonb)) > 0 then
    v_action := 'fee_list'; v_class := 'evidence_pending'; v_reason := 'The university''s ' || p_year || ' fee list applies (' || coalesce(p_lists->>'list_keys', '') || ')';
  else
    v_status := case f.d74_field when 'fees' then v_read.output->>'fee_status' when 'intakes' then v_read.output->>'intake_status'
                  when 'english' then case when jsonb_typeof(v_read.output->'ielts') = 'object' then 'read' else 'no_match' end
                  when 'deadline' then case when jsonb_typeof(v_read.output->'closing_date') = 'object' then 'read' else 'no_match' end end;
    if v_status in ('no_fee_pattern', 'no_intake_pattern', 'bad_pattern') then
      v_action := 'rule_needed'; v_class := 'evidence_pending'; v_reason := 'The university''s settings have no working pattern for the field (' || v_status || ')';
    elsif v_status = 'not_international_view' then
      v_action := 'closed'; v_class := 'identity_unresolved'; v_reason := 'The stored page is not the international view';
    elsif v_status = 'no_match' then
      v_action := 'closed'; v_class := 'not_on_this_page'; v_evidence := v_ev.id; v_reason := 'Read on the intended build: the page does not state it';
    elsif v_open.cls is not null and not coalesce(v_open.ours, false) then
      v_action := 'closed'; v_class := v_open.cls; v_reason := 'Reader verdict kept';
    else
      v_action := 'closed'; v_class := coalesce((select c.absence_class from pipeline.course_attribute_coverage c where c.course_id = p_course and c.attribute = p_attribute),
                                                'evidence_pending');
      v_reason := 'Read on the intended build; no governed value for the field yet';
    end if;
  end if;

  if v_action = 'fee_list_wait' then  -- CF-247 s1938: decided again at every run until the list's step has run
    return jsonb_build_object('field', f.field, 'provider_id', v_provider, 'action', v_action, 'class', v_class, 'reason', v_reason, 'evidence_id', null,
      'page_evidence_id', v_ev.id, 'link_url', v_link.url, 'in_list', v_in_list, 'in_finder', v_in_finder, 'fingerprint', 'retry',
      'inputs', jsonb_build_object('link', v_link.url, 'source', v_src, 'list_state', p_lists->>'list_state'));
  end if;
  return jsonb_build_object('field', f.field, 'provider_id', v_provider, 'action', v_action, 'class', v_class, 'reason', v_reason, 'evidence_id', v_evidence,
    'page_evidence_id', v_ev.id, 'link_url', v_link.url, 'in_list', v_in_list, 'in_finder', v_in_finder,
    'fingerprint', md5(concat_ws('|', v_adm::text, v_held::text, coalesce(v_link.id::text, '-'), coalesce(v_link.url, '-'), coalesce(v_ev.content_hash, '-'),
       coalesce(v_read.reader_build, '-'), coalesce(v_read.mv, '-'), (v_read.output is not null)::text, coalesce(v_ver::text, '-'), v_rules,
       coalesce(v_d74.reason, '-'), case when coalesce(v_open.ours, false) then '-' else coalesce(v_open.cls, '-') end,  -- its own row never changes the fingerprint
       coalesce(v_in_list::text, '-'), coalesce(v_in_finder::text, '-'),
       case when f.year_list or v_in_finder is not null then coalesce(p_lists->>'fingerprint', '-') else '-' end)
       || case when v_action = 'recapture_declared_view' then '|declared_view' else '' end
       -- CF-247 s1938: an action chosen by the source order carries its source, so it runs once; decisions the order leaves as before keep
       -- their fingerprint (no re-decision wave at release)
       || case when v_src->>'source' in ('fee_list', 'approved_calendar')
                 or (v_src->>'source' = 'fresh_capture' and v_action = 'recapture_declared_view' and v_ev.id is not null) then '|src:' || (v_src->>'source') else '' end),  -- v7.2 close item 2: its own fingerprint, so it runs
    'inputs', jsonb_build_object('link', v_link.url, 'page_sha256', v_ev.content_hash, 'read_build', v_read.reader_build, 'read_mapping', v_read.mv,
       'mapping_version', v_ver, 'intended_build', v_build, 'd74', v_d74.reason, 'list_state', p_lists->>'list_state', 'finder_state', p_lists->>'finder_state'));
end $function$
;

-- read-back inside the transaction: every replaced definition carries its change
do $post$
begin
  if pg_get_functiondef('security.aer_matrix_machine_exclusions_v1(uuid)'::regprocedure) not like '%''scale_out_of_range''%' then raise exception 's2185 post-check: T08'; end if;
  if pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) not like '%''campus_unproved''%withdrawn_from_this_copy%' then raise exception 's2185 post-check: T14 intakes'; end if;
  if pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure) not like '%''value_withdraw''%' then raise exception 's2185 post-check: T14 fees'; end if;
  if pg_get_functiondef('security.search_refresh_requested_v1()'::regprocedure) not like '%refresh_revision_ack_v1%' then raise exception 's2185 post-check: T17'; end if;
  if pg_get_functiondef('security.fee_readback_v2(uuid)'::regprocedure) not like '%fee_headline_current_v1%' then raise exception 's2185 post-check: T18 (1)'; end if;
  if pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure) not like '%course_under_a_year_v1%' then raise exception 's2185 post-check: T18 (2)'; end if;
  if pg_get_functiondef('security.gap_decide_v1(uuid,text,integer,jsonb)'::regprocedure) not like '%''not_published_for_year''); end if;%' then raise exception 's2185 post-check: T19'; end if;
  if pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure) like '%iso_alpha2=''AU''%'
     or pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure) like '%''currency_code'',''AUD''%'
     or pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure) like '%''AUD''%' then raise exception 's2185 post-check: T20 literal left'; end if;
  if not exists (select from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'entry.scale_max' and value = '[]'::jsonb) then raise exception 's2185 post-check: entry.scale_max'; end if;
end $post$;
