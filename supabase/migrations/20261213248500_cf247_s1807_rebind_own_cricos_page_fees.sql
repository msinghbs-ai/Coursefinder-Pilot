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
--   3. S2-Adapters-20261208-053: JCU's course-page figure is "2027 estimated annual tuition and student services and amenities fee", so it
--      includes SSAF and is not the tuition fee. New reader rule fees.bundled_charge_patterns (regex_list; global: tuition followed by and,
--      plus or including, then the student services and amenities fee or SSAF). A D74 fee quote that matches is held
--      FEE_BUNDLES_OTHER_CHARGES (security.d74_fee_proofs_v1, guarded edit, live md5 checked). Such a fee is also not re-admitted by step 2.
--      An empty list switches the check off.
-- Replaces: security.course_page_rebind_v1 as live on 8 Dec 2026 (prosrc md5 74aa753714aa5b1c00fe2751288c08b3, or 4be33fd57d02627f1c3655fb71f027d3 after s1816);
--   security.d74_fee_proofs_v1 as live after s1805 (prosrc md5 de3fa23253dd804b9bf52c4238ee5022).
-- Retires: nothing.
-- G1: no job. G2: the bundled-charge wording is a reader rule (Settings › Toolsets & limits › Reader rules). G3: no consumer object changed
-- (the fees become active through the existing writer and gate). Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'bundled_charge_patterns', 'Fee wording that bundles other charges',
   'A fee quote that matches one of these (regular expression fragments, case ignored; [[:space:]]+ for a space) is held FEE_BUNDLES_OTHER_CHARGES, because the figure is not the tuition fee alone (for example tuition and the student services and amenities fee). An empty list switches the check off.',
   'regex_list', null, 0, 'patterns', 'security.d74_fee_proofs_v1', true, 16, 'CF-247 s1807')
on conflict (field, rule_key) do nothing;
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
select 'global', null, 'fees', 'bundled_charge_patterns',
       '["tuition[[:space:]]+(fees?[[:space:]]+)?(and|plus|\\+|including|includes)[[:space:]]+(the[[:space:]]+)?(student[[:space:]]+services[[:space:]]+and[[:space:]]+amenities|ssaf)"]'::jsonb,
       's1807 seed (S2-Adapters-20261208-053): a tuition figure that includes the student services and amenities fee is not the tuition fee', null
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'fees' and r.rule_key = 'bundled_charge_patterns' and r.state = 'active');
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, 'list', r.value, null, null, k.unit, k.sort, 'CF-247 s1807 seed', 'Fees', k.used_by
  from pipeline.reader_rule_keys k
  join pipeline.reader_rules r on r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'
 where k.field = 'fees' and k.rule_key = 'bundled_charge_patterns'
on conflict (toolset_key, key) do nothing;
insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('setting', 'reader_rules.fees.bundled_charge_patterns', 'L4 admit', 'Fees', 'Reader rule: fee wording that bundles other charges with tuition; such a quote is held', 'active', 's1807', 'S2-Adapters-20261208-053')
on conflict do nothing;

do $p$
declare
  d text;
  b1_old constant text := $o$      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as ($o$;
  b1_new constant text := $o$      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'bundled_charge_patterns', null), 'alternation') bundled_rx  -- s1807
  ), fees as ($o$;
  b2_old constant text := $o$        then 'FEE_BASIS_UNPROVED'
$o$;
  b2_new constant text := $o$        then 'FEE_BASIS_UNPROVED'
      when coalesce(f.quote ~* cfg.bundled_rx,false) then 'FEE_BUNDLES_OTHER_CHARGES'  -- s1807 (S2-Adapters-053): not the tuition fee alone
$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure) <> 'de3fa23253dd804b9bf52c4238ee5022' then
    raise exception 's1807 pre-check: d74_fee_proofs_v1 changed';
  end if;
  d := pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure);
  if (length(d) - length(replace(d, b1_old, ''))) / length(b1_old) <> 1 then raise exception 's1807: proof anchor b1 not found exactly once'; end if;
  if (length(d) - length(replace(d, b2_old, ''))) / length(b2_old) <> 1 then raise exception 's1807: proof anchor b2 not found exactly once'; end if;
  execute replace(replace(d, b1_old, b1_new), b2_old, b2_new);
  if position('FEE_BUNDLES_OTHER_CHARGES' in (select prosrc from pg_proc where oid = 'security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure)) = 0 then
    raise exception 's1807 post-check: the proof edit is not in the live body';
  end if;
end $p$;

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
       -- s1807 (S2-Adapters-053): a figure that bundles other charges is not re-admitted as tuition
       and not exists (select 1 from pipeline.d74_row_dispositions dq join pipeline.d74_field_batches bq on bq.id = dq.batch_id and bq.field = 'fees'
                        where dq.course_id = f.course_id and dq.evidence_id = f.evidence_id
                          and coalesce(dq.quote ~* security.reader_rule_regex_v1(security.reader_rule_v1(c.provider_id, 'fees', 'bundled_charge_patterns', null), 'alternation'), false))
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
