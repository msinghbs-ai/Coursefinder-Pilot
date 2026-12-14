-- Guards: Engine-AdmissionSingleQueue items 7 and 8 (Platform Admin by name, 14 Dec 2026 22:55 AEDT).
-- CF-247 s1956 fixture: added to the s1955 fixture (tests/fixtures/s1955/stubs.sql and scenarios.sql) for the objects release s1956 reads.
create table pipeline.d74_proved_candidates (id bigserial primary key, evidence_id uuid, field text, reporting_year integer, value jsonb, quote text, checks jsonb, evidence_sha256 text);
create table pipeline.evidence_artifacts (id uuid primary key, content_hash text, source_id uuid);
create table catalogue.course_fees (id uuid primary key default gen_random_uuid(), course_id uuid, fee_year integer, audience text default 'international',
  fee_type text default 'provider_current_tuition', amount numeric, currency_code text default 'AUD', basis text default 'annual', status text default 'active',
  source_id uuid, source_fee_key text, evidence_id uuid, notes text, updated_at timestamptz default now());
create table pipeline.layer4_review_items (id uuid primary key default gen_random_uuid(), entity_type text, entity_id uuid, field_code text, evidence_id uuid,
  before_value jsonb, proposed_value jsonb, layer2_state jsonb, layer3_state jsonb, status text, escalation_reason text, change_control_ref text, created_at timestamptz default now());
create function security.fee_basis_family_v1(p text) returns text language sql immutable as $f$ select case when p in ('year', 'annual', 'per year') then 'annual' else p end $f$;
create function security.d74_fee_level_reason_v2(uuid, numeric, text) returns text language sql stable as $f$ select 'OK'::text $f$;
-- the fee annualiser, reduced to what item 8 reads: a yearly figure is annual; any other printed period keeps its own basis
create function security.fee_annualise_v1(p_amount numeric, p_period text, p_per numeric, p_years numeric) returns jsonb language sql immutable as $f$
  select jsonb_build_object('amount', p_amount, 'basis', case when p_period in ('year', 'annual', 'per year') then 'annual' else p_period end) $f$;
alter table catalogue.courses add column duration_unit text, add column duration_value numeric;
create function security.coverage_sweep_source(p uuid) returns uuid language sql stable as $f$ select '90000000-0000-0000-0000-0000000000a1'::uuid $f$;
-- the Layer 4 tuition decision, reduced to the two lines release s1956 edits (verbatim) and the write between them
create function security.layer4_tuition_apply_impl(p_actor uuid, p_item_id uuid, p_value jsonb, p_reason text) returns jsonb language plpgsql security definer set search_path = '' as $l$
declare v_item pipeline.layer4_review_items%rowtype; v_source uuid; v_fee uuid; v_aud text := 'international'; v_year int;
begin
  select * into v_item from pipeline.layer4_review_items where id=p_item_id;
  v_year := (v_item.proposed_value->>'fee_year')::int;
  select source_id into v_source from pipeline.evidence_artifacts where id=v_item.evidence_id;
  if v_source is null then raise exception 'the review item has no Evidence source'; end if;
  insert into catalogue.course_fees (course_id, fee_year, amount, source_id, source_fee_key, evidence_id)
  values (v_item.entity_id, v_year, (v_item.proposed_value->>'amount')::numeric, v_source, 'l4:' || v_item.id, v_item.evidence_id)
  returning id into v_fee;
  return jsonb_build_object('course_fee_id', v_fee);
end $l$;
insert into pipeline.platform_toolset_settings (toolset_key, key, value) values ('pipeline', 'admit.ready_seconds', '20') on conflict do nothing;
