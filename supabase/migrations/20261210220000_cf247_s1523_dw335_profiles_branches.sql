-- CF-247 s1523 (S1-Build; Platform Admin decision 1 Dec 2026 22:21 AEDT, DW-33.5: "Source the branch table from authoritative StudySquare.com
-- branches ... confirm address fields (street, suburb/city, state, postcode, country), keep S1-Build as sole schema/migration/RPC owner for first_name,
-- last_name, display_name, branch, full addresses (Partner Manager branches + Subagent), Curator+ Portal Admin enforcement, and per-user/bulk
-- reporting-button toggles"; SS-Programme-Control 23:35: "allow proposals without a student (make portal.proposals.given_name nullable)").
-- 1. Proposals without a named student: the save no longer refuses a blank given name (it stores null), and every place that joins the name into a
--    label or returns it keeps a string ('' for none). The column's NOT NULL rule is relaxed by the Platform Admin's paste file (the deploy refuses a
--    top-level drop): admin docs/paste/PASTE-S1523-PROPOSAL-GIVEN-NAME-OPTIONAL.sql.
-- 2. pipeline.org_branches: Study Square offices and partner branches (street, suburb or city, state, postcode, country, phone, mobile, head office,
--    opening soon, source page and when it was read). Seeded with the 28 offices listed under "Our Offices" on https://www.studysquare.com/contact
--    (read 1 Dec 2026 23:40 AEDT); "Opening Soon" is kept inactive. A Curator or above adds or edits a branch (partner branches included).
-- 3. Roles: security.roles keeps one role per rank (a unique rank), so Subagent and Partner Manager cannot be added beside Counsellor (rank 2)
--    without a role-model decision; they are not added here (recorded for the Platform Admin).
-- 4. pipeline.portal_user_profiles: first_name, last_name, display_name, branch, the person's own full address (subagents and partner managers) and
--    report_enabled (the Report button; on unless switched off).
-- 5. RPCs: public.portal_branches_v1 (signed-in read of active branches); public.admin_user_profile_v1: get / set (a person their own names, display
--    name, branch and address; a Curator or above anyone's), report_toggle (a Curator or above, one person or many, with a reason) and branch_upsert
--    (a Curator or above, with a reason); every change is logged in pipeline.admin_control_events (area portal_profiles).
-- The PDF footer contact (D-PUX-3) reads the counsellor's branch phone; with no branch it falls back to the counsellor's own work phone
-- (pipeline.portal_user_prefs.phone).
-- G1: no job. G2: no operational value. G3: not the consumer API; 75/48 checked. Locks and cron checked. Nothing dropped or deleted.
-- Replaces: public.portal_proposal_save_v1 (s1522), public.portal_proposal_get_v1 (md5 0d06e89b131e485febdd24e6918fc7f9),
--           pipeline.portal_proposal_json_v1 (s1522), public.portal_proposal_list_v1 (md5 d7a3713a63627efa4563396f4c94341e): blank given name only.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the table and function edits

create temp table s1523_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows, (select count(*) from pipeline.portal_proposals) proposals;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'pre-check: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if position('s1522' in pg_get_functiondef('public.portal_proposal_save_v1(jsonb)'::regprocedure)) = 0 then raise exception 'pre-check: s1522 is not applied'; end if;
end $pre$;

-- 1. proposals without a named student
-- The NOT NULL rule itself is relaxed by the Platform Admin's paste file (admin docs/paste/PASTE-S1523-PROPOSAL-GIVEN-NAME-OPTIONAL.sql): the deploy
-- refuses any top-level drop. Until it is pasted, a save with a blank given name is refused with the same message as today.

do $r$
declare d_save text := pg_get_functiondef('public.portal_proposal_save_v1(jsonb)'::regprocedure);
        d_get text := pg_get_functiondef('public.portal_proposal_get_v1(jsonb)'::regprocedure);
        d_json text := pg_get_functiondef('pipeline.portal_proposal_json_v1(uuid)'::regprocedure);
        d_list text := pg_get_functiondef('public.portal_proposal_list_v1(jsonb)'::regprocedure);
        o_raise text := 'if v_given = '''' then raise exception ''add the student''''s given name'' using errcode = ''22023''; end if;';
        o_ins text := 'values (v_ref, v_given, v_initial,';
        o_upd text := 'given_name = v_given, family_initial = v_initial,';
        o_lbl text := 'v_p.student_ref || '' '' || v_p.given_name ||';
        o_json text := '''given_name'', v_p.given_name,';
        o_list text := '''given_name'', p.given_name,';
begin
  if position('s1523' in d_save) > 0 then raise notice 's1523: already applied'; return; end if;
  if md5(d_get) <> '0d06e89b131e485febdd24e6918fc7f9' then raise exception 'pre-check: portal_proposal_get_v1 changed (live md5 %)', md5(d_get); end if;
  if md5(d_list) <> 'd7a3713a63627efa4563396f4c94341e' then raise exception 'pre-check: portal_proposal_list_v1 changed (live md5 %)', md5(d_list); end if;
  if (length(d_save) - length(replace(d_save, o_raise, ''))) / length(o_raise) <> 1 then raise exception 'pre-check: given-name refusal not where it was read'; end if;
  if (length(d_save) - length(replace(d_save, o_ins, ''))) / length(o_ins) <> 1 then raise exception 'pre-check: proposal insert not where it was read'; end if;
  if (length(d_save) - length(replace(d_save, o_upd, ''))) / length(o_upd) <> 1 then raise exception 'pre-check: proposal update not where it was read'; end if;
  if (length(d_save) - length(replace(d_save, o_lbl, ''))) / length(o_lbl) <> 1 then raise exception 'pre-check: save label not where it was read'; end if;
  if (length(d_get) - length(replace(d_get, o_lbl, ''))) / length(o_lbl) <> 1 then raise exception 'pre-check: get label not where it was read'; end if;
  if (length(d_json) - length(replace(d_json, o_json, ''))) / length(o_json) <> 1 then raise exception 'pre-check: json name not where it was read'; end if;
  if (length(d_list) - length(replace(d_list, o_list, ''))) / length(o_list) <> 1 then raise exception 'pre-check: list name not where it was read'; end if;
  execute replace(replace(replace(replace(d_save,
            o_raise, 'if v_given = '''' and exists (select 1 from information_schema.columns c where c.table_schema = ''pipeline'' and c.table_name = ''portal_proposals'' and c.column_name = ''given_name'' and c.is_nullable = ''NO'') then raise exception ''add the student''''s given name'' using errcode = ''22023''; end if;  -- s1523: a general proposal (no named student) stores a blank given name as null once the column allows it (paste file)'),
            o_ins, 'values (v_ref, nullif(v_given, ''''), v_initial,'),
            o_upd, 'given_name = nullif(v_given, ''''), family_initial = v_initial,'),
            o_lbl, 'v_p.student_ref || coalesce('' '' || v_p.given_name, '''') ||');
  execute replace(d_get, o_lbl, 'v_p.student_ref || coalesce('' '' || v_p.given_name, '''') ||  /* s1523 */');
  execute replace(d_json, o_json, '''given_name'', coalesce(v_p.given_name, ''''),  /* s1523 */');
  execute replace(d_list, o_list, '''given_name'', coalesce(p.given_name, ''''),  /* s1523 */');
end $r$;

-- 2. branches
create table if not exists pipeline.org_branches (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z0-9-]{3,60}$'),
  kind text not null default 'office' check (kind in ('office', 'partner_branch')),
  name text not null check (length(btrim(name)) between 2 and 120),
  street text,
  suburb_city text,
  state text,
  postcode text,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  phone text,
  mobile text,
  head_office boolean not null default false,
  opening_soon boolean not null default false,
  active boolean not null default true,
  source_url text,
  source_checked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table pipeline.org_branches is 'CF-247 s1523 (DW-33.5): Study Square offices (kind office, from https://www.studysquare.com/contact "Our Offices") and partner branches (kind partner_branch, added by a Curator or above), with the address fields street, suburb or city, state, postcode and country, and the branch phone used on the proposal PDF footer.';
alter table pipeline.org_branches enable row level security;
revoke all on table pipeline.org_branches from public, anon, authenticated;

insert into pipeline.org_branches (code, kind, name, street, suburb_city, state, postcode, country_code, phone, mobile, head_office, opening_soon, active, source_url, source_checked_at) values
  ('ss-melbourne', 'office', 'Study Square Melbourne (Head Office)', 'Level 14, 330 Collins Street', 'Melbourne', 'VIC', '3000', 'AU', '+61-3-90696175', null, true, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-brisbane', 'office', 'Study Square Brisbane', '12/20 Success Circuit', 'Augustine Heights', 'QLD', '4300', 'AU', '+61-4-34836716', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-perth', 'office', 'Study Square Perth', 'Suite 21, 755 Albany Highway', 'East Victoria Park', 'WA', '6101', 'AU', '0-4-21238359', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-thimphu', 'office', 'Study Square Bhutan', 'Dr. Samdrup Building, Babesa Highway', 'Thimphu', null, null, 'BT', '+97577417647', '77417647', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-anand', 'office', 'Study Square Anand', 'G-3 Gajanan Business Hub, Nr. Elecon Triangle Garden, Bakrol Lambhvel Road, Vallabh Vidhyanagar', 'Anand', null, '388120', 'IN', null, '+91 9558200555', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-bhubaneswar', 'office', 'Study Square Bhubaneswar', '3rd floor, Sabera Colony, Nilakantha Nagar, Nayapalli', 'Bhubaneswar', 'Odisha', '751012', 'IN', '+91 7008516281', '+91 9201951683', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-hyderabad-jubilee-hills', 'office', 'Study Square Hyderabad – Jubilee Hills', 'Number 323, 3rd Floor, Sl Jubilee, Plot No.1202 & 1215A, Road No. 36, Jubilee Hills', 'Hyderabad', 'Telangana', '500033', 'IN', null, '+91 9111911178', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-hyderabad-lb-nagar', 'office', 'Study Square Hyderabad – LB Nagar', 'Door No 1032, 10th Floor, Prajay Princeton Towers, Saroor Nagar, Kothapet, LB Nagar', 'Hyderabad', 'Telangana', '500074', 'IN', null, '+91 9111911178', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-pune', 'office', 'Study Square Pune', 'CTS 366, Downtown - The City Centre, B Wing, 2nd Floor, S.No. 2/1, near Mhatre Bridge, Erandwane', 'Pune', 'Maharashtra', '411004', 'IN', null, '+919021870720', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-rajkot', 'office', 'Study Square Rajkot', '101, First Floor, Business Centrum, Madhur Nagar, Opposite Kings Height, Amin Marg', 'Rajkot', null, '360001', 'IN', '+91 9724748040', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-surat', 'office', 'Study Square Surat', '302, Solaris Athena, Next to Dhiraj Sons, Athwagate', 'Surat', null, '395001', 'IN', null, '+91 9724674230', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-bali', 'office', 'Study Square Bali', 'KE(M)BALI HUB, Jalan Sunset Road no.28', 'Badung', 'Bali', '80361', 'ID', '+62 819 0552 2022', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-kendari', 'office', 'Study Square Kendari', 'Pesantren, Bende, Kadia', 'Kendari', 'South East Sulawesi', '93111', 'ID', '+62 82215493233', '+62 82293152454', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-south-jakarta', 'office', 'Study Square South Jakarta', 'Pondok Indah Office Tower 2, 15th Floor, Jl. Sultan Iskandar Muda Kav. V-TA, Pondok Indah, Kebayoran Lama', 'South Jakarta', 'Jakarta', '12310', 'ID', '+62 811 812 0712', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-central-jakarta', 'office', 'Study Square Central Jakarta', 'Gd. Cyber 2 Tower, 17th Floor, Jl. H.R. Rasuna Said Block X-5 Kav 13', 'Jakarta', 'Jakarta', '12950', 'ID', '+62 215 032 3753', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-tangerang', 'office', 'Study Square Tangerang', 'Giri Loka 1 K/12 BSD City, Serpong', 'Tangerang', null, '15322', 'ID', '+62 811 870 9808', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-nairobi', 'office', 'Study Square Nairobi', '6th Floor, Westend Towers, Waiyaki Way, Sarit', 'Nairobi', null, '00606', 'KE', '+254 20421 4000', '+254 792235989', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-gyaneshwor', 'office', 'Study Square Gyaneshwor (Head Office)', 'Study Square Tower, 1st Floor, Panch Marg, Gyaneshwor', 'Kathmandu', null, '44600', 'NP', '01-5970-786', '+977-9803544455', true, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-baneshwor', 'office', 'Study Square Baneshwor (Opening Soon)', 'Baneshwor (exact location to be announced)', 'Kathmandu', null, null, 'NP', null, null, false, true, false, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-bhairahawa', 'office', 'Study Square Bhairahawa', 'Nidhan Bhawan, Narayan Path - 08', 'Bhairahawa', null, null, 'NP', '071-591350', '+977-9820591350', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-birgunj', 'office', 'Study Square Birgunj', 'Popular Street, Gahawa Tole (near Maisthan Bidhyapith School)', 'Birgunj', null, null, 'NP', '01-51525060', '+977-9802334140', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-ghorahi', 'office', 'Study Square Ghorahi', '15 BP Chowk, Dang', 'Ghorahi', null, '22400', 'NP', '082-591456', '+977-9857855586', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-itahari', 'office', 'Study Square Itahari', 'Magar Complex, 1st Floor, Sangit Chowk, Itahari-6', 'Itahari', null, null, 'NP', null, '+977-9822774213', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-pokhara', 'office', 'Study Square Pokhara', 'Saleways Tower, Level 4, Chipledhunga, Pokhara-4', 'Pokhara', null, null, 'NP', null, '+977-9856087745', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-putalisadak', 'office', 'Study Square Putalisadak', 'NMB Bank Building, Level 1, Putalisadak', 'Kathmandu', null, null, 'NP', null, '+977-9744449922', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-nueva-ecija', 'office', 'Study Square Nueva Ecija', 'Cabanatuan-Papaya Rd, Sta. Arcadia', 'Cabanatuan City', 'Nueva Ecija', '3100', 'PH', '+63 945 551 0287', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-cavite', 'office', 'Study Square Cavite', 'Unit 202 Bldg. 6 SICI Residences, Filipinas Paradise Homes, Governors Drive, Sabang', 'Naic', 'Cavite', '4110', 'PH', '+63 939 769 7979', null, false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00'),
  ('ss-colombo', 'office', 'Study Square Sri Lanka', 'Ground Floor, No 70, Maya Avenue', 'Colombo 6', null, null, 'LK', '+6161414565672', '0414565672', false, false, true, 'https://www.studysquare.com/contact', '2026-12-01 12:40:00+00')
on conflict (code) do nothing;

-- 4. profiles
create table if not exists pipeline.portal_user_profiles (
  user_id uuid primary key,
  first_name text check (first_name is null or length(btrim(first_name)) between 1 and 60),
  last_name text check (last_name is null or length(btrim(last_name)) between 1 and 60),
  display_name text check (display_name is null or length(btrim(display_name)) between 1 and 80),
  branch_id uuid references pipeline.org_branches (id),
  street text,
  suburb_city text,
  state text,
  postcode text,
  country_code text check (country_code is null or country_code ~ '^[A-Z]{2}$'),
  report_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table pipeline.portal_user_profiles is 'CF-247 s1523 (DW-33.5): a Portal user''s first and last name, display name, branch (pipeline.org_branches), their own full address (subagents and partner managers) and whether their Report button is on.';
alter table pipeline.portal_user_profiles enable row level security;
revoke all on table pipeline.portal_user_profiles from public, anon, authenticated;

-- 5. RPCs
create or replace function public.portal_branches_v1(p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path to ''
as $f$
-- CF-247 s1523: the active branches a signed-in Portal user may choose (offices and partner branches), with their address and phones
declare v_rank smallint := security.portal_rank_v1(1);
begin
  return jsonb_build_object('branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'code', b.code, 'kind', b.kind, 'name', b.name,
            'street', b.street, 'suburb_city', b.suburb_city, 'state', b.state, 'postcode', b.postcode, 'country_code', b.country_code,
            'country_name', (select co.name from ref.countries co where co.iso_alpha2 = b.country_code), 'phone', b.phone, 'mobile', b.mobile, 'head_office', b.head_office)
          order by b.country_code, b.head_office desc, b.name) from pipeline.org_branches b where b.active), '[]'::jsonb));
end $f$;
comment on function public.portal_branches_v1(jsonb) is 'CF-247 s1523: the active Study Square offices and partner branches with address and phones, for any signed-in Portal user.';
revoke all on function public.portal_branches_v1(jsonb) from public, anon;
grant execute on function public.portal_branches_v1(jsonb) to authenticated;

create or replace function public.admin_user_profile_v1(p_action text, p_args jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path to ''
as $f$
-- CF-247 s1523: read and change Portal profiles (names, display name, branch, address), the Report switch per person or in bulk, and branches
declare
  a jsonb := coalesce(p_args, '{}'::jsonb);
  v_uid uuid := auth.uid();
  v_rank smallint := security.portal_rank_v1(1);
  v_target uuid := coalesce(case when a->>'user_id' ~* '^[0-9a-f-]{36}$' then (a->>'user_id')::uuid end, v_uid);
  v_before jsonb; v_after jsonb; v_ids uuid[]; v_on boolean; v_n int; v_b pipeline.org_branches%rowtype; v_reason text := left(btrim(coalesce(a->>'reason', '')), 300);
begin
  if p_action = 'get' then
    if v_target <> v_uid and v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    return coalesce((select to_jsonb(p) || jsonb_build_object('branch', (select to_jsonb(b) - 'updated_by' from pipeline.org_branches b where b.id = p.branch_id))
                       from pipeline.portal_user_profiles p where p.user_id = v_target), jsonb_build_object('user_id', v_target, 'report_enabled', true));
  elsif p_action = 'set' then
    if v_target <> v_uid and v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    if a ? 'branch_id' and nullif(a->>'branch_id', '') is not null and not exists (select 1 from pipeline.org_branches b where b.id = (a->>'branch_id')::uuid and b.active) then
      raise exception 'INVALID_INPUT: unknown or inactive branch';
    end if;
    select to_jsonb(p) into v_before from pipeline.portal_user_profiles p where p.user_id = v_target;
    insert into pipeline.portal_user_profiles (user_id, updated_by) values (v_target, v_uid) on conflict (user_id) do nothing;
    update pipeline.portal_user_profiles p set
      first_name = case when a ? 'first_name' then nullif(btrim(a->>'first_name'), '') else p.first_name end,
      last_name = case when a ? 'last_name' then nullif(btrim(a->>'last_name'), '') else p.last_name end,
      display_name = case when a ? 'display_name' then nullif(btrim(a->>'display_name'), '') else p.display_name end,
      branch_id = case when a ? 'branch_id' then nullif(a->>'branch_id', '')::uuid else p.branch_id end,
      street = case when a ? 'street' then nullif(btrim(a->>'street'), '') else p.street end,
      suburb_city = case when a ? 'suburb_city' then nullif(btrim(a->>'suburb_city'), '') else p.suburb_city end,
      state = case when a ? 'state' then nullif(btrim(a->>'state'), '') else p.state end,
      postcode = case when a ? 'postcode' then nullif(btrim(a->>'postcode'), '') else p.postcode end,
      country_code = case when a ? 'country_code' then nullif(upper(btrim(a->>'country_code')), '') else p.country_code end,
      updated_at = now(), updated_by = v_uid
     where p.user_id = v_target
    returning to_jsonb(p) into v_after;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_profiles', 'profile_set', v_target::text, jsonb_build_object('before', v_before, 'after', v_after, 'reason', nullif(v_reason, ''), 'change', 's1523'), v_uid);
    return v_after;
  elsif p_action = 'report_toggle' then
    if v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    if jsonb_typeof(a->'enabled') <> 'boolean' then raise exception 'INVALID_INPUT: enabled is true or false'; end if;
    v_on := (a->>'enabled')::boolean;
    v_ids := case when jsonb_typeof(a->'user_ids') = 'array' then array(select distinct x::uuid from jsonb_array_elements_text(a->'user_ids') x) else array[v_target] end;
    if cardinality(v_ids) = 0 then raise exception 'INVALID_INPUT: choose the users'; end if;
    if length(v_reason) < 4 then raise exception 'INVALID_INPUT: give a reason (it is kept with the change)'; end if;
    insert into pipeline.portal_user_profiles (user_id, report_enabled, updated_by) select x, v_on, v_uid from unnest(v_ids) x
    on conflict (user_id) do update set report_enabled = excluded.report_enabled, updated_at = now(), updated_by = v_uid;
    get diagnostics v_n = row_count;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_profiles', 'report_toggle', case when cardinality(v_ids) = 1 then v_ids[1]::text else cardinality(v_ids) || ' users' end,
            jsonb_build_object('user_ids', to_jsonb(v_ids), 'report_enabled', v_on, 'bulk', cardinality(v_ids) > 1, 'reason', v_reason, 'change', 's1523'), v_uid);
    return jsonb_build_object('changed', v_n, 'report_enabled', v_on);
  elsif p_action = 'branch_upsert' then
    if v_rank < 3 then raise exception 'Curator role or above required' using errcode = '42501'; end if;
    if length(v_reason) < 4 then raise exception 'INVALID_INPUT: give a reason (it is kept with the change)'; end if;
    insert into pipeline.org_branches (code, kind, name, street, suburb_city, state, postcode, country_code, phone, mobile, active, updated_by)
    values (lower(btrim(a->>'code')), coalesce(nullif(a->>'kind', ''), 'partner_branch'), btrim(a->>'name'), nullif(btrim(a->>'street'), ''), nullif(btrim(a->>'suburb_city'), ''),
            nullif(btrim(a->>'state'), ''), nullif(btrim(a->>'postcode'), ''), upper(btrim(a->>'country_code')), nullif(btrim(a->>'phone'), ''), nullif(btrim(a->>'mobile'), ''),
            coalesce((a->>'active')::boolean, true), v_uid)
    on conflict (code) do update set name = excluded.name, street = excluded.street, suburb_city = excluded.suburb_city, state = excluded.state, postcode = excluded.postcode,
            country_code = excluded.country_code, phone = excluded.phone, mobile = excluded.mobile, active = excluded.active, updated_at = now(), updated_by = v_uid
    returning * into v_b;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('portal_profiles', 'branch_upsert', v_b.code, jsonb_build_object('branch', to_jsonb(v_b), 'reason', v_reason, 'change', 's1523'), v_uid);
    return to_jsonb(v_b);
  end if;
  raise exception 'INVALID_INPUT: action is get, set, report_toggle or branch_upsert';
end $f$;
comment on function public.admin_user_profile_v1(text, jsonb) is 'CF-247 s1523 (DW-33.5): get and set a Portal profile (a person their own; a Curator or above anyone''s and addresses), the Report switch per person or in bulk (Curator or above, with a reason), and branch upserts (Curator or above); every change is logged in pipeline.admin_control_events (area portal_profiles).';
revoke all on function public.admin_user_profile_v1(text, jsonb) from public, anon;
grant execute on function public.admin_user_profile_v1(text, jsonb) to authenticated;

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1523_before;
  if (select count(*) from pipeline.org_branches where kind = 'office') <> 28 then raise exception 'post-check: % offices seeded, not 28', (select count(*) from pipeline.org_branches where kind = 'office'); end if;
  if (select count(*) from pipeline.portal_proposals) <> b.proposals then raise exception 'post-check: proposals changed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job) <> b.cron_rows then raise exception 'post-check: locks or cron rows changed'; end if;
end $post$;
