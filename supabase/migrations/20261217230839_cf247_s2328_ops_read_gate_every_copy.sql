-- CF-247 s2328 OpsRead-GateEveryCopy (approved by name: COORD-S1 release 531 section 2, Platform Admin chat of 30 Dec 2026, 21:21, under the delegation recorded there; release 535
-- section 3). Database, and one edge function (ondemand-reader-callback v1.5.12). Generic engine: no university, country, course, phrase, path or value is written here.
--   The fault (S1-Build, 30 Dec 2026 21:22): ops_read asked public.svc_cloudflare_reader_v1 "gate" once, for the first copy of a batch, and every other copy of the batch went to the reader
--   with only its digest checked. Copies that the gate's own test of public stored university evidence refuses were read and their answers stored.
--   The change:
--   (1) security.reader_evidence_public_v1(evidence id): the gate's own test, written once: a stored source snapshot with a https source address, a stored path under the public evidence
--       prefix the gate names, and a SHA-256 content hash. A missing hash fails it (the gate reads a missing hash as no refusal; no such copy is stored, read 30 Dec 2026 22:25).
--   (2) "evidence_check", a read-only action of public.svc_cloudflare_reader_v1: the test of (1) for every copy one call will read. No slot, no run row, no budget, no switch; the gate and
--       every other action are exact as they are live.
--   (3) security.entry_clause_copy_outcome_v1: a copy that fails the test proves nothing (silent, NOT_PUBLIC_STORED_EVIDENCE) before any stored answer is looked at. The answers already
--       stored on such copies stay as records; no writer (security.course_entry_clause_submit_v1, security.admit_now_entry_clause_proofs_v1) takes them for a new value. A live value is
--       not touched: nothing re-reads or withdraws.
--   (4) ondemand-reader-callback v1.5.12, ops-read.ts: every copy of the batch is asked (2) first; a copy that fails is refused by name (NOT_PUBLIC_STORED_EVIDENCE) and not read, and the
--       gate run is opened on a copy that passed; with none passed, no gate run is opened.
--   The gate is not widened (release 531 section 1). No check, proof or writer is loosened, and nothing here writes a value by itself.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: public.svc_cloudflare_reader_v1 (md5 de50fe47) and security.entry_clause_copy_outcome_v1 (bd96eed0), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2328-ops-read-gate-every-copy-contract.spec.mjs; rolled-back database test supabase/tests/s2328_ops_read_gate_every_copy.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('public.svc_cloudflare_reader_v1(text,jsonb,text)', 'de50fe47f5ba0d440eb25c811cbf3a7a'),
      ('security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', 'bd96eed03ceed5d1ade1aefff4d06134')) v(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) is distinct from r.m then raise exception 's2328 pre-flight: % is not the live definition this change reads', r.f; end if;
  end loop;
  if to_regprocedure('security.reader_evidence_public_v1(uuid)') is not null then raise exception 's2328 pre-flight: the test already exists'; end if;
  perform set_config('s2328.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

-- (1) the gate's own test of public stored university evidence, written once
create function security.reader_evidence_public_v1(p_evidence uuid)
returns boolean
language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2328: the test of public.svc_cloudflare_reader_v1 "gate" (a stored source snapshot of a https page under layer2/, with a SHA-256 hash); false when the copy is not stored
  select coalesce((select e.storage_path is not null and e.evidence_type = 'source_snapshot' and coalesce(e.source_url, '') ~ '^https://'
                          and e.storage_path ~ '^layer2/' and coalesce(e.content_hash, '') ~ '^[0-9a-f]{64}$'
                     from pipeline.evidence_artifacts e where e.id = p_evidence), false)
$function$;
comment on function security.reader_evidence_public_v1(uuid) is 'CF-247 s2328: true when a stored copy passes the reader gate''s test of public stored university evidence (source snapshot, https address, layer2/ path, SHA-256 hash). Read only.';
revoke all on function security.reader_evidence_public_v1(uuid) from public, anon, authenticated;

do $edit$
declare r record; d text;
begin
  for r in select * from (values
    -- (2) the read-only action, before "record"; the gate itself is not changed
    (1, 'public.svc_cloudflare_reader_v1(text,jsonb,text)', $a$  elsif p_action = 'record' then
$a$, $b$  elsif p_action = 'evidence_check' then
    -- CF-247 s2328: the gate's own test for every copy one call will read (security.reader_evidence_public_v1); read only: no slot, no run row, no budget
    if jsonb_typeof(p_args->'evidence_ids') is distinct from 'array' or jsonb_array_length(p_args->'evidence_ids') = 0 then raise exception 'INVALID_INPUT: evidence_ids is a non-empty array'; end if;
    if jsonb_array_length(p_args->'evidence_ids') > 500 then raise exception 'INVALID_INPUT: at most 500 evidence ids in one call'; end if;  -- fixed: input bound of one call
    if exists (select 1 from jsonb_array_elements(p_args->'evidence_ids') x where jsonb_typeof(x) <> 'string' or (x #>> '{}') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') then
      raise exception 'INVALID_INPUT: an evidence id is not a uuid';
    end if;
    return (select jsonb_build_object('ok', true,
                     'passed', coalesce(jsonb_agg(z.id) filter (where z.pass), '[]'::jsonb),
                     'refused', coalesce(jsonb_object_agg(z.id, 'NOT_PUBLIC_STORED_EVIDENCE') filter (where not z.pass), '{}'::jsonb))
              from (select distinct x.id, security.reader_evidence_public_v1(x.id::uuid) pass from jsonb_array_elements_text(p_args->'evidence_ids') x(id)) z);
  elsif p_action = 'record' then
$b$),
    (2, 'public.svc_cloudflare_reader_v1(text,jsonb,text)', $a$'INVALID_INPUT: action is gate, record, credit, reset, status or list'$a$,
        $b$'INVALID_INPUT: action is gate, evidence_check, record, credit, reset, status or list'$b$),
    -- (3) a copy that fails the test proves nothing, before any stored answer is looked at
    (3, 'security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', $a$then 'RETAINED_HASH_MISMATCH'
$a$, $b$then 'RETAINED_HASH_MISMATCH'
    when not security.reader_evidence_public_v1(v_ev) then 'NOT_PUBLIC_STORED_EVIDENCE'  -- CF-247 s2328: the reader gate's own test; an answer stored on such a copy is never taken
$b$)) v(n, f, a, b) order by n
  loop
    d := pg_get_functiondef(r.f::regprocedure);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 's2328: place % in % is not found exactly once', r.n, r.f; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.reader_evidence_public_v1', 'L2 evidence', 'Reader', 'The reader gate''s test of public stored university evidence, for the read-only evidence_check action and the entry clause copy outcome', 'active', '{}'::text[], 's2328', 'COORD-S1 release 531 section 2')
on conflict do nothing;

do $post$
declare v jsonb;
begin
  if (select count(*) from pg_proc p where p.oid in ('public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure, 'security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)'::regprocedure)
        and p.prosrc like '%security.reader_evidence_public_v1(%') <> 2 then raise exception 's2328 read-back: a place is missing'; end if;
  if (select p.prosrc from pg_proc p where p.oid = 'public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure) not like '%e.storage_path !~ ''^layer2/''%' then raise exception 's2328 read-back: the gate changed'; end if;
  if has_function_privilege('anon', 'security.reader_evidence_public_v1(uuid)', 'execute') or has_function_privilege('authenticated', 'security.reader_evidence_public_v1(uuid)', 'execute') then
    raise exception 's2328 read-back: the test is open to a caller without the service role'; end if;
  v := public.svc_cloudflare_reader_v1('evidence_check', jsonb_build_object('evidence_ids', jsonb_build_array(gen_random_uuid()::text)), 's2328 read-back');
  if v->'passed' <> '[]'::jsonb or jsonb_typeof(v->'refused') <> 'object' or (select count(*) from jsonb_object_keys(v->'refused')) <> 1 then raise exception 's2328 read-back: evidence_check answered %', v; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2328.cron') then raise exception 's2328 read-back: the active jobs changed'; end if;
end $post$;
