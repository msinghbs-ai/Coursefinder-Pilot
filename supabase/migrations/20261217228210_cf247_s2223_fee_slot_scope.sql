-- CF-247 s2223 FeeSlot-NewestHeldCopy, fix inside the approved item (COORD-S1 release 319 §2; SS-Programme-Control R318 22:16 HOLD; QA's draft #2626,
-- head 77f2162b, is its test, carried in this change; MANDATE-V743 §4: a fix inside an approved item needs no new name).
-- General writing engine; no catalogue value (no university, address, code, amount or date); no setting, job or schedule.
--   * The two open paths of s2221 in public.svc_fee_schedule_apply (the fee-list writer, international tuition only):
--     (a) the "current fee" lookup took active tuition of any audience, so a same-year fee of another audience equal to the list's amount
--         looked like a re-confirm: the same-year conflict and the newest-copy test were skipped and the international slot was filled.
--     (b) an active row with no year made "same year" unknown, so `if not (... = p_fee_year)` was skipped and the shared test never ran.
--   * Now: the lookup reads the exact international slot (audience 'international'); an unknown year counts as no matching year (coalesce to
--     false), so security.fee_slot_newest_held_v1 runs. The slot supersede after a write is held to the same international slot, so a list of
--     international fees never supersedes another audience's row.
--   * Not changed: s2184 and s1604 (native writer, untouched), the identity conflict (Layer 4), "not bound", "listed twice", "newer fee year
--     already current" and the same-year conflict (Layer 4), all still answering before the shared test; the shared test itself; the native
--     writer; the fence, the validator's qualified set, the D74 build key, every job, schedule and setting (checked below). No row is written,
--     withdrawn or moved by this migration. Read live 27 Dec 23:20: no active tuition row of another audience and no undated active row exists,
--     so neither path has been reachable on live rows.
-- Live definition replaced (read 27 Dec 2026 23:20 AEDT; the migration stops if it differs):
--   public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)  prosrc md5 3f315bd29d315e65a2443eb09fb1df60  (new body md5 1f4bd81b90eafedab182115a27cf234b)
-- G3 untouched (no consumer object). Nothing dropped or deleted. No temporary objects. No table.
-- Replaces: the any-audience current-fee lookup, the unknown-year skip of the shared test and the any-audience supersede of public.svc_fee_schedule_apply
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2223-fee-slot-scope-contract.spec.mjs; tests/uat/cf-247-untether-ondemand-fee-slot-scope-contract.spec.mjs (QA, #2626);
--   rolled-back database test supabase/tests/s2223_fee_slot_scope.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function change

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure;
  if v is distinct from '3f315bd29d315e65a2443eb09fb1df60' then raise exception 's2223: public.svc_fee_schedule_apply is not the body read (%)', v; end if;
  perform set_config('s2223.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2223.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2223.cron', (select count(*)::text from cron.job where active), true);
end $guard$;

CREATE OR REPLACE FUNCTION public.svc_fee_schedule_apply(p_provider_cricos text, p_fee_year integer, p_storage_path text, p_url text, p_sha256 text, p_schedule text, p_rows jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'catalogue', 'pipeline', 'public', 'search'
AS $function$
declare v_reg pipeline.fee_schedule_registrations; v_basis text; v_row_basis text; v_source uuid; v_provider uuid; p_evidence_id uuid; r record; v_res jsonb; v_hold jsonb; v_applied int:=0; v_super int:=0; v_skipped jsonb:='[]'::jsonb; v_courses uuid[]:=array[]::uuid[]; v_n int;
begin
  if current_user<>'postgres' and coalesce(auth.role(),'')<>'service_role' then raise exception 'service_role required'; end if;
  -- PR-A A5/A9: the registration gives the printed period; the source is the provider's own qualified list at the registration's address
  -- (a provider may register several lists), else, for a request naming no registered address, the provider's single CRICOS-keyed source
  select fr.* into v_reg from pipeline.fee_schedule_registrations fr where fr.schedule_key=p_schedule and fr.fee_year=p_fee_year
     and upper(btrim(fr.provider_cricos))=upper(btrim(p_provider_cricos));  -- v7.2 close (COORD addition): alias fr, not the loop variable r (42702)
  -- CF-247 s2026 Engine-AuthorisedKeyScope: a restricted list is written only by the verified apply, under its current scope, for listed courses
  if coalesce(v_reg.authorised_scope_required, false) then
    if nullif(current_setting('cf.authorised_scope_commit', true), '') is null
       or not exists (select 1 from pipeline.authorised_key_scopes s where s.operation = 'fee_schedule:' || v_reg.schedule_key and s.state = 'active'
                        and s.expires_at > now() and s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)) then
      raise exception 'AUTHORISED_SCOPE_REQUIRED: a restricted fee list is written only by the verified apply under its current scope' using errcode = '42501';
    end if;
    if exists (select 1 from jsonb_array_elements(p_rows) x
                where not exists (select 1 from pipeline.authorised_key_scopes s where s.id::text || ':' || s.digest = current_setting('cf.authorised_scope_commit', true)
                                    and (x->>'course_id') = any (s.keys::text[]))) then
      raise exception 'OUT_OF_AUTHORISED_SCOPE: a row names a course the scope does not list' using errcode = '42501';
    end if;
  end if;
  v_basis:=case when security.fee_basis_family_v1(coalesce(security.fee_schedule_period_v1(v_reg),'year'))='annual' then 'annual'
    else security.fee_basis_family_v1(security.fee_schedule_period_v1(v_reg)) end;  -- CF-247 s2021
  -- CF-247 s2206 FeeSchedule-BasisAsRegistered: the row stores the registration's own basis (security.fee_schedule_expected_basis_v1), never a label of
  -- another family; v_basis (the family) still forms the fee key, so the existing row of either label is found and no second live fee is written
  v_row_basis:=coalesce(security.fee_schedule_expected_basis_v1(v_reg), v_basis);
  if security.fee_basis_family_v1(v_row_basis) is distinct from security.fee_basis_family_v1(v_basis) then v_row_basis:=v_basis; end if;
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.status='active' and s.url=coalesce(v_reg.url,p_url)
     and s.provider_id in (select pr.provider_id from catalogue.provider_registrations pr where pr.status='active'
       and lower(pr.registration_scheme)='cricos' and upper(btrim(pr.registration_code))=upper(btrim(p_provider_cricos)))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  if v_source is null then
  select s.id, s.provider_id into v_source, v_provider from pipeline.sources s
   where s.source_type='provider_fee_schedule' and s.metadata->>'provider_cricos'=upper(btrim(p_provider_cricos))
     and exists(select 1 from pipeline.course_fact_source_qualifications q where q.source_id=s.id and q.qualification_status='qualified' and 'international_fee'=any(q.admitted_domains));
  end if;
  if v_source is null then raise exception 'no qualified fee schedule source for provider %', p_provider_cricos; end if;
  perform pg_advisory_xact_lock(security.course_fee_writer_key_v1(v_provider));
  if coalesce(btrim(p_storage_path),'')='' or p_sha256 !~ '^[0-9a-f]{64}$' then raise exception 'stored schedule file and its SHA-256 are required'; end if;
  p_evidence_id := security.fee_schedule_same_copy_v1(v_provider, coalesce(v_reg.url, p_url), p_sha256);  -- CF-247 s2173 (release 163 §2)
  if p_evidence_id is null then
  select e.id into p_evidence_id from pipeline.evidence_artifacts e where e.source_id=v_source and e.content_hash=p_sha256 limit 1;
  end if;
  if p_evidence_id is null then
    p_evidence_id:=public.svc_coursefacts_register_evidence(v_source,p_url,p_storage_path,p_sha256,case when p_storage_path ~* '\.html?$' then 'text/html' when p_storage_path ~* '\.md(\.gz)?$' then 'text/markdown' else 'application/pdf' end /* s1327 */,
      jsonb_build_object('layer',2,'kind','provider_fee_schedule','schedule',p_schedule,'fee_year',p_fee_year,'worker','fee-schedule-etl','decision','Decision 162'));
  end if;
  for r in
    with x as (select coalesce(nullif(upper(btrim(e->>'course_cricos')), ''),  -- s1990: a row with a blank CRICOS column is keyed by its title
                               'T:' || lower(regexp_replace(coalesce(e->>'title', ''), '[^[:alnum:]]', '', 'g'))) code,
                      e->>'title' title, (e->>'amount')::numeric amount from jsonb_array_elements(p_rows) e),
         g as (select code, min(title) title, min(amount) amount, count(distinct amount) amounts from x group by code)
    select g.*, cr.course_id, cr.course_cricos, cr.bound_by, cr.conflict, cr.conflict_course, (select jsonb_build_object('amount',f.amount,'fee_year',f.fee_year) from catalogue.course_fees f
            where f.course_id=cr.course_id and f.fee_type='provider_current_tuition' and f.audience='international' and coalesce(f.status,'active')='active' order by f.fee_year desc nulls last limit 1) cur  -- s2223: the exact international slot only
      from g left join lateral security.fee_schedule_bind_v1(v_provider, case when g.code like 'T:%' then '' else g.code end, g.title) cr on true  -- s1990  -- s1804: CRICOS, else the university's own course code
  loop
    -- s1804: an identity conflict is never bound; it is kept for a person (Layer 4)
    if r.conflict is not null then
      insert into pipeline.course_identity_conflicts (provider_id, schedule_key, code, title, kind, course_id, evidence_id, detail)
      values (v_provider, p_schedule, r.code, r.title, r.conflict, r.conflict_course, p_evidence_id, jsonb_build_object('fee_year', p_fee_year, 'amount', r.amount, 'change_ref', 'CF-247 s1804'))
      on conflict do nothing;
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','identity conflict (Layer 4): '||r.conflict); continue;
    end if;
    if r.course_id is null then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','not bound'); continue; end if;
    if r.amounts>1 then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','listed twice with different fees'); continue; end if;
    if r.cur is not null and (r.cur->>'fee_year')::int > p_fee_year then v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','newer fee year already current'); continue; end if;
    if r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year and (r.cur->>'amount')::numeric<>r.amount then
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason','same fee year, different amount (Layer 4)','schedule',r.amount,'current',r.cur); continue; end if;
    -- CF-247 s2221 FeeSlot-NewestHeldCopy (release 269 §3): a slot with no value of this year is not filled from a list copy older than the newest
    -- copy held for the slot with another value (the shared test of every fee writer); an equal value of the same year is re-confirmed as before
    -- CF-247 s2223 (release 319 §2): an active row with no year is "no matching year", so the shared test runs (never skipped as unknown)
    if not coalesce(r.cur is not null and (r.cur->>'fee_year')::int = p_fee_year, false) then
      v_hold:=security.fee_slot_newest_held_v1(r.course_id, p_fee_year, 'international', 'provider_current_tuition', p_evidence_id, r.amount, v_row_basis);
      if v_hold is not null then v_skipped:=v_skipped||(jsonb_build_object('code',r.code)||(v_hold-'outcome')); continue; end if;
    end if;
    begin
    v_res:=public.svc_coursefacts_apply_record(v_source,p_evidence_id,p_provider_cricos,coalesce(r.course_cricos,r.code),p_schedule||':'||r.code||':'||p_fee_year,p_url,p_sha256,
      jsonb_build_object('fee_amount',r.amount,'fee_year',p_fee_year,'fee_basis',v_row_basis,'currency_code','AUD','audience','international',
        'fee_key',lower(case when r.code like 'T:%' then coalesce(r.course_cricos, r.course_id::text) else r.code end)||':international:'||p_fee_year||':'||v_basis,'fee_notes','Decision 162 provider fee schedule '||p_schedule||'; '||case when v_basis='annual' then replace(v_row_basis,'_',' ')||' fee for one full-time year'
          when v_basis='first_year' then 'first-year fee as printed (never annualised; CF-247 s2021)'
          else 'fee per '||v_basis||' as printed (not converted; PR-A A5)' end,
        'identity_match',true,'extraction_worker','fee-schedule-etl','course_title_in_schedule',r.title,'bound_by',r.bound_by,'schedule_code',r.code),true);
    exception when others then
      v_skipped:=v_skipped||jsonb_build_object('code',r.code,'reason',left(sqlerrm,200)); continue;
    end;
    v_applied:=v_applied+1; v_courses:=v_courses||r.course_id;
    update catalogue.course_fees f set status='superseded', updated_at=now(),
           notes=coalesce(f.notes,'')||' | superseded by the '||p_fee_year||' provider fee schedule (Decision 132/162) '||to_char(now(),'YYYY-MM-DD')
     where f.course_id=r.course_id and f.fee_type='provider_current_tuition' and f.audience='international' and coalesce(f.status,'active')='active'  -- s2223
       and f.source_id is distinct from v_source and coalesce(f.fee_year,0)<p_fee_year;
    get diagnostics v_n=row_count; v_super:=v_super+v_n;
  end loop;
  if cardinality(v_courses)>0 then perform search.refresh_course_enrichment_scoped_v1(v_courses,true); end if;
  return jsonb_build_object('applied',v_applied,'superseded_older',v_super,'skipped',jsonb_array_length(v_skipped),'skipped_detail',v_skipped,'source_id',v_source,'evidence_id',p_evidence_id);
end $function$
;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure) is distinct from '1f4bd81b90eafedab182115a27cf234b' then
    raise exception 's2223: the fee-list writer is not the body written'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2223.validator_md5', true) then
    raise exception 's2223: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2223.build_key', true) then
    raise exception 's2223: the D74 build key moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2223.cron', true) then
    raise exception 's2223: the active jobs moved'; end if;
end $post$;
