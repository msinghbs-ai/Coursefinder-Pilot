-- CF-247 s2147 the bind_copy revert restores the saved old status (S3-Build QA HOLD on #2481 at 4e46760, 22 Dec 2026 04:20:52; release 116 §5(b)),
-- rolled back. A bound course row (no lock, block or pending link item, no bind event of its own) is given a bind_copy event of the s2143 shape,
-- as if a mismatch row on an older copy had been recovered to the current copy:
--   (1) revert: reverted, the row back on the older copy with its basis and read fields, and status mismatch (the saved status), not bound;
--   (2) a legacy event that saved no status: revert puts back bound.
-- A missing prerequisite fails the test (s2147-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare g pipeline.coverage_course_pages; old_e uuid; ev bigint; r jsonb; k text;
begin
  foreach k in array array['saved_status', 'legacy'] loop
    select x.* into g from pipeline.coverage_course_pages x
      join catalogue.courses co on co.id = x.course_id and co.lifecycle_status = 'active'
     where x.status = 'bound' and x.evidence_id is not null and nullif(btrim(x.url), '') is not null and x.identity_basis is not null
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = x.course_id)
       and not exists (select 1 from pipeline.course_page_blocks b where b.course_id = x.course_id and b.url = x.url)
       and not exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = x.course_id and i.status = 'pending'
                         and i.field_code in ('official_course_link', 'official_course_url', 'course_link'))
       and not exists (select 1 from pipeline.admin_control_events a where a.area = 'coverage' and a.action in ('bind_copy', 'bind_copy_reverted')
                         and a.detail ->> 'course_id' = x.course_id::text)
       and (k = 'saved_status' or x.course_id::text > coalesce(current_setting('s2147.first', true), ''))
     order by x.course_id limit 1;
    if g.course_id is null then raise exception 's2147-setup: no bound course row without a lock, block, pending link item or bind event (%)', k; end if;
    perform set_config('s2147.first', g.course_id::text, true);
    -- an older copy of the same university to put back (any open stored copy that is not the bound one)
    select e.id into old_e from pipeline.evidence_artifacts e
     where e.id <> g.evidence_id and e.storage_path is not null and (e.entity_id = g.course_id or e.entity_id = g.provider_id) limit 1;
    if old_e is null then old_e := g.evidence_id; end if;
    insert into pipeline.admin_control_events (area, action, target, detail)
    values ('coverage', 'bind_copy', 'course: ' || g.course_id,
            jsonb_build_object('course_id', g.course_id, 'evidence_id', g.evidence_id, 'url', g.url, 'identity_basis', g.identity_basis,
              'old', jsonb_build_object('evidence_id', old_e, 'identity_basis', 's2147_old_basis', 'read_status', 's2147_old_read', 'read_at', '2026-01-02T03:04:05Z')
                     || case when k = 'saved_status' then jsonb_build_object('status', 'mismatch') else '{}'::jsonb end))
    returning id into ev;
    r := security.course_page_bind_copy_revert_v1(ev, 's2147 test revert');
    if (r ->> 'reverted')::boolean is not true then raise exception '(%) not reverted: %', k, r; end if;
    select * into g from pipeline.coverage_course_pages where course_id = g.course_id;
    if g.evidence_id is distinct from old_e or g.identity_basis is distinct from 's2147_old_basis' or g.read_status is distinct from 's2147_old_read'
       or g.read_at is distinct from '2026-01-02T03:04:05Z'::timestamptz then raise exception '(%) copy, basis or read fields not restored: %', k, to_jsonb(g); end if;
    if k = 'saved_status' and g.status is distinct from 'mismatch' then raise exception '(1) the saved status mismatch was not restored: %', g.status; end if;
    if k = 'legacy' and g.status is distinct from 'bound' then raise exception '(2) a legacy event did not put back bound: %', g.status; end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2147 (saved status mismatch restored; legacy event bound)';
end $t$;
