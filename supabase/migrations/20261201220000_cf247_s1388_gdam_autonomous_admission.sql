-- CF-247 s1388 (29 Nov 2026, S1-Build; Platform Admin 23:24 and 23:27 AEDT, PC-20261129-GDAM-FULL-FIELD-EXPANSION, globalED PIM v7.0):
-- GDAM is the autonomous data admission mechanism. A proven candidate goes to the field's existing writer, and that writer's own gates admit it
-- or raise a genuine exception. No new writer, queue, job, scheduler or table.
--   1. English, fees, intakes and deadlines: one adapter (security.structured_intake_field_admit_v1) in the record step hands a candidate proved on
--      the course's bound stored page to security.elr_det_record_v1 (English) or security.fid_det_record_v1 (fees, intakes, deadlines), each under
--      its own GDAM extractor, so admissions are attributed to the producer and the qualified readers stay separate. A domain is received and held
--      for qualification until the Platform Admin releases it on Settings (structured_intake.released_domains); then it is verified and admitted
--      automatically under the writer's rules (identity, bound page, value in the quote, manual locks, no overwrite, Layer 4 exceptions).
--   2. Sustainable producer access: one capability may cover a producer's allocated providers (admin_data_intake_capability_issue_v3); its holder
--      rotates its own token (action rotate, MCP tool rotate_access) inside a window before expiry, with an overlap, up to a total lifetime; revoking
--      any capability of the chain stops the whole chain.
--   3. AER: a submission is the whole read unless the producer states complete = false, so a proven, machine-admitted row no longer leaves a
--      Layer 4 "incomplete read" item behind.
--   4. Visibility: public.admin_data_intake_status_v1 (Data Delivery: received, waiting for qualification, verifying, validated, admitted,
--      published, review, held, rejected, by domain, the producers and the recent records); security.course_admissions_v1 lists GDAM admissions
--      (Catalogue "last admitted").
-- The two domain lists in the tables' check constraints stay as they are (nothing is dropped by an applied migration): the one-time schema step is
-- the Platform Admin paste file PASTE-S1388-GDAM-DOMAINS.sql (admin docs/paste/). Until it runs, a new-domain candidate or capability is refused with
-- that reason; AER and scholarship are unchanged.
-- Replaces: security.structured_intake_submit_v1, security.structured_intake_next_v1, security.structured_intake_record_v1, public.svc_data_intake_v1,
--           security.elr_det_record_v1 (extractor named by the caller for the call), security.course_admissions_v1 (GDAM branch)
-- Retires: nothing
-- Consumer API: no frozen object changes.

-- every function edited here is replaced only from the definition this change was written and qualified against
do $g$
declare r record;
begin
  for r in select * from (values
      ('security.structured_intake_submit_v1(text,text,jsonb,text)', 'c0d2db3587060573c03c88104219994d'),
      ('security.structured_intake_next_v1()', '889f6e3d3f75bc0ad152ae35f831cf5a'),
      ('security.structured_intake_record_v1(uuid,jsonb)', '339b030585c24c56ceedfeca9f5e75c4'),
      ('public.svc_data_intake_v1(text,jsonb)', '5e4266e378b969b3ce35dc1572d48eda'),
      ('security.elr_det_record_v1(jsonb,text)', 'c37fdbf076b7cc9d74e5dac133443b11'),
      ('security.fid_det_record_v1(bigint,jsonb)', '5acc65934204882b4ce228343a5a4f73'),
      ('security.course_admissions_v1()', 'a5e293ecb427b6046b6217149db92aeb')) v(fn, m) loop
    if md5(pg_get_functiondef(r.fn::regprocedure)) <> r.m then
      raise exception 'CF-247 s1388: % is not the expected live definition (md5 %)', r.fn, r.m;
    end if;
  end loop;
end $g$;

create temporary table s1388_guard on commit drop as
  select (select count(*) from cron.job where active) cron_before, (select count(*) from pipeline.manual_locks) locks_before;

-- settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by, reason) values
  ('pipeline', 'structured_intake.released_domains', 'Governed intake: domains admitted automatically',
   'The governed data admission (GDAM) domains whose adapter is qualified and released (english, fee, intake, deadline). A candidate of a released domain is proved on the course''s stored page and admitted by its existing writer when every rule passes; a candidate of a domain not yet released is received and waits here. Academic entry and scholarships are always open. Release a domain only after its qualification evidence is recorded.',
   'list', '[]'::jsonb, 'domains', 1572, 'Entry requirements',
   'security.structured_intake_open_domains_v1, security.structured_intake_next_v1, public.admin_data_intake_status_v1',
   'CF-247 s1388, Platform Admin 29 Nov 2026 23:27 AEDT (PC-20261129-GDAM-FULL-FIELD-EXPANSION)')
on conflict do nothing;
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'data_intake.rotate_window_hours', 'Data intake: rotation window before expiry',
   'A producer''s assistant may rotate its own capability (rotate_access) this many hours before it expires; earlier calls are refused.',
   'number', to_jsonb(12), 1, 48, 'hours', 1596, 'Services & limits', 'security.data_intake_capability_rotate_v1', 'CF-247 s1388 (PC-20261129-GDAM-FULL-FIELD-EXPANSION)'),
  ('pipeline', 'data_intake.rotate_overlap_hours', 'Data intake: old token overlap after rotation',
   'After a rotation the previous token keeps working for this many hours (or until its own expiry, if sooner), so a batch in flight finishes.',
   'number', to_jsonb(2), 0, 24, 'hours', 1597, 'Services & limits', 'security.data_intake_capability_rotate_v1', 'CF-247 s1388 (PC-20261129-GDAM-FULL-FIELD-EXPANSION)'),
  ('pipeline', 'data_intake.rotate_max_days', 'Data intake: longest life of a rotated capability',
   'A capability and its rotations stop this many days after the Platform Admin first issued it; then a new capability is issued. Revoking any capability of the chain stops the whole chain at once.',
   'number', to_jsonb(90), 1, 365, 'days', 1598, 'Services & limits', 'security.data_intake_capability_rotate_v1', 'CF-247 s1388 (PC-20261129-GDAM-FULL-FIELD-EXPANSION)'),
  ('pipeline', 'data_intake.capability_max_providers', 'Data intake: providers one capability may cover',
   'The most providers (all in one country) a single producer capability may cover (admin_data_intake_capability_issue_v3).',
   'number', to_jsonb(50), 1, 500, 'providers', 1599, 'Services & limits', 'public.admin_data_intake_capability_issue_v3', 'CF-247 s1388 (PC-20261129-GDAM-FULL-FIELD-EXPANSION)'),
  ('pipeline', 'data_intake.status_recent_rows', 'Data intake: recent records shown',
   'How many of the most recent governed intake records Data Delivery lists with their receipt, evidence, admission, publication and hold.',
   'number', to_jsonb(50), 10, 500, 'records', 1600, 'Services & limits', 'public.admin_data_intake_status_v1', 'CF-247 s1388 (PC-20261129-GDAM-FULL-FIELD-EXPANSION)')
on conflict do nothing;

-- additive columns (the capability's providers and its rotation chain)
alter table pipeline.data_intake_capabilities
  add column if not exists provider_ids uuid[] check (provider_ids is null or cardinality(provider_ids) between 1 and 500),
  add column if not exists root_id uuid,
  add column if not exists rotated_from uuid;
comment on column pipeline.data_intake_capabilities.provider_ids is 'CF-247 s1388: the providers (one country) a multi-provider capability covers; null is the one provider_id of s1351 and s1386.';
comment on column pipeline.data_intake_capabilities.root_id is 'CF-247 s1388: the capability the Platform Admin issued, for a token its holder rotated; revoking any capability of the chain stops the chain.';
comment on column pipeline.data_intake_capabilities.rotated_from is 'CF-247 s1388: the capability this one was rotated from (one successor each).';
create unique index if not exists data_intake_capabilities_rotated_from_key on pipeline.data_intake_capabilities (rotated_from) where rotated_from is not null;

-- 1. the domains: which have a writer, which are open, and what each candidate must state
create or replace function security.structured_intake_domains_v1() returns text[]
language sql immutable set search_path to '' as $f$
  -- fixed: the domains that have an existing writer behind the structured intake (a code contract, not an operating value)
  select array['aer', 'scholarship', 'english', 'fee', 'intake', 'deadline']::text[]
$f$;
comment on function security.structured_intake_domains_v1() is 'CF-247 s1388: the structured intake domains that have a writer (aer, scholarship; english to security.elr_det_record_v1; fee, intake and deadline to security.fid_det_record_v1).';

create or replace function security.structured_intake_open_domains_v1() returns text[]
language sql stable security definer set search_path to '' as $f$
  select array['aer', 'scholarship']::text[] || coalesce(array(
    select distinct e from pipeline.platform_toolset_settings s, jsonb_array_elements_text(case when jsonb_typeof(s.value) = 'array' then s.value else '[]'::jsonb end) e
     where s.toolset_key = 'pipeline' and s.key = 'structured_intake.released_domains' and e = any (security.structured_intake_domains_v1()) and e not in ('aer', 'scholarship')
     order by 1), '{}')
$f$;
comment on function security.structured_intake_open_domains_v1() is 'CF-247 s1388: the domains whose candidates are verified and admitted now: aer, scholarship and the released adapters (setting structured_intake.released_domains).';

create or replace function security.structured_intake_facts_check_v1(p_domain text, p_facts jsonb) returns text
language plpgsql immutable set search_path to '' as $f$
-- null when the facts are complete for their writer; otherwise the refusal in words. A value is never invented or defaulted.
declare t jsonb; v_months text[] := array['January','February','March','April','May','June','July','August','September','October','November','December'];
begin
  if p_domain = 'english' then
    if jsonb_typeof(p_facts->'tests') = 'array' and jsonb_array_length(p_facts->'tests') not between 1 and 6 then return 'tests is a list of 1 to 6 English tests'; end if;
    for t in select value from jsonb_array_elements(case when jsonb_typeof(p_facts->'tests') = 'array' then p_facts->'tests' else jsonb_build_array(p_facts) end) loop
      if lower(coalesce(t->>'test', '')) not in ('ielts', 'toefl', 'toefl_ibt', 'pte', 'oet', 'celpip', 'cambridge', 'cae') then return 'test is ielts, toefl_ibt, pte, oet, celpip or cambridge'; end if;
      if lower(t->>'test') = 'oet' then
        if coalesce(t->>'grade', '') not in ('A', 'B', 'C+', 'C') and jsonb_typeof(t->'components') <> 'object' then return 'an OET requirement states its grade or its four components'; end if;
      elsif jsonb_typeof(t->'overall') <> 'number' then return 'an English requirement states its overall score as a number';
      end if;
      if t ? 'components' and jsonb_typeof(t->'components') <> 'object' then return 'components is an object of band scores'; end if;
    end loop;
  elsif p_domain = 'fee' then
    if jsonb_typeof(p_facts->'amount') <> 'number' or (p_facts->>'amount')::numeric <= 0 then return 'a fee states its amount as a number above 0'; end if;
    if coalesce(p_facts->>'currency', '') !~ '^[A-Z]{3}$' then return 'a fee states its ISO 4217 currency'; end if;
    if coalesce(p_facts->>'basis', '') !~ '^[a-z_]{3,30}$' then return 'a fee states its basis (annual, total, per_semester and the like)'; end if;
    if coalesce(p_facts->>'audience', '') <> 'international' then return 'the fee writer holds the international provider tuition: audience is international'; end if;
    if p_facts ? 'fee_year' and coalesce(p_facts->>'fee_year', '') !~ '^\d{4}$' then return 'fee_year is a four-digit year'; end if;
  elsif p_domain = 'intake' then
    if jsonb_typeof(p_facts->'months') <> 'array' or jsonb_array_length(p_facts->'months') not between 1 and 12
       or exists (select 1 from jsonb_array_elements_text(p_facts->'months') m where not (m = any (v_months))) then return 'intake months are 1 to 12 English month names'; end if;
    if p_facts ? 'year' and coalesce(p_facts->>'year', '') !~ '^\d{4}$' then return 'year is a four-digit year'; end if;
  elsif p_domain = 'deadline' then
    if coalesce(p_facts->>'rolling', '') <> 'true' and coalesce(p_facts->>'date', '') !~ '^\d{4}-\d{2}-\d{2}$' then return 'a deadline states its full date (YYYY-MM-DD) or rolling = true'; end if;
    if length(coalesce(p_facts->>'intake_hint', '')) > 80 then return 'intake_hint is at most 80 characters'; end if;
  end if;
  return null;
end $f$;
comment on function security.structured_intake_facts_check_v1(text, jsonb) is 'CF-247 s1388: the facts each structured intake domain states for its writer; null when complete, otherwise the refusal in words.';

-- 2. the English writer names its extractor for the call (default unchanged), so a GDAM reading is never recorded as the qualified reader's
do $p$
declare d text := pg_get_functiondef('security.elr_det_record_v1(jsonb,text)'::regprocedure);
        o text := $o$  v_x constant text := 'elr-det-v1.0';$o$;
        n text := $n$  v_x constant text := coalesce(nullif(current_setting('cf.elr_extractor', true), ''), 'elr-det-v1.0');  -- s1388: a GDAM adapter names its own extractor for the call$n$;
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1388: elr_det_record_v1 anchor'; end if;
  execute replace(d, o, n);
end $p$;

-- 3. the adapter: a proven English, fee, intake or deadline candidate to its existing writer
create or replace function security.structured_intake_field_admit_v1(p_item uuid, p_proofs jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare
  i pipeline.structured_intake_items%rowtype; c record; g record; v_f jsonb; v_q text; v_ev uuid; v_x text; v_t jsonb; v_rd jsonb := '[]'::jsonb;
  v_key text; v_val jsonb; v_pq text; v_out text; v_why text; v_flat text; v_amt text;
begin
  select * into i from pipeline.structured_intake_items where id = p_item;
  v_f := i.candidate->'facts';
  select x.id, x.course_code, x.lifecycle_status into c from catalogue.courses x where x.id = i.course_id;
  select p.url, p.evidence_id into g from pipeline.coverage_course_pages p where p.course_id = i.course_id and p.status = 'bound' order by p.bound_at desc nulls last limit 1;
  -- the value quote: a proof proved on the course's bound page (a quote that is not only the course code line first)
  select q.p->>'quote', (z.r->>'evidence_id')::uuid into v_q, v_ev
    from jsonb_array_elements(i.candidate->'proof') with ordinality q(p, o)
    join lateral (select x.value r from jsonb_array_elements(p_proofs) x where (x.value->>'i')::int = q.o - 1 and (x.value->>'found')::boolean limit 1) z on true
   where g.url is not null and security.structured_intake_url_v1(q.p->>'final_url') = security.structured_intake_url_v1(g.url)
   order by (position(upper(coalesce(c.course_code, '#')) in upper(q.p->>'quote')) > 0), q.o limit 1;
  if c.id is null or c.lifecycle_status <> 'active' then return jsonb_build_object('status', 'held', 'reason', 'HELD:COURSE_NOT_ACTIVE'); end if;
  if i.scope <> 'exact_course' then return jsonb_build_object('status', 'held', 'reason', 'HELD:SCOPE: only exact-course candidates are admitted'); end if;
  if not exists (select 1 from jsonb_array_elements(i.candidate->'proof') q where position(upper(coalesce(c.course_code, '#')) in upper(q->>'quote')) > 0) then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:IDENTITY: no proof quote prints the course code ' || coalesce(c.course_code, ''));
  end if;
  if g.url is null then return jsonb_build_object('status', 'held', 'reason', 'HELD:NO_BOUND_PAGE: the course has no bound course page'); end if;
  if v_q is null then
    return jsonb_build_object('status', 'held', 'reason', 'HELD:BOUND_PAGE_DIFFERS: no value quote is on the course''s bound page (' || g.url || '); the page is relinked by the existing course-page binding');
  end if;
  v_x := 'gdam-' || i.submitter || '-' || left(replace(i.id::text, '-', ''), 8);  -- the producer's own extractor, one per candidate
  if i.domain = 'english' then
    for v_t in select value from jsonb_array_elements(case when jsonb_typeof(v_f->'tests') = 'array' then v_f->'tests' else jsonb_build_array(v_f) end) loop
      v_key := case lower(v_t->>'test') when 'toefl' then 'toefl_ibt' when 'cae' then 'cambridge' else lower(v_t->>'test') end;
      v_pq := null;
      if coalesce(v_t->>'proof', '') ~ '^\d{1,2}$' then
        select q.p->>'quote' into v_pq from jsonb_array_elements(i.candidate->'proof') with ordinality q(p, o)
          join lateral (select x.value r from jsonb_array_elements(p_proofs) x where (x.value->>'i')::int = q.o - 1 and (x.value->>'found')::boolean limit 1) z on true
         where q.o - 1 = (v_t->>'proof')::int and security.structured_intake_url_v1(q.p->>'final_url') = security.structured_intake_url_v1(g.url) and (z.r->>'evidence_id')::uuid = v_ev;
      end if;
      v_pq := coalesce(v_pq, v_q);
      v_val := jsonb_strip_nulls(jsonb_build_object('overall', case when jsonb_typeof(v_t->'overall') = 'number' then v_t->'overall' end,
                 'components', case when jsonb_typeof(v_t->'components') = 'object' then v_t->'components' end, 'grade', v_t->'grade', 'level', v_t->'level'));
      v_rd := v_rd || jsonb_build_array(jsonb_build_object('key', v_key, 'value', v_val, 'quote', left(v_pq, 400),
                'strength', case when v_pq ~* '\m(minimum|min|at least|required|requirement|requirements|overall|no band|no individual band|or above|or higher|or equivalent)\M' then 'stated_minimum' else 'mentioned' end));
    end loop;
    perform set_config('cf.elr_extractor', v_x, true);
    perform security.elr_det_record_v1(jsonb_build_array(jsonb_build_object('course_id', i.course_id, 'evidence_id', v_ev, 'readings', v_rd)), 'gdam:' || i.id);
    perform set_config('cf.elr_extractor', '', true);
    select d.result into v_out from pipeline.elr_det_pages d where d.course_id = i.course_id and d.evidence_id = v_ev and d.extractor = v_x;
    select string_agg(distinct x.reason, '; ') into v_why from pipeline.elr_det_readings x
     where x.course_id = i.course_id and x.evidence_id = v_ev and x.extractor = v_x and x.status <> 'promoted';
    return jsonb_build_object('writer', 'security.elr_det_record_v1', 'extractor', v_x, 'evidence_id', v_ev, 'writer_result', v_out,
      'status', case when v_out ~ '^promoted [1-9]' then 'admitted' when v_out = 'review' then 'review' else 'held' end,
      'reason', case when v_out ~ '^promoted [1-9]' then 'ADMITTED: the English writer wrote the requirement (' || v_out || ')'
                     when v_out = 'review' then 'REVIEW: the English writer raised a Layer 4 exception: ' || coalesce(v_why, 'see the course_english item')
                     else 'HELD:WRITER: ' || coalesce(v_why, v_out, 'the English writer did not admit it') end);
  end if;
  -- fees, intakes, deadlines: the value is printed in its quote before the writer sees it (the writer trusts its own reader's values)
  v_flat := lower(regexp_replace(v_q, '[,\s]', '', 'g'));
  if i.domain = 'fee' then
    v_amt := trim(trailing '.' from trim(trailing '0' from to_char((v_f->>'amount')::numeric, 'FM999999999990.00')));
    if strpos(v_flat, v_amt) = 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the fee amount is not printed in its quote'); end if;
    if v_f ? 'fee_year' and strpos(v_q, v_f->>'fee_year') = 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the fee year is not printed in its quote'); end if;
    v_rd := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('kind', 'fee', 'amount', (v_f->>'amount')::numeric, 'currency', v_f->>'currency', 'basis', v_f->>'basis',
              'fee_year', nullif(v_f->>'fee_year', ''), 'quote', v_q)));
  elsif i.domain = 'intake' then
    if exists (select 1 from jsonb_array_elements_text(v_f->'months') m where v_q !~* ('\m(' || m || '|' || left(m, 3) || ')\M')) then
      return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: an intake month is not printed in its quote');
    end if;
    if v_f ? 'year' and strpos(v_q, v_f->>'year') = 0 then return jsonb_build_object('status', 'held', 'reason', 'HELD:VALUE_NOT_IN_QUOTE: the intake year is not printed in its quote'); end if;
    v_rd := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('kind', 'intake', 'months', v_f->'months', 'year', nullif(v_f->>'year', ''), 'quote', v_q)));
  else
    v_rd := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('kind', 'deadline', 'date', nullif(v_f->>'date', ''), 'intake_hint', nullif(v_f->>'intake_hint', ''),
              'rolling', case when v_f->>'rolling' = 'true' then true end, 'quote', v_q)));
  end if;
  perform security.fid_det_record_v1(null, jsonb_build_object('extractor', v_x, 'pages',
            jsonb_build_array(jsonb_build_object('course_id', i.course_id, 'evidence_id', v_ev, 'readings', v_rd))));
  select d.outcome->>i.domain into v_out from pipeline.fid_det_pages d where d.course_id = i.course_id and d.evidence_id = v_ev and d.extractor = v_x;
  select string_agg(distinct x.reason, '; ') into v_why from pipeline.fid_det_readings x
   where x.course_id = i.course_id and x.evidence_id = v_ev and x.extractor = v_x and x.kind = i.domain and x.outcome <> 'admitted';
  return jsonb_build_object('writer', 'security.fid_det_record_v1', 'extractor', v_x, 'evidence_id', v_ev, 'writer_result', v_out,
    'status', case v_out when 'admitted' then 'admitted' when 'layer4' then 'review' else 'held' end,
    'reason', case v_out when 'admitted' then 'ADMITTED: the ' || i.domain || ' writer wrote the value'
                         when 'layer4' then 'REVIEW: the ' || i.domain || ' writer raised a Layer 4 exception: ' || coalesce(v_why, 'see the Layer 4 item')
                         else 'HELD:WRITER: ' || coalesce(v_out, 'not read') || coalesce(': ' || v_why, '') end);
end $f$;
comment on function security.structured_intake_field_admit_v1(uuid, jsonb) is 'CF-247 s1388: the GDAM adapter. A candidate proved on the course''s bound stored page (course active, exact course, course code printed, value printed in its quote) goes to its existing writer under its own extractor: English to security.elr_det_record_v1, fees, intakes and deadlines to security.fid_det_record_v1. The writer admits it or raises its own Layer 4 exception; anything else is held with the writer''s reason.';
revoke all on function security.structured_intake_field_admit_v1(uuid, jsonb) from public, anon, authenticated;

-- in-place edits of the live definitions (each anchor must occur exactly once)
create function pg_temp.s1388_patch(p_fn text, p_old text[], p_new text[]) returns void language plpgsql as $f$
declare d text := pg_get_functiondef(p_fn::regprocedure); k int;
begin
  for k in 1 .. cardinality(p_old) loop
    if (length(d) - length(replace(d, p_old[k], ''))) / length(p_old[k]) <> 1 then raise exception 's1388: anchor % of % does not occur exactly once', k, p_fn; end if;
    d := replace(d, p_old[k], p_new[k]);
  end loop;
  execute d;
end $f$;

-- 4. submit: every domain with a writer; per-domain facts; a new domain waits for its one-time schema step with that reason
select pg_temp.s1388_patch('security.structured_intake_submit_v1(text,text,jsonb,text)',
  array[
    $o$    if v_err is null and v_dom not in ('aer', 'scholarship') then v_err := 'domain is aer or scholarship'; end if;$o$,
    $o$    if v_err is null and v_dom = 'aer' and v_cid is null then v_err := 'an academic entry candidate names its course'; end if;$o$,
    $o$    insert into pipeline.structured_intake_items (submitter, batch_ref, candidate_key, content_key, domain, provider_id, course_id, scope, candidate, submitted_by)
    values (p_submitter, p_batch, v_key, v_ck, v_dom, v_pid, v_cid, v_scope, v_cand, left(p_by, 120))
    on conflict do nothing returning id into v_id;$o$],
  array[
    $n$    if v_err is null and not (coalesce(v_dom, '') = any (security.structured_intake_domains_v1())) then v_err := 'domain is one of ' || array_to_string(security.structured_intake_domains_v1(), ', '); end if;$n$,
    $n$    if v_err is null and v_dom = 'aer' and v_cid is null then v_err := 'an academic entry candidate names its course'; end if;
    if v_err is null and v_dom not in ('aer', 'scholarship') and v_cid is null then v_err := 'a ' || v_dom || ' candidate names its course'; end if;
    if v_err is null then v_err := security.structured_intake_facts_check_v1(v_dom, x->'facts'); end if;  -- s1388$n$,
    $n$    begin
      insert into pipeline.structured_intake_items (submitter, batch_ref, candidate_key, content_key, domain, provider_id, course_id, scope, candidate, submitted_by)
      values (p_submitter, p_batch, v_key, v_ck, v_dom, v_pid, v_cid, v_scope, v_cand, left(p_by, 120))
      on conflict do nothing returning id into v_id;
    exception when check_violation then  -- s1388: the domain's one-time schema step (Platform Admin paste file) has not run yet
      v_bad := v_bad || jsonb_build_object('index', v_idx, 'key', v_key, 'error', 'domain ' || v_dom || ' waits for its one-time schema step (PASTE-S1388-GDAM-DOMAINS)');
      continue;
    end;$n$]);

-- 5. next: a domain waiting for qualification is received and kept, never leased
select pg_temp.s1388_patch('security.structured_intake_next_v1()',
  array[$o$     where i.status = 'received' or (i.status = 'verifying' and i.leased_at < now() - interval '15 minutes')  -- fixed: claim timer of a lost worker call$o$],
  array[$n$     where (i.status = 'received' and i.domain = any (security.structured_intake_open_domains_v1())) or (i.status = 'verifying' and i.leased_at < now() - interval '15 minutes')  -- fixed: claim timer of a lost worker call; s1388: a domain waiting for qualification is not leased$n$]);

-- 6. record: the adapter for the new domains; AER is the whole read unless the producer states complete = false
select pg_temp.s1388_patch('security.structured_intake_record_v1(uuid,jsonb)',
  array[
    $o$  v_why text[] := '{}';$o$,
    $o$  else
    select * into c from catalogue.courses where id = i.course_id;$o$,
    $o$                    -- the other routes printed on the page were not supplied: a partial submission is never the whole read
                    'dropped', case when coalesce((v_f->>'complete')::boolean, false) then '[]'::jsonb$o$],
  array[
    $n$  v_why text[] := '{}'; v_fa jsonb;$n$,
    $n$  elsif i.domain <> 'aer' then
    -- s1388: English, fees, intakes and deadlines: the existing writer decides through the GDAM adapter
    v_fa := security.structured_intake_field_admit_v1(i.id, v_proofs);
    v_status := v_fa->>'status'; v_reason := v_fa->>'reason'; v_ver := v_ver || jsonb_build_object('admission', v_fa - 'status' - 'reason');
  else
    select * into c from catalogue.courses where id = i.course_id;$n$,
    $n$                    -- s1388: a producer stating complete = false keeps the partial route (the other printed routes were not supplied); otherwise the machine rules decide the whole read
                    'dropped', case when coalesce((v_f->>'complete')::boolean, true) then '[]'::jsonb$n$]);

-- 7. rotation by the holder
create or replace function security.data_intake_capability_rotate_v1(p_cap uuid) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare c pipeline.data_intake_capabilities%rowtype; r pipeline.data_intake_capabilities%rowtype; v_token text; v_id uuid; v_exp timestamptz; v_root uuid;
  v_win int := security.pipeline_num_v1('data_intake.rotate_window_hours', 12)::int; v_ovl int := security.pipeline_num_v1('data_intake.rotate_overlap_hours', 2)::int;
  v_life int := security.pipeline_num_v1('data_intake.rotate_max_days', 90)::int; v_max int := security.pipeline_num_v1('data_intake.capability_max_hours', 48)::int;
begin
  select * into c from pipeline.data_intake_capabilities where id = p_cap for update;
  if c.id is null or c.revoked_at is not null or c.expires_at <= now() then return jsonb_build_object('ok', false, 'held', 'HELD:CAPABILITY_INVALID'); end if;
  if coalesce(c.submitter, 'dot') = 'dot' then return jsonb_build_object('ok', false, 'held', 'HELD:ROTATION_NOT_FOR_DOT'); end if;
  if exists (select 1 from pipeline.data_intake_capabilities x where x.rotated_from = c.id) then return jsonb_build_object('ok', false, 'held', 'HELD:ALREADY_ROTATED'); end if;
  if c.expires_at > now() + make_interval(hours => v_win) then
    return jsonb_build_object('ok', false, 'held', 'HELD:ROTATION_TOO_EARLY', 'rotate_from', c.expires_at - make_interval(hours => v_win), 'expires_at', c.expires_at);
  end if;
  v_root := coalesce(c.root_id, c.id);
  select * into r from pipeline.data_intake_capabilities where id = v_root;
  if r.issued_at + make_interval(days => v_life) <= now() then
    return jsonb_build_object('ok', false, 'held', 'HELD:ROTATION_LIMIT', 'note', 'the capability chain reached data_intake.rotate_max_days; the Platform Admin issues a new one');
  end if;
  v_exp := least(now() + make_interval(hours => least(v_max, greatest(1, ceil(extract(epoch from (c.expires_at - c.issued_at)) / 3600)::int))), r.issued_at + make_interval(days => v_life));
  v_token := 'dic_' || encode(extensions.gen_random_bytes(32), 'hex');  -- 256 random bits; only its SHA-256 is kept
  insert into pipeline.data_intake_capabilities (token_sha256, country, provider_id, package, max_bytes, expires_at, issued_by, issue_reason,
                                                 submitter, domains, course_ids, any_package, provider_ids, root_id, rotated_from)
  values (encode(extensions.digest(v_token, 'sha256'), 'hex'), c.country, c.provider_id, c.package, c.max_bytes, v_exp, c.issued_by,
          left('rotated by its holder from ' || c.id || ': ' || coalesce(r.issue_reason, ''), 300), c.submitter, c.domains, c.course_ids, c.any_package, c.provider_ids, v_root, c.id)
  returning id into v_id;
  update pipeline.data_intake_capabilities set expires_at = least(expires_at, now() + make_interval(hours => v_ovl)) where id = c.id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('intake', 'data_intake_capability_rotated', 'pipeline.data_intake_capabilities',
          jsonb_build_object('capability_id', v_id, 'rotated_from', c.id, 'root_id', v_root, 'submitter', c.submitter, 'expires_at', v_exp, 'change', 's1388'), security.system_actor_id());
  return jsonb_build_object('ok', true, 'capability_id', v_id, 'token', v_token, 'expires_at', v_exp,
                            'previous_expires_at', least(c.expires_at, now() + make_interval(hours => v_ovl)), 'rotate_from', v_exp - make_interval(hours => v_win),
                            'chain_ends_at', r.issued_at + make_interval(days => v_life));
end $f$;
comment on function security.data_intake_capability_rotate_v1(uuid) is 'CF-247 s1388: the holder of a producer capability rotates it inside data_intake.rotate_window_hours of expiry: a new token with the same scope (shown once, to the holder), the old one ending after data_intake.rotate_overlap_hours, the chain ending data_intake.rotate_max_days after the first issue. One successor each; audited without the token.';
revoke all on function security.data_intake_capability_rotate_v1(uuid) from public, anon, authenticated;

-- 8. the intake service: rotate; a revoked chain; several providers; every domain with a writer
select pg_temp.s1388_patch('public.svc_data_intake_v1(text,jsonb)',
  array[
    $o$  if p_action not in ('gate', 'precheck_upload', 'upload', 'precheck_finalise', 'finalise', 'preview', 'status') then
    raise exception 'INVALID_INPUT: action is gate, precheck_upload, upload, precheck_finalise, finalise, preview or status';$o$,
    $o$    if v_cap.revoked_at is not null then return jsonb_build_object('ok', false, 'held', 'HELD:CAPABILITY_REVOKED'); end if;$o$,
    $o$      p_args := p_args || jsonb_build_object('country', v_cap.country, 'provider_id', v_cap.provider_id);
    else$o$,
    $o$  if p_action = 'gate' then
    return jsonb_build_object('ok', true, 'producer', v_sub, 'expires_at', v_exp,$o$,
    $o$      'scope', case when v_cap.id is null then null else jsonb_build_object('country', v_cap.country, 'provider_id', v_cap.provider_id,$o$,
    $o$  select count(*) filter (where coalesce(x->>'domain', '') not in ('aer', 'scholarship')),
         count(*) filter (where coalesce(x->>'domain', '') in ('aer', 'scholarship') and not (x->>'domain' = any(v_doms))),$o$,
    $o$'items_unsupported_domain', v_unsup, 'supported', jsonb_build_array('aer', 'scholarship'));$o$,
    $o$      if p_action <> 'gate' and left(coalesce(p_args->>'package', ''), length(v_cap.package) + 1) <> v_cap.package || '.' then$o$],
  array[
    $n$  if p_action not in ('gate', 'precheck_upload', 'upload', 'precheck_finalise', 'finalise', 'preview', 'status', 'rotate') then
    raise exception 'INVALID_INPUT: action is gate, precheck_upload, upload, precheck_finalise, finalise, preview, status or rotate';$n$,
    $n$    if v_cap.revoked_at is not null or exists (select 1 from pipeline.data_intake_capabilities x where coalesce(x.root_id, x.id) = coalesce(v_cap.root_id, v_cap.id) and x.revoked_at is not null) then
      return jsonb_build_object('ok', false, 'held', 'HELD:CAPABILITY_REVOKED');  -- s1388: revoking any capability of a rotated chain stops the chain
    end if;$n$,
    $n$      if v_cap.provider_ids is null then
        p_args := p_args || jsonb_build_object('country', v_cap.country, 'provider_id', v_cap.provider_id);
      elsif p_action not in ('gate', 'rotate') and not (coalesce(p_args->>'provider_id', '') = any (array(select x::text from unnest(v_cap.provider_ids) x))) then
        return jsonb_build_object('ok', false, 'held', 'HELD:PROVIDER_OUT_OF_SCOPE', 'providers', to_jsonb(v_cap.provider_ids));  -- s1388: several providers, one country
      else
        p_args := p_args || jsonb_build_object('country', v_cap.country);
      end if;
    else$n$,
    $n$  if p_action = 'rotate' then  -- s1388: the holder rotates its own capability (never a signed-in user's assignment)
    if v_cap.id is null then return jsonb_build_object('ok', false, 'held', 'HELD:CAPABILITY_REQUIRED'); end if;
    return security.data_intake_capability_rotate_v1(v_cap.id);
  end if;
  if p_action = 'gate' then
    return jsonb_build_object('ok', true, 'producer', v_sub, 'expires_at', v_exp,$n$,
    $n$      'scope', case when v_cap.id is null then null else jsonb_build_object('country', v_cap.country, 'provider_id', case when v_cap.provider_ids is null then v_cap.provider_id end,
                 'provider_ids', to_jsonb(v_cap.provider_ids), 'rotate_from', v_cap.expires_at - make_interval(hours => security.pipeline_num_v1('data_intake.rotate_window_hours', 12)::int),$n$,
    $n$  select count(*) filter (where not (coalesce(x->>'domain', '') = any (security.structured_intake_domains_v1()))),
         count(*) filter (where coalesce(x->>'domain', '') = any (security.structured_intake_domains_v1()) and not (x->>'domain' = any(v_doms))),$n$,
    $n$'items_unsupported_domain', v_unsup, 'supported', to_jsonb(security.structured_intake_domains_v1()));$n$,
    $n$      if p_action not in ('gate', 'rotate') and left(coalesce(p_args->>'package', ''), length(v_cap.package) + 1) <> v_cap.package || '.' then  -- s1388: rotation names no package$n$]);

-- 9. issue one capability for a producer's allocated providers (the Platform Admin, once; the holder rotates it)
create or replace function public.admin_data_intake_capability_issue_v3(p_submitter text, p_country text, p_provider_ids uuid[], p_domains text[],
  p_package text, p_hours int, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_by uuid; v_token text; v_id uuid; v_max int := security.pipeline_num_v1('data_intake.capability_max_hours', 48)::int; v_exp timestamptz;
        v_np int := security.pipeline_num_v1('data_intake.capability_max_providers', 50)::int;
        v_sub text := lower(btrim(coalesce(p_submitter, ''))); v_doms text[]; v_provs uuid[];
begin
  if coalesce(auth.role(), '') = 'service_role' or (auth.uid() is null and session_user = 'postgres') then v_by := security.system_actor_id();
  elsif auth.uid() is not null and security.current_role_rank() >= 6 then v_by := auth.uid();
  else raise exception 'platform admin required' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_reason)), 0) < 8 then raise exception 'INVALID_INPUT: a reason of at least 8 characters'; end if;
  if p_hours is null or p_hours < 1 or p_hours > v_max then raise exception 'INVALID_INPUT: hours 1 to %', v_max; end if;
  if v_sub !~ '^[a-z0-9][a-z0-9_-]{1,40}$' or v_sub = 'dot' or not exists (
       select 1 from pipeline.platform_toolset_settings s, jsonb_array_elements_text(case when jsonb_typeof(s.value) = 'array' then s.value else '[]'::jsonb end) e
        where s.toolset_key = 'pipeline' and s.key = 'data_intake.producers' and e = v_sub) then
    raise exception 'INVALID_INPUT: % is not a producer in data_intake.producers', v_sub;
  end if;
  if upper(coalesce(p_country, '')) !~ '^[A-Z]{2}$' or coalesce(p_package, '') !~ '^[a-z0-9][a-z0-9._-]{2,80}$' then
    raise exception 'INVALID_INPUT: country (2 letters) and a package prefix (3 to 81 lower-case letters, digits, dot, dash or underscore) are required';
  end if;
  v_provs := array(select distinct x from unnest(coalesce(p_provider_ids, '{}')) x where x is not null order by 1);
  if cardinality(v_provs) not between 1 and v_np then raise exception 'INVALID_INPUT: 1 to % providers', v_np; end if;
  if exists (select 1 from unnest(v_provs) x where not exists (select 1 from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = x and k.iso_alpha2 = upper(p_country))) then
    raise exception 'INVALID_INPUT: every provider is a provider in country %', upper(p_country);
  end if;
  select array_agg(distinct lower(d) order by lower(d)) into v_doms from unnest(coalesce(p_domains, array['aer']::text[])) d;
  if v_doms is null or not (v_doms <@ security.structured_intake_domains_v1()) then
    raise exception 'INVALID_INPUT: domains are among %', array_to_string(security.structured_intake_domains_v1(), ', ');
  end if;
  v_token := 'dic_' || encode(extensions.gen_random_bytes(32), 'hex');  -- 256 random bits; only its SHA-256 is kept
  v_exp := now() + make_interval(hours => p_hours);
  begin
    insert into pipeline.data_intake_capabilities (token_sha256, country, provider_id, package, max_bytes, expires_at, issued_by, issue_reason,
                                                   submitter, domains, course_ids, any_package, provider_ids)
    values (encode(extensions.digest(v_token, 'sha256'), 'hex'), upper(p_country), v_provs[1], p_package,
            least(security.pipeline_num_v1('data_intake.capability_max_bytes', 26214400), security.pipeline_num_v1('data_intake.max_bytes', 26214400))::bigint,
            v_exp, v_by, left(p_reason, 300), v_sub, v_doms, null, true, v_provs)
    returning id into v_id;
  exception when check_violation then
    raise exception 'INVALID_INPUT: domains % wait for their one-time schema step (PASTE-S1388-GDAM-DOMAINS)', array_to_string(v_doms, ', ');
  end;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('intake', 'data_intake_capability_issued', 'pipeline.data_intake_capabilities',
          jsonb_build_object('capability_id', v_id, 'submitter', v_sub, 'country', upper(p_country), 'providers', cardinality(v_provs), 'provider_ids', to_jsonb(v_provs),
                             'domains', to_jsonb(v_doms), 'package_prefix', p_package || '.', 'expires_at', v_exp, 'reason', left(p_reason, 300), 'change', 's1388'), v_by);
  return jsonb_build_object('capability_id', v_id, 'token', v_token, 'expires_at', v_exp, 'submitter', v_sub, 'country', upper(p_country),
                            'providers', cardinality(v_provs), 'domains', to_jsonb(v_doms), 'package_prefix', p_package || '.',
                            'rotate_from', v_exp - make_interval(hours => security.pipeline_num_v1('data_intake.rotate_window_hours', 12)::int),
                            'chain_ends_at', now() + make_interval(days => security.pipeline_num_v1('data_intake.rotate_max_days', 90)::int));
end $f$;
comment on function public.admin_data_intake_capability_issue_v3(text, text, uuid[], text[], text, int, text) is 'CF-247 s1388: issues one producer capability for up to data_intake.capability_max_providers providers of one country (Platform Admin, or the service role), domains among those with a writer, packages named <prefix>.<name>. The token is returned once; its holder rotates it (rotate_access) up to data_intake.rotate_max_days; revoke it with admin_data_intake_capability_revoke_v1.';
revoke all on function public.admin_data_intake_capability_issue_v3(text, text, uuid[], text[], text, int, text) from public, anon;
grant execute on function public.admin_data_intake_capability_issue_v3(text, text, uuid[], text[], text, int, text) to authenticated, service_role;

-- 10. what Data Delivery shows: receipt, evidence, admission, publication and holds
create or replace function public.admin_data_intake_status_v1() returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare v_open text[] := security.structured_intake_open_domains_v1(); v_n int := security.pipeline_num_v1('data_intake.status_recent_rows', 50)::int; v_out jsonb;
begin
  if not (coalesce(auth.role(), '') = 'service_role' or (auth.uid() is null and session_user = 'postgres') or coalesce(security.current_role_rank(), 0) >= 3) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  with it as (
    select i.*, co.course_code, co.publication_status cpub, pr.publication_status ppub, coalesce(pr.display_name, pr.canonical_name) provider_name,
           exists (select 1 from catalogue.course_entry_requirements r where r.id = any (i.row_ids) and r.status = 'active') aer_active
      from pipeline.structured_intake_items i left join catalogue.courses co on co.id = i.course_id left join catalogue.providers pr on pr.id = i.provider_id
  ), st as (
    select it.*,
           case when it.status = 'received' and not (it.domain = any (v_open)) then 'waiting_qualification'
                when it.status = 'admitted' or (it.status = 'proposed' and it.aer_active) then 'admitted'
                when it.status = 'proposed' then 'validated'
                else it.status end stage,
           it.status in ('proposed', 'compared', 'admitted', 'review') proved
      from it
  ), sp as (select st.*, st.stage = 'admitted' and st.cpub = 'published' and st.ppub = 'published' published from st)
  select jsonb_build_object('at', now(), 'open_domains', to_jsonb(v_open), 'domains_with_writer', to_jsonb(security.structured_intake_domains_v1()),
    'domains', (select coalesce(jsonb_agg(jsonb_build_object('domain', d, 'label', case d when 'aer' then 'Academic entry' when 'scholarship' then 'Scholarships'
                   when 'english' then 'English requirements' when 'fee' then 'Tuition fees' when 'intake' then 'Intakes' when 'deadline' then 'Application deadlines' else d end,
                   'writer', case d when 'aer' then 'structured intake proposal and AER machine rules' when 'scholarship' then 'held for the scholarship writers'
                   when 'english' then 'security.elr_det_record_v1' else 'security.fid_det_record_v1' end,
                   'open', d = any (v_open),
                   'received', (select count(*) from sp where sp.domain = d),
                   'waiting_qualification', (select count(*) from sp where sp.domain = d and sp.stage = 'waiting_qualification'),
                   'verifying', (select count(*) from sp where sp.domain = d and sp.stage in ('received', 'verifying')),
                   'validated', (select count(*) from sp where sp.domain = d and sp.proved),
                   'admitted', (select count(*) from sp where sp.domain = d and sp.stage = 'admitted'),
                   'published', (select count(*) from sp where sp.domain = d and sp.published),
                   'review', (select count(*) from sp where sp.domain = d and (sp.stage = 'review' or (sp.stage = 'validated' and exists (select 1 from pipeline.layer4_review_items l where l.id = sp.review_item_id and l.status = 'pending')))),
                   'compared', (select count(*) from sp where sp.domain = d and sp.stage = 'compared'),
                   'held', (select count(*) from sp where sp.domain = d and sp.stage = 'held'),
                   'rejected', (select count(*) from sp where sp.domain = d and sp.stage = 'rejected')) order by o), '[]'::jsonb)
                  from unnest(security.structured_intake_domains_v1()) with ordinality u(d, o)),
    'producers', (select coalesce(jsonb_agg(jsonb_build_object('capability_id', c.id, 'submitter', c.submitter, 'country', c.country,
                     'providers', coalesce(cardinality(c.provider_ids), 1), 'domains', to_jsonb(c.domains), 'expires_at', c.expires_at, 'last_used_at', c.last_used_at, 'uses', c.uses,
                     'rotated', c.root_id is not null) order by c.expires_at desc), '[]'::jsonb)
                    from pipeline.data_intake_capabilities c
                   where c.revoked_at is null and c.expires_at > now() and coalesce(c.submitter, 'dot') <> 'dot'
                     and not exists (select 1 from pipeline.data_intake_capabilities x where coalesce(x.root_id, x.id) = coalesce(c.root_id, c.id) and x.revoked_at is not null)),
    'recent', (select coalesce(jsonb_agg(z.j order by z.u desc), '[]'::jsonb) from (
                 select sp.updated_at u, jsonb_build_object('item_id', sp.id, 'submitter', sp.submitter, 'batch', sp.batch_ref, 'domain', sp.domain, 'provider', sp.provider_name,
                   'course_id', sp.course_id, 'course_code', sp.course_code, 'stage', sp.stage, 'reason', left(sp.status_reason, 300), 'received_at', sp.created_at, 'updated_at', sp.updated_at,
                   'evidence_ids', to_jsonb(sp.evidence_ids), 'review_item_id', sp.review_item_id, 'published', sp.published,
                   'writer', sp.verification->'admission'->>'writer', 'extractor', sp.verification->'admission'->>'extractor') j
                   from sp order by sp.updated_at desc limit v_n) z)) into v_out;
  return v_out;
end $f$;
comment on function public.admin_data_intake_status_v1() is 'CF-247 s1388: governed data admission (GDAM) on Data Delivery: by domain, the records received, waiting for qualification, verifying, validated (proved on stored copies), admitted, published (course and provider published), review (a genuine Layer 4 exception), compared, held and rejected; the active producer capabilities (never a token or its hash) and the most recent records (data_intake.status_recent_rows) with their evidence and writer.';
revoke all on function public.admin_data_intake_status_v1() from public, anon;
grant execute on function public.admin_data_intake_status_v1() to authenticated, service_role;

-- 11. the Catalogue's admission ledger lists GDAM admissions
select pg_temp.s1388_patch('security.course_admissions_v1()',
  array[$o$    from pipeline.manual_edit_log m where m.entity = 'course' and m.action in ('set_official_url', 'set_tuition')
$o$],
  array[$n$    from pipeline.manual_edit_log m where m.entity = 'course' and m.action in ('set_official_url', 'set_tuition')
  union all
  -- s1388: values admitted through governed data admission (GDAM) by the domain's writer, with the producer
  select i.course_id, i.updated_at, case i.domain when 'aer' then 'entry_requirements' when 'fee' then 'tuition' when 'intake' then 'intakes' else i.domain end,
         'gdam', i.evidence_ids[1], null, i.candidate->'facts', 'GDAM ' || i.submitter || ' (' || i.batch_ref || ')'
    from pipeline.structured_intake_items i
   where i.course_id is not null
     and (i.status = 'admitted' or (i.status = 'proposed' and exists (select 1 from catalogue.course_entry_requirements r where r.id = any (i.row_ids) and r.status = 'active')))
$n$]);

do $post$
declare v jsonb := security.consumer_api_check_v1(); b record;
begin
  select * into b from pg_temp.s1388_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> b.cron_before then raise exception 'post-check: active job count changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if security.structured_intake_open_domains_v1() <> array['aer', 'scholarship']::text[] then raise exception 'post-check: a domain was opened before its qualification'; end if;
  if md5(pg_get_functiondef('security.fid_det_record_v1(bigint,jsonb)'::regprocedure)) <> '5acc65934204882b4ce228343a5a4f73' then raise exception 'post-check: the fee writer changed'; end if;
end $post$;
