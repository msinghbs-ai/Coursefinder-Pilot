-- CF-247 s1784 (S2-Build, 7 Dec 2026; COORD-20261207-410, Platform Admin 7 Dec 2026 21:27 AEDT approved "100%"): attaching an entry source becomes a reader
--   step with configured rules (s1778 part two). public.admin_aer_source (attach) needs the signed Platform Admin, so every new source waited for a person.
--   1. Rules as data: pipeline.aer_source_rules (new), each switched and tuned by a pipeline setting on Settings (G2). A candidate is attached only when it
--      passes every rule that is on; a failing candidate is held or refused with the reason, never deleted.
--   2. Seeded rules: official host (the provider's website host or subdomain, or an approved pipeline.provider_extra_domains entry; never a directory or
--      third-party host; security.aer_source_check_v1 otherwise passes); fetched normally (a stored copy, no error or challenge recorded); a real document (not
--      a sign-in or error page); entry content (country names or international qualification names at least aer.source_min_entry_tokens times); current
--      edition (the newest year printed in the address or text is at least the current year in Melbourne; an older edition is held unless the university
--      has no newer one); a PDF is held until its original file is stored (a text conversion cannot be read by pdf_rows).
--   3. security.aer_source_reader_v1 attaches through the same records admin_aer_source writes (pipeline.entry_matrix_sources, aer_source_attachments,
--      admin_control_events), as the system automation account, with the rule versions and the evidence; a stored copy is attached as read, so the engine can
--      read it on demand. security.aer_source_reader_run_v1(candidates) runs it over a list. Every outcome is kept in pipeline.aer_source_decisions (new).
--   The Platform Admin can detach any source at any time; admin_aer_source is unchanged. No consumer API object is touched (G3).
-- Replaces: nothing (the Platform Admin's attach stays; this adds the reader step beside it). Retires: nothing.
-- New: tables pipeline.aer_source_rules and pipeline.aer_source_decisions, functions security.aer_source_reader_v1 and security.aer_source_reader_run_v1,
--   10 settings. Not a scheduled job (G1: no catalogue row). Nothing dropped or deleted.

create table if not exists pipeline.aer_source_rules (
  rule_key text primary key,
  label text not null,
  description text not null,
  on_setting text not null,
  tuning_settings text[] not null default '{}',
  failing text not null check (failing in ('hold', 'refuse')),
  version int not null default 1,
  reason text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table pipeline.aer_source_rules is 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27): the AER source reader''s attach rules, as data. Each rule''s switch and tuning are pipeline settings on Settings; a candidate is attached only when it passes every rule that is on, otherwise held or refused (failing).';
alter table pipeline.aer_source_rules enable row level security;
revoke all on pipeline.aer_source_rules from anon, authenticated;

create table if not exists pipeline.aer_source_decisions (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  url text not null,
  evidence_id uuid,
  outcome text not null check (outcome in ('attached', 'attached_existing', 'held', 'refused')),
  reasons jsonb not null default '[]'::jsonb,
  source_id uuid,
  attachment_id bigint,
  detail jsonb not null default '{}'::jsonb,
  decided_at timestamptz not null default now()
);
comment on table pipeline.aer_source_decisions is 'CF-247 s1784: every AER source reader outcome for a candidate entry source: attached, held or refused, with the failing rules and the evidence read.';
create index if not exists aer_source_decisions_provider_idx on pipeline.aer_source_decisions (provider_id, decided_at desc);
alter table pipeline.aer_source_decisions enable row level security;
revoke all on pipeline.aer_source_decisions from anon, authenticated;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'aer.source_rule_official_on', 'AER source reader: official host only', 'A candidate is refused unless its host is the provider''s website host or a subdomain of it, or an approved extra domain of the provider; directory and third-party hosts are refused.', 'number', '1', 0, 1, 'on/off', 980, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_rule_fetched_on', 'AER source reader: fetched normally', 'A candidate with no stored copy is held; one whose stored copy records an error status or a challenge page is refused (never bypassed).', 'number', '1', 0, 1, 'on/off', 981, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_rule_document_on', 'AER source reader: a real document', 'A candidate whose stored text is short and reads as a sign-in or error page (the words below) is refused.', 'number', '1', 0, 1, 'on/off', 982, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_signin_words', 'AER source reader: words of a sign-in or error page', 'Compared with the stored text, without regard to case.', 'list', '["sign in", "log in", "login", "password", "single sign-on", "access denied", "page not found", "404 not found"]', null, null, 'words', 983, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_signin_max_chars', 'AER source reader: longest sign-in or error page', 'A stored text longer than this is read as a document even when it prints a sign-in word.', 'number', '4000', 200, 100000, 'characters', 984, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_rule_entry_content_on', 'AER source reader: entry content present', 'A candidate whose stored text names fewer countries or international qualifications than the number below is held.', 'number', '1', 0, 1, 'on/off', 985, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_min_entry_tokens', 'AER source reader: fewest country or qualification names', 'Distinct country names (ref.countries) and international qualification names (ref.aer_qualifications) the address and stored text must print (a country page names one country).', 'number', '1', 1, 200, 'names', 986, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_rule_edition_on', 'AER source reader: current edition', 'A candidate whose newest printed year (address or text) is before the current year in Melbourne is held as an older edition, unless the university has no entry source of a newer year.', 'number', '1', 0, 1, 'on/off', 987, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_rule_pdf_original_on', 'AER source reader: a PDF is stored as its original file', 'A PDF address whose stored copy is a text conversion is held until the original file is stored (pdf_rows reads cells).', 'number', '1', 0, 1, 'on/off', 988, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_v1'),
  ('pipeline', 'aer.source_batch_items', 'AER source reader: candidates per run', 'The most candidates one source reader run decides.', 'number', '200', 1, 2000, 'candidates', 989, 'CF-247 s1784 (Platform Admin 7 Dec 2026 21:27)', 'Entry requirements', 'security.aer_source_reader_run_v1')
on conflict (toolset_key, key) do nothing;

insert into pipeline.aer_source_rules (rule_key, label, description, on_setting, tuning_settings, failing, reason) values
  ('official_host', 'Official host', 'The provider''s website host or a subdomain, or an approved pipeline.provider_extra_domains entry; never a directory or third-party host (security.third_party_host_v1); security.aer_source_check_v1 otherwise passes.', 'aer.source_rule_official_on', '{}', 'refuse', 'CF-247 s1784 seed (COORD-20261207-410)'),
  ('fetched_normally', 'Fetched normally', 'A stored copy exists (else held); its record shows no error status or challenge page (else refused, never bypassed).', 'aer.source_rule_fetched_on', '{}', 'refuse', 'CF-247 s1784 seed'),
  ('real_document', 'A real document', 'The stored text is not a short sign-in or error page.', 'aer.source_rule_document_on', '{aer.source_signin_words,aer.source_signin_max_chars}', 'refuse', 'CF-247 s1784 seed'),
  ('entry_content', 'Entry content present', 'The stored text names at least aer.source_min_entry_tokens distinct countries or international qualifications.', 'aer.source_rule_entry_content_on', '{aer.source_min_entry_tokens}', 'hold', 'CF-247 s1784 seed'),
  ('current_edition', 'Current edition', 'The newest printed year is at least the current year (Melbourne); an older edition is held unless the university has no entry source of a newer year.', 'aer.source_rule_edition_on', '{}', 'hold', 'CF-247 s1784 seed'),
  ('pdf_original', 'A PDF is stored as its original file', 'A PDF address is attached only when its stored copy is the original file (application/pdf).', 'aer.source_rule_pdf_original_on', '{}', 'hold', 'CF-247 s1784 seed')
on conflict (rule_key) do nothing;

create or replace function security.aer_source_reader_v1(p_provider uuid, p_url text, p_classes text[] default array['country_table'], p_evidence uuid default null)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'pg_temp'
as $function$
-- s1784: decide one candidate entry source by the attach rules (pipeline.aer_source_rules and their settings); attach it as the system automation account when
-- it passes every rule that is on. Never through the API. The outcome is kept in pipeline.aer_source_decisions.
declare v_url text := btrim(coalesce(p_url, '')); v_chk jsonb; v_host text; v_ph text; v_ev pipeline.evidence_artifacts%rowtype; v_text text; v_low text;
        v_refuse text[] := '{}'; v_hold text[] := '{}'; v_year int; v_now int := extract(year from (now() at time zone 'Australia/Melbourne'))::int;  -- fixed: the platform's calendar
        v_tokens int; v_newer boolean; v_sid uuid; v_att bigint; v_out text; v_sys uuid := security.system_actor_id(); v_status int; v_existing uuid;
        v_rules jsonb := (select jsonb_object_agg(rule_key, version) from pipeline.aer_source_rules);
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    raise exception 'NATIVE_REFUSED: the AER source reader never runs through the API' using errcode = '42501';
  end if;
  if p_provider is null or v_url !~* '^https?://' then raise exception 'INVALID_INPUT: a provider and a full address are required' using errcode = '22023'; end if;
  -- official host: the check's own rules, or an approved extra domain of the provider (third-party hosts are refused either way)
  v_chk := security.aer_source_check_v1(p_provider, v_url, coalesce(p_classes, array['country_table']), 'url');
  v_host := security.site_host_v1(v_url);
  if security.pipeline_num_v1('aer.source_rule_official_on', 1) >= 1 and not coalesce((v_chk->>'ok')::boolean, false) then
    if v_chk->>'rule' = 'not_official_host' and not security.third_party_host_v1(v_url)
       and exists (select 1 from pipeline.provider_extra_domains d where d.provider_id = p_provider and d.state = 'approved'
                     and (v_host = lower(d.domain) or v_host like '%.' || lower(d.domain))) then
      null;  -- an approved extra domain of the provider
    else
      v_refuse := v_refuse || ('official_host: ' || coalesce(v_chk->>'reason', v_chk->>'rule'));
    end if;
  end if;
  -- the stored copy and its text
  if p_evidence is not null then select * into v_ev from pipeline.evidence_artifacts where id = p_evidence;
  else select * into v_ev from pipeline.evidence_artifacts e where lower(e.source_url) = lower(v_url) and e.source_url = v_url and e.storage_path is not null
        order by e.created_at desc limit 1; end if;
  select coalesce(nullif(x.output->>'text', ''), nullif(x.output->'pdf'->>'text', '')) into v_text from pipeline.reader_job_item_results x
   where x.evidence_id = v_ev.id and x.route in ('page_text_v1', 'pdf_tables', 'crawl_page') and x.status = 'ok'
     and coalesce(nullif(x.output->>'text', ''), nullif(x.output->'pdf'->>'text', '')) is not null
   order by x.recorded_at desc nulls last limit 1;
  v_low := lower(v_url || ' ' || coalesce(v_text, ''));  -- a page about one country names it in its address (ANU, UNE country pages)
  if security.pipeline_num_v1('aer.source_rule_fetched_on', 1) >= 1 then
    v_status := nullif(coalesce(v_ev.metadata->>'http_status', v_ev.metadata->>'status_code', v_ev.metadata->>'status'), '')::int;
    if v_ev.id is null then v_hold := v_hold || 'fetched_normally: no stored copy yet'::text;
    elsif coalesce(v_status, 200) >= 400 or coalesce(v_ev.metadata->>'challenge', '') in ('true', 'yes') or v_ev.metadata ? 'refusal' then
      v_refuse := v_refuse || format('fetched_normally: the stored copy records status %s or a challenge; never bypassed', coalesce(v_status::text, '?'));
    elsif v_text is null then v_hold := v_hold || 'fetched_normally: no stored text yet (page text or PDF table read)'::text;
    end if;
  end if;
  if security.pipeline_num_v1('aer.source_rule_document_on', 1) >= 1 and v_text is not null
     and length(v_text) <= security.pipeline_num_v1('aer.source_signin_max_chars', 4000)
     and exists (select 1 from unnest(security.pipeline_list_v1('aer.source_signin_words', '["sign in", "password"]'::jsonb)) w where btrim(w) <> '' and strpos(v_low, lower(w)) > 0) then
    v_refuse := v_refuse || 'real_document: the stored copy reads as a sign-in or error page'::text;
  end if;
  if security.pipeline_num_v1('aer.source_rule_entry_content_on', 1) >= 1 and v_text is not null then
    select count(*) into v_tokens from (
      select k.name n from ref.countries k where length(k.name) >= 4 and v_low ~ ('\m' || regexp_replace(lower(k.name), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g') || '\M')
      union
      select q.code from ref.aer_qualifications q where q.scope = 'international'
         and exists (select 1 from unnest(coalesce(q.aliases, '{}'::text[])) a where length(a) >= 4 and strpos(v_low, lower(a)) > 0)) z;
    if v_tokens < security.pipeline_num_v1('aer.source_min_entry_tokens', 1) then
      v_hold := v_hold || format('entry_content: %s country or qualification names printed', v_tokens);
    end if;
  end if;
  if security.pipeline_num_v1('aer.source_rule_edition_on', 1) >= 1 then
    select max(m[1]::int) into v_year from regexp_matches(v_url || ' ' || left(coalesce(v_text, ''), 20000), '\m(20[2-9][0-9])\M', 'g') m  -- fixed: the first pages carry the edition
     where m[1]::int <= v_now + 2;
    if v_year is not null and v_year < v_now then
      select exists (select 1 from pipeline.entry_matrix_sources s cross join lateral regexp_matches(s.url, '\m(20[2-9][0-9])\M', 'g') m
                      where s.provider_id = p_provider and s.status <> 'inactive' and s.url <> v_url and m[1]::int > v_year) into v_newer;
      if v_newer then v_hold := v_hold || format('current_edition: older edition (%s); the university has a newer one', v_year); end if;
    end if;
  end if;
  if security.pipeline_num_v1('aer.source_rule_pdf_original_on', 1) >= 1 and v_url ~* '\.pdf($|[?#])' and v_ev.id is not null and coalesce(v_ev.mime_type, '') !~* 'pdf' then
    v_hold := v_hold || format('pdf_original: the stored copy is a %s conversion; store the original file', coalesce(v_ev.mime_type, 'text'))::text;
  end if;

  v_out := case when cardinality(v_refuse) > 0 then 'refused' when cardinality(v_hold) > 0 then 'held' else 'attached' end;
  if v_out = 'attached' then
    if v_sys is null then raise exception 'NATIVE_REFUSED: the system automation account is not available' using errcode = '42501'; end if;
    select s.id into v_existing from pipeline.entry_matrix_sources s where s.provider_id = p_provider and s.url = v_url;
    if v_existing is not null then
      v_sid := v_existing; v_out := 'attached_existing';
      update pipeline.entry_matrix_sources set status = 'read', evidence_id = coalesce(evidence_id, v_ev.id), content_hash = coalesce(content_hash, v_ev.content_hash),
             read_via = coalesce(read_via, 'stored'), error = null, updated_at = now()
       where id = v_sid and status in ('failed', 'inactive', 'found');
    else
      insert into pipeline.entry_matrix_sources (provider_id, url, title, rank, found_via, status, read_via, evidence_id, content_hash, read_at)
      values (p_provider, v_url, left(coalesce(v_ev.metadata->>'title', ''), 200), 1, 'manual', 'read', 'stored', v_ev.id, v_ev.content_hash, now())
      returning id into v_sid;
    end if;
    insert into pipeline.aer_source_attachments (source_id, provider_id, how, classes, reason, ownership, reused, content_hash, attached_by, completed_at)
    values (v_sid, p_provider, 'url', coalesce(p_classes, array['country_table']),
            'AER source reader (Platform Admin 7 Dec 2026 21:27): every attach rule that is on passed',
            jsonb_build_object('rule', 'aer-source-reader', 'host', v_host, 'official_host', v_chk->>'official_host', 'rules', v_rules),
            case when v_existing is not null then 'source' else 'stored_copy' end, v_ev.content_hash, v_sys, now())
    returning id into v_att;
    insert into pipeline.admin_control_events (area, action, target, detail, actor)
    values ('entry_matrix', 'source_attach_reader', 'pipeline.entry_matrix_sources',
            jsonb_build_object('source_id', v_sid, 'attachment_id', v_att, 'provider_id', p_provider, 'url', v_url, 'evidence_id', v_ev.id, 'rules', v_rules,
                               'change', 'CF-247 s1784'), v_sys);
  end if;
  insert into pipeline.aer_source_decisions (provider_id, url, evidence_id, outcome, reasons, source_id, attachment_id, detail)
  values (p_provider, v_url, v_ev.id, v_out, to_jsonb(v_refuse || v_hold), v_sid, v_att,
          jsonb_build_object('host', v_host, 'mime', v_ev.mime_type, 'year', v_year, 'entry_names', v_tokens, 'rules', v_rules, 'check', v_chk->>'rule'));
  return jsonb_build_object('provider_id', p_provider, 'url', v_url, 'outcome', v_out, 'reasons', to_jsonb(v_refuse || v_hold), 'source_id', v_sid, 'evidence_id', v_ev.id);
end $function$;
revoke all on function security.aer_source_reader_v1(uuid, text, text[], uuid) from public, anon, authenticated, service_role;
comment on function security.aer_source_reader_v1(uuid, text, text[], uuid) is 'CF-247 s1784: the AER source reader: attaches one candidate entry source when it passes every attach rule that is on (pipeline.aer_source_rules), as the system automation account; never through the API.';

create or replace function security.aer_source_reader_run_v1(p_candidates jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'pg_temp'
as $function$
-- s1784: the source reader over a list of candidates ([{provider_id, url, classes?}]), at most aer.source_batch_items; one candidate's failure never stops the rest
declare x jsonb; r jsonb; v_out jsonb := '[]'::jsonb; v_max int := security.pipeline_num_v1('aer.source_batch_items', 200)::int; v_n int := 0;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null then raise exception 'NATIVE_REFUSED: never through the API' using errcode = '42501'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_candidates, '[]'::jsonb)) loop
    exit when v_n >= v_max; v_n := v_n + 1;
    begin
      r := security.aer_source_reader_v1(nullif(x->>'provider_id', '')::uuid, x->>'url',
             case when jsonb_typeof(x->'classes') = 'array' then array(select jsonb_array_elements_text(x->'classes')) else array['country_table'] end);
    exception when others then
      r := jsonb_build_object('provider_id', x->>'provider_id', 'url', x->>'url', 'outcome', 'error', 'error', left(sqlerrm, 300));
    end;
    v_out := v_out || jsonb_build_array(r);
  end loop;
  return jsonb_build_object('candidates', jsonb_array_length(v_out),
    'outcomes', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (select o->>'outcome' k, count(*) n from jsonb_array_elements(v_out) o group by 1) z), 'results', v_out);
end $function$;
revoke all on function security.aer_source_reader_run_v1(jsonb) from public, anon, authenticated, service_role;
comment on function security.aer_source_reader_run_v1(jsonb) is 'CF-247 s1784: runs the AER source reader over a list of candidate entry sources; never through the API.';
