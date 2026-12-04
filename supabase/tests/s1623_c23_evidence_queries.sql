-- CF-247 s1623: read-only evidence queries for one controller cycle (C23) and Cycle A readiness. Replace :cycle with the cycle id.
-- Nothing here writes; the pack is saved only by calling security.mdg_cycle_a_evidence_pack_v1(:cycle, 'cycle-a', true) on purpose.

-- Readiness of the proposed mappings (before a cycle): intended build, modules, binding, blockers
select security.mdg_mapping_readiness_v1('cycle-a');

-- C23 (a) complete job receipts
select * from pipeline.mdg_cycle_c23_receipts_v1 where cycle_id = :cycle order by complete, job_id;

-- C23 (b) a source outcome per cohort key
select domain, coalesce(routed, 'none') routed, count(*) keys, count(*) filter (where has_outcome) with_outcome
  from pipeline.mdg_cycle_c23_sources_v1 where cycle_id = :cycle group by 1, 2 order by 1, 2;

-- C23 (c) an acknowledged refresh revision per admitted course
select domain, count(*) courses, count(*) filter (where acknowledged) acknowledged from pipeline.mdg_cycle_c23_refresh_v1 where cycle_id = :cycle group by 1;

-- C23 (d) read-back on Website v3 and Zoho v3 (each row asks both consumer APIs)
select domain, read_back, reason, count(*) from security.mdg_cycle_c23_readback_v1(:cycle) group by 1, 2, 3 order by 1, 2, 3;

-- The four criteria together, then the cycle guard (kept separate)
select security.mdg_cycle_c23_evidence_v1(:cycle);
select security.mdg_cycle_guard_evidence_v1(:cycle, 'cycle-a');
