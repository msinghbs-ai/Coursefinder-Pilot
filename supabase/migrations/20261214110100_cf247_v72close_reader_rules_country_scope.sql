-- CF-247 v7.2 close, item 5: reader rules for one country (precedence: provider, then country, then global).
-- Approval (RULE 0.1): "v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT
--   ("build today").
-- A reader rule was global or for one provider. A rule that holds for every university of one country (for example an entry minimum printed only by that
--   country's schools) had to be global, so it was read for every country (RULE 0 item 7: built for many countries).
-- Design:
--   - pipeline.reader_rules_country: one active value per (country, field, key), kept with its reason; a change retires the old row (kept). It is a table
--     beside pipeline.reader_rules because widening that table's scope check needs "alter table ... drop constraint", which the deploy refuses
--     (scripts/ci/apply-migration.sh; drops go to the Platform Admin as a paste file). The route and the screens call it scope "country".
--   - security.reader_rule_v1 and security.reader_rule_in_mapping_v1: the provider row, then the mapping's rules block (a provider value), then the row of
--     the provider's country (security.reader_rule_country_v1, catalogue.providers.country_id), then the global row, then the default.
--   - security.reader_rule_apply_v2 / security.reader_rule_set_v2 (scope global, provider or country; p_country an ISO alpha-2 code of ref.countries):
--     scope country is written here with the same checks, log, before, after, reason and reverse as the other scopes; global and provider go on through
--     the v1 functions unchanged. public.admin_reader_rule_set_v2: the Rules screen's route (Platform Admin, with a reason).
--   - public.admin_reader_rules_v1 also returns each key's country values and the countries a rule may be set for (ref.countries, read live).
--   - Re-judgement keys see a country row: security.reader_rules_country_fp_v1 is appended to the reader-rule part of security.d74_judgement_key_v1 and
--     security.d74_job_inputs_key_v1 (and, in 20261214110500, security.gap_decide_v1). It is empty while a country has no row, so no key changes
--     until a country value is set.
--   - The entry minimum rules (aer.minimum_patterns, aer.grade_scale_patterns) are read per university: security.aer_container_submit_v1 groups the
--     sources by their provider's rule values and gives each group's jobs its own values; security.aer_section_sweep_v1 sends each page's provider and
--     considers country rows of aer.heading_sections; coverage-sweep reads each university's values (entry modes, grouped).
-- Replaces: security.reader_rule_v1 (pg_get_functiondef md5 16b28b2c2a894e0dae79771e5e5be9ec), security.reader_rule_in_mapping_v1 (fd02508ca3b6cbd251b61f3d82321dc9),
--   public.admin_reader_rules_v1 (bbdcf4cffe72f9e2d2ede6bb9425df41), security.d74_judgement_key_v1 (6c818bebcc0b5e3ebf728ce844a090c7),
--   security.d74_job_inputs_key_v1 (5ddafe66cfe5c5d041554cf1bcf64419), security.aer_section_sweep_v1 (2b3489ef7e3820ee1fe6cc0ba84ba2af),
--   security.aer_container_submit_v1 (66565bcf085216dd3f7fc4e6372388ad): exact edits, each found once.
-- Retires: nothing (security.reader_rule_set_v1 / _apply_v1 and public.admin_reader_rule_set_v1 stay for global and provider values; v2 calls them).
-- Guards: md5 pre-checks, edit points found exactly once, read-back below. G1: no job. G2: no operational value. G3: no consumer object. No spend. No
--   catalogue value: no country, university, pattern or word is written here (moving a value between scopes is configuration, by the rule route).
--   Nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.reader_rule_v1(uuid,text,text,jsonb)', '16b28b2c2a894e0dae79771e5e5be9ec'),
    ('security.reader_rule_in_mapping_v1(uuid,jsonb,text,text,jsonb)', 'fd02508ca3b6cbd251b61f3d82321dc9'),
    ('public.admin_reader_rules_v1()', 'bbdcf4cffe72f9e2d2ede6bb9425df41'),
    ('security.d74_judgement_key_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)', '6c818bebcc0b5e3ebf728ce844a090c7'),
    ('security.d74_job_inputs_key_v1(uuid,text,integer,text)', '5ddafe66cfe5c5d041554cf1bcf64419'),
    ('security.aer_section_sweep_v1(uuid)', '2b3489ef7e3820ee1fe6cc0ba84ba2af'),
    ('security.aer_container_submit_v1(uuid[],text,text)', '66565bcf085216dd3f7fc4e6372388ad')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'v7.2 close item 5 pre-check: % is not the expected live body', x.sig; end if;
  end loop;
  if to_regclass('pipeline.reader_rules_country') is not null then raise exception 'v7.2 close item 5 pre-check: pipeline.reader_rules_country already exists'; end if;
end $pre$;

create table pipeline.reader_rules_country (
  id bigint generated always as identity primary key,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  field text not null,
  rule_key text not null,
  value jsonb not null,
  state text not null default 'active' check (state in ('active', 'retired')),
  reason text not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  retired_at timestamptz,
  constraint reader_rules_country_key_fk foreign key (field, rule_key) references pipeline.reader_rule_keys (field, rule_key)
);
create unique index reader_rules_country_one_active on pipeline.reader_rules_country (country_code, field, rule_key) where state = 'active';
alter table pipeline.reader_rules_country enable row level security;
revoke all on table pipeline.reader_rules_country from public, anon, authenticated;
comment on table pipeline.reader_rules_country is
  'CF-247 v7.2 close item 5 (Platform Admin approval 10 Dec 2026 07:52 AEDT): reader rule values for every university of one country (ISO alpha-2), read after a provider''s own value and before the global value (security.reader_rule_v1). One active row per country, field and key; a change retires the old row (kept). Written only by security.reader_rule_apply_v2 (scope country).';

-- the provider's country value of a rule, or null
create or replace function security.reader_rule_country_v1(p_provider uuid, p_field text, p_key text) returns jsonb
language sql stable security definer set search_path to ''
as $function$
  select r.value from pipeline.reader_rules_country r
   where p_provider is not null and r.field = p_field and r.rule_key = p_key and r.state = 'active'
     and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider)
$function$;
revoke all on function security.reader_rule_country_v1(uuid, text, text) from public, anon, authenticated, service_role;
comment on function security.reader_rule_country_v1(uuid, text, text) is
  'CF-247 v7.2 close item 5: the active pipeline.reader_rules_country value of the provider''s country for a field and key; null when none.';

-- a re-judgement key part for the country rows of a provider's country ('' while there is none, so no key changes until a country value exists)
create or replace function security.reader_rules_country_fp_v1(p_provider uuid, p_fields text[]) returns text
language sql stable security definer set search_path to ''
as $function$
  select coalesce(':country:' || md5(string_agg(r.id::text || ':' || r.state || ':' || coalesce(r.retired_at::text, ''), ',' order by r.id)), '')
    from pipeline.reader_rules_country r
   where p_provider is not null and r.field = any (p_fields)
     and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider)
$function$;
revoke all on function security.reader_rules_country_fp_v1(uuid, text[]) from public, anon, authenticated, service_role;
comment on function security.reader_rules_country_fp_v1(uuid, text[]) is
  'CF-247 v7.2 close item 5: a key part naming every country rule row (active or retired) of the provider''s country for the fields; empty when there is none.';

-- scope country: the same checks, log and reverse as the other scopes; global and provider go on through v1 unchanged
create or replace function security.reader_rule_apply_v2(p_scope text, p_provider uuid, p_country text, p_field text, p_key text, p_value jsonb, p_reason text, p_actor uuid)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_before jsonb; v_id bigint; v_cc text := upper(btrim(coalesce(p_country, '')));
begin
  if p_scope is distinct from 'country' then
    if v_cc <> '' then raise exception 'a global or provider rule names no country' using errcode = '22023'; end if;
    return security.reader_rule_apply_v1(p_scope, p_provider, p_field, p_key, p_value, p_reason, p_actor);
  end if;
  if p_provider is not null then raise exception 'a country rule names no provider' using errcode = '22023'; end if;
  if v_cc !~ '^[A-Z]{2}$' or not exists (select 1 from ref.countries c where c.iso_alpha2 = v_cc) then
    raise exception 'unknown country %: give its ISO alpha-2 code', nullif(v_cc, '') using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception 'give a reason (kept in the log)' using errcode = '22023'; end if;
  if p_value is not null then perform security.reader_rule_check_v1(p_field, p_key, p_value, null);
  elsif not exists (select 1 from pipeline.reader_rule_keys where field = p_field and rule_key = p_key) then raise exception 'unknown reader rule %.%', p_field, p_key using errcode = '22023';
  end if;
  update pipeline.reader_rules_country r set state = 'retired', retired_at = now()
   where r.country_code = v_cc and r.field = p_field and r.rule_key = p_key and r.state = 'active'
  returning r.value into v_before;
  if p_value is not null then
    insert into pipeline.reader_rules_country (country_code, field, rule_key, value, reason, created_by)
    values (v_cc, p_field, p_key, p_value, btrim(p_reason), p_actor) returning id into v_id;
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('reader_rules', case when p_value is null then 'retire' else 'set' end, 'country:' || v_cc || ':' || p_field || '.' || p_key,
          jsonb_build_object('scope', 'country', 'country', v_cc, 'field', p_field, 'key', p_key, 'before', v_before, 'after', p_value, 'reason', btrim(p_reason),
                             'reverse', jsonb_build_object('scope', 'country', 'country', v_cc, 'field', p_field, 'key', p_key, 'value', v_before),
                             'change_ref', 'CF-247 v7.2 close item 5'),
          p_actor);
  return jsonb_build_object('ok', true, 'id', v_id, 'scope', 'country', 'country', v_cc, 'field', p_field, 'key', p_key, 'before', v_before, 'after', p_value);
end $function$;
revoke all on function security.reader_rule_apply_v2(text, uuid, text, text, text, jsonb, text, uuid) from public, anon, authenticated, service_role;
comment on function security.reader_rule_apply_v2(text, uuid, text, text, text, jsonb, text, uuid) is
  'CF-247 v7.2 close item 5: writes a country reader rule (retire the active value, write the new one, log before, after, reason and the reverse; a null value retires it); global and provider scopes go to security.reader_rule_apply_v1 unchanged.';

create or replace function security.reader_rule_set_v2(p_scope text, p_provider uuid, p_country text, p_field text, p_key text, p_value jsonb, p_reason text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- v7.2 close item 5: the Platform Admin (signed in), or a direct database session with no API claims (configuration by COORD), sets a reader rule for
-- every university, one university or one country. Global and provider values go through security.reader_rule_set_v1 unchanged.
begin
  if p_scope is distinct from 'country' then
    if nullif(btrim(coalesce(p_country, '')), '') is not null then raise exception 'a global or provider rule names no country' using errcode = '22023'; end if;
    return security.reader_rule_set_v1(p_scope, p_provider, p_field, p_key, p_value, p_reason);
  end if;
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;  -- fixed: role rule
  end if;
  return security.reader_rule_apply_v2('country', p_provider, p_country, p_field, p_key, p_value, p_reason, auth.uid());
end $function$;
revoke all on function security.reader_rule_set_v2(text, uuid, text, text, text, jsonb, text) from public, anon, authenticated, service_role;
comment on function security.reader_rule_set_v2(text, uuid, text, text, text, jsonb, text) is
  'CF-247 v7.2 close item 5: sets a reader rule for every university (global), one university (provider) or one country (country, ISO alpha-2); Platform Admin or a direct configuration session.';

create or replace function public.admin_reader_rule_set_v2(p_scope text, p_provider uuid, p_country text, p_field text, p_key text, p_value jsonb, p_reason text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- v7.2 close item 5: Configuration › Rules sets a reader rule for every university, one university or one country (Platform Admin, with a reason)
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule (Platform Admin)
    raise exception 'Platform Admin required' using errcode = '42501';
  end if;
  if nullif(btrim(coalesce(p_reason, '')), '') is null then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  return security.reader_rule_set_v2(p_scope, p_provider, p_country, p_field, p_key, p_value, btrim(p_reason));
end $function$;
revoke all on function public.admin_reader_rule_set_v2(text, uuid, text, text, text, jsonb, text) from public, anon;
grant execute on function public.admin_reader_rule_set_v2(text, uuid, text, text, text, jsonb, text) to authenticated, service_role;
comment on function public.admin_reader_rule_set_v2(text, uuid, text, text, text, jsonb, text) is
  'CF-247 v7.2 close item 5: the Rules screen''s route to set a reader rule for every university, one university or one country (Platform Admin, with a reason); every check is security.reader_rule_set_v2''s.';

-- exact edits, each found once
do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    -- reader_rule_v1: the country row before the global row
    ('security.reader_rule_v1(uuid,text,text,jsonb)',
     $o$    (select r.value from pipeline.reader_rules r
      where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
$o$,
     $n$    -- v7.2 close item 5: the provider's country row (pipeline.reader_rules_country) before the global row
    security.reader_rule_country_v1(p_provider, p_field, p_key),
    (select r.value from pipeline.reader_rules r
      where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
$n$),
    ('security.reader_rule_in_mapping_v1(uuid,jsonb,text,text,jsonb)',
     $o$      (select r.value from pipeline.reader_rules r
        where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
$o$,
     $n$      security.reader_rule_country_v1(p_provider, p_field, p_key),  -- v7.2 close item 5: the provider's country row before the global row
      (select r.value from pipeline.reader_rules r
        where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
$n$),
    -- the Rules screen read: each key's country values, and the countries a rule may be set for
    ('public.admin_reader_rules_v1()',
     $o$                               where r.scope = 'provider' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'))
              order by k.sort), '[]'::jsonb) from pipeline.reader_rule_keys k));
$o$,
     $n$                               where r.scope = 'provider' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'),
                -- v7.2 close item 5: the countries with a value of their own
                'countries', (select coalesce(jsonb_agg(jsonb_build_object('country', r.country_code, 'country_name', c.name, 'value', r.value, 'reason', r.reason, 'set_at', r.created_at)
                                                  order by r.country_code), '[]'::jsonb)
                                from pipeline.reader_rules_country r left join ref.countries c on c.iso_alpha2 = r.country_code
                               where r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'))
              order by k.sort), '[]'::jsonb) from pipeline.reader_rule_keys k),
    -- v7.2 close item 5: every country a rule may be set for, read live from ref.countries (none written here)
    'country_choices', (select coalesce(jsonb_agg(jsonb_build_object('code', c.iso_alpha2, 'name', c.name) order by c.name), '[]'::jsonb)
                          from ref.countries c where c.iso_alpha2 ~ '^[A-Z]{2}$'));
$n$),
    -- re-judgement keys see a country row (empty part while a country has none)
    ('security.d74_judgement_key_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)',
     $o$      from pipeline.reader_rules r where r.field in (p_field,'all') and (r.provider_id is null or r.provider_id=p_provider)),
$o$,
     $n$      from pipeline.reader_rules r where r.field in (p_field,'all') and (r.provider_id is null or r.provider_id=p_provider))
      || security.reader_rules_country_fp_v1(p_provider, array[p_field,'all']),  -- v7.2 close item 5
$n$),
    ('security.d74_job_inputs_key_v1(uuid,text,integer,text)',
     $o$       from pipeline.reader_rules r where r.field in (p_field, 'all') and (r.provider_id is null or r.provider_id = p_provider)),
$o$,
     $n$       from pipeline.reader_rules r where r.field in (p_field, 'all') and (r.provider_id is null or r.provider_id = p_provider))
      || security.reader_rules_country_fp_v1(p_provider, array[p_field, 'all']),  -- v7.2 close item 5
$n$),
    -- the section sweep: a country value of aer.heading_sections counts, and each page carries its provider (its entry rules are read for it)
    ('security.aer_section_sweep_v1(uuid)',
     $o$              or exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'aer' and r.rule_key = 'heading_sections' and r.state = 'active'))),
$o$,
     $n$              or exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'aer' and r.rule_key = 'heading_sections' and r.state = 'active')
              or security.reader_rule_country_v1(pr.id, 'aer', 'heading_sections') is not null)),  -- v7.2 close item 5
$n$),
    ('security.aer_section_sweep_v1(uuid)',
     $o$      select g.course_id, g.evidence_id, e.storage_path, p.mapping v, p.rule_md5
$o$,
     $n$      select g.course_id, g.evidence_id, e.storage_path, p.mapping v, p.rule_md5, p.provider_id  -- v7.2 close item 5: the page's provider
$n$),
    ('security.aer_section_sweep_v1(uuid)',
     $o$    select coalesce(jsonb_agg(jsonb_build_object('course_id', t.course_id, 'evidence_id', t.evidence_id, 'storage_path', t.storage_path, 'mapping', t.v, 'rule_md5', t.rule_md5)
$o$,
     $n$    select coalesce(jsonb_agg(jsonb_build_object('course_id', t.course_id, 'evidence_id', t.evidence_id, 'storage_path', t.storage_path, 'mapping', t.v, 'rule_md5', t.rule_md5,
                                                 'provider_id', t.provider_id)  -- v7.2 close item 5
$n$),
    -- the entry table jobs: one job set per rule set of the sources' providers
    ('security.aer_container_submit_v1(uuid[],text,text)',
     $o$declare v_ev uuid[]; v_maps jsonb;$o$,
     $n$declare g record; v_gset jsonb; v_ev uuid[]; v_maps jsonb;$n$),
    ('security.aer_container_submit_v1(uuid[],text,text)',
     $o$  while i <= cardinality(v_ev) loop
    v_chunk := v_ev[i : i + v_max - 1]; v_job := gen_random_uuid();
    insert into pipeline.reader_submissions (job_id, provider_ids, route, pilot_tag, items, reader_version, requested_by, reason)
    values (v_job, v_provs, 'entry_tables_v1', 'aer-entry-tables', cardinality(v_chunk), v_ver, coalesce(p_by, current_user), p_reason);
    perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', 'entry_tables_v1',
      'evidence_ids', to_jsonb(v_chunk), 'settings', v_settings, 'reader_version', v_ver, 'requested_by', coalesce(p_by, 'aer-container'), 'reason', p_reason));
    v_jobs := v_jobs || to_jsonb(v_job); i := i + v_max;
  end loop;
$o$,
     $n$  -- v7.2 close item 5: each source's own entry minimum and grade-scale rules (its provider, then its country, then global; security.reader_rule_v1);
  -- one job set per rule set, so every stored page is read with its own university's rules (the job snapshot carries the group's values)
  for g in
    select x.mp, x.gp, array_agg(x.ev order by x.ev) evs
      from (select s.ev, coalesce(security.reader_rule_v1(s.pid, 'aer', 'minimum_patterns', null), '[]'::jsonb) mp,
                   coalesce(security.reader_rule_v1(s.pid, 'aer', 'grade_scale_patterns', null), '[]'::jsonb) gp
              from (select distinct on (s0.evidence_id) s0.evidence_id ev, s0.provider_id pid from pipeline.entry_matrix_sources s0
                     where s0.id = any (p_source_ids) and s0.evidence_id = any (v_ev) order by s0.evidence_id, s0.provider_id) s) x
     group by x.mp, x.gp
  loop
    v_gset := v_settings || jsonb_build_object('minimum_patterns', g.mp, 'grade_scale_patterns', g.gp);
    i := 1;
    while i <= cardinality(g.evs) loop
      v_chunk := g.evs[i : i + v_max - 1]; v_job := gen_random_uuid();
      insert into pipeline.reader_submissions (job_id, provider_ids, route, pilot_tag, items, reader_version, requested_by, reason)
      values (v_job, v_provs, 'entry_tables_v1', 'aer-entry-tables', cardinality(v_chunk), v_ver, coalesce(p_by, current_user), p_reason);
      perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', 'entry_tables_v1',
        'evidence_ids', to_jsonb(v_chunk), 'settings', v_gset, 'reader_version', v_ver, 'requested_by', coalesce(p_by, 'aer-container'), 'reason', p_reason));
      v_jobs := v_jobs || to_jsonb(v_job); i := i + v_max;
    end loop;
  end loop;
$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'v7.2 close item 5: an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 'v7.2 close item 5: edit not applied to %', e.sig; end if;
  end loop;
end $edit$;

-- read back (in this transaction): a country row is read after the provider row and before the global row; a key changes only when a country row exists
do $post$
declare v_p uuid; v_cc text; v_key text; v_k0 text; v_k1 text; v_g jsonb;
begin
  select p.id, c.iso_alpha2 into v_p, v_cc from catalogue.providers p join ref.countries c on c.id = p.country_id
   where not exists (select 1 from pipeline.reader_rules r where r.provider_id = p.id)
     and not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = p.id) order by p.id limit 1;
  select k.rule_key into v_key from pipeline.reader_rule_keys k where k.field = 'english' and k.value_kind = 'regex_list' order by k.sort limit 1;
  v_g := security.reader_rule_v1(v_p, 'english', v_key, null);
  v_k0 := security.d74_job_inputs_key_v1(v_p, 'english', 2000, 'probe');
  perform security.reader_rule_apply_v2('country', null, v_cc, 'english', v_key, '["probe-country-value"]'::jsonb, 'v7.2 close item 5 read-back', null);
  if security.reader_rule_v1(v_p, 'english', v_key, null) is distinct from '["probe-country-value"]'::jsonb then
    raise exception 'v7.2 close item 5 read-back: the country row is not read for a provider of that country';
  end if;
  v_k1 := security.d74_job_inputs_key_v1(v_p, 'english', 2000, 'probe');
  if v_k0 = v_k1 then raise exception 'v7.2 close item 5 read-back: the re-judgement key does not see the country row'; end if;
  perform security.reader_rule_apply_v2('country', null, v_cc, 'english', v_key, null, 'v7.2 close item 5 read-back', null);
  if security.reader_rule_v1(v_p, 'english', v_key, null) is distinct from v_g then raise exception 'v7.2 close item 5 read-back: retiring the country row does not restore the value'; end if;
  -- the probe rows are removed with the transaction's own savepoint below; nothing is kept
  raise exception using errcode = 'P0001', message = 'v7.2-close-item5-probe-ok';
exception when others then
  if sqlerrm <> 'v7.2-close-item5-probe-ok' then raise; end if;
end $post$;
