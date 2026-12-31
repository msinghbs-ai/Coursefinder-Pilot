-- CF-247 s2342 FeeSchedule-RegisterWithoutCricos, part (a), the database (name: COORD-S1 release 573 section 5; order: release 582).
--   A fee list could be registered, read back, checked and written only for a university of the Australian register, in Australian dollars, and only where its rows print a register code.
--   (1) A list belongs to the university's one code in its own country's provider register (ref.registration_schemes), and its courses to that country's course registers. The currency is the
--       country's own (ref.countries.default_currency_code). The country, the register and the currency are read, never named here. A country whose register is not active stays refused.
--   (2) A list whose rows carry the course's name and no code (rows_by_title, off): a row counts only when the list's own stored text prints it as one line, the name and then nothing but one amount
--       for each year of its table's heading, and the amount stands in the registration's named year column. It goes to the one active course of that exact title; the parts the
--       university's own rule all.identity_title_ignore_patterns names are set aside on both sides. Every other row is held with its reason: a range, a missing cell, a year named twice,
--       a name on two rows, words after the name.
--   A list of the Australian register reads, binds and writes exactly as before: every new branch asks first for another register or for rows_by_title, and both are off on every list held today.
--   Two new columns stand beside the old ones. The check on provider_cricos still takes only the Australian form: widening it needs a constraint replaced, which the deploy refuses, so it is
--   docs/paste/PASTE-S2342-FEE-LIST-REGISTER-CODE.sql for the Platform Admin. Until it is pasted, a list of another register is refused at its registration, and nothing else changes.
--   Not in this change: the reader of such a list (part (b), the worker) and the automatic cohort (security.brain_fee_schedule_cohort_v1), which keeps the Australian register only.
-- Definitions are changed in place, by exact statement; the migration stops if one is not the definition read on 31 Dec 2026.
-- G3 untouched. No setting, job, cron, rule value or fee. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: 10 functions in place, named in the pre-flight below
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2342-fee-list-other-registers-contract.spec.mjs; rolled-back database test supabase/tests/s2342_fee_list_other_registers.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the table and the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)', '95d4a7a48c12aa7a03a6b8a031e0cf64'),
      ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', 'bf0752e30ec1da173e83faf5e6220d54'),
      ('public.svc_fee_schedule_capture_v1(text,integer,text,text,text,text,integer,text)', '8de4d245821e62c823b53a145731712c'),
      ('public.svc_fee_schedule_preview(text,integer,jsonb)', '09c88612ed276c55eb112933ab0ca3ad'),
      ('public.svc_fee_schedule_registrations_v2(boolean)', '72f38327de087189a1ea70a1ae7af75a'),
      ('security.fee_schedule_bind_v1(uuid,text,text)', '3216dbd8b078530c357d8965cf93fb3e'),
      ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', '0f7f9a2d524654980cd7b56719a4c914'),
      ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', '5546bbc858f33ee97f3f55bc9f4244c2'),
      ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)', '1f4bd81b90eafedab182115a27cf234b'),
      ('public.svc_coursefacts_apply_record(uuid,uuid,text,text,text,text,text,jsonb,boolean)', 'e6400aac190a3c79fb5898e3351a431f')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2342 pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

alter table pipeline.fee_schedule_registrations
  add column if not exists provider_register text not null default 'cricos',
  add column if not exists rows_by_title boolean not null default false;
comment on column pipeline.fee_schedule_registrations.provider_register is
  'CF-247 s2342: the provider register (ref.registration_schemes) the code in provider_cricos belongs to; set by the registration from the university''s country.';
comment on column pipeline.fee_schedule_registrations.rows_by_title is
  'CF-247 s2342: the list''s rows carry the course''s name and no code; read under the heading in amount_header_quote. Set with security.fee_schedule_registration_rows_by_title_set_v1.';

create or replace function security.provider_register_schemes_v1(p_provider uuid)
 returns text[] language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2342: the provider country's active provider registers (ref.registration_schemes kind provider_registration), lower case. Beside security.course_register_schemes_v1
  select coalesce(array_agg(distinct lower(s.scheme) order by lower(s.scheme)), '{}'::text[])
    from catalogue.providers p join ref.countries c on c.id = p.country_id
    join ref.registration_schemes s on s.country_code = c.iso_alpha2 and s.kind = 'provider_registration' and s.status = 'active'
   where p.id = p_provider
$function$;

create or replace function security.fee_list_country_v1(p_code text, p_register text)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2342: the country and the currency of the one university a fee list's code names; null where it names none or two
  select case when count(distinct p.id) = 1 then jsonb_build_object('country', min(c.iso_alpha2), 'currency', min(c.default_currency_code)) end
    from catalogue.provider_registrations r join catalogue.providers p on p.id = r.provider_id join ref.countries c on c.id = p.country_id
   where lower(r.registration_scheme) = p_register and upper(btrim(r.registration_code)) = upper(btrim(p_code)) and r.status = 'active'
$function$;

create or replace function security.fee_schedule_title_row_check_v1(p_text text, p_header text, p_year integer, p_title text, p_amount numeric, p_quote text)
 returns text language plpgsql immutable set search_path to ''
as $function$
-- CF-247 s2342: is this row, as handed on, what the list's stored text prints? Null: yes. Otherwise the reason it is held. Structure only: lines, years and amounts.
declare
  v_lines text[]; v_q text; v_t text; v_h text; v_at int; v_n int; i int; v_years text[]; v_cells text[]; v_pos int;
begin
  if nullif(btrim(coalesce(p_text, '')), '') is null then return 'LIST_TEXT_NOT_READ'; end if;
  v_h := lower(btrim(regexp_replace(coalesce(p_header, ''), '\s+', ' ', 'g')));
  if v_h !~ ('\m' || p_year || '\M') then return 'YEAR_COLUMN_NOT_NAMED'; end if;
  v_q := btrim(regexp_replace(regexp_replace(replace(coalesce(p_quote, ''), '|', ' '), '\s+', ' ', 'g'), '[$] ', '$', 'g'));
  v_t := btrim(regexp_replace(coalesce(p_title, ''), '\s+', ' ', 'g'));
  if v_t = '' or v_q = '' then return 'ROW_WITHOUT_NAME'; end if;
  select array_agg(btrim(regexp_replace(regexp_replace(replace(l.x, '|', ' '), '\s+', ' ', 'g'), '[$] ', '$', 'g')) order by l.o) into v_lines
    from regexp_split_to_table(p_text, E'\n') with ordinality l(x, o);
  select count(*), min(l.o) into v_n, v_at from unnest(v_lines) with ordinality l(x, o) where l.x = v_q;
  if v_n <> 1 then return 'ROW_NOT_ONE_PRINTED_LINE'; end if;
  -- the name, then amounts and nothing else: a range, a note or more words after the name is not this row's form
  if left(v_q, length(v_t) + 1) <> v_t || ' ' then return 'NAME_NOT_AT_ROW_START'; end if;
  v_cells := regexp_split_to_array(substr(v_q, length(v_t) + 2), ' ');
  if exists (select 1 from unnest(v_cells) c(x) where c.x !~ '^[$]?([0-9]{1,3}(,[0-9]{3})+|[0-9]{4,6})([.][0-9]{2})?$') then return 'WORDS_BESIDE_THE_AMOUNTS'; end if;
  -- the row's own table: straight up to the nearest line with no amount, which must be the heading that prints the named column once
  i := v_at - 1;
  while i >= 1 and (v_lines[i] = '' or v_lines[i] ~ '[$]?[0-9]{1,3}(,[0-9]{3})+') loop i := i - 1; end loop;
  if i < 1 then return 'HEADING_NOT_ABOVE_ROW'; end if;
  v_n := (length(lower(v_lines[i])) - length(replace(lower(v_lines[i]), v_h, ''))) / length(v_h);
  if v_n <> 1 then return 'HEADING_NOT_ABOVE_ROW'; end if;
  select array_agg(m.x[1] order by m.o) into v_years from regexp_matches(v_lines[i], '\m((?:19|20)[0-9]{2})\M', 'g') with ordinality m(x, o);
  if cardinality(array_positions(v_years, p_year::text)) <> 1 then return 'YEAR_COLUMN_NOT_ONE'; end if;
  if cardinality(v_years) <> cardinality(v_cells) then return 'CELLS_DO_NOT_MATCH_HEADING'; end if;
  v_pos := array_position(v_years, p_year::text);
  if translate(v_cells[v_pos], '$,', '')::numeric is distinct from p_amount then return 'AMOUNT_NOT_IN_YEAR_COLUMN'; end if;
  return null;
end $function$;

create or replace function security.fee_schedule_registration_rows_by_title_set_v1(p_schedule text, p_rows_by_title boolean, p_reason text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2342: whether a fee list's rows carry the course's name and no code. Configuration, set with a reason and logged with its reverse
declare r pipeline.fee_schedule_registrations;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule
    raise exception 'Platform Admin or the service required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if p_rows_by_title is null then raise exception 'INVALID_INPUT: say whether the rows carry the name only' using errcode = '22023'; end if;
  select * into r from pipeline.fee_schedule_registrations x where x.schedule_key = p_schedule for update;
  if not found then raise exception 'INVALID_INPUT: no such fee list registration' using errcode = '22023'; end if;
  if p_rows_by_title and (r.row_code <> 'registry' or coalesce(cardinality(r.codes), 0) > 0) then
    raise exception 'INVALID_INPUT: a list read by code is not read by name' using errcode = '22023'; end if;
  if p_rows_by_title and coalesce(r.amount_header_quote, '') !~ ('\m' || r.fee_year || '\M') then
    raise exception 'INVALID_INPUT: name the year''s own column first (security.fee_schedule_registration_amount_header_set_v1)' using errcode = '22023'; end if;
  update pipeline.fee_schedule_registrations x set rows_by_title = p_rows_by_title, updated_at = now(), reason = left(btrim(p_reason), 500) where x.schedule_key = p_schedule;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'fee_schedule_rows_by_title', p_schedule,
          jsonb_build_object('before', r.rows_by_title, 'after', p_rows_by_title, 'reason', btrim(p_reason), 'change_ref', 'CF-247 s2342 (COORD-S1 release 573)',
                             'reverse', format('select security.fee_schedule_registration_rows_by_title_set_v1(%L, %s, <reason>)', p_schedule, r.rows_by_title)),
          auth.uid());
  return jsonb_build_object('ok', true, 'schedule', p_schedule, 'before', r.rows_by_title, 'after', p_rows_by_title);
end $function$;

revoke all on function security.provider_register_schemes_v1(uuid) from public, anon, authenticated, service_role;
revoke all on function security.fee_list_country_v1(text, text) from public, anon, authenticated, service_role;
revoke all on function security.fee_schedule_title_row_check_v1(text, text, integer, text, numeric, text) from public, anon, authenticated, service_role;
revoke all on function security.fee_schedule_registration_rows_by_title_set_v1(text, boolean, text) from public, anon, authenticated, service_role;
grant execute on function security.fee_schedule_registration_rows_by_title_set_v1(text, boolean, text) to service_role;

do $edit$
declare g record; e record; d text;
begin
  for g in select v.sig, jsonb_agg(jsonb_build_object('was', v.was, 'now_is', v.now_is)) edits from (values
    ('security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)', $x$  select min(upper(btrim(pr.registration_code))) into v_cricos from catalogue.provider_registrations pr
   where pr.provider_id = p_provider and lower(pr.registration_scheme) = 'cricos' and coalesce$x$, $x$  -- CF-247 s2342: the university's one code in its own country's provider register, and which register that is
  select min(upper(btrim(pr.registration_code))), min(lower(pr.registration_scheme)) into v_cricos, v_register from catalogue.provider_registrations pr
   where pr.provider_id = p_provider and lower(pr.registration_scheme) = any (security.provider_register_schemes_v1(p_provider)) and coalesce$x$),
    ('security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)', $x$the university has no single CRICOS provider code$x$, $x$the university has no single code in its country''s provider register$x$),
    ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', $x$  select min(upper(btrim(pr.registration_code))) into v_cricos from catalogue.provider_registrations pr
   where pr.provider_id = p_provider and lower(pr.registration_scheme) = 'cricos' and coalesce$x$, $x$  -- CF-247 s2342: the university's one code in its own country's provider register, and which register that is
  select min(upper(btrim(pr.registration_code))), min(lower(pr.registration_scheme)) into v_cricos, v_register from catalogue.provider_registrations pr
   where pr.provider_id = p_provider and lower(pr.registration_scheme) = any (security.provider_register_schemes_v1(p_provider)) and coalesce$x$),
    ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', $x$the university has no single CRICOS provider code$x$, $x$the university has no single code in its country''s provider register$x$),
    ('security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)', $x$declare v_cricos text;$x$, $x$declare v_register text; v_cricos text;$x$),
    ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', $x$        v_cricos text; v_url text$x$, $x$        v_register text; v_cricos text; v_url text$x$),
    ('security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)', $x$registrations(schedule_key, provider_cricos, url, fee_year, basis, label, format, fee_period, state, reason)
  values (v_key, v_cricos,$x$, $x$registrations(schedule_key, provider_register, provider_cricos, url, fee_year, basis, label, format, fee_period, state, reason)
  values (v_key, v_register, v_cricos,$x$),
    ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', $x$registrations(schedule_key, provider_cricos, url, fee_year, basis, label, format, fee_period, codes, state, reason)
  values (v_key, v_cricos,$x$, $x$registrations(schedule_key, provider_register, provider_cricos, url, fee_year, basis, label, format, fee_period, codes, state, reason)
  values (v_key, v_register, v_cricos,$x$),
    ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', $x$lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = k)) then$x$, $x$lower(cr.scheme) = any (security.course_register_schemes_v1(p_provider)) and upper(btrim(cr.registration_code)) = k)) then$x$),
    ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', $x$every listed code is an active CRICOS code of this university$x$, $x$every listed code is an active course register code of this university$x$),
    ('public.svc_fee_schedule_capture_v1(text,integer,text,text,text,text,integer,text)', $x$   where r.registration_scheme = 'cricos' and upper$x$, $x$   where lower(r.registration_scheme) = any (security.provider_register_schemes_v1(r.provider_id)) and upper$x$),
    ('public.svc_fee_schedule_capture_v1(text,integer,text,text,text,text,integer,text)', $x$unknown provider CRICOS code$x$, $x$unknown provider register code$x$),
    ('public.svc_fee_schedule_capture_v1(text,integer,text,text,text,text,integer,text)', $x$'layer2/AU/fee-schedules/' ||$x$, $x$'layer2/' || (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = v_pid) || '/fee-schedules/' ||$x$),
    ('public.svc_fee_schedule_preview(text,integer,jsonb)', $x$where c.iso_alpha2='AU' and lower(pr.registration_scheme)='cricos' and$x$, $x$where lower(pr.registration_scheme)=any(security.provider_register_schemes_v1(pr.provider_id)) and$x$),
    ('public.svc_fee_schedule_preview(text,integer,jsonb)', $x$provider CRICOS not resolved$x$, $x$provider register code not resolved$x$),
    ('public.svc_fee_schedule_registrations_v2(boolean)', $x$           'tableHeading', r.table_heading,$x$, $x$           'rowsByTitle', case when r.rows_by_title then true end,  -- CF-247 s2342: present only on a list whose rows carry the course's name and no code
           'register', case when r.provider_register <> 'cricos' then r.provider_register end,  -- CF-247 s2342: the three are present only on a list of another country's register
           'country', case when r.provider_register <> 'cricos' then security.fee_list_country_v1(r.provider_cricos, r.provider_register)->>'country' end,
           'currency', case when r.provider_register <> 'cricos' then security.fee_list_country_v1(r.provider_cricos, r.provider_register)->>'currency' end,
           'tableHeading', r.table_heading,$x$),
    ('security.fee_schedule_bind_v1(uuid,text,text)', $x$        v_re text :=$x$, $x$        v_schemes text[] := security.course_register_schemes_v1(p_provider); v_ignore jsonb;  -- CF-247 s2342
        v_re text :=$x$),
    ('security.fee_schedule_bind_v1(uuid,text,text)', $x$  -- s1990: a row with no code binds by its exact title, unique among the university's active courses
  if v_code = '' then
$x$, $x$  -- s1990: a row with no code binds by its exact title, unique among the university's active courses
  if v_code = '' then
    -- CF-247 s2342: no such title: the same comparison with the parts set aside that the university's rule all.identity_title_ignore_patterns names, on both sides. No rule: nothing more
    v_ignore := security.reader_rule_v1(p_provider, 'all', 'identity_title_ignore_patterns', null);
    if v_t is null and jsonb_typeof(v_ignore) = 'array' then
      v_title := lower(regexp_replace(security.identity_title_strip_v1(p_title, v_ignore), '[^[:alnum:]]', '', 'g'));
      if length(v_title) >= 8 then  -- fixed: as above
        select (array_agg(c.id))[1] into v_t from catalogue.courses c
         where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(regexp_replace(security.identity_title_strip_v1(c.canonical_title, v_ignore), '[^[:alnum:]]', '', 'g')) = v_title having count(*) = 1;
      end if;
    end if;
$x$),
    ('security.fee_schedule_bind_v1(uuid,text,text)', $x$where cr.course_id = v_t and lower(cr.scheme) = 'cricos'
                                  and$x$, $x$where cr.course_id = v_t and lower(cr.scheme) = any (v_schemes)
                                  and$x$),
    ('security.fee_schedule_bind_v1(uuid,text,text)', $x$  if v_re is null then return; end if;
$x$, $x$  -- CF-247 s2342: a code of another form that the country's course register holds for one active course of the university
  select count(distinct c.id), (array_agg(distinct c.id))[1] into v_n, v_c from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id
   where c.provider_id = p_provider and c.lifecycle_status = 'active' and lower(cr.scheme) = any (v_schemes) and upper(btrim(cr.registration_code)) = v_code;
  if v_n = 1 then
    if v_t is not null and v_t <> v_c then return query select null::uuid, null::text, null::text, 'code_conflicts_bound_page'::text, v_t; return; end if;
    return query select v_c, v_code, 'register'::text, null::text, null::uuid; return;
  end if;
  if v_re is null then return; end if;
$x$),
    ('security.fee_schedule_bind_v1(uuid,text,text)', $x$where cr.course_id = v_c and lower(cr.scheme) = 'cricos'
                               order$x$, $x$where cr.course_id = v_c and lower(cr.scheme) = any (v_schemes)
                               order$x$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', $x$ v_parent jsonb;  -- CF-247 s2012$x$, $x$ v_cur text;  -- CF-247 s2342: the currency of the university's country
 v_parent jsonb;  -- CF-247 s2012$x$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', $x$ join ref.countries c on c.id=p.country_id where c.iso_alpha2='AU' and lower(r.registration_scheme)='cricos'
$x$, $x$ join ref.countries c on c.id=p.country_id where lower(r.registration_scheme)=reg.provider_register and lower(r.registration_scheme)=any(security.provider_register_schemes_v1(p.id))  -- CF-247 s2342
$x$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', $x$ select * into strict artifact from$x$, $x$ select c.default_currency_code into v_cur from ref.countries c where c.id=provider.country_id;
 if v_cur is null then raise exception 'The country of the university has no currency'; end if;
 select * into strict artifact from$x$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', $x$ with codes as (select upper(btrim(x.course_cricos)) code,min(x.amount) amount from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric)
    group by upper(btrim(x.course_cricos)) having count(*)=1),
 bound as (select b.code,b.amount,x.course_id course from codes b cross join lateral security.fee_schedule_bind_v1(provider.id,b.code,null) x$x$, $x$ -- CF-247 s2342: on a list whose rows carry the course's name and no code, the name is the row's key
 with codes as (select case when reg.rows_by_title then 'T:'||lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g')) else upper(btrim(x.course_cricos)) end code,min(x.amount) amount,min(x.title) title
    from jsonb_to_recordset(p_rows) x(course_cricos text,amount numeric,title text) group by 1 having count(*)=1),
 bound as (select b.code,b.amount,x.course_id course from codes b cross join lateral security.fee_schedule_bind_v1(provider.id,case when reg.rows_by_title then '' else b.code end,case when reg.rows_by_title then b.title end) x$x$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', $x$bool_and(coalesce(f.currency_code='AUD' and$x$, $x$bool_and(coalesce(f.currency_code=v_cur and$x$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', $x$'facts',jsonb_build_array('international_fee'),'course_identity','exact CRICOS course code within the provider'))$x$, $x$'facts',jsonb_build_array('international_fee'),'course_identity',case when reg.rows_by_title then 'exact title, unique within the provider' when reg.provider_register='cricos' then 'exact CRICOS course code within the provider' else 'exact course register code within the provider' end))$x$),
    ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', $x$     'Exact CRICOS course code within the provider','Retained$x$, $x$     case when reg.rows_by_title then 'Exact title, unique within the provider' when reg.provider_register='cricos' then 'Exact CRICOS course code within the provider' else 'Exact course register code within the provider' end,'Retained$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$ v_list_text text;  -- CF-247 s2238 FeeSchedule-GroupRow$x$, $x$ v_list_text text;  -- CF-247 s2238 FeeSchedule-GroupRow
  v_cur text; v_schemes text[]; v_names text[]; v_ignore jsonb; v_title_held jsonb := '[]'::jsonb; v_title_rows jsonb := '[]'::jsonb;  -- CF-247 s2342$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$      and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
    and exists(select from$x$, $x$      and lower(pr.registration_scheme)=reg.provider_register and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))  -- CF-247 s2342: the register the list's code belongs to
    and exists(select from$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$    raise exception 'D-4: fee service source differs from the official registered URL';
  end if;
$x$, $x$    raise exception 'D-4: fee service source differs from the official registered URL';
  end if;
  -- CF-247 s2342: the country's currency and course registers
  select c.default_currency_code into v_cur from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = fee_source.provider_id;
  v_schemes := security.course_register_schemes_v1(fee_source.provider_id);
  if v_cur is null then return jsonb_build_object('applied',0,'reason','COUNTRY_CURRENCY_MISSING'); end if;
$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$  v_own := reg.row_code = 'own_code';
$x$, $x$  v_own := reg.row_code = 'own_code';
  -- CF-247 s2342 (COORD-S1 release 573 section 5): a list whose rows carry the course's name and no code. Each row is proved on the list's own stored text: one printed line, the name and
  -- nothing else before the amounts, and the amount in the column the registration names for the year. A row that is not proved is held with its reason
  if reg.rows_by_title then
    if v_total or v_own or exists (select 1 from jsonb_array_elements(p_rows) x where nullif(btrim(coalesce(x->>'course_cricos', '')), '') is not null) then
      return jsonb_build_object('applied',0,'reason','TITLE_LIST_FORM_NOT_BUILT'); end if;
    v_ignore := security.reader_rule_v1(fee_source.provider_id, 'all', 'identity_title_ignore_patterns', null);
    select r.output->>'text' into v_list_text from pipeline.reader_job_results r
     where r.evidence_id = retained.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = p_sha256
       and coalesce(r.output->>'text_truncated', 'false') <> 'true' order by r.recorded_at desc limit 1;
    select array_agg(lower(regexp_replace(security.identity_title_strip_v1(regexp_replace(btrim(replace(l.x, '|', ' ')), '(\s+[$]?\s*[0-9][0-9,.]*)+\s*$', ''), v_ignore), '[^[:alnum:]]', '', 'g'))) into v_names
      from regexp_split_to_table(coalesce(v_list_text, ''), E'
') l(x) where l.x ~ '[0-9]{1,3}(,[0-9]{3})+';
    for v_x in select x from jsonb_array_elements(p_rows) x loop
      v_chk := to_jsonb(security.fee_schedule_title_row_check_v1(v_list_text, reg.amount_header_quote, p_fee_year, v_x->>'title', (v_x->>'amount')::numeric, v_x->>'quote'));
      -- a name printed on two rows of the list is no row's name, whichever of them is handed on; a list whose printed names cannot be counted is held whole
      if v_chk is null and coalesce(cardinality(array_positions(v_names, lower(regexp_replace(security.identity_title_strip_v1(v_x->>'title', v_ignore), '[^[:alnum:]]', '', 'g')))), 0) <> 1 then v_chk := to_jsonb('NAME_ON_TWO_ROWS'::text); end if;
      if v_chk is not null then v_title_held := v_title_held || jsonb_build_array(jsonb_build_object('title', v_x->>'title', 'reason', v_chk #>> '{}')); continue; end if;
      v_title_rows := v_title_rows || jsonb_build_array(v_x);
    end loop;
    if jsonb_array_length(v_title_rows) = 0 then return jsonb_build_object('applied',0,'reason','TITLE_ROWS_ALL_HELD','title_held',v_title_held); end if;
    p_rows := v_title_rows;
  end if;
$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$       where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(btrim(coalesce(v_x->>'course_cricos', '')));$x$, $x$       where lower(cr.scheme) = any (v_schemes) and upper(btrim(cr.registration_code)) = upper(btrim(coalesce(v_x->>'course_cricos', '')));$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$    where x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' and x.amount>0$x$, $x$    where (x.course_cricos ~ '^[0-9]{6}[0-9A-Z]$' or (reg.provider_register <> 'cricos' and btrim(coalesce(x.course_cricos,'')) <> '')) and x.amount>0$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$      on lower(cr.scheme)='cricos' and upper(btrim(cr.registration_code))=i.course_cricos$x$, $x$      on lower(cr.scheme)=any(v_schemes) and upper(btrim(cr.registration_code))=i.course_cricos$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$      and lower(regexp_replace(c.canonical_title,'[^[:alnum:]]','','g'))=lower(regexp_replace(coalesce(x.title,''),'[^[:alnum:]]','','g'))$x$, $x$      and lower(regexp_replace(case when reg.rows_by_title then security.identity_title_strip_v1(c.canonical_title,v_ignore) else c.canonical_title end,'[^[:alnum:]]','','g'))
         =lower(regexp_replace(case when reg.rows_by_title then security.identity_title_strip_v1(x.title,v_ignore) else coalesce(x.title,'') end,'[^[:alnum:]]','','g'))  -- CF-247 s2342$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$            and not exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'$x$, $x$            and not exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)=any(v_schemes)$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$        or exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)='cricos'$x$, $x$        or exists (select from catalogue.course_registrations cr where cr.course_id=t.course_id and lower(cr.scheme)=any(v_schemes)$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$         and f.audience = 'international' and f.currency_code = 'AUD' and$x$, $x$         and f.audience = 'international' and f.currency_code = v_cur and$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$'basis', m.basis, 'currency_code', 'AUD', 'audience'$x$, $x$'basis', m.basis, 'currency_code', v_cur, 'audience'$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code='AUD'
$x$, $x$      and f.fee_year=p_fee_year and f.audience='international' and f.currency_code=v_cur
$x$),
    ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', $x$    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;$x$, $x$    || case when reg.rows_by_title then jsonb_build_object('title_held', v_title_held) else '{}'::jsonb end  -- CF-247 s2342
    || case when v_total then jsonb_build_object('group_held', v_group_held) else '{}'::jsonb end;$x$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)', $x$v_courses uuid[]:=array[]::uuid[]; v_n int;$x$, $x$v_courses uuid[]:=array[]::uuid[]; v_n int; v_cur text;$x$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)', $x$       and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))$x$, $x$       and lower(pr.registration_scheme)=coalesce(v_reg.provider_register,'cricos') and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))  -- CF-247 s2342$x$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)', $x$  if v_source is null then raise exception 'no qualified fee schedule source for provider %', p_provider_cricos; end if;
$x$, $x$  if v_source is null then raise exception 'no qualified fee schedule source for provider %', p_provider_cricos; end if;
  select c.default_currency_code into strict v_cur from catalogue.providers p join ref.countries c on c.id=p.country_id where p.id=v_provider;  -- CF-247 s2342: the country's own currency
$x$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)', $x$'fee_basis',v_row_basis,'currency_code','AUD','audience','international',$x$, $x$'fee_basis',v_row_basis,'currency_code',v_cur,'audience','international',$x$),
    ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)', $x$'bound_by',r.bound_by,'schedule_code',r.code),true);$x$, $x$'bound_by',r.bound_by,'schedule_code',r.code)
        || case when coalesce(v_reg.rows_by_title,false) then jsonb_build_object('bound_course_id',r.course_id) else '{}'::jsonb end,true);  -- CF-247 s2342: a row without a code names its course by the binding$x$),
    ('public.svc_coursefacts_apply_record(uuid,uuid,text,text,text,text,text,jsonb,boolean)', $x$where c.iso_alpha2='AU' and lower(pr.registration_scheme)='cricos' and$x$, $x$where lower(pr.registration_scheme)=any(security.provider_register_schemes_v1(pr.provider_id)) /* CF-247 s2342 */ and$x$),
    ('public.svc_coursefacts_apply_record(uuid,uuid,text,text,text,text,text,jsonb,boolean)', $x$provider CRICOS not resolved$x$, $x$provider register code not resolved$x$),
    ('public.svc_coursefacts_apply_record(uuid,uuid,text,text,text,text,text,jsonb,boolean)', $x$where c.provider_id=v_provider and lower(cr.scheme)='cricos' and$x$, $x$where c.provider_id=v_provider and lower(cr.scheme)=any(security.course_register_schemes_v1(v_provider)) and$x$),
    ('public.svc_coursefacts_apply_record(uuid,uuid,text,text,text,text,text,jsonb,boolean)', $x$ if v_course is null then raise exception 'course CRICOS not resolved';end if;
$x$, $x$ -- CF-247 s2342: a fee list row without a code names its course by the list writer's own binding (unique exact title); it must be an active course of this university
 if nullif(p_payload->>'bound_course_id','') is not null then
   select c.id into v_course from catalogue.courses c where c.id=(p_payload->>'bound_course_id')::uuid and c.provider_id=v_provider and c.lifecycle_status='active';
 end if;
 if v_course is null then raise exception 'course register code not resolved';end if;
$x$),
    ('public.svc_coursefacts_apply_record(uuid,uuid,text,text,text,text,text,jsonb,boolean)', $x$source not qualified for AU course facts$x$, $x$source not qualified for course facts$x$)
    ) v(sig, was, now_is) group by v.sig loop  -- one new definition for each function, after all its statements are changed
    d := pg_get_functiondef(g.sig::regprocedure);
    for e in select x->>'was' was, x->>'now_is' now_is from jsonb_array_elements(g.edits) x loop
      if (length(d) - length(replace(d, e.was, ''))) <> length(e.was) then raise exception 's2342: a statement to change is not found exactly once in %: %', g.sig, left(e.was, 80); end if;
      d := replace(d, e.was, e.now_is);
    end loop;
    execute d;
  end loop;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_schedule_title_row_check_v1', 'L4 admit', 'Fee lists', 'Proves a fee list row that carries the course name and no code on the list''s own stored text', 'active', '{}'::text[], 's2342', 'COORD-S1 release 573 section 5')
on conflict do nothing;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.fee_schedule_register_v1(uuid,text,integer,text,text,text,text,text,text)', '9a6d6e275c3da191506bc317e9d9fd56'),
      ('security.fee_schedule_register_v2(uuid,text,integer,text,text,text,text,text,text,text[])', 'bf8ea67269eaca431c74019fd59ea9ca'),
      ('public.svc_fee_schedule_capture_v1(text,integer,text,text,text,text,integer,text)', 'ea9672a4e19fbdc255e0e1b2070263e2'),
      ('public.svc_fee_schedule_preview(text,integer,jsonb)', '24e50efab87725d09ab7a54d0d050752'),
      ('public.svc_fee_schedule_registrations_v2(boolean)', '6143d77cd34155351652e9c155f8bc16'),
      ('security.fee_schedule_bind_v1(uuid,text,text)', '43716e05475a38ea5fe8564bb51c2881'),
      ('security.fee_schedule_source_register_v1(text,jsonb,uuid,text,jsonb)', '10b4237b57437a646a230d3ce9638752'),
      ('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)', 'b223bc09bf127e6ddca043b20a7f96fb'),
      ('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)', 'd840b97dd0d23a640e3c7e569b24cc1f'),
      ('public.svc_coursefacts_apply_record(uuid,uuid,text,text,text,text,text,jsonb,boolean)', 'ef16bbb36c6528ecbdfac6150b84ec14')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2342 read-back: % is not the definition of this change', f.sig; end if;
  end loop;
  if exists (select 1 from pipeline.fee_schedule_registrations r where r.provider_register <> 'cricos' or r.rows_by_title) then raise exception 's2342 read-back: a list held today changed its form'; end if;
end $post$;
