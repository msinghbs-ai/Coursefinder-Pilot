-- CF-247 s1566 (S1-Build, 3 Dec 2026). Job productivity P1 correction (Platform Admin assignment "Every process must prove it produces", 3 Dec 06:36;
-- re-run 13:47): what each process's own answer words mean.
-- Replaces: security.process_outcomes_collect_v1() (live md5 44681cad61efc1e7ce8f92cc04ec5c1a), replaced only on that definition: it now maps a run's answer
--           with security.process_outcome_normalise_v2(code, answer); security.process_outcome_normalise_v1 is unchanged and stays its fallback.
-- Retires: the single generic word list for every process, which counted page-text's captured pages ("done"), coverage-ai-match's chosen matches,
--          course-link-search-worker's found links and source-find's found sources as examined only, so four producing lanes raised false DR-19
--          zero-output flags; and which did not count layer4-auto-admit's "held", provider-basis-rule-admit's "not_matched" or fee-reader's "queued"
--          as examined, so those showed Idle instead of Running, no output.
--
--   1. pipeline.process_outcome_keys: per process, what a key of its answer is (produced with its kind, examined, held, examined and held, or ignored).
--      Seeded from the worker answers read on 3 Dec (P5 list, M3 14:05). A key the map does not name keeps the s1552 generic meaning.
--   2. security.process_outcome_normalise_v2(code, answer): the map first, then the generic words.
--   3. Outcomes of the last 7 days are recomputed from their stored answers, and the collector runs once, so flags follow the corrected figures
--      (a false flag is released by a run that produced; a true one stays raised).
-- No cron, job, dispatcher route or setting is switched on (maintenance pause 2d8fc3ee). Nothing dropped or deleted.

do $pre$
begin
  if position('s1566' in pg_get_functiondef('security.process_outcomes_collect_v1()'::regprocedure)) = 0
     and md5(pg_get_functiondef('security.process_outcomes_collect_v1()'::regprocedure)) <> '44681cad61efc1e7ce8f92cc04ec5c1a' then
    raise exception 's1566 pre-check: process_outcomes_collect_v1 is not the expected definition (md5 %)', md5(pg_get_functiondef('security.process_outcomes_collect_v1()'::regprocedure));
  end if;
end $pre$;

create table if not exists pipeline.process_outcome_keys (
  code text not null,
  key text not null,
  role text not null check (role in ('produced', 'examined', 'held', 'examined_held', 'ignore')),
  produced_kind text check (produced_kind is null or produced_kind in ('written', 'admitted', 'filled', 'settled', 'captured', 'sent', 'approved', 'linked', 'found', 'dated')),
  note text,
  updated_at timestamptz not null default now(),
  primary key (code, key)
);
comment on table pipeline.process_outcome_keys is 'CF-247 s1566: what each key of a process''s own answer means (produced and its kind, examined, held, examined and held, or ignored); keys not named keep the s1552 generic meaning.';
revoke all on table pipeline.process_outcome_keys from public, anon, authenticated;

insert into pipeline.process_outcome_keys (code, key, role, produced_kind, note) values
  ('page-text', 'done', 'produced', 'captured', 'pages turned into stored text'),
  ('page-text', 'items', 'examined', null, null),
  ('coverage-ai-match', 'chosen', 'produced', 'linked', 'a course page chosen for the course'),
  ('coverage-ai-match', 'items', 'examined', null, null),
  ('coverage-ai-match', 'none', 'held', null, 'no page fits'),
  ('course-link-search-worker', 'found', 'produced', 'found', 'an official course link found'),
  ('course-link-search-worker', 'searched', 'examined', null, null),
  ('source-find', 'sitemap', 'produced', 'found', 'a source found through the site map'),
  ('source-find', 'map', 'produced', 'found', 'a source found through Firecrawl map'),
  ('source-find', 'map_search', 'produced', 'found', 'a source found through map search'),
  ('source-find', 'lists', 'produced', 'found', 'a course list found'),
  ('source-find', 'none', 'held', null, 'nothing found'),
  ('source-find', 'items', 'examined', null, null),
  ('source-find', 'done', 'ignore', null, 'every item tried; the found keys say what it produced'),
  ('calendar-reread', 'dated_by_parser', 'produced', 'dated', 'a calendar dated by the parser'),
  ('calendar-reread', 'sent_to_ai', 'produced', 'sent', 'a calendar handed to the AI reader'),
  ('calendar-reread', 'documents', 'examined', null, null),
  ('course-list-read', 'read', 'produced', 'captured', 'a course list read'),
  ('course-list-read', 'items', 'examined', null, null),
  ('course-list-read', 'waiting', 'held', null, 'list waiting'),
  ('intake-evidence-probe', 'done', 'examined', null, 'probed; the tally says what came of it'),
  ('intake-evidence-probe', 'parser_miss', 'held', null, null),
  ('coverage-reidentify', 'rows', 'examined', null, null),
  ('coverage-reidentify', 'still_mismatch', 'held', null, null),
  ('layer4-auto-admit', 'held', 'examined_held', null, 'items looked at and held'),
  ('provider-basis-rule-admit', 'not_matched', 'examined_held', null, 'rows looked at that no rule matched'),
  ('fee-reader', 'queued', 'produced', 'sent', 'fee pages handed to the fee reader worker'),
  ('fee-reader', 'worker', 'ignore', null, 'worker calls made'),
  ('provider-facts', 'searched', 'examined', null, null),
  ('provider-facts', 'read', 'ignore', null, null),
  ('provider-facts', 'proposals', 'produced', 'sent', 'calendar or fact proposals for approval'),
  ('provider-facts', 'intake_calendar', 'ignore', null, 'counted in proposals'),
  ('provider-facts', 'sources_found', 'ignore', null, 'counted in proposals')
on conflict (code, key) do nothing;

create or replace function security.process_outcome_normalise_v2(p_code text, p jsonb) returns jsonb
language plpgsql stable set search_path = '' as $$
-- s1566: the process's own key map first (pipeline.process_outcome_keys), then the s1552 generic words
declare
  v_prod_re constant text := '^(written|admitted|filled|settled|approved|sent|replaced|linked|inserted|applied|created|dated|qualified|listed|recorded|promoted|attached|captured|proposed|proposals|stamped|raised|routed|sources_found|fixed|updated|upserted|saved|stored|merged|released|switched_off|withdrawn|superseded)$';
  v_exam_re constant text := '^(examined|claimed|picked|read|searched|checked|tried|looked|documents|pages|items|considered|scanned|processed|due|candidates|asked|evaluated|window_pages|done)$';
  v_held_re constant text := '(held|refus|not_matched|skipped|missing|blocked|nothing|no_|failed|error|waiting|deferred|over_|_cap|budget|unproven|review|none)';
  e record; v_flat jsonb := '{}'::jsonb; v_prod numeric := 0; v_kind text; v_kmax numeric := -1; v_exam numeric; v_held jsonb := '{}'::jsonb;
  v_ref numeric := 0; v_fail numeric := 0; v_cred numeric; v_usd numeric; v_map jsonb; m jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return security.process_outcome_normalise_v1(p); end if;
  select coalesce(jsonb_object_agg(k.key, jsonb_build_object('role', k.role, 'kind', k.produced_kind)), '{}'::jsonb) into v_map
    from pipeline.process_outcome_keys k where k.code = p_code;
  if v_map = '{}'::jsonb then return security.process_outcome_normalise_v1(p); end if;
  for e in select k, v from jsonb_each(p) x(k, v) loop
    if jsonb_typeof(e.v) = 'number' then v_flat := v_flat || jsonb_build_object(e.k, e.v);
    elsif jsonb_typeof(e.v) = 'object' and e.k in ('tally', 'by_reason', 'held', 'skipped', 'outcomes', 'counts', 'result') then
      v_flat := v_flat || coalesce((select jsonb_object_agg(case when e.k in ('held', 'skipped') then e.k || ':' || y.k else y.k end, y.v)
                                     from jsonb_each(e.v) y(k, v) where jsonb_typeof(y.v) = 'number'), '{}'::jsonb);
    end if;
  end loop;
  for e in select k, (v #>> '{}')::numeric n from jsonb_each(v_flat) x(k, v) loop
    m := v_map -> e.k;
    if m is not null then
      if m->>'role' = 'produced' then
        v_prod := v_prod + e.n;
        if e.n > v_kmax then v_kmax := e.n; v_kind := coalesce(m->>'kind', e.k); end if;
      elsif m->>'role' = 'examined' then v_exam := greatest(coalesce(v_exam, 0), e.n);
      elsif m->>'role' in ('held', 'examined_held') then
        if m->>'role' = 'examined_held' then v_exam := greatest(coalesce(v_exam, 0), e.n); end if;
        if e.n > 0 then v_held := v_held || jsonb_build_object(e.k, e.n); end if;
      end if;
      continue;
    end if;
    if e.k ~ v_prod_re then
      v_prod := v_prod + e.n;
      if e.n > v_kmax then v_kmax := e.n; v_kind := e.k; end if;
    elsif e.k ~ v_exam_re then v_exam := greatest(coalesce(v_exam, 0), e.n);
    elsif e.k ~ '^(fc_credits|credits|credits_used|credits_counted_used|paid_reads)$' then v_cred := coalesce(v_cred, 0) + e.n;
    elsif e.k ~ '^(usd|cost_usd|spend_usd|usd_used)$' then v_usd := coalesce(v_usd, 0) + e.n;
    elsif e.k ~ v_held_re and e.n > 0 then
      v_held := v_held || jsonb_build_object(e.k, e.n);
      if e.k ~ 'refus' then v_ref := v_ref + e.n; end if;
      if e.k ~ '(failed|error)' then v_fail := v_fail + e.n; end if;
    end if;
  end loop;
  if p ? 'ok' and (p->>'ok') = 'false' then v_fail := greatest(v_fail, 1); end if;
  -- a process that produced and names no examined key examined at least what it produced
  if v_prod > 0 and coalesce(v_exam, 0) < v_prod then v_exam := v_prod; end if;
  return jsonb_build_object('examined', v_exam, 'produced', v_prod, 'produced_kind', case when v_prod > 0 then v_kind end, 'held_by_reason', v_held,
                            'refused', v_ref, 'failed', v_fail, 'credits_used', v_cred, 'usd_used', v_usd);
end $$;
revoke all on function security.process_outcome_normalise_v2(text, jsonb) from public, anon, authenticated;
comment on function security.process_outcome_normalise_v2(text, jsonb) is 'CF-247 s1566: map a run answer to the result contract with the process''s own key map (pipeline.process_outcome_keys) first, then the s1552 generic words.';

do $col$
declare d text := pg_get_functiondef('security.process_outcomes_collect_v1()'::regprocedure);
  o text := 'security.process_outcome_normalise_v1(k.payload)';
begin
  if position('s1566' in d) > 0 then return; end if;
  if (select count(*) from regexp_matches(d, 'process_outcome_normalise_v1\(k\.payload\)', 'g')) <> 1 then raise exception 's1566: collector normaliser call not found once'; end if;
  execute replace(d, o, 'security.process_outcome_normalise_v2(k.code, k.payload) /* s1566: the process''s own key map first */');
end $col$;

-- recompute the last 7 days from the stored answers (HTTP error answers keep their one failure)
update pipeline.process_run_outcomes o
   set examined = (n->>'examined')::numeric, produced = coalesce((n->>'produced')::numeric, 0), produced_kind = n->>'produced_kind',
       held_by_reason = coalesce(n->'held_by_reason', '{}'::jsonb), refused = coalesce((n->>'refused')::numeric, 0),
       failed = coalesce((n->>'failed')::numeric, 0) + case when o.source = 'worker_response' and coalesce(o.http_status, 0) >= 400 then 1 else 0 end,
       credits_used = (n->>'credits_used')::numeric, usd_used = (n->>'usd_used')::numeric, collected_at = now()
  from (select x.run_kind, x.run_id, security.process_outcome_normalise_v2(x.code, x.raw) n from pipeline.process_run_outcomes x
         where x.started_at > now() - interval '7 days' and x.code in (select distinct k.code from pipeline.process_outcome_keys k)) z  -- fixed: the alert window
 where o.run_kind = z.run_kind and o.run_id = z.run_id;

do $post$
declare r jsonb;
begin
  if position('s1566' in pg_get_functiondef('security.process_outcomes_collect_v1()'::regprocedure)) = 0 then raise exception 's1566 post-check: collector not replaced'; end if;
  r := security.process_outcomes_collect_v1();  -- flags follow the corrected figures
  raise notice 's1566 post-check: collector md5 %, re-evaluated %', md5(pg_get_functiondef('security.process_outcomes_collect_v1()'::regprocedure)), r;
end $post$;
