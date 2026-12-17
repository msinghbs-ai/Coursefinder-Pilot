-- CF-247 s2015: field effective configuration and selective recovery, previewed on the live receipts and rolled back
do $test$
declare
  mel uuid := 'de6d32b0-f91b-4dd0-a3da-a542f1aba5f2';
  v_build text := security.gap_read_intended_build_v1('fields_v1');
  c_fee jsonb; c_int jsonb; c_desc jsonb; r record; v_cfg jsonb; v_seed jsonb; v_shas jsonb := '{}'::jsonb;
  v_out jsonb := '{}'::jsonb; v_prov jsonb := '{}'::jsonb; v_pages jsonb := '{}'::jsonb; v_key text; v_n int := 0;
begin
  c_fee := security.field_effective_config_v1(mel, 'provider_tuition', 2027);
  c_int := security.field_effective_config_v1(mel, 'intakes', 2027);
  c_desc := security.field_effective_config_v1(mel, 'description', 2027);
  if c_fee->>'content_sha' is distinct from (select encode(sha256(convert_to(security.d74_active_mapping_v1(mel, 'fees')::text, 'UTF8')), 'hex'))
     or c_int->>'content_sha' is distinct from (select encode(sha256(convert_to(security.d74_active_mapping_v1(mel, 'intakes')::text, 'UTF8')), 'hex'))
     or c_fee->>'field_sha' is distinct from security.d74_current_shas_v1(mel, 2027)->'fees'->>0
     or c_desc->>'d74_field' is not null or c_desc->>'content_sha' is distinct from security.gap_read_mapping_sha_v1(mel) then
    raise exception 's2015: field configuration is not the active module content: % % %', c_fee, c_int, c_desc;
  end if;
  if security.field_partition_mapping_v1(mel, c_int->>'content_sha')->'by_provider'->(mel::text) is distinct from security.d74_active_mapping_v1(mel, 'intakes')
     or security.field_partition_mapping_v1(mel, '') is not null then
    raise exception 's2015: partition mapping is not the active mapping of that content';
  end if;
  -- selective recovery preview over every completed 2027 read contract and the fields it served
  for r in
    select distinct g.provider_id, g.evidence_id, g.evidence_sha256, t.attribute
      from pipeline.gap_read_targets t join pipeline.gap_read_receipts g on g.contract_key = t.contract_key
     where g.state in ('done', 'reused', 'skipped_filled') and g.reporting_year = 2027
  loop
    if not v_shas ? r.provider_id::text then
      v_shas := v_shas || jsonb_build_object(r.provider_id::text, security.d74_current_shas_v1(r.provider_id, 2027));
    end if;
    v_cfg := security.field_effective_config_v1(r.provider_id, r.attribute, 2027, v_shas->(r.provider_id::text));
    v_key := security.gap_read_contract_v1(r.provider_id, r.evidence_id, r.evidence_sha256, 'fields_v1', 2027, v_cfg->>'digest', v_build);
    v_seed := security.gap_read_seed_v1(v_key, r.provider_id, r.evidence_id, r.evidence_sha256, 2027, v_build, v_cfg);
    v_n := v_n + 1;
    v_out := jsonb_set(v_out, array[v_seed->>'outcome'], to_jsonb(coalesce((v_out->>(v_seed->>'outcome'))::int, 0) + 1));
    v_prov := jsonb_set(v_prov, array[r.provider_id::text || '|' || (v_seed->>'outcome')],
                        to_jsonb(coalesce((v_prov->>(r.provider_id::text || '|' || (v_seed->>'outcome')))::int, 0) + 1));
    if v_seed->>'outcome' in ('changed', 'no_receipt') then
      v_pages := v_pages || jsonb_build_object(r.provider_id::text || '/' || r.evidence_id::text || '/' || (v_cfg->>'content_sha'), 1);
    end if;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2015 keys=% outcomes=% reread_pages=% build=% by_provider=%',
    v_n, v_out, (select count(*) from jsonb_object_keys(v_pages)), v_build, v_prov;
end $test$;
