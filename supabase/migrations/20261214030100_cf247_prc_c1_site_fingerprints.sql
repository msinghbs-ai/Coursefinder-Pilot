-- CF-247 PR-C item C1 (9 Dec 2026, S2-Build; COORD-20261209-023; PR-C approved by name by the Platform Admin 9 Dec 17:45 AEDT). Closes C4 and P7.
-- Site fingerprints for recipe reuse. A university's site fingerprint (the site software and its template, read from the first-party script
-- addresses of a stored page) lets a recipe proven on one university be tried on another with the same template. It was empty for 64 of 65
-- universities for two reasons, both fixed here:
--   1. it was kept only on a mapping version, and only written while a university run trialled recipes on a page its active version had
--      qualified, so 47 providers with verified script reads had 2 fingerprints. Fingerprints are now kept per provider in
--      pipeline.provider_site_fingerprints, written whenever a verified script read of a provider's own page finishes (trigger), and on demand
--      by security.site_fingerprint_refresh_v1;
--   2. the markers that name a site's software were written into security.page_site_fingerprint_v1 (three platforms only), so most sites gave
--      none. They are now reader rules: all.site_fingerprint_markers ("platform=regular expression whose first group is the template") and
--      all.site_fingerprint_ignored_templates. Today's three markers are COORD's values; another platform is one more row, not code.
-- The recipe trial (security.workflow_recipe_trial_v1) reads the new fingerprint and also matches source universities by their provider
-- fingerprint. A trial still only drafts a mapping for qualification; nothing is switched on by a match.
-- Guards: each live body is md5-checked and each edit point must be found exactly once. G1: no new job (a trigger and an on-demand function).
-- G2: no operational value. G3: no consumer object. No spend. No catalogue value. Nothing is dropped or deleted.
-- Replaces: security.workflow_recipe_trial_v1 (prosrc md5 b46dab3710e1d56ada171d4078afbc8b): fingerprint from security.page_site_fingerprint_v2 and
--   provider fingerprints; security.page_site_fingerprint_v1 is no longer called by it
-- Retires: security.page_site_fingerprint_v1 (replaced by security.page_site_fingerprint_v2; marked retiring in the component register)
set local lock_timeout = '5s';  -- fixed: lock wait for the table, trigger and function replaces

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'site_fingerprint_markers', 'Site software markers',
   'Pairs written "platform=regular expression" (case matters). The expression is tested on the address path of each first-party script of a stored page; its first group is the template. A page whose scripts give exactly one platform and template has that fingerprint. No row: no fingerprint.',
   'text_list', null, 1, 'pairs', 'security.page_site_fingerprint_v2 (provider_site_fingerprints, workflow_recipe_trial_v1)', true, 63, 'CF-247 PR-C C1'),
  ('all', 'site_fingerprint_ignored_templates', 'Templates that are not a fingerprint',
   'Template names a marker may give that are shared by every site of that software (for example a framework''s own page names); they are not a fingerprint.',
   'text_list', null, 0, 'names', 'security.page_site_fingerprint_v2', true, 64, 'CF-247 PR-C C1')
on conflict (field, rule_key) do nothing;

create table if not exists pipeline.provider_site_fingerprints (
  provider_id uuid primary key,
  platform text not null check (btrim(platform) <> ''),
  template text not null check (btrim(template) <> ''),
  evidence_id uuid not null,
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  source_url text not null,
  observed_at timestamptz not null default now()
);
comment on table pipeline.provider_site_fingerprints is 'CF-247 PR-C C1: each provider''s site fingerprint (site software and template) from its latest verified script read of one of its own stored pages, for recipe reuse across universities on the same template. Written by trigger provider_site_fingerprint_tg on pipeline.page_script_reads and by security.site_fingerprint_refresh_v1; read by security.workflow_recipe_trial_v1.';
create index if not exists provider_site_fingerprints_template_idx on pipeline.provider_site_fingerprints (platform, template);
alter table pipeline.provider_site_fingerprints enable row level security;
revoke all on table pipeline.provider_site_fingerprints from public, anon, authenticated;

-- a page's fingerprint from the marker rules: exactly one (platform, template) among its first-party script paths, else null
create or replace function security.page_site_fingerprint_v2(p_url text, p_scripts jsonb, p_provider uuid) returns jsonb
language sql stable security definer set search_path to ''
as $function$
  with assets as (
    select case when a ~ '^/[^/]' then a when lower(substring(a from '^https?://([^/?#]+)')) = lower(substring(p_url from '^https?://([^/?#]+)')) then regexp_replace(a, '^https?://[^/]+', '') end path
      from jsonb_array_elements_text(case when jsonb_typeof(p_scripts) = 'array' then p_scripts else '[]'::jsonb end) a
  ), rules as (
    select btrim(split_part(x, '=', 1)) platform, substr(x, strpos(x, '=') + 1) rx
      from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'site_fingerprint_markers', null)) = 'array'
                                          then security.reader_rule_v1(p_provider, 'all', 'site_fingerprint_markers', null) else '[]'::jsonb end) x
     where strpos(x, '=') > 1
  ), ignored as (
    select x from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'site_fingerprint_ignored_templates', null)) = 'array'
                                                 then security.reader_rule_v1(p_provider, 'all', 'site_fingerprint_ignored_templates', null) else '[]'::jsonb end) x
  ), markers as (
    select distinct r.platform, (regexp_match(a.path, r.rx))[1] template
      from assets a cross join rules r where a.path is not null and a.path ~ r.rx
  )
  select case when count(*) = 1 then jsonb_build_object('platform', min(platform), 'template', min(template)) end
    from markers where template is not null and btrim(template) <> '' and template not in (select x from ignored)
$function$;
revoke all on function security.page_site_fingerprint_v2(text,jsonb,uuid) from public,anon,authenticated,service_role;

-- record one verified script read's fingerprint for its provider (own pages only); returns the fingerprint or null
create or replace function security.site_fingerprint_record_v1(p_read uuid) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare r pipeline.page_script_reads; e pipeline.evidence_artifacts; v_provider uuid; fp jsonb;
begin
  select * into r from pipeline.page_script_reads where id = p_read;
  if r.id is null or r.state <> 'done' or r.sha256_matches is not true then return null; end if;
  select * into e from pipeline.evidence_artifacts where id = r.evidence_id;
  if e.id is null or coalesce(e.content_hash, '') !~ '^[0-9a-f]{64}$' then return null; end if;
  v_provider := coalesce(r.provider_id, pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id));
  if v_provider is null or security.provider_page_host_v1(v_provider, e.source_url) is distinct from 'own' then return null; end if;
  fp := security.page_site_fingerprint_v2(e.source_url, r.scripts, v_provider);
  if fp is null then return null; end if;
  insert into pipeline.provider_site_fingerprints as f (provider_id, platform, template, evidence_id, sha256, source_url, observed_at)
  values (v_provider, fp->>'platform', fp->>'template', e.id, e.content_hash, e.source_url, coalesce(r.finished_at, now()))
  on conflict (provider_id) do update set platform = excluded.platform, template = excluded.template, evidence_id = excluded.evidence_id,
    sha256 = excluded.sha256, source_url = excluded.source_url, observed_at = excluded.observed_at
   where excluded.observed_at >= f.observed_at;
  return fp || jsonb_build_object('provider_id', v_provider, 'evidence', e.id);
end $function$;
revoke all on function security.site_fingerprint_record_v1(uuid) from public,anon,authenticated,service_role;

create or replace function security.provider_site_fingerprint_tg_v1() returns trigger
language plpgsql security definer set search_path to ''
as $function$
begin
  if new.state = 'done' and new.sha256_matches is true then perform security.site_fingerprint_record_v1(new.id); end if;
  return new;
end $function$;
revoke all on function security.provider_site_fingerprint_tg_v1() from public,anon,authenticated,service_role;

do $do$
begin
  if not exists(select from pg_trigger where tgrelid = 'pipeline.page_script_reads'::regclass and tgname = 'provider_site_fingerprint_tg') then
    create trigger provider_site_fingerprint_tg after insert or update of state, sha256_matches on pipeline.page_script_reads
      for each row execute function security.provider_site_fingerprint_tg_v1();
  end if;
end
$do$;

-- on demand (COORD, after a marker rule changes): record the fingerprint of every verified script read, latest first, for one provider or all
create or replace function security.site_fingerprint_refresh_v1(p_provider uuid default null) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare x record; n int := 0; got int := 0;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  end if;
  for x in select pr.id from pipeline.page_script_reads pr where pr.state = 'done' and pr.sha256_matches is true
             and (p_provider is null or pr.provider_id = p_provider) order by pr.finished_at nulls first, pr.id loop
    n := n + 1;
    if security.site_fingerprint_record_v1(x.id) is not null then got := got + 1; end if;
  end loop;
  return jsonb_build_object('reads', n, 'fingerprinted', got, 'providers', (select count(*) from pipeline.provider_site_fingerprints));
end $function$;
revoke all on function security.site_fingerprint_refresh_v1(uuid) from public,anon,authenticated,service_role;

do $do$
declare
  v_def text; i int;
  olds text[] := array[
    $o$  fp:=security.page_site_fingerprint_v1(e.source_url,page.scripts);$o$,
    $o$where s.provider_id<>r.provider_id and v.site_fingerprint @> fp$o$];
  news text[] := array[
    $n$  fp:=security.page_site_fingerprint_v2(e.source_url,page.scripts,r.provider_id);  -- PR-C C1: markers from reader rules$n$,
    $n$where s.provider_id<>r.provider_id and (v.site_fingerprint @> fp or exists(select from pipeline.provider_site_fingerprints pf  -- PR-C C1
        where pf.provider_id=s.provider_id and (pf.platform,pf.template)=(fp->>'platform',fp->>'template')))$n$];
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_recipe_trial_v1(uuid)'::regprocedure) <> 'b46dab3710e1d56ada171d4078afbc8b' then
    raise exception 'C1: security.workflow_recipe_trial_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.workflow_recipe_trial_v1(uuid)'::regprocedure);
  for i in 1 .. array_length(olds, 1) loop
    if (length(v_def) - length(replace(v_def, olds[i], ''))) / length(olds[i]) <> 1 then
      raise exception 'C1: edit point % of workflow_recipe_trial_v1 is not found exactly once', i;
    end if;
    v_def := replace(v_def, olds[i], news[i]);
  end loop;
  execute v_def;
  if position('PR-C C1' in (select prosrc from pg_proc where oid = 'security.workflow_recipe_trial_v1(uuid)'::regprocedure)) = 0 then
    raise exception 'C1: edit not applied';
  end if;
end
$do$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaced_by, introduced_in, retire_after, note)
values ('function', 'security.page_site_fingerprint_v1(text,jsonb)', 'Engine', 'Workflows', 'Site fingerprint from three markers written in code',
        'retiring', 'security.page_site_fingerprint_v2(text,jsonb,uuid)', '20261214030100 (marked retiring)', current_date + 14,
        'CF-247 PR-C C1: markers moved to reader rules; no caller after workflow_recipe_trial_v1 moved to v2')
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, retire_after = excluded.retire_after,
  note = excluded.note, updated_at = now();
