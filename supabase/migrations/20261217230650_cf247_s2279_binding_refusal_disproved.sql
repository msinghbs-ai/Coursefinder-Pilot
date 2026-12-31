-- CF-247 s2279 Binding-RefusalDisprovedByOwnCode (approved by COORD-S1, release 456 §2; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, code or word.
--   The binding check refuses a page for a course once and for all (pipeline.page_rejections, source binding_check): by its address, title, level, version or because several courses share it.
--   A newer stored copy of that address may print the course's own register code as the page's own. Then the refusal is wrong, and until now nothing could lift it.
--   When the address is bound to the course again, the newest stored copy taken after the refusal is asked with the one identity function (security.course_identity_outcome_v2, step 1: every
--   register code of the page is this course's, or its own-code label names it where the university has that rule). If it proves the course, the refusal gives way: the row stays, with the copy
--   and the proof beside it. If a later copy no longer proves it, the check refuses again and that refusal stands from then on.
--   Never lifted: a person's refusal or any other source; a block (pipeline.course_page_blocks); a refusal for the page's year, audience, university or search address.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: security.page_refused_v1, security.binding_refusal_route_v1, security.coverage_page_refused_host_guard (edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2279-binding-refusal-disproved-contract.spec.mjs; rolled-back database test supabase/tests/s2279_binding_refusal_disproved.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values ('security.page_refused_v1(uuid,text)', 'cdf285bf6d1b43310bd37acc17787425'),
      ('security.binding_refusal_route_v1(uuid,text,jsonb,text,uuid)', '0a56c9ebc0839a9f87c84e43b627821f'),
      ('security.coverage_page_refused_host_guard()', '965c80b1c5e258c1f5795c79ea9d79ec')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2279 pre-flight: % is not the live definition this change edits', f.sig; end if;
  end loop;
end $pre$;

-- the proof, read only: null when the refusal still stands
create or replace function security.page_refusal_disproof_v1(p_course uuid, p_url text)
 returns jsonb language plpgsql stable security definer set search_path = ''
as $f$
declare r record; e record; o record;
begin
  select x.url, x.provider_id, x.rejected_at, x.signals->>'rule' rule into r from pipeline.page_rejections x where x.course_id = p_course and x.url = p_url and x.source = 'binding_check';
  if r.url is null or not security.page_refusal_identity_rule_v1(r.rule)
     or exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course and b.url = p_url) then return null; end if;
  -- the newest open copy of exactly this address, filed under the course or its university, decides alone: an older one never stands in for it
  select a.id, a.content_hash, coalesce(a.captured_at, a.created_at) at into e from pipeline.evidence_artifacts a
   where lower(a.source_url) = lower(p_url) and a.source_url = p_url and a.storage_path is not null and a.content_hash is not null and a.valid_to is null
     and (a.entity_id = p_course or a.entity_id = r.provider_id or (a.entity_id is null and a.metadata->>'provider_id' = r.provider_id::text))
     and coalesce(a.evidence_type, '') <> 'provider_course_page_text'
   order by coalesce(a.captured_at, a.created_at) desc, a.created_at desc limit 1;
  if e.id is null or e.at <= r.rejected_at then return null; end if;
  select * into o from security.course_identity_outcome_v2(r.provider_id, e.id);
  if o.outcome is distinct from 'matched' or o.step is distinct from 1 or o.course_id is distinct from p_course then return null; end if;
  return jsonb_build_object('evidence_id', e.id, 'content_hash', e.content_hash, 'captured_at', e.at, 'basis', o.basis, 'scheme', o.scheme, 'rule', r.rule);
end $f$;

-- the rules of the binding check that judge whose page it is (security.course_page_check_v1); a refusal for any other reason is not answered by a code
create or replace function security.page_refusal_identity_rule_v1(p_rule text)
 returns boolean language sql immutable set search_path = ''
as $f$ select coalesce(p_rule in ('shared_page', 'other_code', 'level', 'variant', 'sibling', 'name', 'campus', 'printed_other_code'), false) $f$;

-- writes the proof beside the refusal; true when the refusal gives way
create or replace function security.page_refusal_disprove_v1(p_course uuid, p_url text)
 returns boolean language plpgsql security definer set search_path = ''
as $f$
declare v jsonb := security.page_refusal_disproof_v1(p_course, p_url);
begin
  if v is null then return false; end if;
  update pipeline.page_rejections r set signals = coalesce(r.signals, '{}'::jsonb) || jsonb_build_object('disproved', v || jsonb_build_object('at', now()))
   where r.course_id = p_course and r.url = p_url and r.source = 'binding_check';
  return found;
end $f$;

-- the check asked again on a page whose refusal gave way: the proof must still hold on the newest copy, and answers only a rule about whose page it is
create or replace function security.page_refusal_disproof_holds_v1(p_course uuid, p_url text, p_rule text)
 returns boolean language sql stable security definer set search_path = ''
as $f$
  select security.page_refusal_identity_rule_v1(p_rule)
     and exists (select 1 from pipeline.page_rejections r where r.course_id = p_course and r.url = p_url and r.source = 'binding_check' and r.signals ? 'disproved')
     and security.page_refusal_disproof_v1(p_course, p_url) is not null
$f$;

-- for a lane, read only: the refusals of one university that would give way when the address is bound to the course again
create or replace function security.page_refusals_disproved_v1(p_provider uuid)
 returns table(course_id uuid, url text, rule text, evidence_id uuid, captured_at timestamptz, basis text, already boolean)
 language sql stable security definer set search_path = ''
as $f$
  select r.course_id, r.url, r.signals->>'rule', (d.v->>'evidence_id')::uuid, (d.v->>'captured_at')::timestamptz, d.v->>'basis', r.signals ? 'disproved'
    from pipeline.page_rejections r join catalogue.courses c on c.id = r.course_id and c.lifecycle_status = 'active'
    cross join lateral (select security.page_refusal_disproof_v1(r.course_id, r.url) v offset 0) d
   where r.provider_id = p_provider and r.source = 'binding_check' and security.page_refusal_identity_rule_v1(r.signals->>'rule') and d.v is not null
   order by r.course_id, r.url
$f$;

revoke all on function security.page_refusal_disproof_v1(uuid, text), security.page_refusal_identity_rule_v1(text), security.page_refusal_disprove_v1(uuid, text),
  security.page_refusal_disproof_holds_v1(uuid, text, text), security.page_refusals_disproved_v1(uuid) from public, anon, authenticated;
grant execute on function security.page_refusal_disproof_v1(uuid, text), security.page_refusal_disproof_holds_v1(uuid, text, text), security.page_refusals_disproved_v1(uuid) to service_role;

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('security.page_refused_v1(uuid,text)'::regprocedure);
  a := $a$  select exists (select 1 from pipeline.page_rejections r where r.course_id = p_course and r.url = p_url)
$a$;
  b := $b$  -- CF-247 s2279: an automatic refusal that a newer copy disproved (its own code) no longer stands; a person's, and every other source, always does
  select exists (select 1 from pipeline.page_rejections r where r.course_id = p_course and r.url = p_url and not (r.source = 'binding_check' and r.signals ? 'disproved'))
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2279: a statement to change in % is not found exactly once', 'page_refused_v1'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.binding_refusal_route_v1(uuid,text,jsonb,text,uuid)'::regprocedure);
  a := $a$  on conflict (course_id, url) do nothing;
$a$;
  b := $b$  -- CF-247 s2279: a refusal that had been disproved and is found again stands again, from now, with the earlier refusal and its proof kept beside it
  on conflict (course_id, url) do update set reason = excluded.reason, evidence_id = excluded.evidence_id, rejected_at = now(),
          signals = excluded.signals || jsonb_build_object('earlier', page_rejections.signals || jsonb_build_object('reason', page_rejections.reason, 'rejected_at', page_rejections.rejected_at))
    where page_rejections.source = 'binding_check' and page_rejections.signals ? 'disproved';
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2279: a statement to change in % is not found exactly once', 'binding_refusal_route_v1'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('security.coverage_page_refused_host_guard()'::regprocedure);
  a := $a$    if v_new_evidence and security.page_refused_v1(new.course_id, new.url) then
$a$;
  b := $b$    -- CF-247 s2279: an automatic refusal gives way when a newer stored copy of the address proves the course by its own register code; the refusal stays on file with that proof
    if v_new_evidence and security.page_refused_v1(new.course_id, new.url) and not security.page_refusal_disprove_v1(new.course_id, new.url) then
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2279: a statement to change in % is not found exactly once', 'coverage_page_refused_host_guard'; end if;
  d := replace(d, a, b);
  a := $a$      if v_chk->>'verdict' = 'refuse' then
$a$;
  b := $b$      -- s2279: the same proof stands against the same check asked again, only for the rules that judge whose page it is, and only while the newest copy still proves it
      if v_chk->>'verdict' = 'refuse' and not security.page_refusal_disproof_holds_v1(new.course_id, new.url, v_chk->>'rule') then
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2279: a statement to change in % is not found exactly once', 'coverage_page_refused_host_guard'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values ('security.page_refused_v1(uuid,text)', '6cbd7b4d16862b039056454e10899df5'),
      ('security.binding_refusal_route_v1(uuid,text,jsonb,text,uuid)', '3a2b38f2a09667f4eb483467374b0b5d'),
      ('security.coverage_page_refused_host_guard()', '3a874e7ce01947f0ab7410821b125d6c')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2279 read-back: % is not the definition of this change', f.sig; end if;
  end loop;
end $post$;
