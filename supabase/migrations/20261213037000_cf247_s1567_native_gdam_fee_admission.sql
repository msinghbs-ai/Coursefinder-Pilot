-- CF-247 s1567 (S1-Build, 3 Dec 2026). Native GDAM admission, DW-19.N1 (Platform Admin direction 13:15 AEDT, Stage 3; decision: identity option (a)).
-- Replaces: security.course_fee_identity_gate_tg() (live md5 33b71aad1a451f900bd8f20e5f830ee5), replaced only on that definition: a tuition row that
--           carries its own proof by source authority (C28) is admitted while the bound page stays recorded as exact_title.
-- Retires: holding an official fee-list row keyed by the course's own CRICOS code only because the page identity record says exact_title (lesson L37);
--          a writer that admits a fee whose source the consumer projection drops (the AU5 source_id miss, lesson L41); closing a Layer 4 item as a side
--          effect of another value (L38).
--
-- Proof by source authority (C28): the fee row (1) comes from a source approved for provider_current_tuition in the consumer projection gate
-- (search.enrichment_source_gates), belonging to the course's provider; (2) is keyed by a CRICOS code (six digits and a letter) equal to the course's own
-- code; (3) the course's own bound official page prints that code (page bind basis cricos_code_on_page). Identity records are never changed by admission;
-- a page bound by title, search or a CRICOS search stays held (option (b), a Layer 4 re-bind with a reason, stays for genuine identity corrections).
-- Writer rules: C26 fee period and course length (security.fee_annualise_v1), C27 VET rows in a university fee list are skipped (security.fee_row_is_vet_v1),
-- C29 a Layer 4 item closes only when its own value goes live (security.l4_close_own_value_v1) or a reviewer decides, C30 read-back says not published,
-- admitted but not showing (with the reason) or showing (security.fee_readback_v1), C31 a write the database refused fails that row's step, C32 a reading
-- pattern is anchored to its year (security.pattern_year_anchored_v1), and a source with no approved projection gate holds the row before any write.
-- One atomic writer: security.native_fee_admit_v1 (new or changed rows) and security.native_fee_readmit_v1 (rows already held), each row in its own
-- savepoint, the governed fence presented when given, the refresh intent (scoped projection refresh) committed with the values.
-- The 89 University of Wollongong 2027 rows that meet C28 are re-admitted here; the 29 bound by title or search stay held. No cron, job, dispatcher
-- route or setting is switched on. Nothing dropped or deleted.

do $pre$
begin
  if position('s1567' in pg_get_functiondef('security.course_fee_identity_gate_tg()'::regprocedure)) = 0
     and md5(pg_get_functiondef('security.course_fee_identity_gate_tg()'::regprocedure)) <> '33b71aad1a451f900bd8f20e5f830ee5' then
    raise exception 's1567 pre-check: course_fee_identity_gate_tg is not the expected definition (md5 %)', md5(pg_get_functiondef('security.course_fee_identity_gate_tg()'::regprocedure));
  end if;
end $pre$;

-- C28
create or replace function security.fee_source_identity_proof_v1(p_course uuid, p_source uuid, p_key text, p_fee_type text) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare v_code text; v_pid uuid; v_key_code text := upper(split_part(coalesce(p_key, ''), ':', 1)); v_basis text; v_src_pid uuid;
begin
  if p_fee_type is distinct from 'provider_current_tuition' then return jsonb_build_object('proved', false, 'reason', 'not_tuition'); end if;
  select upper(c.course_code), c.provider_id into v_code, v_pid from catalogue.courses c where c.id = p_course;
  if v_key_code !~ '^[0-9]{6}[A-Z]$' then return jsonb_build_object('proved', false, 'reason', 'row_not_keyed_by_cricos'); end if;
  if v_code is distinct from v_key_code then return jsonb_build_object('proved', false, 'reason', 'cricos_differs'); end if;
  select s.provider_id into v_src_pid from pipeline.sources s where s.id = p_source and s.status = 'active';
  if v_src_pid is distinct from v_pid then return jsonb_build_object('proved', false, 'reason', 'source_not_the_provider''s'); end if;
  if not exists (select 1 from search.enrichment_source_gates g where g.source_id = p_source and g.projection_code = 'courses'
                  and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved') then
    return jsonb_build_object('proved', false, 'reason', 'source_not_approved');
  end if;
  select p.basis into v_basis from pipeline.coverage_course_pages p where p.course_id = p_course and p.status = 'bound';
  if v_basis is distinct from 'cricos_code_on_page' then return jsonb_build_object('proved', false, 'reason', 'course_code_not_on_its_page', 'page_basis', v_basis); end if;
  return jsonb_build_object('proved', true, 'reason', 'fee_list_row_by_cricos', 'cricos', v_key_code);
end $fn$;
revoke all on function security.fee_source_identity_proof_v1(uuid, uuid, text, text) from public, anon, authenticated;
comment on function security.fee_source_identity_proof_v1(uuid, uuid, text, text) is
  'CF-247 s1567 (C28): proof by source authority for tuition: an approved official fee-list row keyed by the course''s own CRICOS code, which the course''s bound page prints.';

do $gate$
declare d text := pg_get_functiondef('security.course_fee_identity_gate_tg()'::regprocedure);
  o text := $o$  if v_ident is null then return new; end if;$o$;
  n text := $n$  if v_ident is null then return new; end if;
  -- s1567 (C28, identity option (a)): the row's own proof by source authority admits it; the page identity record is not changed
  if coalesce((security.fee_source_identity_proof_v1(new.course_id, new.source_id, new.source_fee_key, new.fee_type)->>'proved')::boolean, false) then return new; end if;$n$;
begin
  if position('s1567' in d) > 0 then return; end if;
  if (select count(*) from regexp_matches(d, 'if v_ident is null then return new; end if;', 'g')) <> 1 then raise exception 's1567: gate line not found once'; end if;
  execute replace(d, o, n);
end $gate$;

-- C26
create or replace function security.fee_annualise_v1(p_amount numeric, p_period text, p_periods_per_year numeric, p_course_years numeric) returns jsonb
language plpgsql immutable set search_path = '' as $fn$
-- s1567 (C26): a fee per study period becomes an indicative annual fee only when the periods in a year are known; a first-year (or annual) fee on a course
-- shorter than one year is a whole-course fee
begin
  if p_amount is null or p_amount <= 0 then return jsonb_build_object('amount', null, 'basis', null, 'held', 'no_amount'); end if;
  case lower(coalesce(p_period, ''))
    when 'session', 'semester', 'trimester', 'term', 'teaching_period' then
      if coalesce(p_periods_per_year, 0) <= 0 then return jsonb_build_object('amount', null, 'basis', null, 'held', 'fee_period_unknown'); end if;
      return jsonb_build_object('amount', round(p_amount * p_periods_per_year, 2), 'basis', 'indicative_annual', 'rule', 'per_period_x_periods');
    when 'year', 'annual', 'first_year' then
      if p_course_years is not null and p_course_years < 1 then return jsonb_build_object('amount', p_amount, 'basis', 'total', 'rule', 'short_course_whole_fee'); end if;
      return jsonb_build_object('amount', p_amount, 'basis', case when lower(p_period) = 'first_year' then 'indicative_annual' else 'annual' end, 'rule', 'annual');
    when 'total', 'course' then return jsonb_build_object('amount', p_amount, 'basis', 'total', 'rule', 'whole_course');
    else return jsonb_build_object('amount', null, 'basis', null, 'held', 'fee_period_unknown');
  end case;
end $fn$;
comment on function security.fee_annualise_v1(numeric, text, numeric, numeric) is 'CF-247 s1567 (C26): fee period and course-length conversion (per period x periods a year; a short course''s first-year fee is the whole-course fee).';

-- C27
create or replace function security.fee_row_is_vet_v1(p_text text, p_key text) returns boolean
language sql immutable set search_path = '' as $fn$
  -- s1567 (C27): a VET row in a university fee list (a national training code, VET or TAFE, or a Certificate I to IV) is skipped, not admitted
  select coalesce(p_text, '') ~ '\m[A-Z]{3}[0-9]{5}\M' or coalesce(p_text, '') ~* '\m(VET|TAFE)\M' or coalesce(p_text, '') ~* '\mcertificate (i|ii|iii|iv)\M'
      or coalesce(p_key, '') ~* '^[A-Z]{3}[0-9]{5}(:|$)';
$fn$;
comment on function security.fee_row_is_vet_v1(text, text) is 'CF-247 s1567 (C27): true for a VET row in a university fee list (national training code, VET or TAFE, Certificate I to IV).';

-- C32
create or replace function security.pattern_year_anchored_v1(p_pattern text) returns boolean
language sql immutable set search_path = '' as $fn$
  -- s1567 (C32): a fee or intake reading pattern names its year ({year} or a printed year), so last year's row is never read as this year's
  select coalesce(p_pattern, '') ~ '\{year\}|\{next_year\}|20[0-9]{2}';
$fn$;
comment on function security.pattern_year_anchored_v1(text) is 'CF-247 s1567 (C32): a reading pattern is anchored to its year.';

-- C29
create or replace function security.l4_close_own_value_v1(p_course uuid, p_field text, p_amount numeric, p_year int, p_ref text) returns int
language plpgsql security definer set search_path = '' as $fn$
-- s1567 (C29): only the pending item whose own proposed value is the value now live closes; nothing else is closed as a side effect
declare v_n int;
begin
  update pipeline.layer4_review_items l
     set status = 'superseded', decided_at = now(), change_control_ref = left(coalesce(p_ref, 's1567 C29: its own value went live'), 200),
         layer3_state = coalesce(l.layer3_state, '{}'::jsonb) || jsonb_build_object('closed_by', 'own_value_live', 'at', now())
   where l.entity_type = 'course' and l.entity_id = p_course and l.field_code = p_field and l.status = 'pending'
     and (l.proposed_value->>'amount')::numeric = p_amount and (l.proposed_value->>'fee_year')::int is not distinct from p_year;
  get diagnostics v_n = row_count;
  return v_n;
end $fn$;
revoke all on function security.l4_close_own_value_v1(uuid, text, numeric, int, text) from public, anon, authenticated;
comment on function security.l4_close_own_value_v1(uuid, text, numeric, int, text) is 'CF-247 s1567 (C29): close the pending Layer 4 item whose own proposed value is now live; nothing else.';

-- C30
create or replace function security.fee_readback_v1(p_fee uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare f catalogue.course_fees%rowtype; d record; v_show boolean;
begin
  select * into f from catalogue.course_fees x where x.id = p_fee;
  if f.id is null then return jsonb_build_object('class', 'not_admitted', 'reason', 'no_row'); end if;
  if f.status is distinct from 'active' then return jsonb_build_object('class', 'not_admitted', 'reason', 'held_' || coalesce(f.status, 'unknown')); end if;
  select x.publication_status, x.provider_tuition_options, x.generated_at into d from search.course_documents x where x.course_id = f.course_id;
  v_show := coalesce(d.provider_tuition_options @> jsonb_build_array(jsonb_build_object('fee_year', f.fee_year, 'amount', f.amount)), false);
  if not exists (select 1 from search.enrichment_source_gates g where g.source_id = f.source_id and g.projection_code = 'courses'
                  and g.domain_code = f.fee_type and g.gate_status = 'approved') then
    return jsonb_build_object('class', 'admitted_not_showing', 'reason', 'source_not_approved');
  end if;
  if not v_show then
    return jsonb_build_object('class', 'admitted_not_showing', 'reason', case when d.generated_at is null then 'no_document'
                              when d.generated_at < coalesce(f.updated_at, f.created_at) then 'projection_pending' else 'dropped_by_projection' end);
  end if;
  if d.publication_status is distinct from 'published' then return jsonb_build_object('class', 'not_published', 'reason', 'course_' || coalesce(d.publication_status, 'unknown')); end if;
  return jsonb_build_object('class', 'showing');
end $fn$;
revoke all on function security.fee_readback_v1(uuid) from public, anon, authenticated;
comment on function security.fee_readback_v1(uuid) is 'CF-247 s1567 (C30): read a fee back from the consumer projection: showing, not published (course hidden), admitted but not showing (with the reason), or not admitted.';

-- the atomic writer
create or replace function security.native_fee_admit_v1(p_rows jsonb, p_fence jsonb default null, p_owner text default null) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- s1567: one writer for new or changed fee rows: C27, C26, approved source, write (gates, locks, fence), C29, refresh intent, C30
declare r jsonb; a jsonb; v_id uuid; v_status text; v_out jsonb := '[]'::jsonb; v_res jsonb; v_courses uuid[] := '{}'; v_n jsonb := '{}'::jsonb; k text;
begin
  if p_fence is not null then perform security.mdg_present_v1(p_fence); end if;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) loop
    v_res := null; v_id := null;
    if security.fee_row_is_vet_v1(r->>'row_text', r->>'source_fee_key') then v_res := jsonb_build_object('outcome', 'skipped', 'reason', 'vet_row');  -- C27
    else
      a := security.fee_annualise_v1((r->>'amount')::numeric, coalesce(r->>'period', 'year'), (r->>'periods_per_year')::numeric, (r->>'course_years')::numeric);  -- C26
      if a->>'held' is not null then v_res := jsonb_build_object('outcome', 'held', 'reason', a->>'held');
      elsif not exists (select 1 from search.enrichment_source_gates g where g.source_id = (r->>'source_id')::uuid and g.projection_code = 'courses'
                         and g.domain_code = coalesce(r->>'fee_type', 'provider_current_tuition') and g.gate_status = 'approved') then
        v_res := jsonb_build_object('outcome', 'held', 'reason', 'source_not_approved');  -- never admit a row the projection would drop
      else
        begin  -- C31: a write the database refused fails this row's step, not the batch
          insert into catalogue.course_fees as f (course_id, fee_year, audience, fee_type, amount, currency_code, basis, source_id, evidence_id, source_fee_key,
                                                  status, notes, confidence, last_verified_at, valid_from)
          values ((r->>'course_id')::uuid, (r->>'fee_year')::int, coalesce(r->>'audience', 'international'), coalesce(r->>'fee_type', 'provider_current_tuition'),
                  (a->>'amount')::numeric, coalesce(r->>'currency_code', 'AUD'), a->>'basis', (r->>'source_id')::uuid, (r->>'evidence_id')::uuid, r->>'source_fee_key',
                  'active', left(r->>'notes', 1000), coalesce((r->>'confidence')::numeric, 0.95), now(), current_date)
          on conflict (course_id, source_id, source_fee_key) where source_id is not null and source_fee_key is not null do update
             set amount = excluded.amount, currency_code = excluded.currency_code, basis = excluded.basis, fee_year = excluded.fee_year, audience = excluded.audience,
                 evidence_id = coalesce(excluded.evidence_id, f.evidence_id), status = 'active', notes = coalesce(excluded.notes, f.notes), last_verified_at = now()
          returning f.id, f.status into v_id, v_status;
          if v_id is null then v_res := jsonb_build_object('outcome', 'held', 'reason', 'refused_by_lock_or_fence');
          elsif v_status = 'active' then
            perform security.l4_close_own_value_v1((r->>'course_id')::uuid, coalesce(r->>'fee_type', 'provider_current_tuition'), (a->>'amount')::numeric,
                                                   (r->>'fee_year')::int, 's1567 C29: own value live via native_fee_admit_v1');
            v_res := jsonb_build_object('outcome', 'admitted', 'fee_id', v_id); v_courses := v_courses || (r->>'course_id')::uuid;
          else v_res := jsonb_build_object('outcome', 'held', 'reason', 'identity_gate', 'fee_id', v_id, 'status', v_status);
          end if;
        exception when others then
          v_res := jsonb_build_object('outcome', 'failed', 'reason', left(sqlerrm, 200));
        end;
      end if;
    end if;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r->>'course_id', 'source_fee_key', r->>'source_fee_key') || v_res);
    k := v_res->>'outcome' || coalesce(':' || (v_res->>'reason'), '');
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  if cardinality(v_courses) > 0 then perform search.refresh_course_enrichment_scoped_v1(v_courses, true); end if;  -- the refresh intent commits with the values
  return jsonb_build_object('rows', v_out, 'counts', v_n, 'owner', p_owner,
    'readback', (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb) from (select security.fee_readback_v1((x->>'fee_id')::uuid)->>'class' c, count(*) n
                   from jsonb_array_elements(v_out) x where x->>'outcome' = 'admitted' group by 1) z));
end $fn$;
revoke all on function security.native_fee_admit_v1(jsonb, jsonb, text) from public, anon, authenticated;
comment on function security.native_fee_admit_v1(jsonb, jsonb, text) is
  'CF-247 s1567 (DW-19.N1): the atomic fee writer: VET skip (C27), period conversion (C26), approved source, write through every gate (C28 proof, locks, fence), own-item Layer 4 close (C29), refresh intent, read-back (C30).';

create or replace function security.native_fee_readmit_v1(p_fee_ids uuid[]) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- s1567: re-admit rows already held; the identity gate decides again with the row's own proof; identity records are not touched
declare f record; v_status text; v_n jsonb := '{}'::jsonb; v_courses uuid[] := '{}'; v_ids uuid[] := '{}'; k text;
begin
  for f in select x.* from catalogue.course_fees x where x.id = any (coalesce(p_fee_ids, '{}'::uuid[])) and x.status = 'unverified' loop
    begin
      update catalogue.course_fees set status = 'active', last_verified_at = now() where id = f.id returning status into v_status;
      if v_status = 'active' then
        perform security.l4_close_own_value_v1(f.course_id, f.fee_type, f.amount, f.fee_year, 's1567 C29: own value live (C28 proof by source authority)');
        v_courses := v_courses || f.course_id; v_ids := v_ids || f.id; k := 'admitted';
      else k := 'held:' || coalesce(v_status, 'refused'); end if;
    exception when others then k := 'failed:' || left(sqlerrm, 80); end;
    v_n := jsonb_set(v_n, array[k], to_jsonb(coalesce((v_n->>k)::int, 0) + 1));
  end loop;
  if cardinality(v_courses) > 0 then perform search.refresh_course_enrichment_scoped_v1(v_courses, true); end if;
  return jsonb_build_object('counts', v_n, 'readback', (select coalesce(jsonb_object_agg(c, n), '{}'::jsonb)
           from (select security.fee_readback_v1(i)->>'class' c, count(*) n from unnest(v_ids) i group by 1) z));
end $fn$;
revoke all on function security.native_fee_readmit_v1(uuid[]) from public, anon, authenticated;
comment on function security.native_fee_readmit_v1(uuid[]) is 'CF-247 s1567: re-admit held fee rows through the identity gate with their own proof (C28); C29 own-item close; refresh intent; C30 read-back.';

-- Wollongong check (direction 13:15): the 2027 schedule rows held only because the bound page is recorded as exact_title
do $uow$
declare v_ids uuid[]; v_r jsonb; v_ident_before text; v_ident_after text; v_left int;
begin
  select array_agg(f.id) into v_ids from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id join catalogue.providers p on p.id = c.provider_id
   where p.canonical_name = 'University of Wollongong' and f.fee_year = 2027 and f.status = 'unverified' and f.source_fee_key like '%:sched'
     and (security.fee_source_identity_proof_v1(f.course_id, f.source_id, f.source_fee_key, f.fee_type)->>'proved')::boolean;
  select md5(string_agg(g.course_id::text || g.identity_basis || coalesce(g.basis, ''), ',' order by g.course_id)) into v_ident_before
    from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id join catalogue.providers p on p.id = c.provider_id where p.canonical_name = 'University of Wollongong';
  v_r := security.native_fee_readmit_v1(v_ids);
  select md5(string_agg(g.course_id::text || g.identity_basis || coalesce(g.basis, ''), ',' order by g.course_id)) into v_ident_after
    from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id join catalogue.providers p on p.id = c.provider_id where p.canonical_name = 'University of Wollongong';
  select count(*) into v_left from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id join catalogue.providers p on p.id = c.provider_id
   where p.canonical_name = 'University of Wollongong' and f.fee_year = 2027 and f.status = 'unverified' and f.source_fee_key like '%:sched';
  if v_ident_before is distinct from v_ident_after then raise exception 's1567: an identity record changed during admission'; end if;
  raise notice 's1567 Wollongong: proved %, result %, still held %, identity records unchanged (md5 %)', coalesce(cardinality(v_ids), 0), v_r, v_left, v_ident_after;
end $uow$;

do $post$
begin
  if position('s1567' in pg_get_functiondef('security.course_fee_identity_gate_tg()'::regprocedure)) = 0 then raise exception 's1567 post-check: gate not replaced'; end if;
  raise notice 's1567 post-check: gate md5 %', md5(pg_get_functiondef('security.course_fee_identity_gate_tg()'::regprocedure));
end $post$;
