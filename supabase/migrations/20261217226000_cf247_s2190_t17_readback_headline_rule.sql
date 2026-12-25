-- CF-247 s2190 Untether-Equivalence (UNTETHER-01 §6, approved by name 19 Dec 2026 20:15): T17 read-back fix inside s2187 (COORD-S1 releases 215 §5
-- and 218 §3). Generic publishing machinery only: no country, university, address, course code, amount or date.
--   The read-back of a waiting revision (security.refresh_revision_readback_v1) checked "the newest active fee row" of any kind, then needed it to be
--   a provider current tuition with a year. The consumers' headline (api.website_v2_tuition, G3, only read here) falls back to the registered
--   tuition when a course has no provider current tuition, so every such course was held as headline_fee_not_showing although both consumers show
--   what their rule picks. The read-back now checks the row that rule picks: the provider's current tuition first (unchanged check); with none, the
--   registered tuition the payloads name (source regulatory_registered), matched on amount, currency and basis. A course the consumers show only
--   its registered tuition for is held as registered_fee_only; a course with active fee rows and no headline on either consumer as
--   no_headline_served. Both are parked by the queue run (condition 3: read again once the course or its provider changes; a new fee write is a new
--   revision), never closed and never headline_fee_not_showing. A registered tuition a consumer shows differently stays not_showing.
-- Replaces: security.refresh_revision_readback_v1 (s2187 body: newest active fee row of any kind); security.search_refresh_requested_v1 (s2187 body:
--   parked only course_not_served and ambiguous_code)
-- Retires: nothing
-- Consumer API: untouched (G3); the consumers' payloads and api.website_v2_fee_basis are only read.

-- the live definitions this migration replaces (s2187), read by md5 before they are replaced
do $$
begin
  if md5(pg_get_functiondef('security.refresh_revision_readback_v1(uuid)'::regprocedure)) <> 'e26514fd36d341d80e1cf232f1f13919' then
    raise exception 's2190: security.refresh_revision_readback_v1(uuid) is not the s2187 definition this migration replaces';
  end if;
  if md5(pg_get_functiondef('security.search_refresh_requested_v1()'::regprocedure)) <> '672cfbc51ef58ec3087e990b07110f3b' then
    raise exception 's2190: security.search_refresh_requested_v1() is not the s2187 definition this migration replaces';
  end if;
end $$;

-- ---- the read-back of one course on both consumers ----------------------------------------------------------------------------------------
create or replace function security.refresh_revision_readback_v1(p_course uuid)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_code text; v_n int; pl jsonb; w jsonb; z jsonb; v_today date; v_tz text; v_ints jsonb; v_unbacked int; v_fee catalogue.course_fees%rowtype;
        v_fee_rb jsonb; v_ok boolean; v_sha jsonb; v_shown int; v_reg catalogue.course_fees%rowtype; v_any boolean;
begin
  select c.course_code into v_code from catalogue.courses c where c.id = p_course;
  if v_code is null then return jsonb_build_object('class', 'not_showing', 'reason', 'no_course_code'); end if;
  -- condition 1: the payloads are read by course code, so the code must name this course alone
  select count(*) into v_n from catalogue.courses c where upper(btrim(c.course_code)) = upper(btrim(v_code));
  if v_n > 1 then return jsonb_build_object('class', 'ambiguous_code', 'reason', 'code_on_more_than_one_course'); end if;
  pl := security.c23_course_payloads_v1(v_code); w := pl -> 'w'; z := pl -> 'z';
  v_sha := jsonb_build_object('website_v3', case when w is null then null else encode(sha256(convert_to(w::text, 'UTF8')), 'hex') end,
                              'zoho_v3', case when z is null then null else encode(sha256(convert_to(z::text, 'UTF8')), 'hex') end);
  if jsonb_typeof(w -> 'item') is distinct from 'object' and jsonb_typeof(z -> 'item') is distinct from 'object' then
    return jsonb_build_object('class', 'course_not_served', 'reason', 'neither_consumer', 'payload_sha256', v_sha);
  end if;
  if jsonb_typeof(w -> 'item') is distinct from 'object' or jsonb_typeof(z -> 'item') is distinct from 'object' then
    return jsonb_build_object('class', 'not_showing', 'reason', case when jsonb_typeof(w -> 'item') is distinct from 'object' then 'website_v3_missing' else 'zoho_v3_missing' end,
                              'payload_sha256', v_sha);
  end if;
  -- the payloads name their course by its public key, not its id: each must carry this course's code (unique, above)
  if upper(btrim(coalesce(w #>> '{item,course_code}', ''))) is distinct from upper(btrim(v_code)) or upper(btrim(coalesce(z #>> '{item,course_code}', ''))) is distinct from upper(btrim(v_code)) then
    return jsonb_build_object('class', 'ambiguous_code', 'reason', 'payload_names_another_course', 'payload_sha256', v_sha);
  end if;
  -- (i) the future intakes: every active row starting on or after today reads showing, and no intake a consumer lists lacks an active row
  v_tz := coalesce(nullif(security.toolset_setting('portal', 'default_timezone') #>> '{}', ''), 'UTC');
  v_today := (now() at time zone v_tz)::date;
  select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'class', security.c23_row_readback_v1('intakes', i.id, w, z) ->> 'class') order by i.start_date, i.id), '[]'::jsonb)
    into v_ints from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active' and i.start_date >= v_today;
  select count(*) into v_unbacked
    from jsonb_array_elements(case when jsonb_typeof(w #> '{item,intakes}') = 'array' then w #> '{item,intakes}' else '[]'::jsonb end
                              || case when jsonb_typeof(z #> '{item,intakes}') = 'array' then z #> '{item,intakes}' else '[]'::jsonb end) t
   where not exists (select 1 from catalogue.course_intakes i where i.course_id = p_course and i.status = 'active'
                       and ((t ->> 'start_date') is not null and i.start_date::text = t ->> 'start_date'
                            -- a month-only intake (no day is inferred, Rule B) is shown by its label and backed by an active row with no date and that label
                            or (t ->> 'start_date') is null and i.start_date is null and lower(btrim(i.intake_label)) = lower(btrim(coalesce(t ->> 'label', '')))));
  -- (ii) the headline fee, as the consumers' headline rule picks it (s2190, COORD-S1 releases 215 §5 and 218 §3): the provider's current tuition
  -- first (its newest year), checked on the two payloads as fee_readback_v2 checks it (T18 headline rule); with none, the registered tuition the
  -- payloads name (source regulatory_registered), matched on amount, currency and basis. A course the consumers show only its registered tuition
  -- for is registered_fee_only, and one with active fee rows that neither consumer shows a headline for is no_headline_served: both are parked
  -- under their own class (a rerun cannot change them), never headline_fee_not_showing.
  select * into v_fee from catalogue.course_fees f where f.course_id = p_course and f.status = 'active' and f.fee_type = 'provider_current_tuition'
   order by f.fee_year desc nulls last, f.updated_at desc nulls last, f.id limit 1;
  v_shown := (case when jsonb_typeof(w #> '{item,tuition}') = 'object' then 1 else 0 end) + (case when jsonb_typeof(z #> '{item,tuition}') = 'object' then 1 else 0 end);
  if v_fee.id is not null then
    v_ok := (security.c23_row_readback_v1('fees', v_fee.id, w, z) ->> 'class') = 'showing'
            and security.fee_headline_current_v1(v_fee.course_id, v_fee.fee_year, w #> '{item,tuition}')
            and security.fee_headline_current_v1(v_fee.course_id, v_fee.fee_year, z #> '{item,tuition}');
    v_fee_rb := jsonb_build_object('id', v_fee.id, 'rule', 'provider_current', 'class', case when v_ok then 'showing' else 'not_showing' end);
  else
    select * into v_reg from catalogue.course_fees f where f.course_id = p_course and f.status = 'active' and f.fee_type = 'tuition'
       and f.audience = 'international' and f.basis = 'registered_total_course'
     order by f.updated_at desc nulls last, f.id limit 1;
    v_ok := v_reg.id is not null and v_shown = 2
            and w #>> '{item,tuition,source}' = 'regulatory_registered' and z #>> '{item,tuition,source}' = 'regulatory_registered'
            and (w #>> '{item,tuition,amount}')::numeric = v_reg.amount and (z #>> '{item,tuition,amount}')::numeric = v_reg.amount
            and w #>> '{item,tuition,currency}' = btrim(v_reg.currency_code) and z #>> '{item,tuition,currency}' = btrim(v_reg.currency_code)
            and w #>> '{item,tuition,basis}' = api.website_v2_fee_basis(v_reg.basis) and z #>> '{item,tuition,basis}' = api.website_v2_fee_basis(v_reg.basis);
    v_any := exists (select 1 from catalogue.course_fees f where f.course_id = p_course and f.status = 'active');
    v_fee_rb := jsonb_build_object('id', case when v_ok or v_shown = 0 then v_reg.id end, 'rule', case when v_reg.id is not null then 'registered' end,
      'class', case when v_ok then 'registered_fee_only'
                    when v_shown = 0 and v_any then 'no_headline_served'
                    when v_shown = 0 then 'none_shown'
                    when not v_any then 'shown_without_row'
                    else 'not_showing' end);
  end if;
  return jsonb_build_object(
    'class', case when v_unbacked = 0 and not exists (select 1 from jsonb_array_elements(v_ints) e where e ->> 'class' <> 'showing')
                   then case when v_fee_rb ->> 'class' in ('showing', 'none_shown') then 'showing'
                             when v_fee_rb ->> 'class' in ('registered_fee_only', 'no_headline_served') then v_fee_rb ->> 'class'
                             else 'not_showing' end
                   else 'not_showing' end,
    'reason', case when exists (select 1 from jsonb_array_elements(v_ints) e where e ->> 'class' <> 'showing') then 'future_intake_not_showing'
                   when v_unbacked > 0 then 'intake_shown_without_row'
                   when v_fee_rb ->> 'class' = 'registered_fee_only' then 'consumers_show_the_registered_tuition_only'
                   when v_fee_rb ->> 'class' = 'no_headline_served' then 'active_fees_but_no_headline_served'
                   when v_fee_rb ->> 'class' not in ('showing', 'none_shown') then 'headline_fee_not_showing' end,
    'intakes', v_ints, 'intakes_shown_without_row', v_unbacked, 'fee', v_fee_rb, 'today', v_today, 'payload_sha256', v_sha);
end $function$;
revoke all on function security.refresh_revision_readback_v1(uuid) from public, anon, authenticated;
comment on function security.refresh_revision_readback_v1(uuid) is 'CF-247 s2187 (T17 a), s2190: the read-back of one course on Website v3 and Zoho v3 (security.c23_course_payloads_v1, read once): both serve the course, every active intake from today (portal.default_timezone) reads showing and none is shown without a row, and the headline fee the consumers'' rule picks reads showing: the provider current tuition (fee_readback_v2 rule), else the registered tuition matched on amount, currency and basis (registered_fee_only, parked), or no headline on either consumer while active fees exist (no_headline_served, parked). Returns the class, the reason, the rows checked and both payloads'' SHA-256.';

-- ---- the queue run: parks the two new classes beside course_not_served and ambiguous_code ----------------------------------------------------
create or replace function security.search_refresh_requested_v1()
returns jsonb language plpgsql security definer set search_path to 'pg_catalog', 'search'
as $function$
declare v_ids bigint[]; r jsonb; v_due jsonb; x record; v_batch int; v_rb jsonb; v_acked int := 0; v_classes jsonb := '{}'::jsonb; v_parked int; v_rebuild boolean;
begin
  select array_agg(id) into v_ids from search.refresh_requests where processed_at is null;
  -- s2187 T17 (b): with no refresh request, waiting revisions are still read back, one batch per run, without a rebuild
  v_rebuild := v_ids is not null;
  if not v_rebuild and not exists (select 1 from pipeline.refresh_revisions v where v.state = 'pending' and v.projection_contract = 'courses') then
    return jsonb_build_object('pending', 0);
  end if;
  -- v2.15.307: requests from Enrich fields tasks and enrichment plans only: at most one full comparison every search.refresh_min_gap_minutes
  if v_rebuild and not exists (select 1 from search.refresh_requests q where q.id = any(v_ids) and q.requested_by !~ '^(enrich fields task|enrichment plan) ')
     and exists (select 1 from search.refresh_requests q where q.processed_at > now() - make_interval(mins => security.pipeline_num_v1('search.refresh_min_gap_minutes', 30)::int)) then
    return jsonb_build_object('pending', cardinality(v_ids), 'held', 'automatic requests wait for the refresh gap');
  end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer')) then  -- fixed: the one writer lock (W27)
    return jsonb_build_object('pending', coalesce(cardinality(v_ids), 0), 'held', 'another search-document writer is running; the requests wait for the next run');
  end if;
  -- s2185 T17: the revisions pending before the rebuild are the ones it covers; a later one waits for its own run.
  -- s2187 T17 (a), (b): the oldest pending revisions up to publish.revision_close_batch, leaving out the parked holds whose course and provider
  -- have not changed since they were held (condition 3)
  v_batch := greatest(1, least(1000, security.pipeline_num_v1('publish.revision_close_batch', 100)::int));
  select count(*) into v_parked from pipeline.refresh_revisions v join pipeline.refresh_revision_holds h using (course_id, projection_contract, scope_key, input_revision)
   where v.state = 'pending' and v.projection_contract = 'courses' and h.parked and not security.refresh_revision_hold_stale_v1(h.course_id, h.held_at);
  select jsonb_agg(jsonb_build_object('c', v.course_id, 'k', v.projection_contract, 's', v.scope_key, 'r', v.input_revision) order by v.input_revision) into v_due
    from (select v.* from pipeline.refresh_revisions v
           where v.state = 'pending' and v.projection_contract = 'courses'
             and not exists (select 1 from pipeline.refresh_revision_holds h where h.course_id = v.course_id and h.projection_contract = v.projection_contract
                              and h.scope_key = v.scope_key and h.input_revision = v.input_revision and h.parked and not security.refresh_revision_hold_stale_v1(h.course_id, h.held_at))
           order by v.input_revision limit v_batch) v;
  if v_rebuild then r := search.refresh_course_documents_v3(true); end if;
  -- each due revision is read back on both consumers; it is acknowledged only when they show its course (condition 2: the receipt names what was served)
  for x in select (d->>'c')::uuid c, d->>'k' k, d->>'s' s, (d->>'r')::bigint r, o from jsonb_array_elements(coalesce(v_due, '[]'::jsonb)) with ordinality t(d, o) order by o loop
    v_rb := security.refresh_revision_readback_v1(x.c);
    v_classes := jsonb_set(v_classes, array[v_rb->>'class'], to_jsonb(coalesce((v_classes->>(v_rb->>'class'))::int, 0) + 1));
    if v_rb->>'class' = 'showing' then
      perform security.refresh_revision_ack_v1(x.c, x.k, x.s, x.r,
        (select jsonb_build_object('document_md5', md5(to_jsonb(doc)::text), 'generated_at', doc.generated_at, 'publication_status', doc.publication_status)
           from search.course_documents doc where doc.course_id = x.c) || jsonb_build_object('by', 'queue', 'readback', v_rb),
        (select h.generation from pipeline.refresh_heads h where h.course_id = x.c and h.projection_contract = x.k and h.scope_key = x.s));
      delete from pipeline.refresh_revision_holds h where h.course_id = x.c and h.projection_contract = x.k and h.scope_key = x.s and h.input_revision = x.r;
      v_acked := v_acked + 1;
    else
      insert into pipeline.refresh_revision_holds as h (course_id, projection_contract, scope_key, input_revision, class, reason, detail, parked, held_at)
      values (x.c, x.k, x.s, x.r, v_rb->>'class', v_rb->>'reason', v_rb, v_rb->>'class' in ('course_not_served', 'ambiguous_code', 'registered_fee_only', 'no_headline_served'), now())
      on conflict (course_id, projection_contract, scope_key, input_revision)
      do update set class = excluded.class, reason = excluded.reason, detail = excluded.detail, parked = excluded.parked, held_at = excluded.held_at;
    end if;
  end loop;
  if v_rebuild then
    update search.refresh_requests set processed_at=now(), result=jsonb_build_object('base_applied',r->'base'->'applied_rows','base_changed',r->'base'->'changed','generation',r->'base'->'generation') where id = any(v_ids);
  end if;
  -- pending: the refresh requests still waiting (none once processed), as before; the revisions read back are reported beside it
  return jsonb_strip_nulls(jsonb_build_object('pending', case when not v_rebuild then 0 end, 'processed', case when v_rebuild then cardinality(v_ids) end, 'base_applied', r->'base'->'applied_rows',
    'revisions', jsonb_build_object('read_back', coalesce(jsonb_array_length(v_due), 0), 'acknowledged', v_acked, 'by_class', v_classes, 'parked', v_parked,
      'still_pending', (select count(*) from pipeline.refresh_revisions v where v.state = 'pending' and v.projection_contract = 'courses'))));
end $function$;
comment on function security.search_refresh_requested_v1() is 'CF-247 search refresh queue run (W27 writer lock). s2185 T17: covers the revisions pending before its rebuild. s2187 T17 (a), (b): acknowledges a revision only when both consumers read back its course (security.refresh_revision_readback_v1), at most publish.revision_close_batch a run, oldest first; with no refresh request it reads back one batch without rebuilding; held revisions are listed in pipeline.refresh_revision_holds. s2190: registered_fee_only and no_headline_served are parked.';
