-- CF-247 s1695, D68. Seed the remaining versioned playbooks from the COORD-277 cases.
-- Replaces: nothing.
-- Retires: nothing.

insert into pipeline.brain_action_routes(action_kind,toolset_key,target,execution_mode,required_gate) values
  ('adapter_root_read','pipeline',null,'pending_gate',
    'Read the pinned adapter source and prove the candidate root belongs to the provider.'),
  ('directory_root_read','pipeline',null,'pending_gate',
    'Read the provider-owned course directory root and preserve its evidence reference.'),
  ('schedule_preview','pipeline','public.svc_fee_schedule_preview(text,integer,jsonb)'::regprocedure,'registered_service',
    'The approved service must preview the exact registered scheme, version and hashed official artifact.'),
  ('schedule_basis_check','pipeline',null,'pending_gate',
    'Use C77 to verify comparables and amount basis at or above 0.95 before registration.'),
  ('schedule_apply','pipeline','public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure,'registered_service',
    'The exact artifact and a current source qualification must match the approved preview and C77 proof.'),
  ('course_code_filter','pipeline',null,'pending_gate',
    'Filter an approved map by the existing official course code and require an unambiguous binding.'),
  ('course_relink','pipeline','security.course_relink_provider_v1(uuid,integer)'::regprocedure,'registered_service',
    'The stored map and exact course scope must satisfy the C53 relink gate.'),
  ('official_source_lookup','pipeline',null,'pending_gate',
    'Identify a separate official source from the registered provider host list and respect any source refusal.'),
  ('official_structured_read','pipeline',null,'pending_gate',
    'Use an authorised first-party API or JSON source with an exact course binding and recorded provenance.'),
  ('year_context_read','pipeline',null,'pending_gate',
    'The C79, C83 and C84 checks must prove the year and basis from scoped sources.'),
  ('reader_recipe_read','pipeline',null,'pending_gate',
    'Find an approved recipe by exact module and artifact route before requesting D63 planning.'),
  ('budget_window_read','pipeline',null,'pending_gate',
    'Read the recorded reservation limit and next available window without reserving spend.'),
  ('identity_evidence_read','pipeline',null,'pending_gate',
    'Verify provider and course identities against official identifiers and existing bindings.'),
  ('hold_cohort_read','pipeline',null,'pending_gate',
    'Confirm the exact reason and denominator in a country, provider or module cohort.'),
  ('mapping_activation_handoff','pipeline',null,'pending_gate',
    'Pass the completed pinned reader job and qualified draft to the existing D56 activation gate.');

-- Draft versions are visible to Admin. A later migration can activate a version after
-- wiring its detector, dispatcher and tests. The existing stall version remains live.
insert into pipeline.brain_playbooks(class_key,version,active)
select class_key,1,false
from pipeline.brain_roadblock_classes
where class_key in ('bad_crawl_root','page_moved','challenge_page','fee_year_missing','pdf_schedule',
  'missing_website','reader_gap','spend_cap_reached','identity_ambiguity','hold_rate',
  'fee_schedule_source_missing','qualification_dispatch_blocked');

with steps(class_key,position,action_kind,success_test,max_attempts) as (
  values
    ('bad_crawl_root',1,'adapter_root_read','adapter_owned_root_verified',1),
    ('bad_crawl_root',2,'directory_root_read','directory_owned_root_verified',1),
    ('bad_crawl_root',3,'map','owned_root_map_accepted',1),
    ('page_moved',1,'map','official_map_available',1),
    ('page_moved',2,'course_code_filter','one_exact_course_code',1),
    ('page_moved',3,'course_relink','bound_url_verified',1),
    ('challenge_page',1,'stored_read','owned_course_artifact_read',1),
    ('challenge_page',2,'official_source_lookup','alternate_official_source_verified',1),
    ('challenge_page',3,'official_structured_read','official_structured_course_verified',1),
    ('fee_year_missing',1,'registration_row','scoped_fee_schedule_qualified',1),
    ('fee_year_missing',2,'year_context_read','fee_year_and_basis_proven',1),
    ('pdf_schedule',1,'registration_row','pdf_schedule_qualified',1),
    ('missing_website',1,'search','official_provider_website_verified',1),
    ('reader_gap',1,'reader_recipe_read','approved_reader_recipe_verified',1),
    ('reader_gap',2,'ai_plan','d63_sandbox_plan_verified',1),
    ('spend_cap_reached',1,'budget_window_read','next_budget_window_available',1),
    ('identity_ambiguity',1,'identity_evidence_read','single_official_identity_verified',1),
    ('identity_ambiguity',2,'mapping_draft','identity_draft_passes_c80',1),
    ('hold_rate',1,'hold_cohort_read','hold_rate_and_typed_reason_verified',1),
    ('fee_schedule_source_missing',1,'schedule_preview','official_cricos_schedule_previewed',1),
    ('fee_schedule_source_missing',2,'schedule_basis_check','basis_aware_agreement_at_least_095',1),
    ('fee_schedule_source_missing',3,'registration_row','exact_schedule_source_qualified',1),
    ('fee_schedule_source_missing',4,'schedule_apply','qualified_schedule_applied',1),
    ('qualification_dispatch_blocked',1,'requalify','pinned_draft_passes_module_qualification',1),
    ('qualification_dispatch_blocked',2,'mapping_activation_handoff','d56_activation_gate_receipt',1)
)
insert into pipeline.brain_playbook_steps(class_key,version,position,action_kind,toolset_key,estimated_usd,success_test,max_attempts,enabled)
select s.class_key,1,s.position,s.action_kind,r.toolset_key,
  case s.action_kind
    when 'map' then security.pipeline_num_v1('ops_cost.fc_usd_per_credit',0.00099)
    when 'search' then coalesce((select value::text::numeric/1000
      from pipeline.platform_toolset_settings where toolset_key='serper' and key='usd_per_1k_credits'),0.001)
    when 'ai_plan' then security.pipeline_num_v1('engine_pilot.plan_cost_cap_usd',0.02)
    when 'requalify' then security.pipeline_num_v1('cloudflare_reader.usd_per_item',0.0005)
    else 0
  end,s.success_test,s.max_attempts,false
from steps s left join pipeline.brain_action_routes r using (action_kind);

insert into pipeline.release_records(release,migration_version,functions)
values ('s1695','20261213133000','{}');
