-- Guards: CF-247 s2208 FeeSchedule-AudienceCompanion, release 288 section 3 (ii) (inside the approved names FeeSchedule-PublishOrder and
-- FeeSchedule-RepeatedHeading): the verified apply cites the companion copy the reader checked, never a fresh lookup. Rolled back. No university,
-- source, row id, address, code or amount is written here: the fixture is an active fee list whose exact qualification is on record, found by query;
-- inside this transaction it is given a companion (another held copy) so the companion path is reached. Every call stops before a write.
--   (A) the year context's first line is the companion line and the rows carry no companion: AUDIENCE_COMPANION_NOT_FROM_READING;
--   (B) rows carry two different companions: AUDIENCE_COMPANION_NOT_FROM_READING;
--   (C) rows carry another copy than the registration names now: AUDIENCE_COMPANION_CHANGED_SINCE_READ;
--   (D) rows carry the named copy with another sha-256: AUDIENCE_COMPANION_COPY_CHANGED;
--   (E) rows carry the named copy and its sha-256: the companion check passes (the call goes on to the next check, no companion reason);
--   (F) the registration names no companion now but the rows carry one: AUDIENCE_COMPANION_CHANGED_SINCE_READ;
--   (G) no companion anywhere: unchanged (no companion reason);
--   (H) the named copy is no longer held (closed): AUDIENCE_COMPANION_COPY_GONE is raised, as before.
do $t$
declare fx record; comp record; other record; d text; r jsonb; yc text; quote text := 'International students pay the fees in this list.';
        rowj jsonb; companion_reasons text[] := array['AUDIENCE_COMPANION_NOT_FROM_READING','AUDIENCE_COMPANION_CHANGED_SINCE_READ','AUDIENCE_COMPANION_COPY_CHANGED'];
        seen text[] := '{}';
begin
  select g.schedule_key, g.provider_cricos, g.fee_year, s.provider_id, (q.metadata->>'evidence_id')::uuid ev, q.metadata->>'sha256' sha into fx
    from pipeline.fee_schedule_registrations g
    join pipeline.sources s on s.url = g.url and s.source_type = 'provider_fee_schedule' and s.status = 'active'
    join pipeline.course_fact_source_qualifications q on q.source_id = s.id and q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains)
     and q.metadata->>'schedule_key' = g.schedule_key
    join pipeline.evidence_artifacts e on e.id = (q.metadata->>'evidence_id')::uuid and e.content_hash = q.metadata->>'sha256' and e.source_url = g.url
   where g.state = 'active' and not g.capture_only and not coalesce(g.authorised_scope_required, false) and g.basis in ('annual', 'indicative_annual')
     and g.audience_companion is null
   order by g.schedule_key limit 1;
  if fx.schedule_key is null then raise exception 's2208 fixture: no active fee list with its exact qualification on record'; end if;
  select e.id, e.content_hash into comp from pipeline.evidence_artifacts e
   where e.valid_to is null and e.content_hash ~ '^[0-9a-f]{64}$' and e.id <> fx.ev order by e.created_at desc limit 1;
  select e.id, e.content_hash into other from pipeline.evidence_artifacts e
   where e.valid_to is null and e.content_hash ~ '^[0-9a-f]{64}$' and e.id not in (fx.ev, comp.id) order by e.created_at desc limit 1;
  d := security.fee_schedule_rules_digest_v1(fx.provider_id);
  yc := quote || E'\nTuition fees ' || fx.fee_year;
  rowj := jsonb_build_object('course_cricos', '000000A', 'amount', 1, 'quote', 'x', 'rules_digest', d);
  update pipeline.fee_schedule_registrations set audience_companion = jsonb_build_object('evidence_id', comp.id, 'quote', quote, 'reason', 's2208 test')
   where schedule_key = fx.schedule_key;

  -- (A)
  r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, yc, jsonb_build_array(rowj));
  if r->>'reason' is distinct from 'AUDIENCE_COMPANION_NOT_FROM_READING' then raise exception 's2208 (A): %', r; end if;
  seen := seen || ('A:' || (r->>'reason'));
  -- (B)
  r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, yc, jsonb_build_array(
         rowj || jsonb_build_object('companion_evidence_id', comp.id, 'companion_sha256', comp.content_hash),
         rowj || jsonb_build_object('course_cricos', '000000B', 'companion_evidence_id', other.id, 'companion_sha256', other.content_hash)));
  if r->>'reason' is distinct from 'AUDIENCE_COMPANION_NOT_FROM_READING' then raise exception 's2208 (B): %', r; end if;
  seen := seen || ('B:' || (r->>'reason'));
  -- (C)
  r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, yc, jsonb_build_array(
         rowj || jsonb_build_object('companion_evidence_id', other.id, 'companion_sha256', other.content_hash)));
  if r->>'reason' is distinct from 'AUDIENCE_COMPANION_CHANGED_SINCE_READ' then raise exception 's2208 (C): %', r; end if;
  seen := seen || ('C:' || (r->>'reason'));
  -- (D)
  r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, yc, jsonb_build_array(
         rowj || jsonb_build_object('companion_evidence_id', comp.id, 'companion_sha256', repeat('0', 64))));
  if r->>'reason' is distinct from 'AUDIENCE_COMPANION_COPY_CHANGED' then raise exception 's2208 (D): %', r; end if;
  seen := seen || ('D:' || (r->>'reason'));
  -- (E)
  r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, yc, jsonb_build_array(
         rowj || jsonb_build_object('companion_evidence_id', comp.id, 'companion_sha256', comp.content_hash)));
  if coalesce(r->>'reason', '') = any (companion_reasons) or coalesce((r->>'applied')::int, 0) <> 0 then raise exception 's2208 (E): %', r; end if;
  seen := seen || ('E:' || coalesce(r->>'reason', 'none'));
  -- (H) the named copy closed inside this transaction
  update pipeline.evidence_artifacts set valid_to = now() where id = comp.id;
  begin
    r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, yc, jsonb_build_array(
           rowj || jsonb_build_object('companion_evidence_id', comp.id, 'companion_sha256', comp.content_hash)));
    raise exception 's2208 (H): a closed companion copy was not refused: %', r;
  exception when sqlstate '22023' then
    if sqlerrm not like 'AUDIENCE_COMPANION_COPY_GONE:%' then raise; end if;
    seen := seen || 'H:AUDIENCE_COMPANION_COPY_GONE'::text;
  end;
  -- (F)
  update pipeline.fee_schedule_registrations set audience_companion = null where schedule_key = fx.schedule_key;
  r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, yc, jsonb_build_array(
         rowj || jsonb_build_object('companion_evidence_id', comp.id, 'companion_sha256', comp.content_hash)));
  if r->>'reason' is distinct from 'AUDIENCE_COMPANION_CHANGED_SINCE_READ' then raise exception 's2208 (F): %', r; end if;
  seen := seen || ('F:' || (r->>'reason'));
  -- (G)
  r := public.svc_fee_schedule_apply_verified_v1(fx.provider_cricos, fx.fee_year, fx.schedule_key, fx.ev, fx.sha, 'International tuition fees ' || fx.fee_year,
         jsonb_build_array(rowj));
  if coalesce(r->>'reason', '') = any (companion_reasons) or coalesce((r->>'applied')::int, 0) <> 0 then raise exception 's2208 (G): %', r; end if;
  seen := seen || ('G:' || coalesce(r->>'reason', 'none'));

  raise exception 'CF-DBTEST-PASSED s2208 companion from reading: %', seen;
end $t$;
