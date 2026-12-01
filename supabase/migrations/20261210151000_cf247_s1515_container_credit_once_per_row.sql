-- CF-247 s1515 (S1-Build; Platform Admin and S3-Data-Gaps 1 Dec 2026 20:39 AEDT: "Ensure callers only credit pipeline.cloudflare_reader_runs once
-- per verified canonical row ID so duplicate credits cannot artificially reset the US$1.50 / 25-run yield breaker").
-- What changes in public.svc_cloudflare_reader_v1 (s1512):
--   credit: takes the canonical table and the row ids. The table must be one of the domain's canonical tables (aer: course_entry_requirements,
--   provider_entry_matrix; fees: course_fees; intakes: course_intakes; scholarships: scholarship.scholarships; course_descriptions: courses;
--   provider_descriptions: providers), every id must exist there, and each (table, row id) is credited once, ever (pipeline.cloudflare_reader_credits,
--   primary key). A credit that adds no new row is refused, so it cannot open a new breaker window.
--   record: no longer takes an admitted count (credits come only through credit, by row id).
-- No credit had been made before this change (0 runs with admitted > 0), so nothing is re-counted.
-- G1: no job. G2: no value. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: public.svc_cloudflare_reader_v1 (md5 4069bb8af69233c28591115634619d9e, the s1512 credit and record admitted count).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the new table and the function edit

create temp table s1515_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows;

create table if not exists pipeline.cloudflare_reader_credits (
  table_name text not null,
  row_id uuid not null,
  run_id uuid not null references pipeline.cloudflare_reader_runs (id),
  domain text not null,
  reason text not null,
  credited_by text not null,
  credited_at timestamptz not null default now(),
  primary key (table_name, row_id)
);
create index if not exists cloudflare_reader_credits_run on pipeline.cloudflare_reader_credits (run_id);
comment on table pipeline.cloudflare_reader_credits is 'CF-247 s1515: each verified canonical row (table and row id) credited to the Cloudflare reader run that produced it, once ever. The yield breaker counts only these credits, so a repeated credit cannot reset it.';
alter table pipeline.cloudflare_reader_credits enable row level security;
revoke all on table pipeline.cloudflare_reader_credits from public, anon, authenticated;

do $r$
declare d text := pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure); d2 text;
        o0 text := 'v_out jsonb := ''[]''::jsonb; d text;';
        o1 text := 'v_n := greatest(coalesce(nullif(p_args->>''admitted'', '''')::int, 0), 0);';
        o2 text := '    v_n := coalesce(nullif(p_args->>''admitted'', '''')::int, 0);
    if v_n < 1 then raise exception ''INVALID_INPUT: admitted must be at least 1''; end if;
    if coalesce(p_args->>''reason'', '''') !~ ''\S'' then raise exception ''INVALID_INPUT: a reason is required''; end if;
    update pipeline.cloudflare_reader_runs set admitted = admitted + v_n, credited_at = now() where id = (p_args->>''run_id'')::uuid and domain is not null returning domain into d;
    if d is null then raise exception ''INVALID_INPUT: no domain run with that id''; end if;';
        n2 text := '    -- s1515: each verified canonical row is credited once, ever (table and row id), so a repeated credit cannot reset the breaker
    if coalesce(p_args->>''reason'', '''') !~ ''\S'' then raise exception ''INVALID_INPUT: a reason is required''; end if;
    select r.domain into d from pipeline.cloudflare_reader_runs r where r.id = (p_args->>''run_id'')::uuid and r.domain is not null;
    if d is null then raise exception ''INVALID_INPUT: no domain run with that id''; end if;
    v_tbl := p_args->>''table'';
    if v_tbl is null or not (v_tbl = any (case d when ''aer'' then array[''catalogue.course_entry_requirements'', ''catalogue.provider_entry_matrix''] when ''fees'' then array[''catalogue.course_fees'']
                          when ''intakes'' then array[''catalogue.course_intakes''] when ''scholarships'' then array[''scholarship.scholarships''] when ''course_descriptions'' then array[''catalogue.courses'']
                          when ''provider_descriptions'' then array[''catalogue.providers''] else array[]::text[] end)) then  -- fixed: the canonical tables of each domain
      raise exception ''INVALID_INPUT: table % is not a canonical table of domain %'', v_tbl, d;
    end if;
    if jsonb_typeof(p_args->''row_ids'') is distinct from ''array'' or jsonb_array_length(p_args->''row_ids'') = 0 then raise exception ''INVALID_INPUT: row_ids is a non-empty array''; end if;
    execute format(''select count(*) from %s t where t.id = any ($1)'', v_tbl) into v_jobs using array(select distinct x::uuid from jsonb_array_elements_text(p_args->''row_ids'') x);
    if v_jobs <> (select count(distinct x) from jsonb_array_elements_text(p_args->''row_ids'') x) then raise exception ''INVALID_INPUT: a row id is not in %'', v_tbl; end if;
    insert into pipeline.cloudflare_reader_credits (table_name, row_id, run_id, domain, reason, credited_by)
    select v_tbl, z.x::uuid, (p_args->>''run_id'')::uuid, d, left(p_args->>''reason'', 500), left(coalesce(p_by, ''''), 120)
      from (select distinct x from jsonb_array_elements_text(p_args->''row_ids'') x) z
    on conflict do nothing;
    get diagnostics v_n = row_count;
    if v_n < 1 then raise exception ''INVALID_INPUT: every row is already credited''; end if;
    update pipeline.cloudflare_reader_runs set admitted = admitted + v_n, credited_at = now() where id = (p_args->>''run_id'')::uuid;';
        v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if position('s1515' in d) > 0 then raise notice 's1515: already applied'; return; end if;
  if md5(d) <> '4069bb8af69233c28591115634619d9e' then raise exception 'pre-check: svc_cloudflare_reader_v1 changed since it was read (live md5 %)', md5(d); end if;
  if exists (select 1 from pipeline.cloudflare_reader_runs where admitted > 0) then raise exception 'pre-check: a run already holds credits'; end if;
  if (length(d) - length(replace(d, o0, ''))) / length(o0) <> 1 then raise exception 'pre-check: declarations not where they were read'; end if;
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 'pre-check: record count not where it was read'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 'pre-check: credit branch not where it was read'; end if;
  d2 := replace(d, o0, 'v_out jsonb := ''[]''::jsonb; d text; v_tbl text;');
  d2 := replace(d2, o1, 'v_n := 0;  -- s1515: admissions are credited only through credit, by canonical row id');
  d2 := replace(d2, o2, n2);
  execute d2;
end $r$;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); fn text := pg_get_functiondef('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure); ok boolean;
begin
  select * into b from s1515_before;
  if position('cloudflare_reader_credits' in fn) = 0 or position('every row is already credited' in fn) = 0 or position('p_args->>''admitted''' in fn) > 0 then
    raise exception 'post-check: credit edit not in place';
  end if;
  -- a credit with no domain run is refused before anything is written
  begin
    perform public.svc_cloudflare_reader_v1('credit', '{"run_id": "00000000-0000-4000-8000-000000000000", "reason": "post-check", "table": "catalogue.course_fees", "row_ids": ["00000000-0000-4000-8000-000000000000"]}'::jsonb, 's1515 post-check');
    ok := false;
  exception when others then ok := sqlerrm like 'INVALID_INPUT: no domain run with that id%';
  end;
  if not ok then raise exception 'post-check: credit without a run was not refused'; end if;
  if (select count(*) from pipeline.cloudflare_reader_credits) <> 0 then raise exception 'post-check: a credit was written'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron changed'; end if;
end $post$;
