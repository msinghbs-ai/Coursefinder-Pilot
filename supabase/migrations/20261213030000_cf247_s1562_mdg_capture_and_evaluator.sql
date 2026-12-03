-- CF-247 s1562 and s1563 (S1-Build, 3 Dec 2026). v7.1 item 2, capture before cutover (Platform Admin direction 13:15 AEDT, Stage 1): one migration,
-- because the backfill (part B, s1563) needs the functions of part A and the pull request gate dry-runs each file on its own.
-- Replaces: security.mdg_fees_capture_trg_v1() (live md5 ab4da8fedadf338114274a8f410f8cbb); security.mdg_intakes_capture_trg_v1() (live md5 2526da43d4a751337e1e72d1b4e123b5).
-- Retires: fee completeness scope v2 (currency and basis inside the scope); marking on writes that change nothing material;
--          fee scope v1 and v2 ledger rows (part B: domain fees_v2_retired, inert, nothing deleted).
--
-- Stage 0 found (admin runsheet 13:40): the capture triggers mark on every update (a no-op write dirties the row, design §3.3.4); fee scope v2 puts
-- currency and basis in the scope although they are field bits, so a missing next-year fee has no ledger row; the settle function never computes
-- ready, locked or Layer 4 masks and nothing calls it. This part adds, without switching anything on:
--   1. capture only on a material change (fees: course, type, audience, year, amount, currency, basis, status; intakes: course, label, year, start,
--      deadline, status); fee scope v3 = {fee_type, audience, fee_year}, with amount, currency and basis as the field bits;
--   2. source events: a course page whose stored evidence changes marks that course's next-year international tuition and its intakes dirty (one bounded
--      upsert each, never a scan);
--   3. one computation of each domain's masks (security.mdg_fee_masks_v3, security.mdg_intake_masks_v1) and security.mdg_completeness_settle_v2, which also
--      sets ready, locked and Layer 4 masks under the same revision CAS (C04); settle v1 is unchanged;
--   4. security.mdg_evaluate_v1(domain, limit): a bounded evaluator over dirty rows (SKIP LOCKED), and security.mdg_backfill_v1(domain, after, limit):
--      a keyset backfill that inserts missing keys already evaluated and never overwrites an existing (newer) row.
-- No dispatcher route, cron, job or setting is switched on (maintenance pause 2d8fc3ee; activation not approved). The legacy selector is untouched.
-- Nothing dropped or deleted.

-- 1. fee scope v3
create or replace function security.mdg_fee_scope_v3(p_fee_type text, p_audience text, p_year integer) returns jsonb
language sql immutable set search_path = '' as $fn$
  select jsonb_build_object('v', 3, 'fee_type', p_fee_type, 'audience', p_audience, 'fee_year', p_year);
$fn$;
revoke all on function security.mdg_fee_scope_v3(text, text, integer) from public, anon, authenticated;
comment on function security.mdg_fee_scope_v3(text, text, integer) is 'CF-247 s1562: fee completeness scope v3 (fee type, audience, fee year); amount, currency and basis are the field bits.';

-- 2. masks, computed one way for the evaluator; the backfill computes the same set-based and the equality fixture compares them
create or replace function security.mdg_fee_masks_v3(p_course uuid, p_fee_type text, p_audience text, p_year integer)
returns table(known bigint, applicable bigint, verified bigint, fresh bigint, locked bigint, l4 bigint, next_fresh timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
declare c record; f record; v_now_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int;  -- fixed: the calendar year in Australia
begin
  select co.lifecycle_status, coalesce(co.open_to_international, false) intl into c from catalogue.courses co where co.id = p_course;
  known := 7; applicable := case when c.lifecycle_status = 'active' and (p_audience is distinct from 'international' or c.intl) then 7 else 0 end;
  select bool_or(x.amount is not null) a, bool_or(x.currency_code is not null) cur, bool_or(x.basis is not null) b into f
    from catalogue.course_fees x
   where x.course_id = p_course and x.fee_type is not distinct from p_fee_type and x.audience is not distinct from p_audience
     and x.fee_year is not distinct from p_year and coalesce(x.status, 'active') = 'active';
  verified := (case when f.a then 1 else 0 end) | (case when f.cur then 2 else 0 end) | (case when f.b then 4 else 0 end);
  fresh := case when p_year is not null and p_year >= v_now_year then verified else 0 end;
  next_fresh := case when p_year is not null and p_year >= v_now_year
                     then make_timestamptz(p_year + 1, 1, 1, 0, 0, 0, 'Australia/Melbourne') end;  -- fixed: the year roll-over in Australia
  locked := case when p_fee_type = 'provider_current_tuition' and exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = p_course
                                                                            and k.field in ('tuition', 'fees', 'all')) then 7 else 0 end;
  l4 := case when p_fee_type = 'provider_current_tuition' and exists (select 1 from pipeline.layer4_review_items r where r.entity_id = p_course and r.status = 'pending'
                                                                        and r.field_code in ('provider_current_tuition', 'provider_current_tuition_validation')) then 7 else 0 end;
  return next;
end $fn$;
revoke all on function security.mdg_fee_masks_v3(uuid, text, text, integer) from public, anon, authenticated;
comment on function security.mdg_fee_masks_v3(uuid, text, text, integer) is 'CF-247 s1562: fee completeness masks for one scope v3 key (bits: amount 1, currency 2, basis 4) from the canonical rows, locks and Layer 4.';

create or replace function security.mdg_intake_masks_v1(p_course uuid)
returns table(known bigint, applicable bigint, verified bigint, fresh bigint, locked bigint, l4 bigint, next_fresh timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
declare c record; v_today date := (now() at time zone 'Australia/Melbourne')::date; v_first date; v_label boolean;  -- fixed: the calendar day in Australia
begin
  select co.lifecycle_status, coalesce(co.open_to_international, false) intl into c from catalogue.courses co where co.id = p_course;
  known := 3; applicable := case when c.lifecycle_status = 'active' and c.intl then 3 else 0 end;
  select bool_or(i.intake_label is not null), min(i.start_date) filter (where i.start_date >= v_today) into v_label, v_first
    from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active';
  verified := (case when v_label then 1 else 0 end) | (case when v_first is not null then 2 else 0 end);
  fresh := verified;
  next_fresh := case when v_first is not null then make_timestamptz(extract(year from v_first)::int, extract(month from v_first)::int, extract(day from v_first)::int,
                                                                     0, 0, 0, 'Australia/Melbourne') + interval '1 day' end;  -- fixed: a start date passes at midnight after it
  locked := case when exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = p_course and k.field in ('intakes', 'all')) then 3 else 0 end;
  l4 := case when exists (select 1 from pipeline.layer4_review_items r where r.entity_id = p_course and r.status = 'pending' and r.field_code like '%intake%') then 3 else 0 end;
  return next;
end $fn$;
revoke all on function security.mdg_intake_masks_v1(uuid) from public, anon, authenticated;
comment on function security.mdg_intake_masks_v1(uuid) is 'CF-247 s1562: intake completeness masks for one course (bits: intake label 1, future start date 2) from the canonical rows, locks and Layer 4.';

-- 3. settle v2: same revision CAS as v1, and sets ready, locked and Layer 4 masks
create or replace function security.mdg_completeness_settle_v2(p_entity_type text, p_entity_id uuid, p_domain text, p_scope_key text, p_revision bigint,
  p_evaluated bigint, p_known bigint, p_applicable bigint, p_verified bigint, p_fresh bigint, p_locked bigint, p_l4 bigint, p_next_freshness_at timestamptz)
returns boolean language plpgsql security definer set search_path = '' as $fn$
declare v_n int;
begin
  update pipeline.entity_completeness e
     set applicability_known_mask = (e.applicability_known_mask & ~p_evaluated) | (p_known & p_evaluated),
         applicable_mask = (e.applicable_mask & ~p_evaluated) | (p_applicable & p_known & p_evaluated),
         verified_mask = (e.verified_mask & ~p_evaluated) | (p_verified & p_evaluated),
         partial_mask = e.partial_mask & ~(p_verified & p_evaluated),
         absence_verified_mask = e.absence_verified_mask & ~(p_verified & p_evaluated),
         fresh_mask = (e.fresh_mask & ~p_evaluated) | (p_fresh & p_verified & p_evaluated),
         locked_mask = (e.locked_mask & ~p_evaluated) | (p_locked & p_evaluated),
         l4_pending_mask = (e.l4_pending_mask & ~p_evaluated) | (p_l4 & p_evaluated),
         dirty_mask = e.dirty_mask & ~p_evaluated,
         ready_mask = (e.ready_mask & ~p_evaluated)
                      | (p_applicable & p_known & p_evaluated & ~p_verified & ~p_locked & ~p_l4 & ~e.source_blocked_mask & ~e.changes_unavailable_mask & ~(e.dirty_mask & ~p_evaluated)),
         last_evaluated_revision = p_revision,
         next_evaluate_at = case when e.dirty_mask & ~p_evaluated = 0 then null else e.next_evaluate_at end,
         next_freshness_at = p_next_freshness_at, updated_at = now()
   where e.entity_type = p_entity_type and e.entity_id = p_entity_id and e.domain = p_domain and e.scope_key = p_scope_key
     and e.revision = p_revision;  -- C04: a newer event keeps its dirty bits
  get diagnostics v_n = row_count;
  return v_n = 1;
end $fn$;
revoke all on function security.mdg_completeness_settle_v2(text, uuid, text, text, bigint, bigint, bigint, bigint, bigint, bigint, bigint, bigint, timestamptz) from public, anon, authenticated;
comment on function security.mdg_completeness_settle_v2(text, uuid, text, text, bigint, bigint, bigint, bigint, bigint, bigint, bigint, bigint, timestamptz) is
  'CF-247 s1562: settle one ledger key at the revision it evaluated (C04 CAS); also sets ready (applicable, not verified, not locked, not in Layer 4, not blocked), locked and Layer 4 masks.';

-- 4. evaluator: bounded, SKIP LOCKED, one settle per key at its own revision
create or replace function security.mdg_evaluate_v1(p_domain text, p_limit integer default 200)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare r record; m record; v_ok int := 0; v_lost int := 0; v_n int := 0;
begin
  if p_domain not in ('fees', 'intakes') then raise exception 'INVALID_INPUT: domain is fees or intakes' using errcode = '22023'; end if;
  for r in select e.entity_type, e.entity_id, e.domain, e.scope_key, e.scope_payload, e.revision, e.dirty_mask from pipeline.entity_completeness e
            where e.domain = p_domain and e.dirty_mask <> 0
            order by e.next_evaluate_at nulls last, e.entity_type, e.entity_id, e.scope_key
            limit greatest(1, least(coalesce(p_limit, 200), 1000)) for update skip locked loop  -- fixed: one call's ceiling
    if p_domain = 'fees' then
      select * into m from security.mdg_fee_masks_v3(r.entity_id, r.scope_payload->>'fee_type', r.scope_payload->>'audience', (r.scope_payload->>'fee_year')::int);
    else
      select * into m from security.mdg_intake_masks_v1(r.entity_id);
    end if;
    if security.mdg_completeness_settle_v2(r.entity_type, r.entity_id, r.domain, r.scope_key, r.revision, r.dirty_mask,
                                           m.known, m.applicable, m.verified, m.fresh, m.locked, m.l4, m.next_fresh) then v_ok := v_ok + 1; else v_lost := v_lost + 1; end if;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('domain', p_domain, 'examined', v_n, 'settled', v_ok, 'newer_event_kept', v_lost);
end $fn$;
revoke all on function security.mdg_evaluate_v1(text, integer) from public, anon, authenticated;
comment on function security.mdg_evaluate_v1(text, integer) is 'CF-247 s1562: evaluate up to a limit of dirty ledger keys of one domain (SKIP LOCKED) and settle each at its own revision; no dispatcher calls it until activation.';

-- 5. keyset backfill: inserts missing keys already evaluated (computed set-based, independently of the mask functions above, so the equality fixture
--    compares two computations); an existing key (a newer event) is never touched
create or replace function security.mdg_backfill_v1(p_domain text, p_after uuid, p_limit integer default 2000)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare v_courses uuid[]; v_now_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int;  -- fixed: the calendar year in Australia
        v_today date := (now() at time zone 'Australia/Melbourne')::date; v_n int; v_lim int := greatest(1, least(coalesce(p_limit, 2000), 10000));  -- fixed: one call's ceiling
begin
  if p_domain not in ('fees', 'intakes') then raise exception 'INVALID_INPUT: domain is fees or intakes' using errcode = '22023'; end if;
  select array_agg(c.id order by c.id) into v_courses
    from (select co.id from catalogue.courses co where co.lifecycle_status = 'active' and (p_after is null or co.id > p_after) order by co.id limit v_lim) c;
  if v_courses is null then return jsonb_build_object('domain', p_domain, 'inserted', 0, 'next_after', null, 'done', true); end if;
  if p_domain = 'fees' then
    -- every active fee scope of these courses, and the next-year international tuition target of each course open to international students
    with keys as (
      select distinct f.course_id, f.fee_type, f.audience, f.fee_year from catalogue.course_fees f
       where f.course_id = any (v_courses) and coalesce(f.status, 'active') = 'active'
      union
      select co.id, 'provider_current_tuition', 'international', v_now_year + 1 from catalogue.courses co
       where co.id = any (v_courses) and coalesce(co.open_to_international, false)),
    agg as (
      select f.course_id, f.fee_type, f.audience, f.fee_year, bool_or(f.amount is not null) a, bool_or(f.currency_code is not null) cur, bool_or(f.basis is not null) b
        from catalogue.course_fees f where f.course_id = any (v_courses) and coalesce(f.status, 'active') = 'active' group by 1, 2, 3, 4),
    m as (
      select k.course_id, k.fee_type, k.audience, k.fee_year, p.country_id, security.mdg_fee_scope_v3(k.fee_type, k.audience, k.fee_year) sc,
             (case when co.lifecycle_status = 'active' and (k.audience is distinct from 'international' or coalesce(co.open_to_international, false)) then 7 else 0 end)::bigint applicable,
             ((case when a.a then 1 else 0 end) | (case when a.cur then 2 else 0 end) | (case when a.b then 4 else 0 end))::bigint verified,
             (case when k.fee_type = 'provider_current_tuition' and exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = k.course_id
                                                                              and l.field in ('tuition', 'fees', 'all')) then 7 else 0 end)::bigint locked,
             (case when k.fee_type = 'provider_current_tuition' and exists (select 1 from pipeline.layer4_review_items r where r.entity_id = k.course_id and r.status = 'pending'
                                                                              and r.field_code in ('provider_current_tuition', 'provider_current_tuition_validation')) then 7 else 0 end)::bigint l4,
             case when k.fee_year is not null and k.fee_year >= v_now_year then make_timestamptz(k.fee_year + 1, 1, 1, 0, 0, 0, 'Australia/Melbourne') end next_fresh  -- fixed: the year roll-over in Australia
        from keys k join catalogue.courses co on co.id = k.course_id join catalogue.providers p on p.id = co.provider_id
        left join agg a on a.course_id = k.course_id and a.fee_type is not distinct from k.fee_type and a.audience is not distinct from k.audience
                       and a.fee_year is not distinct from k.fee_year)
    insert into pipeline.entity_completeness as e (entity_type, entity_id, domain, scope_key, scope_version, scope_payload, country_id, target_mask,
           applicability_known_mask, applicable_mask, verified_mask, fresh_mask, locked_mask, l4_pending_mask, dirty_mask, ready_mask,
           revision, input_generation, last_evaluated_revision, next_evaluate_at, next_freshness_at, last_event_ref)
    select 'course', m.course_id, 'fees', security.mdg_scope_key_v1(m.sc), 3, m.sc, m.country_id, 7,
           7, m.applicable, m.verified, case when m.fee_year is not null and m.fee_year >= v_now_year then m.verified else 0 end, m.locked, m.l4, 0,
           m.applicable & ~m.verified & ~m.locked & ~m.l4, 1, 1, 1, null, m.next_fresh, 'backfill:s1562'
      from m
    on conflict (entity_type, entity_id, domain, scope_key) do nothing;
  else
    with agg as (
      select i.course_id, bool_or(i.intake_label is not null) lab, min(i.start_date) filter (where i.start_date >= v_today) first_start
        from catalogue.course_intakes i where i.course_id = any (v_courses) and i.status = 'active' group by 1),
    m as (
      select co.id course_id, p.country_id,
             (case when co.lifecycle_status = 'active' and coalesce(co.open_to_international, false) then 3 else 0 end)::bigint applicable,
             ((case when a.lab then 1 else 0 end) | (case when a.first_start is not null then 2 else 0 end))::bigint verified,
             (case when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id and l.field in ('intakes', 'all')) then 3 else 0 end)::bigint locked,
             (case when exists (select 1 from pipeline.layer4_review_items r where r.entity_id = co.id and r.status = 'pending' and r.field_code like '%intake%') then 3 else 0 end)::bigint l4,
             case when a.first_start is not null then make_timestamptz(extract(year from a.first_start)::int, extract(month from a.first_start)::int,
                                                                        extract(day from a.first_start)::int, 0, 0, 0, 'Australia/Melbourne') + interval '1 day' end next_fresh  -- fixed: a start date passes at midnight after it
        from catalogue.courses co join catalogue.providers p on p.id = co.provider_id left join agg a on a.course_id = co.id
       where co.id = any (v_courses))
    insert into pipeline.entity_completeness as e (entity_type, entity_id, domain, scope_key, scope_version, scope_payload, country_id, target_mask,
           applicability_known_mask, applicable_mask, verified_mask, fresh_mask, locked_mask, l4_pending_mask, dirty_mask, ready_mask,
           revision, input_generation, last_evaluated_revision, next_evaluate_at, next_freshness_at, last_event_ref)
    select 'course', m.course_id, 'intakes', security.mdg_scope_key_v1(jsonb_build_object('v', 1, 'audience', 'international')), 1,
           jsonb_build_object('v', 1, 'audience', 'international'), m.country_id, 3,
           3, m.applicable, m.verified, m.verified, m.locked, m.l4, 0, m.applicable & ~m.verified & ~m.locked & ~m.l4, 1, 1, 1, null, m.next_fresh, 'backfill:s1562'
      from m
    on conflict (entity_type, entity_id, domain, scope_key) do nothing;
  end if;
  get diagnostics v_n = row_count;
  return jsonb_build_object('domain', p_domain, 'courses', cardinality(v_courses), 'inserted', v_n, 'next_after', v_courses[cardinality(v_courses)],
                            'done', cardinality(v_courses) < v_lim);
end $fn$;
revoke all on function security.mdg_backfill_v1(text, uuid, integer) from public, anon, authenticated;
comment on function security.mdg_backfill_v1(text, uuid, integer) is 'CF-247 s1562: keyset backfill of missing ledger keys for active courses after a cursor; inserts evaluated rows (set-based), never overwrites an existing key (a newer event).';

-- 6. capture only on a material change; fees in scope v3
do $ed$
declare d text; begin
  d := pg_get_functiondef('security.mdg_fees_capture_trg_v1()'::regprocedure);
  if position('s1562' in d) = 0 and md5(d) <> 'ab4da8fedadf338114274a8f410f8cbb' then raise exception 's1562 pre-check: mdg_fees_capture_trg_v1 is not the expected definition (md5 %)', md5(d); end if;
  d := pg_get_functiondef('security.mdg_intakes_capture_trg_v1()'::regprocedure);
  if position('s1562' in d) = 0 and md5(d) <> '2526da43d4a751337e1e72d1b4e123b5' then raise exception 's1562 pre-check: mdg_intakes_capture_trg_v1 is not the expected definition (md5 %)', md5(d); end if;
end $ed$;

create or replace function security.mdg_fees_capture_trg_v1() returns trigger
language plpgsql security definer set search_path = '' as $fn$
-- s1562: a write that changes nothing material marks nothing (design §3.3.4); scope v3 = fee type, audience, fee year
declare v_country uuid; v_course uuid := coalesce(new.course_id, old.course_id); v_scope jsonb;
begin
  if tg_op = 'UPDATE' and (old.course_id, old.fee_type, old.audience, old.fee_year, old.amount, old.currency_code, old.basis, coalesce(old.status, 'active'))
                          is not distinct from (new.course_id, new.fee_type, new.audience, new.fee_year, new.amount, new.currency_code, new.basis, coalesce(new.status, 'active')) then
    return null;
  end if;
  select p.country_id into v_country from catalogue.courses c join catalogue.providers p on p.id = c.provider_id where c.id = v_course;
  if tg_op in ('INSERT', 'UPDATE') then
    v_scope := security.mdg_fee_scope_v3(new.fee_type, new.audience, new.fee_year);
    perform security.mdg_completeness_mark_v1('course', new.course_id, 'fees', v_scope, v_country, 7, 7, 'course_fees:' || tg_op || ':' || new.id::text);
    update pipeline.entity_completeness e set scope_version = 3
     where e.entity_type = 'course' and e.entity_id = new.course_id and e.domain = 'fees' and e.scope_key = security.mdg_scope_key_v1(v_scope) and e.scope_version <> 3;
  end if;
  if tg_op = 'DELETE' or (tg_op = 'UPDATE' and (old.course_id, old.fee_type, old.audience, old.fee_year) is distinct from (new.course_id, new.fee_type, new.audience, new.fee_year)) then
    v_scope := security.mdg_fee_scope_v3(old.fee_type, old.audience, old.fee_year);
    perform security.mdg_completeness_mark_v1('course', old.course_id, 'fees', v_scope, v_country, 7, 7, 'course_fees:' || tg_op || ':' || old.id::text);
    update pipeline.entity_completeness e set scope_version = 3
     where e.entity_type = 'course' and e.entity_id = old.course_id and e.domain = 'fees' and e.scope_key = security.mdg_scope_key_v1(v_scope) and e.scope_version <> 3;
  end if;
  return null;
end $fn$;

create or replace function security.mdg_intakes_capture_trg_v1() returns trigger
language plpgsql security definer set search_path = '' as $fn$
-- s1562: a write that changes nothing material marks nothing (design §3.3.4)
declare v_course uuid := coalesce(new.course_id, old.course_id); v_country uuid;
begin
  if tg_op = 'UPDATE' and (old.course_id, old.intake_label, old.intake_year, old.start_date, old.application_deadline, old.status)
                          is not distinct from (new.course_id, new.intake_label, new.intake_year, new.start_date, new.application_deadline, new.status) then
    return null;
  end if;
  select p.country_id into v_country from catalogue.courses c join catalogue.providers p on p.id = c.provider_id where c.id = v_course;
  perform security.mdg_completeness_mark_v1('course', v_course, 'intakes', jsonb_build_object('v', 1, 'audience', 'international'), v_country, 3, 3,
                                            'course_intakes:' || tg_op || ':' || coalesce(new.id, old.id)::text);
  if tg_op = 'UPDATE' and old.course_id is distinct from new.course_id then
    perform security.mdg_completeness_mark_v1('course', old.course_id, 'intakes', jsonb_build_object('v', 1, 'audience', 'international'), v_country, 3, 3,
                                              'course_intakes:UPDATE:' || old.id::text);
  end if;
  return null;
end $fn$;

-- 7. source events: new stored evidence on a course page marks that course's next-year international tuition and its intakes (bounded: two upserts)
create or replace function security.mdg_source_capture_trg_v1() returns trigger
language plpgsql security definer set search_path = '' as $fn$
declare v_country uuid; v_next_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1;  -- fixed: the year roll-over in Australia
begin
  if new.evidence_id is null or new.evidence_id is not distinct from old.evidence_id or new.status <> 'bound' then return null; end if;
  select p.country_id into v_country from catalogue.courses c join catalogue.providers p on p.id = c.provider_id where c.id = new.course_id and c.lifecycle_status = 'active';
  if not found then return null; end if;
  perform security.mdg_completeness_mark_v1('course', new.course_id, 'fees', security.mdg_fee_scope_v3('provider_current_tuition', 'international', v_next_year),
                                            v_country, 7, 7, 'source:' || new.evidence_id::text);
  update pipeline.entity_completeness e set scope_version = 3
   where e.entity_type = 'course' and e.entity_id = new.course_id and e.domain = 'fees' and e.scope_version <> 3
     and e.scope_key = security.mdg_scope_key_v1(security.mdg_fee_scope_v3('provider_current_tuition', 'international', v_next_year));
  perform security.mdg_completeness_mark_v1('course', new.course_id, 'intakes', jsonb_build_object('v', 1, 'audience', 'international'), v_country, 3, 3,
                                            'source:' || new.evidence_id::text);
  return null;
end $fn$;
revoke all on function security.mdg_source_capture_trg_v1() from public, anon, authenticated;
comment on function security.mdg_source_capture_trg_v1() is 'CF-247 s1562: new stored evidence on a bound course page marks the course''s next-year international tuition and its intakes dirty (two bounded upserts).';
create or replace trigger coverage_course_pages_mdg_source after update of evidence_id on pipeline.coverage_course_pages
  for each row execute function security.mdg_source_capture_trg_v1();

do $post$
begin
  if position('s1562' in pg_get_functiondef('security.mdg_fees_capture_trg_v1()'::regprocedure)) = 0
     or position('s1562' in pg_get_functiondef('security.mdg_intakes_capture_trg_v1()'::regprocedure)) = 0 then
    raise exception 's1562 post-check: a capture trigger was not replaced';
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'coverage_course_pages_mdg_source' and tgrelid = 'pipeline.coverage_course_pages'::regclass) then
    raise exception 's1562 post-check: the source capture trigger is missing';
  end if;
  raise notice 's1562 post-check: fees capture md5 %, intakes capture md5 %', md5(pg_get_functiondef('security.mdg_fees_capture_trg_v1()'::regprocedure)),
    md5(pg_get_functiondef('security.mdg_intakes_capture_trg_v1()'::regprocedure));
end $post$;

-- PART B (s1563): ledger backfill. Event capture above is live before it (design §3.3.5); only missing keys are inserted.
-- B1. retire the fee scope v1/v2 rows
update pipeline.entity_completeness
   set domain = 'fees_v2_retired', dirty_mask = 0, ready_mask = 0, next_evaluate_at = null, next_freshness_at = null,
       provenance_ref = 'retired by s1562/s1563: fee scope v2 kept currency and basis in the scope (now field bits); replaced by scope v3', updated_at = now()
 where domain = 'fees' and scope_version < 3;

-- B2. keyset backfill of fees (5,000 courses a batch)
do $bf$
declare v_after uuid := null; r jsonb; v_total int := 0; v_batches int := 0;
begin
  loop
    r := security.mdg_backfill_v1('fees', v_after, 5000);
    v_total := v_total + coalesce((r->>'inserted')::int, 0); v_batches := v_batches + 1;
    exit when coalesce((r->>'done')::boolean, true);
    v_after := (r->>'next_after')::uuid;
    exit when v_batches > 50;  -- fixed: a safety stop well above the active course count / 5,000
  end loop;
  raise notice 's1563: fees backfill inserted % keys in % batches', v_total, v_batches;
end $bf$;

-- B3. intakes: recompute existing rows (set-based, at their own revision) and backfill missing courses
with m as (
  select co.id course_id,
         (case when co.lifecycle_status = 'active' and coalesce(co.open_to_international, false) then 3 else 0 end)::bigint applicable,
         ((case when a.lab then 1 else 0 end) | (case when a.first_start is not null then 2 else 0 end))::bigint verified,
         (case when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id and l.field in ('intakes', 'all')) then 3 else 0 end)::bigint locked,
         (case when exists (select 1 from pipeline.layer4_review_items r where r.entity_id = co.id and r.status = 'pending' and r.field_code like '%intake%') then 3 else 0 end)::bigint l4,
         case when a.first_start is not null then make_timestamptz(extract(year from a.first_start)::int, extract(month from a.first_start)::int,
                                                                    extract(day from a.first_start)::int, 0, 0, 0, 'Australia/Melbourne') + interval '1 day' end next_fresh  -- fixed: a start date passes at midnight after it
    from catalogue.courses co
    left join (select i.course_id, bool_or(i.intake_label is not null) lab,
                      min(i.start_date) filter (where i.start_date >= (now() at time zone 'Australia/Melbourne')::date) first_start  -- fixed: the calendar day in Australia
                 from catalogue.course_intakes i where i.status = 'active' group by 1) a on a.course_id = co.id)
update pipeline.entity_completeness e
   set applicability_known_mask = 3, applicable_mask = m.applicable, verified_mask = m.verified, fresh_mask = m.verified, partial_mask = 0, absence_verified_mask = 0,
       locked_mask = m.locked, l4_pending_mask = m.l4, dirty_mask = 0, ready_mask = m.applicable & ~m.verified & ~m.locked & ~m.l4,
       last_evaluated_revision = e.revision, next_evaluate_at = null, next_freshness_at = m.next_fresh, updated_at = now()
  from m
 where e.entity_type = 'course' and e.domain = 'intakes' and e.entity_id = m.course_id;

do $bi$
declare v_after uuid := null; r jsonb; v_total int := 0; v_batches int := 0;
begin
  loop
    r := security.mdg_backfill_v1('intakes', v_after, 10000);
    v_total := v_total + coalesce((r->>'inserted')::int, 0); v_batches := v_batches + 1;
    exit when coalesce((r->>'done')::boolean, true);
    v_after := (r->>'next_after')::uuid;
    exit when v_batches > 20;  -- fixed: a safety stop well above the active course count / 10,000
  end loop;
  raise notice 's1563: intakes backfill inserted % keys in % batches', v_total, v_batches;
end $bi$;

do $post$
declare v_fees int; v_targets int; v_intl int;
begin
  select count(*) into v_fees from pipeline.entity_completeness where domain = 'fees' and scope_version < 3;
  if v_fees > 0 then raise exception 's1563 post-check: % fee rows of scope v1/v2 remain in the fees domain', v_fees; end if;
  select count(*) into v_targets from pipeline.entity_completeness e where e.domain = 'fees' and e.scope_payload->>'fee_type' = 'provider_current_tuition'
     and e.scope_payload->>'audience' = 'international' and (e.scope_payload->>'fee_year')::int = extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1;
  select count(*) into v_intl from catalogue.courses c where c.lifecycle_status = 'active' and coalesce(c.open_to_international, false);
  if v_targets < v_intl then raise exception 's1563 post-check: % next-year tuition targets for % international courses', v_targets, v_intl; end if;
  raise notice 's1563 post-check: next-year targets %, international courses %', v_targets, v_intl;
end $post$;
