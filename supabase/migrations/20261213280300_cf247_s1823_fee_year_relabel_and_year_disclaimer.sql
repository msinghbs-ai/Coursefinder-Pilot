-- CF-247 s1823 (S2-Dev-B, 8 Dec 2026; COORD-20261208-448 item 1; Platform Admin decision in the COORD chat, 8 Dec 2026 about 12:35 AEDT:
--   "Relabel as 2026"): UQ's live international fee rows labelled 2027 come from pages that print "Fee information for 2027 is not yet available.
--   Fee information displayed is for 2026." just before the AUD amount (SPRINT-D: 242 of 313).
--   1. security.course_fee_year_relabel_v1(fee_ids, to_year, evidence, reason, approved_by, apply): a governed relabel of a fee's year. Each row must be
--      active, carry another year, and have the evidence quote (evidence->>'quote') in its own evidence page's stored text with an AUD amount within
--      fees.year_relabel_quote_window characters after it (the AUD markers are the fees reader rule aud_markers). Preview (apply false) lists what
--      would change and why a row is refused; apply sets fee_year (and the year inside source_fee_key), keeps the amount and evidence, records every
--      row in pipeline.course_fee_year_relabels and logs one admin_control_events row a fee, with its reverse. At most fees.year_relabel_max rows a
--      call. security.course_fee_year_relabel_reverse_v1(relabel_ids, reason) puts the year back.
--   2. New fees reader rule year_disclaimer_patterns (regular expressions, case ignored; {year} is the target year): a course page whose printed text
--      matches one never proves the target year, so the D74 fee read holds the row TARGET_YEAR_UNPROVED (security.d74_fee_proofs_v1, guarded edit).
--      Global value: none. UQ: "Fee information for {year} is not yet available".
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no job. G2: two settings, one reader rule. G3: no consumer object (catalogue.course_fees rows change, not its shape). Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

create table if not exists pipeline.course_fee_year_relabels (
  id bigint generated always as identity primary key,
  fee_id uuid not null references catalogue.course_fees(id),
  course_id uuid not null,
  from_year integer,
  to_year integer not null,
  from_key text,
  to_key text,
  amount numeric,
  evidence_id uuid,
  evidence jsonb not null,
  reason text not null,
  approved_by text not null,
  applied_at timestamptz not null default now(),
  event_id bigint,
  reversed_at timestamptz,
  reverse_reason text
);
comment on table pipeline.course_fee_year_relabels is 'CF-247 s1823 (COORD-20261208-448): each fee year relabel applied by security.course_fee_year_relabel_v1 (from and to year and key, the quote that proved it, who approved it), and its reverse.';
create index if not exists course_fee_year_relabels_fee on pipeline.course_fee_year_relabels (fee_id, applied_at desc);

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','fees.year_relabel_max','Fee year relabel: rows a call',
  'The most fee rows one call of the fee year relabel tool may preview or change.',
  'number','100',1,500,'rows',3691,'Fees','security.course_fee_year_relabel_v1','s1823 COORD-20261208-448'),
('pipeline','fees.year_relabel_quote_window','Fee year relabel: characters from the quote to the amount',
  'The evidence quote must be on the fee''s own stored page with an AUD amount at most this many characters after it.',
  'number','700',50,5000,'characters',3692,'Fees','security.course_fee_year_relabel_v1','s1823 COORD-20261208-448')
on conflict do nothing;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'year_disclaimer_patterns', 'Fee year disclaimers',
   'Regular expressions (case ignored; {year} stands for the target year). A course page whose printed text matches one says its fee is not for that year, so the fee read holds the row TARGET_YEAR_UNPROVED.',
   'regex_list', null, 0, 'patterns', 'security.d74_fee_proofs_v1', true, 61, 'CF-247 s1823')
on conflict do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'fees', 'year_disclaimer_patterns', '[]'::jsonb, 's1823 seed: no disclaimer globally', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'fees' and r.rule_key = 'year_disclaimer_patterns' and r.state = 'active');
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'provider', 'e55396d2-869a-46ef-9d17-841c7eab1313', 'fees', 'year_disclaimer_patterns', '["Fee information for {year} is not yet available"]'::jsonb,
       's1823 COORD-20261208-448: Platform Admin 8 Dec 2026 ~12:35, UQ pages state the next year''s fee is not yet available and show this year''s', null
 where exists (select 1 from catalogue.providers p where p.id = 'e55396d2-869a-46ef-9d17-841c7eab1313')
   and not exists (select 1 from pipeline.reader_rules r where r.scope = 'provider' and r.provider_id = 'e55396d2-869a-46ef-9d17-841c7eab1313'
                    and r.field = 'fees' and r.rule_key = 'year_disclaimer_patterns' and r.state = 'active');

create or replace function security.course_fee_year_relabel_v1(p_fee_ids uuid[], p_to_year integer, p_evidence jsonb, p_reason text, p_approved_by text, p_apply boolean default false)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_max integer := security.pipeline_num_v1('fees.year_relabel_max', 100)::integer;
  v_win integer := security.pipeline_num_v1('fees.year_relabel_quote_window', 700)::integer;
  v_quote text := nullif(btrim(p_evidence->>'quote'), '');
  f record; v_txt text; v_pos integer; v_aud text; v_key text; v_ev bigint; v_rel bigint; v_why text;
  v_ok jsonb := '[]'::jsonb; v_refused jsonb := '[]'::jsonb; v_n integer := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_fee_ids is null or cardinality(p_fee_ids) = 0 then raise exception 'INVALID_INPUT: fee ids are required'; end if;
  if cardinality(p_fee_ids) > v_max then raise exception 'INVALID_INPUT: at most % fee rows a call (fees.year_relabel_max)', v_max; end if;
  if p_to_year is null then raise exception 'INVALID_INPUT: to_year is required'; end if;
  if v_quote is null then raise exception 'INVALID_INPUT: evidence.quote is required'; end if;
  if nullif(btrim(p_reason), '') is null or nullif(btrim(p_approved_by), '') is null then raise exception 'INVALID_INPUT: reason and approved_by are required'; end if;
  for f in select x.* from catalogue.course_fees x where x.id = any (p_fee_ids) order by x.id for update loop
    v_why := null;
    select r.output->>'text' into v_txt from pipeline.reader_job_results r
     where r.evidence_id = f.evidence_id and r.route = 'page_text_v1' and r.status = 'ok' order by r.reader_version desc limit 1;
    v_pos := case when v_txt is null then 0 else strpos(v_txt, v_quote) end;
    v_aud := security.reader_rule_regex_v1(security.reader_rule_v1((select c.provider_id from catalogue.courses c where c.id = f.course_id), 'fees', 'aud_markers', null), 'alternation');
    if f.status <> 'active' then v_why := 'NOT_ACTIVE';
    elsif f.fee_year is not distinct from p_to_year then v_why := 'ALREADY_THAT_YEAR';
    elsif v_txt is null then v_why := 'NO_STORED_PAGE_TEXT';
    elsif v_pos = 0 then v_why := 'QUOTE_NOT_ON_PAGE';
    elsif not coalesce(substr(v_txt, v_pos + length(v_quote), v_win) ~* ('(' || v_aud || ')[[:space:]]*[0-9]'), false) then v_why := 'NO_AUD_AMOUNT_IN_WINDOW';
    end if;
    if v_why is not null then
      v_refused := v_refused || jsonb_build_array(jsonb_build_object('fee_id', f.id, 'course_id', f.course_id, 'reason', v_why));
      continue;
    end if;
    v_key := case when f.source_fee_key like '%:' || f.fee_year || ':%' then replace(f.source_fee_key, ':' || f.fee_year || ':', ':' || p_to_year || ':') else f.source_fee_key end;
    v_n := v_n + 1;
    if v_n <= 3 or not p_apply then
      v_ok := v_ok || jsonb_build_array(jsonb_build_object('fee_id', f.id, 'course_id', f.course_id, 'amount', f.amount, 'from_year', f.fee_year, 'to_year', p_to_year,
                       'quote', substr(v_txt, v_pos, least(length(v_quote) + 20 + v_win, 400))));
    end if;
    if p_apply then
      insert into pipeline.admin_control_events(area, action, target, detail, actor)
      values ('fees', 'course_fee_year_relabel', f.id::text,
              jsonb_build_object('table', 'catalogue.course_fees', 'row_id', f.id, 'course_id', f.course_id, 'field', 'fee_year',
                                 'before', jsonb_build_object('fee_year', f.fee_year, 'source_fee_key', f.source_fee_key),
                                 'after', jsonb_build_object('fee_year', p_to_year, 'source_fee_key', v_key),
                                 'amount', f.amount, 'evidence_id', f.evidence_id, 'quote', v_quote, 'reason', p_reason, 'approved_by', p_approved_by,
                                 'reverse', jsonb_build_object('fee_year', f.fee_year, 'source_fee_key', f.source_fee_key), 'by', 'S2-Dev-B s1823'), null)
      returning id into v_ev;
      update catalogue.course_fees set fee_year = p_to_year, source_fee_key = v_key, updated_at = now() where id = f.id;
      insert into pipeline.course_fee_year_relabels(fee_id, course_id, from_year, to_year, from_key, to_key, amount, evidence_id, evidence, reason, approved_by, event_id)
      values (f.id, f.course_id, f.fee_year, p_to_year, f.source_fee_key, v_key, f.amount, f.evidence_id, p_evidence, p_reason, p_approved_by, v_ev)
      returning id into v_rel;
    end if;
  end loop;
  return jsonb_build_object('mode', case when p_apply then 'apply' else 'preview' end, 'requested', cardinality(p_fee_ids), 'eligible', v_n,
                            'refused', jsonb_array_length(v_refused), 'refusals', v_refused, 'examples', v_ok);
end $function$;
comment on function security.course_fee_year_relabel_v1(uuid[], integer, jsonb, text, text, boolean) is
  'CF-247 s1823 (COORD-20261208-448): preview or apply a fee year relabel, each row proved by the evidence quote on its own stored page before an AUD amount; recorded, logged and reversible.';
revoke all on function security.course_fee_year_relabel_v1(uuid[], integer, jsonb, text, text, boolean) from public, anon, authenticated;
grant execute on function security.course_fee_year_relabel_v1(uuid[], integer, jsonb, text, text, boolean) to service_role;

create or replace function security.course_fee_year_relabel_reverse_v1(p_relabel_ids bigint[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare r record; v_n integer := 0; v_skip jsonb := '[]'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'INVALID_INPUT: reason is required'; end if;
  if cardinality(coalesce(p_relabel_ids, '{}')) > security.pipeline_num_v1('fees.year_relabel_max', 100) then raise exception 'INVALID_INPUT: too many rows a call (fees.year_relabel_max)'; end if;
  for r in select x.* from pipeline.course_fee_year_relabels x where x.id = any (p_relabel_ids) and x.reversed_at is null order by x.id for update loop
    if not exists (select 1 from catalogue.course_fees f where f.id = r.fee_id and f.fee_year = r.to_year) then
      v_skip := v_skip || jsonb_build_array(jsonb_build_object('relabel_id', r.id, 'reason', 'FEE_CHANGED_SINCE')); continue;
    end if;
    update catalogue.course_fees set fee_year = r.from_year, source_fee_key = r.from_key, updated_at = now() where id = r.fee_id;
    update pipeline.course_fee_year_relabels set reversed_at = now(), reverse_reason = p_reason where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('fees', 'course_fee_year_relabel_reverse', r.fee_id::text,
            jsonb_build_object('table', 'catalogue.course_fees', 'row_id', r.fee_id, 'relabel_id', r.id, 'before', jsonb_build_object('fee_year', r.to_year),
                               'after', jsonb_build_object('fee_year', r.from_year), 'reason', p_reason, 'by', 'S2-Dev-B s1823'), null);
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('reversed', v_n, 'skipped', v_skip);
end $function$;
comment on function security.course_fee_year_relabel_reverse_v1(bigint[], text) is 'CF-247 s1823: puts back the fee year of applied relabels (only where the row still carries the relabelled year).';
revoke all on function security.course_fee_year_relabel_reverse_v1(bigint[], text) from public, anon, authenticated;
grant execute on function security.course_fee_year_relabel_reverse_v1(bigint[], text) to service_role;

do $edit$
declare
  v_def text := pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure);
  v_anchor text := E'f.printed) is null then ''TARGET_YEAR_UNPROVED''\n';
  v_new text := E'f.printed) is null then ''TARGET_YEAR_UNPROVED''\n'
             || E'      -- s1823 (COORD-20261208-448): a page that says its fee is not for the target year (reader rule fees.year_disclaimer_patterns) never proves it\n'
             || E'      when exists(select from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, ''fees'', ''year_disclaimer_patterns'', null), ''[]''::jsonb)) dx\n'
             || E'        where coalesce(f.printed, '''') ~* replace(dx, ''{year}'', p_year::text)) then ''TARGET_YEAR_UNPROVED''\n';
begin
  if md5((select prosrc from pg_proc where oid = 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure)) <> 'de3fa23253dd804b9bf52c4238ee5022' then
    raise exception 's1823: security.d74_fee_proofs_v1 is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1823: d74 anchor not found exactly once'; end if;
  execute replace(v_def, v_anchor, v_new);
  if position('year_disclaimer_patterns' in pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0 then raise exception 's1823: d74 edit not applied'; end if;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.course_fee_year_relabels', 'L4 admit', 'Admission', 'Fee year relabels applied, with their reverse', 'active', '{}'::text[], 's1823', 'COORD-20261208-448'),
  ('function', 'security.course_fee_year_relabel_v1', 'L4 admit', 'Admission', 'Governed fee year relabel (preview and apply)', 'active', '{}'::text[], 's1823', 'COORD-20261208-448'),
  ('function', 'security.course_fee_year_relabel_reverse_v1', 'L4 admit', 'Admission', 'Reverse of a fee year relabel', 'active', '{}'::text[], 's1823', 'COORD-20261208-448'),
  ('setting', 'fees.year_relabel_max', 'L4 admit', 'Admission', 'Rows a fee year relabel call', 'active', '{}'::text[], 's1823', 'COORD-20261208-448'),
  ('setting', 'fees.year_relabel_quote_window', 'L4 admit', 'Admission', 'Characters from the quote to the amount', 'active', '{}'::text[], 's1823', 'COORD-20261208-448')
on conflict do nothing;
