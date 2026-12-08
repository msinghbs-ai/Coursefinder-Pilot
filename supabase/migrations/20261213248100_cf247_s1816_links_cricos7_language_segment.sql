-- CF-247 s1816 (S2-Dev-B, 8 Dec 2026; COORD-20261208-435 items 1 and 2, TESTSET-LINKS; Platform Admin "Yes to all", 8 Dec 2026 09:24):
--   1. Seven-digit CRICOS codes (VU 0101340, Federation 0100900, CQU 0100975; 1,067 courses, 745 bound pages) were never proven: every
--      database CRICOS test was the literal ^[0-9]{6}[A-Z]$. New reader rule all.cricos_code_patterns (regex_list, global
--      ["^[0-9]{6}[A-Za-z]$", "^[0-9]{7}$"]) and security.cricos_code_ok_v1(provider, code). It replaces the literal in
--      security.course_page_rebind_v1, security.d74_official_link_recheck_identity_v1, public.svc_ondemand_admit_v1,
--      security.admin_course_page_fast and security.mapping_build_derive_v1 (which also builds the CRICOS pattern it writes into a draft
--      mapping from the rule). The fields_v1 reader's cricos_codes still reads six digits and a letter: that is a reader build, told to COORD
--      before any deploy. AER v2's heading conflict check (security.aer_v2_identity_settle_check_v1) is left as it is.
--   2. D41 refused CQU's handbook /he/ (Higher Education) as Hebrew. New reader rule all.language_path_segments (enum: when_site_uses_them,
--      always, never; global when_site_uses_them) and security.language_segment_counts_v1(provider, host). A first path segment that is a
--      bare language code (/he/, /fr/) now counts as a language only when the rule is always, or when it is when_site_uses_them and the
--      provider's bound course pages on that host show an English language segment (/en/, /en-au/). A segment with a region (/zh-cn/,
--      /pt_br/) still counts as before, and a language query parameter still refuses.
--   Guarded in-place edits (each live body md5 checked first).
-- Replaces: security.course_page_rebind_v1, security.d74_official_link_recheck_identity_v1, public.svc_ondemand_admit_v1,
--   security.admin_course_page_fast, security.mapping_build_derive_v1 and security.ondemand_page_capture_v2 as live on 8 Dec 2026.
-- Retires: nothing.
-- G1: no job. G2: both behaviours are reader rules (Settings › Toolsets & limits › Reader rules). G3: no consumer object. Nothing dropped
-- or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'cricos_code_patterns', 'CRICOS code forms',
   'The forms a CRICOS course code may take, as full regular expressions. A code is proven only when it has one of these forms.',
   'regex_list', null, 1, 'patterns',
   'security.cricos_code_ok_v1 (course_page_rebind_v1, d74_official_link_recheck_identity_v1, svc_ondemand_admit_v1, admin_course_page_fast, mapping_build_derive_v1)',
   true, 52, 'CF-247 s1816'),
  ('all', 'language_path_segments', 'Language path segments',
   'when_site_uses_them: a bare first path segment such as /he/ is a language only when the provider''s bound pages on that host show /en/ or /en-xx/. always: it is a language. never: it is not. A segment with a region (/zh-cn/) is always a language.',
   'enum', '["when_site_uses_them", "always", "never"]'::jsonb, 1, 'choice', 'security.language_segment_counts_v1 (ondemand_page_capture_v2, D41)', true, 53, 'CF-247 s1816')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'cricos_code_patterns', '["^[0-9]{6}[A-Za-z]$", "^[0-9]{7}$"]'::jsonb, 's1816 seed: six digits and a letter, or the seven-digit codes now issued', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'cricos_code_patterns' and r.state = 'active');
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'all', 'language_path_segments', '"when_site_uses_them"'::jsonb, 's1816 seed: a bare first segment is a language only when the site uses language segments', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'all' and r.rule_key = 'language_path_segments' and r.state = 'active');

create or replace function security.cricos_code_ok_v1(p_provider uuid, p_code text)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select coalesce(btrim(p_code), '') <> '' and exists (
    select 1 from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'all', 'cricos_code_patterns', null), '[]'::jsonb)) x
     where upper(btrim(p_code)) ~ x)
$function$;
comment on function security.cricos_code_ok_v1(uuid, text) is
  'CF-247 s1816 (COORD-20261208-435 item 1): true when the code has one of the CRICOS forms of reader rule all.cricos_code_patterns (six digits and a letter, or seven digits).';
revoke all on function security.cricos_code_ok_v1(uuid, text) from public, anon;
grant execute on function security.cricos_code_ok_v1(uuid, text) to authenticated, service_role;

create or replace function security.cricos_code_alternation_v1(p_provider uuid)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  -- the rule's forms without their anchors, joined for a pattern that finds a code inside text
  select string_agg(regexp_replace(regexp_replace(x, '^\^', ''), '\$$', ''), '|' order by o)
    from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'all', 'cricos_code_patterns', null), '[]'::jsonb)) with ordinality t(x, o)
$function$;
comment on function security.cricos_code_alternation_v1(uuid) is
  'CF-247 s1816: the CRICOS forms of reader rule all.cricos_code_patterns without anchors, joined with |, for a pattern that finds a code in text.';
revoke all on function security.cricos_code_alternation_v1(uuid) from public, anon, authenticated;

create or replace function security.language_segment_counts_v1(p_provider uuid, p_host text)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  select case coalesce(security.reader_rule_v1(p_provider, 'all', 'language_path_segments', to_jsonb('when_site_uses_them'::text)) #>> '{}', 'when_site_uses_them')
    when 'always' then true
    when 'never' then false
    else exists (select 1 from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id
                  where c.provider_id = p_provider and g.url is not null
                    and lower(g.url) ~ ('^https?://(www[.])?' || regexp_replace(regexp_replace(lower(coalesce(p_host, '')), '^www[.]', ''), '([.])', '\\\1', 'g') || '/en([-_][a-z]{2})?/'))  -- fixed: an English language segment
  end
$function$;
comment on function security.language_segment_counts_v1(uuid, text) is
  'CF-247 s1816 (COORD-20261208-435 item 2): whether a bare first path segment (/he/) counts as a language on this host: reader rule all.language_path_segments, and for when_site_uses_them the provider''s bound pages on the host show /en/ or /en-xx/.';
revoke all on function security.language_segment_counts_v1(uuid, text) from public, anon, authenticated;

do $m$
declare
  d text;
  r1_old constant text := $o$  if v_ev is not null and v_code ~ '^[0-9]{6}[A-Z]$'$o$;
  r1_new constant text := $o$  if v_ev is not null and security.cricos_code_ok_v1(v_pid, v_code)  -- s1816: the CRICOS forms are a reader rule (seven digits too)$o$;
  r2_old constant text := $o$    and upper(btrim(cr.registration_code))~'^[0-9]{6}[A-Z]$'$o$;
  r2_new constant text := $o$    and security.cricos_code_ok_v1(p_provider, cr.registration_code)  -- s1816: the CRICOS forms are a reader rule$o$;
  r3_old constant text := $o$   where upper(x->>'page_code') ~ '^[0-9]{6}[A-Z]$' and upper(x->>'page_code') = upper(c.course_code)$o$;
  r3_new constant text := $o$   where security.cricos_code_ok_v1(r.provider_id, x->>'page_code') and upper(x->>'page_code') = upper(c.course_code)  -- s1816: the CRICOS forms are a reader rule$o$;
  r4_old constant text := $o$  elsif v_q is not null and v_q ~ '^[0-9]{6}[A-Za-z]$' then$o$;
  r4_new constant text := $o$  elsif v_q is not null and security.cricos_code_ok_v1(null, v_q) then  -- s1816: the CRICOS forms are a reader rule$o$;
  r5_old constant text := $o$         where c.course_code~'^[0-9]{6}[A-Za-z]$' and t.body~*('CRICOS[[:space:]]+(course[[:space:]]+)?code[:[:space:]]+'||c.course_code||'([^[:alnum:]]|$)'))>=min_courses then$o$;
  r5_new constant text := $o$         where security.cricos_code_ok_v1(b.provider_id, c.course_code) and t.body~*('CRICOS[[:space:]]+(course[[:space:]]+)?code[:[:space:]]+'||c.course_code||'([^[:alnum:]]|$)'))>=min_courses then  -- s1816$o$;
  r6_old constant text := $o$'CRICOS\s+(?:course\s+)?code[:\s]+([0-9]{6}[A-Za-z])\b'$o$;
  r6_new constant text := $o$'CRICOS\s+(?:course\s+)?code[:\s]+(' || security.cricos_code_alternation_v1(b.provider_id) || ')\b'$o$;
  r7_old constant text := $o$       and (s.n = 1 or s.seg ~ '[-_]')$o$;
  r7_new constant text := $o$       and (s.seg ~ '[-_]' or s.n = 1 and security.language_segment_counts_v1(p_provider, v_host))  -- s1816 (COORD-435 item 2): a bare first segment is a language only by the reader rule$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure) <> '74aa753714aa5b1c00fe2751288c08b3' then raise exception 'pre-check: course_page_rebind_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_official_link_recheck_identity_v1(uuid,uuid,uuid,text,text,text)'::regprocedure) <> '3aed665fc27b95edcafa48145ec51f3b' then raise exception 'pre-check: d74_official_link_recheck_identity_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_admit_v1(uuid,text,jsonb,uuid,numeric,jsonb)'::regprocedure) <> '0ec75eb33805f2ce1e9b7cc79314b775' then raise exception 'pre-check: svc_ondemand_admit_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admin_course_page_fast(jsonb)'::regprocedure) <> 'e465843d365b45a603be6a09dd9f980c' then raise exception 'pre-check: admin_course_page_fast changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.mapping_build_derive_v1(bigint,text)'::regprocedure) <> 'd03407415f9436703b86b7952f559920' then raise exception 'pre-check: mapping_build_derive_v1 changed'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure) <> 'a3d482997825686b110eabf55a23a6f1' then raise exception 'pre-check: ondemand_page_capture_v2 changed'; end if;

  d := pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure);
  if (length(d) - length(replace(d, r1_old, ''))) / length(r1_old) <> 1 then raise exception 'edit r1: anchor not found exactly once'; end if;
  execute replace(d, r1_old, r1_new);
  d := pg_get_functiondef('security.d74_official_link_recheck_identity_v1(uuid,uuid,uuid,text,text,text)'::regprocedure);
  if (length(d) - length(replace(d, r2_old, ''))) / length(r2_old) <> 1 then raise exception 'edit r2: anchor not found exactly once'; end if;
  execute replace(d, r2_old, r2_new);
  d := pg_get_functiondef('public.svc_ondemand_admit_v1(uuid,text,jsonb,uuid,numeric,jsonb)'::regprocedure);
  if (length(d) - length(replace(d, r3_old, ''))) / length(r3_old) <> 1 then raise exception 'edit r3: anchor not found exactly once'; end if;
  execute replace(d, r3_old, r3_new);
  d := pg_get_functiondef('security.admin_course_page_fast(jsonb)'::regprocedure);
  if (length(d) - length(replace(d, r4_old, ''))) / length(r4_old) <> 1 then raise exception 'edit r4: anchor not found exactly once'; end if;
  execute replace(d, r4_old, r4_new);
  d := pg_get_functiondef('security.mapping_build_derive_v1(bigint,text)'::regprocedure);
  if (length(d) - length(replace(d, r5_old, ''))) / length(r5_old) <> 1 then raise exception 'edit r5: anchor not found exactly once'; end if;
  if (length(d) - length(replace(d, r6_old, ''))) / length(r6_old) <> 1 then raise exception 'edit r6: anchor not found exactly once'; end if;
  execute replace(replace(d, r5_old, r5_new), r6_old, r6_new);
  d := pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure);
  if (length(d) - length(replace(d, r7_old, ''))) / length(r7_old) <> 1 then raise exception 'edit r7: anchor not found exactly once'; end if;
  execute replace(d, r7_old, r7_new);

  if position('security.cricos_code_ok_v1(v_pid, v_code)' in (select prosrc from pg_proc where oid = 'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) = 0
     or position('security.cricos_code_ok_v1(p_provider, cr.registration_code)' in (select prosrc from pg_proc where oid = 'security.d74_official_link_recheck_identity_v1(uuid,uuid,uuid,text,text,text)'::regprocedure)) = 0
     or position('security.cricos_code_ok_v1(r.provider_id' in (select prosrc from pg_proc where oid = 'public.svc_ondemand_admit_v1(uuid,text,jsonb,uuid,numeric,jsonb)'::regprocedure)) = 0
     or position('security.cricos_code_ok_v1(null, v_q)' in (select prosrc from pg_proc where oid = 'security.admin_course_page_fast(jsonb)'::regprocedure)) = 0
     or position('security.cricos_code_alternation_v1(b.provider_id)' in (select prosrc from pg_proc where oid = 'security.mapping_build_derive_v1(bigint,text)'::regprocedure)) = 0
     or position('security.language_segment_counts_v1(p_provider, v_host)' in (select prosrc from pg_proc where oid = 'security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)) = 0 then
    raise exception 'post-check: an s1816 edit is not in the live body';
  end if;
  -- read back: both forms prove, other forms do not; CQU /he/ is not a language, a region segment still is
  if not security.cricos_code_ok_v1(null, '0101340') or not security.cricos_code_ok_v1(null, '085260K') or security.cricos_code_ok_v1(null, '12345')
     or security.cricos_code_ok_v1(null, '01013400') or security.cricos_code_ok_v1(null, 'ABC1234') then
    raise exception 'post-check: CRICOS forms are not as designed';
  end if;
  if security.language_segment_counts_v1('f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6', 'handbook.cqu.edu.au') then
    raise exception 'post-check: CQU handbook /he/ would still count as a language';
  end if;
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.cricos_code_ok_v1', 'L4 admit', 'Admission', 'Whether a code has a CRICOS form of reader rule all.cricos_code_patterns (six digits and a letter, or seven digits)', 'active', 's1816', 'COORD-20261208-435 item 1'),
  ('function', 'security.cricos_code_alternation_v1', 'L4 admit', 'Admission', 'The CRICOS forms without anchors, for a pattern that finds a code in text', 'active', 's1816', 'COORD-20261208-435 item 1'),
  ('function', 'security.language_segment_counts_v1', 'L4 admit', 'Admission', 'Whether a bare first path segment counts as a language on a host (reader rule all.language_path_segments)', 'active', 's1816', 'COORD-20261208-435 item 2')
on conflict do nothing;
