-- CF-247 v7.2 close, item 6: D74 proves an annual fee basis from the reader's period quote when it is printed on the same stored page.
-- Approval (RULE 0.1): "v7.2 close: reader gaps and self-recovery", approved by name, in writing, by the Platform Admin on 10 Dec 2026 07:52 AEDT
--   ("build today").
-- security.d74_fee_proofs_v2 proved an annual fee only from the fee quote's own basis words (reader rule fees.basis_patterns). Where the page prints the
--   basis beside the fee table (the reader's fee.period_quote, for example a heading "indicative annual tuition fee (per calendar year)"), every row was held
--   FEE_BASIS_UNPROVED although the basis is printed on the stored page.
-- Design: the annual family is proved by the fee quote's basis words, or by the reader's period quote when that quote carries the basis words (the same
--   rule fees.basis_patterns) and is printed on the same stored page text (security.gdam_printed_v1, the test QUOTE_NOT_ON_PAGE uses). Every other proof
--   is unchanged (year, view, binding, amount, AUD marker, the period read being an allowed period, already filled, band, conflict).
-- COORD addition (self-recovery: the fee and English admission path was starved). Measured live 10 Dec 2026 about 09:20 AEDT: in the last hour the
--   d74-verified-fees-english tick (every 2 minutes, about 58 s a run) made 4 fee batches and 8 English batches against 43 intake batches. A batch judges
--   its whole reader job (security.d74_course_pages_v1, about 120 ms a page), and each page read its stored page text twice through the per-job view
--   pipeline.reader_job_item_results (17 to 49 ms a lookup) where the readings table pipeline.reader_job_results answers in 1 to 4 ms.
--   - security.d74_course_pages_v1 reads the stored page text from pipeline.reader_job_results (the same reading; the fenced lookup keeps its item test).
--   - security.d74_fields_tick_v1: the time budget is the setting d74.fields_tick_seconds (today's 15 s), and each field (fees, English) may batch up to
--     d74.field_jobs_per_tick jobs a tick (security.d74_field_candidates_v1 returns up to that many for each of the two fields).
-- Replaces: security.d74_course_pages_v1 (1ec5e7e22f10c6114f4f563a1167f26c), security.d74_fields_tick_v1 (c8c4e356d03c4bb6fe0ef3962d179f6d),
--   security.d74_field_candidates_v1 (cc46153649002f6bb66f7b23776e991a): exact edits, each found once.
-- Replaces: security.d74_fee_proofs_v2 (pg_get_functiondef md5 935a361ebbb90541947b0ce9222107e6): one exact edit.
-- Retires: nothing.
-- Guards: md5 pre-check, the edit point found exactly once, read back. G1: no job. G2: no operational value. G3: no consumer object. No spend. No
--   catalogue value. Nothing is dropped or deleted. The D74 build key changes with this body, so D74 judges each provider's reader jobs once again.
set local lock_timeout = '30s';  -- fixed: lock wait for the function replaces (the D74 functions are in constant use; 5 s timed out once in the gate)

do $edit$
declare
  v_sig constant text := 'security.d74_fee_proofs_v2(uuid,uuid,integer)';
  v_def text := pg_get_functiondef(v_sig::regprocedure);
  v_old constant text := $o$      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false) then 'FEE_BASIS_UNPROVED'
$o$;
  v_new constant text := $n$      -- v7.2 close item 6: or the reader's period quote (fee.period_quote), printed on the same stored page, carries the basis wording
      when security.fee_basis_family_v1(f.fee_period_read) is not distinct from 'annual' and not coalesce(f.quote ~* cfg.basis_rx,false)
        and not coalesce(f.fee_period_quote ~* cfg.basis_rx and security.gdam_printed_v1(f.printed,f.fee_period_quote),false) then 'FEE_BASIS_UNPROVED'
$n$;
begin
  if md5(v_def) <> '935a361ebbb90541947b0ce9222107e6' then
    raise exception 'v7.2 close item 6 pre-check: % is not the expected live body', v_sig;
  end if;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'v7.2 close item 6: the edit point of % is not found exactly once', v_sig;
  end if;
  execute replace(v_def, v_old, v_new);
  if position(v_new in pg_get_functiondef(v_sig::regprocedure)) = 0 then raise exception 'v7.2 close item 6: edit not applied to %', v_sig; end if;
end $edit$;

-- COORD addition: the fields tick's time budget is a setting (today's value)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values ('pipeline', 'd74.fields_tick_seconds', 'Verified admission (D74): fees and English tick time budget',
        'A fees and English tick starts no new batch after this many seconds (each field may batch up to d74.field_jobs_per_tick jobs a tick).',
        'number', '15'::jsonb, 5, 100, 'seconds', 3600, 'CF-247 v7.2 close (COORD addition: D74 fees and English throughput); today''s value', 'D74',
        'security.d74_fields_tick_v1', now())
on conflict (toolset_key, key) do nothing;

do $edit$
declare e record; v_def text;
begin
  for e in select * from (values
    ('security.d74_course_pages_v1(uuid,uuid)', '1ec5e7e22f10c6114f4f563a1167f26c'),
    ('security.d74_fields_tick_v1()', 'c8c4e356d03c4bb6fe0ef3962d179f6d'),
    ('security.d74_field_candidates_v1(integer,integer)', 'cc46153649002f6bb66f7b23776e991a')) x(sig, m)
  loop
    if md5(pg_get_functiondef(e.sig::regprocedure)) <> e.m then raise exception 'v7.2 close (D74 throughput) pre-check: % is not the expected live body', e.sig; end if;
  end loop;
  for e in select * from (values
    -- the stored page text from the readings table (the view repeated each reading once per job item)
    ('security.d74_course_pages_v1(uuid,uuid)',
     $o$      select t.output->>'text' printed from pipeline.reader_job_item_results t
      where t.evidence_id=e.id$o$,
     $n$      select t.output->>'text' printed from pipeline.reader_job_results t  -- v7.2 close: the reading itself, not once per job item
      where t.evidence_id=e.id$n$),
    ('security.d74_course_pages_v1(uuid,uuid)',
     $o$          (select t.output->>'text' from pipeline.reader_job_item_results t
           join pipeline.reader_job_items i using(job_id,evidence_id,route)
           where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
            and t.status='ok' and i.fenced and nullif(btrim(t.output->>'text'),'') is not null$o$,
     $n$          (select t.output->>'text' from pipeline.reader_job_results t  -- v7.2 close: the reading itself; a fenced item of it is still required
           where t.evidence_id=e.id and t.evidence_sha256=e.content_hash and t.route='page_text_v1'
            and t.status='ok' and nullif(btrim(t.output->>'text'),'') is not null
            and exists(select from pipeline.reader_job_items i where i.evidence_id=t.evidence_id and i.route=t.route
                         and i.result_reader_version=t.reader_version and i.fenced)$n$),
    -- the time budget is a setting
    ('security.d74_fields_tick_v1()',
     $o$  cutoff timestamptz:=clock_timestamp()+interval '15 seconds'; -- fixed: dispatcher time-out safety margin$o$,
     $n$  cutoff timestamptz:=clock_timestamp()+make_interval(secs=>security.pipeline_num_v1('d74.fields_tick_seconds',15));  -- v7.2 close: a setting$n$),
    -- each field may batch up to d74.field_jobs_per_tick jobs a tick
    ('security.d74_fields_tick_v1()',
     $o$  for work in select * from security.d74_field_candidates_v1(reporting_year,
        security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer)
  loop
    candidates:=candidates+1;$o$,
     $n$  for work in select * from security.d74_field_candidates_v1(reporting_year,
        2*security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer)  -- v7.2 close: up to the setting for each of the two fields (fixed: fees and English)
  loop
    candidates:=candidates+1;$n$),
    ('security.d74_field_candidates_v1(integer,integer)',
     $o$  v_limit integer := greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.field_jobs_per_tick', 2)::integer));$o$,
     $n$  v_limit integer := greatest(0, least(coalesce(p_limit, 0), 2 * security.pipeline_num_v1('d74.field_jobs_per_tick', 2)::integer));  -- v7.2 close: for each of the two fields (fixed: fees and English)
  v_per_field integer := security.pipeline_num_v1('d74.field_jobs_per_tick', 2)::integer;  -- v7.2 close
  v_fee_n integer := 0; v_eng_n integer := 0;  -- v7.2 close$n$),
    ('security.d74_field_candidates_v1(integer,integer)',
     $o$    if v_job is not null then
      provider_id := pair.pid; job_id := v_job; field := pair.fld;$o$,
     $n$    if v_job is not null and (case pair.fld when 'fees' then v_fee_n else v_eng_n end) < v_per_field then  -- v7.2 close: at most the setting a field
      if pair.fld = 'fees' then v_fee_n := v_fee_n + 1; else v_eng_n := v_eng_n + 1; end if;
      provider_id := pair.pid; job_id := v_job; field := pair.fld;$n$),
    ('security.d74_field_candidates_v1(integer,integer)',
     $o$  loop
    v_key := security.d74_job_inputs_key_v1(pair.pid, pair.fld, p_year, v_build);$o$,
     $n$  loop
    continue when (case pair.fld when 'fees' then v_fee_n else v_eng_n end) >= v_per_field;  -- v7.2 close: a field whose share is full looks no further
    v_key := security.d74_job_inputs_key_v1(pair.pid, pair.fld, p_year, v_build);$n$)
  ) x(sig, old_text, new_text)
  loop
    v_def := pg_get_functiondef(e.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, e.old_text, ''))) / length(e.old_text) <> 1 then
      raise exception 'v7.2 close (D74 throughput): an edit point of % is not found exactly once: %', e.sig, left(e.old_text, 80);
    end if;
    execute replace(v_def, e.old_text, e.new_text);
    if position(e.new_text in pg_get_functiondef(e.sig::regprocedure)) = 0 then raise exception 'v7.2 close (D74 throughput): edit not applied to %', e.sig; end if;
  end loop;
end $edit$;

