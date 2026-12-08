-- CF-247 s1840 (S1-Build, 8 Dec 2026; COORD-20261208-459): the qualification sample check read the fees reader rules of the ACTIVE mapping,
--   not of the mapping version under test. security.mapping_sample_row_rule_v1 calls security.reader_rule_v1, whose middle step is the active
--   fees mapping's rules block (security.d74_active_mapping_v1). A version that brings its own rules (SCU v9 to v14 and Adelaide University v17
--   to v19: rules.fees.year_sources = ["quote", "url_path"]) was therefore qualified against the global rules (year_sources ["quote"]) and held
--   target_year_unproved, while admission, which reads the same rules once that version is active, would prove it. One rule, one reading.
--   1. security.reader_rule_in_mapping_v1(provider, mapping, field, key, default): the same precedence as security.reader_rule_v1 (the provider
--      row, then the mapping's rules block, then the global row, then the default), with the given mapping in place of the active one.
--      A null mapping is exactly security.reader_rule_v1.
--   2. security.mapping_sample_row_rule_v2(..., p_mapping): security.mapping_sample_row_rule_v1 as live (prosrc md5
--      bde4348c1cc786cadd1c175c7d0b2d0c), built from its live definition, with every fees reader rule read through (1) for the version under
--      test, and the fees rule year_disclaimer_patterns that admission applies (s1823) applied to the sample's page text as well.
--   3. security.uni_adapter_mapping_qualify_v2 (prosrc md5 19d33f1d8c905fd76dab881ef255878b) calls (2) with the version's own mapping.
--   UTS ("Indicative First-Year tuition fee": the period first_year is not in fees.allowed_periods) and Macquarie (the year printed on the page,
--   outside the quote: fees.year_sources needs page_heading) are rule values, not this defect. Admission reads the same global rules today and
--   holds them the same way. Set in the version's rules block, they are now honoured at qualification and, once that version is active, at admission.
-- Replaces: security.mapping_sample_row_rule_v1 (by security.mapping_sample_row_rule_v2); security.uni_adapter_mapping_qualify_v2 as live on
--   8 Dec 2026 (the sample check call).
-- Retires: security.mapping_sample_row_rule_v1 (component register: retiring, replaced_by security.mapping_sample_row_rule_v2; no caller left).
-- G1: no job. G2: no new value (the existing fees reader rules). G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $pre$ begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure) <> 'bde4348c1cc786cadd1c175c7d0b2d0c' then
    raise exception 's1840 pre-check: security.mapping_sample_row_rule_v1 is not the body this change was written for';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure) <> '19d33f1d8c905fd76dab881ef255878b' then
    raise exception 's1840 pre-check: security.uni_adapter_mapping_qualify_v2 is not the body this change was written for';
  end if;
end $pre$;

-- 1. a reader rule for a given mapping version
create or replace function security.reader_rule_in_mapping_v1(p_provider uuid, p_mapping jsonb, p_field text, p_key text, p_default jsonb default null)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1840: security.reader_rule_v1's precedence (provider row, mapping rules block, global row, default) with the given mapping in place of the active one
  select case when p_mapping is null then security.reader_rule_v1(p_provider, p_field, p_key, p_default)
    else coalesce(
      (select r.value from pipeline.reader_rules r
        where r.scope = 'provider' and r.provider_id = p_provider and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
      case when jsonb_typeof(p_mapping -> 'rules' -> p_field) = 'object' and p_mapping -> 'rules' -> p_field ? p_key then p_mapping -> 'rules' -> p_field -> p_key end,
      (select r.value from pipeline.reader_rules r
        where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
      p_default) end
$function$;
comment on function security.reader_rule_in_mapping_v1(uuid, jsonb, text, text, jsonb) is
  'CF-247 s1840 (COORD-20261208-459): a reader rule''s value for a provider and a given mapping version: provider row, else that mapping''s rules block, else the global row, else the default. A null mapping reads the active one (security.reader_rule_v1).';
revoke all on function security.reader_rule_in_mapping_v1(uuid, jsonb, text, text, jsonb) from public, anon, authenticated, service_role;

-- 2. the sample check, built from its live definition, reading the rules of the version under test
do $v2$
declare
  v_def text := pg_get_functiondef('security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure);
  v_old text := $a$security.reader_rule_v1(p_provider, 'fees', $a$;
  v_new text := $a$security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'fees', $a$;
  e record;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 5 then
    raise exception 's1840: expected 5 fees reader rule reads in the sample check';
  end if;
  v_def := replace(v_def, v_old, v_new);
  for e in select * from (values
    (1, $a$FUNCTION security.mapping_sample_row_rule_v1(p_provider uuid, p_job uuid, p_year integer, p_sample jsonb, p_pages jsonb)$a$,
        $a$FUNCTION security.mapping_sample_row_rule_v2(p_provider uuid, p_job uuid, p_year integer, p_sample jsonb, p_pages jsonb, p_mapping jsonb)$a$),
    (2, $a$
begin
  -- the D74 binding of each sampled page to its course$a$,
        $a$
  v_year_disclaimers jsonb := security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'fees', 'year_disclaimer_patterns', null);  -- s1840: as admission (s1823)
begin
  -- the D74 binding of each sampled page to its course$a$),
    (3, $a$then 'target_year_unproved'  -- s1825
$a$,
        $a$then 'target_year_unproved'  -- s1825
        when exists (select from jsonb_array_elements_text(case when jsonb_typeof(v_year_disclaimers) = 'array' then v_year_disclaimers else '[]'::jsonb end) dx
                      where f.t ~* replace(dx, '{year}', p_year::text)) then 'target_year_unproved'  -- s1840: a page that says its fee is not for the year
$a$)
  ) x(n, a, b) order by n loop
    if (length(v_def) - length(replace(v_def, e.a, ''))) / length(e.a) <> 1 then raise exception 's1840: anchor % not found exactly once', e.n; end if;
    v_def := replace(v_def, e.a, e.b);
  end loop;
  execute v_def;
end $v2$;
comment on function security.mapping_sample_row_rule_v2(uuid, uuid, integer, jsonb, jsonb, jsonb) is
  'CF-247 s1840 (COORD-20261208-459): security.mapping_sample_row_rule_v1 with every fees reader rule read for the mapping version under test (security.reader_rule_in_mapping_v1) and the year disclaimer rule admission applies. Per module (fees, intakes), the proven rows of a sample_only qualification''s sampled stored pages and the rows that contradict an admitted value; passed when at least mapping.qualify_min_ok_rows are proven and none contradicts.';
revoke all on function security.mapping_sample_row_rule_v2(uuid, uuid, integer, jsonb, jsonb, jsonb) from public, anon, authenticated, service_role;

-- 3. qualification calls it with the version's own mapping
do $q$
declare
  v_def text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
  v_a text := $a$security.mapping_sample_row_rule_v1(p_provider, p_job, v_year, r->'sample', r->'sample_page_ids')$a$;
  v_b text := $a$security.mapping_sample_row_rule_v2(p_provider, p_job, v_year, r->'sample', r->'sample_page_ids', v.mapping)$a$;
begin
  if (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a) <> 1 then raise exception 's1840: the qualification call is not found exactly once'; end if;
  execute replace(v_def, v_a, v_b);
end $q$;

-- 4. the requalification fingerprint compares the sample check qualification now uses
do $fp$
declare
  v_def text := pg_get_functiondef('security.workflow_requalify_input_fingerprint_v1(uuid,text,jsonb,uuid[])'::regprocedure);
  v_a text := $a$pg_get_functiondef('security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)'::regprocedure)$a$;
  v_b text := $a$pg_get_functiondef('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)'::regprocedure)$a$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_requalify_input_fingerprint_v1(uuid,text,jsonb,uuid[])'::regprocedure) <> 'ba22db6850074bd23d700fc78b1755f8' then
    raise exception 's1840 pre-check: security.workflow_requalify_input_fingerprint_v1 is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_a, ''))) / length(v_a) <> 1 then raise exception 's1840: the fingerprint reference is not found exactly once'; end if;
  execute replace(v_def, v_a, v_b);
end $fp$;

-- read back
do $rb$
declare v2 text := pg_get_functiondef('security.mapping_sample_row_rule_v2(uuid,uuid,integer,jsonb,jsonb,jsonb)'::regprocedure);
begin
  if position('security.reader_rule_v1(' in v2) > 0 then raise exception 's1840 read-back: the sample check still reads the active mapping''s rules'; end if;
  if (length(v2) - length(replace(v2, 'security.reader_rule_in_mapping_v1(p_provider, p_mapping, ', ''))) / length('security.reader_rule_in_mapping_v1(p_provider, p_mapping, ') <> 6 then
    raise exception 's1840 read-back: expected 6 rule reads for the version under test';
  end if;
  if position('mapping_sample_row_rule_v2(p_provider, p_job, v_year, r->''sample'', r->''sample_page_ids'', v.mapping)'
              in pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) = 0 then
    raise exception 's1840 read-back: qualification does not call the new sample check';
  end if;
  if exists (select from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname <> 'pg_catalog' and p.prosrc like '%mapping_sample_row_rule_v1(%' and p.proname <> 'mapping_sample_row_rule_v1') then
    raise exception 's1840 read-back: a caller of mapping_sample_row_rule_v1 is left';
  end if;
  -- one rule, one reading: with no mapping the new reader gives what security.reader_rule_v1 gives
  if security.reader_rule_in_mapping_v1(null, null, 'fees', 'year_sources', null) is distinct from security.reader_rule_v1(null, 'fees', 'year_sources', null) then
    raise exception 's1840 read-back: the reader differs from security.reader_rule_v1 with no mapping';
  end if;
  if security.reader_rule_in_mapping_v1(null, '{"rules": {"fees": {"year_sources": ["quote", "url_path"]}}}'::jsonb, 'fees', 'year_sources', null)
     is distinct from '["quote", "url_path"]'::jsonb then
    raise exception 's1840 read-back: the version''s rules block is not read';
  end if;
end $rb$;

-- component register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.reader_rule_in_mapping_v1', 'Layer 2', 'Reader', 'A reader rule''s value for a given mapping version (provider row, that mapping''s rules block, global row)', 'active', '{}'::text[], 's1840', 'COORD-20261208-459'),
  ('function', 'security.mapping_sample_row_rule_v2', 'Layer 2', 'Adapters', 'Qualification sample check reading the fees reader rules of the mapping version under test', 'active', array['security.mapping_sample_row_rule_v1'], 's1840', 'COORD-20261208-459')
on conflict do nothing;
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, retire_after, introduced_in, note) values
  ('function', 'security.mapping_sample_row_rule_v1', 'Layer 2', 'Adapters', 'Qualification sample check (active mapping''s rules)', 'retiring', 'security.mapping_sample_row_rule_v2',
   current_date + 14,  -- fixed: hygiene.retire_after_days default
   's1763', 's1840: replaced by security.mapping_sample_row_rule_v2; no caller left')
on conflict do nothing;
