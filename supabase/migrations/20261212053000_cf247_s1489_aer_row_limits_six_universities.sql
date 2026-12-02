-- CF-247 s1489 (2 Dec 2026, S2-Build; Platform Admin decision 2 Dec 2026 20:25 AEDT, asked in this session: "Raise all six to 19"; prompt 20:13 AEDT
-- "Reader, Parser & Row-Rule Fixes", reason 3 "E13 row limit / truncation"). Setting entry.max_rows_by_provider (Platform Admin decision 10 Nov 2026,
-- per-university limits from measured replay needs) kept six universities below the standard 19 rows a corrected course read may keep. Measured live at
-- 2 Dec 2026 20:15 AEDT on the latest refused corrected read of each course read since 13 Nov: 134 reads were cut at the row limit; 48 of them are at these
-- six and fit within 19 (Deakin 7 -> 19: 23 courses, p90 13 rows; UNSW 9 -> 19: 15, p90 21; Adelaide 7 -> 19: 6, p90 34; ANU 11 -> 19: 2; MIT 8 -> 19: 1;
-- AUT 11 -> 19: 1). Their entries are raised to 19. RMIT and Monash stay at 19; EIT and Ara stay at 7 (not part of the decision). The admission bar is
-- unchanged: every kept row still needs 0.8 confidence and an 8-character quote proven on the page, and the read still goes through every gate. Nothing is
-- re-read or admitted here; the courses fit on their next corrected read. Grade tables and very long pages (the other 86) belong to the matrix route and
-- are not changed here.
-- G1: no job. G2: a setting row, changed with its reason. G3: no frozen object. Locks, cron, admitted rows and spend unchanged.
-- Replaces: nothing
-- Retires: nothing

do $pre$
begin
  if md5((select value::text from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'entry.max_rows_by_provider')) <> 'a4cce093b455b0fe8c9ce25080318171' then
    raise exception 'CF-247 s1489: entry.max_rows_by_provider is not the value this change was written against';
  end if;
end $pre$;

create temp table s1489_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
         (select count(*) from catalogue.course_entry_requirements where status = 'active') active_rows;

update pipeline.platform_toolset_settings
   set value = '["8e1adb6c-e069-43db-9584-bd054255e702=19", "543b87b8-f0dd-4bc7-80d6-76252cfaabec=19", "39301fa8-bff2-4389-bbcd-32d8415fae04=19", "e47a940d-186f-4a17-bb22-2b794b73248c=19", "22657140-1cb0-4fa7-91df-90518ea8b35b=19", "becd7287-5ede-4a62-800e-b2cd15d62c33=19", "de2201a1-69ee-40ff-b6aa-0e54e535e6c0=19", "ea5a3fa6-31f4-4553-9cfd-6bff49c36a6b=7", "87576ec2-c4b0-4a00-ab94-64422c77d545=7", "c5c5d225-3d4c-4e41-8275-78eddd261073=19"]'::jsonb,
       reason = 'Platform Admin decision 2 Dec 2026 20:25 AEDT (CF-247 s1489): AUT, ANU, UNSW, MIT, Adelaide and Deakin raised to 19 from measured refusals (48 corrected reads cut at the row limit fit within 19); RMIT and Monash 19; EIT and Ara 7. Previously: Platform Admin decision 10 Nov 2026 (AER recovery pack, decision 2)'
 where toolset_key = 'pipeline' and key = 'entry.max_rows_by_provider';

do $p$
declare b record;
begin
  select * into b from s1489_before;
  if security.course_entry_max_rows_v1('c5c5d225-3d4c-4e41-8275-78eddd261073') <> 19 or security.course_entry_max_rows_v1('22657140-1cb0-4fa7-91df-90518ea8b35b') <> 19
     or security.course_entry_max_rows_v1('de2201a1-69ee-40ff-b6aa-0e54e535e6c0') <> 19 or security.course_entry_max_rows_v1('e47a940d-186f-4a17-bb22-2b794b73248c') <> 19
     or security.course_entry_max_rows_v1('becd7287-5ede-4a62-800e-b2cd15d62c33') <> 19 or security.course_entry_max_rows_v1('39301fa8-bff2-4389-bbcd-32d8415fae04') <> 19 then
    raise exception 'post-check: a raised university does not read 19';
  end if;
  if security.course_entry_max_rows_v1('ea5a3fa6-31f4-4553-9cfd-6bff49c36a6b') <> 7 or security.course_entry_max_rows_v1('87576ec2-c4b0-4a00-ab94-64422c77d545') <> 7 then raise exception 'post-check: EIT or Ara changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron
     or (select count(*) from catalogue.course_entry_requirements where status = 'active') <> b.active_rows then raise exception 'post-check: locks, cron or admitted rows changed'; end if;
  if (security.consumer_api_check_v1()->>'functions')::int <> 75 then raise exception 'post-check: consumer API changed'; end if;
end $p$;
