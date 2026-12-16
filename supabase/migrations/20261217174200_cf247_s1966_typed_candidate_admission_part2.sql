-- CF-247 s1966: Engine-TypedCandidateAdmission, part 2: switch, live values, job wiring, per-field outcomes, and admission only through the existing writers.
-- Authority: Platform Admin 17 Dec 2026 07:32 (P0 rapid delivery, item 2: "Complete #2271 Part 2: typed field-level admission"); COORD-S1 #3354 §3 (the live
--   value sources); Programme Control #2983. Part 1 (20261217174100) holds the pure decision functions; this part reads the database for them.
-- 1. pipeline.typed_admission_switches: one row per university and field (fees, intakes). Nothing is switched on here; a switch is set live, with a
--    reason, by security.typed_switch_set_v1 (Platform Admin). With a switch off, every path below is exactly as before.
-- 2. security.typed_job_settings_v1: a fields_v1 submit carries settings.typed[provider] (rules and context, from security.typed_settings_v1) for a
--    switched-on university whose mapping sent is its stored version and whose pages share one evidence role; the manifest records requested_fields.
-- 3. security.typed_live_v1: the live values of one target, read each time from (COORD-S1 #3354 §3):
--      evidence   pipeline.evidence_artifacts, the current row (valid_to null, not superseded); role = evidence_type; identity = content_hash, source_url;
--                 no current row: the target is not read (evidence_not_current);
--      fee basis  catalogue.course_fees.basis / load_basis of the course's own live international fee, classified only by the active fees.basis_patterns
--                 (the year family) and fees.period_patterns (name=words) rows, named as the reading names the same family; no match: no basis (held);
--      currency   catalogue.course_fees.currency_code of that row;
--      campus     catalogue.course_campuses (campus with evidence); a reading with no campus is written with none; nothing is inferred;
--      identity   GOLD2: the page bound to the course, and the reading names it by CRICOS code, else by the exact unique title; else not bound;
--      mapping    the manifest's mapping version, its digest from the stored version row; reader build: the item's build when it is a confirmed build;
--      accepted   evidence roles: setting typed.evidence_roles; fee bases: the year family and the period names of the rules above.
-- 4. security.typed_job_record_v1: one outcome row per requested target and field (admit, held, no_candidate, not_read) in pipeline.typed_field_outcomes,
--    from security.typed_job_outcomes_v1; an item with no callback is a recorded gap. Idempotent per job.
-- 5. The existing writers (security.reader_job_admit_fees_v1 to security.native_fee_admit_v1; security.reader_job_admit_intakes_v1) record the job first
--    and, for a switched-on university and field only, take a value only when its typed outcome is admit with that ordinal and value. Locks, the fence,
--    approved sources, pauses, unchanged replay and read-back stay with the writers. A held value beside a good one never stops the good one.
-- G1: no job. G2: typed.evidence_roles is a setting. G3: no consumer object. No catalogue value; no course row is changed by this migration.
-- Replaces: security.reader_job_admit_fees_v1 (live md5 a77351dc4ba2c2c1865fe88c0617b5a1), security.reader_job_admit_intakes_v1 (live md5
--   681110f99dbbf59c3b139b5dc03e4aa5), public.svc_ondemand_submit_v1 (live md5 de82b196fc3e0d1f8cb33982fdc4336b): guarded text edits only.
-- Retires: nothing

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'typed.evidence_roles', 'Typed admission: evidence roles accepted',
  'The stored evidence types (pipeline.evidence_artifacts.evidence_type) whose pages may give a typed value. A page of another type is held (evidence_role_not_accepted).',
  'list', '["provider_course_page_text", "source_snapshot"]'::jsonb, null, null, 'evidence types', 4081, 'D74 checks', 'security.typed_live_v1 (s1966 part 2)',
  'CF-247 s1966 part 2 (Platform Admin 17 Dec 2026 07:32): the two course-page evidence types fields_v1 reads')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.typed_admission_switches (
  provider_id uuid not null,
  field text not null check (field in ('fees', 'intakes')),
  switched_on boolean not null default false,
  reason text not null,
  set_by text not null,
  set_at timestamptz not null default now(),
  primary key (provider_id, field)
);
comment on table pipeline.typed_admission_switches is 'CF-247 s1966 part 2: which university and field admit only through the typed gate (security.typed_gate_v1). Set live by security.typed_switch_set_v1 with a reason; rule lists never switch one on.';

create table if not exists pipeline.typed_field_outcomes (
  id bigint generated always as identity primary key,
  job_id uuid not null,
  evidence_id text,
  variant text,
  provider_id text,
  course_id text,
  target_year text,
  field text,
  outcome text not null,
  go jsonb not null default '[]'::jsonb,
  held jsonb not null default '[]'::jsonb,
  reasons text[] not null default '{}',
  recorded_at timestamptz not null default now()
);
comment on table pipeline.typed_field_outcomes is 'CF-247 s1966 part 2: one recorded outcome (admit, held, no_candidate, not_read) per requested target and field of a typed reader job, with the values that may go and every held value with its reasons.';
create unique index if not exists typed_field_outcomes_one on pipeline.typed_field_outcomes (job_id, coalesce(evidence_id, ''), coalesce(variant, ''), coalesce(course_id, ''), coalesce(field, ''));
create index if not exists typed_field_outcomes_recorded on pipeline.typed_field_outcomes (recorded_at);

create or replace function security.typed_switch_set_v1(p_provider uuid, p_field text, p_on boolean, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $f$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if p_provider is null or p_field not in ('fees', 'intakes') or p_on is null then raise exception 'INVALID_INPUT: a university, fees or intakes, and on or off are required' using errcode = '22023'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  insert into pipeline.typed_admission_switches (provider_id, field, switched_on, reason, set_by)
  values (p_provider, p_field, p_on, p_reason, coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user))
  on conflict (provider_id, field) do update set switched_on = excluded.switched_on, reason = excluded.reason, set_by = excluded.set_by, set_at = now();
  return jsonb_build_object('provider_id', p_provider, 'field', p_field, 'switched_on', p_on);
end $f$;
revoke all on function security.typed_switch_set_v1(uuid, text, boolean, text) from public, anon, authenticated;
comment on function security.typed_switch_set_v1(uuid, text, boolean, text) is 'CF-247 s1966 part 2: switch typed admission on or off for one university and field, with a reason (Platform Admin or the service).';

create or replace function security.typed_fields_on_v1(p_provider uuid)
returns text[] language sql stable security definer set search_path = '' as $f$
  select coalesce(array_agg(s.field order by s.field), '{}') from pipeline.typed_admission_switches s where s.provider_id = p_provider and s.switched_on
$f$;
revoke all on function security.typed_fields_on_v1(uuid) from public, anon, authenticated;
comment on function security.typed_fields_on_v1(uuid) is 'CF-247 s1966 part 2: the fields switched on for typed admission at one university.';

-- the typed settings of a fields_v1 submit: settings.typed[provider] for each switched-on university that is ready (security.typed_settings_v1)
create or replace function security.typed_job_settings_v1(p_ids uuid[], p_settings jsonb)
returns jsonb language sql stable security definer set search_path = '' as $f$
  with ev as (
    select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid, e.evidence_type from pipeline.evidence_artifacts e where e.id = any (p_ids)
  ), prov as (
    select ev.pid, array_agg(distinct ev.evidence_type) roles from ev where ev.pid is not null and cardinality(security.typed_fields_on_v1(ev.pid)) > 0 group by ev.pid
  ), s as (
    select p.pid, security.typed_settings_v1(p.pid, p.pid::text, v.version, v.mapping, coalesce(p_settings->'mappings'->(p.pid::text), p_settings->'mapping'),
             case when cardinality(p.roles) = 1 then p.roles[1] end, true) t
      from prov p
      left join lateral (select x.version, x.mapping from pipeline.uni_adapter_mapping_versions x
                          where x.provider_id = p.pid and x.mapping = coalesce(p_settings->'mappings'->(p.pid::text), p_settings->'mapping')
                          order by x.version desc limit 1) v on true
  )
  select case when exists (select 1 from s where (s.t->>'ready')::boolean) then
    jsonb_build_object('typed', (select jsonb_object_agg(s.pid::text, s.t->'settings') from s where (s.t->>'ready')::boolean)) else '{}'::jsonb end
$f$;
revoke all on function security.typed_job_settings_v1(uuid[], jsonb) from public, anon, authenticated;
comment on function security.typed_job_settings_v1(uuid[], jsonb) is 'CF-247 s1966 part 2: settings.typed of a fields_v1 job, for each switched-on university whose typed settings are ready; empty otherwise.';

-- the requested fields of one job: one entry per page and course bound to it, for a university the job carries typed settings for
create or replace function security.typed_requested_fields_v1(p_job uuid, p_ids uuid[], p_settings jsonb, p_year int)
returns jsonb language sql stable security definer set search_path = '' as $f$
  select jsonb_agg(jsonb_build_object('job_id', p_job, 'evidence_id', e.id, 'variant', e.metadata->>'variant', 'provider_id', x.pid, 'course_id', g.course_id,
           'target_year', p_year, 'fields', to_jsonb(security.typed_fields_on_v1(x.pid))) order by e.id, g.course_id)
    from pipeline.evidence_artifacts e
    cross join lateral (select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid) x
    join pipeline.coverage_course_pages g on g.evidence_id = e.id and g.status = 'bound'
   where e.id = any (p_ids) and jsonb_typeof(p_settings->'typed') = 'object' and p_settings->'typed' ? (x.pid::text)
     and cardinality(security.typed_fields_on_v1(x.pid)) > 0
$f$;
revoke all on function security.typed_requested_fields_v1(uuid, uuid[], jsonb, int) from public, anon, authenticated;
comment on function security.typed_requested_fields_v1(uuid, uuid[], jsonb, int) is 'CF-247 s1966 part 2: reader_job_manifests.requested_fields of a typed job (null when it carries no typed settings).';

-- the live values of one target (COORD-S1 #3354 §3), read from the database each time
create or replace function security.typed_live_v1(p_job uuid, p_target jsonb, p_output jsonb, p_build text)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare v_ev uuid := case when p_target->>'evidence_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'evidence_id')::uuid end;
        v_course uuid := case when p_target->>'course_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'course_id')::uuid end;
        v_prov uuid := case when p_target->>'provider_id' ~ '^[0-9a-f-]{36}$' then (p_target->>'provider_id')::uuid end;
        e pipeline.evidence_artifacts%rowtype; c catalogue.courses%rowtype; f record; m record;
        v_stops text[] := '{}'; v_bound uuid; v_basis text; v_read text; v_bases jsonb; v_periods jsonb; v_text text; v_campuses jsonb;
begin
  select * into e from pipeline.evidence_artifacts x where x.id = v_ev and x.valid_to is null
     and not exists (select 1 from pipeline.evidence_artifacts y where y.supersedes_evidence_id = x.id);
  if e.id is null then v_stops := v_stops || 'evidence_not_current'::text; end if;
  if cardinality(security.typed_fields_on_v1(v_prov)) = 0 then v_stops := v_stops || 'switched_off'::text; end if;
  select * into c from catalogue.courses x where x.id = v_course and x.provider_id = v_prov;
  -- GOLD2: the page is bound to this course, and the reading names it by CRICOS code, else by its exact title when that title is unique at the university
  if c.id is not null and exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = v_ev and g.course_id = v_course and g.status = 'bound')
     and (nullif(btrim(p_output->>'cricos'), '') is not null and upper(btrim(p_output->>'cricos')) = upper(btrim(c.course_code))
          or nullif(btrim(p_output->>'cricos'), '') is null and nullif(btrim(p_output->>'title'), '') is not null
             and lower(btrim(p_output->>'title')) = lower(btrim(c.canonical_title))
             and (select count(*) from catalogue.courses z where z.provider_id = v_prov and lower(btrim(z.canonical_title)) = lower(btrim(c.canonical_title))) = 1) then
    v_bound := v_course;
  end if;
  -- the fee basis and currency of the course's own live international fee, classified only by the university's active basis and period rules
  select x.basis, x.load_basis, x.currency_code into f from catalogue.course_fees x
   where x.course_id = v_course and x.status = 'active' and x.audience = 'international'
   order by coalesce(x.fee_year::text = p_target->>'target_year', false) desc, x.fee_year desc nulls last, x.last_verified_at desc nulls last limit 1;
  v_bases := coalesce(security.reader_rule_v1(v_prov, 'fees', 'basis_patterns', null), '[]'::jsonb);
  v_periods := coalesce(security.reader_rule_v1(v_prov, 'fees', 'period_patterns', null), '[]'::jsonb);
  v_text := btrim(coalesce(f.basis, '') || ' ' || coalesce(f.load_basis, ''));
  if v_text <> '' then
    if exists (select 1 from jsonb_array_elements_text(v_bases) b where btrim(b) <> '' and v_text ~* b) then v_basis := 'annual';  -- the year family
    else
      select string_agg(distinct lower(btrim(split_part(p, '=', 1))), ',') into v_basis from jsonb_array_elements_text(v_periods) p
       where strpos(p, '=') > 1 and btrim(substr(p, strpos(p, '=') + 1)) <> '' and v_text ~* btrim(substr(p, strpos(p, '=') + 1));
      if v_basis like '%,%' then v_basis := null; end if;  -- two names: no basis
    end if;
  end if;
  -- the reading names its basis in its own words; one family (security.fee_basis_family_v1: year and annual) is one basis
  v_read := lower(btrim(coalesce(p_output#>>'{fee,period}', p_output->>'fee_period', '')));
  if v_basis is not null and v_read <> '' and security.fee_basis_family_v1(v_read) = security.fee_basis_family_v1(v_basis) then v_basis := v_read; end if;
  select coalesce(jsonb_agg(distinct cp.name), '[]'::jsonb) into v_campuses
    from catalogue.course_campuses k join catalogue.campuses cp on cp.id = k.campus_id
   where k.course_id = v_course and k.evidence_id is not null and nullif(btrim(cp.name), '') is not null;
  select x.mapping_version, x.mapping_digest into m from (
    select (mp->>'mapping_version')::int mapping_version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex') mapping_digest
      from pipeline.reader_job_manifests mf cross join lateral jsonb_array_elements(mf.mappings) mp
      join pipeline.uni_adapter_mapping_versions v on v.provider_id = v_prov and v.version = (mp->>'mapping_version')::int
     where mf.job_id = p_job and mp->>'provider_id' = v_prov::text) x;
  return jsonb_build_object(
    'evidence_id', p_target->>'evidence_id', 'variant', p_target->>'variant', 'provider_id', p_target->>'provider_id', 'course_id', p_target->>'course_id',
    'target_year', p_target->>'target_year', 'bound_course_id', v_bound,
    'evidence_role', e.evidence_type, 'sha256', e.content_hash, 'url', e.source_url,
    'evidence_roles', coalesce(security.toolset_setting('pipeline', 'typed.evidence_roles'), '[]'::jsonb),
    'mapping_id', v_prov::text, 'mapping_version', m.mapping_version, 'mapping_digest', m.mapping_digest,
    'reader_build', case when exists (select 1 from pipeline.reader_build_confirmations b where b.build = p_build and b.superseded_at is null) then p_build end,
    'audience', 'international', 'currency', nullif(btrim(f.currency_code), ''), 'fee_basis', v_basis,
    'fee_bases', to_jsonb(array_remove(array['year', 'annual', v_basis] || array(select distinct lower(btrim(split_part(p, '=', 1))) from jsonb_array_elements_text(v_periods) p where strpos(p, '=') > 1), null)),
    'campuses', v_campuses, 'unstated_campus', 'allow', 'stops', to_jsonb(v_stops));
end $f$;
revoke all on function security.typed_live_v1(uuid, jsonb, jsonb, text) from public, anon, authenticated;
comment on function security.typed_live_v1(uuid, jsonb, jsonb, text) is 'CF-247 s1966 part 2: the live values one typed target is judged against (COORD-S1 #3354 §3), read from the database each time.';

-- one outcome per requested target and field; idempotent per job
create or replace function security.typed_job_record_v1(p_job uuid)
returns jsonb language plpgsql security definer set search_path = '' as $f$
declare v_want jsonb; v_res jsonb; v_live jsonb; n int;
begin
  select mf.requested_fields into v_want from pipeline.reader_job_manifests mf where mf.job_id = p_job;
  if v_want is null or jsonb_typeof(v_want) <> 'array' or jsonb_array_length(v_want) = 0 then return jsonb_build_object('typed', false); end if;
  if exists (select 1 from pipeline.typed_field_outcomes o where o.job_id = p_job) then return jsonb_build_object('typed', true, 'recorded', 'before'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('job_id', r.job_id, 'evidence_id', r.evidence_id, 'status', r.status, 'error', r.error, 'output', r.output)), '[]'::jsonb)
    into v_res from pipeline.reader_job_item_results r where r.job_id = p_job;
  select coalesce(jsonb_agg(security.typed_live_v1(p_job, w.x,
           (select r.output from pipeline.reader_job_item_results r where r.job_id = p_job and r.evidence_id::text = w.x->>'evidence_id' limit 1),
           (select r.reader_build from pipeline.reader_job_item_results r where r.job_id = p_job and r.evidence_id::text = w.x->>'evidence_id' limit 1))), '[]'::jsonb)
    into v_live from jsonb_array_elements(v_want) w(x);
  insert into pipeline.typed_field_outcomes (job_id, evidence_id, variant, provider_id, course_id, target_year, field, outcome, go, held, reasons)
  select p_job, o.evidence_id, o.variant, o.provider_id, o.course_id, o.target_year, o.field,
         case when o.outcome = 'held' and exists (select 1 from jsonb_array_elements(v_live) l where l->>'evidence_id' = o.evidence_id and l->>'course_id' = o.course_id
                                                    and l->'stops' ? 'evidence_not_current') then 'not_read' else o.outcome end,  -- COORD #3354 §3: no current artifact is not read
         o.go, o.held, o.reasons
    from security.typed_job_outcomes_v1(v_want, v_res, v_live) o
  on conflict do nothing;
  get diagnostics n = row_count;
  return jsonb_build_object('typed', true, 'recorded', n);
end $f$;
revoke all on function security.typed_job_record_v1(uuid) from public, anon, authenticated;
comment on function security.typed_job_record_v1(uuid) is 'CF-247 s1966 part 2: records one outcome per requested target and field of a typed job (security.typed_job_outcomes_v1), once.';

-- may an existing writer take this value? Always, for a university and field not switched on; else only a value the typed gate let go
create or replace function security.typed_allows_v1(p_job uuid, p_evidence uuid, p_course uuid, p_provider uuid, p_field text, p_ordinal int, p_value text)
returns boolean language sql stable security definer set search_path = '' as $f$
  select not (p_field = any (security.typed_fields_on_v1(p_provider)))
      or exists (select 1 from pipeline.typed_field_outcomes o cross join lateral jsonb_array_elements(o.go) g
                  where o.job_id = p_job and o.evidence_id = p_evidence::text and o.course_id = p_course::text and o.field = p_field and o.outcome = 'admit'
                    and (g->>'ordinal')::int = p_ordinal and g->>'value' is not distinct from p_value)
$f$;
revoke all on function security.typed_allows_v1(uuid, uuid, uuid, uuid, text, int, text) from public, anon, authenticated;
comment on function security.typed_allows_v1(uuid, uuid, uuid, uuid, text, int, text) is 'CF-247 s1966 part 2: true for a university and field not switched on; else only for a value whose typed outcome is admit with that ordinal and value.';

-- the three guarded edits
do $e$
declare d text; i int;
        rec constant text := $o$  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
$o$;
        fees_pairs text[][] := array[
  [rec, rec || $n$  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
$n$],
  [$o$and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null;$o$,
   $n$and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
     and security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount');  -- CF-247 s1966 part 2$n$]];
        intake_pairs text[][] := array[
  [rec, rec || $n$  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
$n$],
  [$o$then res.output->'intakes' else '[]'::jsonb end) x(v)$o$, $n$then res.output->'intakes' else '[]'::jsonb end) with ordinality x(v, ord)$n$],
  [$o$     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and upper(res.output->>'cricos') = upper(c.course_code)
$o$, $o$     where res.job_id = p_job and res.status = 'ok' and res.output->>'intake_status' = 'read' and upper(res.output->>'cricos') = upper(c.course_code)
       and security.typed_allows_v1(p_job, res.evidence_id, g.course_id, c.provider_id, 'intakes', x.ord::int, x.v->>'date')  -- CF-247 s1966 part 2
$o$]];
        submit_pairs text[][] := array[
  [$o$      'proof_page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
  end if;
$o$, $n$      'proof_page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
    v_settings := v_settings || security.typed_job_settings_v1(v_ids, v_settings);  -- CF-247 s1966 part 2: switched-on universities only
  end if;
$n$],
  [$o$items, items_count, settings_json_sha256)$o$, $n$items, items_count, settings_json_sha256, requested_fields)$n$],
  [$o$           z.items, cardinality(v_chunk), encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex')
$o$, $n$           z.items, cardinality(v_chunk), encode(sha256(convert_to(v_settings::text, 'UTF8')), 'hex'),
           security.typed_requested_fields_v1(v_job, v_chunk, v_settings, v_year)  -- CF-247 s1966 part 2
$n$]];
begin
  if md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) <> 'a77351dc4ba2c2c1865fe88c0617b5a1' then raise exception 's1966 part 2: reader_job_admit_fees_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> '681110f99dbbf59c3b139b5dc03e4aa5' then raise exception 's1966 part 2: reader_job_admit_intakes_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) <> 'de82b196fc3e0d1f8cb33982fdc4336b' then raise exception 's1966 part 2: svc_ondemand_submit_v1 is not the reviewed body'; end if;
  d := replace(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure), chr(13), '');
  for i in 1 .. array_length(fees_pairs, 1) loop
    if (length(d) - length(replace(d, fees_pairs[i][1], ''))) / length(fees_pairs[i][1]) <> 1 then raise exception 's1966 part 2: fees anchor % not found once', i; end if;
    d := replace(d, fees_pairs[i][1], fees_pairs[i][2]);
  end loop;
  execute d;
  d := replace(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure), chr(13), '');
  for i in 1 .. array_length(intake_pairs, 1) loop
    if (length(d) - length(replace(d, intake_pairs[i][1], ''))) / length(intake_pairs[i][1]) <> 1 then raise exception 's1966 part 2: intakes anchor % not found once', i; end if;
    d := replace(d, intake_pairs[i][1], intake_pairs[i][2]);
  end loop;
  execute d;
  d := replace(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure), chr(13), '');
  for i in 1 .. array_length(submit_pairs, 1) loop
    if (length(d) - length(replace(d, submit_pairs[i][1], ''))) / length(submit_pairs[i][1]) <> 1 then raise exception 's1966 part 2: submit anchor % not found once', i; end if;
    d := replace(d, submit_pairs[i][1], submit_pairs[i][2]);
  end loop;
  execute d;
end $e$;

do $rb$
begin
  if pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure) !~ 'typed_allows_v1\(p_job, r\.evidence_id' then raise exception 's1966 part 2 read-back: fees'; end if;
  if pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure) !~ 'with ordinality x\(v, ord\)' then raise exception 's1966 part 2 read-back: intakes'; end if;
  if pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure) !~ 'typed_requested_fields_v1' then raise exception 's1966 part 2 read-back: submit'; end if;
  if exists (select 1 from pipeline.typed_admission_switches where switched_on) then raise exception 's1966 part 2 read-back: a switch is on'; end if;
  if not security.typed_allows_v1(gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 'fees', 1, '1') then raise exception 's1966 part 2 read-back: an unswitched university is refused'; end if;
end $rb$;
