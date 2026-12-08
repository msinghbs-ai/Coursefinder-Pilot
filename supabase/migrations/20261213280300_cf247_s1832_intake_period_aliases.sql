-- CF-247 s1832 (S1-Build, 8 Dec 2026; COORD-20261208-451 and -453): a provider reader rule intakes.period_aliases. It names a phrase a course
--   page prints for an intake period beside the label the university's approved calendar records for it. Each pair is written
--   "page phrase=calendar label" and matched both ways, exactly (case and repeated spaces ignored). Default empty: today's behaviour.
--   - UWA: "beginning of year=semester 1", "mid-year=semester 2" (40 rows refused RULE_B_PERIOD_NOT_IN_QUOTE, job 553ea1d5).
--   - Federation: "semester 1=semester one".
--   - Murdoch: "semester 1=s1".
--   security.d74_rule_b_v1 accepts the period when it, or one of its aliases, is printed in the quote (UWA prints "Beginning of year" for
--   Semester 1), and looks the start up in the approved calendar under the period or its aliases (Federation records "semester one"). The year still comes from the approved calendar decision, and the date from Rule B:
--   one start, the same date. A phrase that reaches two different starts stays RULE_B_AMBIGUOUS_START.
--   The values are set per provider as configuration (security.reader_rule_set_v1), and the global value is shown on Settings ›
--   Toolsets & limits › Reader rules. security.reader_rule_check_v1 refuses a pair without exactly one "=", or with an empty side.
-- Replaces: security.d74_rule_b_v1 as live on 8 Dec 2026 (prosrc md5 407c63081fff18398319bb0b2300a0eb);
--   security.reader_rule_check_v1 as live on 8 Dec 2026 (prosrc md5 4d70a8d38e7acb4ab75045d100b052b5).
-- Retires: nothing.
-- G1: no job. G2: the aliases are a reader rule with a label, unit and used_by. G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('intakes', 'period_aliases', 'Intake period phrases and their calendar labels',
   'Pairs written "page phrase=calendar label" (for example "beginning of year=semester 1"). Rule B accepts a start whose period the course page prints as either side, when the approved calendar records it under the other. Exact phrases only (case and repeated spaces ignored); both ways. Set per university; empty by default.',
   'text_list', null, 0, 'pairs', 'security.d74_rule_b_v1', true, 25, 'CF-247 s1832')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'intakes', 'period_aliases', '[]'::jsonb, 's1832 seed: no aliases (today''s behaviour)', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'intakes' and r.rule_key = 'period_aliases' and r.state = 'active');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, 'list', r.value, null, null, k.unit, k.sort, 'CF-247 s1832 seed', 'Intakes', k.used_by
  from pipeline.reader_rule_keys k
  join pipeline.reader_rules r on r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'
 where k.field = 'intakes' and k.rule_key = 'period_aliases'
on conflict (toolset_key, key) do nothing;
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('setting', 'reader_rules.intakes.period_aliases', 'L4 admit', 'Intakes', 'Reader rule: printed intake period phrases and the calendar labels Rule B matches them to', 'active', 's1832', 'COORD-20261208-451, -453')
on conflict do nothing;

do $m$
declare
  d text;
  -- the check: a pair is "page phrase=calendar label", one "=", neither side empty
  c1_old constant text := $o$  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'date_formats' then$o$;
  c1_new constant text := $o$  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'period_aliases' then  -- s1832
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if array_length(string_to_array(x, '='), 1) <> 2 or btrim(split_part(x, '=', 1)) = '' or btrim(split_part(x, '=', 2)) = '' then
        raise exception '%.%: % must be written "page phrase=calendar label"', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'date_formats' then$o$;
  -- Rule B: the calendar labels a printed period may match (itself, and its aliases both ways)
  b1_old constant text := $o$  v_sources jsonb;
begin$o$;
  b1_new constant text := $o$  v_sources jsonb;
  v_labels text[];  -- s1832
begin$o$;
  b2_old constant text := $o$  if not v_printed then return jsonb_build_object('reason', 'RULE_B_PERIOD_NOT_IN_QUOTE'); end if;$o$;
  b2_new constant text := $o$  -- s1832 (COORD-20261208-451, -453): the provider's intakes.period_aliases, "page phrase=calendar label", matched both ways and exactly.
  -- The period, or one of its aliases, must be printed in the quote; the calendar is looked up under the period or its aliases.
  select array_agg(distinct l) into v_labels from (
    select v_period l
    union all
    select case when a.p = v_period then a.c when a.c = v_period then a.p end
      from (select lower(regexp_replace(btrim(split_part(x, '=', 1)), '\s+', ' ', 'g')) p, lower(regexp_replace(btrim(split_part(x, '=', 2)), '\s+', ' ', 'g')) c
              from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', '[]'::jsonb)) = 'array'
                                                  then security.reader_rule_v1(p_provider, 'intakes', 'period_aliases', '[]'::jsonb) else '[]'::jsonb end) x) a
     where v_period <> '' and (a.p = v_period or a.c = v_period)) z
   where l is not null and l <> '';
  if not v_printed and not v_month and cardinality(v_labels) > 1 then
    v_printed := exists (select 1 from unnest(v_labels) l
                          where v_quote ~ ('(^|[^0-9a-z])' || regexp_replace(l, '([^a-z0-9 ])', '\\\1', 'g') || '([^0-9a-z]|$)'));
  end if;
  if not v_printed then return jsonb_build_object('reason', 'RULE_B_PERIOD_NOT_IN_QUOTE'); end if;$o$;
  b3_old constant text := $o$     where case when v_month then extract(month from cal.dt) = extract(month from p_date) and (v_period = '' or cal.per = v_period)
                else cal.per = v_period end)$o$;
  b3_new constant text := $o$     where case when v_month then extract(month from cal.dt) = extract(month from p_date) and (v_period = '' or cal.per = any (v_labels))
                else cal.per = any (v_labels) end)  -- s1832: the period or its alias$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_rule_check_v1'::regproc) <> '4d70a8d38e7acb4ab75045d100b052b5' then
    raise exception 's1832 pre-check: reader_rule_check_v1 changed';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_rule_b_v1'::regproc) <> '407c63081fff18398319bb0b2300a0eb' then
    raise exception 's1832 pre-check: d74_rule_b_v1 changed';
  end if;
  d := pg_get_functiondef('security.reader_rule_check_v1'::regproc);
  if (length(d) - length(replace(d, c1_old, ''))) / length(c1_old) <> 1 then raise exception 's1832: check anchor not found exactly once'; end if;
  execute replace(d, c1_old, c1_new);
  d := pg_get_functiondef('security.d74_rule_b_v1'::regproc);
  if (length(d) - length(replace(d, b1_old, ''))) / length(b1_old) <> 1 then raise exception 's1832: rule b anchor b1 not found exactly once'; end if;
  if (length(d) - length(replace(d, b2_old, ''))) / length(b2_old) <> 1 then raise exception 's1832: rule b anchor b2 not found exactly once'; end if;
  if (length(d) - length(replace(d, b3_old, ''))) / length(b3_old) <> 1 then raise exception 's1832: rule b anchor b3 not found exactly once'; end if;
  execute replace(replace(replace(d, b1_old, b1_new), b2_old, b2_new), b3_old, b3_new);
  if position('s1832' in (select prosrc from pg_proc where oid = 'security.d74_rule_b_v1'::regproc)) = 0
     or position('period_aliases' in (select prosrc from pg_proc where oid = 'security.reader_rule_check_v1'::regproc)) = 0 then
    raise exception 's1832 post-check: an edit is not in the live body';
  end if;
end $m$;

-- read back: a malformed pair is refused; with no aliases nothing changes
do $rb$
begin
  begin
    perform security.reader_rule_check_v1('intakes', 'period_aliases', '["beginning of year"]'::jsonb, null);
    raise exception 's1832 read-back: a pair without "=" was accepted';
  exception when invalid_parameter_value then null;
  end;
  perform security.reader_rule_check_v1('intakes', 'period_aliases', '["beginning of year=semester 1", "mid-year=semester 2"]'::jsonb, null);
end $rb$;
