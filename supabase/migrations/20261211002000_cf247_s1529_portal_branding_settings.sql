-- CF-247 s1529 (S1-Build; S1 consolidated prompt 2 Dec 2026 05:18 AEDT, Step 3; Platform Admin 05:2x: "Extend existing settings").
-- Admin › Settings › Portal UI & Branding (Platform Admin only). The Portal already reads every setting of toolset portal at sign-in
-- (public.portal_settings_v1), so a published change reaches the Portal on its next load with no redeploy and no edge cache to purge.
-- 1. New governed Portal settings (G2, each with a label, a reason on change and the Settings audit): brand logos and favicon, the two brand
--    colours, the announcement bar, header links, footer text and links, the Portal disclaimer banner, the entry and fee accuracy notice, the
--    proposal PDF disclaimer, CRICOS badges, fee display, default view and the study destination tabs. Match % pill and the country order
--    (priority_source_countries) already exist and are shown on the same screen.
-- 2. pipeline.portal_settings_drafts holds unpublished values; pipeline.portal_settings_defaults holds each value's starting point for
--    "Reset section". public.admin_portal_settings_v1: get (published, draft, default, recent audit), draft_set, draft_discard, reset_section
--    (drafts the defaults) and publish (with a reason: each draft goes through public.admin_toolsets_write, so ranges, kinds and the audit are
--    the existing ones; the publish itself is logged with its diff in pipeline.admin_control_events, area portal_settings).
-- 3. Storage bucket portal-brand (public, 512 KB, PNG, JPEG, WebP or ICO; no SVG): a Platform Admin uploads the brand images.
-- G1: no job. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: nothing.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the new objects

create temp table s1529_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if to_regprocedure('public.admin_toolsets_write(text,jsonb)') is null then raise exception 'pre-check: admin_toolsets_write missing'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'brand_logo_url', 'Portal branding: primary logo', 'The logo in the Portal menu and on proposal PDFs (an address on the Portal or the portal-brand store).', 'text', to_jsonb('/brand/study-square-logo.png'::text), null, null, null, 6300, 'Portal branding', 'portal app (Shell, ProposalSheet)', 'CF-247 s1529'),
  ('portal', 'brand_logo_compact_url', 'Portal branding: compact logo', 'The small logo for the phone header.', 'text', to_jsonb('/brand/study-square-logo.png'::text), null, null, null, 6301, 'Portal branding', 'portal app (Shell)', 'CF-247 s1529'),
  ('portal', 'brand_favicon_url', 'Portal branding: favicon', 'The browser tab icon.', 'text', to_jsonb('/brand/study-square-logo.png'::text), null, null, null, 6302, 'Portal branding', 'portal app (Shell)', 'CF-247 s1529'),
  ('portal', 'brand_color_primary', 'Portal branding: primary colour', 'The Study Square theme''s accent colour (#RRGGBB).', 'text', to_jsonb('#CC2034'::text), null, null, null, 6303, 'Portal branding', 'portal app (studysquare theme)', 'CF-247 s1529'),
  ('portal', 'brand_color_dark', 'Portal branding: dark colour', 'The Study Square theme''s dark colour (#RRGGBB).', 'text', to_jsonb('#484445'::text), null, null, null, 6304, 'Portal branding', 'portal app (studysquare theme)', 'CF-247 s1529'),
  ('portal', 'announcement_on', 'Portal header: show the announcement bar', 'Shows the announcement text in a bar above every Portal screen.', 'boolean', to_jsonb(false), null, null, null, 6310, 'Portal branding', 'portal app (Shell)', 'CF-247 s1529'),
  ('portal', 'announcement_text', 'Portal header: announcement text', 'One line shown in the announcement bar when it is switched on.', 'text', to_jsonb('Welcome to the StudySearch Portal.'::text), null, null, null, 6311, 'Portal branding', 'portal app (Shell)', 'CF-247 s1529'),
  ('portal', 'header_links', 'Portal header: links', 'Links in the Portal header, each {"label": "...", "url": "https://..."}.', 'list', '[]'::jsonb, null, null, 'links', 6312, 'Portal branding', 'portal app (Shell)', 'CF-247 s1529'),
  ('portal', 'footer_text', 'Portal footer: text', 'The line at the foot of every Portal screen.', 'text', to_jsonb('© Study Square. Published course information: confirm with the provider before you apply.'::text), null, null, null, 6320, 'Portal branding', 'portal app (Shell)', 'CF-247 s1529'),
  ('portal', 'footer_links', 'Portal footer: links', 'Links at the foot of every Portal screen, each {"label": "...", "url": "https://..."}.', 'list', '[]'::jsonb, null, null, 'links', 6321, 'Portal branding', 'portal app (Shell)', 'CF-247 s1529'),
  ('portal', 'disclaimer_banner_on', 'Portal: show the disclaimer banner', 'Shows the Portal disclaimer above the search results.', 'boolean', to_jsonb(false), null, null, null, 6322, 'Portal branding', 'portal app (Courses)', 'CF-247 s1529'),
  ('portal', 'disclaimer_banner_text', 'Portal: disclaimer banner text', 'The Portal-wide disclaimer.', 'text', to_jsonb('StudySearch shows information published by each provider. It is not an offer of a place or an assessment of eligibility.'::text), null, null, null, 6323, 'Portal branding', 'portal app (Courses)', 'CF-247 s1529'),
  ('portal', 'accuracy_notice', 'Portal: entry and fee accuracy notice', 'Shown under course results and in Course details.', 'text', to_jsonb('Fees, intakes and entry requirements are published by each provider and can change. Confirm with the provider before you apply or pay.'::text), null, null, null, 6324, 'Portal branding', 'portal app (Courses, Course details)', 'CF-247 s1529'),
  ('portal', 'proposal_pdf_disclaimer', 'Proposal PDF: disclaimer', 'The sentence after the general or personalised line on every proposal PDF page.', 'text', to_jsonb('Fees, intakes and entry requirements are published by each provider and can change. Confirm with the provider before you apply or pay.'::text), null, null, null, 6325, 'Portal branding', 'portal app (ProposalSheet)', 'CF-247 s1529'),
  ('portal', 'cricos_badges', 'Portal display: national course code badges', 'Shows the CRICOS (or NZQA, MTCU) code beside course titles.', 'boolean', to_jsonb(true), null, null, null, 6330, 'Portal branding', 'portal app (cards, rows)', 'CF-247 s1529'),
  ('portal', 'fee_display', 'Portal display: fee shown on cards', 'per_year, total (per year times the length) or both.', 'text', to_jsonb('per_year'::text), null, null, null, 6331, 'Portal branding', 'portal app (Courses)', 'CF-247 s1529'),
  ('portal', 'default_view', 'Portal display: default results view', 'cards or list, for anyone who has not chosen one.', 'text', to_jsonb('cards'::text), null, null, null, 6332, 'Portal branding', 'portal app (Courses, Saved)', 'CF-247 s1529'),
  ('portal', 'destination_tabs', 'Portal display: study destination tabs', 'The destination codes shown as Study in tabs, in order; an empty list shows every destination the data holds.', 'list', '[]'::jsonb, null, null, 'country codes', 6333, 'Portal branding', 'portal app (Study in)', 'CF-247 s1529')
on conflict do nothing;

create table if not exists pipeline.portal_settings_defaults (
  key text primary key,
  value jsonb not null,
  section text not null
);
comment on table pipeline.portal_settings_defaults is 'CF-247 s1529: the starting value of each setting on Settings › Portal UI & Branding, used by Reset section (drafted, then published with a reason).';
alter table pipeline.portal_settings_defaults enable row level security;
revoke all on table pipeline.portal_settings_defaults from public, anon, authenticated;
insert into pipeline.portal_settings_defaults (key, value, section)
select s.key, s.value, case when s.key like 'brand_%' or s.key in ('announcement_on', 'announcement_text', 'header_links') then 'brand'
                            when s.key in ('footer_text', 'footer_links', 'disclaimer_banner_on', 'disclaimer_banner_text', 'accuracy_notice', 'proposal_pdf_disclaimer') then 'footer'
                            else 'display' end
  from pipeline.platform_toolset_settings s
 where s.toolset_key = 'portal' and s.key in ('brand_logo_url', 'brand_logo_compact_url', 'brand_favicon_url', 'brand_color_primary', 'brand_color_dark', 'announcement_on', 'announcement_text',
       'header_links', 'footer_text', 'footer_links', 'disclaimer_banner_on', 'disclaimer_banner_text', 'accuracy_notice', 'proposal_pdf_disclaimer', 'cricos_badges', 'fee_display',
       'default_view', 'destination_tabs', 'match_pill', 'priority_source_countries', 'themes')
on conflict (key) do nothing;

create table if not exists pipeline.portal_settings_drafts (
  key text primary key,
  value jsonb not null,
  updated_by uuid,
  updated_at timestamptz not null default now()
);
comment on table pipeline.portal_settings_drafts is 'CF-247 s1529: unpublished values from Settings › Portal UI & Branding; Publish writes them through admin_toolsets_write with a reason and clears them.';
alter table pipeline.portal_settings_drafts enable row level security;
revoke all on table pipeline.portal_settings_drafts from public, anon, authenticated;

create or replace function public.admin_portal_settings_v1(p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s1529: Settings › Portal UI & Branding (Platform Admin only): read, draft, reset a section and publish through the existing settings write
declare
  a jsonb := coalesce(p_args, '{}'::jsonb);
  v_uid uuid := auth.uid();
  v_key text := a->>'key';
  v_val jsonb := a->'value';
  v_reason text := left(btrim(coalesce(a->>'reason', '')), 300);
  v_kind text; v_n int := 0; v_diff jsonb := '[]'::jsonb; r record; v_res jsonb;
begin
  if v_uid is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  if p_action = 'get' then
    return jsonb_build_object(
      'settings', coalesce((select jsonb_agg(jsonb_build_object('key', s.key, 'label', s.label, 'help', s.help, 'kind', s.kind, 'value', s.value,
                     'draft', dr.value, 'default', df.value, 'section', df.section, 'updated_at', s.updated_at, 'reason', s.reason) order by s.sort)
                    from pipeline.portal_settings_defaults df join pipeline.platform_toolset_settings s on s.toolset_key = 'portal' and s.key = df.key
                    left join pipeline.portal_settings_drafts dr on dr.key = df.key), '[]'::jsonb),
      'audit', coalesce((select jsonb_agg(jsonb_build_object('at', e.created_at, 'by', pipeline.portal_user_label_v1(e.actor), 'action', e.action, 'target', e.target, 'detail', e.detail) order by e.created_at desc)
                    from (select * from pipeline.admin_control_events e where e.area = 'portal_settings' order by e.created_at desc limit 30) e), '[]'::jsonb));  -- fixed: the screen's recent list
  elsif p_action = 'draft_set' then
    select s.kind into v_kind from pipeline.platform_toolset_settings s join pipeline.portal_settings_defaults d on d.key = s.key where s.toolset_key = 'portal' and s.key = v_key;
    if v_kind is null then raise exception 'INVALID_INPUT: not a Portal UI & Branding setting'; end if;
    if v_val is null then raise exception 'INVALID_INPUT: give a value'; end if;
    if v_kind = 'boolean' and jsonb_typeof(v_val) <> 'boolean' then raise exception 'INVALID_INPUT: true or false'; end if;
    if v_kind = 'list' and jsonb_typeof(v_val) <> 'array' then raise exception 'INVALID_INPUT: a list is needed'; end if;
    if v_kind = 'text' and (jsonb_typeof(v_val) <> 'string' or length(btrim(v_val #>> '{}')) = 0) then raise exception 'INVALID_INPUT: text cannot be empty'; end if;
    if v_key in ('brand_color_primary', 'brand_color_dark') and (v_val #>> '{}') !~ '^#[0-9A-Fa-f]{6}$' then raise exception 'INVALID_INPUT: a colour is #RRGGBB'; end if;
    if v_key = 'fee_display' and (v_val #>> '{}') not in ('per_year', 'total', 'both') then raise exception 'INVALID_INPUT: per_year, total or both'; end if;
    if v_key = 'default_view' and (v_val #>> '{}') not in ('cards', 'list') then raise exception 'INVALID_INPUT: cards or list'; end if;
    if v_key in ('brand_logo_url', 'brand_logo_compact_url', 'brand_favicon_url') and (v_val #>> '{}') !~ '^(/[A-Za-z0-9._/-]+|https://[^\s"<>]+)$' then raise exception 'INVALID_INPUT: an https address or a Portal path'; end if;
    if v_key in ('header_links', 'footer_links') and exists (select 1 from jsonb_array_elements(v_val) x
         where jsonb_typeof(x) <> 'object' or length(btrim(coalesce(x->>'label', ''))) = 0 or coalesce(x->>'url', '') !~ '^https://[^\s"<>]+$') then
      raise exception 'INVALID_INPUT: each link has a label and an https address';
    end if;
    if v_key in ('destination_tabs', 'priority_source_countries') and exists (select 1 from jsonb_array_elements_text(v_val) x where x !~ '^[A-Z]{2}$') then
      raise exception 'INVALID_INPUT: two-letter country codes';
    end if;
    insert into pipeline.portal_settings_drafts (key, value, updated_by) values (v_key, v_val, v_uid)
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
    return jsonb_build_object('ok', true, 'key', v_key, 'draft', v_val);
  elsif p_action = 'draft_discard' then
    delete from pipeline.portal_settings_drafts d where v_key is null or d.key = v_key;
    get diagnostics v_n = row_count;
    return jsonb_build_object('ok', true, 'discarded', v_n);
  elsif p_action = 'reset_section' then
    insert into pipeline.portal_settings_drafts (key, value, updated_by)
    select d.key, d.value, v_uid from pipeline.portal_settings_defaults d where d.section = a->>'section'
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
    get diagnostics v_n = row_count;
    return jsonb_build_object('ok', true, 'drafted', v_n);
  elsif p_action = 'publish' then
    if length(v_reason) < 4 then raise exception 'INVALID_INPUT: give a reason (it is kept with the change)'; end if;
    for r in select d.key, d.value, s.value as before from pipeline.portal_settings_drafts d
               join pipeline.platform_toolset_settings s on s.toolset_key = 'portal' and s.key = d.key order by d.key loop
      if r.value is distinct from r.before then
        v_res := public.admin_toolsets_write('setting', jsonb_build_object('toolset', 'portal', 'key', r.key, 'value', r.value, 'reason', v_reason));
        if coalesce((v_res->>'ok')::boolean, true) = false then raise exception 'publish refused for %: %', r.key, v_res; end if;
        v_diff := v_diff || jsonb_build_object('key', r.key, 'before', r.before, 'after', r.value);
        v_n := v_n + 1;
      end if;
    end loop;
    delete from pipeline.portal_settings_drafts;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_settings', 'publish', v_n || ' settings', jsonb_build_object('changes', v_diff, 'reason', v_reason, 'change', 's1529'), v_uid);
    return jsonb_build_object('ok', true, 'published', v_n, 'changes', v_diff);
  end if;
  raise exception 'INVALID_INPUT: action is get, draft_set, draft_discard, reset_section or publish';
end $function$;
revoke all on function public.admin_portal_settings_v1(text, jsonb) from public, anon;
grant execute on function public.admin_portal_settings_v1(text, jsonb) to authenticated;
comment on function public.admin_portal_settings_v1(text, jsonb) is 'CF-247 s1529: Settings › Portal UI & Branding (Platform Admin): get, draft_set, draft_discard, reset_section, publish (each value through admin_toolsets_write, with a reason; logged in admin_control_events area portal_settings).';

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('portal-brand', 'portal-brand', true, 524288, array['image/png', 'image/jpeg', 'image/webp', 'image/x-icon', 'image/vnd.microsoft.icon'])  -- fixed: a brand image's size limit
on conflict (id) do nothing;
create policy "portal_brand_platform_admin_insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'portal-brand' and coalesce(security.current_role_rank(), 0) >= 6);
create policy "portal_brand_platform_admin_update" on storage.objects for update to authenticated
  using (bucket_id = 'portal-brand' and coalesce(security.current_role_rank(), 0) >= 6)
  with check (bucket_id = 'portal-brand' and coalesce(security.current_role_rank(), 0) >= 6);

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1529_before;
  if (select count(*) from pipeline.portal_settings_defaults) < 18 then raise exception 'post-check: defaults %', (select count(*) from pipeline.portal_settings_defaults); end if;
  if not exists (select 1 from storage.buckets where id = 'portal-brand' and public) then raise exception 'post-check: bucket'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
