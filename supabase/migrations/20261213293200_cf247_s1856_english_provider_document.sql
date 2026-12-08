-- CF-247 s1856 (S1-Build, 8 Dec 2026; S1ENG-20261208-057 E3, approved under COORD-20261208-465): an English source "provider_document". Some
--   universities print their English requirements in their own document, not on each course page. USyd's English language proficiency
--   tables (evidence bb8ca59a) print one line per course or course group: the course title(s), then "IELTS: ...". D74 read course pages only.
--   1. english.sources accepts "provider_document" beside "course_page".
--   2. Reader rule english.document_title_starts: the words a course title starts with, used to split titles the document prints run
--      together ("Bachelor of EconomicsBachelor of Economics and Bachelor of Advanced Studies"). Default Bachelor, Master, Doctor, Graduate,
--      Diploma, Juris.
--   3. security.d74_english_document_proofs_v1(provider, evidence, year): each "title(s) IELTS: ..." line of the stored document. Each title
--      is matched to the university's course by exact unique title (GOLD2; the document prints no CRICOS or course code). A title matching no
--      course, or more than one, is held. Checks: the stored copy and its hash; the university's own site; english.sources names
--      provider_document; the year rule (english.year_sources, not_required honoured); the named IELTS block complete (bands as printed);
--      quote length, on the page, not a pathway; the range; under band_detail lowest_only, bands that differ are held; on_filled as for a page.
--   4. security.english_document_admit_v1(provider, evidence, year, limit): writes the proven rows like the D74 batch writer. One IELTS row
--      per course: inserted, or updated in place (old values in pipeline.field_supersessions). Each write has a pilot_write_v1 receipt in a
--      D74 English batch on the document's reader job, so the read-back validates it. Gates: course active, manual locks, a pending Layer 4
--      English item, a Layer 4 block.
--      Run on request by the service or the Platform Admin (S1-English-Entry through COORD), per document.
--   On the live USyd document: 32 lines, 30 complete IELTS blocks, 18 titles matched to exactly one course (rehearsed).
--   UNE's annex groups courses under headings, so a person must confirm the scope; this reader does not admit group headings.
-- Replaces: nothing (a new English source beside course pages).
-- Retires: nothing.
-- G1: no job (on request). G2: the title words are a reader rule. G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

-- 1. the source choice
update pipeline.reader_rule_keys set allowed = '["course_page", "provider_document"]'::jsonb,
       help = coalesce(help, '') || ' provider_document (s1856): the university''s own English table, matched to its courses by exact unique title; admitted on request with security.english_document_admit_v1.'
 where field = 'english' and rule_key = 'sources' and not (allowed ? 'provider_document');

-- 2. the title words
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('english', 'document_title_starts', 'Words an English document''s course titles start with',
   'Used to split course titles a university''s English document prints run together, at each of these words after a lower-case letter or a closing bracket.',
   'text_list', null, 1, 'words', 'security.d74_english_document_proofs_v1', true, 45, 'CF-247 s1856')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'english', 'document_title_starts', '["Bachelor", "Master", "Doctor", "Graduate", "Diploma", "Juris"]'::jsonb, 's1856 seed', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'english' and r.rule_key = 'document_title_starts' and r.state = 'active');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, 'list', r.value, null, null, k.unit, k.sort, 'CF-247 s1856 seed', 'English', k.used_by
  from pipeline.reader_rule_keys k
  join pipeline.reader_rules r on r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'
 where k.field = 'english' and k.rule_key = 'document_title_starts'
on conflict (toolset_key, key) do nothing;

-- 3. the proofs
create or replace function security.d74_english_document_proofs_v1(p_provider uuid, p_evidence uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, components jsonb, quote text, sha256 text, reason text,
               job_id uuid, title text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1856 (S1ENG-057 E3): the IELTS lines of a university's own English document, one row per title, matched by exact unique title
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}' band_detail,
      security.reader_rule_v1(p_provider, 'english', 'quote_len', null) quote_len,
      security.reader_rule_v1(p_provider, 'english', 'overall_range', null) overall_range,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words') exclude_rx,
      coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb) sources,
      (select string_agg(regexp_replace(w, '([^[:alnum:] ])', '\\\1', 'g'), '|')
         from jsonb_array_elements_text(coalesce(security.reader_rule_v1(p_provider, 'english', 'document_title_starts', null), '[]'::jsonb)) w) starts
  ), doc as materialized (
    select e.id, e.source_url, e.content_hash, e.storage_path, x.job_id, x.evidence_sha256,
           coalesce(nullif(x.output->>'text', ''), x.output->'pdf'->>'text') t,
           exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h
                    where lower(substring(e.source_url from '^https?://([^/?#:]+)')) = h or lower(substring(e.source_url from '^https?://([^/?#:]+)')) like '%.' || h) own
      from pipeline.evidence_artifacts e
      join lateral (select r.job_id, r.evidence_sha256, r.output from pipeline.reader_job_item_results r
                     where r.evidence_id = e.id and r.status = 'ok' and r.route in ('page_text_v1', 'pdf_tables')
                       and coalesce(nullif(r.output->>'text', ''), r.output->'pdf'->>'text') is not null
                     order by r.recorded_at desc nulls last limit 1) x on true
     where e.id = p_evidence
  ), lines as (
    select s.n, s.line from doc cross join lateral regexp_split_to_table(doc.t, '\n') with ordinality s(line, n)
  ), rws as (
    select l.n, l.line, btrim(m[1]) titles, 'IELTS: ' || m[2] block_text
      from lines l cross join lateral regexp_match(l.line, '^(.*?)\s+IELTS:\s*(.*)$') m where m is not null and btrim(m[1]) <> ''
  ), split as (
    select r.n, r.line, btrim(x.t) title, x.ord, security.ielts_named_block_v1(r.block_text) b
      from rws r cross join cfg
      cross join lateral regexp_split_to_table(case when cfg.starts is null then r.titles
                                                     else regexp_replace(r.titles, '([a-z)\]])((' || cfg.starts || ') )', '\1|\2', 'g') end, '\|') with ordinality x(t, ord)
     where btrim(x.t) <> ''
  ), matched as (
    select s.*, (select array_agg(c.id) from catalogue.courses c where c.provider_id = p_provider and c.lifecycle_status = 'active'
                   and lower(regexp_replace(btrim(c.canonical_title), '\s+', ' ', 'g')) = lower(regexp_replace(s.title, '\s+', ' ', 'g'))) ids,
           (s.b->>'overall')::numeric ov,
           case when s.b->>'complete' = 'true' then jsonb_build_object('listening', (s.b->>'listening')::numeric, 'reading', (s.b->>'reading')::numeric,
             'writing', (s.b->>'writing')::numeric, 'speaking', (s.b->>'speaking')::numeric) end comps
      from split s
  )
  select doc.id, (m.n * 100 + m.ord)::bigint, case when cardinality(m.ids) = 1 then m.ids[1] end, m.ov, m.comps, m.b->>'quote', doc.content_hash,
    case
      when doc.storage_path is null or doc.content_hash is null or doc.evidence_sha256 is distinct from doc.content_hash then 'RETAINED_HASH_MISMATCH'
      when not doc.own then 'DOCUMENT_NOT_OWN_SITE'
      when not (cfg.sources ? 'provider_document') or coalesce(cfg.band_detail, '') not in ('lowest_only', 'per_band') then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when m.ids is null then 'DOCUMENT_TITLE_NOT_MATCHED'
      when cardinality(m.ids) > 1 then 'DOCUMENT_TITLE_NOT_UNIQUE'
      when not coalesce(cfg.year_sources ? 'not_required', false)
        and security.d74_year_source_v1(p_provider, p_year, cfg.year_sources, m.line, doc.source_url, doc.t) is null then 'REPORTING_YEAR_PAGE_UNPROVED'
      when m.b is null or m.b->>'complete' is distinct from 'true' then 'IELTS_BLOCK_INCOMPLETE'
      when cfg.quote_len is null or length(coalesce(m.b->>'quote', '')) not between (cfg.quote_len->>0)::numeric and (cfg.quote_len->>1)::numeric
        then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE'
      when not coalesce(security.gdam_printed_v1(doc.t, m.b->>'quote'), false) then 'QUOTE_NOT_ON_PAGE'
      when coalesce((m.b->>'quote') ~* cfg.exclude_rx, false) then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when cfg.overall_range is null or m.ov is null or m.ov not between (cfg.overall_range->>0)::numeric and (cfg.overall_range->>1)::numeric
        or exists (select from jsonb_each_text(m.comps) c(k, v) where c.v::numeric not between (cfg.overall_range->>0)::numeric and m.ov) then 'IELTS_BAND_OUT_OF_RANGE'
      when cfg.band_detail = 'lowest_only' and (select count(distinct c.v::numeric) from jsonb_each_text(m.comps) c(k, v)) > 1 then 'IELTS_BANDS_DIFFER'
      when security.d74_english_on_filled_v2(cfg.on_filled, m.ids[1], m.ov, m.comps) is not null
        then security.d74_english_on_filled_v2(cfg.on_filled, m.ids[1], m.ov, m.comps)
      else 'ROW_VERIFIED'
    end,
    doc.job_id, m.title
  from matched m cross join doc cross join cfg
  order by m.n, m.ord
$function$;
comment on function security.d74_english_document_proofs_v1(uuid, uuid, integer) is
  'CF-247 s1856 (S1ENG-057 E3): the proofs of the "title(s) IELTS: ..." lines of a university''s own English document, one row per title matched by exact unique title.';
revoke all on function security.d74_english_document_proofs_v1(uuid, uuid, integer) from public, anon, authenticated, service_role;

-- 4. the writer, on request
create or replace function security.english_document_admit_v1(p_provider uuid, p_evidence uuid, p_year integer, p_limit integer)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- s1856 (S1ENG-057 E3): writes the IELTS rows security.d74_english_document_proofs_v1 proved, one row per course (insert, or update in place with
-- the old values in pipeline.field_supersessions), each with a pilot_write_v1 receipt in a D74 English batch on the document's reader job.
declare
  batch uuid; item record; selected jsonb; admitted uuid[] := '{}'; row_id uuid; source uuid; test_id uuid; event_id bigint;
  disposition text; before jsonb; v_write text; v_status text; v_job uuid;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 6 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-english:' || p_provider)) then return jsonb_build_object('state', 'busy'); end if;
  select t.id into strict test_id from ref.english_tests t where t.code = 'IELTS';
  with pending as (
    select p.* from security.d74_english_document_proofs_v1(p_provider, p_evidence, p_year) p
     where not exists (select from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
                        where (b.provider_id, b.job_id, b.field, b.reporting_year) = (p_provider, p.job_id, 'english', p_year)
                          and (d.evidence_id, d.row_number) = (p.evidence_id, p.row_number))
  ), resolved as (
    select p.course_id, (array_agg(p.row_number order by p.row_number))[1] chosen, count(distinct (p.overall, p.components)) readings
      from pending p where p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') group by p.course_id
  ), picked as (
    select p.evidence_id, p.row_number, p.course_id, p.overall, p.quote, p.sha256, p.components, p.job_id, p.title,
      case when r.readings > 1 then 'CONFLICTING_VERIFIED_IELTS'
        when p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and r.chosen <> p.row_number then 'DUPLICATE_VERIFIED_IELTS'
        else p.reason end reason
      from pending p left join resolved r on r.course_id = p.course_id and p.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES')
     order by p.row_number
     limit greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.field_rows_per_batch', 40)::integer))
  )
  select jsonb_agg(to_jsonb(p) order by p.row_number), (array_agg(p.job_id))[1] into selected, v_job from picked p;
  if selected is null then return jsonb_build_object('state', 'done', 'written', 0, 'reason', 'NO_DOCUMENT_IELTS_ROWS'); end if;
  insert into pipeline.d74_field_batches (provider_id, job_id, field, reporting_year, state)
    values (p_provider, v_job, 'english', p_year, 'running') returning id into batch;
  for item in select * from jsonb_to_recordset(selected) p(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, quote text,
      sha256 text, components jsonb, job_id uuid, title text, reason text)
  loop
    disposition := item.reason; event_id := null; row_id := null; before := null; v_write := null;
    if disposition in ('ROW_VERIFIED', 'ROW_SUPERSEDES') then
      begin
        select to_jsonb(r) into before from catalogue.course_english_requirements r where r.course_id = item.course_id and r.english_test_id = test_id;
        if exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = item.course_id
                     and l.field in ('english', 'english_requirements', 'course_english', 'all')) then
          disposition := 'MANUAL_LOCK';
        elsif exists (select from pipeline.layer4_review_items i where i.entity_id = item.course_id and i.field_code = 'course_english' and i.status = 'pending') then
          disposition := 'ENGLISH_WAITING_IN_LAYER4';
        elsif security.layer4_entity_or_parent_blocked('course', item.course_id, 'operational') then
          disposition := 'COURSE_HELD_BY_LAYER4';
        elsif before is not null and before->>'status' = 'active'
              and (before->>'overall_score')::numeric is not distinct from item.overall and before->'component_scores' = item.components then
          disposition := 'FIELD_ALREADY_FILLED';
        elsif before is not null and before->>'status' = 'active' and disposition <> 'ROW_SUPERSEDES' then
          disposition := 'FIELD_ALREADY_FILLED';
        else
          source := security.coverage_sweep_source(p_provider);
          if source is null then
            disposition := 'NATIVE_SOURCE_MISSING';
          elsif before is null then
            v_write := 'insert';
            insert into catalogue.course_english_requirements (course_id, english_test_id, overall_score, component_scores, source_id, evidence_id,
                confidence, source_requirement_key, status, last_verified_at, notes)
              values (item.course_id, test_id, item.overall, item.components, source, item.evidence_id,
                security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), 'd74doc:' || item.evidence_id, 'active', now(),
                left('D74 from the university''s English document (s1856): ' || item.title, 1000))
              returning id, status into row_id, v_status;
          else
            v_write := 'supersede';
            update catalogue.course_english_requirements r set overall_score = item.overall, component_scores = item.components, evidence_id = item.evidence_id,
                source_id = source, source_requirement_key = 'd74doc:' || item.evidence_id, status = 'active',
                confidence = security.pipeline_num_v1('structured_intake.confidence_verified', 0.9), last_verified_at = now(),
                notes = left(coalesce(r.notes, '') || ' | updated in place from the university''s English document (s1856) ' || to_char(now(), 'YYYY-MM-DD'), 1000)
              where r.id = (before->>'id')::uuid and r.status is not distinct from before->>'status'
                and r.overall_score is not distinct from (before->>'overall_score')::numeric and r.component_scores is not distinct from before->'component_scores'
              returning r.id, r.status into row_id, v_status;
            if row_id is null then raise exception 's1856: the IELTS row was not updated (lock, gate or change)'; end if;
            insert into pipeline.field_supersessions (field, provider_id, course_id, batch_id, superseded_row_ids, new_row_id, mode, before, after_evidence_id, quote)
              values ('english', p_provider, item.course_id, batch, array[row_id], row_id, 'in_place', before, item.evidence_id, item.quote);
          end if;
          if v_write is not null and v_status = 'active' then
            insert into pipeline.admin_control_events (area, action, target, detail)
              select 'english', 'pilot_write_v1', row_id::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'D74',
                'method', 'row_verified', 'table', 'catalogue.course_english_requirements', 'row_id', row_id,
                'provider_id', p_provider, 'course_id', item.course_id, 'source_id', source,
                'batch', batch, 'reader_job_id', item.job_id, 'write', v_write, 'quote', item.quote, 'before', before,
                'after', jsonb_build_object('course_id', item.course_id, 'english_test_id', test_id,
                  'overall_score', item.overall, 'component_scores', item.components, 'status', 'active',
                  'source_id', source, 'evidence_id', item.evidence_id),
                'evidence', jsonb_build_object('id', e.id, 'sha256', item.sha256, 'url', e.source_url, 'storage_path', e.storage_path))
                from pipeline.evidence_artifacts e where e.id = item.evidence_id and e.content_hash = item.sha256
              returning id into strict event_id;
            admitted := array_append(admitted, item.course_id);
            disposition := 'ADMITTED';
          elsif v_write is not null then
            disposition := 'ENGLISH_BANDS_GATE_HELD';
          end if;
        end if;
      exception when others then
        event_id := null; row_id := null;
        disposition := 'DOCUMENT_WRITE_ROLLED_BACK';
      end;
    end if;
    insert into pipeline.d74_row_dispositions (batch_id, evidence_id, row_number, course_id, quote, sha256, reason, receipt_id, proof_ok, proposed_value)
    values (batch, item.evidence_id, item.row_number, item.course_id, item.quote, item.sha256, disposition, event_id,
      item.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES', 'FIELD_ALREADY_FILLED'),
      jsonb_build_object('test_code', 'IELTS', 'title', item.title, 'overall_score', item.overall, 'component_scores', item.components));
  end loop;
  if cardinality(admitted) > 0 then
    update pipeline.d74_field_batches b set publication = security.gdam_publish_v1(admitted, 'courses', 'english') where b.id = batch;
  end if;
  return security.d74_batch_readback_v1(batch);
end $function$;
comment on function security.english_document_admit_v1(uuid, uuid, integer, integer) is
  'CF-247 s1856 (S1ENG-057 E3): on request, writes the IELTS rows proven from a university''s own English document (exact unique title), with pilot_write_v1 receipts in a D74 English batch.';
revoke all on function security.english_document_admit_v1(uuid, uuid, integer, integer) from public, anon, authenticated;

-- read back
do $rb$
declare n int;
begin
  if not exists (select from pipeline.reader_rule_keys where field = 'english' and rule_key = 'sources' and allowed ? 'provider_document') then
    raise exception 's1856 read-back: english.sources does not accept provider_document';
  end if;
  -- the USyd document reads (the rule is not set for USyd, so every row is held ENGLISH_SOURCE_NOT_ALLOWED: nothing is written)
  select count(*) into n from security.d74_english_document_proofs_v1('68022bdf-43e8-44b3-ac14-e9eed9f71e83', 'bb8ca59a-3dfa-44aa-a3bb-baf7e84fd645',
                                                                       extract(year from now() at time zone 'Australia/Melbourne')::int + 1);  -- fixed: next year
  if n < 1 then raise exception 's1856 read-back: the USyd document gives no rows'; end if;
  raise notice 's1856: the USyd document gives % title rows', n;
end $rb$;

-- component register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.d74_english_document_proofs_v1', 'Layer 2', 'English', 'Proofs of IELTS lines of a university''s own English document, exact unique title', 'active', 's1856', 'S1ENG-20261208-057 E3'),
  ('function', 'security.english_document_admit_v1', 'L4 admit', 'English', 'On-request writer of IELTS rows from a university''s own English document, with receipts', 'active', 's1856', 'S1ENG-20261208-057 E3'),
  ('setting', 'reader_rules.english.document_title_starts', 'L4 admit', 'English', 'Reader rule: words course titles start with in an English document', 'active', 's1856', 'S1ENG-20261208-057 E3')
on conflict do nothing;
