CREATE OR REPLACE FUNCTION security.d74_write_block_fp_v1(p_provider uuid, p_field text, p_course uuid DEFAULT NULL::uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select md5(concat_ws('|', p_field,
    -- golden pages of the field's module: while one is held every write of the module is refused (security.mdg_write_fence_trg_v1)
    (select coalesce(string_agg(g.id::text || ':' || g.held::text, ',' order by g.id), '-')
       from pipeline.module_golden_pages g where g.provider_id = p_provider and g.module = p_field),
    -- the identity policy the identity gate reads (security.course_fee_identity_gate_tg, security.coverage_identity_allowed)
    (select coalesce(md5(string_agg(a.active::text || ':' || coalesce(a.identities::text, ''), ',' order by a.country_id)), '-')
       from catalogue.providers p join pipeline.coverage_admission_countries a on a.country_id = p.country_id where p.id = p_provider),
    (select coalesce(md5(string_agg(coalesce(u.enabled::text, '') || ':' || coalesce(u.admit::text, '') || ':' || coalesce(u.admit_fields::text, ''), ',' order by u.provider_id)), '-')
       from pipeline.uni_adapters u where u.provider_id = p_provider),
    -- the write gates' switches and the identity settings
    (select coalesce(md5(string_agg(s.key || '=' || s.value::text, ',' order by s.key)), '-') from pipeline.platform_toolset_settings s
      where s.toolset_key = 'pipeline' and (s.key like 'gates.%' or s.key like 'fees.identity%' or s.key like 'identity.%')),
    case when p_course is null then '-' else concat_ws(':',
      -- a manual lock on the course's field (security.manual_fact_guard); read only
      (select coalesce(string_agg(l.field, ',' order by l.field), '-') from pipeline.manual_locks l
        where l.entity = 'course' and l.entity_id = p_course
          and l.field in ('all', case p_field when 'fees' then 'tuition' else p_field end, case p_field when 'fees' then 'fees' end)),
      -- another owner's live write fence on the course's field (security.mdg_write_fence_trg_v1); D74's own batch claims are not a block
      exists (select from pipeline.work_resource_claims c
               where c.resource_key = security.mdg_fence_key_v1(p_course, p_field) and c.state = 'active' and c.lease_until > now()
                 and c.owner not like 'd74:%')::text,
      -- the course's bound page (the identity gate and the English evidence binding read it)
      (select coalesce(p.status, '') || ':' || coalesce(p.read_status, '') || ':' || coalesce(p.evidence_id::text, '') || ':' || coalesce(p.identity_basis, '') || ':' || coalesce(p.basis, '')
         from pipeline.coverage_course_pages p where p.course_id = p_course)) end))
$function$
