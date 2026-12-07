-- CF-247 s1777 executed cases. Runs only inside a rolled-back rehearsal after 20261213231300.
create temp table s1777_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare e jsonb;
begin
  select detail into e from pipeline.admin_control_events where action = 'reread_restore' order by id desc limit 1;
  insert into s1777_t values (1, 'restored and marked as relayed (never more)', (e->>'restored')::int between 1 and 177 and (e->>'marked_for_reread')::int <= 18, e);
  insert into s1777_t values (2, 'restored rows by provider', true, (select jsonb_object_agg(coalesce(p.display_name, p.canonical_name), n) from (select provider_id, count(*) n from catalogue.provider_entry_matrix
     where provenance->>'restored_by' = 'CF-247 s1777' group by 1) z join catalogue.providers p on p.id = z.provider_id));
  insert into s1777_t values (3, 'the restored rows wait on a pending item and are proposed', not exists (select 1 from catalogue.provider_entry_matrix m join pipeline.entry_matrix_runs r on r.id = m.run_id
     left join pipeline.layer4_review_items li on li.id = r.review_item_id where m.provenance->>'restored_by' = 'CF-247 s1777' and (m.status <> 'proposed' or li.status is distinct from 'pending')), '{}'::jsonb);
end $t$;
