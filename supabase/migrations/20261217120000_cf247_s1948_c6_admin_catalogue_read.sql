-- CF-247 s1948 step 2: C6 public.admin_catalogue_v1, the new Admin's native Catalogue read (UI-AdminCatalogueOperationsParity).
-- Approval (RULE 0.1): Platform Admin, 14 Dec 2026 11:01 AEDT, "Approve both UI-ReportedDataGapsInbox and UI-AdminCatalogueOperationsParity"
--   (PC-V73-20261214-03); continued by PC-V73-20261214-17 item 3. Design: admin docs/platform/globaled-pim/v7.3/admin-catalogue-c6-design.md.
-- Routing confirmed on live through a rolled-back rehearsal probe (14 Dec 2026, run 49224832316): public.admin_read sends courses_page to
--   security.admin_course_page_fast, campuses_page to security.admin_campuses_page_v2, providers_page and scholarships_page to
--   security.admin_catalogue_page, and composes the four detail reads itself.
-- What changes (read only; generic; no catalogue value; no consumer object; nothing dropped):
--   public.admin_catalogue_v1(kind, args) answers the four Catalogue lists by calling those same page functions, and the four detail reads by
--   calling public.admin_read for that detail operation, so the new Admin gets the current Admin's answers without sending admin_read from
--   the browser (s1700). Rank 3 (Curator, the new Admin's entry role) on the server; an unknown kind is refused. Page sizes are the page
--   functions' own (G2); C6 adds no number.
-- Replaces: nothing (new read).
-- Retires: nothing.

do $guard$ begin
  perform 'security.admin_course_page_fast(jsonb)'::regprocedure;
  perform 'security.admin_campuses_page_v2(jsonb)'::regprocedure;
  perform 'security.admin_catalogue_page(text,jsonb)'::regprocedure;
  perform 'public.admin_read(text,jsonb)'::regprocedure;
end $guard$;

create or replace function public.admin_catalogue_v1(p_kind text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $c$
declare
  v_args jsonb := coalesce(p_args, '{}'::jsonb);
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then
    raise exception using errcode = '42501', message = 'Access to the catalogue is not permitted';
  end if;
  case p_kind
    when 'courses_page' then return security.admin_course_page_fast(v_args);
    when 'campuses_page' then return security.admin_campuses_page_v2(v_args);
    when 'providers_page', 'scholarships_page' then return security.admin_catalogue_page(p_kind, v_args);
    when 'course_detail', 'provider_detail', 'campus_detail', 'scholarship_detail' then
      return public.admin_read(p_kind, jsonb_build_object('id', v_args->>'id'));
    else
      raise exception using errcode = '22023', message = 'INVALID_INPUT: unknown catalogue kind';
  end case;
end
$c$;
revoke all on function public.admin_catalogue_v1(text, jsonb) from public, anon;
grant execute on function public.admin_catalogue_v1(text, jsonb) to authenticated;
comment on function public.admin_catalogue_v1(text, jsonb) is
  'CF-247 s1948 C6: the new Admin''s Catalogue read. Lists call the same page functions as the current Admin''s admin_read; details call admin_read for that one detail. Read only; rank 3 on the server.';

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, retire_after, usage, note, registered_at, updated_at)
values ('function', 'public.admin_catalogue_v1', 'Platform', 'Admin', 'New Admin Catalogue read (C6), same answers as the current Admin', 'active', '{}', null, 's1948', null, '{}'::jsonb, 'CF-247 s1948 UI-AdminCatalogueOperationsParity', now(), now())
on conflict (kind, name) do update set purpose = excluded.purpose, note = coalesce(pipeline.component_register.note || ' | ', '') || excluded.note, updated_at = now();
