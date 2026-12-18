-- CF-247 s2016: fix of s2014 (Engine-ReaderGateMaintenance, same approval). The central key dates page is looked up among the university's own
-- provider-level evidence (entity_id = the provider, index evidence_entity_idx) before the own-host check, instead of testing every stored page:
-- the s2014 lookup timed out on the live table. Same result, same rules; no job, schedule, spend or catalogue value.
-- Replaces: security.d74_deadline_central_proofs_v1 (81b21f89e7db93e3432094def8823ecf, guarded edit)
-- Retires: nothing
do $g$
declare d text := pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure);
  o text := 'where security.provider_page_host_v1(p_provider, e.source_url) = ''own''';
begin
  if md5(d) <> '81b21f89e7db93e3432094def8823ecf' then raise exception 's2016: security.d74_deadline_central_proofs_v1 is not the expected body'; end if;
  if (length(d) - length(replace(d, o, ''))) <> length(o) then raise exception 's2016: anchor not found exactly once'; end if;
  execute replace(d, o, 'where e.entity_id = p_provider and security.provider_page_host_v1(p_provider, e.source_url) = ''own''  -- s2016: the university''s own provider-level pages');
  if strpos(pg_get_functiondef('security.d74_deadline_central_proofs_v1(uuid,uuid,integer)'::regprocedure), 'e.entity_id = p_provider') = 0 then
    raise exception 's2016: read-back failed';
  end if;
end $g$;
