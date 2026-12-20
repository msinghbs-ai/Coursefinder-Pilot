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
-- A university already queued or running for the fields asked joins that work (nothing is written twice). Links run first (the read uses the linked
-- page), then the fresh read and its admission, then intakes. A request whose writes all fail ends 'failed', never 'done'.
--   * links (UI-12): the course's official link is set to the URL of its bound page (pipeline.coverage_course_pages status bound), only when the page's
--     identity was proved by CRICOS code or exact title, there is stored evidence, the country allows that proof for the official link, the page is
--     not a domestic page, the link has no manual lock, no Layer 4 course-link review is pending and the address is not a replaced, rejected or held
--     page (security.course_link_hold_basis_v1). An empty link is filled; a different link is replaced and the old one kept in the receipt. Written the
--     way the existing link writers write it: catalogue.courses.course_url, the active official_course row of catalogue.course_links (the previous one
--     set inactive), pipeline.course_url_fills, one pilot_write_v1 receipt per course in pipeline.admin_control_events, then publish and a search
--     refresh request.
--   * fees and intakes (UI-16; COORD-S1 release 69 §2 and §3): first a FRESH container read of the university: its stored-only on-demand run (read,
--     admit, validate, publish) through public.admin_ondemand_run_v1 as the request's actor: the reader container reads the bound stored pages
--     (fields_v1) with the current active mapping and rules, and the controller cycle admits through the governed writers. A fee for the same year
--     replaces the old one (the native fee writer annualises, so the basis is the same); the fee gate is kept (a module that is not active is held).
--     When the run has closed, its per-field result (s2081) gives read, filled, replaced, unchanged, failed and held by reason.
--   * intakes then: each intake row the fresh read wrote replaces a different date of the same intake (course, label, year, campus) or fills an empty
--     one, unless locked; the old row is set inactive and kept in the receipt; then security.intake_dates_apply_v1 fills empty dates of the chunk.
-- Settings (G2): admit_now.batch_courses, admit_now.tick_seconds, admit_now.read_check_seconds. Job (G1): rollup target admit-now, catalogued; no cron row.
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
   'security.admit_now_tick_v1 (rollup target admit-now)', now()),
  ('pipeline', 'admit_now.read_check_seconds', 'Admit now: seconds between looks at a fresh read',
   'How long a university waiting for its fresh container read (its on-demand run) waits before the admit-now target looks at it again.',
   'number', '60'::jsonb, 15, 3600, 'seconds', 3953, 'CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-16, Platform Admin 20 Dec 2026 14:33)', 'Admit now',
   'security.admit_now_chunk_v1 (rollup target admit-now)', now())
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
  phase text check (phase in ('links', 'read', 'intakes')),
  after_course uuid,
  next_check_at timestamptz,
  detail jsonb not null default '{}'::jsonb,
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
as $function$ select '{"read": 0, "filled": 0, "replaced": 0, "unchanged": 0, "failed": 0, "held": {}}'::jsonb $function$;

create or replace function security.admit_now_add_v1(a jsonb, b jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- CF-247 Throwaway-BasicAdmitNow: adds two per-field counts (filled, replaced, unchanged, failed, held by reason)
  select jsonb_build_object(
    'read', coalesce((a->>'read')::int, 0) + coalesce((b->>'read')::int, 0),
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

-- 5. the fresh read and its admission (UI-16; release 69 §2 and §3): the university's stored-only on-demand run (read, admit, validate, publish) through
--    public.admin_ondemand_run_v1 as the request's actor: the reader container reads its bound stored pages (fields_v1) with the current active
--    mapping and rules, and the controller cycle admits fees and intakes through the governed writers (a fee for the same year and basis replaces the
--    old one; the fee gate is kept: a module that is not active is held). When the run has closed, its per-field result (s2081) is taken: read,
--    filled (first fill), replaced (refreshed), unchanged, failed and held by reason; the intake rows it wrote go to the intake step below.
create or replace function security.admit_now_read_v1(p_unit uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): starts, then reads back, the fresh stored-only read of one unit's university
declare u pipeline.admit_now_units; q pipeline.ondemand_requests; v jsonb; v_claims text; v_sub text; v_role text; v_run uuid; v_fields jsonb; f text; x jsonb;
        o jsonb; v_cycle uuid; v_read bigint; v_rows uuid[] := '{}'; v_counts jsonb := '{}'::jsonb; v_receipts int := 0; v_refused text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit;
  if u.detail->>'read_request' is null then
    -- the run is the request's own: started as its actor, so the screen's rank and step rules apply (stored-only steps from Pipeline Operator)
    v_claims := current_setting('request.jwt.claims', true); v_sub := current_setting('request.jwt.claim.sub', true); v_role := current_setting('request.jwt.claim.role', true);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u.actor, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', coalesce(u.actor::text, ''), true);
    perform set_config('request.jwt.claim.role', 'authenticated', true);
    begin
      v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(u.provider_id)), array['read', 'admit', 'validate', 'publish'], 'run');
    exception when others then
      v := jsonb_build_object('error', left(sqlerrm, 200));
    end;
    perform set_config('request.jwt.claims', coalesce(v_claims, ''), true);
    perform set_config('request.jwt.claim.sub', coalesce(v_sub, ''), true);
    perform set_config('request.jwt.claim.role', coalesce(v_role, ''), true);
    v_refused := coalesce(v->>'error', (select x2->>'refused' from jsonb_array_elements(case when jsonb_typeof(v->'refused') = 'array' then v->'refused' else '[]'::jsonb end) x2
                                          where x2->>'provider_id' = u.provider_id::text limit 1));
    if v_refused is not null or v->>'request' is null then
      for f in select unnest(array['fees', 'intakes']) loop
        continue when not f = any (u.fields);
        v_counts := v_counts || jsonb_build_object(f, security.admit_now_hold_v1(security.admit_now_zero_v1(), 'READ_NOT_STARTED: ' || upper(coalesce(v_refused, 'no request'))));
      end loop;
      return jsonb_build_object('state', 'done', 'counts', v_counts, 'receipts', 0, 'detail', jsonb_build_object('read_refused', coalesce(v_refused, 'no request')));
    end if;
    return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('read_request', v->>'request', 'read_started_at', now()));
  end if;
  select * into q from pipeline.ondemand_requests r where r.id = (u.detail->>'read_request')::uuid;
  if q.id is null or q.state <> 'closed' then return jsonb_build_object('state', 'waiting'); end if;
  -- the run of this university (its own, or the one it joined)
  select r.id into v_run from pipeline.university_runs r
   where r.provider_id = u.provider_id and r.id = any (coalesce(q.run_ids, '{}'::uuid[]) || coalesce(q.joined_run_ids, '{}'::uuid[])) order by r.started_at desc limit 1;
  v_fields := case when v_run is not null then security.ondemand_run_fields_v1(v_run, q.preview->'route') end;
  if pg_input_is_valid((select r.stage_state->>'cycle' from pipeline.university_runs r where r.id = v_run), 'uuid') then
    v_cycle := (select (r.stage_state->>'cycle')::uuid from pipeline.university_runs r where r.id = v_run);
  end if;
  for f in select unnest(array['fees', 'intakes']) loop
    continue when not f = any (u.fields);
    o := coalesce(v_fields->f, jsonb_build_object('held_by_reason', jsonb_build_object('NOT_READ', null)));
    -- read: the items of this field's (or both fields') container jobs that came back with a result
    select coalesce(sum(rc.results_ok), 0) into v_read
      from pipeline.mdg_cycles y cross join lateral jsonb_array_elements_text(coalesce(y.jobs, '[]'::jsonb)) j(job)
      join pipeline.reader_job_receipts_v1 rc on rc.job_id::text = j.job
     where y.id = v_cycle and coalesce(y.job_domains->>j.job, 'both') in (f, 'both');
    x := jsonb_build_object('read', v_read, 'filled', case when f = 'fees' then coalesce((o->>'first_fill')::int, 0) else 0 end,
                            'replaced', case when f = 'fees' then coalesce((o->>'refreshed')::int, 0) else 0 end,
                            'unchanged', coalesce((o->>'unchanged')::int, 0), 'failed', coalesce((o->>'failed')::int, 0),
                            'held', coalesce(o->'held_by_reason', '{}'::jsonb));
    v_counts := v_counts || jsonb_build_object(f, x);
    if f = 'fees' then v_receipts := v_receipts + coalesce(jsonb_array_length(o->'receipts'), 0); end if;
    -- the intake rows the cycle wrote: filled or replacing a different date of the same intake in the intake step (counted there)
    if f = 'intakes' then
      v_rows := array(select split_part(r2->>'receipt_id', ':', 2)::uuid from jsonb_array_elements(coalesce(o->'receipts', '[]'::jsonb)) r2
                       where pg_input_is_valid(split_part(r2->>'receipt_id', ':', 2), 'uuid'));
    end if;
  end loop;
  return jsonb_build_object('state', 'done', 'counts', v_counts, 'receipts', v_receipts,
                            'detail', jsonb_build_object('read_run', v_run, 'read_cycle', v_cycle, 'read_closed_at', q.closed_at, 'intake_rows', to_jsonb(v_rows)));
end $function$;
comment on function security.admit_now_read_v1(uuid) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): the fresh stored-only read and governed admission of one university (an on-demand run as the request''s actor), then its per-field result; service only.';
revoke all on function security.admit_now_read_v1(uuid) from public, anon, authenticated;

-- 6. intakes for a chunk (release 69 §3): the intake rows the fresh read wrote replace a different date of the same intake (course, label, year, campus)
--    or fill an empty one, unless locked; the old row is kept in the receipt (set inactive, never deleted); then the intake dates writer fills empty dates
create or replace function security.admit_now_intakes_v1(p_provider uuid, p_courses uuid[], p_unit uuid, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): replacement of the same intake's different date, then security.intake_dates_apply_v1 for the chunk
declare v jsonb := security.admit_now_zero_v1(); v_res jsonb; h record; v_none int; n record; v_old jsonb; v_fence jsonb; v_held uuid[] := '{}'; v_receipts int := 0;
        v_rows uuid[]; v_courses uuid[]; v_dated int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select array(select (r #>> '{}')::uuid from jsonb_array_elements(coalesce(u.detail->'intake_rows', '[]'::jsonb)) r) into v_rows
    from pipeline.admit_now_units u where u.id = p_unit;
  v_courses := array(select distinct i.course_id from catalogue.course_intakes i where i.id = any (coalesce(v_rows, '{}'::uuid[])) and i.course_id = any (p_courses));
  if cardinality(v_courses) > 0 then
    v_fence := security.mdg_governed_begin_v1('admit_now:' || p_unit, v_courses, array['intakes'], null);
    perform security.mdg_present_v1(v_fence);
    -- a course is governed only when the fence claimed it; any other is held for the writer that holds it
    v_held := array(select c from unnest(v_courses) c where not c = any (array(select x::uuid from jsonb_array_elements_text(coalesce(v_fence->'claimed', '[]'::jsonb)) x)));
    for n in select i.* from catalogue.course_intakes i where i.id = any (v_rows) and i.course_id = any (v_courses) and i.status = 'active' order by i.course_id, i.start_date loop
      if n.course_id = any (v_held) then v := security.admit_now_hold_v1(v, 'HELD:FENCED'); continue; end if;
      select jsonb_agg(jsonb_build_object('intake_id', o.id, 'start_date', o.start_date, 'application_deadline', o.application_deadline, 'status', o.status,
                                          'evidence_id', o.evidence_id, 'source_intake_key', o.source_intake_key) order by o.id),
             count(*) filter (where o.start_date is not null)
        into v_old, v_dated
        from catalogue.course_intakes o
       where o.course_id = n.course_id and o.id <> n.id and o.status = 'active'
         and lower(btrim(o.intake_label)) = lower(btrim(n.intake_label)) and o.intake_year is not distinct from n.intake_year
         and o.campus_id is not distinct from n.campus_id and o.start_date is distinct from n.start_date;
      if v_old is not null then
        if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = n.course_id and m.field in ('intakes', 'all')) then
          v := security.admit_now_hold_v1(v, 'MANUAL_LOCK'); continue;
        end if;
        update catalogue.course_intakes o set status = 'inactive' where o.id in (select (z->>'intake_id')::uuid from jsonb_array_elements(v_old) z) and o.status = 'active';
      end if;
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('intakes', 'admit_now_intake_' || case when v_dated > 0 then 'replace' else 'fill' end, n.id::text,
              jsonb_build_object('contract', 'pilot_write_v1', 'by', 'admit_now', 'unit', p_unit, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                                 'write', case when v_dated > 0 then 'replace' else 'fill' end, 'row_id', n.id, 'course_id', n.course_id, 'provider_id', p_provider,
                                 'before', coalesce(v_old, '[]'::jsonb),
                                 'after', jsonb_build_object('intake_id', n.id, 'intake_label', n.intake_label, 'intake_year', n.intake_year, 'start_date', n.start_date,
                                                             'campus_id', n.campus_id, 'evidence_id', n.evidence_id),
                                 'evidence', jsonb_build_object('id', n.evidence_id), 'reversible', true,
                                 'reverse', jsonb_build_object('reactivate', coalesce(v_old, '[]'::jsonb), 'deactivate', n.id),
                                 'decision', 'COORD-S1 release 69 §3 (Platform Admin overwrite rule): the same intake''s proved date replaces a different one'), p_actor);
      v_receipts := v_receipts + 1;
      if v_dated > 0 then v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::int + 1));
      else v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1)); end if;
    end loop;
    perform security.mdg_governed_end_v1(v_fence, 'admit_now_intakes');
  end if;
  -- then the empty dates the intake dates writer can fill (the course's page and the university's calendar; a day is never inferred)
  v_res := security.intake_dates_apply_v1(null, p_courses);
  if not coalesce((v_res->>'enabled')::boolean, false) then
    v := security.admit_now_hold_v1(v, 'INTAKE_APPLY_SWITCHED_OFF', cardinality(p_courses));
  else
    v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + coalesce((v_res->>'filled')::int, 0)));
    v_receipts := v_receipts + coalesce((v_res->>'looked_at')::int, 0);
    for h in select x.key, x.value from jsonb_array_elements(coalesce(v_res->'by_provider', '[]'::jsonb)) p, jsonb_each_text(coalesce(p->'held_by_reason', '{}'::jsonb)) x loop
      v := security.admit_now_hold_v1(v, upper(h.key), h.value::int);
    end loop;
  end if;
  select count(*) into v_none from unnest(p_courses) x(id)
   where not exists (select 1 from catalogue.course_intakes i where i.course_id = x.id and i.status = 'active');
  if v_none > 0 then v := security.admit_now_hold_v1(v, 'NO_INTAKE_ROW', v_none); end if;
  return v || jsonb_build_object('receipts', v_receipts);
end $function$;
comment on function security.admit_now_intakes_v1(uuid, uuid[], uuid, uuid) is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): the fresh read''s intake rows replace a different date of the same intake or fill an empty one (old row inactive, kept in the receipt), then security.intake_dates_apply_v1 for the chunk; service only.';
revoke all on function security.admit_now_intakes_v1(uuid, uuid[], uuid, uuid) from public, anon, authenticated;

-- 7. one step of one university: a chunk of courses (links, intakes) in its own subtransaction, or a look at its fresh read (read)
create or replace function security.admit_now_phases_v1(p_fields text[])
returns text[] language sql immutable set search_path to ''
as $function$
  -- links first; a fresh read (and its governed admission) before fees and intakes; then the intake step
  select array(select p from unnest(array['links', 'read', 'intakes']) with ordinality a(p, i)
                where (p = 'links' and 'links' = any (p_fields)) or (p = 'read' and (p_fields && array['fees', 'intakes'])) or (p = 'intakes' and 'intakes' = any (p_fields))
                order by i)
$function$;
revoke all on function security.admit_now_phases_v1(text[]) from public, anon, authenticated;

create or replace function security.admit_now_chunk_v1(p_unit uuid, p_batch integer)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): the next step of one unit; a failed chunk is recorded, never undone
declare u pipeline.admit_now_units; v_courses uuid[]; v_next text; r jsonb; v_ok bigint; v_failed bigint; v_phases text[];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into u from pipeline.admit_now_units where id = p_unit and state = 'running' for update;
  if u.id is null then return jsonb_build_object('unit', p_unit, 'state', 'not_running'); end if;
  v_phases := security.admit_now_phases_v1(u.fields);
  if u.phase = 'read' then
    begin
      r := security.admit_now_read_v1(u.id);
    exception when others then
      r := jsonb_build_object('state', 'done', 'receipts', 0, 'error', left(sqlerrm, 300),
             'counts', (select jsonb_object_agg(f, jsonb_set(security.admit_now_zero_v1(), '{failed}', to_jsonb(u.courses))) from unnest(u.fields) f where f in ('fees', 'intakes')));
    end;
    if r->>'state' = 'waiting' then
      update pipeline.admit_now_units set detail = detail || coalesce(r->'detail', '{}'::jsonb),
             next_check_at = now() + make_interval(secs => security.pipeline_num_v1('admit_now.read_check_seconds', 60))
       where id = u.id;
      return jsonb_build_object('unit', u.id, 'phase', 'read', 'state', 'waiting');
    end if;
    update pipeline.admit_now_units
       set counts = counts || coalesce((select jsonb_object_agg(k.key, security.admit_now_add_v1(counts->k.key, k.value)) from jsonb_each(coalesce(r->'counts', '{}'::jsonb)) k), '{}'::jsonb),
           receipts = receipts + coalesce((r->>'receipts')::int, 0), detail = detail || coalesce(r->'detail', '{}'::jsonb), next_check_at = null,
           last_error = coalesce(r->>'error', last_error), chunks = chunks + 1,
           phase = (select p from unnest(v_phases) with ordinality a(p, i) where i > array_position(v_phases, 'read') order by i limit 1), after_course = null
     where id = u.id;
    select phase into v_next from pipeline.admit_now_units where id = u.id;
    if v_next is null then perform security.admit_now_finish_v1(u.id); end if;
    return jsonb_build_object('unit', u.id, 'phase', 'read', 'state', 'read', 'result', r);
  end if;
  v_courses := array(select c.id from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active'
                       and (u.course_ids is null or c.id = any (u.course_ids))
                       and (u.after_course is null or c.id > u.after_course) order by c.id limit greatest(p_batch, 1));
  if cardinality(v_courses) = 0 then
    v_next := (select p from unnest(v_phases) with ordinality a(p, i) where i > array_position(v_phases, u.phase) order by i limit 1);
    if v_next is not null then
      update pipeline.admit_now_units set phase = v_next, after_course = null where id = u.id;
      return jsonb_build_object('unit', u.id, 'phase', v_next);
    end if;
    perform security.admit_now_finish_v1(u.id);
    return jsonb_build_object('unit', u.id, 'state', 'finished');
  end if;
  begin
    r := case u.phase
           when 'links' then security.admit_now_links_v1(u.provider_id, v_courses, u.id, u.actor)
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
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): the next step of one university''s Admit now work (a chunk of courses in its own subtransaction, or a look at its fresh read); service only.';
revoke all on function security.admit_now_chunk_v1(uuid, integer) from public, anon, authenticated;

create or replace function security.admit_now_finish_v1(p_unit uuid)
returns void
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): a university whose writes all failed ends failed, never done
declare v_ok bigint; v_failed bigint;
begin
  select coalesce(sum((f.value->>'filled')::int + (f.value->>'replaced')::int + (f.value->>'unchanged')::int
                      + coalesce((select sum(h.value::int) from jsonb_each_text(f.value->'held') h), 0)), 0),
         coalesce(sum((f.value->>'failed')::int), 0)
    into v_ok, v_failed from pipeline.admit_now_units u, jsonb_each(u.counts) f where u.id = p_unit;
  update pipeline.admit_now_units set state = case when v_failed > 0 and v_ok = 0 then 'failed' else 'done' end, finished_at = now(), phase = null, next_check_at = null
   where id = p_unit and state = 'running';
end $function$;
revoke all on function security.admit_now_finish_v1(uuid) from public, anon, authenticated;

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

-- 9. the target: takes steps until admit_now.tick_seconds; a university waiting for its fresh read is looked at again after admit_now.read_check_seconds
create or replace function security.admit_now_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 Throwaway-BasicAdmitNow (TEMPORARY): rollup target admit-now (group B, every minute)
declare v_t0 timestamptz := clock_timestamp(); v_budget numeric := security.pipeline_num_v1('admit_now.tick_seconds', 40);
        v_batch integer := security.pipeline_num_v1('admit_now.batch_courses', 200)::int; v_id uuid; v_chunks int := 0; v_started int := 0; v_seen uuid[] := '{}'; r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if not exists (select 1 from pipeline.admit_now_units where state in ('queued', 'running')) then
    return jsonb_build_object('idle', true, 'settled', security.admit_now_settle_v1());
  end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.admit_now_tick')) then return jsonb_build_object('busy', true); end if;
  loop
    exit when extract(epoch from clock_timestamp() - v_t0) >= v_budget;
    -- a running university that is not waiting for its read (a waiting one is looked at once a run, when its check is due)
    select u.id into v_id from pipeline.admit_now_units u
     where u.state = 'running' and (u.next_check_at is null or u.next_check_at <= now()) and not u.id = any (v_seen)
     order by u.started_at, u.id limit 1;
    if v_id is null then
      update pipeline.admit_now_units u
         set state = 'running', started_at = now(), after_course = null, phase = (security.admit_now_phases_v1(u.fields))[1],
             courses = (select count(*) from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active'
                          and (u.course_ids is null or c.id = any (u.course_ids)))
       where u.id = (select q.id from pipeline.admit_now_units q
                      where q.state = 'queued' and not exists (select 1 from pipeline.admit_now_units x where x.provider_id = q.provider_id and x.state = 'running')
                      order by q.created_at, q.id limit 1 for update skip locked)
      returning u.id into v_id;
      exit when v_id is null;
      v_started := v_started + 1;
    end if;
    r := security.admit_now_chunk_v1(v_id, v_batch);
    if r->>'state' = 'waiting' then v_seen := v_seen || v_id; end if;
    v_chunks := v_chunks + 1;
    v_id := null;
  end loop;
  return jsonb_build_object('steps', v_chunks, 'started', v_started, 'waiting', cardinality(v_seen), 'settled', security.admit_now_settle_v1(),
                            'seconds', round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1));
end $function$;
comment on function security.admit_now_tick_v1() is
  'CF-247 Throwaway-BasicAdmitNow (TEMPORARY, retires at the UNTETHER-01 cutover): rollup target admit-now: takes Admit now steps for admit_now.tick_seconds (a university waiting for its fresh read is looked at when its check is due), then settles finished requests; returns at once when nothing is queued.';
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
select v.kind, v.name, 'L3 publish', 'Admission', v.purpose, 'retiring', '{}'::text[], 'ondemand-run API (Engine-OnDemandRunAPI)', 'Throwaway-BasicAdmitNow',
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
    ('function', 'security.admit_now_read_v1', 'The fresh read and governed admission of one university (an on-demand run), then its per-field result'),
    ('function', 'security.admit_now_intakes_v1', 'The same intake''s different date replaced or empty one filled, then the intake dates writer'),
    ('function', 'security.admit_now_phases_v1', 'The steps of a unit'),
    ('function', 'security.admit_now_finish_v1', 'Finishes a unit (failed when every write failed)'),
    ('setting', 'admit_now.read_check_seconds', 'Seconds between looks at a fresh read'),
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
  if (select count(*) from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key in ('admit_now.batch_courses', 'admit_now.tick_seconds', 'admit_now.read_check_seconds')) <> 3 then
    raise exception 'Throwaway-BasicAdmitNow read-back: settings missing';
  end if;
  if (select count(*) from pipeline.component_register where introduced_in = 'Throwaway-BasicAdmitNow' and status = 'retiring') <> 22 then
    raise exception 'Throwaway-BasicAdmitNow read-back: not registered as retiring';
  end if;
end $rb$;
