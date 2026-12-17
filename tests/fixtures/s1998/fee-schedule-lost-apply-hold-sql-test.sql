-- Guards: CF-247 s1998 (correction of s1995 Engine-FeeScheduleLostResponseRetry, PC #3480: never duplicate an apply) and s1995 (Platform Admin approval by name, 17 Dec 2026 21:25 AEDT): a fee-schedule step whose
-- container reply was lost re-requests it once from the same stored copy; a second loss holds; an older gap of the same schedule holds as
-- superseded; a reply still queued or younger than the setting stays pending. One rolled-back transaction after s1995. Prints PASS/FAIL lines.
begin;
-- local stand-ins for the runtime (rolled back): the allowlisted fee reader and an edge address
insert into pipeline.pilot_nonce_functions (function_name) select 'fee-schedule-etl' where not exists (select from pipeline.pilot_nonce_functions where function_name='fee-schedule-etl');
do $g$ begin execute 'grant usage, select on all sequences in schema net to postgres'; exception when others then null; end $g$;
create or replace function public.coursefinder_runtime_edge_base_url() returns text language sql as $$ select 'https://edge.invalid/functions/v1' $$;
do $t$
declare p uuid; reg_url text := 'https://fixture.invalid/fees-2027.pdf'; pc text; g1 bigint; g2 bigint; e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid();
        r jsonb; w pipeline.brain_fee_schedule_work; yr int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::int;
        lost_id bigint := 990000001; old_id bigint := 990000002;
begin
  -- a university whose host proof and single CRICOS provider code already hold in this database
  select x.provider_id, min(upper(btrim(x.registration_code))) into p, pc from catalogue.provider_registrations x
   where x.status='active' and lower(x.registration_scheme)='cricos' group by x.provider_id having count(distinct upper(btrim(x.registration_code)))=1
     and exists (select from pipeline.evidence_artifacts a where a.entity_id = x.provider_id and a.source_url ~ '^https://[^/]+/'
                  and security.provider_page_host_v1(x.provider_id, a.source_url) = 'own') order by x.provider_id limit 1;
  if p is null then raise notice 'FAIL 0 no fixture university'; return; end if;
  select substring(a.source_url from '^https://[^/]+')||'/fx-s1995-fees.pdf' into reg_url from pipeline.evidence_artifacts a
   where a.entity_id = p and a.source_url ~ '^https://[^/]+/' and security.provider_page_host_v1(p, a.source_url) = 'own' limit 1;
  delete from pipeline.fee_schedule_registrations where provider_cricos = pc and fee_year = yr;  -- rolled back: this university's one fixture schedule
  insert into pipeline.fee_schedule_registrations (schedule_key, provider_cricos, url, fee_year, basis, label, reason, fee_period, state, capture_only, bare_amounts, skip_vet)
    values ('fx_s1995_'||yr, pc, reg_url, yr, 'annual', 'fixture', 'fixture', 'year', 'active', false, false, false);
  insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata) values
    (e1, p, 'pdf', reg_url, 'fx/s1995-old', repeat('a',64), 'application/pdf', now()-interval '8 days', jsonb_build_object('provider_id',p)),
    (e2, p, 'pdf', reg_url, 'fx/s1995-new', repeat('b',64), 'application/pdf', now()-interval '4 days', jsonb_build_object('provider_id',p));
  insert into pipeline.gap_register (state, module, gap_kind, scope_kind, scope_key, source_key, provider_id, opened_by, evidence)
    values ('open','fees','unresolved_hold','university',p::text,'fx-s1995-old',p,'fixture',jsonb_build_object('schedule_key','fx_s1995_'||yr)) returning id into g1;
  insert into pipeline.gap_register (state, module, gap_kind, scope_kind, scope_key, source_key, provider_id, opened_by, evidence)
    values ('open','fees','unresolved_hold','university',p::text,'fx-s1995-new',p,'fixture',jsonb_build_object('schedule_key','fx_s1995_'||yr)) returning id into g2;
  insert into pipeline.brain_fee_schedule_work (gap_id, provider_id, reporting_year, schedule_key, evidence_id, sha256, request_id, request_action, updated_at) values
    (g1, p, yr, 'fx_s1995_'||yr, e1, repeat('a',64), old_id, 'year_context_read', now()-interval '8 days'),
    (g2, p, yr, 'fx_s1995_'||yr, e2, repeat('b',64), lost_id, 'year_context_read', now()-interval '4 days');

  -- 1. the newest copy's gap: reply lost, not queued, past the setting -> re-requested once, same copy
  r := security.brain_fee_schedule_step_v1(g2, 'year_context_read');
  select * into w from pipeline.brain_fee_schedule_work where gap_id = g2;
  if r->>'reason' = 'RETAINED_SCHEDULE_REREQUESTED' and w.lost_retry_of = lost_id and w.request_id is distinct from lost_id
     and w.evidence_id = e2 and w.sha256 = repeat('b',64) and w.request_action = 'year_context_read'
     and exists (select from pipeline.edge_invocations i where i.request_id = w.request_id and i.attempt = 2 and i.retry_of = lost_id
                   and i.body->>'storage_path' = 'fx/s1995-new' and i.body->>'expected_sha256' = repeat('b',64))
    then raise notice 'PASS 1 a lost reply is re-requested once from the same stored copy and action'; else raise notice 'FAIL 1 %', r; end if;

  -- 2. the re-request is queued: still pending, no second request
  r := security.brain_fee_schedule_step_v1(g2, 'year_context_read');
  if r->>'reason' = 'RETAINED_SCHEDULE_WORKER_PENDING' and (select request_id from pipeline.brain_fee_schedule_work where gap_id=g2) = w.request_id
    then raise notice 'PASS 2 a queued or young re-request stays pending and is not repeated'; else raise notice 'FAIL 2 %', r; end if;

  -- 3. the re-request's reply is lost too -> held, never a third request
  delete from net.http_request_queue q where q.id = w.request_id;
  update pipeline.edge_invocations set lease_until = now() - interval '1 minute' where request_id = w.request_id;
  update pipeline.brain_fee_schedule_work set updated_at = now()-interval '2 days' where gap_id = g2;
  r := security.brain_fee_schedule_step_v1(g2, 'year_context_read');
  if r::text ~ 'RETAINED_SCHEDULE_WORKER_LOST' and (select request_id from pipeline.brain_fee_schedule_work where gap_id=g2) = w.request_id
    then raise notice 'PASS 3 a second lost reply holds the gap; no third request'; else raise notice 'FAIL 3 %', r; end if;

  -- 4. an older gap of the same schedule never re-requests from its older copy
  update pipeline.gap_register set state='open' where id = g2;
  r := security.brain_fee_schedule_step_v1(g1, 'year_context_read');
  if r::text ~ 'RETAINED_SCHEDULE_SUPERSEDED' and (select request_id from pipeline.brain_fee_schedule_work where gap_id=g1) = old_id
    then raise notice 'PASS 4 an older gap of the same schedule holds as superseded'; else raise notice 'FAIL 4 %', r; end if;

  -- 5. a new action clears the spent re-request
  update pipeline.brain_fee_schedule_work set request_action = 'registration_row', year_context = 'x', preview = '{"bound":1}' where gap_id = g2;
  perform security.brain_fee_schedule_step_v1(g2, 'year_context_read');
  if (select lost_retry_of from pipeline.brain_fee_schedule_work where gap_id=g2) is null
    then raise notice 'PASS 5 a new action has its own one re-request'; else raise notice 'FAIL 5'; end if;
  -- 6. s1998: a lost reply of the apply step is never re-requested
  update pipeline.brain_fee_schedule_work set request_action = 'schedule_apply', request_id = lost_id, lost_retry_of = null, year_context = 'x',
         preview = '{"bound":1}', admission = null, updated_at = now() - interval '2 days' where gap_id = g2;
  delete from net.http_request_queue q where q.id = lost_id;
  r := security.brain_fee_schedule_step_v1(g2, 'schedule_apply');
  if r::text ~ 'RETAINED_SCHEDULE_APPLY_REPLY_LOST' and (select request_id from pipeline.brain_fee_schedule_work where gap_id=g2) = lost_id
     and not exists (select from pipeline.edge_invocations i where i.retry_of = lost_id and i.body->>'mode' = 'apply')
    then raise notice 'PASS 6 a lost apply reply holds; the apply is never sent twice'; else raise notice 'FAIL 6 %', r; end if;
end $t$;
rollback;
