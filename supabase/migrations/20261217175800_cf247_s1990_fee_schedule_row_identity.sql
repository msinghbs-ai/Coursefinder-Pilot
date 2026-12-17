-- CF-247 s1990 Engine-FeeScheduleRowIdentity (Platform Admin, approved by name 17 Dec 2026 18:59 AEDT; COORD-S1 #3446).
-- The fault: a university's fee list could bind a row only by its CRICOS code (or the university's own code in a course page address), and could hold
--   one registration per list and year. So a row with a blank CRICOS column (Melbourne Table 3, Graduate Diploma in Commerce (Management) and
--   (Marketing)) was never bound, and a table of the same list printed per semester (Table 6, Study Abroad) could not sit beside the annual registration.
-- Change:
--   1. security.fee_schedule_bind_v1 (one guarded edit): a row with no code binds to the course whose exact title it prints, when that title is unique
--      among the university's active courses (eight or more letters and digits); bound_by exact_title. Otherwise unchanged.
--   2. public.svc_fee_schedule_apply (three guarded edits): a row with a blank CRICOS column is keyed by its title, bound through (1), and its fee key
--      uses the bound course's CRICOS. The registration's period still decides the stored basis: a semester amount is stored per semester as printed,
--      never annualised (PR-A A5, unchanged).
--   3. public.svc_fee_schedule_apply_verified_v1 (one guarded edit): title rows (blank CRICOS column, no CRICOS in the quote, exact unique title, the
--      amount printed in the quote) are eligible beside CRICOS rows; and a list's general registration (no code list) leaves to another active
--      registration of the same list and year the codes that registration lists (its stated period), so a semester table is never read as annual.
--   4. security.fee_schedule_register_v2: v1 plus an optional code list. A registration with a code list may sit beside others at the same list and
--      year when its codes are the university's active CRICOS codes and no other registration of that list and year lists them.
-- No catalogue value; no job; no setting. The registrations themselves are configuration, made through (4).
-- Replaces: security.fee_schedule_bind_v1(uuid, text, text) (live md5 795248b43edf61231908f2ed0ca21775; one guarded edit);
--   public.svc_fee_schedule_apply(text, integer, text, text, text, text, jsonb) (live md5 816f0de769bc2f7c46de3683c9c2318e; three guarded edits);
--   public.svc_fee_schedule_apply_verified_v1(text, integer, text, uuid, text, text, jsonb) (live md5 865bad2e9426d8e67e59ca200205c4b1; one guarded edit)
-- Retires: nothing
do $e$
declare d text := replace(pg_get_functiondef('security.fee_schedule_bind_v1(uuid,text,text)'::regprocedure), chr(13), '');
        a_old constant text := $o$  if v_code = '' then return; end if;
  -- the course whose title the row prints (exact letters and digits), when exactly one
  if length(v_title) >= 8 then  -- fixed: a title of fewer than eight letters and digits is too short to name one course
    select (array_agg(c.id))[1] into v_t from catalogue.courses c
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(regexp_replace(c.canonical_title, '[^[:alnum:]]', '', 'g')) = v_title having count(*) = 1;
  end if;
$o$;
        a_new constant text := $n$  -- the course whose title the row prints (exact letters and digits), when exactly one
  if length(v_title) >= 8 then  -- fixed: a title of fewer than eight letters and digits is too short to name one course
    select (array_agg(c.id))[1] into v_t from catalogue.courses c
     where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(regexp_replace(c.canonical_title, '[^[:alnum:]]', '', 'g')) = v_title having count(*) = 1;
  end if;
  -- s1990: a row with no code binds by its exact title, unique among the university's active courses
  if v_code = '' then
    if v_t is not null then
      return query select v_t, (select upper(btrim(cr.registration_code)) from catalogue.course_registrations cr where cr.course_id = v_t and lower(cr.scheme) = 'cricos'
                                  and coalesce(cr.status, 'active') = 'active' order by cr.registration_code limit 1), 'exact_title'::text, null::text, null::uuid;
    end if;
    return;
  end if;
$n$;
begin
  if md5(pg_get_functiondef('security.fee_schedule_bind_v1(uuid,text,text)'::regprocedure)) <> '795248b43edf61231908f2ed0ca21775' then
    raise exception 's1990: security.fee_schedule_bind_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1990: bind anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

do $e$
declare d text := replace(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure), chr(13), '');
        a_old constant text := $o$    with x as (select upper(btrim(e->>'course_cricos')) code, e->>'title' title, (e->>'amount')::numeric amount from jsonb_array_elements(p_rows) e),$o$;
        a_new constant text := $n$    with x as (select coalesce(nullif(upper(btrim(e->>'course_cricos')), ''),  -- s1990: a row with a blank CRICOS column is keyed by its title
                               'T:' || lower(regexp_replace(coalesce(e->>'title', ''), '[^[:alnum:]]', '', 'g'))) code,
                      e->>'title' title, (e->>'amount')::numeric amount from jsonb_array_elements(p_rows) e),$n$;
        b_old constant text := $o$      from g left join lateral security.fee_schedule_bind_v1(v_provider, g.code, g.title) cr on true$o$;
        b_new constant text := $n$      from g left join lateral security.fee_schedule_bind_v1(v_provider, case when g.code like 'T:%' then '' else g.code end, g.title) cr on true  -- s1990$n$;
        c_old constant text := $o$'fee_key',lower(r.code)||':international:'$o$;
        c_new constant text := $n$'fee_key',lower(case when r.code like 'T:%' then coalesce(r.course_cricos, r.course_id::text) else r.code end)||':international:'$n$;
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) <> '816f0de769bc2f7c46de3683c9c2318e' then
    raise exception 's1990: public.svc_fee_schedule_apply is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 or (length(d) - length(replace(d, b_old, ''))) / length(b_old) <> 1
     or (length(d) - length(replace(d, c_old, ''))) / length(c_old) <> 1 then
    raise exception 's1990: apply anchor not found once';
  end if;
  execute replace(replace(replace(d, a_old, a_new), b_old, b_new), c_old, c_new);
end $e$;

do $e$
declare d text := replace(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure), chr(13), '');
        a_old constant text := $o$  with inputs as (
    select x.course_cricos,x.title,x.amount,x.quote,
      x.amount printed_amount  -- PR-A A5: the amount is the printed one (never converted)
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or x.course_cricos=any(reg.codes))
  ), uniquely_bound as (
    select i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,(array_agg(distinct c.id))[1] course_id
    from inputs i join catalogue.course_registrations cr
      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos
    join catalogue.courses c on c.id=cr.course_id and c.lifecycle_status='active' and c.provider_id=fee_source.provider_id
    group by i.course_cricos,i.title,i.amount,i.quote,i.printed_amount having count(distinct c.id)=1
  )
  select jsonb_agg(to_jsonb(x) order by x.course_cricos) into eligible
  from uniquely_bound x
  where x.quote ~ ('\m'||x.course_cricos||'\M') and (replace(x.quote,',','') ~$o$;
        a_new constant text := $n$  with scoped as (  -- s1990: the codes other active registrations of this list and year list (each with its stated period)
    select coalesce(array_agg(distinct upper(btrim(k))), '{}'::text[]) codes
      from pipeline.fee_schedule_registrations o cross join lateral unnest(coalesce(o.codes, '{}'::text[])) k
     where o.schedule_key <> reg.schedule_key and o.state = 'active' and o.url = reg.url and o.fee_year = reg.fee_year
  ), inputs as (
    select x.course_cricos,x.title,x.amount,x.quote,
      x.amount printed_amount  -- PR-A A5: the amount is the printed one (never converted)
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text) cross join scoped
    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0 and x.amount<'Infinity'::numeric
      and (coalesce(cardinality(reg.codes),0)=0 or x.course_cricos=any(reg.codes))
      and not (coalesce(cardinality(reg.codes),0)=0 and x.course_cricos = any (scoped.codes))  -- s1990: that registration's row only
  ), uniquely_bound as (
    select i.course_cricos,i.title,i.amount,i.quote,i.printed_amount,(array_agg(distinct c.id))[1] course_id
    from inputs i join catalogue.course_registrations cr
      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos
    join catalogue.courses c on c.id=cr.course_id and c.lifecycle_status='active' and c.provider_id=fee_source.provider_id
    group by i.course_cricos,i.title,i.amount,i.quote,i.printed_amount having count(distinct c.id)=1
  ), title_bound as (  -- s1990: a row with a blank CRICOS column binds by its exact title, unique among the university's active courses
    select ''::text course_cricos,x.title,x.amount,x.quote,x.amount printed_amount,(array_agg(c.id))[1] course_id
    from jsonb_to_recordset(p_rows) x(course_cricos text,title text,amount numeric,quote text)
    join catalogue.courses c on c.provider_id=fee_source.provider_id and c.lifecycle_status='active'
      and lower(regexp_replace(c.canonical_title,'[^[:alnum:]]','','g'))=lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g'))
    where nullif(btrim(coalesce(x.course_cricos,'')),'') is null and length(lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g')))>=8
      and x.amount>0 and x.amount<'Infinity'::numeric and coalesce(x.quote,'') !~ '\m[0-9]{6}[0-9A-Z]\M'
    group by x.title,x.amount,x.quote having count(*)=1
  ), title_scoped as (  -- s1990: the registration's code list, or for a general registration none another registration of the list lists
    select t.* from title_bound t cross join scoped
     where (coalesce(cardinality(reg.codes),0)=0
            and not exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                             and upper(btrim(cr.registration_code)) = any (scoped.codes)))
        or exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'
                    and upper(btrim(cr.registration_code)) = any (reg.codes))
  ), bound as (select * from uniquely_bound union all select * from title_scoped)
  select jsonb_agg(to_jsonb(x) order by x.course_cricos, x.title) into eligible
  from bound x
  where (x.course_cricos = '' or x.quote ~ ('\m'||x.course_cricos||'\M')) and (replace(x.quote,',','') ~$n$;
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '865bad2e9426d8e67e59ca200205c4b1' then
    raise exception 's1990: public.svc_fee_schedule_apply_verified_v1 is not the reviewed body';
  end if;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1990: verified anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

create or replace function security.fee_schedule_register_v2(p_provider uuid, p_url text, p_fee_year integer, p_basis text, p_fee_period text, p_label text,
                                                              p_reason text, p_state text default 'active', p_format text default null, p_codes text[] default null)
returns jsonb language plpgsql security definer set search_path = '' as $f$
-- CF-247 s1990: fee_schedule_register_v1, plus an optional code list: a registration that lists codes covers only those rows, for its stated period,
-- and may sit beside the list's other registrations of the same year when no other registration of that list and year lists the same codes.
-- The checks are v1's (address, own host, rolling year, known basis and period, state, label, one CRICOS provider code).
declare v_codes text[] := array(select distinct upper(btrim(k)) from unnest(coalesce(p_codes, '{}'::text[])) k where nullif(btrim(k), '') is not null order by 1);
        v_cricos text; v_url text := btrim(coalesce(p_url, '')); v_key text; v_now int := extract(year from (now() at time zone 'Australia/Melbourne'))::int;
        r pipeline.fee_schedule_registrations;
begin
  if cardinality(v_codes) = 0 then
    return security.fee_schedule_register_v1(p_provider, p_url, p_fee_year, p_basis, p_fee_period, p_label, p_reason, p_state, p_format);
  end if;
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if v_url !~ '^https://[^/?#@[:space:]]+' or v_url ~ '[[:space:]]' or length(v_url) > 1000 then raise exception 'INVALID_INPUT: one https address' using errcode = '22023'; end if;
  if security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then raise exception 'INVALID_INPUT: the list must be on the university''s own host' using errcode = '22023'; end if;
  if p_fee_year is null or p_fee_year < v_now - 1 or p_fee_year > v_now + security.pipeline_num_v1('lookups.intake_years_ahead', 2)::int then
    raise exception 'INVALID_INPUT: the year is outside the rolling window' using errcode = '22023';
  end if;
  if coalesce(p_basis, '') not in (select distinct x.basis from pipeline.fee_schedule_registrations x) then raise exception 'INVALID_INPUT: unknown basis %', p_basis using errcode = '22023'; end if;
  if coalesce(p_fee_period, '') not in ('year', 'session', 'semester', 'trimester') then raise exception 'INVALID_INPUT: unknown fee period' using errcode = '22023'; end if;  -- fixed: the table's own check
  if coalesce(p_state, '') not in ('active', 'held') then raise exception 'INVALID_INPUT: the state is active or held' using errcode = '22023'; end if;
  if coalesce(btrim(p_label), '') = '' then raise exception 'INVALID_INPUT: a label is required' using errcode = '22023'; end if;
  if exists (select 1 from unnest(v_codes) k where not exists (
       select 1 from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
        where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = k)) then
    raise exception 'INVALID_INPUT: every listed code is an active CRICOS code of this university' using errcode = '22023';
  end if;
  select min(upper(btrim(pr.registration_code))) into v_cricos from catalogue.provider_registrations pr
   where pr.provider_id = p_provider and lower(pr.registration_scheme) = 'cricos' and coalesce(pr.status, 'active') not in ('inactive', 'cancelled', 'archived')
  having count(distinct upper(btrim(pr.registration_code))) = 1;
  if v_cricos is null then raise exception 'INVALID_INPUT: the university has no single CRICOS provider code' using errcode = '22023'; end if;
  if exists (select 1 from pipeline.fee_schedule_registrations x cross join lateral unnest(coalesce(x.codes, '{}'::text[])) k
              where x.provider_cricos = v_cricos and x.url = v_url and x.fee_year = p_fee_year and x.state <> 'retired' and upper(btrim(k)) = any (v_codes)) then
    return jsonb_build_object('registered', false, 'reason', 'CODES_ALREADY_REGISTERED');
  end if;
  v_key := lower(v_cricos) || '_' || p_fee_year || '_' || left(md5(v_url || '|' || array_to_string(v_codes, ',') || '|' || p_fee_period), 12);  -- fixed: the key's own form
  if exists (select 1 from pipeline.fee_schedule_registrations x where x.schedule_key = v_key) then
    return jsonb_build_object('registered', false, 'reason', 'ALREADY_REGISTERED', 'schedule_key', v_key);
  end if;
  insert into pipeline.fee_schedule_registrations(schedule_key, provider_cricos, url, fee_year, basis, label, format, fee_period, codes, state, reason)
  values (v_key, v_cricos, v_url, p_fee_year, p_basis, btrim(p_label), p_format, p_fee_period, v_codes, p_state, btrim(p_reason))
  returning * into r;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('fee_schedules', 'fee_schedule_register', v_key,
          jsonb_build_object('provider_id', p_provider, 'provider_cricos', v_cricos, 'url', v_url, 'fee_year', p_fee_year, 'basis', p_basis, 'fee_period', p_fee_period,
                             'codes', to_jsonb(v_codes), 'state', p_state, 'reason', btrim(p_reason),
                             'by', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user), 'change_ref', 'CF-247 s1990'));
  return jsonb_build_object('registered', true, 'schedule_key', r.schedule_key, 'state', r.state, 'fee_year', r.fee_year, 'codes', to_jsonb(v_codes));
end $f$;
revoke all on function security.fee_schedule_register_v2(uuid, text, integer, text, text, text, text, text, text, text[]) from public, anon, authenticated;
comment on function security.fee_schedule_register_v2(uuid, text, integer, text, text, text, text, text, text, text[]) is 'CF-247 s1990: register a university fee list; with a code list, a registration that covers only those codes for its stated period beside the list''s other registrations.';

do $rb$
begin
  if pg_get_functiondef('security.fee_schedule_bind_v1(uuid,text,text)'::regprocedure) !~ '''exact_title''::text' then raise exception 's1990 read-back: bind'; end if;
  if pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure) !~ 'case when g\.code like ''T:%'' then' then raise exception 's1990 read-back: apply'; end if;
  if pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) !~ 'title_scoped as' then raise exception 's1990 read-back: verified'; end if;
end $rb$;
