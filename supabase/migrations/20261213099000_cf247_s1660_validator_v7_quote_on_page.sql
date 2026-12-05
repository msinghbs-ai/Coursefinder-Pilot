-- CF-247 s1660 (S2-Dev-C, 5 Dec 2026; COORD-20261205-181; C58): write validator v7: AER policy rows get a machine check.
-- Renumbered from s1652 / 20261213098500 to s1660 / 20261213099000 (COORD-20261206-185: S2-Build holds s1652; S2-Dev-C uses s1660 to s1669).
--   The aer_policy_row_write receipts (977 on 5 Dec 23:50) write rows of catalogue.course_entry_requirements read from a university policy page
--   (C67). That target's machine check is review_item_decided, and these rows have no Layer 4 item, so every one stops at
--   machine_check_unavailable. COORD-181: the check for them is that the quote is on the stored page and the row equals the receipt's after value.
--   (a) pipeline.pilot_write_validator_targets gains quote_proof_actions (new column): actions whose rows are proven by their own quote.
--       catalogue.course_entry_requirements names aer_policy_row_write and d40_entry_row_value_from_quote.
--   (b) security.pilot_write_validate_v1: for such a receipt the machine check reads the latest page_text_v1 reading (status ok) of the row's own
--       evidence_id and looks for the row's quote in it, whitespace and case normalised:
--       found -> checks.machine_check quote_on_stored_page (passes); the row's quote empty -> cannot_validate machine_check_unavailable (missing
--       quote); no page text for that evidence -> cannot_validate machine_check_unavailable (page_text_missing); not found in a truncated text ->
--       cannot_validate (page_text_truncated); not found in the whole text -> invalid machine_check_failed (quote_not_on_page).
--       Every other C58 check is unchanged (the row equals the receipt's after; evidence with its sha256; source; course; refresh and read-back).
--       Measured before release: all 977 rows' quotes are found in the page text of their own evidence (6 pages).
--   The validator md5 changes, so qualification 6 (md5 2e9316fc) stops counting and the standing jobs pause (R5) until the qualification run
--   that follows the deploy passes. validator.recovery_writes and validator.unattended_writes stay 0.
-- Replaces: security.pilot_write_validate_v1 as shipped by s1649 (md5 1a993d51d4504ce865478327d1a3900a) and the version label of
--           security.pilot_write_validator_qualify_v1 as shipped by s1649 (md5 5ce47bf3269d4a5d6e7429af2788ad33), in place by exact replacements,
--           each found once (same signatures, owner and grants).
-- Retires: the Layer 4 decision as the only machine check for AER policy rows.
-- One nullable column on this lane's targets table and its value. No new table, job or setting. pipeline.reader_job_results is only read. No
-- reader, controller or pilot write path is changed; no other chat's function is touched. Nothing dropped or deleted. Consumer APIs untouched (G3).

do $pre$
begin
  if md5(pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure)) <> '1a993d51d4504ce865478327d1a3900a' then
    raise exception 'CF247_S1660_PRECHECK: security.pilot_write_validate_v1 is not the s1649 definition';
  end if;
  if md5(pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure)) <> '5ce47bf3269d4a5d6e7429af2788ad33' then
    raise exception 'CF247_S1660_PRECHECK: security.pilot_write_validator_qualify_v1 is not the s1649 definition';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1660_PRECHECK: a validator write switch is on';
  end if;
end
$pre$;

alter table pipeline.pilot_write_validator_targets add column if not exists quote_proof_actions text[];
comment on column pipeline.pilot_write_validator_targets.quote_proof_actions is
  'CF-247 s1660 (COORD-20261205-181): actions whose rows pass the machine check when the row''s quote is found in the page_text_v1 reading of its own evidence';
update pipeline.pilot_write_validator_targets set quote_proof_actions = array['aer_policy_row_write', 'd40_entry_row_value_from_quote']
 where table_name = 'catalogue.course_entry_requirements';

do $s1660$
declare d text; o text; n text;
begin
  d := pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure);

  o := $o$c_version constant text := 'pilot-write-validator-v6 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70)';$o$;
  n := $n$c_version constant text := 'pilot-write-validator-v7 (s1620, C58; s1631 source correction; s1632 row absent; s1635 C62, C63; s1649 C70; s1660 quote on page)';$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1660: version not found once'; end if;
  d := replace(d, o, n);

  o := $o$    elsif t.machine_check = 'review_item_decided' and e.action = any (t.own_proof_actions) and cardinality(v_keys) = 1 and v_exp -> v_keys[1] = 'null'::jsonb then
$o$;
  n := $n$    elsif t.machine_check = 'review_item_decided' and e.action = any (t.quote_proof_actions) then
      -- s1660 (COORD-181): the row's quote is on the stored page it cites (the latest page_text_v1 reading of its own evidence)
      v_pev := nullif(v_row->>'evidence_id', '');
      v_x := null;
      if v_pev ~ c_uuid then
        select r.output into v_x from pipeline.reader_job_results r
         where r.evidence_id = v_pev::uuid and r.route = 'page_text_v1' and r.status = 'ok' order by r.recorded_at desc limit 1;
      end if;
      if coalesce(btrim(v_row->>'quote'), '') = '' then
        v_checks := v_checks || jsonb_build_object('machine_check', 'quote_missing'); v_missing := v_missing || 'quote'::text;
        v_state := 'cannot_validate'; v_reason := 'machine_check_unavailable';
      elsif v_x is null or coalesce(v_x->>'text', '') = '' then
        v_checks := v_checks || jsonb_build_object('machine_check', 'page_text_missing'); v_missing := v_missing || 'machine_check'::text;
        v_state := 'cannot_validate'; v_reason := 'machine_check_unavailable';
      elsif position(lower(regexp_replace(btrim(v_row->>'quote'), '\s+', ' ', 'g')) in lower(regexp_replace(v_x->>'text', '\s+', ' ', 'g'))) > 0 then
        v_checks := v_checks || jsonb_build_object('machine_check', 'quote_on_stored_page');
      elsif coalesce((v_x->>'text_truncated')::boolean, false) then
        v_checks := v_checks || jsonb_build_object('machine_check', 'page_text_truncated'); v_missing := v_missing || 'machine_check'::text;
        v_state := 'cannot_validate'; v_reason := 'machine_check_unavailable';
      else
        v_checks := v_checks || jsonb_build_object('machine_check', 'quote_not_on_page');
        v_state := 'invalid'; v_reason := 'machine_check_failed';
      end if;
    elsif t.machine_check = 'review_item_decided' and e.action = any (t.own_proof_actions) and cardinality(v_keys) = 1 and v_exp -> v_keys[1] = 'null'::jsonb then
$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1660: machine check branch not found once'; end if;
  d := replace(d, o, n);
  execute d;

  d := pg_get_functiondef('security.pilot_write_validator_qualify_v1(bigint)'::regprocedure);
  o := $o$'pilot-write-validator-v6 (s1620 to s1649) + recovery-v1 (s1621)'$o$;
  n := $n$'pilot-write-validator-v7 (s1620 to s1660) + recovery-v1 (s1621)'$n$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1660: qualify version not found once'; end if;
  d := replace(d, o, n);
  execute d;
end
$s1660$;

revoke all on function security.pilot_write_validate_v1(bigint, integer, boolean), security.pilot_write_validator_qualify_v1(bigint)
  from public, anon, authenticated, service_role;

do $post$
begin
  if pg_get_functiondef('security.pilot_write_validate_v1(bigint,integer,boolean)'::regprocedure) not like '%pilot-write-validator-v7%' then
    raise exception 'CF247_S1660_POSTCHECK: validate_v1 is not v7';
  end if;
  if exists (select 1 from pipeline.platform_toolset_settings
              where toolset_key = 'pipeline' and key in ('validator.recovery_writes', 'validator.unattended_writes') and value::text <> '0') then
    raise exception 'CF247_S1660_POSTCHECK: a validator write switch is on';
  end if;
end
$post$;
