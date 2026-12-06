-- CF-247 s1755 (S2-Build, 7 Dec 2026; COORD-20261207-330 item 2, COORD-20261207-324): dated intakes from a start-date block, and the short month form.
--   Live (07:40): WSU intakes held 100% TARGET_YEAR_UNPROVED. The WSU reads ran with no intake pattern (build 2039 mined NO_PROVEN_BLOCK, saved
--   v5 without intakes), so the reader returned the page title as a named session with no date. The pages print the dates as a summary block:
--   "Next Start Date" then "01 March 2027" and "19 July 2027" on the following lines (166 of 168 bound courses; 71 have no 2027 intake yet).
--   The auto-builder's dated miner accepted only a label with one date on the same line.
--   1. security.mapping_build_derive_v1 (mine_patterns): a start-date label followed by one or more printed dates of the edition, on the same line or
--      the next lines, proven on at least mapping.pattern_min_hits distinct courses. It writes one dated pattern per block position (1 to the most
--      dates seen, at most mapping.intake_block_max_dates), each anchored on the label, so every quote carries the label and its date. It only
--      fills a mapping with no intake patterns (mapping_fill_missing_v1); the same-line miner keeps precedence.
--   2. security.d74_intake_proofs_v1: DATE_NOT_IN_QUOTE also accepts the short month form ("22 Feb, 2027", day, month and year all printed). UQ
--      held 480 rows on it; every one is for a course that already has its 2027 intake.
--   Deakin (named trimesters, Rule B calendar), Adelaide and VU (binding) hold for other reasons; nothing here changes them.
-- Replaces: security.mapping_build_derive_v1 (md5 67fbecaa…) and security.d74_intake_proofs_v1 (md5 ec5a3f78…), one exact insertion each.
-- Retires: nothing.
-- One setting (mapping.intake_block_max_dates). No table, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.mapping_build_derive_v1(bigint,text)'::regprocedure)) not like '67fbecaa%' then raise exception 's1755 pre-check: mapping build derive'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like 'ec5a3f78%' then raise exception 's1755 pre-check: d74 intake proofs'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mapping.intake_block_max_dates', 'Mapping build: dates read from one start-date block',
   'When course pages print a start-date label followed by several dates, the mapping build writes one dated pattern per position, up to this many.',
   'number', to_jsonb(4), 1, 12, 'dates', 9165, 'Workflow', 'security.mapping_build_derive_v1 mine_patterns (s1755)', 'CF-247 s1755 (COORD-20261207-330)')
on conflict do nothing;

do $p$
declare d text := pg_get_functiondef('security.mapping_build_derive_v1(bigint,text)'::regprocedure);
  o text := E'\n   with starts as (\n';
  n text := $n$
   -- s1755: a start-date label followed by one or more printed dates of the edition, on its line or the next lines; one pattern per position
   with blocks as (
     select t.course_id,t.evidence_id,t.sha,hit[1] label,hit[2] dates from security.mapping_build_text_v1(p_gap) t
     cross join lateral regexp_matches(t.body,'(next start dates?|course start dates?|start dates?|course starts?|intake dates?|commencement dates?)[:[:space:]]+((?:[0-9]{1,2} (?:January|February|March|April|May|June|July|August|September|October|November|December) '||b.edition||'(?![0-9])[[:space:]]*)+)','gi') hit
   ), counted as (
     select course_id,evidence_id,sha,lower(label) label,(select count(*) from regexp_matches(dates,'[0-9]{1,2} [A-Za-z]+ [0-9]{4}','g'))::int k from blocks
   ) select label,count(distinct course_id) courses,least(max(k),security.pipeline_num_v1('mapping.intake_block_max_dates',4)::int) k,
       jsonb_agg(distinct jsonb_build_object('id',evidence_id,'sha256',sha)) proofs into candidate
     from counted group by label having count(distinct course_id)>=min_courses order by count(distinct course_id) desc,label limit 1;
   if found and candidate.k>=1 then
     select jsonb_agg(jsonb_build_object('kind','dated','re',security.mapping_build_regex_literal_v1(candidate.label)||'[:\s]+'
       ||repeat('(?:[0-9]{1,2} (?:January|February|March|April|May|June|July|August|September|October|November|December) {year}\s+)',g-1)
       ||'(?<day>[0-9]{1,2}) (?<month>January|February|March|April|May|June|July|August|September|October|November|December) (?<year>{year})\b') order by g)
       into picked from generate_series(1,candidate.k) g;
     fragments:=security.mapping_fill_missing_v1(fragments,jsonb_build_object('patterns',jsonb_build_object('intakes',picked)));
     evidence:=evidence||candidate.proofs;
   end if;
   with starts as (
$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1755: derive anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;

do $p$
declare d text := pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure);
  o text := $o$        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'FMMonth FMDD, YYYY')),false))$o$;
  n text := $n$        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'FMMonth FMDD, YYYY')),false)
        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'FMDD Mon YYYY')),false)
        or coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,'DD Mon YYYY')),false))$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1755: date-form anchor not found once'; end if;
  execute replace(d, o, n);
end $p$;
