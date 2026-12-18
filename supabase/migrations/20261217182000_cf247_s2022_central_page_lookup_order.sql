-- CF-247 s2022: fix of s2016/s2018 (Engine-ReaderGateMaintenance, same approval). The central key dates page lookup still timed out under load: the
-- own-host check (security.provider_page_host_v1) ran for every provider-level stored page (about 1,700 for one university) before the configured
-- address patterns. The pages matching the configured addresses are now taken first (materialized), and only those are host-checked. Same rules,
-- same result. No job, schedule, spend or catalogue value.
-- Replaces: security.d74_deadline_central_proofs_v1 (c137934c79c75d65c36ccbafdd117a70, guarded edit)
-- Retires: nothing
do $g$
declare d text := pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure);
  o text := $o$  select e.id, e.content_hash, t.output->>'text' into v_ev, v_hash, v_text
    from pipeline.evidence_artifacts e
    join pipeline.reader_job_results t on t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash
   where e.entity_id = p_provider and security.provider_page_host_v1(p_provider, e.source_url) = 'own'  -- s2016: the university's own provider-level pages
     and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and exists (select from jsonb_array_elements_text(v_pages) p where e.source_url ~ p) and nullif(t.output->>'text', '') is not null
   order by e.captured_at desc nulls last, t.recorded_at desc limit 1;$o$;
  n text := $n$  -- CF-247 s2022: the configured addresses first (materialized), then the own-host check on those pages only
  with cand as materialized (
    select e.id, e.content_hash, e.source_url, e.captured_at from pipeline.evidence_artifacts e
     where e.entity_id = p_provider and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and exists (select from jsonb_array_elements_text(v_pages) p where e.source_url ~ p))
  select c.id, c.content_hash, t.output->>'text' into v_ev, v_hash, v_text
    from cand c
    join pipeline.reader_job_results t on t.evidence_id = c.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = c.content_hash
   where security.provider_page_host_v1(p_provider, c.source_url) = 'own' and nullif(t.output->>'text', '') is not null
   order by c.captured_at desc nulls last, t.recorded_at desc limit 1;$n$;
begin
  if md5(d) <> 'c137934c79c75d65c36ccbafdd117a70' then raise exception 's2022: d74_deadline_central_proofs_v1 is not the expected body'; end if;
  if (length(d) - length(replace(d, o, ''))) <> length(o) then raise exception 's2022: anchor not found once'; end if;
  execute replace(d, o, n);
  if strpos(pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure), 'with cand as materialized') = 0 then
    raise exception 's2022: read-back failed'; end if;
end $g$;
