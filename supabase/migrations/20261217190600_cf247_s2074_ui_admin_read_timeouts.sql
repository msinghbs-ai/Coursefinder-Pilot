-- CF-247 s2074 UI-AdminReadTimeouts (Platform Admin approval by name, 20 Dec 2026 about 10:30 AEDT, COORD-S1 release 60 §2): the admin reads that time out
-- for the configuration lanes (refs 65KUCW, XGECAS, TJUHVC, 23YW6B, TZ5B5Q) answer inside the existing statement budget. Query, index and paging only.
--   * security.admin_evidence_page (Reader workbench and Evidence register list; guarded edits): a list narrowed by university, linked record, country,
--     source or page address, in the default order (newest first) and with no filter that needs every row classified, first finds the ids of its page
--     through the indexes (per source, newest first; or the linked and address ids), counts its total the same way, and classifies only the rows of the
--     page. Measured live 20 Dec 2026 before this change: country 30.6 s, university 11.7 s against the 8 s limit. Every other request is read as before,
--     and the rows, statuses and total of every answer are unchanged. Planned per call (plan_cache_mode force_custom_plan), so each path uses its index.
--   * public.admin_layer23 'universities_page' (Readers › Universities; guarded edit): the Layer 4 counts per university come from
--     security.layer4_inbox_items_v2 without the item detail (counts and keys only), the same 1,712 (university, kind) counts as before
--     (checked live), 0.5 s instead of 5.8 s of the 6.9 s page.
--   * Two indexes: evidence by source newest first, and evidence links by university.
-- The governed university console (admin_adapter_builder_basics 'basics') measured 1.4 s warm and 5.7 s cold: no change; it is timed in the test.
-- No catalogue value, no setting, no role floor and no consumer (G3) object changed. Nothing dropped or deleted. Spend: none.
-- Replaces: the whole-register classification of filtered evidence lists; the Layer 4 detail build inside the Universities page.
-- Retires: nothing
-- Guards: md5 pre-checks; each edit point found exactly once. Spec: tests/uat/cf-247-s2074-ui-admin-read-timeouts-contract.spec.mjs.
-- Rolled-back proof: supabase/tests/s2074_ui_admin_read_timeouts.sql.

set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces and the index builds

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2074 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2074 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- 1. indexes
create index if not exists evidence_artifacts_source_captured_idx on pipeline.evidence_artifacts (source_id, captured_at desc nulls last, id);
create index if not exists evidence_entity_links_provider_idx on pipeline.evidence_entity_links (provider_id, evidence_id) where provider_id is not null;

-- 2. the evidence list
select pg_temp.cf_edit_def('security.admin_evidence_page(jsonb)'::regprocedure, '7ab917871c6161dc3449d6625ebb2350',
  array[
$o1$  v_url_ids uuid[];
begin$o1$,
$o2$
  with conflicts as materialized ($o2$,
$o3$      (not v_fast or e.id in (select c.id from pipeline.evidence_artifacts c order by c.captured_at desc nulls last,c.id limit v_limit+v_offset)) and$o3$,
$o4$'total',case when v_fast then (select count(*) from pipeline.evidence_artifacts) else (select count(*) from filtered) end$o4$,
$o6$captured_at desc nulls last,id limit v_limit offset v_offset$o6$
  ],
  array[
$n1$  v_url_ids uuid[];
  -- CF-247 s2074 UI-AdminReadTimeouts: the page of a narrowed list is found through the indexes first
  v_paged boolean := false; v_ids uuid[]; v_link_ids uuid[]; v_src uuid[]; v_more text; v_total bigint; v_page_ids uuid[];
begin$n1$,
$n2$

  -- CF-247 s2074 UI-AdminReadTimeouts (Platform Admin 20 Dec 2026, COORD-S1 release 60): a list narrowed by university, linked record, country, source or
  -- page address, newest first, with no filter that needs every row classified, finds the ids of its page and its total through the indexes; only the
  -- rows of that page are classified below. The same rows, statuses and total as the full read; every other request is read as before.
  v_paged := not v_fast and v_sort = 'captured' and v_direction = 'desc'
    and (v_query is null or v_url_ids is not null)
    and v_layer is null and v_job_status is null and v_status is null and v_extraction_state is null and v_freshness is null
    and v_verified_from is null and v_verified_to is null and v_conflicts is null
    and (v_url_ids is not null or v_entity_type is not null or v_entity_id is not null or v_provider_id is not null or v_country is not null or v_source_id is not null);
  if v_paged then
    v_ids := v_url_ids;
    if v_entity_type is not null or v_entity_id is not null or v_provider_id is not null then
      v_link_ids := coalesce((select array_agg(distinct el.evidence_id) from pipeline.evidence_entity_links el
                               where (v_entity_type is null or el.entity_type = lower(v_entity_type))
                                 and (v_entity_id is null or el.entity_id = v_entity_id)
                                 and (v_provider_id is null or el.provider_id = v_provider_id)), '{}');
      v_ids := case when v_ids is null then v_link_ids else array(select unnest(v_ids) intersect select unnest(v_link_ids)) end;
    end if;
    if v_source_id is not null then v_src := array[v_source_id]; end if;
    if v_country is not null then
      v_src := array(select s.id from pipeline.sources s join ref.countries co on co.id = s.country_id
                      where co.iso_alpha2 = v_country and (v_source_id is null or s.id = v_source_id));
    end if;
    -- the other row filters, each only when it is set, so each query is planned with the filters it has
    v_more := concat_ws(' and ', 'true',
      case when v_job_id is not null then 'e.job_id = $3' end,
      case when v_evidence_type is not null then 'e.evidence_type = $4' end,
      case when v_mime is not null then 'e.mime_type = $5' end,
      case when v_hash is not null then 'lower(coalesce(e.content_hash, '''')) like $6 || ''%''' end);
    if v_ids is not null then
      execute 'select count(*) from pipeline.evidence_artifacts e where e.id = any($1)'
              || case when v_src is not null then ' and e.source_id = any($2)' else '' end || ' and ' || v_more
        into v_total using v_ids, v_src, v_job_id, v_evidence_type, v_mime, v_hash;
      execute 'select coalesce(array_agg(z.id), ''{}'') from (select e.id from pipeline.evidence_artifacts e where e.id = any($1)'
              || case when v_src is not null then ' and e.source_id = any($2)' else '' end || ' and ' || v_more
              || ' order by e.captured_at desc nulls last, e.id limit $7 offset $8) z'
        into v_page_ids using v_ids, v_src, v_job_id, v_evidence_type, v_mime, v_hash, v_limit, v_offset;
    else
      execute 'select count(*) from pipeline.evidence_artifacts e where e.source_id = any($2) and ' || v_more
        into v_total using v_ids, v_src, v_job_id, v_evidence_type, v_mime, v_hash;
      -- newest first within each source (index evidence_artifacts_source_captured_idx), then merged
      execute 'select coalesce(array_agg(z.id), ''{}'') from (select x.id from unnest($2) s(id) cross join lateral'
              || ' (select e.id, e.captured_at from pipeline.evidence_artifacts e where e.source_id = s.id and ' || v_more
              || ' order by e.captured_at desc nulls last, e.id limit $7 + $8) x order by x.captured_at desc nulls last, x.id limit $7 offset $8) z'
        into v_page_ids using v_ids, v_src, v_job_id, v_evidence_type, v_mime, v_hash, v_limit, v_offset;
    end if;
  end if;

  with conflicts as materialized ($n2$,
$n3$      (not v_paged or e.id = any(v_page_ids)) and
      (not v_fast or e.id in (select c.id from pipeline.evidence_artifacts c order by c.captured_at desc nulls last,c.id limit v_limit+v_offset)) and$n3$,
$n4$'total',case when v_fast then (select count(*) from pipeline.evidence_artifacts) when v_paged then v_total else (select count(*) from filtered) end$n4$,
$n6$captured_at desc nulls last,id limit v_limit offset case when v_paged then 0 else v_offset end  -- s2074: a narrowed page is already offset$n6$
  ]);
alter function security.admin_evidence_page(jsonb) set plan_cache_mode = 'force_custom_plan';
comment on function security.admin_evidence_page(jsonb) is
  'Evidence register list (public.admin_read evidence_page). CF-247 s2074 UI-AdminReadTimeouts (20 Dec 2026): a list narrowed by university, linked record, country, source or page address, newest first, finds its page ids and total through the indexes and classifies only that page; every other request reads as before.';

-- 3. the Universities page: Layer 4 counts without the item detail
select pg_temp.cf_edit_def('public.admin_layer23(text,jsonb)'::regprocedure, 'eb0fb7678aff76a9d705710bd0a931e6',
  array[$o5$ib as materialized (select i.provider_id, i.kind, count(*) c from security.layer4_inbox_items_v1() i where i.provider_id is not null group by 1, 2)$o5$],
  array[$n5$ib as materialized (select i.provider_id, i.kind, count(*) c from security.layer4_inbox_items_v2(null, null, null, false) i where i.provider_id is not null group by 1, 2)$n5$]);
