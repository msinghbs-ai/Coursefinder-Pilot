-- CF-247 s1777 (S2-Build, 7 Dec 2026; COORD-20261207-399 item 2 (b), counts relayed first in S2BUILD-20261207-2045c): restore the proposals earlier
--   re-read requests superseded for countries the re-read did not give again.
--   Before s1776 both re-read paths superseded a run's proposals on request. Where the re-read then gave no row for a country, and that source has no
--   live (active or proposed) row for the country, the proposal was lost. Measured 7 Dec (re-reads of 24 Nov and 3 Dec): 177 such rows on runs whose
--   Layer 4 item is still pending (UWA 129, ACU 18, Top Education 19, CIT 8, TAFE SA 1, Sydney Institute of Higher Education 1 (India), Gateway 1), and
--   18 on UniMelb's two runs whose re-read is still queued (India).
--   1. On a done run of the source's current stored copy with a pending Layer 4 item: proposed again, provenance.reread_missing_country, on that item
--      (s1776: the D-R3 gate and the A1 count do not count them as rows of the reading). A person decides them; nothing is admitted.
--   2. On a queued run of the current copy: marked as s1776 marks a request (inactive, provenance.reread_pending), so the record keeps or supersedes them.
--   Not restored: rows of an older stored copy's run (Otago 15) and of a run with no Layer 4 item to carry them (Edvantage 9, SCU 2, Elite 1).
--   Never more than the counts relayed: the migration stops if either set has grown.
-- Replaces: nothing (a one-off data correction). Retires: nothing.
-- No function, table, setting, cron or edge function. Nothing dropped or deleted. Row values are unchanged: status, status_reason and provenance only.

do $s1777$
declare v_restore int; v_mark int;
begin
  create temp table s1777_c as  -- a session table, gone when the session ends
  select m.id, r.state run_state, li.status item_status, r.content_hash is not distinct from s.content_hash cur
    from catalogue.provider_entry_matrix m
    join pipeline.entry_matrix_runs r on r.id = m.run_id
    join pipeline.entry_matrix_sources s on s.id = r.source_id
    left join pipeline.layer4_review_items li on li.id = r.review_item_id
   where m.status = 'superseded' and m.status_reason like 'read again: %' and m.status_reason not like 'read again: the re-read gives%'
     and m.updated_at >= '2026-11-20'  -- fixed: the re-read requests of 24 Nov and 3 Dec measured on 7 Dec
     and not exists (select 1 from catalogue.provider_entry_matrix n where n.run_id = m.run_id and n.country_code = m.country_code
                       and n.created_at > m.updated_at - interval '1 minute' and n.id <> m.id)  -- fixed: the re-read's own rows came after the request
     and not exists (select 1 from catalogue.provider_entry_matrix a where a.provider_id = m.provider_id and a.source_id = m.source_id
                       and a.country_code = m.country_code and a.status in ('active', 'proposed'));
  select count(*) filter (where run_state = 'done' and cur and item_status = 'pending'), count(*) filter (where run_state = 'queued' and cur) into v_restore, v_mark from s1777_c;
  if v_restore > 177 or v_mark > 18 then raise exception 's1777: more rows than relayed (restore %, mark %); nothing changed', v_restore, v_mark; end if;

  update catalogue.provider_entry_matrix m set status = 'proposed',
         status_reason = 'restored (s1777): an earlier re-read gave no row for this country (reread_missing_country)',
         provenance = coalesce(m.provenance, '{}'::jsonb) || jsonb_build_object('reread_missing_country', true, 'restored_at', now(), 'restored_by', 'CF-247 s1777'), updated_at = now()
   where m.id in (select c.id from s1777_c c where c.run_state = 'done' and c.cur and c.item_status = 'pending');
  update catalogue.provider_entry_matrix m set status = 'inactive', status_reason = 'kept while read again (s1777)',
         provenance = coalesce(m.provenance, '{}'::jsonb) || jsonb_build_object('reread_pending', jsonb_build_object('at', now(), 'reason', 'CF-247 s1777: restored for the queued re-read')), updated_at = now()
   where m.id in (select c.id from s1777_c c where c.run_state = 'queued' and c.cur);
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('entry_matrix', 'reread_restore', 'catalogue.provider_entry_matrix',
          jsonb_build_object('change', 'CF-247 s1777', 'restored', v_restore, 'marked_for_reread', v_mark, 'request', 'COORD-20261207-399 (b)'), null);
end $s1777$;
