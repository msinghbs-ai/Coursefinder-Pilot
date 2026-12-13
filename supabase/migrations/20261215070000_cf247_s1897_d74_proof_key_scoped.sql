-- CF-247 s1897 "Stop proving pages twice" part 1: a D74 page proof is keyed to what that proof depends on.
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT in the COORD-S1 chat (RULE 0.1), answering "which changes do
-- you approve?": "Stop proving pages twice" (use the reader container's proof once it matches the database on 20 jobs per field, and key proofs
-- to what they depend on). Lane S1-Build-Admission. Generic engine work: no university, course, address, pattern, amount, date or period wording
-- is written here (RULE 0.5, 0.7).
--
-- Measured (24 h to 11 Dec 2026 18:41 AEDT): 199,373 of 366,868 stored page proofs (54%) repeated a page already proved for the same job and kind,
-- each under a different inputs key. The checkpoint key was security.d74_job_inputs_key_v1, which folds in security.d74_build_key_v1() (the md5 of
-- EVERY security.d74_* function and the validator) and every d74.* judgement setting, so any engine release or settings change threw away every
-- waiting proof at every university (waves of 82,119, 41,222 and 78,810 pages).
--
-- 1. security.d74_proof_key_v1(provider, kind, year) keys a stored page proof (pipeline.d74_proof_checkpoints, beside the page copy's SHA-256, the
--    job and the year already in its primary key) to what that kind's proof reads, found in the live code at call time:
--    - code: the md5 of the kind's prover and every function it calls (walked from the prover through pg_proc; for fees 29 functions, English 28,
--      English tests 27, intakes 28 on 11 Dec), plus security.d74_proof_scoped_rows_v1 that stores them. Not every d74_* function.
--    - settings: the values of the settings that code reads (the literal keys of its pipeline_num_v1 and toolset_setting calls; a key followed by
--      || is a prefix). Not every d74.* setting.
--    - reader rules: the active rules of the kind's field and 'all' that the proof can read for this provider: its own provider rows, the global
--      and country rows it falls back to (not those its provider rows replace). Not other fields, not other providers.
--    - the provider's own mapping state and calendar decisions, as before (the provers read them; both are this provider's only).
--    security.d74_proof_key_parts_v1 returns each part, for checks.
-- 2. The proof checkpoint, ready check, claim step and prover read the new key: each kind its own key; a claim (and a park) holds its field's key,
--    security.d74_proof_field_key_v1 (the md5 of its kinds' keys).
-- 3. No re-proof wave from this release: every stored proof valid under the old key at the start of this migration (fresh, old key current) is
--    stored again under its new key, and open claims move to their field's new key. None of the prover functions changes here.
-- 4. Judgement inputs keys are unchanged (security.d74_job_inputs_key_v1 and its other 6 callers). The stored-proof lifetime setting
--    d74.proof_checkpoint_max_age_minutes is unchanged.
-- 5. Self-test (rolled back inside this migration): a new non-proof d74 function leaves the proof keys unchanged while the judgement key changes;
--    a provider fee rule changes that provider's fee proof key only (not its English key, not another provider's fee key); a provider intake rule
--    does not change its fee key.
-- Expected effect: repeat proofs from 54% to under 10% of page proofs.
-- G1: no job. G2: no new value (the prover entry points and the field of each kind are structural, marked fixed). G3: no consumer object.
-- Nothing dropped or deleted. Guards: each live body is md5-checked first (read 11 Dec 2026 18:55 AEDT) and each edit point is found exactly once.
-- live md5 before: security.d74_proof_checkpoint_v1 88661aa4bf8159de2637a7502cb68e54; security.d74_proof_ready_v1 102aeca6c7149ba14923ac09596733b6;
--   security.d74_proof_claim_v1 b3df01ebe05fbd91101ab76a0341ae8b; security.d74_proof_prove_v1 3f872607a6b1ff5f1cc683d33800b9cf.
-- Replaces: the checkpoint key in security.d74_proof_checkpoint_v1, security.d74_proof_ready_v1, security.d74_proof_claim_v1 and
--   security.d74_proof_prove_v1 (security.d74_job_inputs_key_v1 there becomes security.d74_proof_key_v1 / security.d74_proof_field_key_v1); in place
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

-- 3a. stored proofs and open claims valid under the old key now, before any function changes (the old key includes every d74_* function)
-- the old key's build part (every d74_* function) is the same for every provider: read once, passed in
create temp table s1897_build on commit drop as select security.d74_build_key_v1() build;
create temp table s1897_carry on commit drop as
with jp as materialized (select distinct k.job_id, k.provider_id from pipeline.d74_proof_claims k),
ck as materialized (select c.*, jp.provider_id from pipeline.d74_proof_checkpoints c join jp on jp.job_id = c.job_id
        where c.proved_at >= now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::int)),
ok as materialized (select d.provider_id, d.field, d.reporting_year, security.d74_job_inputs_key_v1(d.provider_id, d.field, d.reporting_year, (select x.build from s1897_build x)) old_key
         from (select distinct provider_id, field, reporting_year from ck) d)
select ck.job_id, ck.provider_id, ck.field, ck.kind, ck.reporting_year, ck.evidence_id, ck.evidence_sha256, ck.proof_rows, ck.proved_at
  from ck join ok on (ok.provider_id, ok.field, ok.reporting_year) = (ck.provider_id, ck.field, ck.reporting_year) and ck.inputs_key = ok.old_key;

create temp table s1897_claims on commit drop as
with o as materialized (select d.provider_id, d.field, d.reporting_year, security.d74_job_inputs_key_v1(d.provider_id, d.field, d.reporting_year, (select x.build from s1897_build x)) old_key
             from (select distinct provider_id, field, reporting_year from pipeline.d74_proof_claims where state = 'claimed') d)
select k.id, k.provider_id, k.field, k.reporting_year from pipeline.d74_proof_claims k
  join o on (o.provider_id, o.field, o.reporting_year) = (k.provider_id, k.field, k.reporting_year) and k.inputs_key = o.old_key
 where k.state = 'claimed';

-- 1. the proof key
create or replace function security.d74_proof_key_parts_v1(p_provider uuid, p_kind text, p_year integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $fn$
declare
  v_field text := case p_kind when 'english_tests' then 'english' else p_kind end;  -- fixed: the field whose reader rules each proof kind reads
  v_root text := case p_kind
    when 'fees' then 'security.d74_fee_proofs_v2(uuid,uuid,integer)'
    when 'english' then 'security.d74_english_proofs_v2(uuid,uuid,integer)'
    when 'english_tests' then 'security.d74_english_test_proofs_v1(uuid,uuid,integer)'
    when 'intakes' then 'security.d74_intake_proofs_v1(uuid,uuid,integer)' end;  -- fixed: each proof kind's prover entry point
  v_fns oid[]; v_names text[]; v_code text; v_src text; v_settings text; v_rules text; v_country text; v_mapping text; v_calendar text;
begin
  if v_root is null then raise exception 'INVALID_INPUT: proof kind %', p_kind using errcode = '22023'; end if;
  -- the prover and every function it calls, read from the live code (a function named schema.name( in a body, in security, public or pipeline)
  with recursive walk(o) as (
    select v_root::regprocedure::oid
    union
    select p2.oid from walk w join pg_catalog.pg_proc p on p.oid = w.o
      cross join lateral regexp_matches(p.prosrc, '\m(security|public|pipeline)\.([a-z0-9_]+)\s*\(', 'g') m
      join pg_catalog.pg_namespace n2 on n2.nspname = m[1]
      join pg_catalog.pg_proc p2 on p2.pronamespace = n2.oid and p2.proname = m[2])
  select array_agg(w.o order by w.o::regprocedure::text) into v_fns from walk w;
  select md5(string_agg(o::regprocedure::text || ':' || md5(p.prosrc), ',' order by o::regprocedure::text)),
         string_agg(p.prosrc, E'\n' order by o::regprocedure::text), array_agg(o::regprocedure::text order by o::regprocedure::text)
    into v_code, v_src, v_names from unnest(v_fns) o join pg_catalog.pg_proc p on p.oid = o;
  -- the step that stores the rows, not walked (it calls every kind's prover)
  v_code := md5(v_code || '|' || (select md5(p.prosrc) from pg_catalog.pg_proc p where p.oid = 'security.d74_proof_scoped_rows_v1(uuid,uuid,integer,text,uuid[])'::regprocedure));
  -- the settings that code reads: literal keys of pipeline_num_v1('key' and toolset_setting('toolset', 'key' (followed by || = a prefix)
  with k as (
    select 'pipeline'::text tk, m[1] k, m[2] is not null pre from regexp_matches(v_src, 'pipeline_num_v1\(\s*''([^'']+)''(\s*\|\|)?', 'g') m
    union
    select m[1], m[2], m[3] is not null from regexp_matches(v_src, 'toolset_setting\(\s*''([^'']+)''\s*,\s*''([^'']+)''(\s*\|\|)?', 'g') m)
  select coalesce(md5(string_agg(s.toolset_key || ':' || s.key || '=' || s.value::text, ',' order by s.toolset_key, s.key)), '-') into v_settings
    from pipeline.platform_toolset_settings s
   where exists (select from k where k.tk = s.toolset_key and (s.key = k.k or (k.pre and left(s.key, length(k.k)) = k.k)));
  -- the reader rules the proof can read for this provider: its own rows, and the global rows it falls back to (field and 'all' only)
  select coalesce(md5(string_agg(r.scope || ':' || r.id || ':' || md5(r.value::text), ',' order by r.id)), '-') into v_rules
    from pipeline.reader_rules r
   where r.state = 'active' and r.field in (v_field, 'all')
     and ((r.scope = 'provider' and r.provider_id = p_provider)
       or (r.scope = 'global' and not exists (select from pipeline.reader_rules o
                                               where o.scope = 'provider' and o.provider_id = p_provider and o.field = r.field
                                                 and o.rule_key = r.rule_key and o.state = 'active')));
  select coalesce(md5(string_agg(r.id || ':' || md5(r.value::text), ',' order by r.id)), '-') into v_country
    from pipeline.reader_rules_country r
   where p_provider is not null and r.state = 'active' and r.field in (v_field, 'all')
     and r.country_code = (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = p_provider)
     and not exists (select from pipeline.reader_rules o where o.scope = 'provider' and o.provider_id = p_provider and o.field = r.field
                        and o.rule_key = r.rule_key and o.state = 'active');
  -- this provider's mapping state and calendar decisions (as in security.d74_job_inputs_key_v1)
  select concat_ws('|',
    (select coalesce(string_agg(s.module || ':' || coalesce(s.active_version::text, '-') || ':' || coalesce(s.updated_at::text, '-'), ',' order by s.module), '-')
       from pipeline.mapping_module_state s where s.provider_id = p_provider),
    (select coalesce(string_agg(v.version::text || ':' || v.state || ':' || coalesce(v.qualified_at::text, '-'), ',' order by v.version), '-')
       from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.state in ('qualified', 'active'))) into v_mapping;
  select count(*)::text || ':' || coalesce(max(c.decided_at)::text, '-') || ':' || coalesce(max(c.approved_at)::text, '-') || ':' || coalesce(max(c.withdrawn_at)::text, '-')
    into v_calendar from pipeline.calendar_qualify_decisions c where c.provider_id = p_provider;
  return jsonb_build_object('kind', p_kind, 'field', v_field, 'year', p_year, 'code', v_code, 'functions', to_jsonb(v_names), 'settings', v_settings,
                            'rules', v_rules, 'country_rules', v_country, 'mapping', md5(v_mapping), 'calendar', v_calendar);
end $fn$;
comment on function security.d74_proof_key_parts_v1(uuid, text, integer) is 'CF-247 s1897: what a D74 page proof of one kind reads for one provider and year (the prover''s own code, the settings it reads, its field''s reader rules for this provider with the global and country rows it falls back to, this provider''s mapping state and calendar decisions), part by part.';

create or replace function security.d74_proof_key_v1(p_provider uuid, p_kind text, p_year integer)
returns text language sql stable security definer set search_path = '' as $fn$
  select md5(concat_ws('|', 'd74-proof-key-v1', x.p->>'kind', x.p->>'year', x.p->>'code', x.p->>'settings', x.p->>'rules', x.p->>'country_rules',
                       x.p->>'mapping', x.p->>'calendar'))
    from (select security.d74_proof_key_parts_v1(p_provider, p_kind, p_year) p) x
$fn$;
comment on function security.d74_proof_key_v1(uuid, text, integer) is 'CF-247 s1897: the key of a stored D74 page proof of one kind: it changes only when that proof''s own code, settings, reader rules for this provider, or this provider''s mapping or calendar change (not another D74 function, field or university).';

create or replace function security.d74_proof_field_key_v1(p_provider uuid, p_field text, p_year integer)
returns text language sql stable security definer set search_path = '' as $fn$
  select md5(string_agg(k.kind || '=' || security.d74_proof_key_v1(p_provider, k.kind, p_year), ',' order by k.kind))
    from unnest(security.d74_proof_kinds_v1(p_field)) k(kind)
$fn$;
comment on function security.d74_proof_field_key_v1(uuid, text, integer) is 'CF-247 s1897: the proof key of a field (the md5 of its kinds'' proof keys), held by its proof claims and parks.';

revoke all on function security.d74_proof_key_parts_v1(uuid, text, integer) from public;
revoke all on function security.d74_proof_key_v1(uuid, text, integer) from public;
revoke all on function security.d74_proof_field_key_v1(uuid, text, integer) from public;

-- 2. the guarded in-place edits
do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.d74_proof_checkpoint_v1(uuid,uuid,text,integer)', 'md5', '88661aa4bf8159de2637a7502cb68e54', 'pairs', jsonb_build_array(
      jsonb_build_array($a$security.d74_job_inputs_key_v1(p_provider, case when p_kind = 'english_tests' then 'english' else p_kind end, p_year, null) inputs_key)$a$,
                        $b$security.d74_proof_key_v1(p_provider, p_kind, p_year) inputs_key)  -- CF-247 s1897: keyed to what this kind's proof reads$b$))),
    jsonb_build_object('fn', 'security.d74_proof_ready_v1(uuid,uuid,text,integer)', 'md5', '102aeca6c7149ba14923ac09596733b6', 'pairs', jsonb_build_array(
      jsonb_build_array($a$select security.d74_job_inputs_key_v1(p_provider, p_field, p_year, null) inputs_key,$a$,
                        $b$select (select jsonb_object_agg(x.kind, security.d74_proof_key_v1(p_provider, x.kind, p_year)) from unnest(security.d74_proof_kinds_v1(p_field)) x(kind)) inputs_keys,  -- CF-247 s1897: each kind's proof key$b$),
      jsonb_build_array($a$pg.evidence_id, pg.sha, k.inputs_key)$a$,
                        $b$pg.evidence_id, pg.sha, k.inputs_keys->>kd.kind)$b$))),
    jsonb_build_object('fn', 'security.d74_proof_claim_v1(uuid,uuid,text,integer)', 'md5', 'b3df01ebe05fbd91101ab76a0341ae8b', 'pairs', jsonb_build_array(
      jsonb_build_array($a$v_key text := security.d74_job_inputs_key_v1(p_provider, p_field, p_year, null);$a$,
                        $b$v_key text := security.d74_proof_field_key_v1(p_provider, p_field, p_year);  -- CF-247 s1897: the field's proof key (its kinds' proof keys)$b$),
      jsonb_build_array($a$v_acct jsonb; v_open int;$a$,
                        $b$v_acct jsonb; v_kkeys jsonb; v_open int;$b$),
      jsonb_build_array($a$  -- CF-247 PR N: the pages the database proves for each kind of the field (container-proved pages are not proved again)$a$,
                        $b$  select jsonb_object_agg(kd.kind, security.d74_proof_key_v1(p_provider, kd.kind, p_year)) into v_kkeys from unnest(security.d74_proof_kinds_v1(p_field)) kd(kind);  -- CF-247 s1897
  -- CF-247 PR N: the pages the database proves for each kind of the field (container-proved pages are not proved again)$b$),
      jsonb_build_array($a$= (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, v_key)$a$,
                        $b$= (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, v_kkeys->>kd.kind)$b$))),
    jsonb_build_object('fn', 'security.d74_proof_prove_v1()', 'md5', '3f872607a6b1ff5f1cc683d33800b9cf', 'pairs', jsonb_build_array(
      jsonb_build_array($a$v_total_ms int; v_kpages uuid[];$a$,
                        $b$v_total_ms int; v_kpages uuid[]; v_kkey text;$b$),
      jsonb_build_array($a$if security.d74_job_inputs_key_v1(c.provider_id, c.field, c.reporting_year, null) is distinct from c.inputs_key then$a$,
                        $b$if security.d74_proof_field_key_v1(c.provider_id, c.field, c.reporting_year) is distinct from c.inputs_key then  -- CF-247 s1897: the field's proof key$b$),
      jsonb_build_array($a$= (c.job_id, (security.d74_proof_kinds_v1(c.field))[1], c.reporting_year, c.inputs_key) and p.proved_at >= v_fresh;$a$,
                        $b$= (c.job_id, (security.d74_proof_kinds_v1(c.field))[1], c.reporting_year, security.d74_proof_key_v1(c.provider_id, (security.d74_proof_kinds_v1(c.field))[1], c.reporting_year)) and p.proved_at >= v_fresh;$b$),
      jsonb_build_array($a$      continue when cardinality(v_kpages) = 0;
$a$,
                        $b$      continue when cardinality(v_kpages) = 0;
      v_kkey := security.d74_proof_key_v1(c.provider_id, v_kind, c.reporting_year);  -- CF-247 s1897: this kind's proof key
$b$),
      jsonb_build_array($a$pg.evidence_id, pg.sha, c.inputs_key, coalesce(s.proof_rows$a$,
                        $b$pg.evidence_id, pg.sha, v_kkey, coalesce(s.proof_rows$b$),
      jsonb_build_array($a$= (c.job_id, v_kind, c.reporting_year, c.inputs_key) and p.evidence_id = any (v_kpages);$a$,
                        $b$= (c.job_id, v_kind, c.reporting_year, v_kkey) and p.evidence_id = any (v_kpages);$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 's1897: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 's1897: an edit of % is not found exactly once (% time(s))', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 s1897' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0
       or position('d74_job_inputs_key_v1' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) > 0 then
      raise exception 's1897: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;

-- 3b. carry the valid stored proofs and open claims to the new key (no re-proof wave from this release)
-- each new key once per provider, kind and year (a temp table, so the planner never computes it per row)
create temp table s1897_new_keys on commit drop as
select d.provider_id, d.kind, d.reporting_year, security.d74_proof_key_v1(d.provider_id, d.kind, d.reporting_year) new_key
  from (select distinct provider_id, kind, reporting_year from s1897_carry) d;
insert into pipeline.d74_proof_checkpoints(job_id, field, kind, reporting_year, evidence_id, evidence_sha256, inputs_key, proof_rows, proved_at)
select c.job_id, c.field, c.kind, c.reporting_year, c.evidence_id, c.evidence_sha256, nk.new_key, c.proof_rows, c.proved_at
  from s1897_carry c
  join s1897_new_keys nk on (nk.provider_id, nk.kind, nk.reporting_year) = (c.provider_id, c.kind, c.reporting_year)
on conflict (job_id, kind, reporting_year, evidence_id, evidence_sha256, inputs_key) do nothing;

create temp table s1897_new_field_keys on commit drop as
select d.provider_id, d.field, d.reporting_year, security.d74_proof_field_key_v1(d.provider_id, d.field, d.reporting_year) new_key
  from (select distinct provider_id, field, reporting_year from s1897_claims) d;
update pipeline.d74_proof_claims k set inputs_key = nk.new_key
  from s1897_claims s
  join s1897_new_field_keys nk on (nk.provider_id, nk.field, nk.reporting_year) = (s.provider_id, s.field, s.reporting_year)
 where k.id = s.id and k.state = 'claimed'
   -- a claim the prover holds at this moment is left alone (no lock wait); it is superseded and claimed again under the new key
   and k.id in (select c.id from pipeline.d74_proof_claims c where c.id in (select x.id from s1897_claims x) and c.state = 'claimed' for update skip locked);

-- 5. self-test, rolled back here (P0001 S1897_SELFTEST_ROLLBACK undoes every change inside the block)
do $t$
declare
  v_y int := extract(year from now())::int;  -- fixed: any reporting year; the test compares keys only
  p1 uuid; p2 uuid; v_key text; f1 text; e1 text; f2 text; j1 text; f1b text; e1b text; f2b text; j1b text; f1c text; e1c text; f2c text; f1d text;
begin
  select p.id into p1 from catalogue.providers p order by p.id limit 1;
  select p.id into p2 from catalogue.providers p where p.id <> p1 order by p.id limit 1;
  begin
    f1 := security.d74_proof_key_v1(p1, 'fees', v_y); e1 := security.d74_proof_key_v1(p1, 'english', v_y);
    f2 := security.d74_proof_key_v1(p2, 'fees', v_y); j1 := security.d74_job_inputs_key_v1(p1, 'fees', v_y, null);
    -- (a) a release touching a non-proof D74 function
    execute 'create function security.d74_s1897_selftest_v1() returns integer language sql as ''select 1''';
    f1b := security.d74_proof_key_v1(p1, 'fees', v_y); e1b := security.d74_proof_key_v1(p1, 'english', v_y);
    f2b := security.d74_proof_key_v1(p2, 'fees', v_y); j1b := security.d74_job_inputs_key_v1(p1, 'fees', v_y, null);
    if f1b <> f1 or e1b <> e1 or f2b <> f2 then raise exception 's1897 self-test: a non-proof D74 function changed a proof key'; end if;
    if j1b = j1 then raise exception 's1897 self-test: the judgement key did not see the new D74 function (test not meaningful)'; end if;
    -- (b) a proof rule of the field for this provider
    select k.rule_key into v_key from pipeline.reader_rule_keys k
     where k.field = 'fees' and not exists (select from pipeline.reader_rules r where r.scope = 'provider' and r.provider_id = p1 and r.field = 'fees' and r.rule_key = k.rule_key and r.state = 'active')
     order by k.rule_key limit 1;
    insert into pipeline.reader_rules(scope, provider_id, field, rule_key, value, state, reason) values ('provider', p1, 'fees', v_key, '[]'::jsonb, 'active', 's1897 self-test (rolled back)');
    f1c := security.d74_proof_key_v1(p1, 'fees', v_y); e1c := security.d74_proof_key_v1(p1, 'english', v_y); f2c := security.d74_proof_key_v1(p2, 'fees', v_y);
    if f1c = f1 then raise exception 's1897 self-test: a provider fee rule did not change its fee proof key'; end if;
    if e1c <> e1 or f2c <> f2 then raise exception 's1897 self-test: a provider fee rule changed another field''s or provider''s proof key'; end if;
    -- (c) another field's rule for this provider
    select k.rule_key into v_key from pipeline.reader_rule_keys k
     where k.field = 'intakes' and not exists (select from pipeline.reader_rules r where r.scope = 'provider' and r.provider_id = p1 and r.field = 'intakes' and r.rule_key = k.rule_key and r.state = 'active')
     order by k.rule_key limit 1;
    if v_key is not null then
      insert into pipeline.reader_rules(scope, provider_id, field, rule_key, value, state, reason) values ('provider', p1, 'intakes', v_key, '[]'::jsonb, 'active', 's1897 self-test (rolled back)');
      f1d := security.d74_proof_key_v1(p1, 'fees', v_y);
      if f1d <> f1c then raise exception 's1897 self-test: an intake rule changed the fee proof key'; end if;
    end if;
    raise exception using errcode = 'P0001', message = 'S1897_SELFTEST_ROLLBACK';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'S1897_SELFTEST_ROLLBACK' then raise; end if;
  end;
end
$t$;
