-- CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-11 to UI-15, 20 Dec 2026 13:23 to 13:51 AEDT; Platform Admin 13:19, 13:22, 13:28, 13:31 and 13:33).
-- TEMPORARY: retires at the UNTETHER-01 cutover; every object below is registered 'retiring' in pipeline.component_register from day one.
-- Admit now: one call admits the basic fields asked (links, fees, intakes; default all three) for exactly one scope:
--   "universities": provider ids or provider codes (for example CRICOS provider codes), or "all": every active course of each university; or
--   "courses": course ids or course codes (for example course CRICOS codes), one or many, across universities.
-- through the EXISTING writers and receipts. No reason anywhere. Three callers, one request shape {scope, "fields": [...]} (UI-15):
--   * the "Admit now" button (signed Pipeline Operator and above): public.admin_basic_admit_now_v1(p_request);
--   * chats with internet access: action "admit_now" on S1-Build's ondemand-run endpoint with the lane's key (s2080), through
--     security.ondemand_api_v1 (edited here, md5-checked) and public.svc_basic_admit_now_v1(p_lane, p_request), which records the lane and acts as
--     the lane's account (pipeline.ondemand_api_actors);
--   * chats with GitHub only: the s2080 request file with "action": "admit_now" (admin repository, On-demand request workflow).
--   Status: the on-demand "status" action (an Admit now request id answers with the Admit now shape) and public.admit_now_status_v1 for the button.
-- The call returns at once with a request id. The work is queued per university (pipeline.admit_now_units) and done in chunks of
-- admit_now.batch_courses courses by the admit-now target of the rollup scheduler (group B, every minute, returns at once when nothing is queued): each
-- chunk runs in its own subtransaction, so a failed chunk is recorded and does not undo the chunks before it; each minute's run commits its chunks.
-- A university already queued or running for the fields asked joins that work (nothing is written twice). Links run first (fees read from the linked
-- page), then fees, then intakes. A request whose writes all fail ends 'failed', never 'done'.
--   * links (UI-12): the course's official link is set to the URL of its bound page (pipeline.coverage_course_pages status bound), only when the page's
--     identity was proved by CRICOS code or exact title, there is stored evidence, the country allows that proof for the official link, the page is
--     not a domestic page, the link has no manual lock, no Layer 4 course-link review is pending and the address is not a replaced, rejected or held
--     page (security.course_link_hold_basis_v1). An empty link is filled; a different link is replaced and the old one kept in the receipt. Written the
--     way the existing link writers write it: catalogue.courses.course_url, the active official_course row of catalogue.course_links (the previous one
--     set inactive), pipeline.course_url_fills, one pilot_write_v1 receipt per course in pipeline.admin_control_events, then publish and a search
--     refresh request.
--   * fees (UI-11): the university's latest container candidates (pipeline.d74_proved_candidates: this reporting year, one course, no why, proof
--     source 'candidates') through security.bulk_admit_v1 (unchanged). The overwrite rule, for Admit now only: a candidate bulk_admit_v1 held ONLY for
--     BULK_DIFFERENT_VALUE (every other check passed: year, the course's own bound page, manual locks, the proof rules, the field contract) replaces
--     the live value through security.native_fee_admit_v1 in a governed fence, when the live row's fee basis is the new one's; the receipt keeps the
--     old value. Every other caller of bulk_admit_v1 still holds a different value.
--   * intakes (UI-11): security.intake_dates_apply_v1 (unchanged) with the chunk's course ids. It fills empty dates only and never invents a day.
-- Settings (G2): admit_now.batch_courses, admit_now.tick_seconds. Job (G1): rollup target admit-now, catalogued; no cron row.
-- API (s935): no new endpoint or version; Admit now is an action of the on-demand API v1 (ondemand-run) with the same lane key.
-- The UniAdmit key (ondemand-v1-uniadmit, Supabase Vault secret ondemand_api_key_uniadmit) is issued here by security.ondemand_api_key_issue_v1 when the
-- key platform check allows 'ondemand' (admin docs/paste/PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql); until then this migration records that it is held.
-- Generic: no catalogue value. G3 untouched. Nothing dropped or deleted. Spend: none (stored pages and container candidates only).
-- Replaces: nothing (a temporary admit-now route beside the on-demand run; it retires at the UNTETHER-01 cutover)
-- Retires: nothing
-- Guards: tests/uat/cf-247-throwaway-basic-admit-now-contract.spec.mjs. Rolled-back proof: supabase/tests/throwaway_basic_admit_now.sql (one whole
-- university, chunked).

set local lock_timeout = '5s';  -- fixed: lock wait for the new tables and register rows

-- 1. settings (G2): label, range, unit and used_by; shown on Settings › Pipeline settings (section Admit now) and changed there with a reason
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values
  ('pipeline', 'admit_now.batch_courses', 'Admit now: courses a chunk',
   'Courses of one university taken by one Admit now chunk for one field (links, fees or intakes). Each chunk runs in its own subtransaction.',
   'number', '200'::jsonb, 10, 2000, 'courses', 3951, 'CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-14, Platform Admin 20 Dec 2026 13:33)', 'Admit now',
   'security.admit_now_tick_v1 (rollup target admit-now)', now()),
  ('pipeline', 'admit_now.tick_seconds', 'Admit now: seconds a run',
   'How long one run of the admit-now target keeps taking chunks before it stops for the next minute.',
   'number', '40'::jsonb, 5, 90, 'seconds', 3952, 'CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-14, Platform Admin 20 Dec 2026 13:33)', 'Admit now',
   'security.admit_now_tick_v1 (rollup target admit-now)', now())
on conflict (toolset_key, key) do nothing;

-- 2. the queue
create table if not exists pipeline.admit_now_requests (
  id uuid primary key default gen_random_uuid(),
  requested_by uuid,
  lane text,
  scope jsonb not null,
  fields text[] not null,
  refused jsonb not null default '[]'::jsonb,
  state text not null default 'running' check (state in ('running', 'done', 'failed')),
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
comment on table pipeline.admit_now_requests is 'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): one Admit now call (button, lane key or GitHub request file): who asked (account and lane), the scope (universities or courses) and fields asked, the ones refused, and the state.';
create table if not exists pipeline.admit_now_units (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  fields text[] not null,
  course_ids uuid[],
  actor uuid,
  lane text,
  state text not null default 'queued' check (state in ('queued', 'running', 'done', 'failed')),
  phase text check (phase in ('links', 'fees', 'intakes')),
  after_course uuid,
  courses integer not null default 0,
  counts jsonb not null default '{}'::jsonb,
  receipts integer not null default 0,
  chunks integer not null default 0,
  failed_chunks integer not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz
);
comment on table pipeline.admit_now_units is 'CF-247 Throwaway-BasicAdmitNow (TEMPORARY): the Admit now work for one university: the fields, the chosen courses (null: every active course), the chunk cursor (phase and last course), the per-field counts (filled, replaced, unchanged, failed, held by reason) and the receipts written. One university runs once at a time.';
create unique index if not exists admit_now_units_one_running on pipeline.admit_now_units (provider_id) where state = 'running';
create index if not exists admit_now_units_state_idx on pipeline.admit_now_units (state, created_at);
create table if not exists pipeline.admit_now_request_units (
  request_id uuid not null references pipeline.admit_now_requests(id),
  unit_id uuid not null references pipeline.admit_now_units(id),
  joined boolean not null default false,
  primary key (request_id, unit_id)
);
comment on table pipeline.admit_now_request_units is 'CF-247 Throwaway-BasicAdmitNow (TEMPORARY): the universities of each Admit now request; joined is true when the request joined work already queued or running for that university.';
create index if not exists admit_now_request_units_unit_idx on pipeline.admit_now_request_units (unit_id);
alter table pipeline.admit_now_requests enable row level security;
alter table pipeline.admit_now_units enable row level security;
alter table pipeline.admit_now_request_units enable row level security;
revoke all on table pipeline.admit_now_requests, pipeline.admit_now_units, pipeline.admit_now_request_units from public, anon, authenticated;

-- 3. counts helpers
create or replace function security.admit_now_zero_v1()
returns jsonb language sql immutable set search_path to ''
as $function$ select '{"filled": 0, "replaced": 0, "unchanged": 0, "failed": 0, "held": {}}'::jsonb $function$;

create or replace function security.admit_now_add_v1(a jsonb, b jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- CF-247 Throwaway-BasicAdmitNow: adds two per-field counts (filled, replaced, unchanged, failed, held by reason)
  select jsonb_build_object(
    'filled', coalesce((a->>'filled')::int, 0) + coalesce((b->>'filled')::int, 0),
    'replaced', coalesce((a->>'replaced')::int, 0) + coalesce((b->>'replaced')::int, 0),
    'unchanged', coalesce((a->>'unchanged')::int, 0) + coalesce((b->>'unchanged')::int, 0),
    'failed', coalesce((a->>'failed')::int, 0) + coalesce((b->>'failed')::int, 0),
    'held', coalesce((select jsonb_object_agg(x.k, x.n) from (
               select h.key k, sum(h.value::int) n from (select * from jsonb_each_text(coalesce(a->'held', '{}'::jsonb))
                                                         union all select * from jsonb_each_text(coalesce(b->'held', '{}'::jsonb))) h group by h.key) x), '{}'::jsonb))
$function$;

create or replace function security.admit_now_hold_v1(p jsonb, p_why text, p_n integer default 1)
returns jsonb language sql immutable set search_path to ''
as $function$
  select jsonb_set(coalesce(p, security.admit_now_zero_v1()), array['held', p_why],
                   to_jsonb(coalesce((p->'held'->>p_why)::int, 0) + coalesce(p_n, 1)), true)
$function$;
revoke all on function security.admit_now_zero_v1(), security.admit_now_add_v1(jsonb, jsonb), security.admit_now_hold_v1(jsonb, text, integer) from public, anon, authenticated;

-- 4. links for a chunk of one university's courses (UI-12)
create or replace function security.admit_now_links_v1(p_provider uuid, p_courses uuid[], p_unit uuid, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): the official link of each course from its bound page; see the migration header
declare v jsonb := security.admit_now_zero_v1(); r record; v_why text; v_url text; v_src uuid; v_before jsonb; v_link uuid; v_st text;
        v_changed uuid[] := '{}'; v_ev bigint; v_receipts int := 0; v_write text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  v_src := coalesce(security.coverage_sweep_source(p_provider),
                    (select s.id from pipeline.sources s where s.provider_id = p_provider and s.source_type = 'provider_course_page_sweep' and s.status = 'active' order by s.created_at limit 1));
  for r in
    select c.id course_id, nullif(btrim(coalesce(c.course_url, '')), '') cur, p.status pst, p.identity_basis ib, p.evidence_id ev,
           btrim(coalesce(nullif(p.candidates->>'final_url', ''), p.url)) url
      from unnest(p_courses) x(id)
      join catalogue.courses c on c.id = x.id and c.provider_id = p_provider
      left join pipeline.coverage_course_pages p on p.course_id = c.id
     order by c.id
  loop
    v_url := r.url;
    v_why := case
      when r.pst is distinct from 'bound' then 'NO_BOUND_PAGE'
      when r.ib is null or r.ib not in ('cricos_code', 'exact_title') then 'IDENTITY_NOT_CRICOS_OR_EXACT_TITLE'
      when r.ev is null then 'NO_STORED_EVIDENCE'
      when v_url is null or v_url !~* '^https?://' then 'BOUND_URL_NOT_WEB'
      when not coalesce(security.coverage_identity_allowed(p_provider, r.ib, 'official_url'), false) then 'IDENTITY_NOT_ALLOWED_FOR_COUNTRY'
      when coalesce(security.d74_domestic_course_url_v2(p_provider, v_url), false) then 'DOMESTIC_PAGE'
      when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = r.course_id and m.field in ('course_url', 'official_url', 'all')) then 'MANUAL_LOCK'
      when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = r.course_id
                     and i.field_code in ('official_course_url', 'official_course_link') and i.status = 'pending') then 'LAYER4_PENDING'
    end;
    if v_why is null and r.cur is not null and security.course_link_norm_v1(r.cur) = security.course_link_norm_v1(v_url) then
      v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1)); continue;
    end if;
    if v_why is null and security.course_link_hold_basis_v1(r.course_id, 'official_course', v_url, v_src) is not null then v_why := 'LINK_REPLACED_REJECTED_OR_HELD'; end if;
    if v_why is not null then v := security.admit_now_hold_v1(v, v_why); continue; end if;
    v_write := case when r.cur is null then 'fill' else 'replace' end;
    begin
      v_before := jsonb_build_object('course_url', r.cur, 'links', coalesce((
        select jsonb_agg(jsonb_build_object('id', l.id, 'url', l.url, 'status', l.status, 'evidence_id', l.evidence_id) order by l.id)
          from catalogue.course_links l where l.course_id = r.course_id and l.link_type = 'official_course' and l.status = 'active'), '[]'::jsonb));
      -- the previous active official links go inactive; the bound address becomes the active one
      update catalogue.course_links l set status = 'inactive', updated_at = now()
       where l.course_id = r.course_id and l.link_type = 'official_course' and l.status = 'active'
         and security.course_link_norm_v1(l.url) <> security.course_link_norm_v1(v_url);
      v_link := null; v_st := null;
      select l.id, l.status into v_link, v_st from catalogue.course_links l where l.course_id = r.course_id and l.link_type = 'official_course' and l.url = v_url;
      if v_link is null then
        insert into catalogue.course_links (course_id, link_type, url, audience, label, is_primary, status, source_id, evidence_id, confidence, last_verified_at, created_at, updated_at)
        values (r.course_id, 'official_course', v_url, 'international', 'Official provider course page', false, 'active', v_src, r.ev, 1, now(), now(), now())
        returning id into v_link;
      else
        update catalogue.course_links l set status = 'active', evidence_id = r.ev, last_verified_at = now(), updated_at = now() where l.id = v_link;
      end if;
      update catalogue.courses c set course_url = v_url, updated_at = now() where c.id = r.course_id;
      insert into pipeline.course_url_fills (course_id, url, evidence_id, identity_basis, filled_at, retracted_at, retract_reason)
      values (r.course_id, v_url, r.ev, r.ib, now(), null, null)
      on conflict (course_id) do update set url = excluded.url, evidence_id = excluded.evidence_id, identity_basis = excluded.identity_basis,
                                            filled_at = excluded.filled_at, retracted_at = null, retract_reason = null;
      -- read back: a guard that kept a row as it was holds the course (nothing of it is kept)
      if v_link is null
         or not exists (select 1 from catalogue.course_links l where l.id = v_link and l.status = 'active' and l.url = v_url)
         or not exists (select 1 from catalogue.courses c where c.id = r.course_id and c.course_url = v_url) then
        raise exception using errcode = 'P0001', message = 'ADMIT_NOW_LINK_KEPT_BY_GUARD';
      end if;
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('course_links', 'admit_now_official_link_' || v_write, r.course_id::text,
              jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.courses+catalogue.course_links',
                                 'field', 'official_course_url', 'write', v_write, 'row_id', v_link, 'course_id', r.course_id, 'provider_id', p_provider,
                                 'source_id', v_src, 'basis', r.ib, 'before', v_before,
                                 'after', jsonb_build_object('course_url', v_url, 'link_id', v_link, 'status', 'active', 'evidence_id', r.ev),
                                 'evidence', jsonb_build_object('id', r.ev, 'url', v_url),
                                 'decision', 'COORD-S1 UI-12 (Platform Admin 20 Dec 2026 13:28): the bound page is the official link', 'reversible', true,
                                 'reverse', jsonb_build_object('restore', v_before)), p_actor)
      returning id into v_ev;
      v_receipts := v_receipts + 1;
      v_changed := v_changed || r.course_id;
      v := jsonb_set(v, array[case when v_write = 'fill' then 'filled' else 'replaced' end],
                     to_jsonb((v->>case when v_write = 'fill' then 'filled' else 'replaced' end)::int + 1));
    exception when others then
      if sqlerrm = 'ADMIT_NOW_LINK_KEPT_BY_GUARD' then v := security.admit_now_hold_v1(v, 'LINK_KEPT_BY_GUARD');
      else v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::int + 1)) || jsonb_build_object('error', left(sqlerrm, 200)); end if;
    end;
  end loop;
  if cardinality(v_changed) > 0 then
    perform security.gdam_publish_v1(v_changed, 'courses', 'links');
    insert into search.refresh_requests (requested_by) values ('admit now links: ' || cardinality(v_changed) || ' courses');
  end if;
  return v || jsonb_build_object('receipts', v_receipts);
end $function$;
comment on function security.admit_now_links_v1(uuid, uuid[], uuid, uuid) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): sets each course''s official link to its bound page (CRICOS code or exact title, stored evidence, no lock, no pending Layer 4 review); fills or replaces, receipt per course; service only.';
revoke all on function security.admit_now_links_v1(uuid, uuid[], uuid, uuid) from public, anon, authenticated;

-- 5. fees for a chunk (UI-11): the existing bulk writer, then the overwrite rule
create or replace function security.admit_now_fees_v1(p_provider uuid, p_courses uuid[], p_unit uuid, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): the chunk's latest container fee candidates through security.bulk_admit_v1, with the overwrite rule
declare v jsonb := security.admit_now_zero_v1(); v_year integer := security.d74_reporting_year_v1(); v_rows jsonb; v_with uuid[] := '{}'; v_res jsonb; x jsonb; c record;
        v_key text := 'admit_now:' || p_unit || ':' || gen_random_uuid(); v_conf numeric := security.pipeline_num_v1('structured_intake.confidence_verified', 0.9);
        v_reqs jsonb := '[]'::jsonb; v_rep jsonb := '[]'::jsonb; v_fence jsonb; v_fee jsonb; r record; w jsonb; o jsonb; v_ace bigint; v_receipts int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  -- the latest candidate of each course; the proof source of its reading job decides, as for the bulk-admit job (one look-up per job)
  for c in
    with c0 as (
      select pc.*, pc.identity->'course_ids'->>0 cid_t from pipeline.d74_proved_candidates pc
       where pc.provider_id = p_provider and pc.field = 'fees' and pc.reporting_year = v_year and pc.why is null
         and jsonb_typeof(pc.identity->'course_ids') = 'array' and jsonb_array_length(pc.identity->'course_ids') = 1),
    c1 as (select distinct on (c0.cid_t) c0.* from c0 where pg_input_is_valid(c0.cid_t, 'uuid') and c0.cid_t::uuid = any (p_courses) order by c0.cid_t, c0.id desc),
    s as (select j.job, security.d74_proof_source_v1(p_provider, j.job, 'fees', v_year) src from (select distinct c1.stored_by_job job from c1) j)
    select c1.*, s.src from c1 left join s on s.job is not distinct from c1.stored_by_job order by c1.id
  loop
    v_with := v_with || c.cid_t::uuid;
    if c.src = 'candidates' then
      v_rows := coalesce(v_rows, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('candidate_id', c.id, 'course_id', c.cid_t, 'field', c.field, 'year', c.reporting_year,
                  'value', c.value, 'evidence_id', c.evidence_id, 'quote', c.quote, 'checks', c.checks, 'identity', c.identity));
    else
      v := security.admit_now_hold_v1(v, 'PROOF_SOURCE_' || upper(coalesce(c.src, 'unknown')));
    end if;
  end loop;
  if cardinality(p_courses) - cardinality(v_with) > 0 then
    v := security.admit_now_hold_v1(v, 'NO_PROVEN_FEE_CANDIDATE', cardinality(p_courses) - cardinality(v_with));
  end if;
  if v_rows is null then return v || jsonb_build_object('receipts', 0); end if;
  v_res := security.bulk_admit_v1(v_rows, 'admit_now');
  for x in select * from jsonb_array_elements(coalesce(v_res->'receipts', '[]'::jsonb)) loop
    v_receipts := v_receipts + 1;
    if x->>'outcome' = 'admitted' then v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1));
    elsif x->>'outcome' = 'same' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1));
    elsif x->'reasons' = '["BULK_DIFFERENT_VALUE"]'::jsonb then null;  -- the overwrite rule below decides
    else v := security.admit_now_hold_v1(v, coalesce(x->'reasons'->>0, upper(coalesce(x->>'outcome', 'held'))));
    end if;
  end loop;
  -- the overwrite rule: rows held ONLY for a different live value (every other check passed) replace it through the existing fee writer
  for r in
    select br.candidate_id, br.course_id, br.reporting_year yr, br.evidence_id, br.value val, br.detail->'existing' existing, dc.quote, co.course_code,
           case lower(co.duration_unit) when 'years' then co.duration_value when 'semesters' then co.duration_value / 2
                                        when 'months' then co.duration_value / 12 when 'weeks' then co.duration_value / 52 end course_years
      from pipeline.bulk_admission_receipts br
      join pipeline.d74_proved_candidates dc on dc.id = br.candidate_id
      join catalogue.courses co on co.id = br.course_id
     where br.batch_key = v_res->>'batch_key' and br.field = 'fees' and br.outcome = 'held' and br.reasons = array['BULK_DIFFERENT_VALUE']
  loop
    w := security.fee_annualise_v1((r.val->>'amount')::numeric, coalesce(r.val->>'period', 'year'), null, r.course_years);
    if w->>'held' is not null then v := security.admit_now_hold_v1(v, 'REPLACE_' || upper(w->>'held')); continue; end if;
    -- the fee basis proof: the live row must be on the new value's basis (never an annual fee over a semester or credit fee)
    if exists (select 1 from catalogue.course_fees f where f.course_id = r.course_id and f.status = 'active' and f.audience = 'international'
                 and f.fee_type = 'provider_current_tuition' and f.fee_year = r.yr and f.basis is distinct from w->>'basis') then
      v := security.admit_now_hold_v1(v, 'REPLACE_BASIS_DIFFERS'); continue;
    end if;
    if security.coverage_sweep_source(p_provider) is null or r.course_code is null then v := security.admit_now_hold_v1(v, 'REPLACE_SOURCE_OR_CODE_MISSING'); continue; end if;
    -- the same request bulk_admit_v1 gives the fee writer for a new value
    v_reqs := v_reqs || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'amount', r.val->'amount', 'audience', 'international',
      'fee_type', 'provider_current_tuition', 'fee_year', r.yr, 'period', r.val->>'period', 'currency_code', r.val->>'currency_code',
      'source_id', security.coverage_sweep_source(p_provider), 'evidence_id', r.evidence_id, 'row_text', r.quote,
      'source_fee_key', upper(r.course_code) || ':d74:' || r.yr,
      'notes', 'Admit now (CF-247 Throwaway-BasicAdmitNow): container-proven international fee replacing a different live value, as printed',
      'confidence', v_conf, 'course_years', r.course_years));
    v_rep := v_rep || jsonb_build_array(jsonb_build_object('candidate_id', r.candidate_id, 'course_id', r.course_id, 'year', r.yr, 'evidence_id', r.evidence_id,
      'value', r.val, 'before', coalesce((
        select jsonb_agg(jsonb_build_object('fee_id', f.id, 'amount', f.amount, 'basis', f.basis, 'currency_code', f.currency_code, 'source_fee_key', f.source_fee_key,
                                            'evidence_id', f.evidence_id, 'source_id', f.source_id, 'status', f.status))
          from catalogue.course_fees f where f.course_id = r.course_id and f.status = 'active' and f.audience = 'international'
           and f.fee_type = 'provider_current_tuition' and f.fee_year = r.yr), r.existing)));
  end loop;
  if jsonb_array_length(v_reqs) > 0 then
    begin
      v_fence := security.mdg_governed_begin_v1(v_key, (select array_agg(distinct (q->>'course_id')::uuid) from jsonb_array_elements(v_reqs) q), array['fees'], null);
      v_fee := security.native_fee_admit_v1(v_reqs, v_fence, v_key);
      perform security.mdg_governed_end_v1(v_fence, 'admit_now_fees');
    exception when others then
      v_fee := jsonb_build_object('failed', left(sqlerrm, 200));
    end;
    for o in select * from jsonb_array_elements(v_rep) loop
      w := (select f from jsonb_array_elements(coalesce(v_fee->'rows', '[]'::jsonb)) f where f->>'course_id' = o->>'course_id' limit 1);
      if w->>'outcome' = 'admitted' then
        insert into pipeline.admin_control_events (area, action, target, detail, actor)
        values ('fees', 'admit_now_fee_replace', w->>'fee_id',
                jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'batch', v_key, 'table', 'catalogue.course_fees',
                                   'row_id', w->>'fee_id', 'course_id', o->>'course_id', 'provider_id', p_provider, 'candidate_id', o->'candidate_id', 'write', 'replace',
                                   'before', o->'before', 'after', o->'value', 'evidence', jsonb_build_object('id', o->>'evidence_id'), 'reversible', true,
                                   'reverse', jsonb_build_object('restore', o->'before'), 'decision', 'COORD-S1 UI-11 overwrite rule (Platform Admin 20 Dec 2026 13:19)'), p_actor)
        returning id into v_ace;
        insert into pipeline.bulk_admission_receipts (batch_key, by, candidate_id, provider_id, course_id, field, reporting_year, evidence_id, outcome, reasons, value, detail)
        values (v_key, 'admit_now (replace)', (o->>'candidate_id')::bigint, p_provider, (o->>'course_id')::uuid, 'fees', (o->>'year')::int,
                (o->>'evidence_id')::uuid, 'admitted', '{}', o->'value', jsonb_build_object('replaced', o->'before', 'writer', w, 'event', v_ace));
        perform security.field_check_apply_v1(jsonb_build_array(jsonb_build_object('course_id', o->>'course_id', 'field', 'fees', 'reporting_year', (o->>'year')::int,
          'provider_id', p_provider, 'evidence_id', o->>'evidence_id', 'outcome', 'new', 'value_after', o->'value', 'changed_by', 'engine',
          'source_kind', 'bulk_admit', 'source_id', v_key, 'detail', jsonb_build_object('replaced', o->'before', 'candidate_id', o->'candidate_id'))));
        v_receipts := v_receipts + 1;
        v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::int + 1));
      elsif w->>'outcome' = 'unchanged' then v := jsonb_set(v, '{unchanged}', to_jsonb((v->>'unchanged')::int + 1));
      elsif v_fee ? 'failed' or w->>'outcome' = 'failed' or w is null then
        v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::int + 1)) || jsonb_build_object('error', coalesce(v_fee->>'failed', w->>'reason', 'no writer row'));
      else v := security.admit_now_hold_v1(v, 'REPLACE_' || upper(coalesce(w->>'outcome', 'held')) || coalesce('_' || upper(w->>'reason'), ''));
      end if;
    end loop;
  end if;
  return v || jsonb_build_object('receipts', v_receipts);
end $function$;
comment on function security.admit_now_fees_v1(uuid, uuid[], uuid, uuid) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): the chunk''s latest container fee candidates through security.bulk_admit_v1, then the Admit now overwrite rule through security.native_fee_admit_v1; service only.';
revoke all on function security.admit_now_fees_v1(uuid, uuid[], uuid, uuid) from public, anon, authenticated;

-- 6. intakes for a chunk (UI-11): the existing writer with the chunk's course ids
create or replace function security.admit_now_intakes_v1(p_provider uuid, p_courses uuid[], p_unit uuid, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): security.intake_dates_apply_v1 for the chunk's courses (fills empty dates only; every decision is an event row)
declare v jsonb := security.admit_now_zero_v1(); v_res jsonb; h record; v_none int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  v_res := security.intake_dates_apply_v1(null, p_courses);
  if not coalesce((v_res->>'enabled')::boolean, false) then
    return security.admit_now_hold_v1(v, 'INTAKE_APPLY_SWITCHED_OFF', cardinality(p_courses)) || jsonb_build_object('receipts', 0);
  end if;
  v := jsonb_set(v, '{filled}', to_jsonb(coalesce((v_res->>'filled')::int, 0)));
  select count(*) into v_none from unnest(p_courses) x(id)
   where not exists (select 1 from catalogue.course_intakes i where i.course_id = x.id and i.status = 'active');
  if v_none > 0 then v := security.admit_now_hold_v1(v, 'NO_INTAKE_ROW', v_none); end if;
  for h in select x.key, x.value from jsonb_array_elements(coalesce(v_res->'by_provider', '[]'::jsonb)) p, jsonb_each_text(coalesce(p->'held_by_reason', '{}'::jsonb)) x loop
    v := security.admit_now_hold_v1(v, upper(h.key), h.value::int);
  end loop;
  return v || jsonb_build_object('receipts', coalesce((v_res->>'looked_at')::int, 0));
end $function$;
comment on function security.admit_now_intakes_v1(uuid, uuid[], uuid, uuid) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): security.intake_dates_apply_v1 for one chunk of a university''s courses; service only.';
revoke all on function security.admit_now_intakes_v1(uuid, uuid[], uuid, uuid) from public, anon, authenticated;

-- 7. one chunk of one university, in its own subtransaction
create or replace function security.admit_now_chunk_v1(p_unit uuid, p_batch integer)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): the next chunk of one unit (phase links, then fees, then intakes); a failed chunk is recorded, never undone
declare u pipeline.admit_now_units; v_courses uuid[]; v_next text; r jsonb; v_ok bigint; v_failed bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit and state = 'running' for update;
  if u.id is null then return jsonb_build_object('unit', p_unit, 'state', 'not_running'); end if;
  v_courses := array(select c.id from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active'
                       and (u.course_ids is null or c.id = any (u.course_ids))
                       and (u.after_course is null or c.id > u.after_course) order by c.id limit greatest(p_batch, 1));
  if cardinality(v_courses) = 0 then
    v_next := (select f from unnest(array['links', 'fees', 'intakes']) with ordinality a(f, i)
                where f = any (u.fields) and i > (select i2 from unnest(array['links', 'fees', 'intakes']) with ordinality b(f2, i2) where f2 = u.phase)
                order by i limit 1);
    if v_next is not null then
      update pipeline.admit_now_units set phase = v_next, after_course = null where id = u.id;
      return jsonb_build_object('unit', u.id, 'phase', v_next);
    end if;
    -- finished: a university whose writes all failed ends failed, never done
    select coalesce(sum((f.value->>'filled')::int + (f.value->>'replaced')::int + (f.value->>'unchanged')::int + coalesce((select sum(h.value::int) from jsonb_each_text(f.value->'held') h), 0)), 0),
           coalesce(sum((f.value->>'failed')::int), 0)
      into v_ok, v_failed from jsonb_each(u.counts) f;
    update pipeline.admit_now_units set state = case when v_failed > 0 and v_ok = 0 then 'failed' else 'done' end, finished_at = now(), phase = null where id = u.id;
    return jsonb_build_object('unit', u.id, 'state', 'finished');
  end if;
  begin
    r := case u.phase
           when 'links' then security.admit_now_links_v1(u.provider_id, v_courses, u.id, u.actor)
           when 'fees' then security.admit_now_fees_v1(u.provider_id, v_courses, u.id, u.actor)
           when 'intakes' then security.admit_now_intakes_v1(u.provider_id, v_courses, u.id, u.actor) end;
  exception when others then
    r := jsonb_set(security.admit_now_zero_v1(), '{failed}', to_jsonb(cardinality(v_courses))) || jsonb_build_object('receipts', 0, 'error', left(sqlerrm, 300), 'chunk_failed', true);
  end;
  update pipeline.admit_now_units
     set counts = jsonb_set(counts, array[u.phase], security.admit_now_add_v1(counts->u.phase, r - 'receipts' - 'error' - 'chunk_failed'), true),
         receipts = receipts + coalesce((r->>'receipts')::int, 0), chunks = chunks + 1,
         failed_chunks = failed_chunks + case when r ? 'chunk_failed' then 1 else 0 end,
         last_error = coalesce(r->>'error', last_error), after_course = v_courses[cardinality(v_courses)]
   where id = u.id;
  return jsonb_build_object('unit', u.id, 'phase', u.phase, 'courses', cardinality(v_courses), 'result', r);
end $function$;
comment on function security.admit_now_chunk_v1(uuid, integer) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): the next chunk of one university''s Admit now work, in its own subtransaction; service only.';
revoke all on function security.admit_now_chunk_v1(uuid, integer) from public, anon, authenticated;

-- 8. requests settle when their universities are finished
create or replace function security.admit_now_settle_v1()
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare n integer;
begin
  with s as (
    select q.id, bool_and(u.state in ('done', 'failed')) finished, bool_and(u.state = 'failed') all_failed,
           coalesce(sum((select sum((f.value->>'filled')::int + (f.value->>'replaced')::int + (f.value->>'unchanged')::int) from jsonb_each(u.counts) f)), 0) ok,
           coalesce(sum((select sum((f.value->>'failed')::int) from jsonb_each(u.counts) f)), 0) failed
      from pipeline.admit_now_requests q join pipeline.admit_now_request_units ru on ru.request_id = q.id join pipeline.admit_now_units u on u.id = ru.unit_id
     where q.state = 'running' group by q.id)
  update pipeline.admit_now_requests q set state = case when s.all_failed or (s.failed > 0 and s.ok = 0) then 'failed' else 'done' end, finished_at = now()
    from s where q.id = s.id and s.finished;
  get diagnostics n = row_count;
  return n;
end $function$;
revoke all on function security.admit_now_settle_v1() from public, anon, authenticated;

-- 9. the target: takes chunks until admit_now.tick_seconds; returns at once when nothing is queued
create or replace function security.admit_now_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): rollup target admit-now (group B, every minute)
declare v_t0 timestamptz := clock_timestamp(); v_budget numeric := security.pipeline_num_v1('admit_now.tick_seconds', 40);
        v_batch integer := security.pipeline_num_v1('admit_now.batch_courses', 200)::int; v_id uuid; v_chunks int := 0; v_started int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not exists (select 1 from pipeline.admit_now_units where state in ('queued', 'running')) then
    return jsonb_build_object('idle', true, 'settled', security.admit_now_settle_v1());
  end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.admit_now_tick')) then return jsonb_build_object('busy', true); end if;
  loop
    exit when extract(epoch from clock_timestamp() - v_t0) >= v_budget;
    select u.id into v_id from pipeline.admit_now_units u where u.state = 'running' order by u.started_at, u.id limit 1;
    if v_id is null then
      update pipeline.admit_now_units u
         set state = 'running', started_at = now(), after_course = null,
             phase = (select f from unnest(array['links', 'fees', 'intakes']) with ordinality a(f, i) where f = any (u.fields) order by i limit 1),
             courses = (select count(*) from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active'
                          and (u.course_ids is null or c.id = any (u.course_ids)))
       where u.id = (select q.id from pipeline.admit_now_units q
                      where q.state = 'queued' and not exists (select 1 from pipeline.admit_now_units x where x.provider_id = q.provider_id and x.state = 'running')
                      order by q.created_at, q.id limit 1 for update skip locked)
      returning u.id into v_id;
      exit when v_id is null;
      v_started := v_started + 1;
    end if;
    perform security.admit_now_chunk_v1(v_id, v_batch);
    v_chunks := v_chunks + 1;
    v_id := null;
  end loop;
  return jsonb_build_object('chunks', v_chunks, 'started', v_started, 'settled', security.admit_now_settle_v1(),
                            'seconds', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1));
end $function$;
comment on function security.admit_now_tick_v1() is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): rollup target admit-now: takes Admit now chunks for admit_now.tick_seconds, then settles finished requests; returns at once when nothing is queued.';
revoke all on function security.admit_now_tick_v1() from public, anon, authenticated;

-- 10. enqueue: one request, a unit per university (or the work already queued or running for it)
create or replace function security.admit_now_enqueue_v1(p_request jsonb, p_actor uuid, p_lane text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): p_request is {"universities": [...] | "all"} or {"courses": [...]}, and optionally "fields".
-- A university is a provider id or a provider code of an official identifier scheme (for example a CRICOS provider code); a course is a course id or
-- a course code of an official identifier scheme (for example a course CRICOS code). Each must resolve to exactly one active row.
declare v_fields text[]; v_req uuid; v_ok uuid[] := '{}'; v_refused jsonb := '[]'::jsonb; x jsonb; v_t text; v_ids uuid[]; v_unit uuid; v_joined jsonb := '[]'::jsonb;
        p uuid; v_scope text; v_list jsonb; v_cs uuid[]; v_pc record; v_n int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if jsonb_typeof(p_request) is distinct from 'object' then raise exception 'INVALID_INPUT: the request is an object with universities or courses, and fields' using errcode = '22023'; end if;
  if (p_request ? 'universities') = (p_request ? 'courses') then
    raise exception 'INVALID_INPUT: give exactly one of universities or courses' using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_object_keys(p_request) k where k not in ('universities', 'courses', 'fields', 'action')) then
    raise exception 'INVALID_INPUT: the request holds universities or courses, and fields; nothing else' using errcode = '22023';
  end if;
  if p_request ? 'fields' and p_request->'fields' <> 'null'::jsonb and (jsonb_typeof(p_request->'fields') <> 'array'
       or exists (select 1 from jsonb_array_elements(p_request->'fields') f where jsonb_typeof(f) <> 'string' or f #>> '{}' not in ('links', 'fees', 'intakes'))) then
    raise exception 'INVALID_INPUT: fields are links, fees and intakes' using errcode = '22023';
  end if;
  v_fields := array(select f from unnest(array['links', 'fees', 'intakes']) with ordinality a(f, i)
                     where coalesce(jsonb_array_length(case when jsonb_typeof(p_request->'fields') = 'array' then p_request->'fields' end), 0) = 0
                        or p_request->'fields' ? f
                     order by i);  -- links always first
  v_scope := case when p_request ? 'universities' then 'universities' else 'courses' end;
  v_list := p_request->v_scope;
  if v_scope = 'universities' and jsonb_typeof(v_list) = 'string' and lower(v_list #>> '{}') = 'all' then
    v_ok := array(select pr.id from catalogue.providers pr where pr.lifecycle_status = 'active' order by pr.canonical_name, pr.id);
  elsif jsonb_typeof(v_list) = 'array' and jsonb_array_length(v_list) > 0 then
    for x in select * from jsonb_array_elements(v_list) loop
      v_t := btrim(coalesce(x #>> '{}', ''));
      if jsonb_typeof(x) <> 'string' or v_t = '' then v_refused := v_refused || jsonb_build_array(jsonb_build_object('value', x, 'reason', 'NOT_A_TEXT_VALUE')); continue; end if;
      if v_scope = 'universities' then
        if pg_input_is_valid(v_t, 'uuid') then v_ids := array(select pr.id from catalogue.providers pr where pr.id = v_t::uuid and pr.lifecycle_status = 'active');
        else v_ids := array(select distinct i.provider_id from catalogue.provider_identifiers i
                              join ref.identifier_schemes s on s.scheme = i.scheme and s.entity_type = 'provider' and s.official and s.status = 'active'
                              join catalogue.providers pr on pr.id = i.provider_id and pr.lifecycle_status = 'active'
                             where upper(btrim(i.identifier)) = upper(v_t) and (i.valid_to is null or i.valid_to >= current_date));
        end if;
      else
        if pg_input_is_valid(v_t, 'uuid') then v_ids := array(select c.id from catalogue.courses c where c.id = v_t::uuid and c.lifecycle_status = 'active');
        else v_ids := array(select distinct i.course_id from catalogue.course_identifiers i
                              join ref.identifier_schemes s on s.scheme = i.scheme and s.entity_type = 'course' and s.official and s.status = 'active'
                              join catalogue.courses c on c.id = i.course_id and c.lifecycle_status = 'active'
                             where upper(btrim(i.identifier)) = upper(v_t));
        end if;
      end if;
      if cardinality(v_ids) = 1 then
        if not v_ids[1] = any (v_ok) then v_ok := v_ok || v_ids[1]; end if;
      else
        v_refused := v_refused || jsonb_build_array(jsonb_build_object('value', v_t, 'reason',
          case when cardinality(v_ids) > 1 then 'CODE_NOT_UNIQUE' when v_scope = 'universities' then 'NOT_AN_ACTIVE_UNIVERSITY' else 'NOT_AN_ACTIVE_COURSE' end));
      end if;
    end loop;
  else
    raise exception 'INVALID_INPUT: universities is a list of provider ids or codes, or "all"; courses is a list of course ids or codes' using errcode = '22023';
  end if;
  if cardinality(v_ok) = 0 then
    raise exception 'INVALID_INPUT: nothing matched an active %: %', case when v_scope = 'universities' then 'university' else 'course' end, left(v_refused::text, 300) using errcode = '22023';
  end if;
  insert into pipeline.admit_now_requests (requested_by, lane, scope, fields, refused)
  values (p_actor, p_lane, jsonb_build_object(v_scope, v_list), v_fields, v_refused) returning id into v_req;
  -- one unit per university: every active course, or the chosen courses of that university
  for v_pc in
    select pr.id provider_id, null::uuid[] courses from unnest(v_ok) with ordinality o(id, i) join catalogue.providers pr on pr.id = o.id where v_scope = 'universities'
    union all
    select c.provider_id, array_agg(c.id order by c.id) from unnest(v_ok) o(id) join catalogue.courses c on c.id = o.id where v_scope = 'courses' group by c.provider_id
  loop
    v_n := v_n + 1;
    -- work already queued or running for this university that covers these fields and courses: the request joins it (nothing is written twice)
    select u.id into v_unit from pipeline.admit_now_units u
     where u.provider_id = v_pc.provider_id and u.state in ('queued', 'running') and u.fields @> v_fields
       and (u.course_ids is null or (v_pc.courses is not null and u.course_ids @> v_pc.courses))
     order by (u.state = 'running') desc, u.created_at limit 1;
    if v_unit is not null then
      insert into pipeline.admit_now_request_units (request_id, unit_id, joined) values (v_req, v_unit, true);
      v_joined := v_joined || jsonb_build_array(jsonb_build_object('provider_id', v_pc.provider_id, 'unit', v_unit));
    else
      insert into pipeline.admit_now_units (provider_id, fields, course_ids, actor, lane) values (v_pc.provider_id, v_fields, v_pc.courses, p_actor, p_lane) returning id into v_unit;
      insert into pipeline.admit_now_request_units (request_id, unit_id, joined) values (v_req, v_unit, false);
    end if;
    v_unit := null;
  end loop;
  return jsonb_build_object('request_id', v_req, 'request', v_req, 'state', 'running', 'scope', v_scope, 'matched', cardinality(v_ok), 'universities', v_n,
                            'fields', to_jsonb(v_fields), 'joined', v_joined, 'refused', v_refused);
end $function$;
comment on function security.admit_now_enqueue_v1(jsonb, uuid, text) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): queues one Admit now request (universities or courses; a unit per university, or the running one joined); service only.';
revoke all on function security.admit_now_enqueue_v1(jsonb, uuid, text) from public, anon, authenticated;

-- 11. the callers and the status read
create or replace function public.admin_basic_admit_now_v1(p_request jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): the Admit now button; signed Pipeline Operator and above; no reason
declare v_rank int := coalesce(security.current_role_rank(), 0); v jsonb;
begin
  if auth.uid() is null or v_rank < 4 then -- fixed: role rule (Pipeline Operator and above, COORD-S1 UI-11)
    raise exception 'Signed Pipeline Operator or higher required' using errcode = '42501';
  end if;
  v := security.admit_now_enqueue_v1(p_request, auth.uid(), null);
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('admission', 'admit_now_requested', v->>'request_id',
          jsonb_build_object('route', 'button', 'rank', v_rank, 'scope', v->'scope', 'fields', v->'fields', 'matched', v->'matched', 'universities', v->'universities',
                             'joined', jsonb_array_length(v->'joined'), 'refused', v->'refused', 'decision', 'COORD-S1 UI-15 Throwaway-BasicAdmitNow'), auth.uid());
  return v;
end $function$;
comment on function public.admin_basic_admit_now_v1(jsonb) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): Admit now for {"universities": [...] | "all"} or {"courses": [...]}, with optional fields (links, fees, intakes); signed Pipeline Operator and above; no reason; returns the request id at once.';
revoke all on function public.admin_basic_admit_now_v1(jsonb) from public, anon;
grant execute on function public.admin_basic_admit_now_v1(jsonb) to authenticated;

create or replace function public.svc_basic_admit_now_v1(p_lane text, p_request jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): Admit now for a lane key (the on-demand API action admit_now); records the lane, acts as the lane's account
declare a pipeline.ondemand_api_actors; v jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into a from pipeline.ondemand_api_actors x where x.lane = lower(btrim(coalesce(p_lane, ''))) and x.enabled;
  if a.key_name is null then raise exception 'not an on-demand lane' using errcode = '42501'; end if;
  v := security.admit_now_enqueue_v1(p_request, a.actor_user_id, a.lane);
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('admission', 'admit_now_requested', v->>'request_id',
          jsonb_build_object('route', 'lane_key', 'lane', a.lane, 'key_name', a.key_name, 'scope', v->'scope', 'fields', v->'fields', 'matched', v->'matched',
                             'universities', v->'universities', 'joined', jsonb_array_length(v->'joined'), 'refused', v->'refused',
                             'decision', 'COORD-S1 UI-15 Throwaway-BasicAdmitNow'), a.actor_user_id);
  return v || jsonb_build_object('lane', a.lane);
end $function$;
comment on function public.svc_basic_admit_now_v1(text, jsonb) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): Admit now for an on-demand lane key (action admit_now of ondemand-run): the lane (pipeline.ondemand_api_actors) is recorded and its account is the actor; service role only.';
revoke all on function public.svc_basic_admit_now_v1(text, jsonb) from public, anon, authenticated;
grant execute on function public.svc_basic_admit_now_v1(text, jsonb) to service_role;

create or replace function public.admit_now_status_v1(p_request uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): one request's state and per-university, per-field counts (the same shape for the button, the API and the file)
declare q pipeline.admit_now_requests;
begin
  if not (current_user = 'postgres' or coalesce(auth.role(), '') = 'service_role' or (auth.uid() is not null and coalesce(security.current_role_rank(), 0) >= 4)) then  -- fixed: role rule
    raise exception 'Signed Pipeline Operator or higher required' using errcode = '42501';
  end if;
  select * into q from pipeline.admit_now_requests where id = p_request;
  if q.id is null then return jsonb_build_object('request_id', p_request, 'found', false); end if;
  return jsonb_build_object('request_id', q.id, 'request', q.id, 'kind', 'admit_now', 'found', true, 'state', q.state, 'settled', q.state <> 'running',
    'lane', q.lane, 'scope', q.scope, 'fields', to_jsonb(q.fields), 'refused', q.refused, 'requested_at', q.created_at, 'finished_at', q.finished_at,
    'universities', coalesce((
      select jsonb_agg(jsonb_build_object('provider_id', u.provider_id, 'name', coalesce(pr.display_name, pr.canonical_name), 'courses', u.courses,
                                          'chosen_courses', cardinality(u.course_ids), 'state', u.state, 'phase', u.phase, 'joined', ru.joined,
                                          'receipts', u.receipts, 'chunks', u.chunks, 'failed_chunks', u.failed_chunks, 'last_error', u.last_error)
                       || coalesce((select jsonb_object_agg(f, coalesce(u.counts->f, security.admit_now_zero_v1())) from unnest(u.fields) f), '{}'::jsonb)
                       order by coalesce(pr.display_name, pr.canonical_name))
        from pipeline.admit_now_request_units ru join pipeline.admit_now_units u on u.id = ru.unit_id join catalogue.providers pr on pr.id = u.provider_id
       where ru.request_id = q.id), '[]'::jsonb));
end $function$;
comment on function public.admit_now_status_v1(uuid) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): an Admit now request''s state and, per university, the per-field counts (filled, replaced, held by reason, unchanged, failed) and receipts; signed Pipeline Operator and above, or the service role.';
revoke all on function public.admit_now_status_v1(uuid) from public, anon;
grant execute on function public.admit_now_status_v1(uuid) to authenticated, service_role;

-- 11b. the on-demand API (s2080): action admit_now, and status answers an Admit now request with its shape (the live definition, md5-checked)
do $do$
declare
  v_def text := replace(pg_get_functiondef('security.ondemand_api_v1(text,text,jsonb)'::regprocedure), chr(13), '');
  v_old text[] := array[
    E'    v_req := (p_body->>''request'')::uuid;\n',
    E'  raise exception ''INVALID_INPUT: action must be run, preview or status'' using errcode = ''22023'';'];
  v_new text[] := array[
    E'    v_req := (p_body->>''request'')::uuid;\n'
    || E'    -- CF-247 Throwaway-BasicAdmitNow: an Admit now request of this lane answers with the Admit now shape\n'
    || E'    if exists (select 1 from pipeline.admit_now_requests q where q.id = v_req and q.lane = a.lane) then\n'
    || E'      return jsonb_build_object(''lane'', a.lane, ''action'', ''status'') || public.admit_now_status_v1(v_req);\n'
    || E'    end if;\n',
    E'  -- CF-247 Throwaway-BasicAdmitNow (temporary): Admit now for the lane, through public.svc_basic_admit_now_v1\n'
    || E'  if p_action = ''admit_now'' then\n'
    || E'    return jsonb_build_object(''action'', ''admit_now'') || public.svc_basic_admit_now_v1(a.lane, p_body);\n'
    || E'  end if;\n'
    || E'  raise exception ''INVALID_INPUT: action must be run, preview, status or admit_now'' using errcode = ''22023'';'];
  v_c int; i int;
begin
  if md5(v_def) <> 'd49d8cfc581bf55ba3fbbfae3ad2ffbf' then
    raise exception 'Throwaway-BasicAdmitNow pre-check: security.ondemand_api_v1 changed since it was read (md5 %)', md5(v_def);
  end if;
  for i in 1 .. array_length(v_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]);
    if v_c <> 1 then raise exception 'Throwaway-BasicAdmitNow pre-check: on-demand API fragment % must occur exactly once (found %)', i, v_c; end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
end $do$;

-- 12. the job (G1): a rollup target, catalogued; no cron row
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('admit-now', null, 'select security.admit_now_tick_v1()', md5('select security.admit_now_tick_v1()'), '* * * * *', 'B', 4, true, 'live', 45000,
        interval '15 minutes', 'CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-14, TEMPORARY): takes queued Admit now chunks; returns at once when none is queued.')
on conflict do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('admit-now', 'Platform upkeep', 33, 'Admit now: queued universities, chunk by chunk',
        'Carries out Admit now requests (the button, the on-demand API action admit_now or a GitHub request file): for each queued university, its courses (all, or the chosen ones) in chunks of Admit now: courses a chunk, links first, then fees and intakes, through the existing writers. Returns at once when nothing is queued. Temporary: retires at the UNTETHER-01 cutover.', 6, true, null)
on conflict do nothing;

-- 14. the UniAdmit key (COORD-S1 UI-13): issued when the key platform allows ondemand; otherwise held until PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql has run
do $key$
declare v_actor uuid := 'c0ffee00-0000-4000-8000-000000000150'; -- fixed: the platform's system automation account (Pipeline Operator), the lane's actor
        v jsonb;
begin
  if exists (select 1 from pipeline.ondemand_api_actors where lane = 'uniadmit') then
    raise notice 'UniAdmit key: already issued (%)', (select key_name from pipeline.ondemand_api_actors where lane = 'uniadmit');
  elsif (select pg_get_constraintdef(c.oid) from pg_constraint c where c.conrelid = 'private.api_keys'::regclass and c.conname = 'api_keys_platform_check') !~ '''ondemand''' then
    raise notice 'UniAdmit key: HELD until admin docs/paste/PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql has run (the key platform check does not allow ondemand)';
  elsif not exists (select 1 from security.user_roles ur join security.roles r on r.code = ur.role_code
                     where ur.user_id = v_actor and r.status = 'active' and coalesce(r.access_rank, r.rank) between 4 and 5 and (ur.expires_at is null or ur.expires_at > now())) then
    raise notice 'UniAdmit key: HELD: the system automation account is not a Pipeline Operator';
  else
    v := security.ondemand_api_key_issue_v1('uniadmit', v_actor);
    raise notice 'UniAdmit key issued: % kept in %', v->>'key_name', v->>'kept_in';
  end if;
end $key$;

-- 15. retiring from day one
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, replaced_by, introduced_in, note)
select v.kind, v.name, 'L3 publish', 'Admission', v.purpose, 'retiring', '{}'::text[], 'UNTETHER-01 cutover (the on-demand run)', 'Throwaway-BasicAdmitNow',
       'COORD-S1 UI-11 to UI-14: temporary; retires at the UNTETHER-01 cutover'
  from (values
    ('table', 'pipeline.admit_now_requests', 'Admit now requests (button, lane key, GitHub request file)'),
    ('table', 'pipeline.admit_now_units', 'Admit now work per university: fields, chunk cursor, per-field counts'),
    ('table', 'pipeline.admit_now_request_units', 'The universities of each Admit now request'),
    ('job', 'admit-now', 'Takes queued Admit now chunks every minute (rollup target, group B)'),
    ('setting', 'admit_now.batch_courses', 'Courses a chunk'),
    ('setting', 'admit_now.tick_seconds', 'Seconds a run'),
    ('function', 'public.admin_basic_admit_now_v1', 'The Admit now button'),
    ('function', 'public.svc_basic_admit_now_v1', 'Admit now for a lane key'),
    ('function', 'public.admit_now_status_v1', 'Admit now status'),
    ('function', 'security.admit_now_enqueue_v1', 'Queues a request'),
    ('function', 'security.admit_now_tick_v1', 'The admit-now target'),
    ('function', 'security.admit_now_chunk_v1', 'One chunk of one university'),
    ('function', 'security.admit_now_settle_v1', 'Settles finished requests'),
    ('function', 'security.admit_now_links_v1', 'Links from bound pages (fill and replace)'),
    ('function', 'security.admit_now_fees_v1', 'Fees through bulk admission with the overwrite rule'),
    ('function', 'security.admit_now_intakes_v1', 'Intakes through the intake dates writer'),
    ('function', 'security.admit_now_zero_v1', 'Counts helper'),
    ('function', 'security.admit_now_add_v1', 'Counts helper'),
    ('function', 'security.admit_now_hold_v1', 'Counts helper')) v(kind, name, purpose)
on conflict (kind, name) do update set status = 'retiring', replaced_by = excluded.replaced_by, note = excluded.note, updated_at = now();

-- read-back
do $rb$
begin
  if to_regprocedure('public.admin_basic_admit_now_v1(jsonb)') is null or to_regprocedure('public.svc_basic_admit_now_v1(text,jsonb)') is null
     or to_regprocedure('public.admit_now_status_v1(uuid)') is null or to_regprocedure('security.admit_now_tick_v1()') is null then
    raise exception 'Throwaway-BasicAdmitNow read-back: a function is missing';
  end if;
  if pg_get_functiondef('security.ondemand_api_v1(text,text,jsonb)'::regprocedure) !~ 'svc_basic_admit_now_v1' then
    raise exception 'Throwaway-BasicAdmitNow read-back: the on-demand API has no admit_now action';
  end if;
  if not exists (select 1 from pipeline.rollup_targets where target_code = 'admit-now' and call_md5 = md5(call_sql) and mode = 'live' and enabled) then
    raise exception 'Throwaway-BasicAdmitNow read-back: the admit-now target is not registered live';
  end if;
  if not exists (select 1 from pipeline.automation_catalogue where jobname = 'admit-now') then raise exception 'Throwaway-BasicAdmitNow read-back: admit-now not catalogued'; end if;
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('admit_now.batch_courses', 'admit_now.tick_seconds')) <> 2 then
    raise exception 'Throwaway-BasicAdmitNow read-back: settings missing';
  end if;
  if (select count(*) from pipeline.component_register where introduced_in = 'Throwaway-BasicAdmitNow' and status = 'retiring') <> 19 then
    raise exception 'Throwaway-BasicAdmitNow read-back: not registered as retiring';
  end if;
end $rb$;
