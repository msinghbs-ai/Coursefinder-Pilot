CREATE OR REPLACE FUNCTION security.course_fee_identity_gate_tg()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ident text; v_url text; v_cc text; v_pid uuid;
begin
  if new.fee_type is distinct from 'provider_current_tuition' or new.status is distinct from 'active' then return new; end if;
  if tg_op = 'UPDATE' and old.status = 'active' and old.amount is not distinct from new.amount and old.fee_year is not distinct from new.fee_year then return new; end if;
  if coalesce(current_setting('cf.manual_edit', true), '') = 'on' or auth.uid() is not null then return new; end if;
  if security.pipeline_num_v1('fees.identity_gate_on', 1) < 1 then return new; end if;
  select p.identity_basis, p.url, k.iso_alpha2, c.provider_id into v_ident, v_url, v_cc, v_pid
    from pipeline.coverage_course_pages p
    join catalogue.courses c on c.id = p.course_id
    join catalogue.providers pr on pr.id = c.provider_id join ref.countries k on k.id = pr.country_id
   where p.course_id = new.course_id and p.status = 'bound' and coalesce(p.basis, '') <> 'manual' and p.identity_basis is not null
     and p.identity_basis <> 'manual' and not security.coverage_identity_allowed(c.provider_id, p.identity_basis, 'tuition') limit 1;
  if v_ident is null then return new; end if;
  -- s1567 (C28, identity option (a)): the row's own proof by source authority admits it; the page identity record is not changed
  if coalesce((security.fee_source_identity_proof_v1(new.course_id, new.source_id, new.source_fee_key, new.fee_type)->>'proved')::boolean, false) then return new; end if;
  -- s1826 (COORD-20261208-452): the row's own evidence page, the course's official link or bound page, prints the course's own CRICOS code
  if new.evidence_id is not null and security.fee_own_page_identity_v1(new.course_id, new.evidence_id) then return new; end if;
  new.status := 'unverified';
  if not exists (select 1 from pipeline.layer4_review_items l where l.entity_type = 'course' and l.entity_id = new.course_id and l.field_code = 'provider_current_tuition' and l.status = 'pending') then
    insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
    values ('course', new.course_id, 'provider_current_tuition', new.evidence_id, null,
            jsonb_build_object('amount', new.amount, 'currency', new.currency_code, 'basis', new.basis, 'fee_year', new.fee_year, 'page', v_url),
            jsonb_build_object('source', 'identity_basis_reverify', 'state', 'quarantined', 'country', v_cc, 'identity_basis', v_ident, 'page', v_url, 'gate', 'table'),
            '{}'::jsonb, 'pending',
            'quarantined at the write: the course page was bound with a ' || v_ident || ' proof, which the ' || v_cc || ' tuition policy does not accept; re-binding the page under the country''s rule re-admits the fee',
            'CF-CHG-20260915-247 gate hotfix 26 Oct 2026 (identity gate at the table)');
  end if;
  return new;
end $function$
