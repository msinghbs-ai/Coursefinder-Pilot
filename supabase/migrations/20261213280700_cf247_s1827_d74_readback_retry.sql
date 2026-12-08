-- CF-247 s1827 (S2-Dev-B, 8 Dec 2026; COORD-20261208-452 item 2, from SPRINT-C): a D74 batch stays awaiting_readback until every receipt is
--   valid or invalid. A receipt whose consumer read-back came back cannot_validate (consumer_not_showing or refresh_not_acknowledged) was read again
--   only when a refresh revision of its course was acknowledged AFTER that read-back. When the acknowledgement came first (the consumer had not yet
--   served the refreshed row) or never came again, the receipt was never read again and the batch never finished (UOW 33e7b8d4 cleared itself;
--   four batches today hold 23 such receipts, 618269c4, d400e079, ecef7ea4 and 24bc8194).
--   security.d74_validate_pending_v1 now also reads such a receipt again once its last read-back is older than d74.consumer_retry_minutes
--   (new setting), oldest first, inside the existing per-run cap. Guarded edit.
-- Replaces: nothing.
-- Retires: nothing.
--   The setting is named d74.* on purpose: every pipeline setting named validator.* is part of security.pilot_write_validator_md5_v1, and a new one
--   would invalidate the validator qualification and stop every read-back and the autoswitch.
-- G1: no job (the D74 ticks). G2: one setting. G3: no consumer object (it reads the consumer, never changes it). Nothing dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,sort,section,used_by,reason) values
('pipeline','d74.consumer_retry_minutes','Consumer read-back: minutes before a cannot-validate receipt is read again',
  'A D74 receipt the consumer did not yet show is read back again after this many minutes, even with no new refresh acknowledgement, so its batch can finish.',
  'number','15',1,1440,'minutes',3694,'D74','security.d74_validate_pending_v1','s1827 COORD-20261208-452')
on conflict do nothing;

do $edit$
declare
  v_sig regprocedure := 'security.d74_validate_pending_v1(uuid,integer)'::regprocedure;
  v_def text := pg_get_functiondef('security.d74_validate_pending_v1(uuid,integer)'::regprocedure);
  v_anchor text := $a$          and r.acknowledged_at>o.validated_at))$a$;
  v_new text := $a$          and r.acknowledged_at>o.validated_at)
        -- s1827 (COORD-20261208-452 item 2): or its last read-back is old enough to try again
        or o.state='cannot_validate' and o.reason in ('consumer_not_showing','refresh_not_acknowledged')
          and o.validated_at<now()-make_interval(mins=>security.pipeline_num_v1('d74.consumer_retry_minutes',15)::integer))$a$;
begin
  if md5((select prosrc from pg_proc where oid = v_sig)) <> '6174925d5fc53eefab8c39638612945a' then
    raise exception 's1827: security.d74_validate_pending_v1 is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1827: anchor not found exactly once'; end if;
  execute replace(v_def, v_anchor, v_new);
  if position('d74.consumer_retry_minutes' in pg_get_functiondef(v_sig)) = 0 then raise exception 's1827: edit not applied'; end if;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('setting', 'd74.consumer_retry_minutes', 'L4 admit', 'Admission', 'Minutes before a cannot-validate D74 receipt is read back again', 'active', '{}'::text[], 's1827', 'COORD-20261208-452')
on conflict do nothing;
