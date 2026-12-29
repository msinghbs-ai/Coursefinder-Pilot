-- CF-247 s2237 EntryClause-OwnFeeLineKey (general engine fix, approved by name by COORD-S1 under item 2 of the Platform Admin's 26 Dec 2026 list,
-- release 409 §1; database only, no screen, no frozen API, no job).
--   security.admit_now_entry_clause_proofs_v1 (s2226, live) passed the fee reader's rule key fees.currency_patterns to the locator so that a clause
--   holding a fee line is refused. That key also drives the live fee reader, where an entry releases readings, so a value broad enough for the
--   entry check cannot be set without touching fee readings. The proofs now read a rule key of their own, aer.clause_fee_line_patterns (registered
--   here with no value), and pass each of its patterns, under one label in the locator's "label=pattern" form, to the unchanged
--   security.entry_clause_locate_v1 in the same place, used only to refuse (FEE_LINE_NOT_ENTRY
--   as today). No value: the course is held FEE_LINE_RULE_NOT_SET before the locator runs (a gap, as CURRENCY_RULE_NOT_SET was). Nothing else in the
--   proofs, the locator or the writer changes. The key's value is configuration (security.reader_rule_set_v1), never code.
-- No catalogue value. G3 untouched. Nothing dropped or deleted. No table, job or schedule. No temporary objects. Nothing written but the key row.
-- Spend: none.
-- Replaces: the read of fees.currency_patterns inside security.admit_now_entry_clause_proofs_v1 (now aer.clause_fee_line_patterns)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2237-entry-clause-own-fee-line-key-contract.spec.mjs
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from '9895be1a3cf9c88b3abf96ba87db7c6e' then
    raise exception 's2237 pre-flight: security.admit_now_entry_clause_proofs_v1 is not the live definition this change edits (s2226)'; end if;
  if exists (select 1 from pipeline.reader_rule_keys where field = 'aer' and rule_key = 'clause_fee_line_patterns') then
    raise exception 's2237 pre-flight: aer.clause_fee_line_patterns is already registered'; end if;
  perform set_config('s2237.locate_md5', (select md5(prosrc) from pg_proc where oid = 'security.entry_clause_locate_v1(text,jsonb,jsonb,jsonb,jsonb,jsonb)'::regprocedure), true);
  perform set_config('s2237.writer_md5', (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_v1(uuid[],text)'::regprocedure), true);
  perform set_config('s2237.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2237.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2237.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('aer', 'clause_fee_line_patterns', 'Entry clause: fee lines',
        'Regular expressions (case ignored) that match a line carrying a fee (for example a currency sign or code beside an amount). The entry clause writer holds a clause that holds such a line, so a fee is never written as an entry requirement. Used only to refuse: it never touches a fee reading (the fee reader keeps fees.currency_patterns). Set per university, per country or globally; with no value the writer holds every clause at the university (FEE_LINE_RULE_NOT_SET, a gap, never a pass).',
        'regex_list', null, 0, 'patterns', 'security.admit_now_entry_clause_proofs_v1 (s2237 EntryClause-OwnFeeLineKey)', true, 92,
        'CF-247 s2237 EntryClause-OwnFeeLineKey (COORD-S1 release 409 §1)')
on conflict do nothing;

create or replace function security.admit_now_entry_clause_proofs_v1(p_courses uuid[])
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, clause_length integer, clause text, reason text, detail jsonb)
language plpgsql
stable
set search_path = ''
as $p$
declare r record; v_ident jsonb; v_job uuid; v_out jsonb; v_loc jsonb; v_reason text;
        v_fee jsonb;  -- CF-247 s2237
begin
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status, g.evidence_id ev, e.source_url, e.content_hash, e.storage_path
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x
      left join catalogue.courses c on c.id = x.id
      left join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = x.id and gg.status = 'bound'
                          order by gg.bound_at desc nulls last limit 1) g on true
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id
     order by c.provider_id, x.id
  loop
    v_loc := null; v_job := null; v_out := null; v_ident := null;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when exists (select 1 from catalogue.course_entry_requirements q where q.course_id = r.id and q.status = 'active') then 'ENTRY_ALREADY_LIVE'
      when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = r.id and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = r.id and i.field_code = 'course_entry_clause' and i.status = 'pending') then 'LAYER4_PENDING'
      when r.ev is null then 'NO_BOUND_PAGE'
      when r.storage_path is null or coalesce(r.content_hash, '') !~ '^[0-9a-f]{64}$' then 'RETAINED_HASH_MISMATCH'
      when security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, r.ev) i;
      if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; end if;
    end if;
    if v_reason is null then
      select t.job_id, t.output into v_job, v_out from pipeline.reader_job_results t
       where t.evidence_id = r.ev and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from r.content_hash
       order by t.recorded_at desc, t.job_id limit 1;
      if v_job is null or coalesce(v_out->>'text', '') = '' or not coalesce(security.page_text_complete_v1(r.ev, r.content_hash), false) then
        v_reason := 'PAGE_TEXT_NOT_READ';
      end if;
    end if;
    if v_reason is null then
      -- CF-247 s2237 (release 409 §1, EntryClause-OwnFeeLineKey): the entry writer's own fee-line patterns (rule key aer.clause_fee_line_patterns),
      -- used only to refuse a clause that holds a fee line. The fee reader's fees.currency_patterns is no longer read here, so a broad value for
      -- this key never touches a fee reading. No value: FEE_LINE_RULE_NOT_SET, a gap as before.
      v_fee := security.reader_rule_v1(r.pid, 'aer', 'clause_fee_line_patterns', null);
      if jsonb_typeof(v_fee) is distinct from 'array' or not exists (select 1 from jsonb_array_elements_text(v_fee) x where btrim(x) <> '') then
        v_reason := 'FEE_LINE_RULE_NOT_SET';
      else
        -- the locator takes "label=pattern" entries (the fee reader's form); each pattern of this key is passed under one label
        v_fee := (select jsonb_agg('fee_line=' || x) from jsonb_array_elements_text(v_fee) x where btrim(x) <> '');
      end if;
    end if;
    if v_reason is null then
      v_loc := security.entry_clause_locate_v1(v_out->>'text', v_out->'headings', v_out->'links',
                                               security.aer_heading_section_mapping_v1(security.reader_rule_v1(r.pid, 'aer', 'heading_sections', null)),
                                               v_fee,
                                               security.reader_rule_v1(r.pid, 'aer', 'clause_footnote_mark_patterns', null));
      v_reason := case when v_loc->>'reason' = 'CLAUSE_FOUND' then 'ROW_VERIFIED' else v_loc->>'reason' end;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := r.ev; job_id := v_job; url := r.source_url;
    start_at := (v_loc->>'start')::int; clause_length := (v_loc->>'length')::int; clause := v_loc->>'clause'; reason := v_reason;
    detail := case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident when v_loc is not null then v_loc - 'clause' end;
    return next;
  end loop;
end $p$;

revoke all on function security.admit_now_entry_clause_proofs_v1(uuid[]) from public, anon, authenticated;
grant execute on function security.admit_now_entry_clause_proofs_v1(uuid[]) to service_role;

do $rb$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) is distinct from '06a10b2dccd727a4ab2219f35b6f0a7f' then
    raise exception 's2237 read-back: security.admit_now_entry_clause_proofs_v1 is not the definition written'; end if;
  if (select prosrc from pg_proc where oid = 'security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure) like '%''fees'', ''currency_patterns''%' then
    raise exception 's2237 read-back: the proofs still read the fee reader''s key'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.entry_clause_locate_v1(text,jsonb,jsonb,jsonb,jsonb,jsonb)'::regprocedure) is distinct from current_setting('s2237.locate_md5')
     or (select md5(prosrc) from pg_proc where oid = 'security.admit_now_entry_clause_v1(uuid[],text)'::regprocedure) is distinct from current_setting('s2237.writer_md5') then
    raise exception 's2237 read-back: the locator or the writer changed'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys k where k.field = 'aer' and k.rule_key = 'clause_fee_line_patterns' and k.value_kind = 'regex_list' and k.shown)
     or exists (select 1 from pipeline.reader_rules r where r.field = 'aer' and r.rule_key = 'clause_fee_line_patterns') then
    raise exception 's2237 read-back: the key is not registered as written, or holds a value'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2237.validator_md5') or security.d74_build_key_v1() is distinct from current_setting('s2237.build_key')
     or (select count(*)::text from cron.job where active) is distinct from current_setting('s2237.cron') then
    raise exception 's2237 read-back: the validator, the D74 build key or the active jobs changed'; end if;
end $rb$;
