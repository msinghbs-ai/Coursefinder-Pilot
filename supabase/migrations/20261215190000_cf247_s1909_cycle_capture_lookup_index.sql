-- CF-247 s1909: the course page cycle's "captured this week?" lookup uses the address index (fix to s1905).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 and 23:06/23:07. A reported fix that ships live at once (Immediate Live
-- Activation). Generic engine work.
--
-- Measured 23:52 AEDT: after s1908 the cycle still requested no capture. security.course_page_cycle_fc_at_v1 took about 6 seconds a link: its
-- OR of an equality and a LIKE on lower(source_url) could not use evidence_artifacts_source_url_pattern_idx, so each call read the whole evidence
-- table, and the capture step's time ran out on the first link. Written as two index scans (the address itself, and its query views by a
-- text_pattern_ops range), 50 links take 72 ms. Same answer: the latest stored Firecrawl capture of the address or of a query view of it.
-- Replaces: the s1905 body of security.course_page_cycle_fc_at_v1 (md5-checked)
-- Retires: nothing
-- G1: no job. G2: nothing new. G3: no consumer object. Nothing dropped or deleted.

do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_fc_at_v1(text)'::regprocedure) <> 'd3d5fc29c80493a9e046a1e6a11f2ee4' then
    raise exception 's1909: security.course_page_cycle_fc_at_v1 is not the expected live body (CF-247 s1905)';
  end if;
end
$$;

create or replace function security.course_page_cycle_fc_at_v1(p_url text)
returns timestamptz
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  -- CF-247 s1909: two index scans on lower(source_url) (text_pattern_ops): the address, and its query views ('?' up to the next character)
  with u as (select lower(split_part(p_url, '#', 1)) full_, lower(split_part(split_part(p_url, '#', 1), '?', 1)) base)
  select max(x.captured_at) from (
    select e.captured_at, e.storage_path, e.metadata from pipeline.evidence_artifacts e, u where lower(e.source_url) = u.full_
    union all
    select e.captured_at, e.storage_path, e.metadata from pipeline.evidence_artifacts e, u
     where lower(e.source_url) ~>=~ (u.base || '?') and lower(e.source_url) ~<~ (u.base || '@')
  ) x
  where x.storage_path is not null and x.metadata->>'read_via' = 'firecrawl_scrape'
$$;
