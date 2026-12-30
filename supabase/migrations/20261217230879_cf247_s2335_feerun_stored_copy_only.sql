-- CF-247 s2335 FeeRun-StoredCopyOnly (approved by name: COORD-S1 release 558 section 3, 31 Dec 2026 02:18, Platform Admin chat, under the Platform Admin's delegation of
-- 26 December for general engine fixes; it replaces release 557 section 3). Database, one script, one edge function (fee-schedule-etl v0.9.44). Generic engine: no university,
-- list, address, path, amount or value is written here.
--   The fault (S1-Build-2, LANES 31 Dec 2026 01:34; S1-Build 01:48): the fee worker asks the read pointer only on a stored-copy read (retained_only with the copy's path and
--   SHA-256). The changed-page refresh (this function) and the by-hand workflow read the address itself, so a list switched to the reader container is read by today's parser
--   there, and a list whose layout setting is read only on a stored-copy read gives 0 rows.
--   The change:
--   (1) security.monitor_fee_stage_v1, step read: the address is stored first (worker mode capture: own site, robots.txt, $0), then that stored copy is read with retained_only and
--       its SHA-256 (fresh_evidence names the copy). A capture answer that does not name a stored checksummed copy holds the run. The preview must carry the copy's own SHA-256.
--   (2) step admit: the apply reads the same stored copy, retained_only, bound to the accepted preview's SHA-256. A run with no stored copy of that SHA-256 is held.
--   (3) scripts/fee-schedule-run.mjs (the by-hand workflow) reads a stored copy the same way: the given path with its SHA-256, or the address stored first.
--   (4) fee-schedule-etl v0.9.44: a read of the address of a list with a core pointer, or of a list whose layout setting is read only from a stored copy, is refused by name
--       (FEE_SCHEDULE_STORED_COPY_REQUIRED) instead of falling to today's parser.
--   Nothing is switched on: the refresh's fee path runs only when a changed page starts it, as before. No check, proof or writer is loosened.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is admitted by this file. Spend: none ($0 reads).
-- Replaces: security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text) (live md5 ceaed170fb5c5ee349896cfdd87532eb), the address read of the fee stage, by the stored-copy read
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2335-feerun-stored-copy-only-contract.spec.mjs; rolled-back database test supabase/tests/s2335_feerun_stored_copy_only.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text)'::regprocedure)) is distinct from 'ceaed170fb5c5ee349896cfdd87532eb' then
    raise exception 's2335 pre-flight: security.monitor_fee_stage_v1 is not the live definition this change reads';
  end if;
  perform set_config('s2335.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create or replace function security.monitor_fee_stage_v1(t pipeline.monitor_refresh_runs, provider uuid, step text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare reg pipeline.fee_schedule_registrations; mode text; req bigint; response net._http_response; answer jsonb; sha text; copy_id uuid; copy_path text; copy_sha text;
begin
 select x.* into reg from pipeline.fee_schedule_registrations x
 where (t.registration='' or x.schedule_key=t.registration) and x.url=t.url and x.state='active' and not x.capture_only
   and (t.fee_year is null or t.fee_year=x.fee_year) and x.provider_cricos=security.zoho_v2_provider_cricos_v1(provider)
   and (select count(*) from pipeline.fee_schedule_registrations y where y.url=x.url and y.provider_cricos=x.provider_cricos and y.state='active'
      and (t.registration='' or y.schedule_key=t.registration) and (t.fee_year is null or t.fee_year=y.fee_year) and not y.capture_only)=1;
 if reg.schedule_key is null then return jsonb_build_object('status','held','reason','Missing or ambiguous active fee registration for this source and edition'); end if;
 if step='read' then mode:='dry_run'; elsif step='admit' then mode:='apply';
 elsif step='validate' then
   if t.admission#>>'{applied,evidence_id}' is null or not exists(select from pipeline.evidence_artifacts a where a.id=(t.admission#>>'{applied,evidence_id}')::uuid
    and a.content_hash=t.preview_sha and a.storage_path is not null) then return jsonb_build_object('status','held','reason','Missing stored fee apply receipt'); end if;
   return jsonb_build_object('status','done','detail',t.admission->'applied');
 else return jsonb_build_object('status','done','detail',jsonb_build_object('schedule',reg.schedule_key,'operation',step)); end if;
 if mode='apply' and coalesce(t.preview_sha,'') !~ '^[0-9a-f]{64}$' then return jsonb_build_object('status','held','reason','No accepted fee preview'); end if;
 -- CF-247 s2335 FeeRun-StoredCopyOnly: a fee list is read only from a stored copy of its own address. The read step stores the address first (mode capture)...
 if mode='dry_run' and t.fee_mode is distinct from 'capture' and t.fee_mode is distinct from 'dry_run' then
   req:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_build_object('mode','capture','schedule',reg.schedule_key));
   update pipeline.monitor_refresh_runs set fee_mode='capture',fee_request=req,fresh_evidence=null,preview_sha=null where run_id=t.run_id;
   return jsonb_build_object('status','wait','reason','Registered schedule capture requested');
 end if;
 -- ...then reads that copy, retained_only with its SHA-256
 if t.fee_mode='capture' then
   if mode<>'dry_run' then return jsonb_build_object('status','held','reason','No accepted fee preview'); end if;
   select * into response from net._http_response where id=t.fee_request;
   if response.id is null then return jsonb_build_object('status','wait','reason','Waiting for the registered schedule capture'); end if;
   if response.status_code is distinct from 200 or response.timed_out or response.error_msg is not null then
     return jsonb_build_object('status','held','reason','Registered schedule capture failed','detail',jsonb_build_object('request',t.fee_request,'http',response.status_code)); end if;
   answer:=response.content::jsonb; sha:=answer->>'sha256';
   if answer->'ok' is distinct from 'true'::jsonb or answer->>'mode' is distinct from 'capture' or answer->>'schedule' is distinct from reg.schedule_key
     or coalesce(sha,'') !~ '^[0-9a-f]{64}$' or coalesce(answer->>'storage_path','')='' then
     return jsonb_build_object('status','held','reason','Unverified fee schedule capture'); end if;
   select e.id,e.storage_path into copy_id,copy_path from pipeline.evidence_artifacts e
    where e.storage_path=answer->>'storage_path' and e.content_hash=sha order by e.created_at desc limit 1;
   if copy_id is null then return jsonb_build_object('status','held','reason','Fee schedule capture has no stored checksummed copy'); end if;
   req:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_build_object('mode','dry_run','schedule',reg.schedule_key,'provider_id',provider,
     'retained_only',true,'storage_path',copy_path,'expected_sha256',sha));
   update pipeline.monitor_refresh_runs set fresh_evidence=copy_id,fee_mode='dry_run',fee_request=req where run_id=t.run_id;
   return jsonb_build_object('status','wait','reason','Registered schedule dry_run of the stored copy requested');
 end if;
 select e.storage_path,e.content_hash into copy_path,copy_sha from pipeline.evidence_artifacts e where e.id=t.fresh_evidence and e.storage_path is not null;
 if copy_path is null or coalesce(copy_sha,'') !~ '^[0-9a-f]{64}$' then return jsonb_build_object('status','held','reason','Missing stored fee copy'); end if;
 if t.fee_mode is distinct from mode then
   -- the apply reads the stored copy its accepted preview read, and nothing else
   if copy_sha is distinct from t.preview_sha then return jsonb_build_object('status','held','reason','Missing stored fee copy for the accepted preview'); end if;
   req:=pipeline.svc_pilot_submit_nonce('fee-schedule-etl',jsonb_build_object('mode',mode,'schedule',reg.schedule_key,'provider_id',provider,
     'retained_only',true,'storage_path',copy_path,'expected_sha256',t.preview_sha));
   update pipeline.monitor_refresh_runs set fee_mode=mode,fee_request=req where run_id=t.run_id;
   return jsonb_build_object('status','wait','reason','Registered schedule '||mode||' of the stored copy requested');
 end if;
 select * into response from net._http_response where id=t.fee_request;
 if response.id is null then return jsonb_build_object('status','wait','reason','Waiting for the registered schedule reader'); end if;
 if response.status_code is distinct from 200 or response.timed_out or response.error_msg is not null then
   return jsonb_build_object('status','held','reason','Registered schedule reader failed','detail',jsonb_build_object('request',t.fee_request,'http',response.status_code)); end if;
 answer:=response.content::jsonb; sha:=answer->>'sha256';
 if answer->'ok' is distinct from 'true'::jsonb or answer->>'mode' is distinct from mode or answer->>'schedule' is distinct from reg.schedule_key
   or coalesce(sha,'') !~ '^[0-9a-f]{64}$' or sha is distinct from copy_sha or coalesce((answer->>'parsedRows')::int,0)=0 or coalesce((answer->>'rejectedRows')::int,0)>0
   or (mode='dry_run' and coalesce((answer->>'held')::boolean,false)) or (mode='apply' and sha<>t.preview_sha) then
   return jsonb_build_object('status','held','reason','Unverified fee schedule response or rejected rows'); end if;
 if mode='dry_run' then update pipeline.monitor_refresh_runs set preview_sha=sha,read_result=jsonb_build_object('preview',answer->'preview','schedule',reg.schedule_key,'sha256',sha,'evidence_id',t.fresh_evidence) where run_id=t.run_id;
 else
   update pipeline.monitor_refresh_runs set admission=jsonb_build_object('applied',answer->'applied','schedule',reg.schedule_key,'sha256',sha) where run_id=t.run_id;
   if coalesce((answer#>>'{applied,skipped}')::int,0)>0 then return jsonb_build_object('status','held','reason','Fee writer held one or more rows','detail',answer->'applied'); end if;
 end if;
 return jsonb_build_object('status','done','detail',jsonb_build_object('mode',mode,'schedule',reg.schedule_key,'sha256',sha,'parsed',answer->'parsedRows','evidence_id',t.fresh_evidence));
end $function$;

do $post$
declare d text := pg_get_functiondef('security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text)'::regprocedure);
begin
  if d not like '%''retained_only'',true%' or d not like '%''mode'',''capture''%' or d not like '%sha is distinct from copy_sha%' then raise exception 's2335 read-back: the stored-copy read is missing'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2335.cron') then raise exception 's2335 read-back: the active jobs changed'; end if;
end $post$;
