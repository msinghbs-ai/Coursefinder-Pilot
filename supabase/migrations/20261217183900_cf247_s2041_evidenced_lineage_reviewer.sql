-- CF-247 s2041 MAINT-03 evidenced lineage and auditable reviewer (Engine-ReaderGateMaintenance, Platform Admin approval admin #3498;
-- PC-V743-ACCEPT-1825 and -1922 on s2037: "literal reviewer and manufactured parent digest not independent lineage ... fail closed without them").
--   1. Lineage is recorded, not inferred. pipeline.uni_adapter_mapping_versions.base_versions (new column) holds, for each module active when a version
--      is made, its active version and the md5 of that version's mapping, written by a BEFORE INSERT trigger from pipeline.mapping_module_state. The
--      grouped review takes the parent from there: the draft is current only when its recorded base for the module is the active version with the same
--      digest. A version made before this change has no recorded base: parent_not_evidenced (fail closed; the diagnostic counts are kept).
--   2. The reviewer is a real actor. Only a module qualification (pipeline.mapping_module_qualifications.saved_by) names one; a version-level D19
--      qualification names none: qualifier_not_auditable (fail closed). Self-qualified, expired, other-build and changed-rules checks are unchanged.
-- Reads and the snapshot shape stay; the grouped activation (re-reads the snapshot, Platform Admin, all or nothing) is unchanged.
-- Replaces: security.reader_gate_review_v1(text, uuid, text, integer) (live md5 d849a3d49a934c700487160ed7e0dffa, s2037; guarded edits)
-- Retires: nothing
alter table pipeline.uni_adapter_mapping_versions add column if not exists base_versions jsonb;
comment on column pipeline.uni_adapter_mapping_versions.base_versions is
  'CF-247 s2041: for each module active when this version was made, {"version": n, "digest": md5 of that version''s mapping}; written by the insert trigger, the evidenced parent of a draft.';

create or replace function security.mapping_version_base_tg_v1()
returns trigger language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2041: record the module bases a new mapping version is made on (the active pointers at that moment)
begin
  if new.base_versions is null then
    select jsonb_object_agg(st.module, jsonb_build_object('version', st.active_version, 'digest', md5(v.mapping::text))) into new.base_versions
      from pipeline.mapping_module_state st join pipeline.uni_adapter_mapping_versions v on v.provider_id = st.provider_id and v.version = st.active_version
     where st.provider_id = new.provider_id and st.active_version is not null;
  end if;
  return new;
end $f$;
comment on function security.mapping_version_base_tg_v1() is 'CF-247 s2041: records the active module bases of a new mapping version (evidenced lineage for MAINT-03).';
do $t$ begin
  if not exists (select 1 from pg_trigger where tgname = 'mapping_version_base' and tgrelid = 'pipeline.uni_adapter_mapping_versions'::regclass) then
    create trigger mapping_version_base before insert on pipeline.uni_adapter_mapping_versions for each row execute function security.mapping_version_base_tg_v1();
  end if;
end $t$;

do $g$
declare d text; md text; n int;
begin
  d := pg_get_functiondef('security.reader_gate_review_v1(text,uuid,text,integer)'::regprocedure); md := md5(d);
  if md <> 'd849a3d49a934c700487160ed7e0dffa' then raise exception 's2041: reader_gate_review_v1 changed (md5 %)', md; end if;
  select count(*) into n from (values
    ($o$           dv.created_by draft_author, dv.reason draft_reason, dv.created_at draft_created_at, dv.qualification vq,$o$),
    ($o$           q.draft_created_at > q.active_since current_base,$o$),
    ($o$        when not s.current_base then 'built_before_current_active'$o$),
    ($o$        when s.q_state <> 'passed' then 'not_qualified'$o$),
    ($o$                                       'parent', case when j.current_base then j.active_digest end, 'digest', j.draft_digest,$o$)) a(x)
   where (length(d) - length(replace(d, a.x, ''))) / length(a.x) = 1;
  if n <> 5 then raise exception 's2041: anchors found once: % of 5', n; end if;
  d := replace(d, $o$           dv.created_by draft_author, dv.reason draft_reason, dv.created_at draft_created_at, dv.qualification vq,$o$,
                  $o$           dv.created_by draft_author, dv.reason draft_reason, dv.created_at draft_created_at, dv.qualification vq,
           dv.base_versions -> fld.module base,  -- CF-247 s2041: the recorded base of the draft for this module$o$);
  d := replace(d, $o$           q.draft_created_at > q.active_since current_base,$o$,
                  $o$           (q.base ->> 'version') is not distinct from q.active_version::text and (q.base ->> 'digest') is not distinct from q.active_digest current_base,  -- CF-247 s2041
           q.base is not null base_recorded,$o$);
  d := replace(d, $o$        when not s.current_base then 'built_before_current_active'$o$,
                  $o$        when not s.base_recorded then 'parent_not_evidenced'  -- CF-247 s2041: no recorded base, fail closed
        when not s.current_base then 'built_before_current_active'$o$);
  d := replace(d, $o$        when s.q_state <> 'passed' then 'not_qualified'$o$,
                  $o$        when s.q_state <> 'passed' then 'not_qualified'
        when s.q_id is null then 'qualifier_not_auditable'  -- CF-247 s2041: a version-level qualification names no actor$o$);
  d := replace(d, $o$                                       'parent', case when j.current_base then j.active_digest end, 'digest', j.draft_digest,$o$,
                  $o$                                       'parent', case when j.current_base then j.base ->> 'digest' end, 'base', j.base, 'digest', j.draft_digest,$o$);
  execute d;
end $g$;
