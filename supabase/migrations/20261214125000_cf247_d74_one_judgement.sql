-- CF-247 D74 one judgement per job (Pilot PR A). APPROVED BY NAME: Platform Admin, 10 Dec 2026 10:42 AEDT (RULE 0), relayed in
-- COORD-20261210-1045-BUILD. Generic engine work: no university, host, course, amount, year or word list is written here (Rule 0 item 5).
-- Design: admin docs/platform/globaled-pim/v7.2/D74-ONE-JUDGEMENT-PER-JOB.md.
--
-- Measured live 10 Dec 2026 10:50 AEDT on the largest recent fields_v1 job (589 pages): security.d74_fee_proofs_v2 63.1 s, of which
-- security.d74_course_pages_v1 49.8 s, of which security.d74_shared_hosts_v1 run once per page (37.0 s) and the printed-CRICOS lookup scanning every
-- course of the university per page (6.8 s). Each 40-row batch then proved the whole job again (d74.field_rows_per_batch range capped at 40).
--
-- 1. security.d74_course_pages_v1: the shared hosts are read once per call (a scalar subquery is an InitPlan; the pulled-up cross join ran on every
--    page). Same rows, columns and values.
-- 2. A partial expression index on catalogue.course_registrations (upper(btrim(registration_code))) for the CRICOS scheme, the exact expression the
--    printed-code lookups use. Index only: no table, column or consumer shape changes (G3).
-- 3. Batch sizes are settings with a sensible range (G2): d74.field_rows_per_batch 1..2000 (value 400, so a job of up to 400 pages is proved and
--    disposed in one batch, judged once; larger jobs take a few batches, not one per 40 rows), d74.field_readbacks_per_batch 1..500, and the intake twins the same ranges with their values unchanged.
-- Admission rules are unchanged: the same proofs, writers, fences, receipts and read-back.
-- Guards: the live body is md5-checked first (read 10 Dec 2026 10:55 AEDT). G1: no new job. G3: no consumer object. No spend. Nothing is dropped
-- or deleted.
-- live md5 before: security.d74_course_pages_v1(uuid,uuid) 474c0fd528c639525be997fecda53b1d.
-- Replaces: security.d74_course_pages_v1 (same signature and result; the shared hosts read once per call)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the index build and the function replace

do $do$
declare
  v_def text;
  v_old constant text := 'cross join (select security.d74_shared_hosts_v1(p_provider) hosts) scope  -- gold1-fix item 3: read once per call';
  v_new constant text := 'cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope  -- gold1-fix item 3: read once per call (D74 one judgement: a scalar subquery, so the planner runs it once, not once per page)';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure) <> '474c0fd528c639525be997fecda53b1d' then
    raise exception 'D74 one judgement: security.d74_course_pages_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.d74_course_pages_v1(uuid,uuid)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'D74 one judgement: the shared-hosts line is not found exactly once in security.d74_course_pages_v1';
  end if;
  execute replace(v_def, v_old, v_new);
  if position('select (select security.d74_shared_hosts_v1(p_provider)) hosts' in
              (select prosrc from pg_proc where oid = 'security.d74_course_pages_v1(uuid,uuid)'::regprocedure)) = 0 then
    raise exception 'D74 one judgement: security.d74_course_pages_v1 did not take the change';
  end if;
end
$do$;

create index if not exists course_registrations_cricos_code_norm_idx
  on catalogue.course_registrations (upper(btrim(registration_code))) where lower(scheme) = 'cricos';
comment on index catalogue.course_registrations_cricos_code_norm_idx is
  'CF-247 D74 one judgement per job: the printed-CRICOS lookups (security.d74_course_pages_v1 and its callers) find a code by one index probe instead of reading every course of the university.';

-- G2: the batch sizes are settings with a sensible range, changed on Settings with a reason
update pipeline.platform_toolset_settings s
   set min_value = 1, max_value = x.max_value,
       value = coalesce(x.value, s.value),
       reason = 'CF-247 D74 one judgement per job (Platform Admin approval 10 Dec 2026 10:42): ' || x.why,
       updated_at = now()
  from (values
    ('d74.field_rows_per_batch', 2000::numeric, to_jsonb(400), 'range 1..2000; 400 rows (COORD 10 Dec 09:55) so a fees or English job of up to 400 pages is proved and disposed in one batch, judged once, not once per 40 rows; kept below the range so one batch does not hold rollup group A'),
    ('d74.field_readbacks_per_batch', 500::numeric, null::jsonb, 'range 1..500 so read-back can keep pace with larger batches; value unchanged'),
    ('d74.intake_rows_per_batch', 2000::numeric, null::jsonb, 'range 1..2000 so intake batches can be sized on Settings; value unchanged'),
    ('d74.intake_readbacks_per_batch', 500::numeric, null::jsonb, 'range 1..500 so intake read-back can be sized on Settings; value unchanged')
  ) x(key, max_value, value, why)
 where s.toolset_key = 'pipeline' and s.key = x.key;

do $do$
begin
  if (select count(*) from pipeline.platform_toolset_settings
       where toolset_key = 'pipeline' and key in ('d74.field_rows_per_batch','d74.field_readbacks_per_batch','d74.intake_rows_per_batch','d74.intake_readbacks_per_batch')
         and min_value = 1 and max_value in (2000, 500)) <> 4 then
    raise exception 'D74 one judgement: the four batch-size settings did not take their ranges';
  end if;
  if (select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'd74.field_rows_per_batch') <> to_jsonb(400) then
    raise exception 'D74 one judgement: d74.field_rows_per_batch is not 400';
  end if;
end
$do$;

insert into pipeline.admin_control_events(area, action, target, detail)
values ('settings', 'd74_batch_size_ranges', 'pipeline.platform_toolset_settings',
        jsonb_build_object('change', 'CF-247 D74 one judgement per job', 'approved', 'Platform Admin by name, 10 Dec 2026 10:42 AEDT',
                           'settings', jsonb_build_object('d74.field_rows_per_batch', '1..2000, value 400', 'd74.field_readbacks_per_batch', '1..500',
                                                          'd74.intake_rows_per_batch', '1..2000', 'd74.intake_readbacks_per_batch', '1..500'),
                           'reverse', 'set the previous ranges (1..40) and value (40) on Settings with a reason'));
