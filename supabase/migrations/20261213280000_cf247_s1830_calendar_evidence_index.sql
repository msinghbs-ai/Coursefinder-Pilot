-- CF-247 s1830 (S2-Build, 8 Dec 2026; DEVB-20261208-042): public.svc_ondemand_submit_v1 looks up a job's academic calendars with
--   metadata->>'source_kind' = 'academic_calendar' and metadata->>'provider_id' = any(...), which no index serves: every submit scans all of
--   pipeline.evidence_artifacts (296,646 rows on 8 Dec 2026, 7 of them calendars; measured 1.05 s per call). A partial index on the provider of
--   calendar evidence makes it an index lookup. Nothing else changes: no function, no data, no consumer API object (G3).
-- Replaces: nothing.
-- Retires: nothing.
-- New: index pipeline.evidence_artifacts_calendar_provider_idx. Not a table, not a scheduled job (G1). Nothing dropped or deleted.
create index if not exists evidence_artifacts_calendar_provider_idx on pipeline.evidence_artifacts ((metadata ->> 'provider_id'))
  where (metadata ->> 'source_kind') = 'academic_calendar' and storage_path is not null;
comment on index pipeline.evidence_artifacts_calendar_provider_idx is 'CF-247 s1830 (DEVB-20261208-042): the academic calendars of a provider, as svc_ondemand_submit_v1 reads them for a job''s calendar references.';
