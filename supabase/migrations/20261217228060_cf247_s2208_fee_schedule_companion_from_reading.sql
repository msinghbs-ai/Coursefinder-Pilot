-- CF-247 s2208 FeeSchedule-AudienceCompanion follow-up inside the approved names FeeSchedule-PublishOrder and FeeSchedule-RepeatedHeading (COORD-S1 release 288
-- section 3 (ii), 27 Dec 2026 10:24 AEDT; SS-Programme-Control 09:16; S1-Acceptance 10:17). Generic engine; no university, source, address, code, amount,
-- heading text or year in this file.
-- public.svc_fee_schedule_apply_verified_v1 (part 5 body, live md5 41171f1a, read 27 Dec 2026) with these changes only, each one exact replacement in
-- the live body, found exactly once:
--   (a) the companion copy is the one the reader checked: fee-schedule-etl puts its evidence id and sha-256 on every verified row
--       (companion_evidence_id, companion_sha256; one pair for the whole read). When the year context's first line is the registration's companion line,
--       or any row carries a companion, the apply cites that pair, never a fresh lookup of the registration. Refused before any write, by name:
--       AUDIENCE_COMPANION_NOT_FROM_READING (no pair, or more than one), AUDIENCE_COMPANION_CHANGED_SINCE_READ (the registration names another copy or
--       line now, or none), AUDIENCE_COMPANION_COPY_CHANGED (the held copy's sha-256 is not the one read); a copy no longer held raises
--       AUDIENCE_COMPANION_COPY_GONE as before;
--   (b) the evidence refresh receipt (evidence_refresh_v1) names the same companion copy, as the pilot_write_v1 receipt already does.
-- Everything else (the year-context test, the rules digest, binding, eligibility, the writer, the gate, the validator) is unchanged.
-- G3 untouched. Nothing dropped or deleted. No table, job or setting. No temporary objects. Spend: none.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 body (part 5, md5 41171f1a; same signature)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2207-fee-schedule-repeated-heading-contract.spec.mjs; rolled-back database test supabase/tests/s2208_fee_schedule_companion_from_reading.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definition

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '41171f1aa3fd206de2f7438c9684c20e' then
    raise exception 's2208 companion from reading: svc_fee_schedule_apply_verified_v1 is not the part 5 body'; end if;
end $pre$;

do $cr$
declare d text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
        o1 text := $o1$  v_companion jsonb;  -- CF-247 s2208
$o1$;
        n1 text := $n1$  v_companion jsonb;  -- CF-247 s2208
  v_comp_id text; v_comp_sha text;  -- CF-247 s2208 release 288 section 3 (ii): the companion copy the reader checked
$n1$;
        o2 text := $o2$  -- CF-247 s2208 FeeSchedule-AudienceCompanion (release 261 section 2): when the read proved the audience by the registration's companion line (the
  -- year context's first line is that line), every receipt cites the companion copy beside the list's own copy; it proves the audience only
  if reg.audience_companion is not null and split_part(p_year_context, E'\n', 1) = reg.audience_companion->>'quote' then
    select jsonb_build_object('evidence_id', e.id, 'quote', reg.audience_companion->>'quote', 'url', e.source_url, 'sha256', e.content_hash,
                              'storage_path', e.storage_path, 'proves', 'audience')
      into v_companion from pipeline.evidence_artifacts e where e.id = (reg.audience_companion->>'evidence_id')::uuid and e.valid_to is null;
    if v_companion is null then raise exception 'AUDIENCE_COMPANION_COPY_GONE: the companion copy named by the registration is not held' using errcode = '22023'; end if;
  end if;$o2$;
        n2 text := $n2$  -- CF-247 s2208 FeeSchedule-AudienceCompanion (release 261 section 2; release 288 section 3 (ii)): when the read proved the audience by the
  -- registration's companion line (the year context's first line is that line), or any row says it did, every row carries the companion copy the
  -- reader checked: its evidence id and sha-256, one pair for the whole read. That copy is cited, never a fresh lookup: it must still be the copy the
  -- registration names, still held, with the same bytes; otherwise nothing is written and the reason is named. It proves the audience only.
  if (reg.audience_companion is not null and split_part(p_year_context, E'\n', 1) = reg.audience_companion->>'quote')
     or exists (select from jsonb_array_elements(p_rows) x where x ? 'companion_evidence_id' or x ? 'companion_sha256') then
    select min(x->>'companion_evidence_id'), min(x->>'companion_sha256') into v_comp_id, v_comp_sha from jsonb_array_elements(p_rows) x
     having count(distinct x->>'companion_evidence_id') = 1 and count(distinct x->>'companion_sha256') = 1
        and count(x->>'companion_evidence_id') = count(*) and count(x->>'companion_sha256') = count(*);
    if v_comp_id is null or v_comp_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or coalesce(v_comp_sha, '') !~ '^[0-9a-f]{64}$' then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_NOT_FROM_READING');
    end if;
    if reg.audience_companion is null or lower(reg.audience_companion->>'evidence_id') is distinct from lower(v_comp_id)
       or split_part(p_year_context, E'\n', 1) is distinct from reg.audience_companion->>'quote' then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_CHANGED_SINCE_READ','companion_evidence_id',v_comp_id);
    end if;
    select jsonb_build_object('evidence_id', e.id, 'quote', reg.audience_companion->>'quote', 'url', e.source_url, 'sha256', e.content_hash,
                              'storage_path', e.storage_path, 'proves', 'audience', 'from', 'reading')
      into v_companion from pipeline.evidence_artifacts e where e.id = v_comp_id::uuid and e.valid_to is null;
    if v_companion is null then raise exception 'AUDIENCE_COMPANION_COPY_GONE: the companion copy named by the registration is not held' using errcode = '22023'; end if;
    if v_companion->>'sha256' is distinct from v_comp_sha then
      return jsonb_build_object('applied',0,'reason','AUDIENCE_COMPANION_COPY_CHANGED','companion_evidence_id',v_comp_id);
    end if;
  end if;$n2$;
        o3 text := $o3$        'evidence', jsonb_build_object('id', retained.id, 'sha256', p_sha256, 'url', reg.url, 'storage_path', retained.storage_path, 'read_back', 'object_present'))
        from moved m returning$o3$;
        n3 text := $n3$        'evidence', jsonb_build_object('id', retained.id, 'sha256', p_sha256, 'url', reg.url, 'storage_path', retained.storage_path, 'read_back', 'object_present'))
        || case when v_companion is not null then jsonb_build_object('audience_companion', v_companion) else '{}'::jsonb end  -- CF-247 s2208 release 288 section 3 (ii)
        from moved m returning$n3$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's2208 companion from reading: the declaration is not found exactly once'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's2208 companion from reading: the companion block is not found exactly once'; end if;
  if (length(d) - length(replace(d, o3, ''))) / length(o3) <> 1 then raise exception 's2208 companion from reading: the refresh receipt evidence is not found exactly once'; end if;
  execute replace(replace(replace(d, o1, n1), o2, n2), o3, n3);
end $cr$;

-- read-back
do $rb$
declare a text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
begin
  if security.pilot_write_validator_md5_v1() <> '1c92e4add6b3bc266114261881856a20' then raise exception 's2208 companion read-back: the validator md5 changed'; end if;
  if position('AUDIENCE_COMPANION_NOT_FROM_READING' in a) = 0 or position('AUDIENCE_COMPANION_CHANGED_SINCE_READ' in a) = 0
     or position('AUDIENCE_COMPANION_COPY_CHANGED' in a) = 0 or position('e.id = v_comp_id::uuid and e.valid_to is null' in a) = 0 then
    raise exception 's2208 companion read-back: the apply does not cite the companion copy the reader checked'; end if;
  if position('e.id = (reg.audience_companion->>''evidence_id'')::uuid' in a) > 0 then raise exception 's2208 companion read-back: the fresh lookup is still there'; end if;
  if (length(a) - length(replace(a, 'jsonb_build_object(''audience_companion'', v_companion)', ''))) / length('jsonb_build_object(''audience_companion'', v_companion)') <> 2 then
    raise exception 's2208 companion read-back: both receipts must name the companion'; end if;
  if position('replace(p_year_context,''_'','' '') ~ (''\m''||p_fee_year||''\M'')' in a) = 0 then raise exception 's2208 companion read-back: the part 5 year-context test is gone'; end if;
end $rb$;
