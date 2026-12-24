-- CF-247 s2171 (COORD-S1 release 162 item 1, Untether-Equivalence; Platform Admin approval 20 Dec 2026, "Two-day marathon"): a phase 4 run publishes
-- its own report, readable without the artifact host (both sessions' network rules refuse *.blob.core.windows.net, so nobody could read the pin or
-- difference artifacts).
--   * pipeline.untether_phase4_run_cases: one row per case of a phase 4 comparison run (scripts/untether/equivalence.mjs run, workflow
--     untether-equivalence.yml): provider, field, harness, evidence id, today's answer (old value), the C1 operation's answer (new value), the run's
--     class, the class it proposes ((a) for a configuration refusal only; (b) and (c) are the reviewer's) and the fault reason.
--   * public.svc_untether_phase4_cases_store_v1(run, pin, set digest, rows): the runner's only write, its own report rows (service role or postgres);
--     a second store of the same run adds nothing (one row per run, harness and case number).
--   * security.untether_phase4_run_cases_v1(run): the read COORD-S1 calls (postgres or service role).
--   The Markdown report goes to coursefinder-admin coord-s1/2026-12-24/PHASE4-RUN-<run id>.md through a records PR with automerge (workflow step);
--   the artifact upload stays.
-- No catalogue value: no university, address, course code, amount, date or year. G3 untouched. Nothing dropped or deleted. No job, schedule or
-- setting (rows are kept per run; a run's rows are history, closed by the retention rules when they are set for this table).
-- Replaces: the artifact as the only copy of a phase 4 run's report
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2171-phase4-run-publishes-contract.spec.mjs; rolled-back database test supabase/tests/s2171_phase4_run_cases.sql

create table if not exists pipeline.untether_phase4_run_cases (
  id bigint generated always as identity primary key,
  run_id bigint not null,
  case_no integer not null,
  harness text not null check (harness ~ '^[a-z][a-z0-9_.]{1,60}$'),
  field text,
  provider_id uuid,
  evidence_id uuid,
  case_key text,
  old_value jsonb,
  new_value jsonb,
  class text not null check (class in ('match', 'config_gap', 'review', 'run_fault')),
  proposed_class text check (proposed_class in ('a', 'b', 'c')),
  fault_reason text,
  detail jsonb not null default '{}'::jsonb,
  pin_digest text not null check (pin_digest ~ '^[0-9a-f]{64}$'),
  set_digest text not null check (set_digest ~ '^[0-9a-f]{64}$'),
  recorded_at timestamptz not null default now(),
  unique (run_id, harness, case_no)
);
comment on table pipeline.untether_phase4_run_cases is 'CF-247 s2171 (COORD-S1 release 162 item 1): one row per case of an UNTETHER-01 phase 4 comparison run (GitHub run id): provider, field, harness, evidence, today''s answer (old_value) and the C1 operation''s (new_value), the run''s class, the proposed class ((a) config gap only; (b) and (c) are the reviewer''s) and the fault reason. Written only by public.svc_untether_phase4_cases_store_v1; read with security.untether_phase4_run_cases_v1.';
create index if not exists untether_phase4_run_cases_run_class on pipeline.untether_phase4_run_cases (run_id, class, harness);
alter table pipeline.untether_phase4_run_cases enable row level security;
revoke all on table pipeline.untether_phase4_run_cases from public, anon, authenticated;

create or replace function public.svc_untether_phase4_cases_store_v1(p_run bigint, p_pin text, p_set text, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $function$
declare v_added int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_run is null or p_run <= 0 or coalesce(p_pin, '') !~ '^[0-9a-f]{64}$' or coalesce(p_set, '') !~ '^[0-9a-f]{64}$' or jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'INVALID_INPUT: run id, pin digest, set digest and an array of rows are required' using errcode = '22023'; end if;
  insert into pipeline.untether_phase4_run_cases (run_id, case_no, harness, field, provider_id, evidence_id, case_key, old_value, new_value, class,
                                                 proposed_class, fault_reason, detail, pin_digest, set_digest)
  select p_run, x.case_no, x.harness, x.field, x.provider_id, x.evidence_id, left(x.case_key, 300), x.old_value, x.new_value, x.class,
         x.proposed_class, x.fault_reason, coalesce(x.detail, '{}'::jsonb), p_pin, p_set
    from jsonb_to_recordset(p_rows) as x(case_no int, harness text, field text, provider_id uuid, evidence_id uuid, case_key text, old_value jsonb,
                                         new_value jsonb, class text, proposed_class text, fault_reason text, detail jsonb)
  on conflict (run_id, harness, case_no) do nothing;
  get diagnostics v_added = row_count;
  return jsonb_build_object('run_id', p_run, 'added', v_added, 'received', jsonb_array_length(p_rows));
end $function$;
revoke all on function public.svc_untether_phase4_cases_store_v1(bigint, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.svc_untether_phase4_cases_store_v1(bigint, text, text, jsonb) to service_role;

create or replace function security.untether_phase4_run_cases_v1(p_run bigint)
returns table (run_id bigint, harness text, case_no integer, field text, provider_id uuid, provider_name text, evidence_id uuid, case_key text,
               old_value jsonb, new_value jsonb, class text, proposed_class text, fault_reason text, detail jsonb, pin_digest text, set_digest text,
               recorded_at timestamptz)
language sql stable security definer set search_path to '' as $function$
  select c.run_id, c.harness, c.case_no, c.field, c.provider_id, p.display_name, c.evidence_id, c.case_key, c.old_value, c.new_value, c.class,
         c.proposed_class, c.fault_reason, c.detail, c.pin_digest, c.set_digest, c.recorded_at
    from pipeline.untether_phase4_run_cases c
    left join catalogue.providers p on p.id = c.provider_id
   where c.run_id = p_run
   order by c.harness, c.case_no
$function$;
revoke all on function security.untether_phase4_run_cases_v1(bigint) from public, anon, authenticated;
grant execute on function security.untether_phase4_run_cases_v1(bigint) to service_role;

-- read back
do $rb$
begin
  if to_regclass('pipeline.untether_phase4_run_cases') is null or to_regprocedure('public.svc_untether_phase4_cases_store_v1(bigint,text,text,jsonb)') is null
     or to_regprocedure('security.untether_phase4_run_cases_v1(bigint)') is null then raise exception 's2171 read-back: objects missing'; end if;
end $rb$;
