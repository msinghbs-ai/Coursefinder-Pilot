-- CF-247 s2177 Engine-EvidenceRefresh (COORD-S1 release 172 §4; release 160 §3; Platform Admin approval 20 Dec 2026 22:55 and 21 Dec 2026 22:26,
-- "Two-day marathon"): a governed route that closes stored copies, so the release 160 closure list is closed by a recorded decision, never by hand.
--   * security.evidence_close_v1(p_ids uuid[], p_reason text): COORD-S1 (a direct database session with no API claims) or a signed-in PIM Admin;
--     never the service role or a lane key (the same caller check as security.aer_mapping_draft_decide_v1). Each open copy that backs no value is
--     closed: valid_to = now(), with the reason and who closed it in two new columns beside valid_to. Nothing is deleted.
--     A copy that backs a value is refused and returned as linked; it waits for a replacement or an outcome. Unknown and already closed ids are
--     returned as such. One admin_control_events row per call.
--   * security.evidence_linked_v1(p_ids uuid[]): the ids among p_ids that back a value. A copy backs a value when a row names it in
--       (a) any table of the value schemas (catalogue, scholarship, ranking, destination), through a foreign key to pipeline.evidence_artifacts
--           or an evidence column by the retention audit's naming rule (evidence_id, evidence_artifact_id, source_artifact_id, *_evidence_id),
--           read from the live catalog at call time (the stored audit column list is stale: it names a table that no longer exists);
--       (b) a pending Layer 4 item; or
--       (c) pipeline.evidence_audit_refs, as release 172 §4 says.
--     Work tables (reader results, crawl pages, lineage) are not values: they name almost every copy (52 and 51 of 60 sampled on the closure list).
--     Calibrated read-only on 24 Dec 2026 23:40 AEDT on 60 copies of the closure list: all 30 it marked linked are linked; 4 of 30 it did not are now.
--   * Closed copies stay out of every chooser. The evidence refresh and fee_work_repair_v1 already refuse them (s2170), and
--     security.course_page_bind_copy_v1 refuses them (closed_copy). security.course_page_rebind_v1 (called by course_page_refind_v1 and its reverse)
--     and course_page_rebind_v2 chose the newest copy of an address without looking at valid_to; each read now takes open copies only.
--   * Live definitions edited (read 24 Dec 2026 23:35 AEDT; the migration stops if either differs):
--       security.course_page_rebind_v1(uuid,text,text,text)   definition md5 8d7217ae24e6d94fd90ed62d24f31569
--       security.course_page_rebind_v2(uuid,text,text,text)   definition md5 0f883fd9d2d3bfb41410cdf9372bd286
-- No catalogue value: no university, host, address, path, course code, amount, date or year. G3 untouched: two nullable columns are added beside
-- valid_to on pipeline.evidence_artifacts, which no consumer function reads (tests/uat/consumer-api-baseline.json does not name it). Nothing dropped
-- or deleted. No job, schedule or setting.
-- Replaces: security.course_page_rebind_v1 (md5 8d7217ae…) and security.course_page_rebind_v2 (md5 0f883fd9…), in place
-- Retires: closing a stored copy by a direct update (there was no route; release 172 §4)
-- Guards: tests/uat/cf-247-s2177-evidence-close-contract.spec.mjs; rolled-back database test supabase/tests/s2177_evidence_close.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the table and the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) <> '8d7217ae24e6d94fd90ed62d24f31569' then
    raise exception 's2177 pre-flight: security.course_page_rebind_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure)) <> '0f883fd9d2d3bfb41410cdf9372bd286' then
    raise exception 's2177 pre-flight: security.course_page_rebind_v2 differs from the definition read'; end if;
  if to_regprocedure('security.evidence_close_v1(uuid[],text)') is not null then
    raise exception 's2177 pre-flight: security.evidence_close_v1 already exists'; end if;
end $pre$;

alter table pipeline.evidence_artifacts add column if not exists closed_reason text, add column if not exists closed_by text;
comment on column pipeline.evidence_artifacts.closed_reason is 'CF-247 s2177: why the copy was closed by security.evidence_close_v1 (valid_to set then); null for copies closed by the capture supersede path or still open';
comment on column pipeline.evidence_artifacts.closed_by is 'CF-247 s2177: who closed the copy through security.evidence_close_v1 (coord-session:<role> or admin:<user id>)';

create or replace function security.evidence_linked_v1(p_ids uuid[])
returns uuid[] language plpgsql stable security definer set search_path to '' as $function$
-- CF-247 s2177 (release 172 §4): the ids among p_ids that back a value: named by a row of a value schema (foreign key to the stored copies, or an
-- evidence column by the retention audit's naming rule), by a pending Layer 4 item, or by pipeline.evidence_audit_refs. Read live; no table list.
declare v_ids uuid[]; v_out uuid[] := '{}'; v_hit uuid[]; k record;
begin
  v_ids := array(select distinct x from unnest(coalesce(p_ids, '{}'::uuid[])) x where x is not null);
  if cardinality(v_ids) = 0 then return v_out; end if;
  for k in
    select distinct n.nspname sch, c.relname tbl, a.attname col
      from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
     where c.relkind in ('r', 'p') and a.attnum > 0 and not a.attisdropped and a.atttypid = 'uuid'::regtype
       and n.nspname in ('catalogue', 'scholarship', 'ranking', 'destination')  -- fixed: the value schemas (what the consumer reads), not a catalogue value
       and (a.attname in ('evidence_id', 'evidence_artifact_id', 'source_artifact_id') or a.attname like '%\_evidence\_id' escape '\'
            or exists (select from pg_constraint f where f.contype = 'f' and f.conrelid = c.oid and a.attnum = any (f.conkey)
                         and f.confrelid = 'pipeline.evidence_artifacts'::regclass))
  loop
    execute format('select array_agg(distinct %I) from %I.%I where %I = any ($1)', k.col, k.sch, k.tbl, k.col) into v_hit using v_ids;
    v_out := v_out || coalesce(v_hit, '{}'::uuid[]);
  end loop;
  v_out := v_out || array(select i.evidence_id from pipeline.layer4_review_items i where i.status = 'pending' and i.evidence_id = any (v_ids));
  v_out := v_out || array(select r.evidence_id from pipeline.evidence_audit_refs r where r.evidence_id = any (v_ids));
  return array(select distinct x from unnest(v_out) x where x is not null order by 1);
end $function$;

comment on function security.evidence_linked_v1(uuid[]) is 'CF-247 s2177 (Engine-EvidenceRefresh, release 172 §4): the stored copies among the ids that back a value (a value-schema row, a pending Layer 4 item or an evidence_audit_refs row); read live, used by security.evidence_close_v1';
revoke all on function security.evidence_linked_v1(uuid[]) from public, anon, authenticated, service_role;

create or replace function security.evidence_close_v1(p_ids uuid[], p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $function$
-- CF-247 s2177 (Engine-EvidenceRefresh, release 172 §4): COORD-S1 (a direct database session with no API claims) or a signed-in PIM Admin closes
-- stored copies that back no value: valid_to = now(), with the reason and who closed it. A copy that backs a value is returned as linked and left
-- open; unknown and already closed ids are returned as such. Nothing is deleted. The service role (and so any lane key) cannot close.
declare v_by text; v_ids uuid[]; v_unknown uuid[]; v_already uuid[]; v_open uuid[]; v_linked uuid[]; v_closed uuid[];
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 5 then raise exception 'COORD-S1 or a PIM Admin required' using errcode = '42501'; end if;
    v_by := 'admin:' || auth.uid()::text;
  else
    v_by := 'coord-session:' || current_user;
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception 'INVALID_INPUT: give a reason (kept)' using errcode = '22023'; end if;
  v_ids := array(select distinct x from unnest(coalesce(p_ids, '{}'::uuid[])) x where x is not null);
  if cardinality(v_ids) = 0 then raise exception 'INVALID_INPUT: name at least one stored copy' using errcode = '22023'; end if;
  -- lock the named open copies first, so a capture or a binding cannot change them between the check and the close
  perform 1 from pipeline.evidence_artifacts e where e.id = any (v_ids) and e.valid_to is null order by e.id for update;
  v_unknown := array(select x from unnest(v_ids) x where not exists (select from pipeline.evidence_artifacts e where e.id = x) order by 1);
  v_already := array(select e.id from pipeline.evidence_artifacts e where e.id = any (v_ids) and e.valid_to is not null order by 1);
  v_open := array(select e.id from pipeline.evidence_artifacts e where e.id = any (v_ids) and e.valid_to is null order by 1);
  v_linked := security.evidence_linked_v1(v_open);
  with c as (
    update pipeline.evidence_artifacts e set valid_to = now(), closed_reason = btrim(p_reason), closed_by = v_by
     where e.id = any (v_open) and not (e.id = any (v_linked)) and e.valid_to is null
    returning e.id)
  select coalesce(array_agg(c.id order by c.id), '{}'::uuid[]) into v_closed from c;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('evidence', 'evidence_close', 'evidence_artifacts',
          jsonb_build_object('by', v_by, 'reason', btrim(p_reason), 'asked', cardinality(v_ids), 'closed', to_jsonb(v_closed), 'linked', to_jsonb(v_linked),
                             'already_closed', to_jsonb(v_already), 'unknown', to_jsonb(v_unknown),
                             'reverse', 'set valid_to, closed_reason and closed_by back to null for the closed ids, with a recorded reason'));
  return jsonb_build_object('ok', true, 'asked', cardinality(v_ids), 'closed', cardinality(v_closed), 'closed_ids', to_jsonb(v_closed),
                            'linked', to_jsonb(v_linked), 'already_closed', to_jsonb(v_already), 'unknown', to_jsonb(v_unknown));
end $function$;

comment on function security.evidence_close_v1(uuid[], text) is 'CF-247 s2177 (Engine-EvidenceRefresh, release 172 §4): COORD-S1 or a PIM Admin closes stored copies that back no value (valid_to, closed_reason, closed_by; nothing deleted); linked copies are returned and left open; the service role cannot';
revoke all on function security.evidence_close_v1(uuid[], text) from public, anon, authenticated, service_role;

-- closed copies stay out of the course page rebind (both versions): each read of the stored copies of an address takes open copies only
do $rb1$
declare d text := pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure); o text; x text;
begin
  o := 'e.source_url = p_url and e.storage_path is not null';
  x := 'x.source_url = p_url and x.storage_path is not null';
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 2 then raise exception 's2177: rebind_v1 e-reads not found twice'; end if;
  if (length(d) - length(replace(d, x, ''))) / length(x) <> 2 then raise exception 's2177: rebind_v1 x-reads not found twice'; end if;
  d := replace(d, o, o || ' and e.valid_to is null /* CF-247 s2177: open copies only */');
  d := replace(d, x, x || ' and x.valid_to is null /* CF-247 s2177: open copies only */');
  execute d;
end $rb1$;

do $rb2$
declare d text := pg_get_functiondef('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure); o text;
begin
  o := 'e.source_url = p_url and e.storage_path is not null and e.content_hash is not null';
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2177: rebind_v2 read not found once'; end if;
  execute replace(d, o, o || ' and e.valid_to is null /* CF-247 s2177: open copies only */');
end $rb2$;

-- read back
do $rb$
declare a text := pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure);
        b text := pg_get_functiondef('security.course_page_rebind_v2(uuid,text,text,text)'::regprocedure);
        m text := '/* CF-247 s2177: open copies only */';
begin
  if (length(a) - length(replace(a, m, ''))) / length(m) <> 4 then raise exception 's2177 read-back: rebind_v1'; end if;
  if (length(b) - length(replace(b, m, ''))) / length(m) <> 1 then raise exception 's2177 read-back: rebind_v2'; end if;
  if to_regprocedure('security.evidence_close_v1(uuid[],text)') is null or to_regprocedure('security.evidence_linked_v1(uuid[])') is null then
    raise exception 's2177 read-back: functions missing'; end if;
  if (select count(*) from information_schema.columns where table_schema = 'pipeline' and table_name = 'evidence_artifacts'
        and column_name in ('closed_reason', 'closed_by')) <> 2 then raise exception 's2177 read-back: columns missing'; end if;
end $rb$;
