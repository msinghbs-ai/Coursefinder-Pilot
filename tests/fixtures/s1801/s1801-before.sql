-- CF-247 s1801 rehearsal only: the dispositions of the 10 most recent batches of each field, taken BEFORE the migration in the same rolled-back transaction.
-- Batches of reader jobs of at most 200 pages, so that each rehearsal call (two batches of each field) fits the API's time limit.
create temp table s1801_cases as
  select field, provider_id, job_id, reporting_year, n from (
    select b.field, b.provider_id, b.job_id, b.reporting_year, row_number() over (partition by b.field order by max(b.created_at) desc) n
      from pipeline.d74_field_batches b where b.field in ('fees', 'intakes', 'english') and b.job_id is not null
       and (select count(*) from pipeline.reader_job_item_results x where x.job_id = b.job_id) <= 200
     group by b.field, b.provider_id, b.job_id, b.reporting_year) x where n <= 10;
create temp table s1801_before (field text, provider_id uuid, job_id uuid, evidence_id uuid, row_number bigint, reason text);
insert into s1801_before select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_fee_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'fees';
insert into s1801_before select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_english_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'english';
insert into s1801_before select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_intake_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'intakes' and c.n <= 5;
insert into s1801_before select c.field, c.provider_id, c.job_id, p.evidence_id, p.row_number, p.reason from s1801_cases c
   cross join lateral security.d74_intake_proofs_v1(c.provider_id, c.job_id, c.reporting_year) p where c.field = 'intakes' and c.n > 5;
