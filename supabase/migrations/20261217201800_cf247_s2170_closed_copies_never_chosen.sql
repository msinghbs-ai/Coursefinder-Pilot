-- CF-247 s2170 (COORD-S1 release 160 P0, with release 163 §5 and release 161 §2 inside it; Platform Admin approval 20 Dec 2026, "Two-day marathon"):
-- a stored copy closed under the release 105 B2 and B5 retention rules (valid_to set) is never chosen by the evidence refresh or by the fee work repair.
--   * Gap (read live 24 Dec 2026 19:25 AEDT). security.svc_fee_schedule_apply_verified_v1 (s2169) moves a fee row's evidence_id onto the copy the caller
--     names (retained) when it reads back and is in the registration's form; it does not look at valid_to, so a closed copy can be chosen.
--     security.brain_fee_schedule_step_v1 (s2169) re-pairs a fee work row at the year read to the newest readable copy of the registered address in the
--     registration's form; that selection does not look at valid_to either, and a work row paired with a closed copy is not treated as a fault.
--     4,929 stored copies are closed today; release 160 §3 will close the copies stored from a cross-host redirect to a host whose robots disallows
--     the platform, so evidence must not move onto any of them.
--   * Fix (two in-place edits, each anchored on one line of the live definition):
--       - svc_fee_schedule_apply_verified_v1: a closed retained copy is refused for the refresh with EVIDENCE_CLOSED (first reason after the read-back);
--         nothing moves, the rows it would write are unchanged (the write itself is outside this change).
--       - brain_fee_schedule_step_v1: the newer copy chosen by fee_work_repair_v1 must be open (valid_to is null), and a work row paired with a closed
--         copy is a pair fault (EVIDENCE_CLOSED), so it re-pairs to the newest open readable copy, or stays as it is when there is none.
--   * Live definitions edited (read 24 Dec 2026 19:25 AEDT; the migration stops if either differs):
--       public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)   definition md5 93571be45e60574c300090584ade60b3
--       security.brain_fee_schedule_step_v1(bigint,text)                                    definition md5 044db540253769667352764b21299244
-- The robots half of release 160 is edge ondemand-crawl v1.14.0 (same PR): no database object.
-- No catalogue value: no university, address, course code, amount, date or year in this file. G3 untouched (no consumer function or relation is
-- edited; no value changes). Nothing dropped or deleted. No table, job, schedule or setting.
-- Replaces: public.svc_fee_schedule_apply_verified_v1 (md5 93571be4…), security.brain_fee_schedule_step_v1 (md5 044db540…), in place
-- Retires: the evidence refresh and fee work repair choosing a closed copy
-- Guards: tests/uat/cf-247-s2170-capture-landing-host-robots-contract.spec.mjs; rolled-back database test supabase/tests/s2170_closed_copies_never_chosen.sql

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure)) <> '93571be45e60574c300090584ade60b3' then
    raise exception 's2170 pre-flight: public.svc_fee_schedule_apply_verified_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure)) <> '044db540253769667352764b21299244' then
    raise exception 's2170 pre-flight: security.brain_fee_schedule_step_v1 differs from the definition read'; end if;
end $pre$;

do $a$
declare d text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure); o text;
begin
  o := $o$    case when not security.fee_schedule_copy_form_ok_v1(reg.format, retained.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end,$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2170: refresh form line not found once'; end if;
  d := replace(d, o, $n$    case when retained.valid_to is not null then 'EVIDENCE_CLOSED' end,  -- CF-247 s2170 (release 163 §5): a closed copy is never chosen
    case when not security.fee_schedule_copy_form_ok_v1(reg.format, retained.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end,$n$);
  execute d;
end $a$;

do $s$
declare d text := pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure); o text;
begin
  o := $o$      case when not security.fee_schedule_copy_form_ok_v1(reg.format, v_paired.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2170: pair fault line not found once'; end if;
  d := replace(d, o, $n$      case when not security.fee_schedule_copy_form_ok_v1(reg.format, v_paired.mime_type) then 'EVIDENCE_FORM_NOT_REGISTERED' end,
      case when v_paired.valid_to is not null then 'EVIDENCE_CLOSED' end);  -- CF-247 s2170 (release 163 §5): a work row on a closed copy re-pairs$n$);
  o := $o$      and security.fee_schedule_copy_form_ok_v1(reg.format, e.mime_type) and security.evidence_object_readback_v1(e.id) is null$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2170: repair selection line not found once'; end if;
  d := replace(d, o, $n$      and security.fee_schedule_copy_form_ok_v1(reg.format, e.mime_type) and security.evidence_object_readback_v1(e.id) is null
      and e.valid_to is null  -- CF-247 s2170 (release 163 §5): a closed copy is never chosen$n$);
  execute d;
end $s$;

-- read back: both edits present once, nothing else changed in length beyond them
do $rb$
declare a text := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
        s text := pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure);
begin
  if (length(a) - length(replace(a, 'then ''EVIDENCE_CLOSED'' end', ''))) / length('then ''EVIDENCE_CLOSED'' end') <> 1 then raise exception 's2170 read-back: apply'; end if;
  if (length(s) - length(replace(s, 'then ''EVIDENCE_CLOSED'' end', ''))) / length('then ''EVIDENCE_CLOSED'' end') <> 1
     or position('and e.valid_to is null  -- CF-247 s2170' in s) = 0 then raise exception 's2170 read-back: step'; end if;
end $rb$;
