-- CF-247 gold1-fix items 8 and 9 (Platform Admin approval by name, 9 Dec 2026 about 22:00 AEDT, in chat: "gold1-fix engine: stop loops and silent
-- stalls"). Generic engine work: no university, host, course, amount, date or year is written here (Rule 0).
--
-- Item 8, calendar recorder (security.calendar_decision_record_v1, s1810 with s1824 and PR-A A6):
--   - It read only the latest capture of the calendar address, so a quote printed on an earlier capture of the same source could never be
--     recorded. Now it takes the newest capture whose stored text prints every quote given (else the newest, whose quotes then fail as before),
--     or a capture named by evidence id through security.calendar_decision_record_evidence_v1 (same source address only).
--   - GOLD2 D84: a calendar document the university's own stored page links to (it may sit on a document host) is accepted as the university's
--     source: when the address is not yet an intake-calendar source of the university and one of the university's own stored pages links it, it
--     is registered as one (found_via manual, noting the linking page) and recorded the same way. Every other check is unchanged.
-- Item 9, misrouted held class (security.workflow_close_held_v1 and security.workflow_park_refusal_v1): a held plan or ai_plan stage was
--   classed plan_gate_failure, whose test can never pass for it. It is now classed stall; NO_COURSE_PAGE_PATTERN stays plan_gate_failure.
--
-- Guards: each live body is md5-checked first, each edit point must be found exactly once, and each result is read back. G1: no new job. G2: no
-- operational value. G3: no consumer object. No spend. Nothing is dropped or deleted.
-- live md5 before (read 9 Dec 2026 22:50 AEDT): security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text) prosrc
--   bfe365ecb4f6e18d89de1d5d510797f0; security.workflow_close_held_v1(uuid,integer,text,text) e25eb3a023d751e322c57c0a69335f13;
--   security.workflow_park_refusal_v1(uuid,integer,text,text) 14b6d8b93474e3e72e466e68e5bc9543.
-- Replaces: security.calendar_decision_record_v1 (capture choice; linked calendar documents); security.workflow_close_held_v1 and
--   security.workflow_park_refusal_v1 (held plan stages are stalls)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure) <> 'bfe365ecb4f6e18d89de1d5d510797f0' then
    raise exception 'gold1-fix: security.calendar_decision_record_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_close_held_v1(uuid,integer,text,text)'::regprocedure) <> 'e25eb3a023d751e322c57c0a69335f13' then
    raise exception 'gold1-fix: security.workflow_close_held_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_park_refusal_v1(uuid,integer,text,text)'::regprocedure) <> '14b6d8b93474e3e72e466e68e5bc9543' then
    raise exception 'gold1-fix: security.workflow_park_refusal_v1 is not the expected live body';
  end if;
end
$do$;

-- true when the stored text prints every quote (and period_quote) given
create or replace function security.calendar_quotes_printed_v1(p_text text, p_quotes jsonb) returns boolean
language sql stable security definer set search_path to '' as $fn$
  select coalesce(p_text, '') <> '' and jsonb_typeof(p_quotes) = 'array'
     and not exists (select 1 from jsonb_array_elements(p_quotes) q
                      where not security.gdam_printed_v1(p_text, btrim(coalesce(q ->> 'quote', '')))
                         or (btrim(coalesce(q ->> 'period_quote', '')) <> '' and not security.gdam_printed_v1(p_text, btrim(q ->> 'period_quote'))))
$fn$;
revoke all on function security.calendar_quotes_printed_v1(text,jsonb) from public, anon, authenticated, service_role;

-- GOLD2 D84: the university's own stored page that links the address (same address, scheme, www, query and trailing slash ignored), or null
create or replace function security.calendar_source_linked_from_own_v1(p_provider uuid, p_url text) returns text
language sql stable security definer set search_path to '' as $fn$
  with k as (select lower(regexp_replace(regexp_replace(regexp_replace(btrim(coalesce(p_url, '')), '^https?://(www[.])?', '', 'i'), '[?#].*$', ''), '/+$', '')) key),
  pages as (
    select e.id, e.source_url, e.content_hash, e.captured_at from pipeline.evidence_artifacts e
     where e.storage_path is not null
       and (e.entity_id = p_provider or e.entity_id in (select c.id from catalogue.courses c where c.provider_id = p_provider)
            or e.metadata ->> 'provider_id' = p_provider::text))
  select p.source_url from pages p, k
   where k.key <> '' and security.provider_page_host_v1(p_provider, p.source_url) = 'own'
     and exists (select 1 from pipeline.reader_job_results x
                  cross join lateral jsonb_array_elements(case when jsonb_typeof(x.output -> 'links') = 'array' then x.output -> 'links' else '[]'::jsonb end) l
                  where x.evidence_id = p.id and x.route = 'page_text_v1' and x.status = 'ok' and x.evidence_sha256 is not distinct from p.content_hash
                    and lower(regexp_replace(regexp_replace(regexp_replace(btrim(coalesce(l ->> 'href', '')), '^https?://(www[.])?', '', 'i'), '[?#].*$', ''), '/+$', '')) = k.key)
   order by p.captured_at desc nulls last, p.id limit 1
$fn$;
revoke all on function security.calendar_source_linked_from_own_v1(uuid,text) from public, anon, authenticated, service_role;

-- record a calendar decision from a named capture of the same source address
create or replace function security.calendar_decision_record_evidence_v1(p_provider uuid, p_edition integer, p_url text, p_quotes jsonb, p_reason text,
  p_approved_by text, p_evidence uuid) returns jsonb
language plpgsql security definer set search_path to '' as $fn$
declare r jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_evidence is null then raise exception 'INVALID_INPUT: name the stored capture (evidence id)' using errcode = '22023'; end if;
  perform set_config('cf.calendar_record_evidence', p_evidence::text, true);
  r := security.calendar_decision_record_v1(p_provider, p_edition, p_url, p_quotes, p_reason, p_approved_by);
  perform set_config('cf.calendar_record_evidence', '', true);
  return r;
end $fn$;
revoke all on function security.calendar_decision_record_evidence_v1(uuid,integer,text,jsonb,text,text,uuid) from public, anon, authenticated;
grant execute on function security.calendar_decision_record_evidence_v1(uuid,integer,text,jsonb,text,text,uuid) to service_role;

do $do$
declare
  v_def text := pg_get_functiondef('security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure);
  v_old text[] := array[$a$  v_prop uuid; v_before jsonb; v_after jsonb; v_old record;
$a$,
$a$  if fs.id is null then raise exception 'INVALID_INPUT: this address is not an intake calendar source of the provider' using errcode = '22023'; end if;
$a$,
$a$   order by e.captured_at desc nulls last, e.id limit 1;
  if ev.id is null then raise exception 'INVALID_INPUT: no stored page text for this address' using errcode = '22023'; end if;
$a$];
  v_new text[] := array[$b$  v_prop uuid; v_before jsonb; v_after jsonb; v_old record;
  v_named text := nullif(current_setting('cf.calendar_record_evidence', true), '');  -- gold1-fix item 8: a named capture of the same source
  v_linked text;  -- gold1-fix item 8: the university's own page that links the calendar document
$b$,
$b$  -- gold1-fix item 8 (GOLD2 D84): a calendar document that the university's own stored page links to is the university's source too (it may sit on
  -- a document host); it is registered as the university's intake-calendar source, noting the page that links it
  if fs.id is null then
    v_linked := security.calendar_source_linked_from_own_v1(p_provider, p_url);
    if v_linked is not null then
      insert into pipeline.provider_fact_sources (provider_id, kind, url, found_via, status, decision_note)
      values (p_provider, 'intake_calendar', btrim(p_url), 'manual', 'found', 'linked from the university''s own page ' || v_linked || ' (GOLD2 D84)')
      on conflict (provider_id, kind, url) do nothing;
      select f.* into fs from pipeline.provider_fact_sources f where f.provider_id = p_provider and f.kind = 'intake_calendar' and f.url = btrim(p_url);
    end if;
  end if;
  if fs.id is null then raise exception 'INVALID_INPUT: this address is not an intake calendar source of the provider' using errcode = '22023'; end if;
$b$,
$b$     and (v_named is null or e.id::text = v_named)  -- gold1-fix item 8
   -- gold1-fix item 8: the newest capture whose stored text prints every quote given, else the newest capture (whose quotes then fail as before)
   order by security.calendar_quotes_printed_v1(r.output ->> 'text', p_quotes) desc, e.captured_at desc nulls last, e.id limit 1;
  if ev.id is null and v_named is not null then
    raise exception 'INVALID_INPUT: evidence % is not a stored capture of this address with page text', v_named using errcode = '22023';
  end if;
  if ev.id is null then raise exception 'INVALID_INPUT: no stored page text for this address' using errcode = '22023'; end if;
$b$];
  i integer;
begin
  for i in 1 .. cardinality(v_old) loop
    if (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]) <> 1 then
      raise exception 'gold1-fix item 8: edit point % of security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text) is not found exactly once', i;
    end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
end
$do$;
do $do$
begin
  if position('security.calendar_quotes_printed_v1(r.output ->> ''text'', p_quotes)' in (select prosrc from pg_proc where oid = 'security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure)) = 0
     or position('security.calendar_source_linked_from_own_v1(p_provider, p_url)' in (select prosrc from pg_proc where oid = 'security.calendar_decision_record_v1(uuid,integer,text,jsonb,text,text)'::regprocedure)) = 0 then
    raise exception 'gold1-fix item 8: security.calendar_decision_record_v1 read-back failed';
  end if;
end
$do$;

do $do$
declare
  v_def text := pg_get_functiondef('security.workflow_close_held_v1(uuid,integer,text,text)'::regprocedure);
  v_old text[] := array[$a$  v_class := case when p_stage in ('plan', 'ai_plan') or p_reason = 'NO_COURSE_PAGE_PATTERN' then 'plan_gate_failure' else 'stall' end;
$a$];
  v_new text[] := array[$b$  -- gold1-fix item 9: a held plan or ai_plan stage is a stall (its plan_gate_failure test could never pass); a missing course page pattern stays a plan gate failure
  v_class := case when p_reason = 'NO_COURSE_PAGE_PATTERN' then 'plan_gate_failure' else 'stall' end;
$b$];
  i integer;
begin
  for i in 1 .. cardinality(v_old) loop
    if (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]) <> 1 then
      raise exception 'gold1-fix item 9: edit point % of security.workflow_close_held_v1(uuid,integer,text,text) is not found exactly once', i;
    end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
  if md5((select prosrc from pg_proc where oid = 'security.workflow_close_held_v1(uuid,integer,text,text)'::regprocedure)) <> 'db1e3c2faf773990e19de2f24623e34d' then
    raise exception 'gold1-fix item 9: security.workflow_close_held_v1(uuid,integer,text,text) read-back is not the intended body';
  end if;
end
$do$;

do $do$
declare
  v_def text := pg_get_functiondef('security.workflow_park_refusal_v1(uuid,integer,text,text)'::regprocedure);
  v_old text[] := array[$a$    when p_reason='NO_COURSE_PAGE_PATTERN' or p_stage='plan' or p_stage='ai_plan' then 'plan_gate_failure'
$a$];
  v_new text[] := array[$b$    when p_reason='NO_COURSE_PAGE_PATTERN' then 'plan_gate_failure'
    when p_stage in ('plan','ai_plan') then 'stall'  -- gold1-fix item 9: its plan_gate_failure test could never pass
$b$];
  i integer;
begin
  for i in 1 .. cardinality(v_old) loop
    if (length(v_def) - length(replace(v_def, v_old[i], ''))) / length(v_old[i]) <> 1 then
      raise exception 'gold1-fix item 9: edit point % of security.workflow_park_refusal_v1(uuid,integer,text,text) is not found exactly once', i;
    end if;
    v_def := replace(v_def, v_old[i], v_new[i]);
  end loop;
  execute v_def;
  if md5((select prosrc from pg_proc where oid = 'security.workflow_park_refusal_v1(uuid,integer,text,text)'::regprocedure)) <> 'ba7e4c53dcb122f259102c83ae44a7fa' then
    raise exception 'gold1-fix item 9: security.workflow_park_refusal_v1(uuid,integer,text,text) read-back is not the intended body';
  end if;
end
$do$;
