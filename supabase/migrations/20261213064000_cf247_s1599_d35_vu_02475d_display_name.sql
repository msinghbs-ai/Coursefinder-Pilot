-- CF-247 s1599 (S1-Build, 4 Dec 2026; Platform Admin D35, 07:15 item 8; F3): the two providers named "Victoria University" are separate CRICOS
-- registrations: bac82321 is 00124K (Melbourne campuses: Footscray, St Albans, Sunshine, Werribee, City; 280 courses) and 0f5373c8 is 02475D
-- (VU Sydney and VU Brisbane campuses; 35 courses). The register name stays as canonical_name on both; only 0f5373c8's display name changes, so
-- the website, Zoho and the Admin screens show them apart. The AU CRICOS Layer 1 writer sets display_name only when it creates a provider, so
-- this name is kept. Nothing is deleted or merged.
-- Replaces: nothing. Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer API shape unchanged (one value of an existing column).

do $d35$
declare v_old text;
begin
  select display_name into v_old from catalogue.providers where id = '0f5373c8-d724-4303-9267-739530a5ce53' and stable_key = 'provider:cricos:02475d' for update;
  if v_old is null then raise exception 's1599 pre-check: provider 0f5373c8 (CRICOS 02475D) not found'; end if;
  if v_old = 'Victoria University' then
    update catalogue.providers set display_name = 'Victoria University (Sydney and Brisbane)', updated_at = now() where id = '0f5373c8-d724-4303-9267-739530a5ce53';
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('providers', 'rename', 'provider: 0f5373c8-d724-4303-9267-739530a5ce53',
            jsonb_build_object('field', 'display_name', 'old', v_old, 'new', 'Victoria University (Sydney and Brisbane)', 'cricos', '02475D',
                               'other_registration', jsonb_build_object('id', 'bac82321-ded7-4e10-a71d-b18f3ae4d1c7', 'cricos', '00124K'),
                               'reason', 'D35 (Platform Admin 4 Dec 2026 07:15): separate CRICOS registrations; renamed, nothing deleted'), null);
  end if;
end $d35$;
