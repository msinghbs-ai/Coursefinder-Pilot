-- CF-247 s1396 (S1-Build; PC-20261130-GDAM-UNBLOCK, Platform Admin 30 Nov 2026 10:37 AEDT: "Process Deakin 114205F 2027 tuition through the existing
-- fee-schedule writer after evidence qualification"; Admin #1293 comment 7264210071).
-- Evidence qualification (30 Nov 2026, S1-Build):
--   official PDF https://www.deakin.edu.au/__data/assets/pdf_file/0034/274669/deakin-international-course-guide.pdf, read directly ($0):
--   2,391,706 bytes, %PDF-1.7, SHA-256 618f7767e1709941ad789edd34ba4198e9fb09a4049eeabc6d6b3b58eadd45e8 (the same file as the producer's AU37 copy);
--   the 2027 International Course Guide (published June 2026); its course table prints the legend "FEE 2027 annual cost" and the row
--   "Master of Health Management H756 114205F ... AUD $45,200". The course page evidence 285d0291 is unchanged (no relink).
-- What it adds (data in the existing Decision 162 tables; no table, column or function shape changes):
--   1. One provider_fee_schedule source for Deakin University (CRICOS 00113B), the guide above.
--   2. Its Decision 162 qualification (international_fee; exact CRICOS course code within the provider; schedule kept as evidence with its
--      SHA-256), scoped to course 114205F: the worker registration (fee-schedule-etl v0.9.5, deakin_2027_course_guide) reads that code only.
--   svc_fee_schedule_apply keeps every existing check (bound active course, one amount per code, newer year current with the older year kept in
--   history, same year different amount to Layer 4). Locks are not touched; there is none on the course.
-- G1: no job. G2: no operational value. G3: 75/48 checked. $0. Nothing dropped or deleted.
-- Replaces: nothing.
-- Retires: nothing.

create temp table s1396_guard on commit drop as
select (select count(*) from cron.job where active) as cron_before, (select count(*) from pipeline.manual_locks) as locks_before;

do $e$
declare v jsonb := security.consumer_api_check_v1(); v_au uuid; v_sys uuid;
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  select c.id into v_au from ref.countries c where c.iso_alpha2 = 'AU';
  select s.system_id into v_sys from pipeline.sources s where s.source_type = 'provider_fee_schedule' and s.metadata->>'decision' = 'Decision 162' limit 1;
  if v_au is null or v_sys is null then raise exception 'pre-check: the Decision 162 fee schedule system or AU is missing'; end if;
  if (select stable_key from catalogue.providers where id = 'c5c5d225-3d4c-4e41-8275-78eddd261073') is distinct from 'provider:cricos:00113b' then
    raise exception 'pre-check: the Deakin provider is not CRICOS 00113B';
  end if;

  insert into pipeline.sources (url, label, status, metadata, system_id, country_id, trust_rank, provider_id, source_type)
  select 'https://www.deakin.edu.au/__data/assets/pdf_file/0034/274669/deakin-international-course-guide.pdf',
         'Deakin University 2027 International Course Guide (course tables: FEE 2027 annual cost)', 'active',
         jsonb_build_object('facts', jsonb_build_array('international_fee'), 'decision', 'Decision 162', 'course_identity', 'exact CRICOS course code within the provider',
                            'provider_cricos', '00113B', 'format', 'pdf', 'change', 's1396', 'scope_codes', jsonb_build_array('114205F'),
                            'sha256_at_qualification', '618f7767e1709941ad789edd34ba4198e9fb09a4049eeabc6d6b3b58eadd45e8'),
         v_sys, v_au, 95, 'c5c5d225-3d4c-4e41-8275-78eddd261073'::uuid, 'provider_fee_schedule'
   where not exists (select 1 from pipeline.sources s where s.source_type = 'provider_fee_schedule' and s.metadata->>'provider_cricos' = '00113B');

  insert into pipeline.course_fact_source_qualifications (notes, metadata, source_id, country_id, source_key, source_class, authority_name, provider_cricos, admitted_domains,
                                                          mapping_strategy, evidence_strategy, qualification_status)
  select 'Decision 162 step 2: deterministic fee-schedule parser (PDF row rule); PC-20261130-GDAM-UNBLOCK, Platform Admin 30 Nov 2026 10:37: course 114205F only',
         jsonb_build_object('gate', 'Decision-162-fee-schedule', 'qualified_at', now(), 'apply_admitted', true, 'search_admitted', false, 'scope_codes', jsonb_build_array('114205F'),
                            'change_control_ref', 'CF-CHG-20260915-247', 'identity_authority', false, 'change', 's1396'),
         s.id, v_au, 'au_00113b_intl_fee_schedule', 'provider_first_party', 'Deakin University', '00113B', array['international_fee'],
         'exact CRICOS course code printed in the provider schedule, within the provider (Decision 149)',
         'schedule PDF retained as evidence with its SHA-256; one row per course; annual fee for one full-time year (FEE 2027 annual cost)', 'qualified'
    from pipeline.sources s
   where s.source_type = 'provider_fee_schedule' and s.metadata->>'provider_cricos' = '00113B' and s.metadata->>'change' = 's1396'
     and not exists (select 1 from pipeline.course_fact_source_qualifications q where q.source_id = s.id);
  if (select count(*) from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id = s.id and q.qualification_status = 'qualified'
       where s.source_type = 'provider_fee_schedule' and s.metadata->>'provider_cricos' = '00113B') <> 1 then
    raise exception 'post-check: the qualified Deakin fee schedule source is not in place';
  end if;
end $e$;

do $post$
declare v jsonb := security.consumer_api_check_v1(); b record;
begin
  select * into b from pg_temp.s1396_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> b.cron_before then raise exception 'post-check: active job count changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks_before then raise exception 'post-check: manual locks changed'; end if;
end $post$;
