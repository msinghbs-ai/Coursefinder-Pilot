-- CF-247 s1522 (S1-Build; Platform Admin via Gemini Coordination 1 Dec 2026 22:13 AEDT, "MOCKUP v2 BUILD ACCEPTED & BOARDS 4-8G SEQUENCE": "1. S1-Build
-- adds the pdf_template field on proposal versions. 2. Then S2-Portal-UI builds boards 4 to 8G as one consolidated PR"; SS-Programme-Control 22:58).
-- 1. pipeline.portal_proposal_versions gains pdf_template (a new column beside; nothing renamed). It is stored beside the version's other fields, not
--    inside a JSON other lanes edit (branch operations design section 8).
-- 2. The templates offered are the portal setting pdf_templates (G2, a list, first = default; Templates A and B of Mockup v2 boards 4 to 8G).
--    No template list is written into code.
-- 3. public.portal_proposal_save_v1 takes an optional pdf_template: a code the setting lists is saved on the new version; none given keeps the
--    previous version's choice; an unknown code is refused (INVALID_INPUT). pipeline.portal_proposal_json_v1 returns pdf_template (the version's, or
--    the setting's first when none was chosen), pdf_templates (the setting) and each listed version's pdf_template.
-- 4. Mockup v2 (accepted 1 Dec 2026 22:13 AEDT: "A Study Square (logo colours) theme is the default; the other five themes are kept"): the portal
--    setting themes lists studysquare first (S2-Portal-UI #1845 21be1f2 reads the first as the default; letters-only code, s1210 check).
-- G1: no job. G2: both lists are settings. G3: not the consumer API (portal functions); 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: public.portal_proposal_save_v1 (md5 e20b8c0f8f97cf89f027c377d009712c) and pipeline.portal_proposal_json_v1 (md5 0ea205d6cf560fca403172fc976e5427),
--           each by one guarded text edit.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the column and function edits

create temp table s1522_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from pipeline.portal_proposal_versions) versions;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'pdf_templates', 'Portal: proposal PDF templates a counsellor can choose',
   'The PDF templates offered when a proposal is exported (Mockup v2 boards 4 to 8G). The first is the default for a version where none was chosen. A template not in this list is refused.',
   'list', '["a", "b"]'::jsonb, null, null, 'templates', 6172, 'Portal', 'public.portal_proposal_save_v1; pipeline.portal_proposal_json_v1', 'CF-247 s1522 (Platform Admin 1 Dec 2026 22:13, Mockup v2 boards 4 to 8G)')
on conflict do nothing;

alter table pipeline.portal_proposal_versions add column if not exists pdf_template text;
comment on column pipeline.portal_proposal_versions.pdf_template is 'CF-247 s1522: the PDF template chosen for this version (a code of the portal setting pdf_templates); null means the setting''s first.';

create or replace function pipeline.portal_pdf_template_v1(p_requested text, p_proposal uuid) returns text
language plpgsql stable security definer set search_path to ''
as $f$
-- CF-247 s1522: the template a new proposal version keeps: a listed code as asked, else the previous version's choice; an unknown code is refused
declare v_req text := nullif(btrim(coalesce(p_requested, '')), ''); v_list jsonb;
begin
  if v_req is null then
    return (select x.pdf_template from pipeline.portal_proposal_versions x where x.proposal_id = p_proposal order by x.version desc limit 1);
  end if;
  select s.value into v_list from pipeline.platform_toolset_settings s where s.toolset_key = 'portal' and s.key = 'pdf_templates';
  if jsonb_typeof(v_list) <> 'array' or not (v_list ? v_req) then raise exception 'INVALID_INPUT: unknown PDF template %', left(v_req, 40); end if;
  return v_req;
end $f$;
comment on function pipeline.portal_pdf_template_v1(text, uuid) is 'CF-247 s1522: the pdf_template a new proposal version stores: the requested code when the portal setting pdf_templates lists it, else the previous version''s; an unknown code is refused.';
revoke all on function pipeline.portal_pdf_template_v1(text, uuid) from public, anon, authenticated;

do $r$
declare d1 text := pg_get_functiondef('public.portal_proposal_save_v1(jsonb)'::regprocedure);
        d2 text := pg_get_functiondef('pipeline.portal_proposal_json_v1(uuid)'::regprocedure);
        o1a text := 'message_to_student, internal_note, refreshed_from, saved_after_other_edit)';
        o1b text := 'end, v_forced);';
        o2a text := '''message_to_student'', v_v.message_to_student, ''internal_note'', v_v.internal_note,';
        o2b text := '''saved_after_other_edit'', x.saved_after_other_edit)';
begin
  if position('s1522' in d1) > 0 then raise notice 's1522: already applied'; return; end if;
  if md5(d1) <> 'e20b8c0f8f97cf89f027c377d009712c' then raise exception 'pre-check: portal_proposal_save_v1 changed since it was read (live md5 %)', md5(d1); end if;
  if md5(d2) <> '0ea205d6cf560fca403172fc976e5427' then raise exception 'pre-check: portal_proposal_json_v1 changed since it was read (live md5 %)', md5(d2); end if;
  if (length(d1) - length(replace(d1, o1a, ''))) / length(o1a) <> 1 or (length(d1) - length(replace(d1, o1b, ''))) / length(o1b) <> 1 then raise exception 'pre-check: save insert not where it was read'; end if;
  if (length(d2) - length(replace(d2, o2a, ''))) / length(o2a) <> 1 or (length(d2) - length(replace(d2, o2b, ''))) / length(o2b) <> 1 then raise exception 'pre-check: json fields not where they were read'; end if;
  execute replace(replace(d1, o1a, 'message_to_student, internal_note, refreshed_from, saved_after_other_edit, pdf_template)'),
                  o1b, 'end, v_forced, pipeline.portal_pdf_template_v1(v_a->>''pdf_template'', v_p.id));  -- s1522: the version''s PDF template');
  execute replace(replace(d2, o2a, o2a || '
    ''pdf_template'', coalesce(v_v.pdf_template, (select s.value->>0 from pipeline.platform_toolset_settings s where s.toolset_key = ''portal'' and s.key = ''pdf_templates'')),  -- s1522
    ''pdf_templates'', coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = ''portal'' and s.key = ''pdf_templates''), ''[]''::jsonb),'),
                  o2b, '''saved_after_other_edit'', x.saved_after_other_edit, ''pdf_template'', x.pdf_template)');
end $r$;

-- Mockup v2: the Study Square theme is the default (first); the other five are kept
do $t$
declare v_before jsonb := (select value from pipeline.platform_toolset_settings where toolset_key = 'portal' and key = 'themes');
        v_after jsonb := '["studysquare", "indigo", "ocean", "forest", "plum", "graphite"]'::jsonb;
        v_reason text := 'CF-247 s1522: Mockup v2 accepted by the Platform Admin 1 Dec 2026 22:13 AEDT (Study Square logo colours the default; the other five kept)';
begin
  if v_before is distinct from v_after then
    update pipeline.platform_toolset_settings set value = v_after, reason = v_reason, updated_at = now() where toolset_key = 'portal' and key = 'themes';
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('toolsets', 'setting', 'portal.themes', jsonb_build_object('before', v_before, 'after', v_after, 'reason', v_reason, 'via', 'CF-247 s1522 migration'), null);
  end if;
end $t$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); j jsonb;
begin
  select * into b from s1522_before;
  if position('portal_pdf_template_v1' in pg_get_functiondef('public.portal_proposal_save_v1(jsonb)'::regprocedure)) = 0 then raise exception 'post-check: save edit not in place'; end if;
  j := pipeline.portal_proposal_json_v1((select proposal_id from pipeline.portal_proposal_versions order by edited_at desc limit 1));
  if j is not null and (j->>'pdf_template' is null or jsonb_typeof(j->'pdf_templates') <> 'array') then raise exception 'post-check: json read %', j; end if;
  if (select count(*) from pipeline.portal_proposal_versions) <> b.versions then raise exception 'post-check: versions changed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
