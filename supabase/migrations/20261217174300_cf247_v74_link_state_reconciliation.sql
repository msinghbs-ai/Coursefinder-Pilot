-- CF-247 Engine-V74-LinkStateReconciliation · PC-V74-PARALLEL-01 · slot 2
-- Approved by name for implementation and review-only PR (no deployment or live dry run).
-- Replaces: automatic no-page confirmation without a terminal current search; unguarded AI-match reopening; enrolment into a dormant legacy queue.
-- Retires: nothing. The legacy drivers remain inactive; do not revive them.
-- E1: one explicitly supplied course at a time, with the observed row revision and search state/timestamps.
-- E2: do not create orphan queue entries. The existing provider-scoped enrolment contract is idempotent
-- only if its existing drivers and component are independently active. The replacement D74 route remains
-- the integrator's responsibility. No data repair or function invocation at migration application.
-- Source: 9d7b9903d baseline schema + all subsequent migration references; prosrc checks below
-- are repo-derived prosrc bytes (not pg_get_functiondef headers), not asserted as live checksums.
-- L2: a missing definition or different body raises before any definition changes; each replacement
-- also requires exactly one occurrence of every anchor (zero or repeated = raise, never patch).

do $guard$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.no_page_propose_v1()'::regprocedure) is distinct from '585181fd3656bdf5f66eb205ae9db364'
     or (select md5(prosrc) from pg_proc where oid = 'security.no_page_reopen_match_trg_v1()'::regprocedure) is distinct from 'c95103b1bfe966b30e54ef00f09854e4'
     or (select md5(prosrc) from pg_proc where oid = 'security.course_link_search_enqueue_v1(uuid)'::regprocedure) is distinct from '04a613d3446a9cd6db0849db2c8e1ecb' then
    raise exception 'v74 link state: source definition drift; obtain current definitions and review';
  end if;
end $guard$;

-- E1: existing history is retained. Reopening is a state correction, never an admission or a request to fetch.
create or replace function security.v74_link_state_reconcile_v1(
  p_course uuid, p_expected_updated_at timestamptz, p_expected_search_state text,
  p_expected_queued_at timestamptz, p_expected_done_at timestamptz
) returns text language plpgsql security definer set search_path = '' as $fn$
declare
  n pipeline.course_no_page%rowtype;
  s pipeline.course_link_search%rowtype;
  why text;
begin
  if p_course is null or p_expected_updated_at is null then return 'INPUT_REVISION_REQUIRED'; end if;
  if p_expected_search_state is not null and p_expected_search_state not in ('queued', 'found') then
    return 'OUTSIDE_CONFLICT_SCOPE';
  end if;
  -- Reuse the entity mutex used by manual lock changes (s1564).
  perform security.mdg_entity_mutex_shared_v1('course', p_course);
  select * into n from pipeline.course_no_page x where x.course_id = p_course for update skip locked;
  if not found then return 'NO_CURRENT_ROW_OR_BUSY'; end if;
  if n.kind <> 'no_page' or n.state <> 'confirmed_auto' or n.review_item_id is not null then
    return 'PROTECTED_OR_ALREADY_RECONCILED';
  end if;
  if n.updated_at is distinct from p_expected_updated_at then return 'STALE_NO_PAGE_REVISION'; end if;
  perform security.mdg_entity_mutex_shared_v1('provider', n.provider_id);
  select * into s from pipeline.course_link_search x where x.course_id = p_course for share nowait;
  if s.state is distinct from p_expected_search_state
     or s.queued_at is distinct from p_expected_queued_at
     or s.done_at is distinct from p_expected_done_at
     or (s.course_id is not null and s.provider_id is distinct from n.provider_id) then
    return 'STALE_SEARCH_REVISION';
  end if;
  why := case s.state when 'queued' then 'SEARCH_PENDING'
                      when 'found' then 'CANDIDATE_IDENTITY_REQUIRED'
                      else 'SEARCH_STATE_UNKNOWN' end;
  -- Repeat the mutable protections in the write predicate. No provider or cohort values are embedded.
  update pipeline.course_no_page x
     set state = 'reopened', reopened_at = now(), reopened_reason = why, updated_at = now()
   where x.course_id = p_course and x.provider_id = n.provider_id
     and x.kind = 'no_page' and x.state = 'confirmed_auto' and x.review_item_id is null
     and x.updated_at = p_expected_updated_at
     and exists (select from catalogue.courses c join catalogue.providers p on p.id = c.provider_id
                  where c.id = x.course_id and c.provider_id = x.provider_id and c.lifecycle_status = 'active'
                    and p.lifecycle_status = 'active' and nullif(btrim(c.course_url), '') is null
                    and exists (select from catalogue.course_registrations cr where cr.course_id = c.id
                                 and cr.status = 'active' and (cr.valid_from is null or cr.valid_from <= current_date)
                                 and (cr.valid_to is null or cr.valid_to >= current_date)))
     and security.engine_pick_ok_v1(x.provider_id)
     and not security.course_held_v1(x.course_id)
     and not exists (select from security.provider_hidden_v1 h where h.provider_id = x.provider_id)
     and not exists (select from pipeline.manual_locks m
                      where ((m.entity = 'course' and m.entity_id = x.course_id)
                          or (m.entity = 'provider' and m.entity_id = x.provider_id))
                        and m.field in ('all', 'official_url', 'course_url', 'official_course_link', 'official_course_url', 'official_link'))
     and not exists (select from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = x.course_id
                       and i.field_code in ('official_course_url', 'official_course_link', 'no_page_first_run') and i.status = 'pending')
     and not exists (select from catalogue.course_links l where l.course_id = x.course_id
                       and l.link_type in ('official_course', 'official') and l.status = 'active')
     and not exists (select from pipeline.coverage_course_pages p where p.course_id = x.course_id and p.status = 'bound')
     and not exists (select from pipeline.course_link_search q where q.course_id = x.course_id
                      and (q.provider_id, q.state, q.queued_at, q.done_at)
                          is distinct from (x.provider_id, p_expected_search_state, p_expected_queued_at, p_expected_done_at))
     and (p_expected_search_state is null or exists (select from pipeline.course_link_search q where q.course_id = x.course_id));
  if not found then return 'CURRENT_PROTECTION_OR_CHANGED_INPUT'; end if;
  return why;
exception when lock_not_available then
  return 'CURRENT_ROW_BUSY';
end $fn$;
revoke all on function security.v74_link_state_reconcile_v1(uuid,timestamptz,text,timestamptz,timestamptz)
  from public, anon, authenticated, service_role;
comment on function security.v74_link_state_reconcile_v1(uuid,timestamptz,text,timestamptz,timestamptz) is
  'CF-247 v7.4 slot 2 E1: one current automatic no-page conflict, explicit observed revisions, no link, capture, enrolment or data admission. No caller is added.';

-- Prevent a new automatic no-page outcome from interpreting a pending, found, missing or failed search
-- as terminal absence. Keep the existing fresh inventory and consecutive AI-pass requirements as well.
-- Conjoint decisions remain on their original path, outside slot 2.
do $proposal$
declare d text := pg_get_functiondef('security.no_page_propose_v1()'::regprocedure);
  o text := $old$       and d.status = 'mapped' and d.mapped_at > now() - make_interval(days => security.pipeline_num_v1('bind.map_refresh_days', 30)::int)$old$;
  n text := $new$       and d.status = 'mapped' and d.mapped_at > now() - make_interval(days => security.pipeline_num_v1('bind.map_refresh_days', 30)::int)
       and (security.conjoint_shape_v1(c.canonical_title) or (
            security.engine_pick_ok_v1(c.provider_id)
            and exists (select from catalogue.providers p where p.id = c.provider_id and p.lifecycle_status = 'active')
            and exists (select from catalogue.course_registrations cr where cr.course_id = c.id
                         and cr.status = 'active' and (cr.valid_from is null or cr.valid_from <= current_date)
                         and (cr.valid_to is null or cr.valid_to >= current_date))
            and not exists (select from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c.id
                             and i.field_code in ('official_course_url', 'official_course_link', 'no_page_first_run') and i.status = 'pending')
            and nullif(btrim(c.course_url), '') is null
            and not exists (select from catalogue.course_links l where l.course_id = c.id
                             and l.link_type in ('official_course', 'official') and l.status = 'active')
            and not security.course_held_v1(c.id)
            and not exists (select from pipeline.manual_locks m
                             where ((m.entity = 'course' and m.entity_id = c.id) or
                                    (m.entity = 'provider' and m.entity_id = c.provider_id))
                               and m.field in ('all', 'official_url', 'course_url', 'official_course_link', 'official_course_url', 'official_link'))
            and exists (select from pipeline.course_link_search s
                          where s.course_id = c.id and s.provider_id = c.provider_id
                            and s.state = 'none' and s.done_at is not null and s.done_at >= d.mapped_at)))$new$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then
    raise exception 'v74 link state: no-page candidate anchor missing or repeated';
  end if;
  execute replace(d, o, n);
end $proposal$;

-- The AI match is a candidate, not an official link. Keep human/conjoint decisions intact;
-- only a fresh chosen candidate may reopen an automatic no-page row.
-- A negative match does not turn an unresolved search into current absence.
create or replace function security.no_page_reopen_match_trg_v1() returns trigger
language plpgsql security definer set search_path = '' as $fn$
begin
  if new.state not in ('chosen', 'none', 'no_candidates') or new.decided_at is null then return new; end if;
  perform security.mdg_entity_mutex_shared_v1('course', new.course_id);
  perform security.mdg_entity_mutex_shared_v1('provider', new.provider_id);
  if not security.engine_pick_ok_v1(new.provider_id) or security.course_held_v1(new.course_id)
     or exists (select from security.provider_hidden_v1 h where h.provider_id = new.provider_id)
     or exists (select from pipeline.manual_locks m
                 where ((m.entity = 'course' and m.entity_id = new.course_id) or
                        (m.entity = 'provider' and m.entity_id = new.provider_id))
                   and m.field in ('all', 'official_url', 'course_url', 'official_course_link', 'official_course_url', 'official_link'))
     or not exists (select from catalogue.courses c join catalogue.providers p on p.id = c.provider_id
                    where c.id = new.course_id and c.provider_id = new.provider_id and c.lifecycle_status = 'active'
                    and p.lifecycle_status = 'active' and nullif(btrim(c.course_url), '') is null
                    and exists (select from catalogue.course_registrations cr where cr.course_id = c.id
                                  and cr.status = 'active' and (cr.valid_from is null or cr.valid_from <= current_date)
                                  and (cr.valid_to is null or cr.valid_to >= current_date)))
     or exists (select from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = new.course_id
                   and i.field_code in ('official_course_url', 'official_course_link', 'no_page_first_run') and i.status = 'pending')
     or exists (select from catalogue.course_links l where l.course_id = new.course_id
                 and l.link_type in ('official_course', 'official') and l.status = 'active')
     or exists (select from pipeline.coverage_course_pages p where p.course_id = new.course_id and p.status = 'bound') then
    return new;
  end if;
  if new.state = 'chosen' and nullif(btrim(new.chosen_url), '') is not null then
    update pipeline.course_no_page x
       set state = 'reopened', reopened_at = now(), reopened_reason = 'CANDIDATE_IDENTITY_REQUIRED', updated_at = now()
     where x.course_id = new.course_id and x.provider_id = new.provider_id and x.kind = 'no_page'
       and x.state = 'confirmed_auto' and x.review_item_id is null
       and new.decided_at >= x.decided_at
       and not exists (select from catalogue.course_links l where l.course_id = x.course_id
                        and l.link_type in ('official_course', 'official') and l.status = 'active');
  elsif new.state in ('none', 'no_candidates') then
    -- Leave existing evidence/decision intact; only the consistent negative can refresh the inventory marker.
    update pipeline.course_no_page x set inventory_at = new.decided_at, updated_at = now()
     where x.course_id = new.course_id and x.provider_id = new.provider_id and x.kind = 'no_page'
       and x.state = 'confirmed_auto' and x.review_item_id is null
       and new.decided_at > coalesce(x.inventory_at, x.decided_at)
       and exists (select from pipeline.course_link_search s where s.course_id = x.course_id
                    and s.provider_id = x.provider_id and s.state = 'none' and s.done_at >= new.decided_at);
  end if;
  return new;
end $fn$;

-- E2: the legacy enqueue API may not manufacture work for retired/inactive drivers.
-- No driver is enabled. No caller is added. If the previous route is independently active and
-- catalogued as active, restrict the old provider-scoped insert to currently missing, unprotected keys;
-- retain the existing unique-key ON CONFLICT DO NOTHING and bound it by the existing search cap.
-- The old driver's pre-existing code-shape predicate stays unchanged; this does not add a new
-- international consumer, expand the legacy driver, or replace the current D74 route.
do $enqueue$
declare d text := pg_get_functiondef('security.course_link_search_enqueue_v1(uuid)'::regprocedure);
  o text := $old$begin
  insert into pipeline.course_link_search(course_id, provider_id)$old$;
  n text := $new$begin
  if p_provider_id is null or not security.engine_pick_ok_v1(p_provider_id)
     or not exists (select from catalogue.providers p where p.id = p_provider_id and p.lifecycle_status = 'active')
     or not exists (select from pipeline.course_link_search_settings s
                     join cron.job j on j.jobname = case s.send_via when 'worker' then 'course-link-search-worker' else 'course-link-search' end and j.active
                     join pipeline.component_register r on r.kind = 'job' and r.name = j.jobname and r.status = 'active'
                    where s.id = 1 and s.enabled)
     or exists (select from pipeline.component_register r where r.kind = 'job' and r.name in ('course-link-search', 'course-link-search-worker') and r.status <> 'active') then
    return 0;  -- no currently consumed legacy route; never revive it here
  end if;
  insert into pipeline.course_link_search(course_id, provider_id)$new$;
  o2 text := $old$     and (p.course_id is null or p.status = 'mismatch' or (p.status = 'ambiguous' and p.read_status is not null))
  on conflict (course_id) do nothing;$old$;
  n2 text := $new$     and (p.course_id is null or p.status = 'mismatch' or (p.status = 'ambiguous' and p.read_status is not null))
     and nullif(btrim(c.course_url), '') is null
     -- L1: use the configured course-register identity for the provider's country, not a named scheme.
     -- A matching code alone is not identity. Require the same current source/scheme on both sides;
     -- if an activated source induction exists, it must agree. Missing or ambiguous identity holds.
     and 1 = (select count(distinct (cr.source_id, rs.scheme))
                from catalogue.course_registrations cr
                join catalogue.providers pv on pv.id = c.provider_id and pv.lifecycle_status = 'active'
                join ref.countries country on country.id = pv.country_id
                join pipeline.sources src on src.id = cr.source_id and src.status = 'active'
                     and src.country_id = pv.country_id and (src.provider_id is null or src.provider_id = pv.id)
                join ref.registration_schemes rs on rs.scheme = lower(btrim(cr.scheme))
                     and rs.kind = 'course_registration' and rs.country_code = country.iso_alpha2 and rs.status = 'active'
                join catalogue.provider_registrations pr on pr.provider_id = pv.id and pr.source_id = src.id
                     and lower(btrim(pr.registration_scheme)) = rs.scheme and pr.status = 'active'
                     and (pr.valid_from is null or pr.valid_from <= current_date)
                     and (pr.valid_to is null or pr.valid_to >= current_date)
               where cr.course_id = c.id and cr.country_id = pv.country_id
                 and nullif(btrim(cr.registration_code), '') is not null
                 and upper(btrim(cr.registration_code)) = upper(btrim(c.course_code))
                 and cr.status = 'active' and (cr.valid_from is null or cr.valid_from <= current_date)
                 and (cr.valid_to is null or cr.valid_to >= current_date)
                 and not exists (select from pipeline.layer1_source_inductions si
                                  where si.source_id = src.id and si.status = 'activated'
                                    and (si.country_code is distinct from country.iso_alpha2::text
                                      or lower(btrim(si.payload->>'scheme')) is distinct from rs.scheme
                                      or si.payload->>'scheme_kind' is distinct from rs.kind)))
     and not exists (select from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c.id
                      and i.field_code in ('official_course_url', 'official_course_link', 'no_page_first_run') and i.status = 'pending')
     and not exists (select from security.provider_hidden_v1 h where h.provider_id = c.provider_id)
     and not exists (select from pipeline.course_link_search q where q.course_id = c.id)
     and not exists (select from catalogue.course_links l where l.course_id = c.id
                      and l.link_type in ('official_course', 'official') and l.status = 'active')
     and not exists (select from pipeline.course_no_page x where x.course_id = c.id and x.state <> 'reopened')
     and not exists (select from pipeline.manual_locks m
                      where ((m.entity = 'course' and m.entity_id = c.id) or
                             (m.entity = 'provider' and m.entity_id = c.provider_id))
                        and m.field in ('all', 'official_url', 'course_url', 'official_course_link', 'official_course_url', 'official_link'))
     and security.search_stop_gate_v1(c.provider_id, c.id, null, false) is null
   order by c.id
   limit greatest(0, security.pipeline_num_v1('search.daily_picked_cap', 100)::int)
  on conflict (course_id) do nothing;$new$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1
     or (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then
    raise exception 'v74 link state: legacy enrolment anchor missing or repeated';
  end if;
  execute replace(replace(d, o, n), o2, n2);
end $enqueue$;
