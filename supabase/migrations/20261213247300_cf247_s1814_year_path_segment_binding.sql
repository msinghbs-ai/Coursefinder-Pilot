-- CF-247 s1814 (S2-Dev-B, 8 Dec 2026; COORD-20261208-427 item 13; Platform Admin "Yes to all", 8 Dec 2026 09:24): SCU's handbook prints a
--   course a year at a time (https://handbook.scu.edu.au/study/courses/bachelor-of-business-3007255/2027) while its official link names
--   another year (.../2024). security.d74_same_course_page_v1 never loosens the path, so none of SCU's 77 stored 2027 course pages binds;
--   67 of them are the same course page as an official link but for the year segment.
--   New reader rule all.path_year_segment (enum: exact | ignored; global exact, today's behaviour). When a provider's rule is ignored, a last
--   path segment that is a year (/2027) is set aside on both the official link and the page before they are compared; the rest of the path
--   and the query still match exactly. The year itself is still proved by the field checks (TARGET_YEAR_UNPROVED). SCU's provider rule is
--   set to ignored through security.reader_rule_apply_v1 (logged with the reverse). One guarded in-place edit (two anchors, live body md5
--   checked first).
-- Replaces: security.d74_same_course_page_v1 as live on 8 Dec 2026 (body md5 1cf6dd03b4752dc4a59fd87d64141796).
-- Retires: nothing.
-- G1: no job. G2: the behaviour is a reader rule (Settings › Toolsets & limits › Reader rules). G3: no consumer object. Nothing dropped or
-- deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'path_year_segment', 'Course page year in the path',
   'exact: the page must have the official link''s path exactly. ignored: a last path segment that is a year (for example /2027) is set aside on both before they are compared; the rest must match.',
   'enum', '["exact", "ignored"]'::jsonb, 1, 'choice', 'security.d74_same_course_page_v1', true, 51, 'CF-247 s1814')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'path_year_segment', '"exact"'::jsonb, 's1814 seed: today''s behaviour (the path is matched exactly)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'path_year_segment' and r.state = 'active');

do $m$
declare
  d text;
  a1_old constant text := $o$  ), canon as ($o$;
  a1_new constant text := $o$  ), yr as (
    -- s1814 (item 13): the reader rule all.path_year_segment (exact, or ignored for a year-at-a-time handbook)
    select coalesce(security.reader_rule_v1(p_provider, 'all', 'path_year_segment', to_jsonb('exact'::text)) #>> '{}', 'exact') y
  ), canon as ($o$;
  a2_old constant text := $o$           regexp_replace(regexp_replace(lower(split_part(split_part(x.u, '#', 1), '?', 1)), '^https?://(www[.])?', 'https://'), '/+$', '') path,$o$;
  a2_new constant text := $o$           (select case when yr.y = 'ignored' then regexp_replace(b.p, '/20[0-9]{2}$', '') else b.p end  -- fixed: a year path segment is four digits
              from yr, (select regexp_replace(regexp_replace(lower(split_part(split_part(x.u, '#', 1), '?', 1)), '^https?://(www[.])?', 'https://'), '/+$', '') p) b) path,$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_same_course_page_v1(uuid,text,text)'::regprocedure) <> '1cf6dd03b4752dc4a59fd87d64141796' then
    raise exception 'pre-check: d74_same_course_page_v1 changed';
  end if;
  d := pg_get_functiondef('security.d74_same_course_page_v1(uuid,text,text)'::regprocedure);
  if (length(d) - length(replace(d, a1_old, ''))) / length(a1_old) <> 1 then raise exception 'edit a1: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, a2_old, ''))) / length(a2_old) <> 1 then raise exception 'edit a2: anchor not found exactly once'; end if;
  execute replace(replace(d, a1_old, a1_new), a2_old, a2_new);
  if position('all.path_year_segment' in (select prosrc from pg_proc where oid = 'security.d74_same_course_page_v1(uuid,text,text)'::regprocedure)) = 0 then
    raise exception 'post-check: the s1814 edit is not in the live body';
  end if;
end $m$;

-- SCU (item 13), then read back: an exact page still binds, a year variant binds, another course does not
do $scu$
declare scu constant uuid := 'f30cd2cd-01fc-458e-a061-b7aa5faa8a00';
begin
  if exists (select 1 from catalogue.providers p where p.id = scu) then
    perform security.reader_rule_apply_v1('provider', scu, 'all', 'path_year_segment', '"ignored"'::jsonb,
      'COORD-20261208-427 item 13: SCU handbook prints a course a year at a time (/2027); its official links name other years', null);
    if not security.d74_same_course_page_v1(scu, 'https://handbook.scu.edu.au/study/courses/bachelor-of-business-3007255/2024', 'https://handbook.scu.edu.au/study/courses/bachelor-of-business-3007255/2027')
       or not security.d74_same_course_page_v1(scu, 'https://handbook.scu.edu.au/study/courses/bachelor-of-business-3007255/2027', 'https://handbook.scu.edu.au/study/courses/bachelor-of-business-3007255/2027')
       or security.d74_same_course_page_v1(scu, 'https://handbook.scu.edu.au/study/courses/bachelor-of-business-3007255/2024', 'https://handbook.scu.edu.au/study/courses/bachelor-of-education-3007002/2027')
       or security.d74_same_course_page_v1('f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6', 'https://www.cqu.edu.au/courses/x/2024', 'https://www.cqu.edu.au/courses/x/2027') then
      raise exception 'post-check: year-in-path binding is not as designed';
    end if;
  end if;
end $scu$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('setting', 'reader_rules.all.path_year_segment', 'L4 admit', 'Admission', 'Reader rule: whether a year path segment is set aside when a course page is bound to its official link', 'active', 's1814', 'COORD-20261208-427 item 13')
on conflict do nothing;
