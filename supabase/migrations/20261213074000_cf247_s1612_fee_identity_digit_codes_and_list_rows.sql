-- CF-247 s1612 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 19:40 (1); D5, ruling C17): fee identity accepts digit codes and official list rows.
--   security.fee_source_identity_proof_v1 (the course_fees identity gate's proof by source authority):
--   (a) a CRICOS course code is 6 digits and a check character that is a letter or a digit (31 digit codes were refused as row_not_keyed_by_cricos);
--   (b) a row of a qualified, gated official fee list keyed by the course's own CRICOS code proves identity on its own (D5, ruling C17): the source is
--       the provider's own active provider_fee_schedule with an approved provider_current_tuition gate and a qualified international_fee
--       qualification. Until now such a row also needed the code on the course's bound page. About 430 list fees (Newcastle 241, Flinders 156,
--       ACU 32) were held for that.
--   Every other check is unchanged: the code must equal the course's code, the source must be the provider's, active and gated.
-- Replaces: security.fee_source_identity_proof_v1 (md5 36779854…), in place: two exact replacements, each found once.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $s1612$
declare d text; o text;
begin
  d := pg_get_functiondef('security.fee_source_identity_proof_v1(uuid,uuid,text,text)'::regprocedure);
  if md5(d) <> '367798549a4b8a4f199b5e265735dafb' then raise exception 's1612 pre-check: security.fee_source_identity_proof_v1'; end if;
  o := $o$if v_key_code !~ '^[0-9]{6}[A-Z]$' then$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1612: the code pattern was not found once'; end if;
  d := replace(d, o, $n$if v_key_code !~ '^[0-9]{6}[0-9A-Z]$' then /* s1612: the check character is a letter or a digit */$n$);
  o := $o$    return jsonb_build_object('proved', false, 'reason', 'source_not_approved');
  end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1612: the gate check was not found once'; end if;
  d := replace(d, o, o || $n$
  -- s1612 (D5, ruling C17): a row of a qualified, gated official fee list keyed by the course's own CRICOS code proves identity on its own
  if exists (select 1 from pipeline.sources s join pipeline.course_fact_source_qualifications q on q.source_id = s.id
              where s.id = p_source and s.source_type = 'provider_fee_schedule'
                and q.qualification_status = 'qualified' and 'international_fee' = any (q.admitted_domains)) then
    return jsonb_build_object('proved', true, 'reason', 'official_list_row_by_cricos', 'cricos', v_key_code);
  end if;$n$);
  execute d;
end $s1612$;

do $chk$ begin
  if position('official_list_row_by_cricos' in pg_get_functiondef('security.fee_source_identity_proof_v1(uuid,uuid,text,text)'::regprocedure)) = 0 then
    raise exception 's1612: the proof does not accept official list rows';
  end if;
end $chk$;
