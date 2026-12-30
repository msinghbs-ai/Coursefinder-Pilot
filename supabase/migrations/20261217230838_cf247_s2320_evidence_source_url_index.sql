-- CF-247 s2320 Evidence-SourceUrlIndex (approved by name, COORD-S1 release 517 section 3, 30 Dec 2026).
-- A stored copy is looked up by its address on every page check, fee write, start plan and page binding. The one plain index holding the address begins with source_id, so each such lookup
-- read that whole index (33 MB; 30 Dec 2026: about 150 ms from memory, 1,205 ms when not in memory, against 2 ms through an index that begins with the address).
--   * One index is added: pipeline.evidence_artifacts (source_url). No function, value, setting, job or feed changes; every query gives the same rows.
--   * The build holds writes to that table for its few seconds (it runs inside the deploy's transaction, so it cannot be built online). It gives up at once, with nothing changed, when it cannot
--     get the table within lock_timeout or build within statement_timeout.
-- Replaces: nothing
-- Retires: nothing (the index on source_id, source_url still serves the lookups by source)
-- Guards: tests/uat/cf-247-s2320-evidence-source-url-index-contract.spec.mjs; rolled-back database test supabase/tests/s2320_evidence_source_url_index.sql

set local lock_timeout = '3s';  -- fixed: writers are never kept waiting behind this lock request for longer
set local statement_timeout = '30s';  -- fixed: the longest the build may hold the table

do $pre$
begin
  if to_regclass('pipeline.evidence_artifacts_by_source_url_idx') is not null then raise exception 's2320 pre-flight: the index already exists'; end if;
  if exists (select 1 from pg_catalog.pg_index i join pg_catalog.pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0]
              where i.indrelid = 'pipeline.evidence_artifacts'::regclass and i.indisvalid and i.indpred is null and a.attname = 'source_url') then
    raise exception 's2320 pre-flight: another index already begins with the address'; end if;
end $pre$;

create index evidence_artifacts_by_source_url_idx on pipeline.evidence_artifacts using btree (source_url);
comment on index pipeline.evidence_artifacts_by_source_url_idx is 'CF-247 s2320 Evidence-SourceUrlIndex: stored copies by their address (page checks, fee writes, start plans, page binding)';

do $post$
begin
  if not exists (select 1 from pg_catalog.pg_index i where i.indexrelid = 'pipeline.evidence_artifacts_by_source_url_idx'::regclass and i.indisvalid and i.indisready and not i.indisunique
                  and pg_catalog.pg_get_indexdef(i.indexrelid) = 'CREATE INDEX evidence_artifacts_by_source_url_idx ON pipeline.evidence_artifacts USING btree (source_url)') then
    raise exception 's2320 read-back: the index is not as written'; end if;
end $post$;
