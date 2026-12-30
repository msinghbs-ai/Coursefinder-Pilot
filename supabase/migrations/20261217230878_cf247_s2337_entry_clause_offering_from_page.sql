-- CF-247 s2337 EntryClause-OfferingFromPage (COORD-S1 release 554 section 4, under the Platform Admin's delegation of 26 December 2026; author lane S1-Build-3; design S1-Build-2, 31 December 00:54; S1-Build
-- numbers, merges and deploys). Database only. Generic engine: no university, course, address or phrase is written here.
--   The writer of a course's entry wording holds a course unless a fee, start or English row read from the course's own page shows the international view. A page that says in its own words that the course is open to
--   international students, and prints no such row, is held for ever. And it holds a course as "online only" on loose words anywhere on the page, a menu link or a help sentence.
--   (1) rule key aer.international_offer_patterns: per university, its own words for "open to international students". No row: everything answers as before.
--   (2) security.page_offer_words_v1(university, copy): the words of the newest signed page text that such a pattern matches; null when the university's own not_offered words stand on the page, when the page cannot be
--       checked for them, or when a pattern is not valid.
--   (3) security.course_online_only_v1(course, copies): online only when every signed delivery row of the course's copies, made with the university's own delivery wording, says online, or when our own record does.
--   (4) security.course_entry_clause_submit_v1 takes (2) beside the rows it takes today, and (3) in place of the loose words. The row and the preview say which words proved the offering.
--   The key is its own and not the international= entries of all.audience_patterns: those say whose a printed date or amount is, one university's are loose words that also stand on pages closed to
--   international students, and another entry there would change how fees and starts are read.
-- Every other check of the writer stays. Consumer API: untouched (G3). Nothing dropped or deleted. No job. No rule row, only the key. No temporary objects. Spend: none.
-- Replaces: security.course_entry_clause_submit_v1 (five exact replacements, each found once in the live definition; s2331 also changes it, so its text is checked at the places and not as a whole. s2331 checks the
--   whole text and goes first)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2337-entry-clause-offering-from-page-contract.spec.mjs; rolled-back database test supabase/tests/s2337_entry_clause_offering_from_page.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.page_offer_words_v1(uuid,uuid)') is not null or exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'international_offer_patterns') then
    raise exception 's2337 pre-flight: the function or the rule key already exists'; end if;
  perform set_config('s2337.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'international_offer_patterns', 'Words that say a course is open to international students',
   'Per university: patterns for the whole statement its course pages print when a course is open to international students (the label and its answer, not the label alone). They prove the offering for the course''s entry wording when the page prints no fee, start or English row of its own. A page with the university''s own not_offered words is never opened by them. No row: only such rows prove it.',
   'regex_list', null, 1, 'patterns', 'security.page_offer_words_v1 (entry wording, s2337)', true, 95, 'CF-247 s2337 (COORD-S1 release 554)');

create function security.page_offer_words_v1(p_provider uuid, p_evidence uuid)
returns text
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2337: the page's own words that the course is open to international students, or null
declare v_list jsonb := security.reader_rule_v1(p_provider, 'aer', 'international_offer_patterns', null); v_text text; v_re text; v_m text[];
begin
  if p_evidence is null or jsonb_typeof(v_list) is distinct from 'array' then return null; end if;
  if security.page_audience_outcome_v1(p_provider, p_evidence) is not null then return null; end if;  -- the university's own words close it, or it cannot be checked for them
  select r.output->>'text' into v_text from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id and e.content_hash = r.evidence_sha256
   where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok' and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
     and exists (select 1 from pipeline.reader_job_items i where i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route and i.status = 'ok' and i.result_reader_version = r.reader_version and i.fenced)
     and exists (select 1 from pipeline.reader_build_confirmations b where b.build = r.reader_build)
   order by r.recorded_at desc, r.reader_version desc limit 1;
  if v_text is null then return null; end if;
  for v_re in select btrim(x) from jsonb_array_elements_text(v_list) x where btrim(x) <> '' loop
    begin
      v_m := regexp_match(v_text, '(' || v_re || ')', 'i');
    exception when others then return null;  -- a pattern that is not valid proves nothing
    end;
    if v_m is not null and btrim(v_m[1]) <> '' then return left(regexp_replace(btrim(v_m[1]), '[[:space:]]+', ' ', 'g'), 200); end if;  -- fixed: display width in the receipt
  end loop;
  return null;
end $function$;
comment on function security.page_offer_words_v1(uuid, uuid) is 'CF-247 s2337: the words of a university''s own rule (aer.international_offer_patterns) with which a stored page says that its course is open to international students; null when not said, closed by not_offered words, or not checkable.';

create function security.course_online_only_v1(p_course uuid, p_copies uuid[])
returns boolean
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2337: loose words on a page say nothing; a signed delivery row, made with the university's own delivery wording, or our own record does
  with d as (
    select x->>'value' v from unnest(p_copies) k(id) join pipeline.evidence_artifacts a on a.id = k.id
      cross join lateral (select r.output from pipeline.reader_job_results r where r.evidence_id = a.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = a.content_hash
                             and jsonb_path_exists(r.output, '$.d74_proof.rows[*] ? (@.field == "delivery" && @.checks.quote_on_page == true)') order by r.recorded_at desc limit 1) t
      cross join lateral jsonb_array_elements(t.output#>'{d74_proof,rows}') x
     where x->>'field' = 'delivery' and x#>>'{checks,quote_on_page}' = 'true')
  select coalesce((select bool_and(d.v = 'online') from d), false) or exists (select 1 from catalogue.courses c where c.id = p_course and c.delivery_mode = 'online')
$function$;
comment on function security.course_online_only_v1(uuid, uuid[]) is 'CF-247 s2337: whether a course is offered online only, by the signed delivery rows of its copies or by our own record; never by loose words.';
revoke all on function security.page_offer_words_v1(uuid, uuid), security.course_online_only_v1(uuid, uuid[]) from public, anon, authenticated;

do $edit$
declare d text := pg_get_functiondef('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure); i integer; j integer; x record;
begin
  -- the loose words of the page, taken out whole
  i := position('  select exists (select 1 from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id' || chr(10) ||
                '                  where r.evidence_id in (e.id, v_bound_ev) and r.route = ''fields_v1'' and r.status = ''ok'' and r.evidence_sha256 is not distinct from a.content_hash' in d);
  j := position('    into v_online_only;' || chr(10) in d);
  if i = 0 or j <= i or j - i > 1600 then raise exception 's2337: the online-only question is not found in the writer'; end if;  -- fixed: the length of the statement taken out
  d := left(d, i - 1) || '  v_online_only := security.course_online_only_v1(c.id, array[e.id, v_bound_ev]);  -- CF-247 s2337' || chr(10) || substr(d, j + length('    into v_online_only;' || chr(10)));
  for x in select * from (values
    ($a$  v_aud constant text := 'international'; v_apart int;$a$, $b$  v_words text;  -- CF-247 s2337: the page's own words that prove the offering
  v_aud constant text := 'international'; v_apart int;$b$),
    ($a$(@.international_view == true)')) into v_intl;
$a$, $b$(@.international_view == true)')) into v_intl;
  if not v_intl then  -- CF-247 s2337: or the page says so in the university's own words
    v_words := coalesce(security.page_offer_words_v1(c.provider_id, e.id), security.page_offer_words_v1(c.provider_id, v_bound_ev)); v_intl := v_words is not null;
  end if;
$b$),
    ($a$'international', v_intl, 'online_only', v_online_only, $a$, $b$'international', v_intl, 'offer_words', v_words, 'online_only', v_online_only, $b$),
    ($a$'start', p_start, 'length', p_len, 'bound_evidence_id', v_bound_ev, 'reason', v_reason))
  returning to_jsonb(x) into v_row;$a$, $b$'start', p_start, 'length', p_len, 'bound_evidence_id', v_bound_ev, 'reason', v_reason)
          || case when v_words is null then '{}'::jsonb else jsonb_build_object('offer_words', v_words) end)
  returning to_jsonb(x) into v_row;$b$)) v(a, b) loop
    if (length(d) - length(replace(d, x.a, ''))) / length(x.a) <> 1 then raise exception 's2337: a place in the writer is not found exactly once: %', left(x.a, 80); end if;
    d := replace(d, x.a, x.b);
  end loop;
  execute d;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.page_offer_words_v1', 'L4 admit', 'Entry requirements', 'The words with which a stored page says its course is open to international students', 'active', '{}'::text[], 's2337', 'COORD-S1 release 554'),
  ('function', 'security.course_online_only_v1', 'L4 admit', 'Entry requirements', 'Whether a course is offered online only, by signed delivery rows or our own record', 'active', '{}'::text[], 's2337', 'COORD-S1 release 554')
on conflict do nothing;

do $post$
declare d text := pg_get_functiondef('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure);
begin
  if has_function_privilege('authenticated', 'security.page_offer_words_v1(uuid,uuid)', 'execute') or has_function_privilege('anon', 'security.course_online_only_v1(uuid,uuid[])', 'execute') then raise exception 's2337 read-back: a function is open to a caller without the service role'; end if;
  if d not like '%security.page_offer_words_v1(c.provider_id, v_bound_ev)%' or d not like '%security.course_online_only_v1(c.id, array[e.id, v_bound_ev])%' or d like '%d <> ''online''%' then raise exception 's2337 read-back: the writer'; end if;
  if exists (select 1 from pipeline.reader_rules r where r.field = 'aer' and r.rule_key = 'international_offer_patterns') then raise exception 's2337 read-back: a rule row was set'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2337.cron') then raise exception 's2337 read-back: the active jobs changed'; end if;
end $post$;
