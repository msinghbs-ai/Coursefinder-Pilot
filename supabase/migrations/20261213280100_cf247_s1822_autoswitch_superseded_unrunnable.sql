-- CF-247 s1822 (S2-Dev-B, 8 Dec 2026; COORD-20261208-445, URGENT, found by S2-Adapters-2): autoswitch skips every newer version of a module while
--   the ACTIVE version's attempt is open (activation_id set, rollback_id null, first_cycle_checked_at null). Active versions bound to the old reader
--   build never complete a first cycle (their runs refuse NOT_BOUND_TO_BUILD), so 26 of 42 attempts never settle and no version qualified on the
--   confirmed build can switch on.
--   security.mapping_autoswitch_unrunnable_v1(attempt) says when an open attempt settles as 'superseded_unrunnable': its version is not bound to
--   the confirmed intended reader build (the activation check's NOT_BOUND_TO_BUILD), it has written nothing since it was switched on (no
--   pilot_write_v1 receipt for its table and mapping version), its first cycle is not measured, and a newer qualified or active version of the
--   same university exists. security.mapping_autoswitch_tick_v1 settles such an attempt (first_cycle_checked_at, the reason kept in rollback),
--   so the newer version is a candidate in the same tick. The rollback guard is unchanged for a version that wrote anything.
-- Replaces: nothing.
-- Retires: nothing.
-- G1: no new job (the autoswitch tick). G2: no new value. G3: no consumer object. Nothing dropped or deleted.

create or replace function security.mapping_autoswitch_unrunnable_v1(p_attempt bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  a pipeline.mapping_autoswitch_attempts;
  v_build text := (select s.value #>> '{}' from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'cycle.intended_reader_build');
  v_conf timestamptz; v_q jsonb; v_newer integer; v_ev jsonb;
begin
  select * into a from pipeline.mapping_autoswitch_attempts x where x.id = p_attempt;
  if not found or a.activation_id is null or a.rollback_id is not null or a.first_cycle_checked_at is not null then return null; end if;
  select max(c.confirmed_at) into v_conf from pipeline.reader_build_confirmations c where c.build = v_build and c.superseded_at is null;
  if v_conf is null then return null; end if;  -- no confirmed build: nothing can be called unrunnable
  select v.qualification into v_q from pipeline.uni_adapter_mapping_versions v where v.provider_id = a.provider_id and v.version = a.version;
  if coalesce(v_q->>'reader_build', '') = v_build and coalesce(nullif(v_q->>'bound_at', '')::timestamptz, '-infinity'::timestamptz) >= v_conf then return null; end if;
  -- it wrote nothing for this module and version since it was switched on
  if exists (select 1 from pipeline.admin_control_events e
              where e.created_at >= a.attempted_at and e.detail->>'contract' = 'pilot_write_v1'
                and e.detail->>'provider_id' = a.provider_id::text and e.detail->>'mapping_version' = a.version::text
                and (a.module, e.detail->>'table') in (('fees', 'catalogue.course_fees'), ('intakes', 'catalogue.course_intakes'),
                     ('entry', 'catalogue.course_entry_requirements'), ('entry', 'catalogue.provider_entry_matrix'),
                     ('english', 'catalogue.course_english_requirements'), ('scholarships', 'scholarship.scholarships'))) then
    return null;
  end if;
  v_ev := security.mapping_autoswitch_cycle_evidence_v1(p_attempt);
  if v_ev->>'status' in ('measured', 'first_cycle_zero_writes_confirmed') then return null; end if;  -- the tick settles these itself
  select max(v.version) into v_newer from pipeline.uni_adapter_mapping_versions v
   where v.provider_id = a.provider_id and v.version > a.version and v.state in ('qualified', 'active');
  if v_newer is null then return null; end if;
  return jsonb_build_object('settled_as', 'superseded_unrunnable', 'decision', 'COORD-20261208-445',
                            'version', a.version, 'version_build', v_q->>'reader_build', 'confirmed_build', v_build,
                            'newer_version', v_newer, 'evidence', v_ev);
end $function$;
comment on function security.mapping_autoswitch_unrunnable_v1(bigint) is
  'CF-247 s1822 (COORD-20261208-445): the reason an open autoswitch attempt settles as superseded_unrunnable (its version is not bound to the confirmed reader build, it wrote nothing, and a newer qualified version exists), or null.';
revoke all on function security.mapping_autoswitch_unrunnable_v1(bigint) from public, anon, authenticated;
grant execute on function security.mapping_autoswitch_unrunnable_v1(bigint) to service_role;

do $edit$
declare
  v_def text := pg_get_functiondef('security.mapping_autoswitch_tick_v1()'::regprocedure);
  v_anchor text := E'        where id=row_data.id;\n    end if;\n  end loop;';
  v_new text := E'        where id=row_data.id;\n    elsif security.mapping_autoswitch_unrunnable_v1(row_data.id) is not null then  -- s1822 (COORD-20261208-445)\n'
             || E'      update pipeline.mapping_autoswitch_attempts set first_cycle_checked_at=now(),\n'
             || E'        rollback=coalesce(result,''{}''::jsonb)||security.mapping_autoswitch_unrunnable_v1(row_data.id)\n'
             || E'        where id=row_data.id;\n    end if;\n  end loop;';
begin
  if md5((select prosrc from pg_proc where oid = 'security.mapping_autoswitch_tick_v1()'::regprocedure)) <> '8bc35ad1178cafe6d26501129246482c' then
    raise exception 's1822: security.mapping_autoswitch_tick_v1 is not the body this change was written for';
  end if;
  if (length(v_def) - length(replace(v_def, v_anchor, ''))) / length(v_anchor) <> 1 then raise exception 's1822: tick anchor not found exactly once'; end if;
  execute replace(v_def, v_anchor, v_new);
  if position('mapping_autoswitch_unrunnable_v1(row_data.id) is not null' in pg_get_functiondef('security.mapping_autoswitch_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1822: tick edit not applied';
  end if;
end $edit$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.mapping_autoswitch_unrunnable_v1', 'L4 admit', 'Admission', 'Settles an autoswitch attempt whose version cannot run on the confirmed build and is superseded', 'active', '{}'::text[], 's1822', 'COORD-20261208-445')
on conflict do nothing;
