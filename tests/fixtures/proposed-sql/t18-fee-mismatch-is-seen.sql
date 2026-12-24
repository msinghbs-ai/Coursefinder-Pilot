-- PROPOSED, not a migration (S1-Build-Tests to S1-Build, release 176; Untether-Equivalence, T18). S1-Build numbers and writes the migration.
-- Why, two checks that miss a mismatch:
--   1. security.fee_readback_v2 looks for the fee in the consumer's tuition_history too. That list comes from the catalogue itself, so a fee always finds itself
--      there and is "showing" even when the headline fee a student sees has another amount, year, currency or basis, or is missing.
--   2. security.d74_fee_proofs_v2 calls a fee already filled when the amount is the same, before it compares the basis. A fee stored for the whole course that the
--      page prints per year is never questioned, and both consumers answer a divided annual amount.
-- What: 1. the headline of each consumer must also be a live fee of the course, in amount, year, currency and basis, and not older than the fee checked.
--       2. the same amount is already filled only with the same basis and currency; otherwise the existing reason FEE_BASIS_CONFLICT holds the reading.
-- For S1-Build to settle: 2 moves the D74 build key. Fees stored for the whole course on purpose (courses shorter than a year, C44) would also be held as a
-- conflict, with nothing changed. A fee whose rebuild is still waiting reads back as not showing, which is true.
create function security.fee_headline_current_v1(p_course uuid, p_year integer, p_headline jsonb) returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_typeof(p_headline) = 'object' and (p_headline->>'year')::int >= p_year and exists (
    select from catalogue.course_fees r where r.course_id = p_course and r.status = 'active' and r.fee_type = 'provider_current_tuition' and r.fee_year = (p_headline->>'year')::int
       and r.amount = (p_headline->>'amount')::numeric and trim(r.currency_code) = p_headline->>'currency' and api.website_v2_fee_basis(r.basis) = p_headline->>'basis'), false)
$$;
do $patch$
declare
  v_def text := pg_get_functiondef('security.fee_readback_v2(uuid)'::regprocedure);
  v_at text := '  if v_web and v_zoho then return';
  v_proofs text := pg_get_functiondef('security.d74_fee_proofs_v2(uuid, uuid, integer)'::regprocedure);
  v_same text := '(row.fee_type<>''provider_current_tuition'' or row.amount=f.amount)) then ''FIELD_ALREADY_FILLED''';
  v_conflict text := 'and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read)) then ''FEE_BASIS_CONFLICT''';
begin
  if (length(v_def) - length(replace(v_def, v_at, ''))) / length(v_at) <> 1 then raise exception 'fee_readback_v2 is not the expected text'; end if;
  if (length(v_proofs) - length(replace(v_proofs, v_same, ''))) / length(v_same) <> 1 or (length(v_proofs) - length(replace(v_proofs, v_conflict, ''))) / length(v_conflict) <> 1 then
    raise exception 'd74_fee_proofs_v2 is not the expected text'; end if;
  execute replace(v_def, v_at, E'  v_web := v_web and security.fee_headline_current_v1(f.course_id, f.fee_year, w #> ''{item,tuition}'');\n'
    || E'  v_zoho := v_zoho and security.fee_headline_current_v1(f.course_id, f.fee_year, z #> ''{item,tuition}'');\n' || v_at);
  execute replace(replace(v_proofs, v_same, '(row.fee_type<>''provider_current_tuition'' or row.amount=f.amount and trim(row.currency_code) = ''AUD'''
      || ' and security.fee_basis_family_v1(row.basis) is not distinct from security.fee_basis_family_v1(f.fee_period_read))) then ''FIELD_ALREADY_FILLED'''),
    v_conflict, 'and (security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read) or trim(row.currency_code) <> ''AUD'')) then ''FEE_BASIS_CONFLICT''');
end $patch$;
