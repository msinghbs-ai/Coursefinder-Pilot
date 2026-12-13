-- CF-247 "D74 fixes (11 Dec)" (D74 check machinery, writing and the cycle planner: generic engine work).
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 07:10-07:20 AEDT, each of the four fixes below by name:
--   1. D74 fee-year dedupe; 2. full-stop band score; 3. D74 English proof judges on-demand reads; 4. automatic rebind on requalification.
--
-- 1. D74 fee-year dedupe. security.course_fee_dedupe_v1 (Decision 132, one current tuition; run by the course_fee_one_current trigger) grouped
--    active rows by course, audience, type and amount, ignoring the fee year: a 2027 fee equal to the 2026 fee could be superseded by the 2026
--    row (34 live 2027 rows on 32 courses). It now groups within the same fee_year; a previous year's row is still superseded by the year's own
--    rule (security.course_previous_year_supersede_v1, s1764). security.d74_fee_batch_v1 now keeps the fee writer's own outcome and reason
--    beside its disposition (new column pipeline.d74_row_dispositions.writer_reason), so NATIVE_FEE_ROW_REFUSED no longer drops it.
--    Measured live 11 Dec: every NATIVE_FEE_ROW_REFUSED since 9 Dec carried the writer reason GOLDEN_PAGE_HOLD (a held fees golden page of the
--    university, security.mdg_write_fence_trg_v1); that hold is decided by the golden page canary and is not changed here.
-- 2. Full-stop band score. In security.ielts_named_block_v2 the band lookahead (?![.0-9]) refused a score that ends a sentence
--    ("... no band less than 6.0."); it is now (?!\.?[0-9]). security.english_test_named_block_v1 gets the same lookahead (its old
--    (?![0-9]|[.][0-9]) already meant the same; one form for both). The reader container mirror (coverage-sweep/d74-proof.ts) changes in the
--    same pull request, with the whole-word every-band fix (\m) that is live in SQL since s1887.
-- 3. D74 English proof judges on-demand reads. An on-demand re-read stores a new capture of the same official course page; the IELTS and
--    other-test writers (security.d74_english_batch_v1, security.d74_english_test_batch_v1) required the bound coverage page's own evidence
--    id, so every row of such a job was ELR_NATIVE_EVIDENCE_UNBOUND, the job then had no pending row (NO_STRUCTURED_IELTS_ROWS) and closed
--    complete. The writers now accept the proved capture (same evidence id and sha256 as proved) when its address is the course's bound,
--    read coverage page. Nothing else in the writers changes.
-- 4. Automatic rebind on requalification. security.mdg_cycle_module_plan_v1 read only the mapping version's own qualification record, so a
--    passing requalification on a newly confirmed reader build (pipeline.mapping_module_qualifications) never bound the active version and
--    every read was refused NOT_BOUND_TO_BUILD. A passing module requalification of the active version on the named build, saved at or after
--    that build's confirmation, now binds that module to the build. No mapping is copied; nothing is activated by it.
--
-- Replaces: security.course_fee_dedupe_v1 (md5 613165a85769a2406bc6997aadf28d41), security.d74_fee_batch_v1 (54a8bc9a371c677c1d58b8ddd8ac0768),
--   security.ielts_named_block_v2 (90a6677217c81b86f9a96495f03f948a), security.english_test_named_block_v1 (b427db35a915fad11869550052a00271),
--   security.d74_english_batch_v1 (7f6a99c54b5a19536488b7922c5b8dfd), security.d74_english_test_batch_v1 (22c3c3d13b55bdc02dcb98b31792a354),
--   security.mdg_cycle_module_plan_v1 (ae6b77befc9f17dd2d9f90ab1fa5e4c9): exact md5-guarded edits in place, each found the stated number of times.
-- Retires: the fee-year-blind tuition dedupe; the bound-evidence-id-only English binding; the version-record-only build binding.
-- One new column (pipeline.d74_row_dispositions.writer_reason). G1: no job. G2: no operational value. G3: no consumer object. No catalogue
-- value (no university, URL, course, word list, pattern or amount). Manual locks and cron untouched. Nothing dropped or deleted. The pilot
-- write validator md5 covers none of these functions.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.course_fee_dedupe_v1(boolean,uuid[])', '613165a85769a2406bc6997aadf28d41'),
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '54a8bc9a371c677c1d58b8ddd8ac0768'),
    ('security.ielts_named_block_v2(text,jsonb)', '90a6677217c81b86f9a96495f03f948a'),
    ('security.english_test_named_block_v1(text,text)', 'b427db35a915fad11869550052a00271'),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)', '7f6a99c54b5a19536488b7922c5b8dfd'),
    ('security.d74_english_test_batch_v1(uuid,uuid,integer,integer)', '22c3c3d13b55bdc02dcb98b31792a354'),
    ('security.mdg_cycle_module_plan_v1(uuid,text)', 'ae6b77befc9f17dd2d9f90ab1fa5e4c9')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'D74 fixes pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

alter table pipeline.d74_row_dispositions add column if not exists writer_reason text;
comment on column pipeline.d74_row_dispositions.writer_reason is
  'CF-247 D74 fixes (11 Dec 2026, item 1): the writer''s own outcome and reason for the row (outcome:reason from security.native_fee_admit_v1), kept beside the D74 disposition; null where no writer ran';

-- one helper for the exact edits: the old text must be found exactly p_times times
create or replace function pg_temp.d74fix_edit(p_sig text, p_old text, p_new text, p_times int) returns void language plpgsql as $f$
declare v_def text := pg_get_functiondef(p_sig::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, p_old, ''))) / length(p_old) <> p_times then
    raise exception 'D74 fixes: an edit of % is not found exactly % time(s)', p_sig, p_times;
  end if;
  execute replace(v_def, p_old, p_new);
end $f$;

-- 1a. the one-current-tuition dedupe compares within the same fee year
select pg_temp.d74fix_edit('security.course_fee_dedupe_v1(boolean,uuid[])',
  $a$partition by f.course_id, f.audience, f.fee_type, f.amount$a$, $a$partition by f.course_id, f.audience, f.fee_type, f.fee_year, f.amount$a$, 3);
select pg_temp.d74fix_edit('security.course_fee_dedupe_v1(boolean,uuid[])',
  $a$partition by course_id, audience, fee_type, amount order by rk desc$a$, $a$partition by course_id, audience, fee_type, fee_year, amount order by rk desc$a$, 1);

-- 1b. the D74 fee disposition keeps the writer's own outcome and reason
select pg_temp.d74fix_edit('security.d74_fee_batch_v1(uuid,uuid,integer,integer)',
  $a$receipt_id,proof_ok,proposed_value)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,$a$,
  $a$receipt_id,proof_ok,proposed_value,writer_reason)
    values(batch,item.evidence_id,item.row_number,item.course_id,item.quote,item.sha256,disposition,event_id,$a$, 1);
select pg_temp.d74fix_edit('security.d74_fee_batch_v1(uuid,uuid,integer,integer)',
  $a$item.evidence_id,item.quote)));  -- s1801 (R5); PR-A A4$a$,
  $a$item.evidence_id,item.quote)),  -- s1801 (R5); PR-A A4
      -- D74 fixes (11 Dec 2026, item 1): the writer's own outcome and reason, kept beside the disposition
      left(case item.reason when 'ROW_SUPERSEDES' then nullif(concat_ws(':',sup_one->>'outcome',sup_one->>'reason'),'')
        when 'ROW_VERIFIED' then nullif(concat_ws(':',writer_row->>'outcome',writer_row->>'reason'),'') end,500));  -- fixed: the stored reason's length$a$, 1);

-- 2. a band score that ends a sentence is a score
select pg_temp.d74fix_edit('security.ielts_named_block_v2(text,jsonb)',
  $a$b constant text := '([4-9](?:[.][05])?)(?![.0-9])';$a$, $a$b constant text := '([4-9](?:[.][05])?)(?!\.?[0-9])';$a$, 1);
select pg_temp.d74fix_edit('security.english_test_named_block_v1(text,text)',
  $a$n constant text := '([0-9]{1,3}(?:[.][05])?)(?![0-9]|[.][0-9])';$a$, $a$n constant text := '([0-9]{1,3}(?:[.][05])?)(?!\.?[0-9])';$a$, 1);

-- 3. the English writers accept the proved capture of the course's bound page (an on-demand re-read is a new capture of the same page)
select pg_temp.d74fix_edit('security.d74_english_batch_v1(uuid,uuid,integer,integer)',
  $a$on e.id=p.evidence_id and e.source_url=p.url where p.course_id=item.course_id
            and p.provider_id=p_provider and p.status='bound' and p.read_status='read' and p.evidence_id=item.evidence_id) then$a$,
  $a$on e.id=item.evidence_id and e.content_hash=item.sha256 and e.source_url=p.url where p.course_id=item.course_id
            and p.provider_id=p_provider and p.status='bound' and p.read_status='read') then  -- D74 fixes (11 Dec 2026, item 3)$a$, 2);
select pg_temp.d74fix_edit('security.d74_english_test_batch_v1(uuid,uuid,integer,integer)',
  $a$join pipeline.evidence_artifacts e on e.id = p.evidence_id and e.source_url = p.url
                        where p.course_id = item.course_id and p.provider_id = p_provider and p.status = 'bound' and p.read_status = 'read'
                          and p.evidence_id = item.evidence_id) then$a$,
  $a$join pipeline.evidence_artifacts e on e.id = item.evidence_id and e.content_hash = item.sha256 and e.source_url = p.url
                        where p.course_id = item.course_id and p.provider_id = p_provider and p.status = 'bound' and p.read_status = 'read') then  -- D74 fixes (11 Dec 2026, item 3)$a$, 1);

-- 4. a passing module requalification on the named build, after its confirmation, binds the active version's module to that build
select pg_temp.d74fix_edit('security.mdg_cycle_module_plan_v1(uuid,text)',
  $a$      select coalesce(x.qualification, '{}'::jsonb) into q from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = v;
$a$,
  $a$      select coalesce(x.qualification, '{}'::jsonb) into q from pipeline.uni_adapter_mapping_versions x where x.provider_id = p_provider and x.version = v;
      -- D74 fixes (11 Dec 2026, item 4): a passing requalification of this version and module on the named build, saved at or after the build's
      -- confirmation (pipeline.mapping_module_qualifications), binds the module to that build; no hand copy of the mapping is needed
      if coalesce(q->>'reader_build', '') <> p_build and c is not null then
        q := coalesce((select q || jsonb_build_object('reader_build', mq.reader_build, 'bound_at', mq.saved_at, 'bound_via', 'module_requalification',
                                                      'module_qualification_id', mq.id)
                         from pipeline.mapping_module_qualifications mq
                        where mq.provider_id = p_provider and mq.version = v and mq.module = m and mq.reader_build = p_build and mq.saved_at >= c
                          and coalesce((mq.result->>'passed')::boolean, false)
                        order by mq.saved_at desc, mq.id desc limit 1), q);
      end if;
$a$, 1);

comment on function security.course_fee_dedupe_v1(boolean,uuid[]) is 'Decision 132: one current tuition per course, audience, type, fee year and amount (CF-247 D74 fixes 11 Dec 2026: the fee year is compared).';
comment on function security.ielts_named_block_v2(text,jsonb) is 'D74 IELTS block reader (s1752; CF-247 PR L rules argument). Every-band words match as whole words only (s1887); a band score may end a sentence (D74 fixes 11 Dec 2026).';
comment on function security.english_test_named_block_v1(text,text) is 'D74 PTE, TOEFL iBT and OET block reader (s1844). Every-band words match as whole words only (s1887); a score may end a sentence (D74 fixes 11 Dec 2026).';
comment on function security.mdg_cycle_module_plan_v1(uuid,text) is 'CF-247 s1651: the fees and intakes mapping versions a cycle runs for a university; with a build named, only modules bound to it after its confirmation, by the version''s own qualification or a passing module requalification on that build (D74 fixes 11 Dec 2026).';

-- read-back: every edit is in place and behaves
do $rb$
declare r jsonb; rules jsonb := jsonb_build_object('groups', '[]'::jsonb); d text;
begin
  d := pg_get_functiondef('security.course_fee_dedupe_v1(boolean,uuid[])'::regprocedure);
  if position('f.fee_type, f.fee_year, f.amount' in d) = 0 or position('partition by f.course_id, f.audience, f.fee_type, f.amount' in d) > 0 then
    raise exception 'D74 fixes read-back failed: the dedupe still ignores the fee year';
  end if;
  if position('proposed_value,writer_reason)' in pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0 then
    raise exception 'D74 fixes read-back failed: the fee disposition does not keep the writer reason';
  end if;
  r := security.ielts_named_block_v2('IELTS overall band score of 6.5 with no band less than 6.0. Applicants must', rules);
  if not coalesce((r->>'complete')::boolean, false) or (r->>'lowest')::numeric <> 6.0 or (r->>'overall')::numeric <> 6.5 then
    raise exception 'D74 fixes read-back failed: a band score that ends a sentence is not read (%)', r;
  end if;
  r := security.ielts_named_block_v2('IELTS overall band score of 6.5 with no band less than 6.25', rules);
  if coalesce((r->>'complete')::boolean, false) then
    raise exception 'D74 fixes read-back failed: a band score with a further digit reads (%)', r;
  end if;
  if (select count(*) from regexp_matches(pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure),
        'on e\.id=item\.evidence_id and e\.content_hash=item\.sha256 and e\.source_url=p\.url', 'g')) <> 2
     or position('e.id = item.evidence_id and e.content_hash = item.sha256' in pg_get_functiondef('security.d74_english_test_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0 then
    raise exception 'D74 fixes read-back failed: an English writer binding edit is missing';
  end if;
  if position('mapping_module_qualifications mq' in pg_get_functiondef('security.mdg_cycle_module_plan_v1(uuid,text)'::regprocedure)) = 0 then
    raise exception 'D74 fixes read-back failed: the planner does not read the module requalification';
  end if;
end $rb$;
