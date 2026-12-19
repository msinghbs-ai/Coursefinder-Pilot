-- CF-247 s2066 Engine-FeeScheduleOpenSearchGate, rolled back. (a) a qualified schedule source with no gate: the helper opens it, queues the refresh,
-- and after the refresh the search document and the Website v3 headline show the provider_current fee; (b) a blocked gate stays blocked and hidden,
-- nothing queued; (c) an already-open gate row (one of the four COORD opened) is unchanged; (d) other fee writers unchanged; not qualified refused;
-- the writer is wired. The source used for (a) and (b) is a fixture whose live gate was opened by COORD at 16:12 (release 45): its gate row is
-- removed inside this rolled-back transaction to stand for a first apply. Ends by raising CF-DBTEST-PASSED.
set local statement_timeout = 0;  -- test only: the scoped search refresh of six courses
do $t$
declare src uuid := 'bd3ee459-a933-48f9-b5a7-d972c36ff6cf'; cs uuid[]; one uuid; r jsonb; before_row jsonb; v jsonb; n int;
begin
  select array_agg(distinct f.course_id) into cs from catalogue.course_fees f where f.source_id = src and f.status = 'active' and f.fee_type = 'provider_current_tuition';
  if cardinality(cs) < 1 then raise exception 'fixture: no active fees on the source'; end if;
  one := cs[1];
  -- (d) other fee writers unchanged
  if md5(pg_get_functiondef('public.svc_fee_ai_record(uuid,jsonb,numeric,text)'::regprocedure)) <> '912a8e8b811d9d3559fd870e98f37524'
     or md5(pg_get_functiondef('security.layer4_tuition_gate_open_v1(uuid,text)'::regprocedure)) <> '6f189e1713d8dbf0ef545b35f7507d44' then raise exception '(d) another fee writer changed'; end if;
  if pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure) !~ 'fee_schedule_search_gate_open_v1\(fee_source\.id, courses, p_schedule\)' then raise exception 'writer not wired'; end if;
  -- (c) already open: the row is unchanged, the refresh is queued
  select to_jsonb(g) into before_row from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition';
  r := security.fee_schedule_search_gate_open_v1(src, cs, 's2066 test');
  if r->>'outcome' <> 'already_open' or (select to_jsonb(g) from search.enrichment_source_gates g where g.source_id = src and g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition') <> before_row then
    raise exception '(c) an open gate changed: %', r; end if;
  -- (b) blocked stays blocked and hidden
  update search.enrichment_source_gates set gate_status = 'blocked' where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';
  select count(*) into n from search.course_refresh_requests;
  r := security.fee_schedule_search_gate_open_v1(src, cs, 's2066 test');
  if r->>'outcome' <> 'gate_blocked' or (select gate_status from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition') <> 'blocked'
     or (select count(*) from search.course_refresh_requests) <> n then raise exception '(b) a blocked gate was opened or queued: %', r; end if;
  perform search.refresh_course_enrichment_core_scoped_v1(cs, true);
  if (select has_provider_current_tuition from search.course_documents where course_id = one) then raise exception '(b) a blocked source shows in search'; end if;
  -- (a) first apply on a source with no gate: opened, queued, then shown
  delete from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition';  -- test: stands for a first apply
  perform search.refresh_course_enrichment_core_scoped_v1(cs, true);
  if (select has_provider_current_tuition from search.course_documents where course_id = one) then raise exception '(a) shown before the gate opened'; end if;
  r := security.fee_schedule_search_gate_open_v1(src, cs, 's2066 test');
  if r->>'outcome' <> 'opened' or (r->>'queued')::int <> cardinality(cs) then raise exception '(a) not opened and queued: %', r; end if;
  if (select gate_status from search.enrichment_source_gates where source_id = src and projection_code = 'courses' and domain_code = 'provider_current_tuition') <> 'approved' then raise exception '(a) gate not approved'; end if;
  r := security.fee_schedule_search_gate_open_v1(src, cs, 's2066 test');
  if r->>'outcome' <> 'already_open' then raise exception '(a) not idempotent: %', r; end if;
  perform search.refresh_course_enrichment_core_scoped_v1(cs, true);
  if not (select has_provider_current_tuition from search.course_documents where course_id = one) then raise exception '(a) not shown after the refresh'; end if;
  v := jsonb_path_query_first(public.website_v3_course((select course_code from catalogue.courses where id = one)), 'strict $.**.tuition');
  if v->>'source' is distinct from 'provider_current' then raise exception '(a) the Website v3 headline is not the provider_current fee: %', v; end if;
  -- not qualified, no courses
  r := security.fee_schedule_search_gate_open_v1('131feb21-420e-4138-a3dd-a51b3b8a0cd4', cs, 's2066 test');
  if r->>'outcome' <> 'not_qualified' or exists (select 1 from search.enrichment_source_gates where source_id = '131feb21-420e-4138-a3dd-a51b3b8a0cd4') then raise exception '(e) an unqualified source opened: %', r; end if;
  if security.fee_schedule_search_gate_open_v1(src, '{}', 'x')->>'outcome' <> 'no_courses' then raise exception '(e) no courses'; end if;
  raise exception 'CF-DBTEST-PASSED s2066';
end $t$;
