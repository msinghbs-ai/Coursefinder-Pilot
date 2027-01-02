-- CF-247 s2396 Identity-NamedDecision (engine test 6; named by COORD-S1 2 Jan 2027 15:43 and 16:45; Platform Admin 2 Jan 2027 17:18; author lane S2-Build-2).
-- Generic engine: no university, country, course, address, sentence or date. A university can print another name on a course's page than the register holds. Steps 1 to 3 of the identity then end with "nothing proves
-- this course", and a tie made by hand is no proof. Step 4 was always named as a person's decision; until now it had no place to be recorded.
--   1. pipeline.course_identity_decisions: one decision names the course, the page's address, the stored copy it was read on, a sentence printed there, who decided and who checked it (two different names), and why.
--      When that sentence does not print the course's own name, a second sentence on another own page of the university must link the two names.
--   2. security.course_identity_outcome_v2 reads it last, and only where steps 1 to 3 refuse for want of proof. A hold (another course's code, an ambiguity, a label not read) is never overruled. The sentence must
--      stand on the copy that is judged, so a newer copy keeps the proof only while the page still prints it.
--   3. security.course_identity_decide_v1 records (or, without p_apply, only says what it would do) and security.course_identity_decision_withdraw_v1 takes it back; each leaves a receipt.
-- Unchanged: the domestic-page refusal, manual locks, the audience, year and quote checks of every writer. At the merge the list is empty, so no outcome changes. Consumer API: untouched (G3). Nothing dropped or deleted. No job.
-- Replaces: security.course_identity_outcome_v2 (md5 29704537), by exact replacements, each found once
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2396-identity-named-decision-contract.spec.mjs; rolled-back database test supabase/tests/s2396_identity_named_decision.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

create table pipeline.course_identity_decisions (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid not null references catalogue.courses(id),
  url text not null,
  evidence_id uuid not null references pipeline.evidence_artifacts(id),
  content_hash text not null,
  quote text not null,
  support_evidence_id uuid references pipeline.evidence_artifacts(id),
  support_quote text,
  reason text not null,
  decided_by text not null,
  checked_by text not null,
  decided_at timestamptz not null default now(),
  withdrawn_at timestamptz,
  withdrawn_by text,
  withdrawn_reason text,
  constraint course_identity_decisions_support_whole check ((support_evidence_id is null) = (support_quote is null)),
  constraint course_identity_decisions_two_people check (lower(btrim(decided_by)) <> lower(btrim(checked_by))),
  constraint course_identity_decisions_withdrawn_whole check ((withdrawn_at is null) = (withdrawn_by is null) and (withdrawn_at is null) = (withdrawn_reason is null))
);
comment on table pipeline.course_identity_decisions is 'CF-247 s2396: identity step 4. One row per recorded decision that a page is a course''s own page although it prints another name: the page, the stored copy, the printed sentence (and the second page that links the names, where the sentence does not print the course''s own), who decided, who checked. Read by security.course_identity_outcome_v2 only where steps 1 to 3 find no proof. Withdrawn, never deleted.';
create unique index course_identity_decisions_one_live on pipeline.course_identity_decisions (provider_id, url) where withdrawn_at is null;
create index course_identity_decisions_course on pipeline.course_identity_decisions (course_id);
alter table pipeline.course_identity_decisions enable row level security;
revoke all on pipeline.course_identity_decisions from public, anon, authenticated;
grant select on pipeline.course_identity_decisions to service_role;

-- the course a live decision names for this page, when its sentence stands on the copy judged; null otherwise, and when decisions disagree
create or replace function security.course_identity_named_v1(p_provider uuid, p_url text, p_text text)
returns uuid language sql stable security definer set search_path = '' as $$
  select (array_agg(distinct d.course_id))[1]
    from pipeline.course_identity_decisions d
    join catalogue.courses c on c.id = d.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
   where d.provider_id = p_provider and d.withdrawn_at is null
     and (d.url = p_url or security.d74_same_course_page_v1(p_provider, d.url, p_url))
     and strpos(regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g'), d.quote) > 0
  having count(distinct d.course_id) = 1
$$;
comment on function security.course_identity_named_v1(uuid, text, text) is 'CF-247 s2396: identity step 4, the recorded decision for one page; null when there is none, when its sentence is no longer printed, or when two disagree.';
revoke all on function security.course_identity_named_v1(uuid, text, text) from public, anon, authenticated;
grant execute on function security.course_identity_named_v1(uuid, text, text) to service_role;

do $edit$
declare
  fn constant regprocedure := 'security.course_identity_outcome_v2(uuid,uuid)'::regprocedure;
  a text[] := array[
    $a$v_ncand int := 0; v_label jsonb;$a$,
    $a$--   4 (several attributes) is never decided here: it is a COORD-S1 decision.$a$,
    $a$  if cardinality(v_titles) = 0 then
$a$,
    $a$  return query select case when v_pool is null then 'refuse' else 'hold' end::text,
                      case when v_pool is null then 'no_identity_proof'$a$];
  b text[] := array[
    $b$v_ncand int := 0; v_label jsonb; v_named uuid;$b$,
    $b$--   4 a recorded decision (CF-247 s2396, pipeline.course_identity_decisions): only where steps 1 to 3 refuse for want of proof, never over a hold.$b$,
    $b$  if cardinality(v_titles) = 0 then
    if v_pool is null then v_named := security.course_identity_named_v1(p_provider, e.source_url, v_text); end if;  -- CF-247 s2396
    if v_named is not null then return query select 'matched'::text, null::text, v_named, 'named_decision'::text, 4, null::text; return; end if;
$b$,
    $b$  if v_pool is null then v_named := security.course_identity_named_v1(p_provider, e.source_url, v_text); end if;  -- CF-247 s2396
  if v_named is not null then return query select 'matched'::text, null::text, v_named, 'named_decision'::text, 4, null::text; return; end if;
  return query select case when v_pool is null then 'refuse' else 'hold' end::text,
                      case when v_pool is null then 'no_identity_proof'$b$];
  d text; n text; i int;
begin
  d := pg_get_functiondef(fn);
  if md5(d) is distinct from '2970453732e470e2f4e64b1bd67006aa' then raise exception 's2396 pre-flight: % is not the definition this change reads', fn; end if;
  n := d;
  for i in 1 .. array_length(a, 1) loop
    if (length(n) - length(replace(n, a[i], ''))) / length(a[i]) <> 1 then raise exception 's2396: place % is not found exactly once', i; end if;
    n := replace(n, a[i], b[i]);
  end loop;
  execute n;
  n := pg_get_functiondef(fn);
  for i in reverse array_length(a, 1) .. 1 loop n := replace(n, b[i], a[i]); end loop;
  if n is distinct from d then raise exception 's2396 read-back: more than the four places changed'; end if;
end $edit$;

-- Records one decision, or with p_apply false says what it would do. Refused by name, never by guess.
create or replace function security.course_identity_decide_v1(p_course uuid, p_evidence uuid, p_quote text, p_reason text, p_decided_by text, p_checked_by text, p_apply boolean default false, p_support uuid default null, p_support_quote text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c record; e record; o record; v_text text; v_q text := btrim(regexp_replace(coalesce(p_quote, ''), '\s+', ' ', 'g')); v_why text; v_other uuid; v_id uuid; v_ev bigint;
        z record; v_sq text := nullif(btrim(regexp_replace(coalesce(p_support_quote, ''), '\s+', ' ', 'g')), ''); v_stext text;
begin
  if coalesce(auth.role(), '') <> 'service_role' and current_user <> 'postgres' then raise exception 'service role required' using errcode = '42501'; end if;
  select x.id, x.provider_id, x.canonical_title, x.lifecycle_status into c from catalogue.courses x where x.id = p_course;
  select null::uuid id into z;
  select x.id, x.source_url, x.content_hash into e from pipeline.evidence_artifacts x where x.id = p_evidence and x.storage_path is not null and x.content_hash is not null;
  loop  -- one pass; each check leaves with its reason
    if nullif(btrim(p_reason), '') is null or nullif(btrim(p_decided_by), '') is null or nullif(btrim(p_checked_by), '') is null then v_why := 'REASON_DECIDER_AND_CHECKER_REQUIRED'; exit; end if;
    if lower(btrim(p_decided_by)) = lower(btrim(p_checked_by)) then v_why := 'DECIDER_IS_THE_CHECKER'; exit; end if;
    if c.id is null or c.lifecycle_status is distinct from 'active' then v_why := 'COURSE_NOT_ACTIVE'; exit; end if;
    if e.id is null then v_why := 'NO_STORED_COPY'; exit; end if;
    if length(v_q) not between 20 and 500 then v_why := 'QUOTE_LENGTH'; exit; end if;  -- fixed: input-safety bound
    if security.provider_page_host_v1(c.provider_id, e.source_url) is distinct from 'own' then v_why := 'NOT_THE_UNIVERSITYS_OWN_PAGE'; exit; end if;
    if security.d74_domestic_course_url_v2(c.provider_id, e.source_url) then v_why := 'DOMESTIC_PAGE'; exit; end if;
    -- the signed reading of these very bytes prints the sentence
    select r.output->>'text' into v_text from pipeline.reader_job_results r
     where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
       and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
     order by r.recorded_at desc limit 1;
    if nullif(v_text, '') is null then v_why := 'COPY_NOT_READ'; exit; end if;
    if strpos(regexp_replace(v_text, '\s+', ' ', 'g'), v_q) = 0 then v_why := 'QUOTE_NOT_ON_THE_COPY'; exit; end if;
    -- the decision fills a missing proof only; it never overrules a hold or another course's proof
    select * into o from security.course_identity_outcome_v2(c.provider_id, e.id);
    if o.outcome = 'matched' then v_why := case when o.course_id = c.id then 'ALREADY_PROVED' else 'PAGE_PROVES_ANOTHER_COURSE' end; exit; end if;
    if o.outcome is distinct from 'refuse' or coalesce(o.reason, '') not in ('no_identity_proof', 'no_identity_printed') then v_why := 'PAGE_HELD_' || upper(coalesce(o.reason, 'NO_OUTCOME')); exit; end if;
    -- the page is the course's bound page, and no other course's
    if not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound' and security.d74_same_course_page_v1(c.provider_id, g.url, e.source_url)) then v_why := 'NOT_THE_COURSES_BOUND_PAGE'; exit; end if;
    select g.course_id into v_other from pipeline.coverage_course_pages g where g.provider_id = c.provider_id and g.course_id <> c.id and g.status = 'bound'
       and security.d74_same_course_page_v1(c.provider_id, g.url, e.source_url) limit 1;
    if v_other is not null then v_why := 'PAGE_IS_ALSO_ANOTHER_COURSES'; exit; end if;
    -- the sentence belongs to this page: one printed on another course's page (a menu, a footer) says nothing about the course
    select g.course_id into v_other from pipeline.coverage_course_pages g join pipeline.evidence_artifacts x on x.id = g.evidence_id
      join lateral (select r.output->>'text' t from pipeline.reader_job_results r where r.evidence_id = x.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = x.content_hash
                     order by r.recorded_at desc limit 1) tx on true
     where g.provider_id = c.provider_id and g.course_id <> c.id and g.status = 'bound' and strpos(regexp_replace(tx.t, '\s+', ' ', 'g'), v_q) > 0 limit 1;
    if v_other is not null then v_why := 'QUOTE_STANDS_ON_ANOTHER_COURSES_PAGE'; exit; end if;
    -- a sentence without the course's own name does not say whose page it is: then a second sentence, on another own page of the university, must link the two names
    if p_support is null and v_sq is null and strpos(security.course_identity_title_key_v1(v_q), security.course_identity_title_key_v1(c.canonical_title)) = 0 then v_why := 'SECOND_PAGE_REQUIRED'; exit; end if;
    if p_support is not null or v_sq is not null then
      select x.id, x.source_url, x.content_hash, x.entity_id, x.metadata, x.storage_path, x.valid_to into z from pipeline.evidence_artifacts x where x.id = p_support;
      if z.id is null or v_sq is null or z.storage_path is null or z.content_hash is null or z.valid_to <= now() or length(v_sq) not between 20 and 500  -- fixed: input-safety bound
         or security.provider_page_host_v1(c.provider_id, z.source_url) is distinct from 'own' or pipeline.evidence_provider_v1(z.entity_id, z.metadata, z.id) is distinct from c.provider_id then v_why := 'SECOND_PAGE_NOT_USABLE'; exit; end if;
      select s.txt into v_stext from security.signed_page_text_v1(z.id, z.content_hash) s;
      if v_stext is null or strpos(regexp_replace(v_stext, '\s+', ' ', 'g'), v_sq) = 0 then v_why := 'SECOND_QUOTE_NOT_ON_ITS_PAGE'; exit; end if;
    end if;
    exit;
  end loop;
  if v_why is not null then return jsonb_strip_nulls(jsonb_build_object('recorded', false, 'refused', v_why, 'course_id', p_course, 'evidence_id', p_evidence, 'other_course', v_other)); end if;
  if not coalesce(p_apply, false) then
    return jsonb_build_object('recorded', false, 'would_record', true, 'course_id', c.id, 'course', c.canonical_title, 'url', e.source_url, 'evidence_id', e.id, 'quote', v_q, 'support_evidence_id', z.id, 'support_quote', v_sq);
  end if;
  insert into pipeline.course_identity_decisions (provider_id, course_id, url, evidence_id, content_hash, quote, support_evidence_id, support_quote, reason, decided_by, checked_by)
  values (c.provider_id, c.id, e.source_url, e.id, e.content_hash, v_q, p_support, v_sq, btrim(p_reason), btrim(p_decided_by), btrim(p_checked_by)) returning id into v_id;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('identity', 'named_decision', 'course: ' || c.id, jsonb_build_object('decision_id', v_id, 'course_id', c.id, 'provider_id', c.provider_id, 'url', e.source_url, 'evidence_id', e.id, 'sha256', e.content_hash,
          'quote', v_q, 'support_evidence_id', p_support, 'support_quote', v_sq, 'reason', p_reason, 'decided_by', p_decided_by, 'checked_by', p_checked_by, 'before', o.reason, 'reversible', true, 'reverse', jsonb_build_object('withdraw', v_id))) returning id into v_ev;
  return jsonb_build_object('recorded', true, 'decision_id', v_id, 'receipt', v_ev, 'course_id', c.id, 'url', e.source_url, 'evidence_id', e.id);
end $$;
comment on function security.course_identity_decide_v1(uuid, uuid, text, text, text, text, boolean, uuid, text) is
  'CF-247 s2396: records that a page is a course''s own although it prints another name, on a sentence of the stored copy, decided and checked by two. p_apply false only says what it would do.';
revoke all on function security.course_identity_decide_v1(uuid, uuid, text, text, text, text, boolean, uuid, text) from public, anon, authenticated;
grant execute on function security.course_identity_decide_v1(uuid, uuid, text, text, text, text, boolean, uuid, text) to service_role;

create or replace function security.course_identity_decision_withdraw_v1(p_decision uuid, p_reason text, p_by text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d pipeline.course_identity_decisions; v_ev bigint;
begin
  if coalesce(auth.role(), '') <> 'service_role' and current_user <> 'postgres' then raise exception 'service role required' using errcode = '42501'; end if;
  if nullif(btrim(p_reason), '') is null or nullif(btrim(p_by), '') is null then raise exception 'INVALID_INPUT: a reason and a name are required' using errcode = '22023'; end if;
  update pipeline.course_identity_decisions x set withdrawn_at = now(), withdrawn_by = btrim(p_by), withdrawn_reason = btrim(p_reason) where x.id = p_decision and x.withdrawn_at is null returning * into d;
  if d.id is null then return jsonb_build_object('withdrawn', false, 'refused', 'NO_LIVE_DECISION'); end if;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('identity', 'named_decision_withdrawn', 'course: ' || d.course_id, jsonb_build_object('decision_id', d.id, 'course_id', d.course_id, 'provider_id', d.provider_id, 'url', d.url, 'reason', p_reason, 'by', p_by)) returning id into v_ev;
  return jsonb_build_object('withdrawn', true, 'decision_id', d.id, 'receipt', v_ev);
end $$;
comment on function security.course_identity_decision_withdraw_v1(uuid, text, text) is 'CF-247 s2396: takes a recorded identity decision back. Values written while it stood are not changed; the next read finds no proof.';
revoke all on function security.course_identity_decision_withdraw_v1(uuid, text, text) from public, anon, authenticated;
grant execute on function security.course_identity_decision_withdraw_v1(uuid, text, text) to service_role;
