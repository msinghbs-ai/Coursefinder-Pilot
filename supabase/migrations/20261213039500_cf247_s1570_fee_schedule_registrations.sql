-- CF-247 s1570 (S1-Build, 3 Dec 2026). OnDemand engine Stage 4c (Platform Admin direction 13:15 AEDT; admin ONDEMAND-ENGINE-DESIGN v0.3 §2):
-- fee-schedule-etl reads its registered schedules from data (worker fee-schedule-etl v0.9.0).
-- Replaces: the SCHEDULES list written into supabase/functions/fee-schedule-etl/index.ts (ten schedules), carried over field for field.
-- Retires: registering a university's fee schedule by a code release.
--
--   pipeline.fee_schedule_registrations: one row per schedule key (provider CRICOS code, URL, edition year, basis, label, format, header pattern, bare amounts,
--   course codes, capture only, the fee period and periods a year (C26), VET skip (C27), state). public.svc_fee_schedule_registrations_v1() hands the
--   active rows to the worker. Wollongong and Victoria University are registered from the University Mapping Register with state held: their schedules
--   print a fee per session or semester, and the schedule apply path converts periods only once it takes the period rule (C26); until then they are not
--   run. No cron, job, dispatcher route or switch is turned on. Nothing dropped or deleted.

create table if not exists pipeline.fee_schedule_registrations (
  schedule_key text primary key check (schedule_key ~ '^[a-z0-9_]+$'),
  provider_cricos text not null check (provider_cricos ~ '^[0-9]{5}[A-Z]$'),
  url text not null check (url ~ '^https://'),
  fee_year int not null,
  basis text not null,
  label text not null,
  format text check (format is null or format = 'html'),
  header_regex text,
  bare_amounts boolean not null default false,
  codes text[],
  capture_only boolean not null default false,
  fee_period text not null default 'year' check (fee_period in ('year', 'session', 'semester', 'trimester')),
  periods_per_year numeric,
  skip_vet boolean not null default true,
  state text not null default 'active' check (state in ('active', 'held', 'retired')),
  reason text not null,
  updated_at timestamptz not null default now()
);
comment on table pipeline.fee_schedule_registrations is 'CF-247 s1570: the official fee schedules fee-schedule-etl reads (one row per schedule key), replacing the list written into the worker; held rows are registered but not run.';
alter table pipeline.fee_schedule_registrations enable row level security;
revoke all on table pipeline.fee_schedule_registrations from public, anon, authenticated;

insert into pipeline.fee_schedule_registrations (schedule_key, provider_cricos, url, fee_year, basis, label, format, header_regex, bare_amounts, codes, capture_only, fee_period, periods_per_year, state, reason) values
  ('federation_2026_commencing', '00103D', 'https://federation.edu.au/__data/assets/pdf_file/0006/630951/2026_HEd_Intl_Tuition_Fee_Schedule_Commencing.pdf', 2026, 'annual',
   'Federation University 2026 commencing international tuition fee schedule (annual fee, 1 EFTSL)', null, null, false, null, false, 'year', null, 'active', 'carried over from the worker list (s1570)'),
  ('wsu_ug_2027', '00917K', 'https://www.westernsydney.edu.au/content/dam/digital/pdf/international/ug-intl-fees-2027.pdf', 2027, 'annual',
   'Western Sydney University 2027 undergraduate international tuition fees (annual)', null, null, false, null, false, 'year', null, 'active', 'carried over from the worker list (s1570)'),
  ('cdu_2026', '00300K', 'https://www.cdu.edu.au/files/2025-08/2026-he-international-annual-tuition-fees.pdf', 2026, 'annual',
   'Charles Darwin University 2026 higher education international annual tuition fees', null, null, false, null, false, 'year', null, 'active', 'carried over from the worker list (s1570)'),
  ('swinburne_ug_2027', '00111D', 'https://www.swinburne.edu.au/downloads/Undergraduate-Course-Fees-2027-International.pdf', 2027, 'annual',
   'Swinburne University of Technology 2027 international undergraduate course fees (per year)', null, null, false, null, false, 'year', null, 'active', 'carried over from the worker list (s1570)'),
  ('swinburne_pg_2027', '00111D', 'https://www.swinburne.edu.au/downloads/Postgraduate-Course-Fees-2027-International.pdf', 2027, 'annual',
   'Swinburne University of Technology 2027 international postgraduate course fees (per year)', null, null, false, null, false, 'year', null, 'active', 'carried over from the worker list (s1570)'),
  ('wsu_pg_2027', '00917K', 'https://www.westernsydney.edu.au/content/dam/digital/pdf/international/pg-intl-fees-2027.pdf', 2027, 'annual',
   'Western Sydney University 2027 postgraduate international tuition fees (annual)', null, null, false, null, false, 'year', null, 'active', 'carried over from the worker list (s1570)'),
  ('deakin_2027_course_guide', '00113B', 'https://www.deakin.edu.au/__data/assets/pdf_file/0034/274669/deakin-international-course-guide.pdf', 2027, 'annual',
   'Deakin University 2027 International Course Guide (course tables: FEE 2027 annual cost)', null, null, false, array['114205F'], false, 'year', null, 'active', 'carried over from the worker list (s1396 one course; s1570)'),
  ('une_2027', '00003G', 'https://www.une.edu.au/international/fees-and-scholarships/course-fees-2027', 2027, 'annual',
   'University of New England 2027 international course fees (annual: two full-time trimesters)', 'html', '\bCRICOS\b.*\bFee\b', true, null, false, 'year', null, 'active', 'carried over from the worker list (s1327; s1570)'),
  ('tafeqld_he_2027', '03020E', 'https://tafeqld.edu.au/international/courses/international-pricelist', 2027, 'annual',
   'TAFE Queensland 2027 international higher education fees (annual indicative)', 'html', 'Cost \(annual indicative\)', false, null, false, 'year', null, 'active', 'carried over from the worker list (s1327; s1570)'),
  ('tafensw_he_2027', '00591E', 'https://cd.tafensw.edu.au/api/-/media/Files/PDFs/Fees/Higher-Education-Tuition-Fees-2027.pdf', 2027, 'annual',
   'TAFE NSW 2027 higher education tuition fee schedule (30 March 2026, 19 pages; capture only)', null, null, false, null, true, 'year', null, 'active', 'carried over from the worker list (s1510; s1570)')
on conflict (schedule_key) do nothing;

-- Wollongong and Victoria University (University Mapping Register, 3 Dec 2026 12:35): held until the apply path converts fee periods (C26)
insert into pipeline.fee_schedule_registrations (schedule_key, provider_cricos, url, fee_year, basis, label, fee_period, periods_per_year, state, reason) values
  ('uow_intl_2027', '00102E', 'https://cmsprd.uow.edu.au/content/groups/public/@web/@unia/documents/doc/uow281291.pdf', 2027, 'indicative_annual',
   'University of Wollongong 2027 International Tuition Fees (Commencing Session Fee: per session, full-time)', 'session', 2, 'held',
   'University Mapping Register 12:35 (URL as read by the AU OnDemand pilot): per-session fees; held until the schedule apply path converts periods (C26)'),
  ('vu_intl_2027', '00124K', 'https://www.vu.edu.au/sites/default/files/documents/2026-08/2027-international-course-summary.pdf', 2027, 'indicative_annual',
   'Victoria University International 2027 Course Summary (Fee per sem)', 'semester', 2, 'held',
   'University Mapping Register 12:35 (URL as read by the AU OnDemand pilot): per-semester fees, VET rows skipped; held until the schedule apply path converts periods (C26)')
on conflict (schedule_key) do nothing;

create or replace function public.svc_fee_schedule_registrations_v1() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return coalesce((select jsonb_object_agg(r.schedule_key, jsonb_strip_nulls(jsonb_build_object('provider_cricos', r.provider_cricos, 'url', r.url, 'fee_year', r.fee_year,
           'basis', r.basis, 'label', r.label, 'format', r.format, 'header', r.header_regex, 'bareAmounts', case when r.bare_amounts then true end, 'codes', to_jsonb(r.codes),
           'captureOnly', case when r.capture_only then true end, 'fee_period', r.fee_period, 'periods_per_year', r.periods_per_year)))
     from pipeline.fee_schedule_registrations r where r.state = 'active'), '{}'::jsonb);
end $fn$;
revoke all on function public.svc_fee_schedule_registrations_v1() from public, anon, authenticated;
grant execute on function public.svc_fee_schedule_registrations_v1() to service_role;
comment on function public.svc_fee_schedule_registrations_v1() is 'CF-247 s1570: the active fee schedule registrations, in the shape fee-schedule-etl used to hold in code (service role).';

do $post$
begin
  if (select count(*) from pipeline.fee_schedule_registrations where state = 'active') < 10 then raise exception 's1570 post-check: the ten carried-over schedules are not all active'; end if;
  raise notice 's1570 post-check: % active, % held', (select count(*) from pipeline.fee_schedule_registrations where state = 'active'),
    (select count(*) from pipeline.fee_schedule_registrations where state = 'held');
end $post$;
