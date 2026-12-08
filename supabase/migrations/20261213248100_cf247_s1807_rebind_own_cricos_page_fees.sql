-- CF-247 s1807 (S1-Build, 8 Dec 2026; COORD-20261208-426 item 12, handed to S1-Build by COORD-20261208-439; Platform Admin "Yes to all" 8 Dec 2026 09:24):
--   The AU tuition identity gate quarantined 43 UniSQ and 4 JCU 2027 fees (status unverified, D74 key CODE:d74:2027), and 10 more at Sydney.
--   Each fee came from its course's official course page, and that page prints the course's own CRICOS code. The gate reads the course's older
--   coverage_course_pages record instead, which is a different address bound by title (exact_title or adapter_title).
--   Decision: REBIND, not accept. Putting a title basis into the AU tuition identities would widen the gate for every university.
--   1. security.course_page_rebind_v1 proves identity from a stored copy of the address. It found the copy only when the evidence named the
--      course, or no entity with the provider in its metadata. On-demand captures name the provider as their entity, so a page that prints
--      the course's own code was never proven ("identity waits for a container read"). It now also takes evidence whose entity is the provider,
--      when the metadata names the same provider. One guarded in-place edit. The anchor is not touched by s1816 (#2109). The live body may be
--      before or after s1816; both md5s are accepted.
--   2. Applied once, through the governed routes: for every unverified D74 tuition fee whose own evidence page meets all the conditions below,
--      security.course_page_rebind_v1 rebinds the course page to that page (basis cricos_code_on_page; one control event each, with the old
--      address). security.native_fee_readmit_v1 then re-admits the fee: the identity gate decides again and the Layer 4 item closes.
--      The conditions:
--      - the page is on the provider's own host and is the course's active official link;
--      - its container reading prints the course's own CRICOS code;
--      - no other course is bound to that page;
--      - the course has no active fee for that year and type.
--      A fee whose rebind does not prove identity is left unverified.
-- Replaces: security.course_page_rebind_v1 as live on 8 Dec 2026 (prosrc md5 74aa753714aa5b1c00fe2751288c08b3, or 4be33fd57d02627f1c3655fb71f027d3 after s1816).
-- Retires: nothing.
-- G1: no job. G2: no new operational value. G3: no consumer object changed (the fees become active through the existing writer and gate).
-- Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $m$
declare
  d text;
  a_old constant text := $o$     and (e.entity_id = p_course_id or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)$o$;
  a_new constant text := $o$     and (e.entity_id = p_course_id or (e.entity_id is null or e.entity_id = v_pid) and e.metadata->>'provider_id' = v_pid::text)  -- s1807: on-demand captures name the provider as their entity$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)
       not in ('74aa753714aa5b1c00fe2751288c08b3', '4be33fd57d02627f1c3655fb71f027d3') then
    raise exception 's1807 pre-check: course_page_rebind_v1 changed';
  end if;
  d := pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure);
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1807: anchor not found exactly once'; end if;
  execute replace(d, a_old, a_new);
  if position('s1807: on-demand captures name the provider' in (select prosrc from pg_proc where oid = 'security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) = 0 then
    raise exception 's1807 post-check: the edit is not in the live body';
  end if;
end $m$;

-- the quarantined D74 fees whose own page proves the course, rebound and re-admitted through the governed routes
do $apply$
declare
  r record; res text; ids uuid[] := '{}'; ra jsonb; skipped int := 0; proven int := 0; still int;
  reason constant text := 'CF-247 s1807 (COORD-20261208-426 item 12): the fee''s own official course page prints the course''s own CRICOS code (GOLD2); rebind replaces a title-bound record';
begin
  for r in
    select f.id fid, f.course_id, c.provider_id, upper(c.course_code) code, e.source_url
      from catalogue.course_fees f
      join catalogue.courses c on c.id = f.course_id and c.lifecycle_status = 'active'
      join pipeline.evidence_artifacts e on e.id = f.evidence_id and e.storage_path is not null
     where f.status = 'unverified' and f.fee_type = 'provider_current_tuition' and f.source_fee_key like '%:d74:%'
       and security.provider_page_host_v1(c.provider_id, e.source_url) = 'own'
       and exists (select 1 from catalogue.course_links l where l.course_id = c.id and l.status = 'active' and l.link_type in ('official_course', 'official')
                    and security.d74_same_course_page_v1(c.provider_id, l.url, e.source_url))
       and exists (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok'
                    and (coalesce(x.output->'cricos_codes', '[]'::jsonb) ? upper(c.course_code) or upper(coalesce(x.output->>'cricos', '')) = upper(c.course_code)))
       and not exists (select 1 from pipeline.coverage_course_pages g where g.url = e.source_url and g.course_id <> c.id and g.status = 'bound')
       and not exists (select 1 from catalogue.course_fees a where a.course_id = f.course_id and a.status = 'active' and a.fee_year = f.fee_year
                        and a.audience = f.audience and a.fee_type = f.fee_type)
     order by f.id
  loop
    res := security.course_page_rebind_v1(r.course_id, r.source_url, 'cricos_code_on_page', reason);
    if res like '%identity cricos_code from stored evidence%'
       and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = r.course_id and g.status = 'bound' and g.identity_basis = 'cricos_code' and g.url = r.source_url) then
      ids := ids || r.fid; proven := proven + 1;
    else
      skipped := skipped + 1;
    end if;
  end loop;
  if cardinality(ids) > 0 then ra := security.native_fee_readmit_v1(ids); end if;
  select count(*) into still from catalogue.course_fees f where f.id = any (ids) and f.status <> 'active';
  if still > 0 then raise exception 's1807 post-check: % rebound fee(s) were not re-admitted (%)', still, ra; end if;
  raise notice 's1807 applied: % rebound and re-admitted, % left unverified (identity not proven), readmit %', proven, skipped, ra;
end $apply$;
