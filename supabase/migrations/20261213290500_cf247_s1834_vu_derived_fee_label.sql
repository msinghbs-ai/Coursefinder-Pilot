-- Consumer API change approved: Platform Admin, 08 Dec 2026 12:58 and 13:45 AEDT (COORD chat; COORD-454/458): the 40 VU 2027 fees worked out from a per-session fee are labelled derived in website v2 and v3.
-- CF-247 s1834 (S2-Build, 8 Dec 2026; COORD-20261208-454, -458).
--   The 40 VU 2027 provider fees loaded from the university's 2027 international schedule on 3 Dec 2026 were worked out from a printed per-session fee:
--   36 as "per-session fee x 2 sessions = indicative annual fee" and 4 one-session courses as "per-session fee = whole-course fee". Their amounts stay as
--   they are; they are now labelled derived (annual_is_derived = true).
--   1. catalogue.course_fee_derivations (new, beside the frozen surface): the explicit list of fees labelled derived, each with its rule, the printed
--      per-session amount, the number of sessions, its evidence and the approval. Only rows entered under an approval are here; no other provider changes.
--   2. security.fee_is_derived_v1(course, amount, year): true when the course's active fee of that amount (and year) has a derivation row.
--   3. Website v2: api.website_v2_tuition and public.website_edge_course_search_v1 return annual_is_derived = (the existing course_total rule) OR
--      security.fee_is_derived_v1(...). Only the value logic changes: no field is added, renamed, retyped or removed. Website v3 reads both through
--      public.website_v2_course and its search item, so v3 carries the same value. The edge functions are unchanged (tests/uat/consumer-api-baseline.json
--      stays as it is). The consumer API baseline is re-taken in this migration (security.consumer_api_rebaseline_v1).
--   Semester-only fees elsewhere (VU Sydney/Brisbane, Avondale) are not touched; they stay held until decided separately.
-- Replaces: the annual_is_derived expressions of api.website_v2_tuition (f4043353…) and public.website_edge_course_search_v1 (c238f70f…).
-- Retires: nothing.
-- New: table catalogue.course_fee_derivations; function security.fee_is_derived_v1. Not a scheduled job (G1). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('api.website_v2_tuition(search.course_documents)'::regprocedure)) not like 'f4043353%' then raise exception 's1834 pre-check: api.website_v2_tuition'; end if;
  if md5(pg_get_functiondef('public.website_edge_course_search_v1(jsonb,integer,integer)'::regprocedure)) not like 'c238f70f%' then raise exception 's1834 pre-check: website_edge_course_search_v1'; end if;
end $pre$;

create table if not exists catalogue.course_fee_derivations (
  id bigint generated always as identity primary key,
  fee_id uuid not null unique,
  course_id uuid not null,
  fee_year integer,
  amount numeric not null,
  rule text not null check (rule in ('per_period_x_periods', 'one_session_whole_course')),
  period_amount numeric not null check (period_amount > 0),
  periods numeric not null check (periods > 0),
  period_label text not null default 'session',
  evidence_id uuid,
  quote text,
  approved_ref text not null,
  status text not null default 'active' check (status in ('active', 'retired')),
  created_at timestamptz not null default now()
);
comment on table catalogue.course_fee_derivations is 'CF-247 s1834 (COORD-20261208-454/458, Platform Admin 8 Dec 2026 12:58 and 13:45): fees whose annual amount was worked out from a printed per-period fee, labelled annual_is_derived in website v2 and v3. Only rows entered under an approval; the fee rows themselves are unchanged.';
create index if not exists course_fee_derivations_course on catalogue.course_fee_derivations (course_id) where status = 'active';
alter table catalogue.course_fee_derivations enable row level security;
revoke all on catalogue.course_fee_derivations from anon, authenticated;

create or replace function security.fee_is_derived_v1(p_course uuid, p_amount numeric, p_year integer)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1834: the course's active fee of this amount (and year, when given) is in the approved list of derived fees
  select p_course is not null and p_amount is not null and exists (
    select 1 from catalogue.course_fee_derivations x join catalogue.course_fees f on f.id = x.fee_id
     where x.course_id = p_course and x.status = 'active' and x.amount = p_amount and (p_year is null or x.fee_year = p_year)
       and f.status = 'active' and f.amount = x.amount)
$function$;
revoke all on function security.fee_is_derived_v1(uuid, numeric, integer) from public;
grant execute on function security.fee_is_derived_v1(uuid, numeric, integer) to anon, authenticated, service_role;

-- the 40 VU fees, period amount and periods read from each row's own schedule wording; any row that cannot give both stops the migration
do $vu$
declare n int; bad int;
begin
  insert into catalogue.course_fee_derivations (fee_id, course_id, fee_year, amount, rule, period_amount, periods, evidence_id, quote, approved_ref)
  select f.id, f.course_id, f.fee_year, f.amount,
         case when f.notes ~ 'per-session fee A\$[0-9]+ x [0-9]+ sessions' then 'per_period_x_periods' else 'one_session_whole_course' end,
         coalesce(substring(f.notes from 'per-session fee A\$([0-9]+) x [0-9]+ sessions'), substring(f.notes from 'per-session fee A\$([0-9]+) = whole-course fee \(one-session course\)'))::numeric,
         case when f.notes ~ 'per-session fee A\$[0-9]+ x [0-9]+ sessions' then substring(f.notes from 'per-session fee A\$[0-9]+ x ([0-9]+) sessions')::numeric
              when f.notes ~ 'per-session fee A\$[0-9]+ = whole-course fee \(one-session course\)' then 1 end,
         f.evidence_id, left(substring(f.notes from 'Row: "([^"]+)"'), 300),
         'Platform Admin 08 Dec 2026 12:58 and 13:45 AEDT (COORD-20261208-454/458): all 40 VU 2027 per-session fees labelled derived'
    from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
   where c.provider_id = 'bac82321-ded7-4e10-a71d-b18f3ae4d1c7' and f.status = 'active' and f.fee_type = 'provider_current_tuition'
     and f.fee_year = 2027 and f.notes ~ 'per-session fee'
  on conflict (fee_id) do nothing;
  get diagnostics n = row_count;
  select count(*) into bad from catalogue.course_fee_derivations x
   where x.approved_ref like '%COORD-20261208-454/458%' and (x.period_amount is null or x.periods is null or x.amount <> x.period_amount * x.periods);
  if n <> 40 or bad > 0 then raise exception 's1834: expected the 40 VU rows, each amount = per-session amount x sessions; got % rows, % not matching', n, bad; end if;
end $vu$;

do $e$
declare d text; o text; nw text; k int;
begin
  d := pg_get_functiondef('api.website_v2_tuition(search.course_documents)'::regprocedure);
  o := $o$    'annual_is_derived', (t.basis = 'course_total' and coalesce((select weeks from w),0) >= 52))$o$;
  nw := $n$    'annual_is_derived', (t.basis = 'course_total' and coalesce((select weeks from w),0) >= 52) or security.fee_is_derived_v1(p_doc.course_id, t.amount, t.fee_year))  -- s1834$n$;
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1834: tuition anchor found % times', k; end if;
  execute replace(d, o, nw);
  d := pg_get_functiondef('public.website_edge_course_search_v1(jsonb,integer,integer)'::regprocedure);
  o := $o$      (p.t_basis = 'course_total' and p.duration_weeks >= 52) as annual_is_derived$o$;
  nw := $n$      ((p.t_basis = 'course_total' and p.duration_weeks >= 52) or security.fee_is_derived_v1(p.course_id, p.t_amount, null)) as annual_is_derived  -- s1834$n$;
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1834: search anchor found % times', k; end if;
  execute replace(d, o, nw);
end $e$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'catalogue.course_fee_derivations', 'Layer 3', 'Fees', 'Fees worked out from a printed per-period fee, labelled annual_is_derived in website v2 and v3 (approved list)', 'active', 's1834', 'COORD-20261208-454/458'),
  ('function', 'security.fee_is_derived_v1', 'Layer 3', 'Fees', 'True when a course''s active fee is in the approved list of derived fees', 'active', 's1834', 'COORD-20261208-454/458')
on conflict do nothing;

select security.consumer_api_rebaseline_v1('COORD-20261208-454/458, Platform Admin 08 Dec 2026 12:58 and 13:45 AEDT: annual_is_derived also true for the 40 VU 2027 fees worked out from a per-session fee (catalogue.course_fee_derivations), website v2 and v3; value logic only (CF-247 s1834)');
